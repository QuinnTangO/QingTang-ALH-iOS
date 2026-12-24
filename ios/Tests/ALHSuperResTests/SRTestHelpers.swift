import Foundation
import CoreGraphics
import ImageIO
import ALHPixel
import ALHSuperRes

enum SRTestSupport {
    static func repoRoot() -> URL {
        let fm = FileManager.default
        var dir = URL(fileURLWithPath: #file).deletingLastPathComponent()
        for _ in 0..<12 {
            if fm.fileExists(atPath: dir.appendingPathComponent("models/ncnn/upx").path) {
                return dir
            }
            dir = dir.deletingLastPathComponent()
        }
        return URL(fileURLWithPath: "/Volumes/1T 原装/项目研发/QingTang-ALH-iOS")
    }

    static func modelRoot() -> URL {
        repoRoot().appendingPathComponent("models/ncnn")
    }

    static func hexString(_ hex: String) -> String {
        var bytes: [UInt8] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            bytes.append(UInt8(hex[idx..<next], radix: 16)!)
            idx = next
        }
        return String(data: Data(bytes), encoding: .utf8)!
    }

    static func patternImage(width: Int, height: Int, seed: Int = 7) -> PixelFrame {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let checker = ((x / 6 + y / 6 + seed) & 1) == 0 ? 45 : 0
                pixels[i] = UInt8(min(255, (x * 173 / max(1, width) + checker) % 256))
                pixels[i + 1] = UInt8(min(255, (y * 197 / max(1, height) + (checker > 0 ? 30 : 0)) % 256))
                pixels[i + 2] = UInt8((x * 31 + y * 17 + seed * 13) % 255)
            }
        }
        return PixelFrame(width: width, height: height, pixels: pixels)
    }

    static func stripeImage(width: Int, height: Int, period: Int = 8) -> PixelFrame {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let stripe = ((x / max(1, period)) & 1) == 0 ? 35 : 215
                let i = (y * width + x) * 4
                pixels[i] = UInt8(stripe)
                pixels[i + 1] = UInt8(min(255, stripe + ((y / 9) & 1) * 15))
                pixels[i + 2] = UInt8(stripe)
            }
        }
        return PixelFrame(width: width, height: height, pixels: pixels)
    }

    static func boxBlur(_ src: PixelFrame, radius: Int) -> PixelFrame {
        var current = src.pixels
        var next = [UInt8](repeating: 0, count: current.count)
        let w = src.width, h = src.height
        let span = 2 * radius + 1
        for _ in 0..<2 {
            for y in 0..<h {
                for x in 0..<w {
                    var sums = [0, 0, 0]
                    for k in -radius...radius {
                        let xx = min(w - 1, max(0, x + k))
                        let p = (y * w + xx) * 4
                        sums[0] += Int(current[p]); sums[1] += Int(current[p + 1]); sums[2] += Int(current[p + 2])
                    }
                    let o = (y * w + x) * 4
                    for c in 0..<3 { next[o + c] = UInt8(sums[c] / span) }
                    next[o + 3] = 255
                }
            }
            for y in 0..<h {
                for x in 0..<w {
                    var sums = [0, 0, 0]
                    for k in -radius...radius {
                        let yy = min(h - 1, max(0, y + k))
                        let p = (yy * w + x) * 4
                        sums[0] += Int(next[p]); sums[1] += Int(next[p + 1]); sums[2] += Int(next[p + 2])
                    }
                    let o = (y * w + x) * 4
                    for c in 0..<3 { current[o + c] = UInt8(sums[c] / span) }
                    current[o + 3] = 255
                }
            }
        }
        return PixelFrame(width: w, height: h, pixels: current)
    }

    static func highFreqEnergy(_ frame: PixelFrame) -> Double {
        let w = frame.width, h = frame.height
        var total = 0.0
        var count = 0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let c = Int(frame.pixels[(y * w + x) * 4])
                let l = Int(frame.pixels[(y * w + x - 1) * 4])
                let r = Int(frame.pixels[(y * w + x + 1) * 4])
                let u = Int(frame.pixels[((y - 1) * w + x) * 4])
                let d = Int(frame.pixels[((y + 1) * w + x) * 4])
                total += abs(Double(4 * c - l - r - u - d))
                count += 1
            }
        }
        return count > 0 ? total / Double(count) : 0
    }

    static func stdDev(_ frame: PixelFrame) -> Double {
        let n = frame.width * frame.height
        var sum = 0.0
        for i in 0..<n { sum += Double(frame.pixels[i * 4]) }
        let mean = sum / Double(max(1, n))
        var sq = 0.0
        for i in 0..<n { let d = Double(frame.pixels[i * 4]) - mean; sq += d * d }
        return (sq / Double(max(1, n))).squareRoot()
    }

    static func cornerImage(width: Int = 40, height: Int = 20) -> PixelFrame {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                pixels[i] = UInt8(x * 6)
                pixels[i + 1] = UInt8(y * 12)
                pixels[i + 2] = 77
            }
        }
        return PixelFrame(width: width, height: height, pixels: pixels)
    }

    static func makeExifPNGData(exif: Int, image: PixelFrame) -> Data? {
        guard let provider = CGDataProvider(data: Data(image.pixels) as CFData) else { return nil }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: image.width * 4, space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImagePropertyOrientation: exif] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    static func extractRect(_ pixels: [UInt8], canvasWidth: Int, x: Int, y: Int, w: Int, h: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for row in 0..<h {
            let s = ((y + row) * canvasWidth + x) * 4
            out[(row * w * 4)..<((row + 1) * w * 4)] = pixels[s..<(s + w * 4)]
        }
        return out
    }
}
