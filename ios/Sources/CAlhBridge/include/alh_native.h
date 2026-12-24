// C 桥接公共头（纯 C，供 Swift 直接 import）。
// 注意：public 目录只允许纯 C 头文件，不要在此目录放 C++ 头。
#pragma once
#include <stdint.h>
#include <stddef.h>
#include "alh_api.h"

#ifdef __cplusplus
extern "C" {
#endif

// 错误信息（线程本地），无错误时返回空字符串。
const char* alh_last_error(void);
void alh_free(void* p);

// 初始化 ncnn Vulkan/Metal GPU 实例（幂等）。返回 GPU 数量；<0 表示异常。
int alh_ncnn_init_gpu(void);
int alh_ncnn_gpu_count(void);
int alh_ncnn_default_threads(void);

// 通用 ncnn Net 会话（SR / RIFE 共用）。
// use_gpu=1 时请求 Vulkan(Metal) 计算；模型名不可用时失败返回 NULL。
// fp16_storage: GPU 半精度存储（Android 默认开启），CPU 上一般传 0。
void* alh_net_create(const char* param_path, const char* bin_path, int threads, int use_gpu, int fp16_storage, int is_rife);
void alh_net_destroy(void* session);

// 单输入推理：输入 NCHW float（R,G,B 平面连续），输出 malloc 的 NCHW float（alh_free 释放）。
float* alh_net_run_nchw(void* session, const float* nchw, int w, int h, int c, int* out_w, int* out_h, int* out_c);

// RIFE 三输入推理：in0(w0,h0,3), in1(w1,h1,3), in2(tw,th,1 时间平面)，输出 out0。
float* alh_net_run_rife(void* session,
                        const float* in0, int w0, int h0,
                        const float* in1, int w1, int h1,
                        const float* plane, int tw, int th,
                        int* out_w, int* out_h, int* out_c);

// 多输入泛用推理（输入平面均按 NCHW 连续，数据指针数组与尺寸数组长度 = count）。
float* alh_net_run_multi(void* session, const char** names, const float** datas,
                         const int* ws, const int* hs, const int* cs, int count,
                         int* out_w, int* out_h, int* out_c);

#ifdef __cplusplus
}
#endif
