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
    /// 输入一个 tile（CGImage），输出放大后的 tile。
    func upscaleTile(_ tile: CGImage) async throws -> CGImage
}

/// 模型未到前的占位实现：原样返回 tile，链路可先行联调，禁止冒充超分结果。
public struct PlaceholderEngine: InferenceEngine {
    public let model: ModelDescriptor
    public init(model: ModelDescriptor = BuiltinModels.generalX4V3) { self.model = model }
    public func upscaleTile(_ tile: CGImage) async throws -> CGImage { tile }
}

/// Core ML 真推理引擎：general-x4v3，固定输入 256x256 RGB -> 输出 1024x1024。
/// 模型文件随包内置（models/realesr-general-x4v3/，二进制走 Git LFS），
/// 运行时从 App bundle 加载 .mlmodelc。computeUnits 优先 ANE，
/// 与 .all 对比后按模型卡定版（docs 见 models/MODEL-CARD-general-x4v3.md）。
/// 注意：该转换包为 iOS 18+ MLProgram，最低系统版本待青棠定版。
public final class CoreMLEngine: InferenceEngine, @unchecked Sendable {
    public let model: ModelDescriptor
    private let mlModel: MLModel?

    public init(model: ModelDescriptor = BuiltinModels.generalX4V3,
                bundle: Bundle = .main) {
        self.model = model
        if let url = bundle.url(forResource: "realesr_general_x4v3_dni05_256_fp16", withExtension: "mlmodelc") {
            let config = MLModelConfiguration()
            config.computeUnits = .cpuAndNeuralEngine
            self.mlModel = try? MLModel(contentsOf: url, configuration: config)
        } else {
            self.mlModel = nil
        }
    }

    public func upscaleTile(_ tile: CGImage) async throws -> CGImage {
        guard let mlModel else { throw InferenceError.modelNotBundled(model.id) }
        let inputName = mlModel.modelDescription.inputDescriptionsByName.keys.first ?? "input"
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            inputName: MLFeatureValue(cgImage: tile, pixelsWide: 256, pixelsHigh: 256,
                                      pixelFormatType: kCVPixelFormatType_32BGRA, options: nil)
        ])
        let output = try await mlModel.prediction(from: provider)
        for name in output.featureNames {
            if let buffer = output.featureValue(for: name)?.imageBufferValue {
                let ci = CIImage(cvPixelBuffer: buffer)
                let context = CIContext()
                if let cg = context.createCGImage(ci, from: ci.extent) { return cg }
            }
        }
        throw InferenceError.tileFailed("模型输出无图像")
    }
}
