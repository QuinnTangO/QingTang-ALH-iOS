import Foundation
import ALHPixel

/// Exact C# `MediaFrameIO.ColorMat.Default` (BT.601, limited range: bt709=false, full=false).
/// MediaFrameIO.cs:599-628, 3000-3061, 2175-2210.
struct VideoColorMatrix601 {
    let yr: Int, yg: Int, yb: Int, yo: Int
    let ur: Int, ug: Int, ub: Int
    let vr: Int, vg: Int, vb: Int
    let yk: Int, rv: Int, gu: Int, gv: Int, bu: Int

    static let standard = VideoColorMatrix601()

    init() {
        let bt709 = false
        let full = false
        let kr = bt709 ? 0.2126 : 0.299
        let kb = bt709 ? 0.0722 : 0.114
        let kg = 1.0 - kr - kb
        let ykScale = full ? 1.0 : 1.1643835616438356
        let uvScale = full ? 1.0 : 1.1383928571428572
        yo = full ? 0 : 16
        yk = Int((ykScale * 256.0).rounded())
        rv = Int((2.0 * (1.0 - kr) * uvScale * 256.0).rounded())
        gu = Int((2.0 * (1.0 - kb) * kb / kg * uvScale * 256.0).rounded())
        gv = Int((2.0 * (1.0 - kr) * kr / kg * uvScale * 256.0).rounded())
        bu = Int((2.0 * (1.0 - kb) * uvScale * 256.0).rounded())
        let yScale = (full ? 255.0 : 219.0) * 256.0 / 255.0
        let cScale = (full ? 255.0 : 224.0) * 256.0 / 255.0
        yr = Int((kr * yScale).rounded())
        yg = Int((kg * yScale).rounded())
        yb = Int((kb * yScale).rounded())
        ur = Int(((0.0 - kr) / (2.0 * (1.0 - kb)) * cScale).rounded())
        ug = Int(((0.0 - kg) / (2.0 * (1.0 - kb)) * cScale).rounded())
        ub = Int((0.5 * cScale).rounded())
        vr = Int((0.5 * cScale).rounded())
        vg = Int(((0.0 - kg) / (2.0 * (1.0 - kr)) * cScale).rounded())
        vb = Int(((0.0 - kb) / (2.0 * (1.0 - kr)) * cScale).rounded())
    }
}

struct I420Planes {
    var y: [UInt8]
    var u: [UInt8]
    var v: [UInt8]
    let width: Int
    let height: Int

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        self.y = [UInt8](repeating: 0, count: width * height)
        let cw = (width + 1) / 2, ch = (height + 1) / 2
        self.u = [UInt8](repeating: 0, count: cw * ch)
        self.v = [UInt8](repeating: 0, count: cw * ch)
    }
}

/// C# `MediaFrameIO.SkiaToYuv420(..., semiPlanar: false, ColorMat.Default)` + Yuv420FromPixels.
func rgbaToI420(_ frame: PixelFrame) -> I420Planes {
    let w = frame.width, h = frame.height
    let m = VideoColorMatrix601.standard
    var planes = I420Planes(width: w, height: h)
    let cw = (w + 1) / 2
    frame.pixels.withUnsafeBufferPointer { px in
        planes.y.withUnsafeMutableBufferPointer { yb in
            for i in 0..<(w * h) {
                let r = Int(px[i * 4]), g = Int(px[i * 4 + 1]), b = Int(px[i * 4 + 2])
                let yy = ((m.yr * r + m.yg * g + m.yb * b + 128) >> 8) + m.yo
                yb[i] = UInt8(min(255, max(0, yy)))
            }
        }
        planes.u.withUnsafeMutableBufferPointer { ub in
            planes.v.withUnsafeMutableBufferPointer { vb in
                let ch = (h + 1) / 2
                for k in 0..<ch {
                    // C# Yuv420FromPixels samples bottom-right texel of the 2×2 block.
                    let row1 = min(k * 2 + 1, h - 1) * w
                    for l in 0..<cw {
                        let x1 = min(l * 2 + 1, w - 1)
                        // C# uses the bottom-right sample for the chroma values.
                        let at = row1 + x1
                        let r = Int(px[at * 4]), g = Int(px[at * 4 + 1]), b = Int(px[at * 4 + 2])
                        ub[k * cw + l] = UInt8(min(255, max(0, ((m.ur * r + m.ug * g + m.ub * b + 128) >> 8) + 128)))
                        vb[k * cw + l] = UInt8(min(255, max(0, ((m.vr * r + m.vg * g + m.vb * b + 128) >> 8) + 128)))
                    }
                }
            }
        }
    }
    return planes
}

/// C# `MediaFrameIO.PlanarToBgra` / YuvRows (`bt709=false, full=false`, BT.601 limited).
func i420ToRGBA(y: UnsafePointer<UInt8>, u: UnsafePointer<UInt8>, v: UnsafePointer<UInt8>,
                width: Int, height: Int) -> PixelFrame {
    let m = VideoColorMatrix601.standard
    let cw = (width + 1) / 2
    var out = [UInt8](repeating: 255, count: width * height * 4)
    out.withUnsafeMutableBufferPointer { dst in
        for row in 0..<height {
            let yRow = row * width
            let uvRow = (row >> 1) * cw
            for col in 0..<width {
                let uvIdx = uvRow + (col >> 1)
                let uu = Int(u[uvIdx]) - 128
                let vv = Int(v[uvIdx]) - 128
                let c = m.yk * (Int(y[yRow + col]) - m.yo)
                let rr = (c + m.rv * vv + 128) >> 8
                let gg = (c - m.gu * uu - m.gv * vv + 128) >> 8
                let bb = (c + m.bu * uu + 128) >> 8
                let o = (yRow + col) * 4
                dst[o] = UInt8(min(255, max(0, rr)))
                dst[o + 1] = UInt8(min(255, max(0, gg)))
                dst[o + 2] = UInt8(min(255, max(0, bb)))
                dst[o + 3] = 255
            }
        }
    }
    return PixelFrame(width: width, height: height, pixels: out)
}

func planar420FrameToRGBA(_ buffer: [UInt8], offset: Int, width: Int, height: Int) -> PixelFrame {
    let cw = (width + 1) / 2, ch = (height + 1) / 2
    let ySize = width * height
    let cSize = cw * ch
    return buffer.withUnsafeBufferPointer { ptr in
        i420ToRGBA(y: ptr.baseAddress! + offset,
                   u: ptr.baseAddress! + offset + ySize,
                   v: ptr.baseAddress! + offset + ySize + cSize,
                   width: width, height: height)
    }
}

/// Bilinear RGBA8 resize (used for RIFE inference-size downscale and padded output scaling).
func bilinearResize(_ src: PixelFrame, toWidth dw: Int, toHeight dh: Int) -> PixelFrame {
    let sw = src.width, sh = src.height
    if sw == dw && sh == dh { return src }
    guard dw > 0, dh > 0, sw > 0, sh > 0 else { return src }
    var dst = [UInt8](repeating: 255, count: dw * dh * 4)
    src.pixels.withUnsafeBufferPointer { sp in
        dst.withUnsafeMutableBufferPointer { dp in
            for y in 0..<dh {
                let sy = (Double(y) + 0.5) * Double(sh) / Double(dh) - 0.5
                let y0 = min(sh - 1, max(0, Int(floor(sy))))
                let y1 = min(sh - 1, y0 + 1)
                let fy = min(1.0, max(0.0, sy - Double(y0)))
                for x in 0..<dw {
                    let sx = (Double(x) + 0.5) * Double(sw) / Double(dw) - 0.5
                    let x0 = min(sw - 1, max(0, Int(floor(sx))))
                    let x1 = min(sw - 1, x0 + 1)
                    let fx = min(1.0, max(0.0, sx - Double(x0)))
                    let o00 = (y0 * sw + x0) * 4
                    let o01 = (y0 * sw + x1) * 4
                    let o10 = (y1 * sw + x0) * 4
                    let o11 = (y1 * sw + x1) * 4
                    let o = (y * dw + x) * 4
                    for c in 0..<4 {
                        let top = Double(sp[o00 + c]) * (1 - fx) + Double(sp[o01 + c]) * fx
                        let bot = Double(sp[o10 + c]) * (1 - fx) + Double(sp[o11 + c]) * fx
                        let v = top * (1 - fy) + bot * fy
                        dp[o + c] = UInt8(min(255, max(0, Int(v.rounded()))))
                    }
                }
            }
        }
    }
    return PixelFrame(width: dw, height: dh, pixels: dst)
}
