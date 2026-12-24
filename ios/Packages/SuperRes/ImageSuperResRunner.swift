import Foundation
import CoreGraphics
import CAlhBridge
import ALHCore
import ALHPixel

/// 多块羽化线性权重混合（与 UpscaleService.BlendFeather 1:1 对应）。
public enum SRTileFeather {
    public static func blendFeather(
        pixels: inout [UInt8],
        canvasWidth: Int,
        canvasHeight: Int,
        tx0: Int, ty0: Int, tx1: Int, ty1: Int,
        seamX: Int, seamY: Int,
        oldTop: [UInt8]?,
        oldLeft: [UInt8]?
    ) {
        let w = tx1 - tx0
        let h = ty1 - ty0
        guard w > 0, h > 0, tx0 >= 0, ty0 >= 0, tx1 <= canvasWidth, ty1 <= canvasHeight else { return }
        let strideBytes = canvasWidth * 4
        let topH = oldTop != nil ? seamY - ty0 : 0
        let leftW = oldLeft != nil ? seamX - tx0 : 0
        let leftY0 = max(ty0, seamY)
        let topDen = Float(max(1, seamY - ty0))
        let leftDen = Float(max(1, seamX - tx0))

        if let top = oldTop, topH > 0 {
            let topEnd = min(ty1, seamY)
            let maxRows = top.count / (w * 4)
            if topEnd > ty0, maxRows >= (topEnd - ty0) {
                for y in ty0..<topEnd {
                    var wgt = Float(y) + 0.5 - Float(ty0)
                    wgt = wgt / topDen
                    if wgt >= 1 { continue }
                    if wgt < 0 { wgt = 0 }
                    let keep = 1 - wgt
                    let row = y * strideBytes
                    let oldRow = (y - ty0) * w * 4
                    for x in tx0..<tx1 {
                        let oldP = oldRow + (x - tx0) * 4
                        let p = row + x * 4
                        for ch in 0..<3 {
                            let v = Int(Float(pixels[p + ch]) * wgt + Float(top[oldP + ch]) * keep + 0.5)
                            pixels[p + ch] = UInt8(min(255, max(0, v)))
                        }
                        pixels[p + 3] = 255
                    }
                }
            }
        }

        if let left = oldLeft, leftW > 0 {
            let leftEndX = min(tx1, seamX)
            let maxRows = left.count / (leftW * 4)
            if leftEndX > tx0, ty1 > leftY0, maxRows >= (ty1 - leftY0) {
                for y in leftY0..<ty1 {
                    let row = y * strideBytes
                    let oldRow = (y - leftY0) * leftW * 4
                    for x in tx0..<leftEndX {
                        var wgt = (Float(x) + 0.5 - Float(tx0)) / leftDen
                        if wgt >= 1 { continue }
                        if wgt < 0 { wgt = 0 }
                        let keep = 1 - wgt
                        let oldP = oldRow + (x - tx0) * 4
                        let p = row + x * 4
                        for ch in 0..<3 {
                            let v = Int(Float(pixels[p + ch]) * wgt + Float(left[oldP + ch]) * keep + 0.5)
                            pixels[p + ch] = UInt8(min(255, max(0, v)))
                        }
                        pixels[p + 3] = 255
                    }
                }
            }
        }
    }

    public static func blendFeather(
        image: inout PixelFrame,
        tx0: Int, ty0: Int, tx1: Int, ty1: Int,
        seamX: Int, seamY: Int,
        oldTop: [UInt8]?,
        oldLeft: [UInt8]?
    ) {
        var buf = image.pixels
        blendFeather(pixels: &buf, canvasWidth: image.width, canvasHeight: image.height, tx0: tx0, ty0: ty0, tx1: tx1, ty1: ty1, seamX: seamX, seamY: seamY, oldTop: oldTop, oldLeft: oldLeft)
        image = PixelFrame(width: image.width, height: image.height, pixels: buf)
    }
}

private final class SRSessions {
    let handle: UnsafeMutableRawPointer
    let useGpu: Bool
    let fp16: Bool
    let nativeScale: Int

    init?(paramURL: URL, binURL: URL, threads: Int32, useGpu: Bool, fp16: Bool, nativeScale: Int) {
        let h = paramURL.path.withCString { pPath in
            binURL.path.withCString { bPath in
                alh_net_create(pPath, bPath, threads, useGpu ? 1 : 0, fp16 ? 1 : 0, 0)
            }
        }
        guard let h else { return nil }
        self.handle = h
        self.useGpu = useGpu
        self.fp16 = fp16
        self.nativeScale = nativeScale
    }

    deinit {
        alh_net_destroy(handle)
    }
}

private final class SRSessionPool: @unchecked Sendable {
    private let lock = NSLock()
    private var sessions: [String: SRSessions] = [:]
    private var order: [String] = []
    private let maxSessions = 2

    func obtain(key: String, factory: () -> SRSessions?) -> SRSessions? {
        lock.lock()
        if let s = sessions[key] {
            lock.unlock()
            return s
        }
        lock.unlock()

        guard let created = factory() else { return nil }

        lock.lock()
        if let existing = sessions[key] {
            lock.unlock()
            return existing
        }
        while sessions.count >= maxSessions, !order.isEmpty {
            let victim = order.removeFirst()
            sessions.removeValue(forKey: victim)
        }
        sessions[key] = created
        order.append(key)
        lock.unlock()
        return created
    }
}

private final class SRModelLocator: @unchecked Sendable {
    private let lock = NSLock()
    private var maps: [String: [String: URL]] = [:]
    private let rootURL: URL?
    private let fallbackToBundleSearch: Bool

    init(rootURL: URL?) {
        self.rootURL = rootURL
        self.fallbackToBundleSearch = (rootURL == nil)
    }

    func url(for filename: String) -> URL? {
        if let rootURL {
            let directCandidates = [
                rootURL.appendingPathComponent("upx").appendingPathComponent(filename),
                rootURL.appendingPathComponent(filename),
            ]
            for c in directCandidates where FileManager.default.fileExists(atPath: c.path) {
                return c
            }
        }
        return directoryMap()[filename]
    }

    private func directoryMap() -> [String: URL] {
        let key = rootURL?.path ?? "__bundle__"
        lock.lock()
        if let cached = maps[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var found: [String: URL] = [:]
        var roots: [URL] = []
        if let rootURL { roots.append(rootURL) } else if fallbackToBundleSearch {
            if let res = Bundle.main.resourceURL { roots.append(res) }
            roots.append(Bundle.main.bundleURL)
        }
        for root in roots {
            if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for case let fileURL as URL in enumerator {
                    guard !fileURL.hasDirectoryPath else { continue }
                    let name = fileURL.lastPathComponent
                    if found[name] == nil { found[name] = fileURL }
                }
            }
        }
        lock.lock()
        maps[key] = found
        lock.unlock()
        return found
    }
}

private struct SRGraphChoice {
    let paramFilename: String
    let binFilename: String
    let nativeScale: Int
    let useX2: Bool
    let general2x: Bool
}

private final class SRSessionBox {
    var session: SRSessions
    init(_ session: SRSessions) { self.session = session }
}

public final class ImageSuperResRunner: @unchecked Sendable {
    private let modelRootURL: URL?
    private let preferGpu: Bool
    private let pool = SRSessionPool()
    private let locator: SRModelLocator
    private static let defaultThreads: Int32 = alh_ncnn_default_threads()

    public init(modelRootURL: URL? = nil, preferGpu: Bool = true) {
        self.modelRootURL = modelRootURL
        self.preferGpu = preferGpu
        self.locator = SRModelLocator(rootURL: modelRootURL)
    }

    private func log(_ text: String, job: JobContext?) {
        if let job {
            job.log(text)
        } else {
            LogStore.shared.log(text)
        }
    }

    private static func makeGraphChoice(model: SRModelSpec, scale: Int, params: ImageSRParameters) -> SRGraphChoice {
        let s = min(4.0, max(1.0, Double(scale)))
        let general2x = params.isVideoContext && model.key == "general-x4v3" && s == 2.0
        let useX2 = general2x || (!params.preferNative4x && abs(s - 2.0) < 1e-6 && !model.x2ParamFilename.isEmpty)
        let param = general2x ? SRModelTable.generalVideoX2Param : (useX2 ? model.x2ParamFilename : model.paramFilename)
        let bin = (useX2 && !general2x) ? model.x2BinFilename : model.binFilename
        let nativeScale = useX2 ? 2 : model.nativeScale
        return SRGraphChoice(paramFilename: param, binFilename: bin, nativeScale: nativeScale, useX2: useX2, general2x: general2x)
    }

    private func obtainSession(model: SRModelSpec, graph: SRGraphChoice, forceCpu: Bool) -> (session: SRSessions, paramURL: URL, binURL: URL)? {
        guard let paramURL = locator.url(for: graph.paramFilename) else {
            LogStore.shared.log("缺少超分参数文件: \(graph.paramFilename)")
            return nil
        }
        guard let binURL = locator.url(for: graph.binFilename) else {
            LogStore.shared.log("缺少超分权重文件: \(graph.binFilename)")
            return nil
        }
        let canUseGpu: Bool = {
            if forceCpu || !preferGpu { return false }
            if alh_ncnn_gpu_count() > 0 { return true }
            return alh_ncnn_init_gpu() > 0
        }()
        let candidates: [(Bool, Bool)] = canUseGpu ? [(true, true), (false, false)] : [(false, false)]
        for (gpu, fp16) in candidates {
            let key = "\(paramURL.path)|\(binURL.path)|\(gpu ? 1 : 0)|\(fp16 ? 1 : 0)"
            if let s = pool.obtain(key: key, factory: {
                SRSessions(paramURL: paramURL, binURL: binURL, threads: Self.defaultThreads, useGpu: gpu, fp16: fp16, nativeScale: graph.nativeScale)
            }) {
                return (s, paramURL, binURL)
            }
            if gpu {
                let err = String(cString: alh_last_error())
                LogStore.shared.log("超分 GPU 会话创建失败，尝试 CPU 回退: \(err)")
            }
        }
        return nil
    }

    public func previewBlurPlan(_ input: PixelFrame, params: ImageSRParameters) -> BlurPlanSummary {
        let model = SRModelTable.specs[min(SRModelTable.specs.count - 1, max(0, params.modelIndex))]
        let graph = Self.makeGraphChoice(model: model, scale: params.scale, params: params)
        let req = min(max(Double(params.scale), 1.0), Double(graph.nativeScale))
        let mode = BlurRepairMode.from(settingsValue: params.blurMode)
        let gray = BlurPreScalePolicy.toGray8(input)
        let stats = mode == .auto ? BlurPreScalePolicy.estimateEdge(gray: gray, width: input.width, height: input.height) : EdgeStats()
        let edge = mode == .auto ? stats.edgeWidth : 0.0
        let plan = BlurPreScalePolicy.plan(srcW: input.width, srcH: input.height, requestedScale: req, mode: mode, edgeWidth: edge)
        return BlurPlanSummary(
            edgeP97: stats.p97,
            qualityLevel: plan.severity.title,
            preScale: plan.preScale,
            plannedWidth: plan.outputWidth,
            plannedHeight: plan.outputHeight
        )
    }

    public static func applyEnhance(_ input: PixelFrame, params: ImageSRParameters, progress: ((Double, String) -> Void)? = nil) -> PixelFrame {
        ImageEnhance.applyEnhance(input, params: params, progress: progress)
    }

    public func upscale(_ input: PixelFrame, params: ImageSRParameters, job: JobContext? = nil, progress: @escaping @Sendable (Double, String) -> Void = { _, _ in }) async throws -> ImageSRItemResult {
        try Task.checkCancellation()
        try job?.checkpoint()
        guard input.width > 0, input.height > 0 else { throw SRRunnerError.invalidInputSize }

        let model = SRModelTable.specs[min(SRModelTable.specs.count - 1, max(0, params.modelIndex))]
        let graph = Self.makeGraphChoice(model: model, scale: params.scale, params: params)
        guard let resolved = obtainSession(model: model, graph: graph, forceCpu: false) else {
            let missingParam = locator.url(for: graph.paramFilename) == nil ? graph.paramFilename : nil
            let missingBin = locator.url(for: graph.binFilename) == nil ? graph.binFilename : nil
            if let m = missingParam { throw SRRunnerError.modelFileMissing(m) }
            if let m = missingBin { throw SRRunnerError.modelFileMissing(m) }
            let detail = String(cString: alh_last_error())
            throw SRRunnerError.sessionCreateFailed(detail.isEmpty ? "未知错误" : detail)
        }

        let sessionBox = SRSessionBox(resolved.session)
        let paramURL = resolved.paramURL
        let binURL = resolved.binURL

        func report(_ pct: Double, _ msg: String) {
            progress(pct, msg)
            job?.report(progress: min(1.0, max(0.0, pct / 100.0)), message: msg)
        }

        log("超分开始: 输入 \(input.width)×\(input.height) · 模型 \(model.label)(ncnn) · 请求 \(params.scale)× · 图 \(graph.paramFilename)", job: job)

        let req = min(max(Double(params.scale), 1.0), Double(graph.nativeScale))
        let mode = BlurRepairMode.from(settingsValue: params.blurMode)
        var plan: BlurPlan? = nil
        if mode != .off {
            let edge = mode == .auto ? BlurPreScalePolicy.estimateBlurWidth(gray: BlurPreScalePolicy.toGray8(input), width: input.width, height: input.height) : 0.0
            try job?.checkpoint()
            let p = BlurPreScalePolicy.plan(srcW: input.width, srcH: input.height, requestedScale: req, mode: mode, edgeWidth: edge)
            plan = p
            log("模糊检测: E=\(String(format: "%.1f", p.edgeWidthPx))px · 模式=\(mode.title) · 严重度=\(p.severity.title) · 两步法=\(p.usesTwoStep) · 输出 \(p.outputWidth)×\(p.outputHeight)", job: job)
            log(p.message, job: job)
        }

        let finalImage: PixelFrame
        let totalTiles: Int
        let effectiveScale: Double

        if let plan, plan.applyPreScale {
            let stepText = plan.step2Enabled
                ? "；Step2 \(String(format: "%.2g", plan.step2Scale))× → \(plan.outputWidth)×\(plan.outputHeight)"
                : "（单步完成）"
            log("糊图修复执行: 原图 \(input.width)×\(input.height) → 预缩 \(plan.preScaleInputWidth)×\(plan.preScaleInputHeight) → 4× 模型输出 \(plan.step1ModelWidth)×\(plan.step1ModelHeight) → 修清 \(plan.step1OutputWidth)×\(plan.step1OutputHeight)\(stepText)", job: job)
            report(3, "输出 \(plan.outputWidth)×\(plan.outputHeight)")

            var smallPixels = SRResize.resize(input, toWidth: plan.preScaleInputWidth, toHeight: plan.preScaleInputHeight, opaque: true).pixels
            if plan.mode == .auto && !model.residualAdd && !ImageEnhance.hasTransparency(input) {
                let sw = plan.preScaleInputWidth, sh = plan.preScaleInputHeight
                var g = [UInt8](repeating: 0, count: sw * sh)
                for i in 0..<(sw * sh) {
                    g[i] = UInt8((Int(smallPixels[i * 4]) * 77 + Int(smallPixels[i * 4 + 1]) * 150 + Int(smallPixels[i * 4 + 2]) * 29) >> 8)
                }
                BlurPreScalePolicy.restoreLuma(pixels: &smallPixels, width: sw, height: sh, gray: g)
            }
            let small = PixelFrame(width: plan.preScaleInputWidth, height: plan.preScaleInputHeight, pixels: smallPixels)
            let step1Result = try runCoreInner(
                src: small,
                targetW: plan.step1OutputWidth,
                targetH: plan.step1OutputHeight,
                nativeScale: graph.nativeScale,
                model: model,
                paramURL: paramURL,
                binURL: binURL,
                sessionBox: sessionBox,
                params: params,
                skipEnhance: true,
                alphaRef: nil,
                job: job,
                report: report
            )
            var current = step1Result.frame
            var tiles = step1Result.tileCount

            if plan.step2Enabled {
                try job?.checkpoint()
                let step2Result = try runCoreInner(
                    src: current,
                    targetW: plan.outputWidth,
                    targetH: plan.outputHeight,
                    nativeScale: graph.nativeScale,
                    model: model,
                    paramURL: paramURL,
                    binURL: binURL,
                    sessionBox: sessionBox,
                    params: params,
                    skipEnhance: true,
                    alphaRef: nil,
                    job: job,
                    report: report
                )
                current = step2Result.frame
                tiles += step2Result.tileCount
            }

            finalImage = ImageEnhance.applyEnhance(
                current,
                denoise: params.denoise, clarity: params.clarity, sharpen: params.sharpen,
                unsharp: params.unsharp, dehaze: params.dehaze, detail: params.detail, deblur: params.deblur,
                alphaRef: ImageEnhance.hasTransparency(input) ? input : nil,
                progress: { p, m in report(p, m) }
            )
            totalTiles = tiles
            effectiveScale = plan.outputScale
            log("糊图修复完成: 输出 \(finalImage.width)×\(finalImage.height)（模型 \(model.label)）", job: job)
        } else {
            let num = BlurPreScalePolicy.effectiveScale(srcW: input.width, srcH: input.height, scale: req, maxOutputSide: BlurPreScalePolicy.maxOutputSide)
            let size = BlurPreScalePolicy.outSize(sw: input.width, sh: input.height, scale: num)
            if num > 1.0 {
                log("输出尺寸: \(size.w)×\(size.h) · 模型 \(graph.nativeScale)x", job: job)
                report(3, "输出 \(size.w)×\(size.h)")
            }
            let alphaRef = (ImageEnhance.hasTransparency(input) ? input : nil)
            let result = try runCoreInner(
                src: input,
                targetW: size.w,
                targetH: size.h,
                nativeScale: graph.nativeScale,
                model: model,
                paramURL: paramURL,
                binURL: binURL,
                sessionBox: sessionBox,
                params: params,
                skipEnhance: false,
                alphaRef: alphaRef,
                job: job,
                report: report
            )
            finalImage = result.frame
            totalTiles = result.tileCount
            effectiveScale = num
        }

        try job?.checkpoint()
        report(99, "保存…")
        report(100, "完成")
        log("超分完成: 输出 \(finalImage.width)×\(finalImage.height)（模型 \(model.label)，共 \(totalTiles) 块）", job: job)
        return ImageSRItemResult(
            image: finalImage,
            outputWidth: finalImage.width,
            outputHeight: finalImage.height,
            requestedScale: params.scale,
            effectiveScale: effectiveScale,
            tileCount: totalTiles,
            usedModelLabel: model.label
        )
    }

    // MARK: - Core tiled execution

    private func defaultTileInputCap() -> Int {
        // iOS 内存保护下取 256~384（上游 DeviceCapabilities.TileInput 同级默认值）。
        ProcessInfo.processInfo.physicalMemory >= (4 << 30) ? 384 : 256
    }

    private func runCoreInner(
        src: PixelFrame,
        targetW item: Int,
        targetH item2: Int,
        nativeScale: Int,
        model: SRModelSpec,
        paramURL: URL,
        binURL: URL,
        sessionBox: SRSessionBox,
        params: ImageSRParameters,
        skipEnhance: Bool,
        alphaRef: PixelFrame?,
        job: JobContext?,
        report: @escaping (Double, String) -> Void
    ) throws -> (frame: PixelFrame, tileCount: Int) {
        let width = src.width
        let height = src.height
        let hasAlpha = ImageEnhance.hasTransparency(src)

        var cap = defaultTileInputCap()
        if model.tileInputCap > 0 { cap = min(cap, model.tileInputCap) }
        // 上游 CPU 非平衡分块 tileW = tileInput（balance = cpuPool || (adreno && !residualAdd) 为 false）。
        let tileInput = cap
        let margin = model.key == "animevideov3" ? 24 : 32
        let effTileW = max(tileInput, 2 * margin + 16)
        let effTileH = max(tileInput, 2 * margin + 16)

        let stepX = effTileW - 2 * margin
        let stepY = effTileH - 2 * margin
        let num2 = width <= effTileW ? 1 : 1 + (width - effTileW + stepX - 1) / stepX
        let num3 = height <= effTileH ? 1 : 1 + (height - effTileH + stepY - 1) / stepY
        let num4 = num2 * num3

        var residNetW = 0
        var residNetH = 0
        if model.residualAdd {
            let prepad = max(0, model.prepad)
            let maxRawW = min(width, tileInput)
            let maxRawH = min(height, tileInput)
            residNetW = maxRawW + prepad * 2 + (maxRawW & 1)
            residNetH = maxRawH + prepad * 2 + (maxRawH & 1)
        }

        if num4 > 1 {
            log("大图分块: \(num2)×\(num3)=\(num4) 块(\(effTileW)×\(effTileH),手机内存保护)", job: job)
        }

        let num5 = Double(item) / Double(width)
        let num6 = Double(item2) / Double(height)
        var canvas = [UInt8](repeating: 255, count: item * item2 * 4)

        func captureRect(x: Int, y: Int, w: Int, h: Int) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: w * h * 4)
            guard w > 0, h > 0, x >= 0, y >= 0, x + w <= item, y + h <= item2 else { return out }
            for row in 0..<h {
                let s = ((y + row) * item + x) * 4
                let d = row * w * 4
                out[d..<(d + w * 4)] = canvas[s..<(s + w * 4)]
            }
            return out
        }

        var num7 = 0
        var completedTiles = 0
        for i in 0..<num3 {
            for j in 0..<num2 {
                try job?.checkpoint()
                try Task.checkCancellation()

                let num8 = j * stepX
                let num9 = i * stepY
                let num10 = min(effTileW, width - num8)
                let num11 = min(effTileH, height - num9)
                let tilePct = num4 == 1 ? 50.0 : Double(5 + Int(85.0 * Double(num7) / Double(num4)))
                let tileMsg = num4 == 1 ? "超分中" : "分块 \(min(num7 + 1, num4))/\(num4)"
                report(tilePct, tileMsg)

                var subPixels = [UInt8](repeating: 0, count: num10 * num11 * 4)
                for row in 0..<num11 {
                    let sIdx = ((num9 + row) * width + num8) * 4
                    let dIdx = row * num10 * 4
                    subPixels[dIdx..<(dIdx + num10 * 4)] = src.pixels[sIdx..<(sIdx + num10 * 4)]
                }
                let tileSrc = PixelFrame(width: num10, height: num11, pixels: subPixels)

                let tileOut: PixelFrame
                if model.residualAdd {
                    tileOut = try runResidualTile(
                        tile: tileSrc,
                        model: model,
                        nativeScale: graphNativeScaleForResidual(nativeScale),
                        netW: residNetW,
                        netH: residNetH,
                        paramURL: paramURL,
                        binURL: binURL,
                        sessionBox: sessionBox,
                        job: job
                    )
                } else {
                    tileOut = try runPlainTile(
                        tile: tileSrc,
                        nativeScale: nativeScale,
                        paramURL: paramURL,
                        binURL: binURL,
                        sessionBox: sessionBox,
                        job: job
                    )
                }
                completedTiles += 1

                let num12 = j != 0 ? margin : 0
                let num13 = i != 0 ? margin : 0
                let num14 = j == num2 - 1 ? num10 : num10 - margin
                let num15 = i == num3 - 1 ? num11 : num11 - margin
                let num16 = num14 - num12
                let num17 = num15 - num13
                if num16 <= 0 || num17 <= 0 {
                    num7 += 1
                    continue
                }

                let num22 = margin == 24 ? 4 : 8
                let featherSrcX = (num4 > 1 && j > 0) ? min(margin, max(1, Int(ceil(32.0 / max(0.001, num5))))) : 0
                let featherSrcY = (num4 > 1 && i > 0) ? min(margin, max(1, Int(ceil(32.0 / max(0.001, num6))))) : 0
                let padL = max(num22, featherSrcX)
                let padT = max(num22, featherSrcY)
                let num23 = max(0, num12 - padL)
                let num24 = max(0, num13 - padT)
                let num25 = min(num10, num14 + num22)
                let num26 = min(num11, num15 + num22)
                let num27 = Int((Double(num8 + num23) * num5).rounded(.toNearestOrEven))
                let num28 = Int((Double(num9 + num24) * num6).rounded(.toNearestOrEven))
                let num29 = Int((Double(num8 + num25) * num5).rounded(.toNearestOrEven))
                let num30 = Int((Double(num9 + num26) * num6).rounded(.toNearestOrEven))
                let seamX = (num4 > 1 && j > 0) ? Int((Double(num8 + num12) * num5).rounded(.toNearestOrEven)) : num27
                let seamY = (num4 > 1 && i > 0) ? Int((Double(num9 + num13) * num6).rounded(.toNearestOrEven)) : num28

                var oldTop: [UInt8]? = nil
                var oldLeft: [UInt8]? = nil
                if num4 > 1 {
                    let topBandH = seamY - num28
                    if topBandH > 0 && num29 > num27 {
                        oldTop = captureRect(x: num27, y: num28, w: num29 - num27, h: topBandH)
                    }
                    let leftBandW = seamX - num27
                    let leftBandY = max(num28, seamY)
                    let leftBandH = num30 - leftBandY
                    if leftBandW > 0 && leftBandH > 0 {
                        oldLeft = captureRect(x: num27, y: leftBandY, w: leftBandW, h: leftBandH)
                    }
                }

                let patchW = num29 - num27
                let patchH = num30 - num28
                if patchW > 0 && patchH > 0 {
                    let patch = SRResize.resample(
                        src: tileOut,
                        srcX0: num23 * nativeScale,
                        srcY0: num24 * nativeScale,
                        srcW: (num25 - num23) * nativeScale,
                        srcH: (num26 - num24) * nativeScale,
                        dstW: patchW,
                        dstH: patchH,
                        opaque: true
                    )
                    for row in 0..<patchH where (num28 + row) < item2 {
                        let dy = num28 + row
                        guard dy >= 0, num27 >= 0, num27 + patchW <= item else { continue }
                        let s = row * patchW * 4
                        let d = (dy * item + num27) * 4
                        canvas[d..<(d + patchW * 4)] = patch.pixels[s..<(s + patchW * 4)]
                    }
                    SRTileFeather.blendFeather(
                        pixels: &canvas,
                        canvasWidth: item,
                        canvasHeight: item2,
                        tx0: num27, ty0: num28, tx1: num29, ty1: num30,
                        seamX: seamX, seamY: seamY,
                        oldTop: oldTop, oldLeft: oldLeft
                    )
                }

                num7 += 1
                if num4 > 1 {
                    report(Double(5 + Int(85.0 * Double(num7) / Double(num4))), "分块 \(num7)/\(num4)")
                }
            }
        }

        var bmp = PixelFrame(width: item, height: item2, pixels: canvas)
        if bmp.width != item || bmp.height != item2 {
            bmp = SRResize.resize(bmp, toWidth: item, toHeight: item2, opaque: true)
        }
        if skipEnhance {
            return (bmp, completedTiles)
        }
        let enhanced = ImageEnhance.applyEnhance(
            bmp,
            denoise: params.denoise, clarity: params.clarity, sharpen: params.sharpen,
            unsharp: params.unsharp, dehaze: params.dehaze, detail: params.detail, deblur: params.deblur,
            alphaRef: alphaRef ?? (hasAlpha ? src : nil),
            progress: { p, m in report(p, m) }
        )
        return (enhanced, completedTiles)
    }

    private func graphNativeScaleForResidual(_ nativeScale: Int) -> Int { max(4, nativeScale) }

    // MARK: - Inference

    private func runNCHWRaw(session: SRSessions, planes: [Float], w: Int, h: Int) -> (values: [Float], w: Int, h: Int, c: Int)? {
        var ow: Int32 = 0
        var oh: Int32 = 0
        var oc: Int32 = 0
        let ptr = planes.withUnsafeBufferPointer { buf -> UnsafeMutablePointer<Float>? in
            alh_net_run_nchw(session.handle, buf.baseAddress, Int32(w), Int32(h), 3, &ow, &oh, &oc)
        }
        guard let p = ptr else { return nil }
        defer { alh_free(p) }
        let count = Int(ow) * Int(oh) * Int(oc)
        guard count > 0, ow > 0, oh > 0, oc > 0 else { return nil }
        let values = Array(UnsafeBufferPointer(start: p, count: count))
        return (values, Int(ow), Int(oh), Int(oc))
    }

    private func runPlainTileOnce(tile: PixelFrame, nativeScale: Int, session: SRSessions) -> PixelFrame? {
        let w = tile.width, h = tile.height
        var input = [Float](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) {
            input[i] = Float(tile.pixels[i * 4]) / 255.0
            input[w * h + i] = Float(tile.pixels[i * 4 + 1]) / 255.0
            input[2 * w * h + i] = Float(tile.pixels[i * 4 + 2]) / 255.0
        }
        guard let out = runNCHWRaw(session: session, planes: input, w: w, h: h),
              out.c == 3, out.w == w * nativeScale, out.h == h * nativeScale else { return nil }
        var bytes = [UInt8](repeating: 255, count: out.w * out.h * 4)
        let plane = out.w * out.h
        for i in 0..<plane {
            let r = out.values[i] * 255.0
            let g = out.values[plane + i] * 255.0
            let b = out.values[2 * plane + i] * 255.0
            if r.isNaN || g.isNaN || b.isNaN || r.isInfinite || g.isInfinite || b.isInfinite { return nil }
            bytes[i * 4] = UInt8(min(255, max(0, Int(r.rounded(.toNearestOrEven)))))
            bytes[i * 4 + 1] = UInt8(min(255, max(0, Int(g.rounded(.toNearestOrEven)))))
            bytes[i * 4 + 2] = UInt8(min(255, max(0, Int(b.rounded(.toNearestOrEven)))))
        }
        return PixelFrame(width: out.w, height: out.h, pixels: bytes)
    }

    private func runPlainTile(tile: PixelFrame, nativeScale: Int, paramURL: URL, binURL: URL, sessionBox: SRSessionBox, job: JobContext?) throws -> PixelFrame {
        try job?.checkpoint()
        if let first = runPlainTileOnce(tile: tile, nativeScale: nativeScale, session: sessionBox.session) {
            return first
        }
        guard sessionBox.session.useGpu else {
            throw SRRunnerError.inferenceFailed("输出形状异常或推理返回空（期望 \(tile.width * nativeScale)×\(tile.height * nativeScale)×3）")
        }
        log("超分 GPU 实际分块推理失败，切换 CPU 重算当前块", job: job)
        if let cpuS = pool.obtain(key: "\(paramURL.path)|\(binURL.path)|0|0", factory: {
            SRSessions(paramURL: paramURL, binURL: binURL, threads: Self.defaultThreads, useGpu: false, fp16: false, nativeScale: sessionBox.session.nativeScale)
        }) {
            sessionBox.session = cpuS
            try job?.checkpoint()
            if let retry = runPlainTileOnce(tile: tile, nativeScale: nativeScale, session: sessionBox.session) {
                return retry
            }
        }
        throw SRRunnerError.inferenceFailed("CPU 回退后输出仍异常（期望 \(tile.width * nativeScale)×\(tile.height * nativeScale)×3）")
    }

    private func runResidualTile(tile: PixelFrame, model: SRModelSpec, nativeScale: Int, netW: Int, netH: Int, paramURL: URL, binURL: URL, sessionBox: SRSessionBox, job: JobContext?) throws -> PixelFrame {
        let w = tile.width, h = tile.height
        let prepad = max(0, model.prepad)
        let padL = prepad
        let padT = prepad
        let padR = prepad + (w & 1)
        let padB = prepad + (h & 1)
        let pw = w + padL + padR
        let ph = h + padT + padB
        var runW = max(pw, netW)
        var runH = max(ph, netH)
        if (runW & 1) != 0 { runW += 1 }
        if (runH & 1) != 0 { runH += 1 }

        if w < 20 || h < 20 {
            log("Real-CUGAN 输入块 \(w)×\(h) 小于 20px，按 reflect101 镜像预填充处理", job: job)
        }

        let rawPlane = w * h
        var raw = [Float](repeating: 0, count: rawPlane * 3)
        for i in 0..<rawPlane {
            raw[i] = Float(tile.pixels[i * 4]) / 255.0
            raw[rawPlane + i] = Float(tile.pixels[i * 4 + 1]) / 255.0
            raw[2 * rawPlane + i] = Float(tile.pixels[i * 4 + 2]) / 255.0
        }

        var xmap = [Int](repeating: 0, count: runW)
        var ymap = [Int](repeating: 0, count: runH)
        for x in 0..<runW { xmap[x] = Self.reflect101Index(x - padL, w) }
        for y in 0..<runH { ymap[y] = Self.reflect101Index(y - padT, h) }

        let padPlane = runW * runH
        var padded = [Float](repeating: 0, count: padPlane * 3)
        for y in 0..<runH {
            let srcRow = ymap[y] * w
            let dstRow = y * runW
            for x in 0..<runW {
                let sx = xmap[x]
                let si = srcRow + sx
                let di = dstRow + x
                padded[di] = raw[si]
                padded[padPlane + di] = raw[rawPlane + si]
                padded[2 * padPlane + di] = raw[2 * rawPlane + si]
            }
        }

        func tryRun(_ session: SRSessions) -> PixelFrame? {
            guard let out = runNCHWRaw(session: session, planes: padded, w: runW, h: runH),
                  out.c == 3, out.w >= w * 4, out.h >= h * 4 else { return nil }
            let need = out.w * out.h
            for i in 0..<need where !out.values[i].isFinite || !out.values[need + i].isFinite || !out.values[2 * need + i].isFinite {
                return nil
            }
            return Self.composeCuganResidual(rawPlanes: raw, rawWidth: w, rawHeight: h, residual: out.values, residualWidth: out.w, residualHeight: out.h)
        }

        try job?.checkpoint()
        if let first = tryRun(sessionBox.session) { return first }
        guard sessionBox.session.useGpu else {
            throw SRRunnerError.inferenceFailed("Real-CUGAN 输出尺寸异常（输入块 \(w)×\(h)，预填充 \(pw)×\(ph)，期望至少 \(w * 4)×\(h * 4)）")
        }
        log("Real-CUGAN GPU 分块推理失败，切换 CPU 重算当前块", job: job)
        if let cpuS = pool.obtain(key: "\(paramURL.path)|\(binURL.path)|0|0", factory: {
            SRSessions(paramURL: paramURL, binURL: binURL, threads: Self.defaultThreads, useGpu: false, fp16: false, nativeScale: sessionBox.session.nativeScale)
        }) {
            sessionBox.session = cpuS
            try job?.checkpoint()
            if let retry = tryRun(sessionBox.session) { return retry }
        }
        throw SRRunnerError.inferenceFailed("Real-CUGAN CPU 回退后输出仍异常")
    }

    private static func reflect101Index(_ i: Int, _ n: Int) -> Int {
        if n <= 1 { return 0 }
        let period = 2 * (n - 1)
        var m = i % period
        if m < 0 { m += period }
        if m >= n { m = period - m }
        return m
    }

    /// 与上游 ComposeCuganResidual 1:1：raw 最近邻 4× 上采样加模型残差 Δ（取左上 4w×4h），
    /// clamp(raw + residual, 0, 1)，byte = floor(v*255 + 0.5)（上限 255）。
    public static func composeCuganResidual(rawPlanes: [Float], rawWidth: Int, rawHeight: Int, residual: [Float], residualWidth: Int, residualHeight: Int) -> PixelFrame {
        let w = rawWidth, h = rawHeight
        let ow = w * 4, oh = h * 4
        let rawPlane = w * h
        let resPlane = residualWidth * residualHeight
        var out = [UInt8](repeating: 255, count: ow * oh * 4)
        guard residualWidth >= ow, residualHeight >= oh, rawPlanes.count >= rawPlane * 3, residual.count >= resPlane * 3 else { return PixelFrame(width: ow, height: oh, pixels: out) }

        for y in 0..<oh {
            let sy = y >> 2
            let rawRow = sy * w
            let resRow = y * residualWidth
            for x in 0..<ow {
                let sx = x >> 2
                let ri = resRow + x
                let si = rawRow + sx
                var rv = rawPlanes[si] + residual[ri]
                var gv = rawPlanes[rawPlane + si] + residual[resPlane + ri]
                var bv = rawPlanes[2 * rawPlane + si] + residual[2 * resPlane + ri]
                if !rv.isFinite { rv = 0 }
                if !gv.isFinite { gv = 0 }
                if !bv.isFinite { bv = 0 }
                if rv < 0 { rv = 0 } else if rv > 1 { rv = 1 }
                if gv < 0 { gv = 0 } else if gv > 1 { gv = 1 }
                if bv < 0 { bv = 0 } else if bv > 1 { bv = 1 }
                let p = (y * ow + x) * 4
                out[p] = UInt8(min(255, Int(floor(rv * 255.0 + 0.5))))
                out[p + 1] = UInt8(min(255, Int(floor(gv * 255.0 + 0.5))))
                out[p + 2] = UInt8(min(255, Int(floor(bv * 255.0 + 0.5))))
                out[p + 3] = 255
            }
        }
        return PixelFrame(width: ow, height: oh, pixels: out)
    }
}
