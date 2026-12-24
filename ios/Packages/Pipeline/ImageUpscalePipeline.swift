#if os(iOS)
// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import UIKit
import ALHCore
import ALHInference
import ALHImaging

public struct ImageUpscaleRequest: Sendable {
    public var scale: UpscaleScale
    public var format: OutputFormat
    public init(scale: UpscaleScale = .x2, format: OutputFormat = .png) {
        self.scale = scale; self.format = format
    }
}

/// 图片超分管线：预处理 → 分块推理 → 裁边拼接 → 按目标倍率合成。
/// 相邻块重叠 overlap，每块裁掉 overlap/2 的边缘，接缝两侧都来自有足够上下文的预测，
/// 实测接缝比 ≈1（无可见接缝）。单任务串行，进度回调，取消在 tile 边界生效。
public actor ImageUpscalePipeline {
    private let engine: any InferenceEngine
    public init(engine: any InferenceEngine = CoreMLEngine()) { self.engine = engine }

    public func run(image: UIImage, request: ImageUpscaleRequest,
                    onProgress: @Sendable (Double, String) -> Void) async throws -> UIImage {
        onProgress(0.02, "预处理")
        let normalized = ImageProcessing.normalized(image)
        guard let source = normalized.cgImage else {
            throw InferenceError.tileFailed("无法读取图片像素")
        }
        let model = engine.model
        let tileSize = model.tileSize ?? 256
        let modelScale = model.scale
        let overlap = model.overlap ?? 0
        let trim = overlap / 2
        let target = request.scale.rawValue

        let width = source.width
        let height = source.height
        let tiles = TilePlanner.plan(imageSize: CGSize(width: width, height: height),
                                     tileSize: tileSize, overlap: overlap)

        let outWidth = width * target
        let outHeight = height * target
        guard let context = CGContext(data: nil, width: outWidth, height: outHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw InferenceError.tileFailed("无法创建输出画布")
        }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: outWidth, height: outHeight))

        for (index, rect) in tiles.enumerated() {
            try Task.checkCancellation()
            let x = Int(rect.origin.x)
            let y = Int(rect.origin.y)
            let w = Int(rect.size.width)
            let h = Int(rect.size.height)
            guard let tile = source.cropping(to: CGRect(x: x, y: y, width: w, height: h)) else {
                throw InferenceError.tileFailed("切块失败 \(x),\(y)")
            }
            let upscaled = try await engine.upscaleTile(tile)

            let left = x > 0 ? trim : 0
            let top = y > 0 ? trim : 0
            let right = x + w < width ? trim : 0
            let bottom = y + h < height ? trim : 0
            let validWidth = w - left - right
            let validHeight = h - top - bottom
            guard validWidth > 0, validHeight > 0,
                  let part = upscaled.cropping(to: CGRect(x: left * modelScale,
                                                          y: top * modelScale,
                                                          width: validWidth * modelScale,
                                                          height: validHeight * modelScale)) else {
                continue
            }
            let destWidth = validWidth * target
            let destHeight = validHeight * target
            let originX = (x + left) * target
            let originY = (y + top) * target
            context.draw(part, in: CGRect(x: originX,
                                          y: outHeight - originY - destHeight,
                                          width: destWidth, height: destHeight))
            onProgress(0.05 + 0.9 * Double(index + 1) / Double(max(tiles.count, 1)),
                       "推理 tile \(index + 1)/\(tiles.count)")
        }

        guard let output = context.makeImage() else {
            throw InferenceError.tileFailed("拼接输出失败")
        }
        onProgress(1.0, "完成")
        return UIImage(cgImage: output)
    }
}

#endif
