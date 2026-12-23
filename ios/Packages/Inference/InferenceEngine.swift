// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import CoreGraphics
import CoreML
import CoreImage
import ALHCore
import ALHModelStore

public enum InferenceError: Error, LocalizedError {
    case modelNotBundled(String)
    case tileFailed(String)
    public var errorDescription: String? {
        switch self {
        case .modelNotBundled(let id): return "模型尚未随包内置：\(id)"
        case .tileFailed(let msg): return "推理失败：\(msg)"
        }
    }
}

/// 业务层只依赖此协议；Core ML 为主引擎，Metal/MPSGraph 做前后处理与兜底。
public protocol InferenceEngine: Sendable {
    var model: ModelDescriptor { get }
    /// 输入一个 tile（CGImage，不超过模型输入尺寸），输出放大后的 tile（尺寸 = 输入 × model.scale）。
    func upscaleTile(_ tile: CGImage) async throws -> CGImage
}

/// Core ML 真推理引擎：general-x4v3，固定输入 256x256 RGB -> 输出 1024x1024。
/// 模型文件随包内置（Xcode 把 .mlpackage 编译成 .mlmodelc），运行时从 App bundle 加载。
/// 不足 256 的 tile 先做边缘拉伸补边，推理后裁回有效区域。
public final class CoreMLEngine: InferenceEngine, @unchecked Sendable {
    public let model: ModelDescriptor
    private let mlModel: MLModel?
    private let inputName: String
    private let outputName: String?
    private let ciContext = CIContext()

    public init(model: ModelDescriptor = BuiltinModels.generalX4V3,
                bundle: Bundle = .main) {
        self.model = model
        var loaded: MLModel?
        if let url = bundle.url(forResource: "realesr_general_x4v3_dni05_256_fp16", withExtension: "mlmodelc") {
            let config = MLModelConfiguration()
            config.computeUnits = .cpuAndNeuralEngine
            loaded = try? MLModel(contentsOf: url, configuration: config)
        }
        self.mlModel = loaded
        self.inputName = loaded?.modelDescription.inputDescriptionsByName.keys.first ?? "input_image"
        self.outputName = loaded?.modelDescription.outputDescriptionsByName.keys.first
    }

    public var isModelAvailable: Bool { mlModel != nil }

    public func upscaleTile(_ tile: CGImage) async throws -> CGImage {
        guard let mlModel else { throw InferenceError.modelNotBundled(model.id) }
        let inputSize = model.tileSize ?? 256
        let prepared = Self.padded(tile, width: inputSize, height: inputSize)
        let value = try MLFeatureValue(cgImage: prepared, pixelsWide: inputSize, pixelsHigh: inputSize,
                                       pixelFormatType: kCVPixelFormatType_32BGRA, options: nil)
        let provider = try MLDictionaryFeatureProvider(dictionary: [inputName: value])
        let output = try await mlModel.prediction(from: provider)
        guard let featureName = outputName ?? output.featureNames.first,
              let buffer = output.featureValue(for: featureName)?.imageBufferValue else {
            throw InferenceError.tileFailed("模型输出无图像")
        }
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let full = ciContext.createCGImage(ci, from: ci.extent) else {
            throw InferenceError.tileFailed("无法读取模型输出")
        }
        let valid = CGRect(x: 0, y: 0,
                           width: tile.width * model.scale,
                           height: tile.height * model.scale)
        guard let cropped = full.cropping(to: valid) else {
            throw InferenceError.tileFailed("模型输出尺寸不足")
        }
        return cropped
    }

    /// 内容贴左上，右侧/底部用边缘像素拉伸补足到模型输入尺寸；推理后由调用方裁掉补边。
    private static func padded(_ tile: CGImage, width: Int, height: Int) -> CGImage {
        if tile.width == width && tile.height == height { return tile }
        let context = CGContext(data: nil, width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = tile.width
        let h = tile.height
        context.draw(tile, in: CGRect(x: 0, y: height - h, width: w, height: h))
        if w < width, let right = tile.cropping(to: CGRect(x: w - 1, y: 0, width: 1, height: h)) {
            context.draw(right, in: CGRect(x: w, y: height - h, width: width - w, height: h))
        }
        if h < height, let bottom = tile.cropping(to: CGRect(x: 0, y: h - 1, width: w, height: 1)) {
            context.draw(bottom, in: CGRect(x: 0, y: 0, width: w, height: height - h))
        }
        if w < width, h < height,
           let corner = tile.cropping(to: CGRect(x: w - 1, y: h - 1, width: 1, height: 1)) {
            context.draw(corner, in: CGRect(x: w, y: 0, width: width - w, height: height - h))
        }
        return context.makeImage()!
    }
}
