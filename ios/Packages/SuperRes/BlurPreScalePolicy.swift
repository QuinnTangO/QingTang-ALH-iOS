import Foundation
import ALHPixel

/// 上游 BlurPreScalePolicy.cs（ALH-Pro-Mobile v1.1.0）的逐行 Swift 移植。
public enum BlurPreScalePolicy {
    public static let maxPreviewSide = 1024
    public static let modelNativeScale = 4.0
    public static let blurryEdgeThresholdPx = 6.0
    public static let mildEdgeThresholdPx = 3.1
    public static let minOriginalShortSideForAuto = 128
    public static let minPostPreScaleShortSideForAuto = 96
    public static let maxOutputSide = 4096
    public static let maxOutputPixels: Int64 = 41_943_040
    public static let composeBudgetBytes: Int64 = 167_772_160
    public static let maxInputSide = 4096

    private static let previewRadius = 3
    private static let gmHistogramBins = 4096
    private static let gmHistogramScale: Float = Float(gmHistogramBins) / 1500.0
    private static let gaussian7Sigma1: [Float] = [
        0.00443305, 0.05400558, 0.24203623, 0.39905028, 0.24203623, 0.05400558, 0.00443305,
    ]
    private static let kernel7x7: [Float] = {
        var k = [Float](repeating: 0, count: 49)
        for y in 0..<7 {
            for x in 0..<7 {
                k[y * 7 + x] = gaussian7Sigma1[y] * gaussian7Sigma1[x]
            }
        }
        return k
    }()

    /// BT.601 整数灰度，与 UpscaleService.ToGray8 完全一致：((r*77 + g*150 + b*29) >> 8)。
    public static func toGray8(_ image: PixelFrame) -> [UInt8] {
        let n = image.width * image.height
        var gray = [UInt8](repeating: 0, count: n)
        let p = image.pixels
        for i in 0..<n {
            gray[i] = UInt8((Int(p[i * 4]) * 77 + Int(p[i * 4 + 1]) * 150 + Int(p[i * 4 + 2]) * 29) >> 8)
        }
        return gray
    }

    private static func reflect101(_ i: Int, _ n: Int) -> Int {
        if n <= 1 { return 0 }
        let period = 2 * (n - 1)
        var m = i % period
        if m < 0 { m += period }
        if m >= n { m = period - m }
        return m
    }

    public static func estimateEdge(_ image: PixelFrame) -> EdgeStats {
        estimateEdge(gray: toGray8(image), width: image.width, height: image.height)
    }

    public static func estimateBlurWidth(gray: [UInt8], width: Int, height: Int) -> Double {
        estimateEdge(gray: gray, width: width, height: height).edgeWidth
    }

    public static func estimateEdge(gray: [UInt8], width: Int, height: Int) -> EdgeStats {
        if width <= 0 || height <= 0 || width > 65535 || height > 65535 { return EdgeStats() }
        guard gray.count >= width * height else { return EdgeStats() }

        var pw = width
        var ph = height
        let maxSide = max(width, height)
        if maxSide > maxPreviewSide {
            let s = Double(maxPreviewSide) / Double(maxSide)
            pw = min(maxPreviewSide, max(1, Int((Double(width) * s).rounded(.toNearestOrEven))))
            ph = min(maxPreviewSide, max(1, Int((Double(height) * s).rounded(.toNearestOrEven))))
        }

        let n = pw * ph
        let r = previewRadius
        let ps = pw + r * 2
        let paddedHeight = ph + r * 2
        let paddedLen = ps * paddedHeight

        var xMap = [Int](repeating: 0, count: ps)
        var yMap = [Int](repeating: 0, count: paddedHeight)
        for x in 0..<ps { xMap[x] = reflect101(x - r, pw) }
        for y in 0..<paddedHeight { yMap[y] = reflect101(y - r, ph) }

        var src = [Float](repeating: 0, count: n)
        if pw == width && ph == height {
            for i in 0..<n { src[i] = Float(gray[i]) }
        } else {
            let scaleX = Double(width) / Double(pw)
            let scaleY = Double(height) / Double(ph)
            var x0s = [Int](repeating: 0, count: pw)
            var x1s = [Int](repeating: 0, count: pw)
            var txs = [Float](repeating: 0, count: pw)
            for x in 0..<pw {
                var fx = (Double(x) + 0.5) * scaleX - 0.5
                if fx < 0 { fx = 0 }
                if fx > Double(width - 1) { fx = Double(width - 1) }
                let x0 = Int(fx)
                let x1 = x0 + 1 < width ? x0 + 1 : x0
                x0s[x] = x0
                x1s[x] = x1
                txs[x] = Float(fx - Double(x0))
            }
            for y in 0..<ph {
                var fy = (Double(y) + 0.5) * scaleY - 0.5
                if fy < 0 { fy = 0 }
                if fy > Double(height - 1) { fy = Double(height - 1) }
                let y0 = Int(fy)
                let y1 = y0 + 1 < height ? y0 + 1 : y0
                let ty = Float(fy - Double(y0))
                let row0 = y0 * width
                let row1 = y1 * width
                let dstRow = y * pw
                for x in 0..<pw {
                    let x0 = x0s[x]
                    let x1 = x1s[x]
                    let tx = txs[x]
                    let v00 = Float(gray[row0 + x0])
                    let v10 = Float(gray[row0 + x1])
                    let v01 = Float(gray[row1 + x0])
                    let v11 = Float(gray[row1 + x1])
                    let top = v00 + (v10 - v00) * tx
                    let bot = v01 + (v11 - v01) * tx
                    src[dstRow + x] = top + (bot - top) * ty
                }
            }
        }

        func fillPadded(_ values: [Float]) -> [Float] {
            var pad = [Float](repeating: 0, count: paddedLen)
            for y in 0..<paddedHeight {
                let srcRow = yMap[y] * pw
                let dstRow = y * ps
                for x in 0..<ps {
                    pad[dstRow + x] = values[srcRow + xMap[x]]
                }
            }
            return pad
        }

        let srcPad = fillPadded(src)
        var gm = [Float](repeating: 0, count: n)
        var lapAbs = [Float](repeating: 0, count: n)
        var hist = [Int](repeating: 0, count: gmHistogramBins)
        var maxGm: Float = 0

        for y in 0..<ph {
            let basePad = (y + r) * ps + r
            let baseOut = y * pw
            for x in 0..<pw {
                let c = basePad + x
                let nw = srcPad[c - ps - 1]
                let nn = srcPad[c - ps]
                let ne = srcPad[c - ps + 1]
                let ww = srcPad[c - 1]
                let cc = srcPad[c]
                let ee = srcPad[c + 1]
                let sw = srcPad[c + ps - 1]
                let ss = srcPad[c + ps]
                let se = srcPad[c + ps + 1]
                let gx = (ne + 2 * ee + se) - (nw + 2 * ww + sw)
                let gy = (sw + 2 * ss + se) - (nw + 2 * nn + ne)
                let m = (gx * gx + gy * gy).squareRoot()
                let l = abs(2 * (nw + ne + sw + se) - 8 * cc)
                let idx = baseOut + x
                gm[idx] = m
                lapAbs[idx] = l
                if m > maxGm { maxGm = m }
                var b = Int(m * gmHistogramScale)
                if b < 0 { b = 0 } else if b >= gmHistogramBins { b = gmHistogramBins - 1 }
                hist[b] += 1
            }
        }

        if maxGm < 8 {
            return EdgeStats(maxGradient: Double(maxGm), previewWidth: pw, previewHeight: ph)
        }

        let targetRank = Int(floor(Double(n) * 0.97))
        var cumulative = 0
        var p97Bin = 0
        for b in 0..<gmHistogramBins {
            cumulative += hist[b]
            if cumulative > targetRank {
                p97Bin = b
                break
            }
        }
        var threshold = Float(p97Bin) / gmHistogramScale
        if threshold < 8 {
            threshold = max(8, maxGm * 0.4)
        }

        let gmPad = fillPadded(gm)
        let lapPad = fillPadded(lapAbs)
        let k7 = kernel7x7
        var ratios = [Float](repeating: 0, count: n)
        var count = 0
        for y in 0..<ph {
            let row = y * pw
            let basePad = (y + r) * ps + r
            for x in 0..<pw {
                if gm[row + x] <= threshold { continue }
                let c = basePad + x
                var gmS: Float = 0
                var lapS: Float = 0
                var kk = 0
                for dy in -3...3 {
                    let pr = c + dy * ps - 3
                    for dx in 0..<7 {
                        let wgt = k7[kk]
                        kk += 1
                        gmS += gmPad[pr + dx] * wgt
                        lapS += lapPad[pr + dx] * wgt
                    }
                }
                let d: Float = lapS < 0.001 ? 0.001 : lapS
                var ratio = gmS / d
                if ratio > 64 { ratio = 64 }
                ratios[count] = ratio
                count += 1
            }
        }
        if count < 16 {
            return EdgeStats(p97: Double(threshold), maxGradient: Double(maxGm), previewWidth: pw, previewHeight: ph)
        }

        let sortedPrefix = ratios[0..<count].sorted()
        let median: Float = (count & 1) == 1
            ? sortedPrefix[count >> 1]
            : 0.5 * (sortedPrefix[(count >> 1) - 1] + sortedPrefix[count >> 1])

        let scaleBack = Double(max(width, height)) / Double(max(pw, ph))
        var result = Double(median) * min(scaleBack, 1.875)
        if result.isNaN || result.isInfinite || result < 0 { result = 0 }
        let edgeWidth = min(result, 64.0)
        return EdgeStats(
            edgeWidth: edgeWidth,
            p97: Double(threshold),
            maxGradient: Double(maxGm),
            medianRatio: Double(median),
            strongEdgeCount: count,
            previewWidth: pw,
            previewHeight: ph
        )
    }

    public struct FitResult: Sendable {
        public var width: Int
        public var height: Int
        public var desiredWidth: Int
        public var desiredHeight: Int
        public var capped: Bool

        public init(width: Int, height: Int, desiredWidth: Int, desiredHeight: Int, capped: Bool) {
            self.width = width
            self.height = height
            self.desiredWidth = desiredWidth
            self.desiredHeight = desiredHeight
            self.capped = capped
        }

        public var w: Int { width }
        public var h: Int { height }
        public var desiredW: Int { desiredWidth }
        public var desiredH: Int { desiredHeight }
    }

    public static func fitOutputSize(srcW: Int, srcH: Int, scale: Double) -> FitResult {
        let dw = max(1, Int((Double(srcW) * scale).rounded(.toNearestOrAwayFromZero)))
        let dh = max(1, Int((Double(srcH) * scale).rounded(.toNearestOrAwayFromZero)))
        var ow = dw
        var oh = dh
        if max(ow, oh) > maxOutputSide {
            if ow >= oh {
                oh = max(1, Int(floor(Double(oh) * Double(maxOutputSide) / Double(ow))))
                ow = maxOutputSide
            } else {
                ow = max(1, Int(floor(Double(ow) * Double(maxOutputSide) / Double(oh))))
                oh = maxOutputSide
            }
        }
        if Int64(ow) * Int64(oh) > maxOutputPixels {
            let f = (Double(maxOutputPixels) / Double(ow * oh)).squareRoot()
            ow = max(1, Int(floor(Double(ow) * f)))
            oh = max(1, Int(floor(Double(oh) * f)))
        }
        let capped = ow != dw || oh != dh
        return FitResult(width: ow, height: oh, desiredWidth: dw, desiredHeight: dh, capped: capped)
    }

    public static func effectiveScale(srcW: Int, srcH: Int, scale: Double, maxOutputSide: Int = maxOutputSide) -> Double {
        if scale <= 1.0 { return scale }
        let longest = max(srcW, srcH)
        if longest <= 0 || maxOutputSide <= 0 { return scale }
        let val = Double(maxOutputSide) / Double(longest)
        return max(1.0, min(scale, val))
    }

    public static func outSize(sw: Int, sh: Int, scale: Double) -> (w: Int, h: Int) {
        (max(1, Int((Double(sw) * scale).rounded(.toNearestOrEven))), max(1, Int((Double(sh) * scale).rounded(.toNearestOrEven))))
    }

    private static func shortDecimal(_ value: Double) -> String {
        var s = String(format: "%.2f", value)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    public static func plan(srcW: Int, srcH: Int, requestedScale: Double, mode: BlurRepairMode, edgeWidth: Double) -> BlurPlan {
        plan(srcW: srcW, srcH: srcH, requestedScale: requestedScale, modeValue: mode.rawValue, edgeWidth: edgeWidth)
    }

    public static func plan(srcW: Int, srcH: Int, requestedScale: Double, modeValue: Int, edgeWidth: Double) -> BlurPlan {
        let mode = BlurRepairMode.from(settingsValue: modeValue)
        let e = (edgeWidth.isNaN || edgeWidth.isInfinite || edgeWidth < 0.0) ? 0.0 : edgeWidth
        let req = (requestedScale.isNaN || requestedScale.isInfinite || requestedScale < 1.0)
            ? modelNativeScale
            : min(requestedScale, modelNativeScale)

        if srcW <= 0 || srcH <= 0 {
            return BlurPlan(
                applyPreScale: false, usesTwoStep: false, step2Enabled: false,
                preScale: 1.0,
                preScaleInputWidth: 0, preScaleInputHeight: 0,
                step1ModelWidth: 0, step1ModelHeight: 0,
                step1OutputWidth: 0, step1OutputHeight: 0, step1NeedsResize: false,
                step2Scale: 0,
                outputWidth: 0, outputHeight: 0, desiredOutputWidth: 0, desiredOutputHeight: 0, outputCapped: false,
                requestedScale: req, outputScale: req, edgeWidthPx: e,
                severity: .none, mode: mode,
                message: "图片尺寸无效，无法规划超分。", modelAdvice: ""
            )
        }

        let severity: BlurSeverity = e >= blurryEdgeThresholdPx ? .blurry : (e >= mildEdgeThresholdPx ? .mild : .none)
        let minSide = min(srcW, srcH)
        let modelAdvice = severity == .none
            ? ""
            : "检测到画面糊/过采样：建议使用「通用 general-x4v3」或「高清修复 (Real-CUGAN up4x-denoise3x)」；如当前为「细节 LSDIR CompactR3」请切换，避免过锐锯齿。"

        func buildDirect(_ message: String, suggestPreScale: Bool = false, suggestedPre: Double = 1.0, suggestedMode: BlurRepairMode = .auto) -> BlurPlan {
            let fit = fitOutputSize(srcW: srcW, srcH: srcH, scale: req)
            let fullMessage = message + (fit.capped
                ? "（请求 \(fit.desiredWidth)×\(fit.desiredHeight)，受 App 4096 长边/内存预算保护，实际按 \(fit.width)×\(fit.height) 输出）"
                : "")
            return BlurPlan(
                applyPreScale: false, usesTwoStep: false, step2Enabled: false,
                preScale: 1.0,
                preScaleInputWidth: srcW, preScaleInputHeight: srcH,
                step1ModelWidth: 0, step1ModelHeight: 0,
                step1OutputWidth: 0, step1OutputHeight: 0,
                step1NeedsResize: false,
                step2Scale: 0,
                outputWidth: fit.width, outputHeight: fit.height,
                desiredOutputWidth: fit.desiredWidth, desiredOutputHeight: fit.desiredHeight, outputCapped: fit.capped,
                requestedScale: req, outputScale: Double(fit.width) / Double(srcW), edgeWidthPx: e,
                severity: severity, mode: mode,
                suggestPreScale: suggestPreScale, suggestedPreScale: suggestedPre, suggestedMode: suggestedMode,
                message: fullMessage, modelAdvice: modelAdvice
            )
        }

        if mode == .off {
            return buildDirect("已关闭「糊图修复」，按当前 \(shortDecimal(req))× 直接超分")
        }

        let auto = mode == .auto
        if auto && severity == .none {
            return buildDirect(e == 0 ? "未检测到有效边缘，直接超分" : "画面清晰，直接超分")
        }
        if auto && (minSide < minOriginalShortSideForAuto || Int64(max(srcW, srcH)) > Int64(6) * Int64(minSide)) {
            return buildDirect("短边过小或长宽比过大，不自动先缩")
        }
        if minSide < 16 {
            return buildDirect("短边不足 16 像素，直接超分")
        }

        let pre: Double
        switch mode {
        case .fixed25: pre = 0.25
        case .fixed50: pre = 0.5
        case .fixed75: pre = 0.75
        default:
            let innerLo = req <= 2.01 ? min(max(0.5 - (e - 7.0) * 0.06, 0.25), 0.5) : 0.25
            let ratio = min(max((2.5 + min(max(5.0 - e, 0.0), 1.0) * 0.14) / e, innerLo), 0.92)
            pre = max(Double(minPostPreScaleShortSideForAuto) / Double(minSide), ratio)
        }

        let w = max(1, Int(floor(Double(srcW) * pre + 1e-9)))
        let h = max(1, Int(floor(Double(srcH) * pre + 1e-9)))
        let target = fitOutputSize(srcW: srcW, srcH: srcH, scale: req)
        let twice = max(Double(target.width) / Double(srcW), Double(target.height) / Double(srcH)) > pre * modelNativeScale + 0.002
        let midW = twice ? srcW : target.width
        let midH = twice ? srcH : target.height
        let msg = "\(auto ? "自动修复" : "固定缩放") · \(shortDecimal(pre))× 预缩至 \(w)×\(h) · \(twice ? "两步" : "单步")输出 \(target.width)×\(target.height)"

        return BlurPlan(
            applyPreScale: true, usesTwoStep: twice, step2Enabled: twice,
            preScale: pre,
            preScaleInputWidth: w, preScaleInputHeight: h,
            step1ModelWidth: w * 4, step1ModelHeight: h * 4,
            step1OutputWidth: midW, step1OutputHeight: midH,
            step1NeedsResize: w * 4 != midW || h * 4 != midH,
            step2Scale: twice ? req : 0,
            outputWidth: target.width, outputHeight: target.height,
            desiredOutputWidth: target.desiredWidth, desiredOutputHeight: target.desiredHeight, outputCapped: target.capped,
            requestedScale: req, outputScale: Double(target.width) / Double(srcW), edgeWidthPx: e,
            severity: severity, mode: mode,
            message: msg, modelAdvice: modelAdvice
        )
    }

    /// 5×5 二项式核亮度微对比增强，直接修改 RGBA 缓冲的 R/G/B 三通道（alpha 不动）。
    public static func restoreLuma(pixels: inout [UInt8], width: Int, height: Int, gray: [UInt8]) {
        let w = width, h = height
        guard w >= 5, h >= 5 else { return }
        guard pixels.count >= w * h * 4, gray.count >= w * h else { return }
        var rows = [Int](repeating: 0, count: w * 5)
        for y in 0..<h {
            let row = (y % 5) * w
            let off = y * w
            for x in 2..<(w - 2) {
                let k = off + x
                rows[row + x] = Int(gray[k - 2]) + 4 * Int(gray[k - 1]) + 6 * Int(gray[k]) + 4 * Int(gray[k + 1]) + Int(gray[k + 2])
            }
            if y < 4 { continue }
            let a = ((y - 4) % 5) * w
            let b = ((y - 3) % 5) * w
            let c = ((y - 2) % 5) * w
            let d = ((y - 1) % 5) * w
            let outOff = (y - 2) * w
            for x in 2..<(w - 2) {
                let mean = (rows[a + x] + 4 * rows[b + x] + 6 * rows[c + x] + 4 * rows[d + x] + rows[row + x] + 128) >> 8
                let diff = Int(gray[(y - 2) * w + x]) - mean
                let strength = abs(diff)
                if strength <= 1 || strength >= 48 { continue }
                let delta = (diff >= 0 ? 1 : -1) * min(min(12, (strength - 1) * 3 / 4), (48 - strength) / 2)
                let p = outOff * 4 + x * 4
                for ch in 0..<3 {
                    pixels[p + ch] = UInt8(min(255, max(0, Int(pixels[p + ch]) + delta)))
                }
            }
        }
    }
}
