import Foundation
import ALHCore
import ALHPixel

/// 上游 UpscaleService.Enhance 及 Blur/Mix/Unsharp/Dehaze/WithSourceAlpha 的 1:1 移植。
public enum ImageEnhance {
    private static let logLock = NSLock()
    private static var loggedKey: UInt64 = 0
    private static var hasLogged = false

    public static func applyEnhance(_ input: PixelFrame, params: ImageSRParameters, progress: ((Double, String) -> Void)? = nil) -> PixelFrame {
        applyEnhance(
            input,
            denoise: params.denoise,
            clarity: params.clarity,
            sharpen: params.sharpen,
            unsharp: params.unsharp,
            dehaze: params.dehaze,
            detail: params.detail,
            deblur: params.deblur,
            alphaRef: hasTransparency(input) ? input : nil,
            progress: progress
        )
    }

    public static func applyEnhance(
        _ input: PixelFrame,
        denoise: Int,
        clarity: Int,
        sharpen: Int,
        unsharp: Int,
        dehaze: Int,
        detail: Int,
        deblur: Int,
        alphaRef: PixelFrame? = nil,
        progress: ((Double, String) -> Void)? = nil
    ) -> PixelFrame {
        var current = input
        var pct = 90.0
        logEnhanceConfigOnce(denoise: denoise, clarity: clarity, sharpen: sharpen, unsharp: unsharp, dehaze: dehaze, detail: detail, deblur: deblur)

        if denoise > 0 {
            pct += 1.0
            progress?(pct, "降噪…")
            let amount: Float = denoise == 2 ? 0.45 : (denoise == 1 ? 0.25 : 0.65)
            let other = blur(current, sigma: 1.8)
            current = mix(src: current, other: other, amount: amount)
        }
        if clarity > 0 {
            pct += 1.0
            progress?(pct, "清晰度…")
            let amount = Float(clarity) / 100.0 * 0.8
            let blurred = blur(current, sigma: 2.5)
            current = unsharpMask(src: current, blurred: blurred, amount: amount * 1.5)
        }
        if sharpen > 0 {
            pct += 1.0
            progress?(pct, "锐化…")
            let amount = Float(sharpen) / 100.0 * 1.2
            let blurred = blur(current, sigma: 0.6)
            current = unsharpMask(src: current, blurred: blurred, amount: amount)
        }
        if unsharp > 0 {
            pct += 1.0
            progress?(pct, "钝化蒙版…")
            let amount = Float(unsharp) / 100.0 * 0.9
            let blurred = blur(current, sigma: 4.0)
            current = unsharpMask(src: current, blurred: blurred, amount: amount)
        }
        if dehaze > 0 {
            pct += 1.0
            progress?(pct, "去雾…")
            let amount = Float(dehaze) / 100.0 * 0.6
            let blurred = blur(current, sigma: 3.0)
            current = dehazeFilter(src: current, blurred: blurred, amount: amount)
        }
        if detail > 0 {
            pct += 1.0
            progress?(pct, "细节…")
            let amount = Float(detail) / 100.0 * 0.5
            let blurred = blur(current, sigma: 1.5)
            current = unsharpMask(src: current, blurred: blurred, amount: amount * 2.0)
        }
        if deblur > 0 {
            pct += 1.0
            progress?(pct, "去模糊…")
            let amount = Float(deblur) / 100.0 * 0.8
            let blurred = blur(current, sigma: 0.8)
            current = unsharpMask(src: current, blurred: blurred, amount: amount * 1.6)
        }

        if let alphaRef {
            current = withSourceAlpha(current, alphaRef: alphaRef)
            LogStore.shared.log("透明通道已按相同比例还原合成")
        }
        return current
    }

    static func hasTransparency(_ image: PixelFrame) -> Bool {
        let p = image.pixels
        var i = 3
        let end = p.count
        while i < end {
            if p[i] != 255 { return true }
            i += 4
        }
        return false
    }

    /// C# Blur(sigma): num = max(2, (int)Math.Round(sigma * 3.4f))，先 High 缩到 1/num 再 High 缩回原尺寸。
    static func blur(_ src: PixelFrame, sigma: Float) -> PixelFrame {
        let factor = (sigma * 3.4).rounded(.toNearestOrEven)
        let num = max(2, Int(factor))
        let smallW = max(1, src.width / num)
        let smallH = max(1, src.height / num)
        let small = SRResize.resize(src, toWidth: smallW, toHeight: smallH, opaque: true)
        return SRResize.resize(small, toWidth: src.width, toHeight: src.height, opaque: true)
    }

    static func mix(src: PixelFrame, other: PixelFrame, amount: Float) -> PixelFrame {
        let count = src.width * src.height * 4
        var out = [UInt8](repeating: 255, count: count)
        let inv = 1.0 - amount
        for i in 0..<count {
            let v = Float(src.pixels[i]) * inv + Float(other.pixels[i]) * amount
            out[i] = UInt8(min(255.0, max(0.0, v)))
        }
        return PixelFrame(width: src.width, height: src.height, pixels: out)
    }

    static func unsharpMask(src: PixelFrame, blurred: PixelFrame, amount: Float) -> PixelFrame {
        let count = src.width * src.height * 4
        var out = [UInt8](repeating: 255, count: count)
        for i in 0..<count {
            let s = src.pixels[i]
            let value = Float(s) + Float(Int(s) - Int(blurred.pixels[i])) * amount
            out[i] = UInt8(min(255.0, max(0.0, value)))
        }
        return PixelFrame(width: src.width, height: src.height, pixels: out)
    }

    static func dehazeFilter(src: PixelFrame, blurred: PixelFrame, amount: Float) -> PixelFrame {
        let count = src.width * src.height * 4
        var out = [UInt8](repeating: 255, count: count)
        let denom: Float = max(0.2, 1.0 - amount * 0.8)
        for i in 0..<count {
            let value = (Float(src.pixels[i]) - Float(blurred.pixels[i]) * amount) / denom
            out[i] = UInt8(min(255.0, max(0.0, value)))
        }
        return PixelFrame(width: src.width, height: src.height, pixels: out)
    }

    static func withSourceAlpha(_ rgb: PixelFrame, alphaRef: PixelFrame) -> PixelFrame {
        let w = rgb.width, h = rgb.height
        let alphas = SRResize.resampleAlpha(src: alphaRef, toWidth: w, toHeight: h)
        var out = rgb.pixels
        let n = w * h
        for i in 0..<n {
            let a = alphas[i]
            if a == 0 {
                out[i * 4] = 0
                out[i * 4 + 1] = 0
                out[i * 4 + 2] = 0
            }
            out[i * 4 + 3] = a
        }
        return PixelFrame(width: w, height: h, pixels: out)
    }

    private static func logEnhanceConfigOnce(denoise: Int, clarity: Int, sharpen: Int, unsharp: Int, dehaze: Int, detail: Int, deblur: Int) {
        var key = UInt64(denoise & 0x7F)
        for v in [clarity, sharpen, unsharp, dehaze, detail, deblur] {
            key = (key << 7) | UInt64(v & 0x7F)
        }
        logLock.lock()
        if hasLogged && loggedKey == key {
            logLock.unlock()
            return
        }
        hasLogged = true
        loggedKey = key
        logLock.unlock()

        let names = ["降噪", "清晰度", "锐化", "钝化蒙版", "去雾", "细节", "去模糊"]
        let values = [denoise, clarity, sharpen, unsharp, dehaze, detail, deblur]
        for (name, value) in zip(names, values) where value > 0 {
            LogStore.shared.log("\(name):强度 \(value)")
        }
    }
}
