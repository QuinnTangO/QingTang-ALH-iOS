import Foundation
import CoreGraphics
import ImageIO
import ALHPixel

public enum ImageCodecError: Error, LocalizedError {
    case encodeFailed
    case cgImageCreationFailed

    public var errorDescription: String? {
        switch self {
        case .encodeFailed: return "图像编码失败"
        case .cgImageCreationFailed: return "无法创建 CGImage"
        }
    }
}

public enum ImageEncoder {
    /// 上游 UpscaleService.SaveBmp: SKEncodedImageFormat.Jpeg, 92（PNG 为无损）。
    public static let defaultJpegQuality: Int = 92

    private static func unpremultipliedImage(_ image: PixelFrame) -> CGImage? {
        let data = Data(image.pixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGImage(
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: image.width * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    public static func encode(_ image: PixelFrame, format: ImageOutputFormat, quality: Int = ImageEncoder.defaultJpegQuality) throws -> Data {
        guard image.width > 0, image.height > 0, let cg = unpremultipliedImage(image) else {
            throw ImageCodecError.cgImageCreationFailed
        }
        let output = NSMutableData()
        switch format {
        case .png:
            guard let dest = CGImageDestinationCreateWithData(output as CFMutableData, "public.png" as CFString, 1, nil) else {
                throw ImageCodecError.encodeFailed
            }
            CGImageDestinationAddImage(dest, cg, nil)
            guard CGImageDestinationFinalize(dest) else { throw ImageCodecError.encodeFailed }
            return output as Data
        case .jpg:
            let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
            // 上游编码 JPEG 不支持透明通道；按黑色背景合成后丢弃 alpha。
            // flat 必须在 withUnsafeMutableBytes 作用域内生成，避免 buffer 存储地址失效。
            let flat: CGImage? = buffer.withUnsafeMutableBytes { raw -> CGImage? in
                guard let ctx = CGContext(
                    data: raw.baseAddress,
                    width: image.width,
                    height: image.height,
                    bitsPerComponent: 8,
                    bytesPerRow: image.width * 4,
                    space: cs,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                ) else { return nil }
                ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return ctx.makeImage()
            }
            guard let flat else { throw ImageCodecError.cgImageCreationFailed }

            let q = min(100, max(1, quality))
            let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: Double(q) / 100.0]
            guard let dest = CGImageDestinationCreateWithData(output as CFMutableData, "public.jpeg" as CFString, 1, nil) else {
                throw ImageCodecError.encodeFailed
            }
            CGImageDestinationAddImage(dest, flat, props as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw ImageCodecError.encodeFailed }
            return output as Data
        }
    }
}

public enum ImageCodec {
    /// 按 EXIF Orientation 1...8 将原始存储像素映射到正向显示像素。
    /// 与上游 FrameTools.ApplyOrigin 的 8 个 SKMatrix 分支逐像素对应：
    /// 1 原图；2 水平镜像；3 旋转180°；4 垂直镜像；
    /// 5 主对角线转置；6 顺时针90°；7 副对角线翻转；8 逆时针90°。
    public static func applyExifOrientation(_ image: PixelFrame, exifOrientation: Int) -> PixelFrame {
        let sw = image.width, sh = image.height
        let exif = (1...8).contains(exifOrientation) ? exifOrientation : 1
        if exif == 1 || sw == 0 || sh == 0 { return image }
        let swap = exif >= 5 && exif <= 8
        let dw = swap ? sh : sw
        let dh = swap ? sw : sh
        let src = image.pixels
        var out = [UInt8](repeating: 255, count: dw * dh * 4)

        for yd in 0..<dh {
            for xd in 0..<dw {
                let sx: Int
                let sy: Int
                switch exif {
                case 2: sx = sw - 1 - xd; sy = yd
                case 3: sx = sw - 1 - xd; sy = sh - 1 - yd
                case 4: sx = xd; sy = sh - 1 - yd
                case 5: sx = yd; sy = xd
                case 6: sx = yd; sy = sh - 1 - xd
                case 7: sx = sw - 1 - yd; sy = sh - 1 - xd
                case 8: sx = sw - 1 - yd; sy = xd
                default: sx = xd; sy = yd
                }
                let sIdx = (sy * sw + sx) * 4
                let dIdx = (yd * dw + xd) * 4
                out[dIdx] = src[sIdx]
                out[dIdx + 1] = src[sIdx + 1]
                out[dIdx + 2] = src[sIdx + 2]
                out[dIdx + 3] = src[sIdx + 3]
            }
        }
        return PixelFrame(width: dw, height: dh, pixels: out)
    }

    public static func applyExifOrientation(_ cg: CGImage, rawExif: Int) -> PixelFrame {
        applyExifOrientation(PixelFrame(cgImage: cg), exifOrientation: rawExif)
    }

    public static func decode(data: Data, maxLongSide: Int = 4096) -> (frame: PixelFrame, exifOrientation: Int)? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else { return nil }
        var exif = 1
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            if let n = props[kCGImagePropertyOrientation] as? NSNumber {
                exif = n.intValue
            } else if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
                      let n = tiff[kCGImagePropertyTIFFOrientation] as? NSNumber {
                exif = n.intValue
            }
        }
        if !(1...8).contains(exif) { exif = 1 }

        let budget = maxLongSide > 0 ? maxLongSide : 4096
        let decodeOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: false,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: budget,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, decodeOptions as CFDictionary) else { return nil }
        let raw = PixelFrame(cgImage: cg)
        let oriented = applyExifOrientation(raw, exifOrientation: exif)
        return (oriented, exif)
    }
}
