// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import CoreGraphics
import Accelerate

/// 纯值型像素帧（无 UIKit 依赖，可在 iOS 与 macOS 测试通用）。
/// rgba 为 R,G,B,A 交错字节（左上角原点，每像素 4 字节，长度 = width*height*4）。
public struct PixelFrame: Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height * 4, "PixelFrame 长度不匹配 \(pixels.count) != \(width * height * 4)")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public init(fillingRGBA rgba: (UInt8, UInt8, UInt8, UInt8), width: Int, height: Int) {
        self.width = width
        self.height = height
        self.pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            pixels[i * 4] = rgba.0; pixels[i * 4 + 1] = rgba.1; pixels[i * 4 + 2] = rgba.2; pixels[i * 4 + 3] = rgba.3
        }
    }

    public var cgImage: CGImage? {
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    public init(cgImage: CGImage) {
        width = cgImage.width
        height = cgImage.height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// RGB 平面 float（NCHW，值域 0..1，按 R 平面 / G 平面 / B 平面排列），用于 ncnn 输入。
    public func toNCHW(scale: Float = 1.0 / 255.0) -> [Float] {
        let wh = width * height
        var out = [Float](repeating: 0, count: wh * 3)
        pixels.withUnsafeBytes { srcBuf in
            let src = srcBuf.bindMemory(to: UInt8.self)
            out.withUnsafeMutableBufferPointer { dst in
                let d = dst.baseAddress!
                for i in 0..<wh {
                    d[i] = Float(src[i * 4]) * scale
                    d[wh + i] = Float(src[i * 4 + 1]) * scale
                    d[2 * wh + i] = Float(src[i * 4 + 2]) * scale
                }
            }
        }
        return out
    }

    public static func fromNCHW(_ planes: [Float], width: Int, height: Int, channels: Int = 3, scale: Float = 255.0) -> PixelFrame {
        let wh = width * height
        var out = [UInt8](repeating: 255, count: wh * 4)
        for i in 0..<wh {
            let r = i < planes.count ? planes[i] : 0
            let g = (channels >= 3 && (i + wh) < planes.count) ? planes[wh + i] : r
            let b = (channels >= 3 && (i + 2 * wh) < planes.count) ? planes[2 * wh + i] : r
            out[i * 4] = UInt8(max(0, min(255, (r * scale).rounded())))
            out[i * 4 + 1] = UInt8(max(0, min(255, (g * scale).rounded())))
            out[i * 4 + 2] = UInt8(max(0, min(255, (b * scale).rounded())))
        }
        return PixelFrame(width: width, height: height, pixels: out)
    }

    /// 亮度平面（BT.601: 0.299R + 0.587G + 0.114B）。
    public func lumaPlane() -> [UInt8] {
        let n = width * height
        var y = [UInt8](repeating: 0, count: n)
        for i in 0..<n {
            let r = Float(pixels[i * 4]), g = Float(pixels[i * 4 + 1]), b = Float(pixels[i * 4 + 2])
            y[i] = UInt8(min(255, max(0, (0.299 * r + 0.587 * g + 0.114 * b).rounded())))
        }
        return y
    }

    public func resampled(toWidth newW: Int, height newH: Int) -> PixelFrame {
        guard newW > 0, newH > 0 else { return PixelFrame(fillingRGBA: (0, 0, 0, 255), width: 1, height: 1) }
        guard let src = cgImage else { return self }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var out = [UInt8](repeating: 0, count: newW * newH * 4)
        if let ctx = CGContext(
            data: &out, width: newW, height: newH, bitsPerComponent: 8,
            bytesPerRow: newW * 4, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) {
            ctx.interpolationQuality = .high
            ctx.draw(src, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        }
        return PixelFrame(width: newW, height: newH, pixels: out)
    }

    public func convertedAlpha(toAlphaOf alphaSource: PixelFrame) -> PixelFrame {
        guard alphaSource.width == width, alphaSource.height == height else { return self }
        var copy = self
        let n = width * height
        for i in 0..<n { copy.pixels[i * 4 + 3] = alphaSource.pixels[i * 4 + 3] }
        return copy
    }
}

public enum PixelStats {
    /// 全局 SSIM（亮度平面，常数对齐经典 C1/C2）。
    public static func globalSSIM(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        var sumA = 0.0, sumB = 0.0, sumAA = 0.0, sumBB = 0.0, sumAB = 0.0
        let n = Double(a.count)
        for i in 0..<a.count {
            let x = Double(a[i]), y = Double(b[i])
            sumA += x; sumB += y; sumAA += x * x; sumBB += y * y; sumAB += x * y
        }
        let muA = sumA / n, muB = sumB / n
        let va = max(0, (sumAA - n * muA * muA) / n)
        let vb = max(0, (sumBB - n * muB * muB) / n)
        let cov = (sumAB - n * muA * muB) / n
        let c1 = 6.5025, c2 = 58.5225
        return ((2 * muA * muB + c1) * (2 * cov + c2)) / ((muA * muA + muB * muB + c1) * (va + vb + c2))
    }

    public static func meanAbsDiff(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var s = 0.0
        for i in 0..<a.count { s += abs(Double(a[i]) - Double(b[i])) }
        return s / Double(a.count)
    }

    public static func equalWithinTolerance(_ a: [UInt8], _ b: [UInt8], tolerance: Double = 0) -> Bool {
        guard a.count == b.count else { return false }
        if tolerance <= 0 { return a == b }
        return meanAbsDiff(a, b) <= tolerance
    }

    /// 缩放到 maxW×maxH 以内的代表亮度采样图（保持宽高比），用于快检与 SSIM 分块。
    public static func lumaSample(_ frame: PixelFrame, maxSide: Int) -> (w: Int, h: Int, data: [UInt8]) {
        let scale = min(1.0, Double(maxSide) / Double(max(frame.width, frame.height)))
        let w = max(1, Int((Double(frame.width) * scale).rounded()))
        let h = max(1, Int((Double(frame.height) * scale).rounded()))
        let small = frame.resampled(toWidth: w, height: h)
        return (w, h, small.lumaPlane())
    }
}
