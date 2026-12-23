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

/// 图片超分管线：预处理 → tile 推理 → 拼接。单任务串行，进度回调。
/// tile 循环走 InferenceEngine（默认 CoreMLEngine 真推理）；
/// 拼接退化为系统插值放大（结果页须标注占位，禁止冒充超分）。
public actor ImageUpscalePipeline {
    private let engine: any InferenceEngine
    public init(engine: any InferenceEngine = CoreMLEngine()) { self.engine = engine }

    public func run(image: UIImage, request: ImageUpscaleRequest,
                    onProgress: @Sendable (Double, String) -> Void) async throws -> UIImage {
        onProgress(0.05, "预处理")
        let normalized = ImageProcessing.normalized(image)
        guard let cg = normalized.cgImage else { throw InferenceError.tileFailed("无法读取图片像素") }
        let tileSize = engine.model.tileSize ?? 256
        let tiles = TilePlanner.plan(imageSize: CGSize(width: cg.width, height: cg.height),
                                     tileSize: tileSize, overlap: 16)
        for (index, rect) in tiles.enumerated() {
            try Task.checkCancellation()
            let cropRect = CGRect(origin: rect.origin, size: rect.size)
            if let tile = cg.cropping(to: cropRect) {
                _ = try await engine.upscaleTile(tile)
            }
            onProgress(0.05 + 0.9 * Double(index + 1) / Double(max(tiles.count, 1)),
                       "推理 tile \(index + 1)/\(tiles.count)")
        }
        onProgress(0.98, "拼接")
        let result = ImageProcessing.resized(normalized, scale: request.scale.rawValue)
        onProgress(1.0, "完成")
        return result
    }
}
