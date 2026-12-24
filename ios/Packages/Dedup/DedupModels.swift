import Foundation
import CoreGraphics
import ALHCore
import ALHPixel

// MARK: - Internal numeric / formatting helpers (C# parity)

/// C# `(int)Math.Round(double)` uses banker's rounding (MidpointRounding.ToEven).
@inline(__always)
func csRound(_ value: Double) -> Int {
    Int(value.rounded(.toNearestOrEven))
}

@inline(__always)
func csClamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T {
    Swift.min(Swift.max(v, lo), hi)
}

/// Formats with C# custom format `0.` + decimals '#' pattern (strips trailing zeros/dot), invariant locale.
func csFormat(_ value: Double, decimals: Int) -> String {
    let raw = String(format: String(format: "%%.%df", decimals), locale: Locale(identifier: "en_US_POSIX"), value)
    if decimals > 0 && raw.contains(".") {
        var s = raw
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
    return raw
}

/// C# `value:0%` or `value:0.#` etc. (percent multiplier applied before rounding).
func csPercent(_ value: Double, decimals: Int = 0) -> String {
    csFormat(value * 100.0, decimals: decimals) + "%"
}

// MARK: - Enums (raw Int values verified from DedupCore.cs / VideoJobModels.cs / VideoService.cs)

/// 去重模式：`VideoJobSpec.DedupLevel` / `SettingsStore.dedupMode`。
public enum VideoDedupMode: Int, CaseIterable, Sendable {
    case smart = 0
    case anime = 1
    case manual = 2

    public var title: String {
        switch self {
        case .smart: return "智能检测"
        case .anime: return "动漫模式"
        case .manual: return "手动"
        }
    }
}

/// 智能检测力度档位（`DedupTier`）：0=均衡, 1=激进, 2=保守。
public enum DedupSmartPreset: Int, CaseIterable, Sendable {
    case balanced = 0
    case aggressive = 1
    case conservative = 2

    public var title: String { DedupTier.name(rawValue) }
    public var force: Double { DedupTier.force(rawValue) }
}

/// 动漫去重档位（`DedupAlgorithms.AnimeDivisors` / `AnimeLabels`）：raw 0...4。
public enum DedupAnimeGear: Int, CaseIterable, Sendable {
    case removeOneTwo = 0       // 去除一拍二 2.0
    case removeOneThree = 1     // 去除一拍三 3.0
    case mixedOneTwoOneThree = 2 // 去除一拍二与一拍三 2.5
    case halfOneTwo = 3         // 半拍二 1.6
    case removeOneFour = 4      // 去除一拍四 4.0

    public var divisor: Double { DedupAlgorithms.animeDivisor(rawValue) }
    public var label: String { DedupAlgorithms.animeLabel(rawValue) }
}

/// 手动模式算法（`VideoJobSpec.DedupAlgo`）：0 内容帧率采样 / 1 帧差+SSIM / 2 重复帧检测(mpdecimate) / 3 画面变化阈值。
public enum DedupManualAlgorithm: Int, CaseIterable, Sendable {
    case contentFps = 0
    case frameDiffSsim = 1
    case mpDecimate = 2
    case sceneThreshold = 3

    public var label: String {
        switch self {
        case .contentFps: return "内容帧率采样"
        case .frameDiffSsim: return "帧差+SSIM"
        case .mpDecimate: return "重复帧检测"
        case .sceneThreshold: return "画面变化阈值"
        }
    }
}

/// 实际执行路径类别（C# `DedupExecutionKind`）。
public enum DedupExecutionKind: Int, Sendable {
    case passthrough = 0
    case floatingGrid = 1
    case ssimPerFrame = 2
    case mpDecimate = 3
    case sceneThreshold = 4
}

// MARK: - DedupGrayFrame

/// 纯托管灰度帧样本（C# `DedupGrayFrame` 值语义版）。
public struct DedupGrayFrame: Equatable, Sendable {
    public var data: [UInt8]
    public var width: Int
    public var height: Int

    public init(data: [UInt8], width: Int, height: Int) {
        self.data = data
        self.width = width
        self.height = height
    }

    public init(luma: [UInt8], width: Int, height: Int) {
        self.init(data: luma, width: width, height: height)
    }

    public static let invalid = DedupGrayFrame(data: [], width: 0, height: 0)

    public var valid: Bool {
        data.count > 0 && width > 0 && height > 0 && data.count == width * height
    }

    /// 从 ARGB(8888) 像素按电脑版 SampleGray(scale=16) 口径下采样 BT.601 灰度（1:1 `FromArgbDownsampled`）。
    public static func fromArgbDownsampled(pixels: [Int]?, srcW: Int, srcH: Int, scale: Int = 16) -> DedupGrayFrame {
        guard let pixels = pixels, srcW > 0, srcH > 0, pixels.count >= srcW * srcH else {
            return .invalid
        }
        let step = Swift.max(1, scale)
        let sw = Swift.max(1, srcW / step)
        let sh = Swift.max(1, srcH / step)
        var gray = [UInt8](repeating: 0, count: sw * sh)
        for y in 0..<sh {
            let sy = Swift.min(srcH - 1, y * step)
            let row = sy * srcW
            let dstRow = y * sw
            for x in 0..<sw {
                let sx = Swift.min(srcW - 1, x * step)
                let px = pixels[row + sx]
                let r = (px >> 16) & 0xFF
                let g = (px >> 8) & 0xFF
                let b = px & 0xFF
                gray[dstRow + x] = UInt8((r * 77 + g * 150 + b * 29) >> 8)
            }
        }
        return DedupGrayFrame(data: gray, width: sw, height: sh)
    }

    /// 从 ARGB(8888) 像素直接提取 BT.601 全亮度平面（1:1 `FromArgbFull`）。
    public static func fromArgbFull(pixels: [Int]?, w: Int, h: Int) -> DedupGrayFrame {
        guard let pixels = pixels, w > 0, h > 0, pixels.count >= w * h else {
            return .invalid
        }
        let len = w * h
        var gray = [UInt8](repeating: 0, count: len)
        for i in 0..<len {
            let px = pixels[i]
            let r = (px >> 16) & 0xFF
            let g = (px >> 8) & 0xFF
            let b = px & 0xFF
            gray[i] = UInt8((r * 77 + g * 150 + b * 29) >> 8)
        }
        return DedupGrayFrame(data: gray, width: w, height: h)
    }

    /// 1:1 对齐 C# `VideoBuffer.Gray(full:scene:)`（RGBA8 左上原点输入，BT.601 整数公式）。
    /// - `full = true`: step=1（过大图时按 C# 规则倍增 step），每格 1 个样本（全亮度平面，mpdecimate 用）。
    /// - `full = false`: step = `DedupAlgorithms.grayStep(width:height:)`，step>1 时每格 2×2 象限中心采样取平均。
    public init(pixelFrame frame: PixelFrame, full: Bool = false, scene: Bool = false) {
        let W = frame.width, H = frame.height
        guard W > 0, H > 0 else {
            self = .invalid
            return
        }
        var step = full ? 1 : DedupAlgorithms.grayStep(width: W, height: H)
        if full {
            while Swift.max(W / step, H / step) > 640 && Swift.min(W / (2 * step), H / (2 * step)) >= 16 {
                step *= 2
            }
        }
        let w = scene ? 32 : (W - 1) / step + 1
        let h = scene ? 32 : (H - 1) / step + 1
        let samples = (full || scene || step == 1) ? 1 : 2
        let px = frame.pixels
        var bytes = [UInt8](repeating: 0, count: w * h)
        for j in 0..<h {
            let y0 = scene ? (2 * j + 1) * H / 64 : j * step
            for i in 0..<w {
                let x0 = scene ? (2 * i + 1) * W / 64 : i * step
                var sum = 0
                for dy in 0..<samples {
                    for dx in 0..<samples {
                        let x = samples == 1 ? x0 : Swift.min(W - 1, x0 + (2 * dx + 1) * step / 4)
                        let y = samples == 1 ? y0 : Swift.min(H - 1, y0 + (2 * dy + 1) * step / 4)
                        let idx = (y * W + x) * 4
                        let red = Int(px[idx])
                        let green = Int(px[idx + 1])
                        let blue = Int(px[idx + 2])
                        sum += (77 * red + 150 * green + 29 * blue) >> 8
                    }
                }
                bytes[j * w + i] = UInt8(sum / (samples * samples))
            }
        }
        self.init(data: bytes, width: w, height: h)
    }

    /// 全亮度平面（`Gray(full: true)` 口径，用于 mpdecimate 或场景保护探针）。
    public static func fullLuma(of frame: PixelFrame) -> DedupGrayFrame {
        DedupGrayFrame(pixelFrame: frame, full: true)
    }
}

// MARK: - ContentFpsEstimate / FrameMotionStats

/// 内容帧率识别结果（C# `ContentFpsEstimate`）。
public struct ContentFpsEstimate: Equatable, Sendable {
    public var fps: Double
    public var period: Int
    public var confidence: Double
    public var meanGap: Double
    public var medianGap: Double
    public var continuous: Bool
    public var summary: String

    public init(fps: Double, period: Int, confidence: Double, meanGap: Double, medianGap: Double, continuous: Bool, summary: String) {
        self.fps = fps
        self.period = period
        self.confidence = confidence
        self.meanGap = meanGap
        self.medianGap = medianGap
        self.continuous = continuous
        self.summary = summary
    }
}

/// 4×4 宏观分块运动统计（C# `DedupAlgorithms.FrameMotionStats` 返回值）。
public struct FrameMotionStats: Equatable, Sendable {
    public var changedRatio: Double
    public var avgDiff: Double
    public var maxDiff: Double

    public init(changedRatio: Double, avgDiff: Double, maxDiff: Double) {
        self.changedRatio = changedRatio
        self.avgDiff = avgDiff
        self.maxDiff = maxDiff
    }

    public init(a: [UInt8], b: [UInt8], width: Int, height: Int, blockThr: Double = DedupAlgorithms.defaultBlockThr) {
        let r = DedupAlgorithms.frameMotionStats(a: a, b: b, width: width, height: height, blockThr: blockThr)
        self.init(changedRatio: r.changedRatio, avgDiff: r.avgDiff, maxDiff: r.maxDiff)
    }

    public init(a: DedupGrayFrame, b: DedupGrayFrame, blockThr: Double = DedupAlgorithms.defaultBlockThr) {
        self.init(a: a.data, b: b.data, width: a.width, height: a.height, blockThr: blockThr)
    }

    public static func compute(a: DedupGrayFrame, b: DedupGrayFrame, blockThr: Double = DedupAlgorithms.defaultBlockThr) -> FrameMotionStats {
        FrameMotionStats(a: a, b: b, blockThr: blockThr)
    }
}

// MARK: - DedupConfig

/// 去重模式配置（C# `DedupConfig` record struct，与 `VideoService.VideoOptions` 一一对应）。
public struct DedupConfig: Equatable, Sendable {
    public var level: Int
    public var smartMode: Int
    public var animeIndex: Int
    public var manualAlgo: Int
    public var manualContentFps: Double
    public var phaseAlign: Bool
    public var sadThr: Double
    public var ssimThr: Double
    public var protectSmallMotion: Bool
    public var mpHi: Int
    public var mpLo: Int
    public var mpFrac: Double
    public var sceneThr: Double

    public init(
        level: Int = 0,
        smartMode: Int = 0,
        animeIndex: Int = 0,
        manualAlgo: Int = 0,
        manualContentFps: Double = 12.0,
        phaseAlign: Bool = true,
        sadThr: Double = 3.0,
        ssimThr: Double = 0.97,
        protectSmallMotion: Bool = true,
        mpHi: Int = 12,
        mpLo: Int = 5,
        mpFrac: Double = 0.33,
        sceneThr: Double = 0.01
    ) {
        self.level = level
        self.smartMode = smartMode
        self.animeIndex = animeIndex
        self.manualAlgo = manualAlgo
        self.manualContentFps = manualContentFps
        self.phaseAlign = phaseAlign
        self.sadThr = sadThr
        self.ssimThr = ssimThr
        self.protectSmallMotion = protectSmallMotion
        self.mpHi = mpHi
        self.mpLo = mpLo
        self.mpFrac = mpFrac
        self.sceneThr = sceneThr
    }

    public init(policy: VideoDedupPolicy) {
        self.init(
            level: policy.level,
            smartMode: policy.smartMode,
            animeIndex: policy.animeIndex,
            manualAlgo: policy.manualAlgo,
            manualContentFps: policy.manualContentFps,
            phaseAlign: policy.phaseAlign,
            sadThr: policy.sadThr,
            ssimThr: policy.ssimThr,
            protectSmallMotion: policy.protectSmallMotion,
            mpHi: policy.mpHi,
            mpLo: policy.mpLo,
            mpFrac: policy.mpFrac,
            sceneThr: policy.sceneThr
        )
    }
}

// MARK: - VideoDedupPolicy

/// 对外完整去重策略（封装 `DedupConfig` + 开关 + 转场保护参数），对应 `VideoOptions` 与 `SettingsStore`。
public struct VideoDedupPolicy: Equatable, Sendable {
    public var enabled: Bool
    public var level: Int
    public var smartMode: Int
    public var animeIndex: Int
    public var manualAlgo: Int
    public var manualContentFps: Double
    public var phaseAlign: Bool
    public var sadThr: Double
    public var ssimThr: Double
    public var protectSmallMotion: Bool
    public var mpHi: Int
    public var mpLo: Int
    public var mpFrac: Double
    public var sceneThr: Double
    /// 场景切点保护（恢复被网格/算法丢弃的切点后首帧，对应 `protect` 与 VideoService.cs:883 恢复逻辑）。
    public var protectScenes: Bool
    public var sceneCutEnabled: Bool
    /// 转场判定强度百分比（`SceneCut / 100.0`，C# `SceneDetector.IsCut` 内夹到 [0.2, 0.8]，默认 40）。
    public var sceneCut: Int

    public init(
        enabled: Bool = false,
        level: Int = 0,
        smartMode: Int = 0,
        animeIndex: Int = 0,
        manualAlgo: Int = 0,
        manualContentFps: Double = 12.0,
        phaseAlign: Bool = true,
        sadThr: Double = 3.0,
        ssimThr: Double = 0.97,
        protectSmallMotion: Bool = true,
        mpHi: Int = 12,
        mpLo: Int = 5,
        mpFrac: Double = 0.33,
        sceneThr: Double = 0.01,
        protectScenes: Bool = true,
        sceneCutEnabled: Bool = true,
        sceneCut: Int = 40
    ) {
        self.enabled = enabled
        self.level = level
        self.smartMode = smartMode
        self.animeIndex = animeIndex
        self.manualAlgo = manualAlgo
        self.manualContentFps = manualContentFps
        self.phaseAlign = phaseAlign
        self.sadThr = sadThr
        self.ssimThr = ssimThr
        self.protectSmallMotion = protectSmallMotion
        self.mpHi = mpHi
        self.mpLo = mpLo
        self.mpFrac = mpFrac
        self.sceneThr = sceneThr
        self.protectScenes = protectScenes
        self.sceneCutEnabled = sceneCutEnabled
        self.sceneCut = sceneCut
    }

    public init(settings: SettingsStore) {
        self.init(
            enabled: settings.dedupEnabled,
            level: settings.dedupMode,
            smartMode: settings.dedupSmart,
            animeIndex: settings.dedupAnime,
            manualAlgo: settings.dedupAlgo,
            manualContentFps: settings.dedupContentFps,
            phaseAlign: settings.dedupPhaseAlign,
            sadThr: settings.dedupSad,
            ssimThr: settings.dedupSsim,
            protectSmallMotion: true,
            mpHi: settings.dedupHi,
            mpLo: settings.dedupLo,
            mpFrac: settings.dedupFrac,
            sceneThr: settings.dedupSceneThr,
            protectScenes: settings.dedupProtectScenes,
            sceneCutEnabled: settings.sceneCutEnabled,
            sceneCut: settings.sceneCut
        )
    }

    public init(config: DedupConfig, enabled: Bool = true) {
        self.init(
            enabled: enabled,
            level: config.level,
            smartMode: config.smartMode,
            animeIndex: config.animeIndex,
            manualAlgo: config.manualAlgo,
            manualContentFps: config.manualContentFps,
            phaseAlign: config.phaseAlign,
            sadThr: config.sadThr,
            ssimThr: config.ssimThr,
            protectSmallMotion: config.protectSmallMotion,
            mpHi: config.mpHi,
            mpLo: config.mpLo,
            mpFrac: config.mpFrac,
            sceneThr: config.sceneThr
        )
    }

    public var config: DedupConfig { DedupConfig(policy: self) }

    /// C# `VideoOptions.DedupPerFrame`。
    public var dedupPerFrame: Bool {
        if level == 0 { return true }
        if level == 2 { return manualAlgo != 0 }
        return false
    }

    // Convenience aliases matching prompt / VideoOptions names.
    public var mode: Int {
        get { level }
        set { level = newValue }
    }
    public var dedupMode: Int {
        get { level }
        set { level = newValue }
    }
    public var dedupSmart: Int {
        get { smartMode }
        set { smartMode = newValue }
    }
    public var dedupAnime: Int {
        get { animeIndex }
        set { animeIndex = newValue }
    }
    public var dedupAlgo: Int {
        get { manualAlgo }
        set { manualAlgo = newValue }
    }
    public var dedupContentFps: Double {
        get { manualContentFps }
        set { manualContentFps = newValue }
    }
    public var dedupFps: Double {
        get { manualContentFps }
        set { manualContentFps = newValue }
    }
    public var dedupPhaseAlign: Bool {
        get { phaseAlign }
        set { phaseAlign = newValue }
    }
    public var dedupSad: Double {
        get { sadThr }
        set { sadThr = newValue }
    }
    public var dedupSsim: Double {
        get { ssimThr }
        set { ssimThr = newValue }
    }
    public var dedupProtectScenes: Bool {
        get { protectScenes }
        set { protectScenes = newValue }
    }
    public var dedupHi: Int {
        get { mpHi }
        set { mpHi = newValue }
    }
    public var dedupLo: Int {
        get { mpLo }
        set { mpLo = newValue }
    }
    public var dedupFrac: Double {
        get { mpFrac }
        set { mpFrac = newValue }
    }
    public var dedupSceneThr: Double {
        get { sceneThr }
        set { sceneThr = newValue }
    }
    public var protect: Bool {
        get { protectScenes }
        set { protectScenes = newValue }
    }

    /// C# `DedupModeName(VideoOptions)`。
    public var modeName: String {
        switch level {
        case 0: return "智能检测"
        case 1: return "动漫模式"
        default:
            switch manualAlgo {
            case 1: return "手动-帧差+SSIM"
            case 2: return "手动-重复帧检测"
            case 3: return "手动-画面变化阈值"
            default: return "手动-内容帧率采样"
            }
        }
    }

    /// C# `DescribeOptions` 中「去除重复帧 …」的值部分。
    public var summary: String {
        guard enabled else { return "关" }
        switch level {
        case 2:
            switch manualAlgo {
            case 1:
                return "开(\(modeName)/快筛 \(csFormat(sadThr, decimals: 2))/相似度 \(csFormat(ssimThr, decimals: 3))/微动防线 \(protectSmallMotion ? "开" : "关"))"
            case 2:
                return "开(\(modeName)/变化 \(mpHi)/相似 \(mpLo)/比例 \(csFormat(mpFrac, decimals: 2)))"
            case 3:
                return "开(\(modeName)/阈值 \(csFormat(sceneThr, decimals: 3)))"
            default:
                return "开(\(modeName) \(csFormat(manualContentFps, decimals: 2))fps/相位对齐 \(phaseAlign ? "开" : "关"))"
            }
        case 1:
            return "开(\(modeName)/\(DedupAlgorithms.animeLabel(animeIndex))/相位对齐 \(phaseAlign ? "开" : "关"))"
        default:
            return "开(\(modeName)/\(DedupTier.name(smartMode)))"
        }
    }
}
