import Foundation
import CoreGraphics
import ALHCore
import ALHPixel

public enum ImageOutputFormat: String, Sendable, CaseIterable {
    case png = "PNG"
    case jpg = "JPG"
}

/// 模糊图修复偏好值，与 SettingsStore.blurRepairMode 及上游 BlurRepairMode 数值一致。
/// 1 为已废弃的 Fix1x，读取时按上游 FromPreference 归一为 .auto。
public enum BlurRepairMode: Int, Sendable, CaseIterable {
    case auto = 0
    case fix1x = 1
    case off = 2
    case fixed50 = 3
    case fixed25 = 4
    case fixed75 = 5

    public static func from(settingsValue: Int) -> BlurRepairMode {
        guard (2...5).contains(settingsValue) else { return .auto }
        return BlurRepairMode(rawValue: settingsValue) ?? .auto
    }

    public var normalized: BlurRepairMode { Self.from(settingsValue: rawValue) }

    public var title: String {
        switch self {
        case .off: return "关"
        case .fixed50: return "固定缩放 50%"
        case .fixed25: return "固定缩放 25%"
        case .fixed75: return "固定缩放 75%"
        case .auto, .fix1x: return "自动"
        }
    }
}

public enum BlurSeverity: Int, Sendable, CaseIterable {
    case none = 0
    case mild = 1
    case blurry = 2

    public var title: String {
        switch self {
        case .none: return "清晰"
        case .mild: return "轻度模糊"
        case .blurry: return "严重模糊"
        }
    }
}

public struct ImageSRParameters: Sendable {
    public var modelIndex: Int
    public var scale: Int
    public var format: ImageOutputFormat
    public var blurMode: Int
    public var denoise: Int
    public var clarity: Int
    public var sharpen: Int
    public var unsharp: Int
    public var dehaze: Int
    public var detail: Int
    public var deblur: Int
    public var preferNative4x: Bool
    public var isVideoContext: Bool

    public init(modelIndex: Int = 0, scale: Int = 2, format: ImageOutputFormat = .png, blurMode: Int = 0, denoise: Int = 0, clarity: Int = 0, sharpen: Int = 0, unsharp: Int = 0, dehaze: Int = 0, detail: Int = 0, deblur: Int = 0, preferNative4x: Bool = false, isVideoContext: Bool = false) {
        self.modelIndex = modelIndex
        self.scale = scale
        self.format = format
        self.blurMode = blurMode
        self.denoise = denoise
        self.clarity = clarity
        self.sharpen = sharpen
        self.unsharp = unsharp
        self.dehaze = dehaze
        self.detail = detail
        self.deblur = deblur
        self.preferNative4x = preferNative4x
        self.isVideoContext = isVideoContext
    }

    public init(settings: SettingsStore) {
        let scaleIndex = min(2, max(0, settings.scale0))
        self.init(
            modelIndex: settings.upscaleModel,
            scale: settings.scaleValues[scaleIndex],
            format: settings.jpeg != 0 ? .jpg : .png,
            blurMode: settings.blurRepairMode,
            denoise: settings.denoise,
            clarity: min(100, max(0, settings.clarity)),
            sharpen: min(100, max(0, settings.sharpen)),
            unsharp: min(100, max(0, settings.unsharp)),
            dehaze: min(100, max(0, settings.dehaze)),
            detail: min(100, max(0, settings.detail)),
            deblur: min(100, max(0, settings.deblur)),
            preferNative4x: false,
            isVideoContext: false
        )
    }
}

public struct SRModelInfo: Sendable {
    public let index: Int
    public let key: String
    public let label: String
    public let menuName: String
    public let detail: String
    public let nativeScale: Int

    public init(index: Int, key: String, label: String, menuName: String, detail: String, nativeScale: Int) {
        self.index = index
        self.key = key
        self.label = label
        self.menuName = menuName
        self.detail = detail
        self.nativeScale = nativeScale
    }
}

struct SRModelSpec {
    let index: Int
    let key: String
    let label: String
    let menuName: String
    let detail: String
    let paramFilename: String
    let binFilename: String
    let nativeScale: Int
    let x2ParamFilename: String
    let x2BinFilename: String
    let residualAdd: Bool
    let prepad: Int
    let tileInputCap: Int
}

enum SRModelTable {
    static let specs: [SRModelSpec] = [
        SRModelSpec(
            index: 0, key: "general-x4v3", label: "通用 general-x4v3", menuName: "通用",
            detail: "realesr-general-x4v3",
            paramFilename: "realesr_general_x4v3.ncnn.param",
            binFilename: "realesr_general_x4v3.ncnn.bin",
            nativeScale: 4,
            x2ParamFilename: "", x2BinFilename: "",
            residualAdd: false, prepad: 0, tileInputCap: 0
        ),
        SRModelSpec(
            index: 1, key: "animevideov3", label: "动漫/视频 animevideov3", menuName: "动漫",
            detail: "realesr-animevideov3",
            paramFilename: "realesr_animevideov3_x4.ncnn.param",
            binFilename: "realesr_animevideov3_x4.ncnn.bin",
            nativeScale: 4,
            x2ParamFilename: "realesr_animevideov3_x2.ncnn.param",
            x2BinFilename: "realesr_animevideov3_x4.ncnn.bin",
            residualAdd: false, prepad: 0, tileInputCap: 0
        ),
        SRModelSpec(
            index: 2, key: "lsdir-r3", label: "细节 4xLSDIRCompactR3", menuName: "细节",
            detail: "4xLSDIRCompactR3",
            paramFilename: "lsdir_compact_r3_x4.ncnn.param",
            binFilename: "lsdir_compact_r3_x4.ncnn.bin",
            nativeScale: 4,
            x2ParamFilename: "", x2BinFilename: "",
            residualAdd: false, prepad: 0, tileInputCap: 0
        ),
        SRModelSpec(
            index: 3, key: "cugan-up4x-denoise3x", label: "高清修复 Real-CUGAN up4x-denoise3x", menuName: "高清",
            detail: "Real-CUGAN up4x-denoise3x",
            paramFilename: "realesr_cugan_up4x_denoise3x.ncnn.param",
            binFilename: "realesr_cugan_up4x_denoise3x.ncnn.bin",
            nativeScale: 4,
            x2ParamFilename: "", x2BinFilename: "",
            residualAdd: true, prepad: 19, tileInputCap: 384
        ),
        SRModelSpec(
            index: 4, key: "realesrgan-x4plus", label: "Real-ESRGAN x4plus", menuName: "超高清",
            detail: "Real-ESRGAN x4plus",
            paramFilename: "realesrgan-x4plus.param",
            binFilename: "realesrgan-x4plus.bin",
            nativeScale: 4,
            x2ParamFilename: "", x2BinFilename: "",
            residualAdd: false, prepad: 0, tileInputCap: 192
        ),
    ]

    static let generalVideoX2Param = "realesr_general_x4v3_video_x2.ncnn.param"
}

public enum SRModelCatalog {
    public static var all: [SRModelInfo] {
        SRModelTable.specs.map {
            SRModelInfo(index: $0.index, key: $0.key, label: $0.label, menuName: $0.menuName, detail: $0.detail, nativeScale: $0.nativeScale)
        }
    }

    public static func blurMenuOptions() -> [(value: Int, title: String)] {
        [
            (0, "自动"),
            (2, "关"),
            (3, "固定缩放 50%"),
            (4, "固定缩放 25%"),
            (5, "固定缩放 75%"),
        ]
    }
}

public struct EdgeStats: Sendable {
    /// 上游 EstimateBlurWidth 返回的等效边缘模糊宽度 E（换算回原图像素尺度，无有效边缘时为 0）。
    public var edgeWidth: Double
    public var edgeWidthPx: Double
    /// P97 梯度幅值阈值（历史直方图阈值，纯色或低对比度图回退到 max(8, maxGm*0.4) 时返回该回退阈值）。
    public var p97: Double
    public var maxGradient: Double
    public var medianRatio: Double
    public var strongEdgeCount: Int
    public var previewWidth: Int
    public var previewHeight: Int

    public var edgeP97: Double { p97 }

    public init(edgeWidth: Double = 0, edgeWidthPx: Double? = nil, p97: Double = 0, maxGradient: Double = 0, medianRatio: Double = 0, strongEdgeCount: Int = 0, previewWidth: Int = 0, previewHeight: Int = 0) {
        self.edgeWidth = edgeWidth
        self.edgeWidthPx = edgeWidthPx ?? edgeWidth
        self.p97 = p97
        self.maxGradient = maxGradient
        self.medianRatio = medianRatio
        self.strongEdgeCount = strongEdgeCount
        self.previewWidth = previewWidth
        self.previewHeight = previewHeight
    }
}

public struct BlurPlan: Sendable {
    public var applyPreScale: Bool
    public var usesTwoStep: Bool
    public var step2Enabled: Bool
    public var preScale: Double
    public var preScaleInputWidth: Int
    public var preScaleInputHeight: Int
    public var step1ModelWidth: Int
    public var step1ModelHeight: Int
    public var step1OutputWidth: Int
    public var step1OutputHeight: Int
    public var step1NeedsResize: Bool
    public var step2Scale: Double
    public var outputWidth: Int
    public var outputHeight: Int
    public var desiredOutputWidth: Int
    public var desiredOutputHeight: Int
    public var outputCapped: Bool
    public var requestedScale: Double
    public var outputScale: Double
    public var edgeWidthPx: Double
    public var severity: BlurSeverity
    public var mode: BlurRepairMode
    public var suggestPreScale: Bool
    public var suggestedPreScale: Double
    public var suggestedMode: BlurRepairMode
    public var message: String
    public var modelAdvice: String

    public init(applyPreScale: Bool, usesTwoStep: Bool, step2Enabled: Bool, preScale: Double, preScaleInputWidth: Int, preScaleInputHeight: Int, step1ModelWidth: Int, step1ModelHeight: Int, step1OutputWidth: Int, step1OutputHeight: Int, step1NeedsResize: Bool, step2Scale: Double, outputWidth: Int, outputHeight: Int, desiredOutputWidth: Int, desiredOutputHeight: Int, outputCapped: Bool, requestedScale: Double, outputScale: Double, edgeWidthPx: Double, severity: BlurSeverity, mode: BlurRepairMode, suggestPreScale: Bool = false, suggestedPreScale: Double = 1.0, suggestedMode: BlurRepairMode = .auto, message: String, modelAdvice: String) {
        self.applyPreScale = applyPreScale
        self.usesTwoStep = usesTwoStep
        self.step2Enabled = step2Enabled
        self.preScale = preScale
        self.preScaleInputWidth = preScaleInputWidth
        self.preScaleInputHeight = preScaleInputHeight
        self.step1ModelWidth = step1ModelWidth
        self.step1ModelHeight = step1ModelHeight
        self.step1OutputWidth = step1OutputWidth
        self.step1OutputHeight = step1OutputHeight
        self.step1NeedsResize = step1NeedsResize
        self.step2Scale = step2Scale
        self.outputWidth = outputWidth
        self.outputHeight = outputHeight
        self.desiredOutputWidth = desiredOutputWidth
        self.desiredOutputHeight = desiredOutputHeight
        self.outputCapped = outputCapped
        self.requestedScale = requestedScale
        self.outputScale = outputScale
        self.edgeWidthPx = edgeWidthPx
        self.severity = severity
        self.mode = mode
        self.suggestPreScale = suggestPreScale
        self.suggestedPreScale = suggestedPreScale
        self.suggestedMode = suggestedMode
        self.message = message
        self.modelAdvice = modelAdvice
    }

    public var twoStep: Bool { usesTwoStep }
}

public struct BlurPlanSummary: Sendable {
    public var edgeP97: Double
    public var qualityLevel: String
    public var preScale: Double
    public var plannedWidth: Int
    public var plannedHeight: Int

    public init(edgeP97: Double = 0, qualityLevel: String = "清晰", preScale: Double = 1.0, plannedWidth: Int = 0, plannedHeight: Int = 0) {
        self.edgeP97 = edgeP97
        self.qualityLevel = qualityLevel
        self.preScale = preScale
        self.plannedWidth = plannedWidth
        self.plannedHeight = plannedHeight
    }
}

public struct ImageSRItemResult: Sendable {
    public var image: PixelFrame
    public var outputWidth: Int
    public var outputHeight: Int
    public var requestedScale: Int
    public var effectiveScale: Double
    public var tileCount: Int
    public var usedModelLabel: String

    public init(image: PixelFrame, outputWidth: Int, outputHeight: Int, requestedScale: Int, effectiveScale: Double, tileCount: Int, usedModelLabel: String) {
        self.image = image
        self.outputWidth = outputWidth
        self.outputHeight = outputHeight
        self.requestedScale = requestedScale
        self.effectiveScale = effectiveScale
        self.tileCount = tileCount
        self.usedModelLabel = usedModelLabel
    }
}

public enum SRRunnerError: Error, LocalizedError {
    case invalidInputSize
    case modelFileMissing(String)
    case sessionCreateFailed(String)
    case inferenceFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInputSize:
            return "无效的输入图像尺寸"
        case .modelFileMissing(let name):
            return "找不到超分模型文件: \(name)"
        case .sessionCreateFailed(let detail):
            return "ncnn 会话创建失败: \(detail)"
        case .inferenceFailed(let detail):
            return "超分推理失败: \(detail)"
        }
    }
}
