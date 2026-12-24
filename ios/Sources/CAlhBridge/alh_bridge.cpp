#include "alh_native.h"

#include <net.h>
#include <mat.h>
#include <gpu.h>
#include <option.h>

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <mutex>
#include <set>
#include <sstream>
#include <string>
#include <vector>
#include <unistd.h>

extern "C" ncnn::Layer* cb_rife_warp_creator(void* ud);
extern "C" void cb_rife_warp_destroyer(ncnn::Layer* l, void* ud);

static thread_local std::string g_last_error;
static std::once_flag g_gpu_once;
static int g_gpu_count = 0;

static void set_err(const std::string& s) { g_last_error = s; }

namespace {

struct NetSession {
    ncnn::Net* net = nullptr;
    std::mutex mutex;
    std::vector<std::string> inputs;
    std::string output;

    ~NetSession() {
        std::lock_guard<std::mutex> lock(mutex);
        delete net;
        net = nullptr;
    }
};

static bool parse_param_io(const char* path, std::vector<std::string>& inputs, std::string& output) {
    FILE* f = fopen(path, "r");
    if (!f) { set_err(std::string("打不开 param: ") + path); return false; }
    char buf[1024];
    std::set<std::string> produced, consumed;
    std::vector<std::string> inputBlobs;
    while (fgets(buf, sizeof(buf), f)) {
        std::string s = buf;
        if (s.empty() || s[0] == '#' || s[0] == '\n' || s[0] == '\r') continue;
        std::istringstream iss(s);
        std::string type, name;
        int bottom = 0, top = 0;
        if (!(iss >> type >> name >> bottom >> top)) continue;
        if (bottom < 0 || top < 0 || bottom > 64 || top > 64) continue;
        for (int i = 0; i < bottom; i++) { std::string b; if (iss >> b) consumed.insert(b); }
        for (int i = 0; i < top; i++) {
            std::string b; if (iss >> b) {
                produced.insert(b);
                if (type == "Input") inputBlobs.push_back(b);
            }
        }
    }
    fclose(f);
    inputs = inputBlobs;
    // 输出：未被任何后续层消费的 blob，优先 out0。
    std::vector<std::string> sinks;
    for (const auto& b : produced) if (!consumed.count(b)) sinks.push_back(b);
    output.clear();
    for (const auto& b : sinks) if (b == "out0") output = b;
    if (output.empty() && !sinks.empty()) output = sinks.front();
    if (output.empty()) { set_err("param 未解析到输出 blob"); return false; }
    return true;
}

static bool wrap_nchw(const float* data, int w, int h, int c, ncnn::Mat& out) {
    if (!data || w <= 0 || h <= 0 || c <= 0) return false;
    const size_t wh = (size_t)w * (size_t)h;
    ncnn::Mat m(w, h, c);
    if (m.empty()) { set_err("ncnn Mat 分配失败"); return false; }
    float* dst = (float*)m.data;
    const size_t cstep = m.cstep;
    if (cstep == wh) {
        memcpy(dst, data, wh * (size_t)c * sizeof(float));
    } else {
        for (int i = 0; i < c; i++) {
            memcpy(dst + (size_t)i * cstep, data + (size_t)i * wh, wh * sizeof(float));
        }
    }
    out = m;
    return true;
}

static float* read_nchw_alloc(ncnn::Mat out, int* ow, int* oh, int* oc) {
    if (out.empty() || out.dims != 3) { set_err("模型输出不是三维 Mat"); return nullptr; }
    // 统一解包到 elempack=1 并转 fp32。
    ncnn::Option opt;
    opt.use_fp16_storage = 0;
    if (out.elempack != 1) {
        ncnn::Mat p;
        ncnn::convert_packing(out, p, 1, opt);
        out = p;
    }
    if (out.elembits() == 16 || out.elemsize == 2) {
        ncnn::Mat f;
        ncnn::cast_float16_to_float32(out, f, opt);
        out = f;
    }
    const int w = out.w, h = out.h, c = out.c;
    if (w <= 0 || h <= 0 || c <= 0) { set_err("模型输出尺寸为 0"); return nullptr; }
    const size_t wh = (size_t)w * (size_t)h;
    const size_t total = wh * (size_t)c;
    float* buf = (float*)malloc(total * sizeof(float));
    if (!buf) { set_err("输出内存不足"); return nullptr; }
    for (int i = 0; i < c; i++) {
        const float* src = (const float*)out.channel(i).data;
        memcpy(buf + (size_t)i * wh, src, wh * sizeof(float));
    }
    *ow = w; *oh = h; *oc = c;
    return buf;
}

} // namespace

extern "C" {

const char* alh_last_error(void) { return g_last_error.c_str(); }
void alh_free(void* p) { free(p); }

int alh_ncnn_init_gpu(void) {
    std::call_once(g_gpu_once, []() {
        int r = ncnn::create_gpu_instance();
        g_gpu_count = (r == 0) ? ncnn::get_gpu_count() : 0;
    });
    return g_gpu_count;
}

int alh_ncnn_gpu_count(void) {
    return g_gpu_count;
}

int alh_ncnn_default_threads(void) {
    // Android DeviceCapabilities.NcnnThreads 在手机上一般取性能核数（上限 6~8），此处取合理的 4~6。
    int cores = (int)sysconf(_SC_NPROCESSORS_ONLN);
    if (cores <= 1) return 2;
    return std::min(6, std::max(2, cores - 2));
}

void* alh_net_create(const char* param_path, const char* bin_path, int threads, int use_gpu, int fp16_storage, int is_rife) {
    if (!param_path || !bin_path) { set_err("param/bin 路径为空"); return nullptr; }
    std::vector<std::string> inBlobs; std::string outBlob;
    if (!parse_param_io(param_path, inBlobs, outBlob)) return nullptr;

    ncnn::Net* net = new ncnn::Net();
    net->opt.num_threads = std::max(1, threads);
    net->opt.use_packing_layout = 1;
    net->opt.use_vulkan_compute = 0;
    if (use_gpu) {
        int gc = alh_ncnn_init_gpu();
        if (gc > 0) {
            net->opt.use_vulkan_compute = 1;
            net->opt.use_fp16_storage = fp16_storage ? 1 : 0;
            net->opt.use_fp16_arithmetic = fp16_storage ? 1 : 0;
        }
    }
    if (!net->opt.use_vulkan_compute) {
        net->opt.use_fp16_storage = 0;
        net->opt.use_fp16_arithmetic = 0;
    }
    if (is_rife) {
        net->register_custom_layer("rife.Warp", cb_rife_warp_creator, cb_rife_warp_destroyer, nullptr);
    }
    if (net->load_param(param_path) != 0) {
        set_err(std::string("load_param 失败: ") + param_path);
        delete net;
        return nullptr;
    }
    if (net->load_model(bin_path) != 0) {
        set_err(std::string("load_model 失败: ") + bin_path);
        delete net;
        return nullptr;
    }
    NetSession* s = new NetSession();
    s->net = net;
    s->inputs = inBlobs;
    s->output = outBlob;
    return (void*)s;
}

void alh_net_destroy(void* session) {
    if (!session) return;
    NetSession* s = (NetSession*)session;
    {
        std::lock_guard<std::mutex> lock(s->mutex);
        delete s->net;
        s->net = nullptr;
    }
    delete s;
}

float* alh_net_run_multi(void* session, const char** names, const float** datas,
                         const int* ws, const int* hs, const int* cs, int count,
                         int* out_w, int* out_h, int* out_c) {
    if (!session || !names || !datas || count <= 0) { set_err("推理参数为空"); return nullptr; }
    NetSession* s = (NetSession*)session;
    std::lock_guard<std::mutex> lock(s->mutex);
    if (!s->net) { set_err("session 已释放"); return nullptr; }

    std::vector<ncnn::Mat> mats((size_t)count);
    for (int i = 0; i < count; i++) {
        if (!wrap_nchw(datas[i], ws[i], hs[i], cs[i], mats[(size_t)i])) return nullptr;
    }

    ncnn::Extractor ex = s->net->create_extractor();
    for (int i = 0; i < count; i++) {
        int r = ex.input(names[i], mats[(size_t)i]);
        if (r != 0) { set_err(std::string("ex.input 失败: ") + names[i] + " ret=" + std::to_string(r)); return nullptr; }
    }
    ncnn::Mat out;
    int r = ex.extract(s->output.c_str(), out);
    if (r != 0) { set_err(std::string("ex.extract 失败 ret=") + std::to_string(r)); return nullptr; }
    return read_nchw_alloc(out, out_w, out_h, out_c);
}

float* alh_net_run_nchw(void* session, const float* nchw, int w, int h, int c, int* out_w, int* out_h, int* out_c) {
    NetSession* s = (NetSession*)session;
    if (!s || s->inputs.empty()) { set_err("session 无输入名"); return nullptr; }
    const char* name = s->inputs[0].c_str();
    const float* datas[1] = { nchw };
    int ws[1] = { w }, hs[1] = { h }, cs[1] = { c };
    return alh_net_run_multi(session, &name, datas, ws, hs, cs, 1, out_w, out_h, out_c);
}

float* alh_net_run_rife(void* session,
                        const float* in0, int w0, int h0,
                        const float* in1, int w1, int h1,
                        const float* plane, int tw, int th,
                        int* out_w, int* out_h, int* out_c) {
    NetSession* s = (NetSession*)session;
    if (!s || s->inputs.size() < 3) { set_err("RIFE session 输入数量不足"); return nullptr; }
    std::vector<const char*> names(3); for (int i = 0; i < 3; i++) names[i] = s->inputs[i].c_str();
    const float* datas[3] = { in0, in1, plane };
    int ws[3] = { w0, w1, tw }, hs[3] = { h0, h1, th }, cs[3] = { 3, 3, 1 };
    return alh_net_run_multi(session, names.data(), datas, ws, hs, cs, 3, out_w, out_h, out_c);
}

} // extern "C"
