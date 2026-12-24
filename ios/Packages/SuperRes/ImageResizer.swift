import Foundation
import CoreGraphics
import ALHPixel

/// 与 Skia SKFilterQuality.High 对应的 Mitchell-Netravali (B=1/3, C=1/3) 双三次缩放。
/// 在显式源矩形内做边缘钳制与归一化，避免块贴回时边界外插值产生亮/暗接缝。
enum SRResize {
    private struct AxisTap {
        var s0: Int
        var s1: Int
        var s2: Int
        var s3: Int
        var w0: Double
        var w1: Double
        var w2: Double
        var w3: Double
    }

    private static func cubicWeight(_ xValue: Double) -> Double {
        let x = abs(xValue)
        let b = 1.0 / 3.0
        let c = 1.0 / 3.0
        if x < 1.0 {
            return ((12.0 - 9.0 * b - 6.0 * c) * x * x * x + (-18.0 + 12.0 * b + 6.0 * c) * x * x + (6.0 - 2.0 * b)) / 6.0
        }
        if x < 2.0 {
            return ((-b - 6.0 * c) * x * x * x + (6.0 * b + 30.0 * c) * x * x + (-12.0 * b - 48.0 * c) * x + (8.0 * b + 24.0 * c)) / 6.0
        }
        return 0.0
    }

    private static func makeTaps(dstCount: Int, srcStart: Int, srcCount: Int) -> [AxisTap] {
        let minIndex = srcStart
        let maxIndex = srcStart + srcCount - 1
        let scale = Double(srcCount) / Double(dstCount)
        var taps = [AxisTap](repeating: AxisTap(s0: 0, s1: 0, s2: 0, s3: 0, w0: 1, w1: 0, w2: 0, w3: 0), count: dstCount)
        for d in 0..<dstCount {
            let fx = (Double(d) + 0.5) * scale - 0.5
            let base = Int(floor(fx))
            let i0 = min(max(base - 1, minIndex), maxIndex)
            let i1 = min(max(base, minIndex), maxIndex)
            let i2 = min(max(base + 1, minIndex), maxIndex)
            let i3 = min(max(base + 2, minIndex), maxIndex)
            let w0 = cubicWeight(fx - Double(base - 1))
            let w1 = cubicWeight(fx - Double(base))
            let w2 = cubicWeight(fx - Double(base + 1))
            let w3 = cubicWeight(fx - Double(base + 2))
            let sum = w0 + w1 + w2 + w3
            if abs(sum) > 1e-12 {
                taps[d] = AxisTap(s0: i0, s1: i1, s2: i2, s3: i3, w0: w0 / sum, w1: w1 / sum, w2: w2 / sum, w3: w3 / sum)
            } else {
                taps[d] = AxisTap(s0: min(max(Int(fx.rounded()), minIndex), maxIndex), s1: minIndex, s2: minIndex, s3: minIndex, w0: 1, w1: 0, w2: 0, w3: 0)
            }
        }
        return taps
    }

    static func resize(_ src: PixelFrame, toWidth dstW: Int, toHeight dstH: Int, opaque: Bool = true) -> PixelFrame {
        resample(src: src, srcX0: 0, srcY0: 0, srcW: src.width, srcH: src.height, dstW: max(1, dstW), dstH: max(1, dstH), opaque: opaque)
    }

    /// opaque=true 时把带 alpha 的源按黑色背景合成到不透明画布（与 C# ResizeTo 清黑后绘制一致）。
    static func resample(src: PixelFrame, srcX0: Int, srcY0: Int, srcW: Int, srcH: Int, dstW: Int, dstH: Int, opaque: Bool = true) -> PixelFrame {
        let outW = max(1, dstW)
        let outH = max(1, dstH)
        guard srcW > 0, srcH > 0 else {
            return PixelFrame(fillingRGBA: (0, 0, 0, 255), width: outW, height: outH)
        }
        if srcW == outW && srcH == outH {
            var out = [UInt8](repeating: 255, count: outW * outH * 4)
            for y in 0..<outH {
                let sBase = ((srcY0 + y) * src.width + srcX0) * 4
                let dBase = y * outW * 4
                for x in 0..<(outW * 4) {
                    out[dBase + x] = src.pixels[sBase + x]
                }
                if opaque {
                    for x in stride(from: 3, to: outW * 4, by: 4) { out[dBase + x] = 255 }
                }
            }
            return PixelFrame(width: outW, height: outH, pixels: out)
        }

        let xTaps = makeTaps(dstCount: outW, srcStart: srcX0, srcCount: srcW)
        let yTaps = makeTaps(dstCount: outH, srcStart: srcY0, srcCount: srcH)
        let srcStride = src.width * 4
        let midStride = outW * 4
        var tmp = [Float](repeating: 0, count: outH * midStride)
        let sp = src.pixels

        for y in 0..<outH {
            let yt = yTaps[y]
            let r0 = yt.s0 * srcStride
            let r1 = yt.s1 * srcStride
            let r2 = yt.s2 * srcStride
            let r3 = yt.s3 * srcStride
            let dstRow = y * midStride
            if opaque {
                for x in 0..<outW {
                    let xt = xTaps[x]
                    let c0 = r0 + xt.s0 * 4
                    let c1 = r0 + xt.s1 * 4
                    let c2 = r0 + xt.s2 * 4
                    let c3 = r0 + xt.s3 * 4
                    let d0 = r1 + xt.s0 * 4
                    let d1 = r1 + xt.s1 * 4
                    let d2 = r1 + xt.s2 * 4
                    let d3 = r1 + xt.s3 * 4
                    let e0 = r2 + xt.s0 * 4
                    let e1 = r2 + xt.s1 * 4
                    let e2 = r2 + xt.s2 * 4
                    let e3 = r2 + xt.s3 * 4
                    let f0 = r3 + xt.s0 * 4
                    let f1 = r3 + xt.s1 * 4
                    let f2 = r3 + xt.s2 * 4
                    let f3 = r3 + xt.s3 * 4
                    for ch in 0..<3 {
                        let v0 = Float(sp[c0 + ch]) * Float(sp[c0 + 3]) / 255.0 * Float(xt.w0)
                            + Float(sp[c1 + ch]) * Float(sp[c1 + 3]) / 255.0 * Float(xt.w1)
                            + Float(sp[c2 + ch]) * Float(sp[c2 + 3]) / 255.0 * Float(xt.w2)
                            + Float(sp[c3 + ch]) * Float(sp[c3 + 3]) / 255.0 * Float(xt.w3)
                        let v1 = Float(sp[d0 + ch]) * Float(sp[d0 + 3]) / 255.0 * Float(xt.w0)
                            + Float(sp[d1 + ch]) * Float(sp[d1 + 3]) / 255.0 * Float(xt.w1)
                            + Float(sp[d2 + ch]) * Float(sp[d2 + 3]) / 255.0 * Float(xt.w2)
                            + Float(sp[d3 + ch]) * Float(sp[d3 + 3]) / 255.0 * Float(xt.w3)
                        let v2 = Float(sp[e0 + ch]) * Float(sp[e0 + 3]) / 255.0 * Float(xt.w0)
                            + Float(sp[e1 + ch]) * Float(sp[e1 + 3]) / 255.0 * Float(xt.w1)
                            + Float(sp[e2 + ch]) * Float(sp[e2 + 3]) / 255.0 * Float(xt.w2)
                            + Float(sp[e3 + ch]) * Float(sp[e3 + 3]) / 255.0 * Float(xt.w3)
                        let v3 = Float(sp[f0 + ch]) * Float(sp[f0 + 3]) / 255.0 * Float(xt.w0)
                            + Float(sp[f1 + ch]) * Float(sp[f1 + 3]) / 255.0 * Float(xt.w1)
                            + Float(sp[f2 + ch]) * Float(sp[f2 + 3]) / 255.0 * Float(xt.w2)
                            + Float(sp[f3 + ch]) * Float(sp[f3 + 3]) / 255.0 * Float(xt.w3)
                        let value = v0 * Float(yt.w0) + v1 * Float(yt.w1) + v2 * Float(yt.w2) + v3 * Float(yt.w3)
                        tmp[dstRow + x * 4 + ch] = value
                    }
                    tmp[dstRow + x * 4 + 3] = 255
                }
            } else {
                for x in 0..<outW {
                    let xt = xTaps[x]
                    let cols = [xt.s0 * 4, xt.s1 * 4, xt.s2 * 4, xt.s3 * 4]
                    let ws = [Float(xt.w0), Float(xt.w1), Float(xt.w2), Float(xt.w3)]
                    let yws = [Float(yt.w0), Float(yt.w1), Float(yt.w2), Float(yt.w3)]
                    let rowOffsets = [r0, r1, r2, r3]
                    for ch in 0..<4 {
                        var acc: Float = 0
                        for k in 0..<4 {
                            let ro = rowOffsets[k]
                            let c0 = ro + cols[0] + ch
                            let c1 = ro + cols[1] + ch
                            let c2 = ro + cols[2] + ch
                            let c3 = ro + cols[3] + ch
                            let rowVal = Float(sp[c0]) * ws[0] + Float(sp[c1]) * ws[1] + Float(sp[c2]) * ws[2] + Float(sp[c3]) * ws[3]
                            acc += rowVal * yws[k]
                        }
                        tmp[dstRow + x * 4 + ch] = acc
                    }
                }
            }
        }

        // tmp 已按 16 邻域可分离加权和写满最终像素位置，下面仅做四舍五入与 0...255 截断。
        var out = [UInt8](repeating: 255, count: outW * outH * 4)
        for i in 0..<(outW * outH) {
            for ch in 0..<3 {
                let v = min(255.0, max(0.0, Double(tmp[i * 4 + ch])))
                out[i * 4 + ch] = UInt8(v.rounded(.toNearestOrAwayFromZero))
            }
            out[i * 4 + 3] = opaque ? 255 : UInt8(min(255.0, max(0.0, Double(tmp[i * 4 + 3])).rounded(.toNearestOrAwayFromZero)))
        }
        return PixelFrame(width: outW, height: outH, pixels: out)
    }

    static func resampleAlpha(src: PixelFrame, toWidth dstW: Int, toHeight dstH: Int) -> [UInt8] {
        let outW = max(1, dstW)
        let outH = max(1, dstH)
        if src.width == outW && src.height == outH {
            var a = [UInt8](repeating: 255, count: outW * outH)
            for i in 0..<(outW * outH) { a[i] = src.pixels[i * 4 + 3] }
            return a
        }
        let xTaps = makeTaps(dstCount: outW, srcStart: 0, srcCount: src.width)
        let yTaps = makeTaps(dstCount: outH, srcStart: 0, srcCount: src.height)
        // Horizontal intermediate (src.height rows) then vertical.
        var mid = [Float](repeating: 0, count: src.height * outW)
        for y in 0..<src.height {
            let rowBase = y * src.width * 4
            for x in 0..<outW {
                let t = xTaps[x]
                let v = Float(src.pixels[rowBase + t.s0 * 4 + 3]) * Float(t.w0)
                    + Float(src.pixels[rowBase + t.s1 * 4 + 3]) * Float(t.w1)
                    + Float(src.pixels[rowBase + t.s2 * 4 + 3]) * Float(t.w2)
                    + Float(src.pixels[rowBase + t.s3 * 4 + 3]) * Float(t.w3)
                mid[y * outW + x] = v
            }
        }
        var out = [UInt8](repeating: 255, count: outW * outH)
        for y in 0..<outH {
            let t = yTaps[y]
            let r0 = t.s0 * outW
            let r1 = t.s1 * outW
            let r2 = t.s2 * outW
            let r3 = t.s3 * outW
            for x in 0..<outW {
                let v = mid[r0 + x] * Float(t.w0) + mid[r1 + x] * Float(t.w1) + mid[r2 + x] * Float(t.w2) + mid[r3 + x] * Float(t.w3)
                out[y * outW + x] = UInt8(min(255.0, max(0.0, Double(v))).rounded(.toNearestOrAwayFromZero))
            }
        }
        return out
    }
}
