// Ported from ALH-Pro-Mobile v1.1.0 Services/RifeService.cs (InterpBitmap / Infer / RunPair /
// ToPadded / FrameFromPadded / PadAlignFor and GpuQualify finite check) and RifeModelSpec.cs.
import Foundation
import ALHCore
import ALHPixel
import ALHTimebase
import CAlhBridge

enum RifeEngineError: Error, LocalizedError {
    case modelMissing(String)
    case sessionCreateFailed(String)
    case invalidOutput(String)

    var errorDescription: String? {
        switch self {
        case .modelMissing(let name): return "缺少 RIFE 模型文件: \(name)"
        case .sessionCreateFailed(let msg): return "RIFE 网络初始化失败: \(msg)"
        case .invalidOutput(let msg): return msg
        }
    }
}

/// RIFE inference session (`is_rife = 1` registers `rife.Warp` in CAlhBridge).
/// Inputs are NCHW RGB float in [0, 1], edge-replicated padding to padAlign (32 normal, 64 half-res-flow).
final class RifeEngine {
    private let resolver: ModelFileResolver
    private let spec: RifeModelSpec
    private let planQuality: Int
    private let paramPath: String
    private let binPath: String
    private let threads: Int32

    private var gpuSession: UnsafeMutableRawPointer?
    private var cpuSession: UnsafeMutableRawPointer?
    private var preferGPU = true
    private var padAlignOverride: Int?
    var onBackendSelected: ((String) -> Void)?

    init(modelRootURL: URL?, modelIndex: Int, quality: Int, resolver: ModelFileResolver) throws {
        self.resolver = resolver
        // rifeQuality: 0 标准 / 1 快速 / 2 半分辨率光流.
        // C# RifePolicy.Plan only distinguishes quality==1 (快速); halfResFlow is a separate flag on spec.
        let halfFlow = quality == 2
        self.spec = RifeModels.Resolve(modelIndex, halfFlow)
        self.planQuality = quality == 1 ? 1 : 0

        guard let paramURL = resolver.url(for: (spec.ParamAsset as NSString).lastPathComponent, subfolder: "video") else {
            throw RifeEngineError.modelMissing((spec.ParamAsset as NSString).lastPathComponent)
        }
        guard let binURL = resolver.url(for: (spec.BinAsset as NSString).lastPathComponent, subfolder: "video") else {
            throw RifeEngineError.modelMissing((spec.BinAsset as NSString).lastPathComponent)
        }
        self.paramPath = paramURL.path
        self.binPath = binURL.path
        let defThreads = alh_ncnn_default_threads()
        self.threads = max(1, defThreads)
    }

    var modelLabel: String { spec.Label + (spec.HalfResFlow ? "（半分辨率光流）" : "") }

    deinit {
        if let s = gpuSession { alh_net_destroy(s) }
        if let s = cpuSession { alh_net_destroy(s) }
    }

    private func createSession(useGPU: Bool) -> UnsafeMutableRawPointer? {
        let gpu: Int32 = useGPU ? 1 : 0
        let fp16: Int32 = useGPU ? 1 : 0
        return paramPath.withCString { p in
            binPath.withCString { b in
                alh_net_create(p, b, threads, gpu, fp16, 1)
            }
        }
    }

    private func session() throws -> UnsafeMutableRawPointer {
        if preferGPU {
            if let s = gpuSession { return s }
            if let s = createSession(useGPU: true) {
                gpuSession = s
                onBackendSelected?("GPU (Vulkan/MoltenVK)")
                return s
            }
            preferGPU = false
        }
        if let s = cpuSession { return s }
        guard let s = createSession(useGPU: false) else {
            let msg = String(cString: alh_last_error())
            throw RifeEngineError.sessionCreateFailed(msg.isEmpty ? "无法创建 RIFE ncnn 网络" : msg)
        }
        cpuSession = s
        onBackendSelected?("CPU (ncnn fp32)")
        return s
    }

    /// RIFE interpolation of a single phase `time` in (0, 1) returning source-size RGBA8.
    func interp(_ a: PixelFrame, _ b: PixelFrame, time: Float) throws -> PixelFrame {
        if time <= 0.0001 { return a }
        if time >= 0.9999 { return b }
        let width = a.width, height = a.height
        let plan = try RifePolicy.Plan(width, height, planQuality, spec.HalfResFlow)

        var align = padAlignOverride ?? RifePolicy.PadAlignFor(spec.HalfResFlow)
        var result = try runOnce(plan: plan, align: &align, a: a, b: b, time: time)

        // C# RifeService.cs:1004-1021 — 32-align non-finite output retry with 64 alignment.
        if result == nil {
            if RifePolicy.Needs64AlignRetry(plan.W, plan.H, align) {
                align = 64
                padAlignOverride = 64
                result = try runOnce(plan: plan, align: &align, a: a, b: b, time: time)
            }
            // GPU failed or produced non-finite values: fall back to CPU session once.
            if result == nil, preferGPU {
                preferGPU = false
                result = try runOnce(plan: plan, align: &align, a: a, b: b, time: time)
            }
        }
        guard let output = result else {
            throw RifeEngineError.invalidOutput("补帧输出不合格:包含无效数值或网络推理失败")
        }
        return output
    }

    private func runOnce(plan: RifePlan, align: inout Int, a: PixelFrame, b: PixelFrame,
                         time: Float) throws -> PixelFrame? {
        let w = plan.W, h = plan.H
        let pw = (w + align - 1) / align * align
        let ph = (h + align - 1) / align * align
        let in0 = paddedNCHW(a, logicalW: w, logicalH: h, pw: pw, ph: ph)
        let in1 = paddedNCHW(b, logicalW: w, logicalH: h, pw: pw, ph: ph)
        let ts = RifePolicy.TimestepSize(pw, ph, spec.HalfResFlow)
        let plane = [Float](repeating: time, count: ts.w * ts.h)

        let net = try session()
        var ow: Int32 = 0, oh: Int32 = 0, oc: Int32 = 0
        guard let raw = in0.withUnsafeBufferPointer({ p0 in
            in1.withUnsafeBufferPointer { p1 in
                plane.withUnsafeBufferPointer { pt in
                    alh_net_run_rife(net, p0.baseAddress, Int32(pw), Int32(ph),
                                     p1.baseAddress, Int32(pw), Int32(ph),
                                     pt.baseAddress, Int32(ts.w), Int32(ts.h), &ow, &oh, &oc)
                }
            }
        }) else { return nil }
        defer { alh_free(raw) }

        let owI = Int(ow), ohI = Int(oh), ocI = Int(oc)
        guard ocI == 3, owI >= w, ohI >= h, owI > 0, ohI > 0 else { return nil }
        let planeStride = owI * ohI
        let totalFloats = planeStride * 3
        let buffer = UnsafeBufferPointer(start: raw, count: totalFloats)
        for v in buffer where !v.isFinite { return nil }

        // FrameFromPadded (RifeService.cs:1186-1204): top-left (w, h) crop, RGB NCHW * 255 rounded, A = 255.
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        pixels.withUnsafeMutableBufferPointer { dst in
            for y in 0..<h {
                let rowBase = y * owI
                for x in 0..<w {
                    let j = rowBase + x
                    let o = (y * w + x) * 4
                    let r = (buffer[j] * 255.0).rounded(.toNearestOrEven)
                    let g = (buffer[planeStride + j] * 255.0).rounded(.toNearestOrEven)
                    let bl = (buffer[planeStride * 2 + j] * 255.0).rounded(.toNearestOrEven)
                    dst[o] = UInt8(min(255, max(0, Int(r))))
                    dst[o + 1] = UInt8(min(255, max(0, Int(g))))
                    dst[o + 2] = UInt8(min(255, max(0, Int(bl))))
                }
            }
        }
        let cropped = PixelFrame(width: w, height: h, pixels: pixels)
        if w != a.width || h != a.height {
            return bilinearResize(cropped, toWidth: a.width, toHeight: a.height)
        }
        return cropped
    }

    /// RifeService.cs:1101-1155 `ToPadded` — resize to (w, h) first, then edge-replicate to (wp, hp).
    private func paddedNCHW(_ frame: PixelFrame, logicalW w: Int, logicalH h: Int, pw: Int, ph: Int) -> [Float] {
        let scaled = (frame.width != w || frame.height != h) ? bilinearResize(frame, toWidth: w, toHeight: h) : frame
        let wh = pw * ph
        var out = [Float](repeating: 0, count: wh * 3)
        out.withUnsafeMutableBufferPointer { dst in
            scaled.pixels.withUnsafeBufferPointer { src in
                for y in 0..<ph {
                    let sy = min(y, h - 1)
                    for x in 0..<pw {
                        let sx = min(x, w - 1)
                        let s = (sy * w + sx) * 4
                        let d = y * pw + x
                        dst[d] = Float(src[s]) / 255.0
                        dst[wh + d] = Float(src[s + 1]) / 255.0
                        dst[2 * wh + d] = Float(src[s + 2]) / 255.0
                    }
                }
            }
        }
        return out
    }
}
