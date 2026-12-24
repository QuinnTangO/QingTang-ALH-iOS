// Ported from ALH-Pro-Mobile v1.1.0 Services/RifePolicy.cs and RifeModelSpec.cs,
// plus PadAlignFor / runtime retry rules from RifeService.cs.
import Foundation

public enum RifeBackend: String, Sendable {
    case half = "Half"
    case full = "Full"
    case cpu = "Cpu"

    public static let Half = RifeBackend.half
    public static let Full = RifeBackend.full
    public static let Cpu = RifeBackend.cpu
}

public enum RifePolicyError: Error {
    case invalidDimensions(width: Int, height: Int)
    case cpuIsLastBackend
}

/// 1:1 port of `RifeModelSpec` (RifeModelSpec.cs).
public struct RifeModelSpec: Equatable {
    public var Key: String
    public var Label: String
    public var ParamAsset: String
    public var BinAsset: String
    public var TimestepPlane: Bool
    public var SupportsHalfResFlow: Bool
    public var HalfResFlowParamAsset: String
    public var HalfResFlow: Bool

    public init(Key: String = "", Label: String = "", ParamAsset: String = "", BinAsset: String = "",
                TimestepPlane: Bool = true, SupportsHalfResFlow: Bool = false,
                HalfResFlowParamAsset: String = "", HalfResFlow: Bool = false) {
        self.Key = Key
        self.Label = Label
        self.ParamAsset = ParamAsset
        self.BinAsset = BinAsset
        self.TimestepPlane = TimestepPlane
        self.SupportsHalfResFlow = SupportsHalfResFlow
        self.HalfResFlowParamAsset = HalfResFlowParamAsset
        self.HalfResFlow = HalfResFlow
    }

    public func WithHalfResFlow(_ enabled: Bool) -> RifeModelSpec {
        if !enabled || HalfResFlowParamAsset.isEmpty { return self }
        var copy = self
        copy.ParamAsset = HalfResFlowParamAsset
        copy.HalfResFlow = true
        return copy
    }
}

/// 1:1 port of `RifeModels` (RifeModelSpec.cs:48-97).
public enum RifeModels {
    public static let BalancedIndex = 0
    public static let QualityIndex = 1

    public static let Balanced = RifeModelSpec(
        Key: "rife413_lite",
        Label: "RIFE 4.13-lite 均衡",
        ParamAsset: "models/video/rife413_flownet.param",
        BinAsset: "models/video/rife413_flownet.bin",
        TimestepPlane: true,
        SupportsHalfResFlow: true,
        HalfResFlowParamAsset: "models/video/rife413_halfresflow.param"
    )

    public static let Quality = RifeModelSpec(
        Key: "rife46",
        Label: "RIFE 4.6 高质量",
        ParamAsset: "models/video/rife46.param",
        BinAsset: "models/video/rife46.bin",
        TimestepPlane: true,
        SupportsHalfResFlow: false,
        HalfResFlowParamAsset: "models/video/rife46_halfresflow.param"
    )

    public static func ByIndex(_ index: Int) -> RifeModelSpec {
        index == QualityIndex ? Quality : Balanced
    }

    public static func Resolve(_ modelIndex: Int, _ halfResFlowRequested: Bool) -> RifeModelSpec {
        let spec = ByIndex(modelIndex)
        if !spec.SupportsHalfResFlow || !halfResFlowRequested { return spec }
        return spec.WithHalfResFlow(true)
    }

    public static func SupportsHalfResFlow(_ modelIndex: Int) -> Bool {
        modelIndex == BalancedIndex
    }
}

/// Inference plan result. `W`/`H` are the logical target (crop) size returned by C# `RifePolicy.Plan`;
/// `PaddedW`/`PaddedH` (also exposed as `InferenceW`/`InferenceH`) are the actual network input tensor
/// dimensions computed by `Infer` in RifeService.cs:1049-1050.
public struct RifePlan: Equatable {
    public var SourceW: Int
    public var SourceH: Int
    public var W: Int
    public var H: Int
    public var Budget: Int64
    public var Quality: Int
    public var HalfResFlow: Bool
    public var PadAlign: Int
    public var PaddedW: Int
    public var PaddedH: Int
    public var TimestepW: Int
    public var TimestepH: Int
    public var ScaleX: Double
    public var ScaleY: Double

    public init(SourceW: Int, SourceH: Int, W: Int, H: Int, Budget: Int64, Quality: Int,
                HalfResFlow: Bool, PadAlign: Int, PaddedW: Int, PaddedH: Int,
                TimestepW: Int, TimestepH: Int, ScaleX: Double, ScaleY: Double) {
        self.SourceW = SourceW
        self.SourceH = SourceH
        self.W = W
        self.H = H
        self.Budget = Budget
        self.Quality = Quality
        self.HalfResFlow = HalfResFlow
        self.PadAlign = PadAlign
        self.PaddedW = PaddedW
        self.PaddedH = PaddedH
        self.TimestepW = TimestepW
        self.TimestepH = TimestepH
        self.ScaleX = ScaleX
        self.ScaleY = ScaleY
    }

    public var w: Int { W }
    public var h: Int { H }
    public var budget: Int64 { Budget }
    public var halfResFlow: Bool { HalfResFlow }
    public var padAlign: Int { PadAlign }
    public var paddedW: Int { PaddedW }
    public var paddedH: Int { PaddedH }
    public var InferenceW: Int { PaddedW }
    public var InferenceH: Int { PaddedH }
    public var inferenceW: Int { PaddedW }
    public var inferenceH: Int { PaddedH }
    public var timestepW: Int { TimestepW }
    public var timestepH: Int { TimestepH }
    public var Scale: Double { ScaleX }
    public var scale: Double { ScaleX }

    /// Returns a copy padded at `align` (recomputes padded dims and time-plane dims).
    public func WithPadAlign(_ align: Int) -> RifePlan {
        let a = max(1, align)
        let pw = (W + a - 1) / a * a
        let ph = (H + a - 1) / a * a
        let ts = RifePolicy.TimestepSize(pw, ph, HalfResFlow)
        var copy = self
        copy.PadAlign = a
        copy.PaddedW = pw
        copy.PaddedH = ph
        copy.TimestepW = ts.w
        copy.TimestepH = ts.h
        return copy
    }
}

public enum RifeAction: String, Sendable {
    case proceed
    case retryAlign64
    case downgradeBackend
    case fallbackCpu
    case scaleDown

    public static let Proceed = RifeAction.proceed
    public static let RetryAlign64 = RifeAction.retryAlign64
    public static let DowngradeBackend = RifeAction.downgradeBackend
    public static let FallbackCpu = RifeAction.fallbackCpu
    public static let ScaleDown = RifeAction.scaleDown
}

public struct RifeDecision: Equatable {
    public var action: RifeAction
    public var backend: RifeBackend
    public var padAlign: Int
    public var scale: Double
    public var quality: Int
    public var halfResFlow: Bool
    public var shouldRetry: Bool
    public var reason: String

    public init(action: RifeAction, backend: RifeBackend, padAlign: Int, scale: Double,
                quality: Int, halfResFlow: Bool, shouldRetry: Bool, reason: String) {
        self.action = action
        self.backend = backend
        self.padAlign = padAlign
        self.scale = scale
        self.quality = quality
        self.halfResFlow = halfResFlow
        self.shouldRetry = shouldRetry
        self.reason = reason
    }

    public var Action: RifeAction { action }
    public var Backend: RifeBackend { backend }
    public var PadAlign: Int { padAlign }
    public var Scale: Double { scale }
    public var ShouldRetry: Bool { shouldRetry }
}

public enum RifePolicy {
    public static let HalfResFlowMaxPixels: Int64 = 2_100_000
    public static let HalfResFlowMaxSide = 1920

    private static var is64BitProcessDefault: Bool { MemoryLayout<Int>.size == 8 }

    /// RifePolicy.cs:25-30
    public static func Threads(_ requested: Int, _ nativeBig: Int, _ gear: Int, _ pixels: Int64) -> Int {
        if gear >= 3 || pixels < 1_000_000 || nativeBig <= 0 || nativeBig >= requested {
            return requested
        }
        return min(requested, max(2, nativeBig + (gear == 1 ? 1 : 2)))
    }

    public static func ProbeKey(_ threads: Int, _ side: Int) -> String {
        "|threads=\(threads)|side=\(side)"
    }

    /// RifePolicy.cs:36-38 (C# nullable `available >= (1792L << 20)` is false when nil).
    public static func BenchmarkSide(_ halfFlow: Bool, _ pixels: Int64, _ available: Int64?) -> Int {
        if !halfFlow { return 320 }
        if let available = available, pixels >= 1_300_000, available >= (1792 << 20) {
            return 896
        }
        return 640
    }

    /// RifePolicy.cs:49-59
    public static func PreferDetail(_ w: Int, _ h: Int, _ quality: Int, _ available: Int64?,
                                    is64BitProcess: Bool? = nil) -> Bool {
        let is64 = is64BitProcess ?? is64BitProcessDefault
        if quality != 0 || !is64 || w <= 0 || h <= 0 { return false }
        guard let normal = try? Plan(w, h, quality, false, is64BitProcess: is64),
              let flow = try? Plan(w, h, quality, true, is64BitProcess: is64) else { return false }
        if normal.W == w && normal.H == h { return false }
        let allowance = Int64(w) * Int64(h) * 12 + (32 << 20)
        return flow.W >= normal.W && flow.H >= normal.H
            && (flow.W > normal.W || flow.H > normal.H)
            && (available.map { flow.Budget + allowance <= $0 } ?? (flow.Budget <= normal.Budget))
    }

    /// RifePolicy.cs:61-62. For `halfResFlow` pass the network input size (`PaddedW`, `PaddedH`),
    /// matching RifeService.RunPair (RifeService.cs:628,1072).
    public static func TimestepSize(_ w: Int, _ h: Int, _ halfResFlow: Bool) -> (w: Int, h: Int) {
        halfResFlow ? (w / 2, h / 2) : (w, h)
    }

    public static func ReleaseAfterJob(_ budget: Int64) -> Bool {
        budget >= (768 << 20)
    }

    /// RifePolicy.cs:66-71 (Half -> Full -> Cpu; Cpu throws InvalidOperationException).
    public static func Next(_ backend: RifeBackend) throws -> RifeBackend {
        switch backend {
        case .half: return .full
        case .full: return .cpu
        case .cpu: throw RifePolicyError.cpuIsLastBackend
        }
    }

    /// Non-throwing variant returning nil for CPU.
    public static func NextOrNil(_ backend: RifeBackend) -> RifeBackend? {
        switch backend {
        case .half: return .full
        case .full: return .cpu
        case .cpu: return nil
        }
    }

    /// Exact C# `PadAlignFor` (RifeService.cs:657-660): half-res-flow requires 64 alignment
    /// so the internal 1/2-resolution flow network sees multiples of 32; normal model uses `_padAlign` (32).
    public static func PadAlignFor(_ halfResFlow: Bool, _ currentPadAlign: Int = 32) -> Int {
        halfResFlow ? max(currentPadAlign, 64) : currentPadAlign
    }

    /// Exact 32-vs-64 retry predicate from RifeService.cs:1007:
    /// `padAlign < 64 && (((w + 31) & 32) != 0 || ((h + 31) & 32) != 0)` (only when 32-align
    /// actually differs from 64-align).
    public static func Needs64AlignRetry(_ w: Int, _ h: Int, _ currentPadAlign: Int) -> Bool {
        currentPadAlign < 64 && (((w + 31) & 32) != 0 || ((h + 31) & 32) != 0)
    }

    /// Exact C# `Plan` (RifePolicy.cs:74-100 and overload 107-133).
    public static func Plan(_ width: Int, _ height: Int, _ quality: Int, _ halfResFlow: Bool = false,
                            is64BitProcess: Bool? = nil) throws -> RifePlan {
        let is64 = is64BitProcess ?? is64BitProcessDefault
        if width < 1 || height < 1 || width > 16384 || height > 16384 {
            throw RifePolicyError.invalidDimensions(width: width, height: height)
        }
        let pixels = Int64(width) * Int64(height)

        if halfResFlow {
            let maxPixels: Int64 = is64 ? HalfResFlowMaxPixels : 196_608
            var w = width, h = height
            if Int64(w) * Int64(h) > maxPixels || max(w, h) > HalfResFlowMaxSide {
                var scale = (Double(maxPixels) / Double(pixels)).squareRoot()
                let sideScale = Double(HalfResFlowMaxSide) / Double(max(width, height))
                if sideScale < scale { scale = sideScale }
                w = max(32, (Int((Double(width) * scale).rounded(.down))) & ~1)
                h = max(32, (Int((Double(height) * scale).rounded(.down))) & ~1)
                while (Int64(w) * Int64(h) > maxPixels || max(w, h) > HalfResFlowMaxSide) && !(w == 32 && h == 32) {
                    w = max(32, (w - 2) & ~1)
                    h = max(32, (h - 2) & ~1)
                }
            }
            let paddedFull = Int64((w + 63) & ~63) * Int64((h + 63) & ~63)
            let budget = pixels * 32 + (paddedFull / 4) * 2048 + (96 << 20)
            let align = PadAlignFor(true)
            let pw = (w + align - 1) / align * align
            let ph = (h + align - 1) / align * align
            let ts = TimestepSize(pw, ph, true)
            return RifePlan(SourceW: width, SourceH: height, W: w, H: h, Budget: budget, Quality: quality,
                            HalfResFlow: true, PadAlign: align, PaddedW: pw, PaddedH: ph,
                            TimestepW: ts.w, TimestepH: ts.h,
                            ScaleX: Double(w) / Double(width), ScaleY: Double(h) / Double(height))
        }

        let limit: Int64 = !is64 ? 196_608 : (quality == 1 ? 320_000 : 600_000)
        var divisor = (quality == 1 || pixels > 2_200_000) ? 2 : 1
        var w = width, h = height
        func paddedArea() -> Int64 {
            Int64((w + 63) & ~63) * Int64((h + 63) & ~63)
        }
        if divisor > 1 || paddedArea() > limit || max(w, h) > 2048 {
            divisor = max(2, divisor)
            repeat {
                w = max(32, (width / divisor) & ~1)
                h = max(32, (height / divisor) & ~1)
                divisor += 1
            } while paddedArea() > limit || max(w, h) > 2048
        }
        let budget = pixels * 32 + paddedArea() * 2048 + (96 << 20)
        let align = PadAlignFor(false, 32)
        let pw = (w + align - 1) / align * align
        let ph = (h + align - 1) / align * align
        let ts = TimestepSize(pw, ph, false)
        return RifePlan(SourceW: width, SourceH: height, W: w, H: h, Budget: budget, Quality: quality,
                        HalfResFlow: false, PadAlign: align, PaddedW: pw, PaddedH: ph,
                        TimestepW: ts.w, TimestepH: ts.h,
                        ScaleX: Double(w) / Double(width), ScaleY: Double(h) / Double(height))
    }

    public static func Plan(width: Int, height: Int, quality: Int, halfResFlow: Bool = false) throws -> RifePlan {
        try Plan(width, height, quality, halfResFlow)
    }

    public static func MakePlan(width: Int, height: Int, quality: Int, halfResFlow: Bool = false) -> RifePlan? {
        try? Plan(width, height, quality, halfResFlow)
    }

    /// Sanitizes and clamps a scale multiplier. NaN / Inf / <= 0 fall back to 1.0.
    /// (iOS convenience helper — C# derives scales from Plan's W/H directly.)
    public static func ClampInferenceScale(_ scale: Double, minScale: Double = 0.1, maxScale: Double = 1.0) -> Double {
        if scale.isNaN || scale.isInfinite || scale <= 0 { return 1.0 }
        return min(maxScale, max(minScale, scale))
    }

    public static func IsHalfResFlowModel(_ spec: RifeModelSpec) -> Bool {
        spec.HalfResFlow
    }

    public static func IsHalfResFlowModel(paramAsset: String) -> Bool {
        paramAsset.contains("halfresflow")
    }

    /// Explicit 32 -> 64 grid-fallback decision mirroring RifeService.cs:1007-1021.
    public static func DecideGridFallback(width: Int, height: Int, padAlign: Int,
                                          outputInvalid: Bool) -> (shouldRetry: Bool, padAlign: Int) {
        if outputInvalid && Needs64AlignRetry(width, height, padAlign) {
            return (true, 64)
        }
        return (false, padAlign)
    }

    /// Runtime retry / fallback policy combining RifeService.cs:1007-1025 (NaN / invalid output ->
    /// 64-align retry before switching backend) and RifeService.cs:1270-1290 (`RifePolicy.Next`
    /// Half -> Full -> Cpu with `_padAlign` reset to 32 on backend switch), plus terminal scale-down
    /// when CPU itself fails or memory budget is exceeded. Documented in API.md.
    public static func Decide(
        width: Int, height: Int, quality: Int,
        halfResFlow: Bool = false,
        backend: RifeBackend = .half,
        padAlign: Int? = nil,
        scaleFactor: Double = 1.0,
        outputInvalid: Bool = false,
        errorText: String? = nil,
        availableMemory: Int64? = nil
    ) -> RifeDecision {
        let safeScale = ClampInferenceScale(scaleFactor)
        let plan = try? Plan(width, height, quality, halfResFlow)
        let targetW = plan?.W ?? max(32, width)
        let targetH = plan?.H ?? max(32, height)
        let baseAlign = padAlign ?? 32
        let currentAlign = PadAlignFor(halfResFlow, baseAlign)

        let badText: Bool = {
            guard let e = errorText else { return false }
            return e.contains("无效数值") || e.contains("NaN") || e.contains("nan")
                || e.contains("非有限") || e.localizedCaseInsensitiveContains("non-finite")
        }()
        let invalid = outputInvalid || badText
        let isNaNOutput = errorText?.contains("无效数值") == true || errorText?.contains("NaN") == true

        if invalid {
            // C# retries 64-align on "无效数值" only when 32 vs 64 padding actually differs.
            if currentAlign < 64 && Needs64AlignRetry(targetW, targetH, currentAlign) && (isNaNOutput || outputInvalid) {
                return RifeDecision(action: .retryAlign64, backend: backend, padAlign: 64, scale: safeScale,
                                    quality: quality, halfResFlow: halfResFlow, shouldRetry: true,
                                    reason: "32 对齐输出无效数值，按 64 对齐重试")
            }
            if let next = NextOrNil(backend) {
                let nextAlign = PadAlignFor(halfResFlow, 32)
                return RifeDecision(action: next == .cpu ? .fallbackCpu : .downgradeBackend,
                                    backend: next, padAlign: nextAlign, scale: safeScale,
                                    quality: quality, halfResFlow: halfResFlow, shouldRetry: true,
                                    reason: "后端降级 \(backend.rawValue) -> \(next.rawValue)，重试同一对")
            }
            // C# CPU is last backend (Next throws on Cpu); iOS terminal fallback reduces scale.
            return RifeDecision(action: .scaleDown, backend: .cpu, padAlign: currentAlign,
                                scale: max(0.25, safeScale * 0.85),
                                quality: quality, halfResFlow: halfResFlow, shouldRetry: true,
                                reason: "CPU 补帧仍失败，降低推理比例重试")
        }

        if let avail = availableMemory, let p = plan, p.Budget > avail, safeScale > 0.25 {
            return RifeDecision(action: .scaleDown, backend: backend, padAlign: currentAlign,
                                scale: max(0.25, safeScale * 0.85),
                                quality: quality, halfResFlow: halfResFlow, shouldRetry: true,
                                reason: "估算内存预算超过可用内存，预缩重试")
        }

        return RifeDecision(action: .proceed, backend: backend, padAlign: currentAlign, scale: safeScale,
                            quality: quality, halfResFlow: halfResFlow, shouldRetry: false, reason: "正常")
    }
}
