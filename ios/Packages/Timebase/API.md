# ALHTimebase — Public API & Pipeline Integration Guide

Faithful port of **Android ALH-Pro-Mobile v1.1.0** C# sources (`87ffb29`, tag `v1.1.0`).
Module target: `ALHTimebase` (`ios/Package.swift` deps: `ALHCore`, `ALHPixel`, `CAlhBridge`).
Imports used: `Foundation`, `Darwin` (only in `AlhFlowPolicy.swift` for `memset`/`sysctlbyname`/`usleep`), `ALHCore`, `ALHPixel`, `CAlhBridge` (only in `AlhFlowPolicy.swift`). No `UIKit`, no `ALHDedup`. Swift 5 mode, `#file` in tests. Every public struct has an explicit `public init(...)`.

Files:
- `FrameTimebase.swift` — `FrameTimebase`, `FrameTimebaseState`, `InterpolationSpan`
- `SceneDetector.swift` — `SceneDetector`, `SceneProbe`, `SceneEvaluation`
- `RifePolicy.swift` — `RifePolicy`, `RifePlan`, `RifeDecision`, `RifeAction`, `RifeBackend`, `RifeModelSpec`, `RifeModels`, `RifePolicyError`
- `AlhFlowPolicy.swift` — `AlhFlowPolicy` (returns C `AlhConfig`, links `CAlhBridge`)
- `JobThrottle.swift` — `JobThrottle` (instance-based, thread-safe via `NSLock`, injectable clock/sleep/thermal)

---

## 1. `FrameTimebase` (`FrameTimebase.swift`)

### Exact C# `FrameTimebase` static methods (`FrameTimebase.cs:18-144`)
C# PascalCase names kept verbatim (unlabeled arguments like C#), plus idiomatic camelCase labeled aliases.

```swift
public final class FrameTimebase {
    public static let UsPerSecond: Int64            // 1_000_000
    public static let MaxTailIntervals: Int         // 64
    public static let AlignToleranceUs: Int64       // 2

    public static func NormalizeFps(_ fpsTimeline: Double, _ fpsKey: Double) -> Double
    public static func FallbackStepSec(_ fpsTimeline: Double, _ fpsKey: Double) -> Double
    public static func SourceStep(_ priorUs: Int64, _ currentUs: Int64, _ nominal: Double, _ usePts: Bool) -> Double
    public static func TrackTail(_ trackUs: Int64, _ firstUs: Int64, _ lastUs: Int64, _ fallback: Double) -> Double
    public static func ToUs(_ seconds: Double) -> Int64   // AwayFromZero; NaN/Inf/<=0 -> 0; >=9e18 -> Int64.max
    public static func IsValidStep(_ seconds: Double) -> Bool
    public static func EffectiveDuration(_ durations: [Double]?, _ index: Int, _ fallbackStepSec: Double) -> Double
    public static func PlanTailHoldPtsUs(_ lastPtsUs: Int64, _ totalUs: Int64, _ prevDeltaUs: Int64,
                                         _ fpsTimeline: Double, _ fpsKey: Double) -> [Int64]
```
CamelCase aliases: `normalizeFps(fpsTimeline:fpsKey:)`, `fallbackStepSec(fpsTimeline:fpsKey:)`, `sourceStep(priorUs:currentUs:nominal:usePts:)`, `trackTail(trackUs:firstUs:lastUs:fallback:)`, `toUs(_:)`, `effectiveDuration(durations:index:fallbackStepSec:)`, `planTailHoldPtsUs(lastPtsUs:totalUs:prevDeltaUs:fpsTimeline:fpsKey:)`.

### Instance timeline facade (iOS convenience around `FrameTimebaseState`)
Accumulates `Double` seconds (`_timeSec += duration`), rounds to µs **only** via `ToUs`. Assigned sample PTS is `ToUs(_timeSec)` **before** advancing `_timeSec` (first sample PTS = 0, matching C# `PeekNextPtsUs` + `Commit`).

```swift
public init(fpsTimeline: Double, fpsKey: Double? = nil)   // fpsKey defaults to fpsTimeline
public convenience init(fps: Double)
public var TimelineFps: Double { get }
public var NextPtsUs: Int64 { get }
public var EndUs: Int64 { get }                 // == ToUs(total accumulated seconds)
public var LastQueuedPtsUs: Int64 { get }
public var QueuedFrames: Int { get }
public var PrevDeltaUs: Int64 { get }
public var TailHoldUs: Int64 { get }            // max(0, EndUs - LastQueuedPtsUs)
public var QueuedPtsUs: [Int64] { get }
public func Reset()
public func PeekNextPtsUs() -> Int64
@discardableResult public func Commit(durations: [Double]?, index: Int) -> Int64
public func Skip(durations: [Double]?, index: Int)
public func NoteAlreadyQueuedFirst(_ ptsUs: Int64)
public func BeginAfterFirstAlreadyQueued(_ durations: [Double]?)
@discardableResult public func AddOutput(_ durationSec: Double) -> Int64
@discardableResult public func addOutput(durationSec: Double) -> Int64
public func RoundToSourceFps(_ ptsUs: Int64) -> Int64
public func WindowAverageSourceFps(_ sourcePtsUs: [Int64]? = nil, window: Int = 32) -> Double
public func FinalizeClamp(totalUs: Int64? = nil) -> [Int64]
public func FinalizedPTS(totalUs: Int64? = nil) -> [Int64]
public static func RoundUsToCfrTimebase(_ ptsUs: Int64, fps: Double, previousPtsUs: Int64? = nil, foldZero: Bool = true) -> Int64
```
- `FinalizeClamp(totalUs:)` returns **extra duplicate-last-frame PTS values** to enqueue *after* the last sample (never changes `W`/`H` or duration of existing samples), from exact C# `PlanTailHoldPtsUs`. Empty when no padding needed. Pass those tail frames to the encoder and the MP4 last-sample-duration rule (`lastDuration = lastPTS - prevPTS`) lands the container end on `EndUs` (`±1 µs` for odd µs difference).
- `RoundUsToCfrTimebase` (iOS wrapper, not a literal C# symbol): rounds `ptsUs` to nearest CFR tick `ToUs(round(ptsUs/1e6*fps)/fps)`; when `previousPtsUs` is given and `foldZero` is true, folds any colliding/zero-delta result forward to `previousPtsUs + 1`.

### `FrameTimebaseState` (1:1 C# `FrameTimebaseState`, `FrameTimebase.cs:212-305`)
Matches `MediaFrameIO.FrameEncodeSession` lifecycle:
```swift
public init(fpsTimeline: Double, fpsKey: Double)
// Properties: TimelineFps, NextPtsUs, EndUs, LastQueuedPtsUs, QueuedFrames, PrevDeltaUs, TailHoldUs
public func Reset()
public func NoteAlreadyQueuedFirst(_ ptsUs: Int64)
public func BeginAfterFirstAlreadyQueued(_ durations: [Double]?)
public func PeekNextPtsUs() -> Int64
public func Commit(_ durations: [Double]?, _ index: Int)
public func Skip(_ durations: [Double]?, _ index: Int)
public func PlanTailHold() -> [Int64]
```

### `InterpolationSpan` (1:1 C# `InterpolationSpan`, `FrameTimebase.cs:153-206`)
```swift
public init(factor: Int)                     // factor >= 1 (precondition)
public var Hold: Bool { get }
public var Phases: [Float]? { get }          // non-nil when cadence steps inside span are non-uniform and !Hold
public var Slots: Int { get }                // _steps.count * factor (samples emitted by this span)
public func Append(_ seconds: Double, _ keep: Bool, _ gridStep: Double, _ pause: Bool) -> Bool // true => emit span now
public func Duration(_ slot: Int) -> Double  // duration (sec) of output slot 0..<Slots
public func Phase(_ slot: Int) -> Float      // interpolation t for slot 1..<Slots (0 returns 0)
```

---

## 2. `SceneDetector` (`SceneDetector.swift`)

Exact static formula from `SceneDetector.cs:10-15` and stateful pipeline from `VideoStream.cs:136-152`, `VideoService.cs:1568-1654`, `VideoBuffer.cs:141-184`.

```swift
public struct SceneProbe: Equatable {
    public var gray: [UInt8]      // 32×32 (1024 bytes), gray = (77R+150G+29B)>>8
    public var meanR: Int, meanG: Int, meanB: Int  // integer mean (sums / 1024)
    public init(gray: [UInt8], meanR: Int, meanG: Int, meanB: Int)
}
public struct SceneEvaluation {
    public var isCut: Bool, threshold: Double, lumaDifference: Double, motionMedian: Double,
               histogramCorrelation: Double
    public var rgbDifference: Int
    public init(isCut: Bool, threshold: Double, lumaDifference: Double, motionMedian: Double,
                histogramCorrelation: Double, rgbDifference: Int)
}
public final class SceneDetector {
    public static let HistoryMaxSize = 30          // VideoStream.cs:149 (Count > 30 -> RemoveAt(0))
    public static let HistoryMinForMedian = 8      // VideoStream.cs:144 (Count >= 8)
    public static let DefaultSceneCut = 40         // VideoJobModels.cs:126

    public init(sceneCut: Int = 40)                // clamps slider to 0...100
    public convenience init(threshold: Double)     // converts 0...1 threshold back to slider
    public private(set) var sceneCut: Int
    public private(set) var threshold: Double     // sceneCut / 100.0 (raw, unclamped)
    public private(set) var history: [Double]
    public private(set) var lastEvaluation: SceneEvaluation?

    public static func ThresholdForSceneCut(_ sceneCut: Double) -> Double   // sceneCut / 100.0
    public static func ClampedThreshold(_ threshold: Double) -> Double      // clamp [0.2, 0.8]
    public func SetSceneThreshold(_ slider: Int)   // clamps 0...100, updates threshold = slider/100
    public func setSceneThreshold(slider: Int)
    public func ResetHistory()

    // Exact C# SceneDetector.IsCut
    public static func IsCut(_ threshold: Double, _ lumaDifference: Double, _ motionMedian: Double,
                             _ histogramCorrelation: Double, _ rgbDifference: Int) -> Bool
    public static func IsCut(threshold: Double, lumaDifference: Double, motionMedian: Double,
                             histogramCorrelation: Double, rgbDifference: Int) -> Bool

    // Stateful evaluation (StreamCut formula + history)
    @discardableResult public func IsCut(_ a: SceneProbe, _ b: SceneProbe, record: Bool = true) -> Bool
    public func IsCut(left: SceneProbe, right: SceneProbe, record: Bool = true) -> Bool
    public func IsCut(_ left: PixelFrame, _ right: PixelFrame, record: Bool = true) -> Bool
    public func Evaluate(_ a: SceneProbe, _ b: SceneProbe, threshold: Double? = nil, record: Bool = true) -> SceneEvaluation

    public static func StreamCut(_ a: SceneProbe, _ b: SceneProbe, _ threshold: Double,
                                 history: inout [Double], record: Bool = true) -> Bool
    public static func Probe(_ frame: PixelFrame) -> SceneProbe
    public static func HistCorr(_ a: [UInt8], _ b: [UInt8]) -> Double
    public static func MeanAbsDiff(_ a: [UInt8], _ b: [UInt8]) -> Double
    public static func MedianAverage(_ values: [Double]) -> Double  // middle-pair average for even counts
}
```
Formula details (verified in source):
- Slider default `40` → `threshold = 0.40`. `IsCut` internally clamps `limit` to `[0.2, 0.8]`.
- `delta = MeanAbsDiff(grayA, grayB) / 255.0` (normalized 0…1 luma MAD).
- `motionMedian` = `MedianAverage(history)` only when `history.count >= 8`, else `0`; median uses **average of two middle values** for even counts (`VideoService.Median`, lines 1585–1596), distinct from `DedupCore.Median`.
- `IsCut`: `(lumaDiff >= max(limit, 1.8 * motionMedian) && histCorr < 0.6) || Double(rgbDiff) >= 375.0 * limit` where `rgbDiff = |ar-br| + |ag-bg| + |ab-bb|`.
- `HistCorr` uses **32 bins** (`gray >> 3`), returns `1.0` if `variance <= 0` or lengths mismatch/empty.
- Pass `record: false` when re-testing a skipped anchor without polluting cut history (`VideoService.cs:883-884`).

---

## 3. `RifePolicy` (`RifePolicy.swift`)

Exact `RifePolicy.cs` + `RifeModelSpec.cs` + `RifeService.cs` alignment/retry rules.

### Types
```swift
public enum RifeBackend: String, Sendable { case half = "Half", full = "Full", cpu = "Cpu"
    static let Half = .half; static let Full = .full; static let Cpu = .cpu } // PascalCase aliases

public enum RifePolicyError: Error { case invalidDimensions(width: Int, height: Int), case cpuIsLastBackend }

public struct RifeModelSpec: Equatable {
    // Key, Label, ParamAsset, BinAsset, TimestepPlane, SupportsHalfResFlow, HalfResFlowParamAsset, HalfResFlow
    public init(Key: String = "", Label: String = "", ParamAsset: String = "", BinAsset: String = "",
                TimestepPlane: Bool = true, SupportsHalfResFlow: Bool = false,
                HalfResFlowParamAsset: String = "", HalfResFlow: Bool = false)
    public func WithHalfResFlow(_ enabled: Bool) -> RifeModelSpec
}
public enum RifeModels {
    static let BalancedIndex = 0; static let QualityIndex = 1
    static let Balanced: RifeModelSpec // rife413_lite, SupportsHalfResFlow=true, param rife413_flownet.param
    static let Quality: RifeModelSpec  // rife46, SupportsHalfResFlow=false, param rife46.param
    static func ByIndex(_ index: Int) -> RifeModelSpec
    static func Resolve(_ modelIndex: Int, _ halfResFlowRequested: Bool) -> RifeModelSpec
    static func SupportsHalfResFlow(_ modelIndex: Int) -> Bool
}

public struct RifePlan: Equatable {
    public var SourceW: Int, SourceH: Int
    public var W: Int, H: Int              // logical target / crop size from C# Plan
    public var Budget: Int64               // C# memory budget estimate (uses 64-pad area in estimate!)
    public var Quality: Int
    public var HalfResFlow: Bool
    public var PadAlign: Int               // 32 normal, 64 half-res-flow
    public var PaddedW: Int, PaddedH: Int  // actual tensor input dims = alignUp(W/H, PadAlign)
    public var TimestepW: Int, TimestepH: Int // TimestepSize(PaddedW, PaddedH, HalfResFlow)
    public var ScaleX: Double, ScaleY: Double // W/SourceW, H/SourceH
    public init(SourceW: Int, SourceH: Int, W: Int, H: Int, Budget: Int64, Quality: Int,
                HalfResFlow: Bool, PadAlign: Int, PaddedW: Int, PaddedH: Int,
                TimestepW: Int, TimestepH: Int, ScaleX: Double, ScaleY: Double)
    // Aliases: w, h, budget, halfResFlow, padAlign, paddedW, paddedH, InferenceW/H (=PaddedW/H),
    // inferenceW/H, timestepW/H, Scale, scale
    public func WithPadAlign(_ align: Int) -> RifePlan
}
```

### Static methods
```swift
public enum RifePolicy {
    static let HalfResFlowMaxPixels: Int64 = 2_100_000
    static let HalfResFlowMaxSide = 1920

    static func Threads(_ requested: Int, _ nativeBig: Int, _ gear: Int, _ pixels: Int64) -> Int
    static func ProbeKey(_ threads: Int, _ side: Int) -> String
    static func BenchmarkSide(_ halfFlow: Bool, _ pixels: Int64, _ available: Int64?) -> Int
    static func PreferDetail(_ w: Int, _ h: Int, _ quality: Int, _ available: Int64?,
                             is64BitProcess: Bool? = nil) -> Bool
    static func TimestepSize(_ w: Int, _ h: Int, _ halfResFlow: Bool) -> (w: Int, h: Int)
    static func ReleaseAfterJob(_ budget: Int64) -> Bool
    static func Next(_ backend: RifeBackend) throws -> RifeBackend       // Half->Full->Cpu; Cpu throws
    static func NextOrNil(_ backend: RifeBackend) -> RifeBackend?
    static func PadAlignFor(_ halfResFlow: Bool, _ currentPadAlign: Int = 32) -> Int
    static func Needs64AlignRetry(_ w: Int, _ h: Int, _ currentPadAlign: Int) -> Bool

    static func Plan(_ width: Int, _ height: Int, _ quality: Int, _ halfResFlow: Bool = false,
                     is64BitProcess: Bool? = nil) throws -> RifePlan
    static func Plan(width: Int, height: Int, quality: Int, halfResFlow: Bool = false) throws -> RifePlan
    static func MakePlan(width: Int, height: Int, quality: Int, halfResFlow: Bool = false) -> RifePlan?

    static func ClampInferenceScale(_ scale: Double, minScale: Double = 0.1, maxScale: Double = 1.0) -> Double
    static func IsHalfResFlowModel(_ spec: RifeModelSpec) -> Bool
    static func IsHalfResFlowModel(paramAsset: String) -> Bool
    static func DecideGridFallback(width: Int, height: Int, padAlign: Int,
                                   outputInvalid: Bool) -> (shouldRetry: Bool, padAlign: Int)

    static func Decide(width: Int, height: Int, quality: Int,
                       halfResFlow: Bool = false, backend: RifeBackend = .half,
                       padAlign: Int? = nil, scaleFactor: Double = 1.0,
                       outputInvalid: Bool = false, errorText: String? = nil,
                       availableMemory: Int64? = nil) -> RifeDecision
}
```
`Decide` / `RifeDecision` (retry policy combining `RifeService.cs:1007-1025` and `1270-1290`):
- `public enum RifeAction: String, Sendable`: `.proceed`, `.retryAlign64`, `.downgradeBackend`, `.fallbackCpu`, `.scaleDown` (also PascalCase static aliases `.Proceed`, `.RetryAlign64`, `.DowngradeBackend`, `.FallbackCpu`, `.ScaleDown`).
- `RifeDecision` fields: `action`, `backend`, `padAlign`, `scale`, `quality`, `halfResFlow`, `shouldRetry`, `reason` (+ PascalCase computed aliases `Action`, `Backend`, `PadAlign`, `Scale`, `ShouldRetry`), explicit `public init(action:backend:padAlign:scale:quality:halfResFlow:shouldRetry:reason:)`.
- Order in `Decide` on invalid/NaN output (`outputInvalid == true` or `errorText` containing `"无效数值"`/`NaN`):
  1. `.retryAlign64` (`padAlign = 64`, same `backend`) when `currentAlign < 64` and `Needs64AlignRetry(plan.W, plan.H, currentAlign)` (i.e. 32-pad ≠ 64-pad). `halfResFlow` starts at align 64, so it skips directly to step 2.
  2. Backend switch via `RifePolicy.Next` with `padAlign` reset to `PadAlignFor(halfResFlow, 32)` (`32` normal, `64` half-flow): `Half→Full` gives `.downgradeBackend`, `Full→Cpu` gives `.fallbackCpu`.
  3. When `backend == .cpu` already (C# `Next` would throw; iOS terminal fallback): `.scaleDown` with `scale = max(0.25, safeScale * 0.85)`.
- When output is valid but `Plan.Budget > availableMemory` (if supplied): `.scaleDown` (`scale * 0.85`, min 0.25). Otherwise `.proceed` with `scale` sanitized via `ClampInferenceScale` (NaN/Inf/≤0 → 1.0).

Key exact numbers:
- `Plan` non-half limit = `600_000` (quality 0/other), `320_000` (quality 1), `196_608` (32-bit); `divisor` starts `2` when `quality == 1 || pixels > 2_200_000`, else `1`; loop steps `divisor` up until `64-padded area <= limit` and `max(w, h) <= 2048` with `w = max(32, (width/divisor) & ~1)`. Budget uses **64-pad** area ×2048 (`pixels*32 + padArea*2048 + 96MiB`), independent of runtime `PadAlign` (32 or 64).
- `Plan` half-flow limit = `2_100_000` pixels & `maxSide = 1920` (64-bit), scaled by `min(sqrt(maxPixels/pixels), 1920/maxSide)` floored to even dims ≥32 with shrink-by-2 loop; `PadAlignFor(true)` is always **64** (`RifeService.cs:657-660`), so padded tensor dims are multiples of 64 and time plane dims are `(PaddedW/2, PaddedH/2)`.

---

## 4. `AlhFlowPolicy` (`AlhFlowPolicy.swift`, `import CAlhBridge`)

Exact `AlhFlowService.cs` v2 config:
```swift
public enum AlhFlowPolicy {
    public static let OutCapBytes: Int64                 // 67_108_864 (64 MiB)
    public static let ManagedDecisions: Int32            // ALH_F_DEDUP_OFF | ALH_F_SCENE_OFF = 10
    public static let FlagDedupOn, FlagDedupOff, FlagSceneOn, FlagSceneOff, FlagDetailOn, FlagDetailOff: Int32
    public static let ExpectedTierFingerprints: [UInt32] // [0x5E8D2BBC, 0x6EE8B03F, 0x49173343] for tiers 0,1,2

    public static func ClampTier(_ tier: Int) -> Int     // 0...2
    public static func TierName(_ tier: Int) -> String
    public static func AlhThreads(bigCores: Int, intraThreads: Int) -> Int
    public static func DefaultThreads() -> Int           // 1...8, big-core rule + fallback cores-1
    public static func SceneCutThreshold(_ sceneCut: Double) -> Double // managed = sceneCut/100.0

    // Exact C# MakeV2Config (AlhFlowService.cs:591-604)
    public static func MakeV2Config(tier: Int, width: Int, height: Int, threads: Int? = nil) -> AlhConfig
    public static func MakeConfig(tier: Int, width: Int, height: Int, threads: Int? = nil) -> AlhConfig
    public static func makeConfig(tier: Int, width: Int, height: Int, threads: Int? = nil) -> AlhConfig

    // Non-default explicit native kernel toggle config
    public static func makeKernelConfig(tier: Int, width: Int, height: Int, threads: Int? = nil,
                                        kernelDedup: Bool = false, kernelSceneCut: Bool = false,
                                        sceneCutThr: Float = 0.0, dedupThr: Float = 0.0,
                                        detail: Bool? = nil) -> AlhConfig

    public static func MaxPairFrames(_ width: Int, _ height: Int) -> Int
    public static func CanInterpPair(_ width: Int, _ height: Int, _ nk: Int) -> Bool
    public static func TierFingerprint(_ tier: Int) -> UInt32
    public static func BuildTag() -> String
}
```
**Verified C# behavior for `makeConfig`:**
- `abi_version = 2` (`ALH_ABI_VERSION`), `struct_size = sizeof(AlhConfig) = 60`, `tier` clamped 0…2, `width`/`height` passed verbatim (must be even for YUV420 `alh_interp_*`), `threads` explicit in `1...8` (`threads: 0` or nil → `DefaultThreads()`).
- `flags = ManagedDecisions = ALH_F_DEDUP_OFF | ALH_F_SCENE_OFF = 10` (`AlhFlowService.cs:44-46, 214, 601`), **regardless of UI dedup / scene-cut toggles** because C# `VideoService` performs dedup and scene-cut detection itself. No `ALH_F_DETAIL_*` bits are set (`detail` stays on tier preset).
- `scene_cut_thr = 0` and `dedup_thr = 0` (`AlhFlowService.cs:602-603`). Native interprets `<= 0` as auto (`scene_cut_thr` default 26 gray, `dedup_thr` auto noise-adaptive: `alhift.cpp:406-407`) and ignores them anyway since kernel dedup & scene cut are OFF. The slider value is used only by managed `SceneDetector` as `SceneCut / 100.0`.
- `AlhFlowService.cs:597` assigns `tier` verbatim from `EnsureV2Context` (which already applies `ClampTier` at line 526); our builder applies `ClampTier` directly.

Usage:
```swift
var cfg = AlhFlowPolicy.makeConfig(tier: settings.alhTier, width: w, height: h)
guard let ctx = alh_create(&cfg) else { /* fall back to RIFE, as VideoService.cs:701-705 */ fatalError() }
defer { alh_destroy(ctx) }
```

---

## 5. `JobThrottle` (`JobThrottle.swift`)

Instance-based port of static C# `JobThrottle` + `ThrottlePolicy`. Thread-safe via `NSLock`; `sleep` closure receives **seconds**.

```swift
public final class JobThrottle {
    public static let MaxSleepSliceMs = 100   // JobThrottle.cs:103,119

    public init(settings: SettingsStore? = nil,
                nowSeconds: (() -> Double)? = nil,     // default: ProcessInfo.systemUptime (sec)
                sleep: ((Double) -> Void)? = nil,     // default: usleep (sec -> µs)
                thermalRemainingProvider: (() -> Double)? = nil) // returns remaining [0,1] or -1 unknown

    public var thermalRemainingProvider: (() -> Double)? // mutable override; wins over ProcessInfo thermalState
    public var Resumed: Bool                  // foreground/visible flag (C# JobThrottle.Resumed, default true)
    public var Gear: Int { get set }          // get/set clamps 1...3 (default settings?.perfGear ?? 2)
    public var ActiveGear: Int { get }        // clamped gear (JobThrottle.cs:32)
    public var GearText: String { get }       // exact Chinese status text e.g. "前台温控 · 等待 52%"
    public var LastFrameMs: Double { get }    // current 8-window average compute ms

    public func SetGear(_ value: Int)         // clamp 1...3 (JobThrottle.cs:31)
    public static func GearName(_ gear: Int) -> String // 1 "保守", 2 "均衡", 3 "全速"
    public func ApplySettingsGear()           // applies live settings.perfGear when constructed with settings

    // Exact ThrottlePolicy static methods (ThrottlePolicy.cs:9-50)
    public static func Remaining(_ raw: Double) -> Double
    public static func Ratio(_ visible: Bool, _ gear: Int, _ remaining: Double) -> Double
    public static func PacedDelay(_ visible: Bool, _ gear: Int, _ remaining: Double,
                                  _ averageMs: Double, carry: inout Double) -> Int
    public static func Delay(_ visible: Bool, _ gear: Int, _ remaining: Double, _ averageMs: Double) -> Int
    public static func ThermalPenalty(_ visible: Bool, _ gear: Int, _ remaining: Double) -> Double
    public func Factor(visible: Bool? = nil, remaining: Double? = nil) -> Double
    public func ThermalPenalty(visible: Bool? = nil, remaining: Double? = nil) -> Double

    public func ReportFrameMs(_ ms: Double)   // exact 8-sample moving window, NOT EMA (see below)
    public func ResetSamples()                // resets window/carry/slept & reloads settings.perfGear
    @discardableResult public func Wait(isCancelled: (() -> Bool)? = nil) -> Int  // returns ms slept
    public func WaitAsync()                   // sync wrapper of Wait() for C# naming
    @discardableResult public func Tick() -> Int // alias for Wait()
    public func AfterTile(_ gear: Int, _ elapsedMs: Double, isCancelled: (() -> Bool)? = nil)
    public func PreviewDelayMs() -> Int       // non-mutating preview

    public static func FromStatus(_ status: Int) -> Double // exact Android ThermalStatus table
    public static func HeadroomForThermalState(_ state: ProcessInfo.ThermalState) -> Double
}
```

Exact constants verified in C#:
- `Ratio(visible, gear, remaining)` (`ThrottlePolicy.cs:9-26`):
  - gear 3 (全速) → always `0` and bypasses thermal (`JobThrottle.cs:127-128` passes `head = -1` for gear ≥ 3).
  - baseline `pacing` = gear 1: `visible ? 0.04 : 0.30`; gear 2: `0`. (Gear 2 baseline equals gear 3's numeric ratio `0` at normal temperature; they differ because gear 3 bypasses thermal heat penalties and gear 2 is thermally throttled.)
  - heat by `remaining` (`1 - thermalHeadroomRaw`, i.e. thermal pressure): `<=0.05` → `gear1 ? 0.50 : 0.35`; `<=0.18` → `0.25 : 0.15`; `<0.30` → `0.12 : 0.05`; else `0`. Ratio = `pacing + (1 - pacing) * heat`. Unknown headroom (`< 0` or non-finite) → baseline `pacing` only.
- `PacedDelay` (`ThrottlePolicy.cs:29-39`):
  - carry only kept for gear 1 (`gear != 1` resets `carry = 0`); also reset when visibility flips (`JobThrottle.cs:140`).
  - `ms = averageMs * Ratio(...) + carry`; `limit = (remaining ∈ [0, 0.18]) ? 500 : (gear == 1 && !visible ? 300 : 100)` ms; `delay = (!ms.isFinite || ms < 2) ? 0 : Int(min(ms, limit))`; `carry = (gear == 1 && ms > 0 && ms < limit) ? ms - delay : 0`.
- `ReportFrameMs` (`JobThrottle.cs:70-91`): accepts `ms` only if `ms > 0`, not NaN, `ms <= 300000`. Computes `work = max(1, ms - _sleptMs)` (subtracting milliseconds already slept by `Wait`), clears `_sleptMs = 0`, pushes into **8-slot circular window** and sets `_lastFrameMs = mean(window)`. This is a sliding mean, not an EMA.
- Sleep slicing: `Wait` sleeps `min(100, delay)` ms slices via `sleep(slice/1000.0)`, adds each slice to `_sleptMs` (so next `ReportFrameMs` subtracts it — no double-pacing), stops early if `Resumed` or `Gear` changes mid-wait (`JobThrottle.cs:96-108`). `AfterTile` sleeps ≤100 ms slices for `DelayForWork(gear, visible, elapsedMs)` without touching `_sleptMs` (exact C# `JobThrottle.cs:111-123`).
- Thermal mapping (`JobThrottle.cs:223-241` + iOS bridge):
  - Android `FromStatus`: status 0/1 → `0.8`, 2 → `0.45`, 3 → `0.15`, 4/5/6 → `0.0`, unknown → `-1.0`. Headroom cached 2000 ms (`JobThrottle.cs:163`).
  - iOS `ProcessInfo.thermalState`: `.nominal` → Android status 0 (`0.8`), `.fair` → status 1 (`0.8`), `.serious` → status 2 (`0.45`), `.critical` → status 3 (`0.15`). No precise `GetThermalHeadroom` equivalent on iOS, so coarse mapping is used directly (set `thermalRemainingProvider` for custom/benchmark headroom).

---

## Pipeline call sequence (mirrors `VideoService.cs` / `VideoStream.cs` order)

Verified C# call sites: `VideoService.cs:564` (`JobThrottle.ResetSamples()`), `:712-714` (`AlhFlowService.BeginRun` / `RifeService.BeginRun`), `:780-790` (dedup session + history list), `:874` (`SourceStep`), `:883-890` (recovered cut + `span.Append`), `:893-993` (`Pair` / `Emit` loop), `:996-1005` (`ReportFrameMs` then `WaitAsync`), `MediaFrameIO.cs:1046-1049,1332-1350,1441-1443,1490-1548` (encode timebase + tail hold).

1. **Job start**
   - `let throttle = JobThrottle(settings: .shared)` → `throttle.ResetSamples()` (and `throttle.SetGear(gear)` if job snapshot overrides settings gear).
   - ALH engine: `var cfg = AlhFlowPolicy.makeConfig(tier: tier, width: w, height: h)` → `let ctx = alh_create(&cfg)` (non-nil; else fall back to RIFE for the whole job per `VideoService.cs:701-705`). Kernel flags already disable native dedup & scene cut. Check `AlhFlowPolicy.CanInterpPair(w, h, nk)` before sending large multi-frame pairs.
   - RIFE engine: resolve model via `RifeModels.Resolve(modelIndex, halfResFlowRequested)`, compute `let plan = try RifePolicy.Plan(width: w, height: h, quality: quality, halfResFlow: spec.HalfResFlow)`. Optionally tune threads with `RifePolicy.Threads(requested, nativeBig, throttle.ActiveGear, Int64(w*h))` (`RifeService.cs:879-881`).
   - `let scene = SceneDetector(sceneCut: optSceneCut)` (default 40). Dedup itself belongs to the sibling `ALHDedup` module (not imported here); its `Keep` decisions feed `keep` below.

2. **Per decoded pair / span**
   - `let delta = FrameTimebase.SourceStep(lastPtsUs, nextPtsUs, nominal, vfrActive)` (`VideoService.cs:874`), `lastPtsUs = nextPtsUs`.
   - If `!keep && optSceneCutEnabled`: check `scene.IsCut(leftPixelFrame, rightPixelFrame, record: false)` for anchor recovery (don't pollute history), and for kept pairs use `scene.IsCut(a, b, record: true)` (equivalent to `StreamCut(a, b, opt.SceneCut / 100.0, history)`). Cut pairs skip interpolation (`VideoService.cs:923`).
   - Feed cadence window into `InterpolationSpan(factor: factor)`: `if !span.Append(delta, keep, dedupGridStep, interpolate && delta > 4 * nominal) { continue }`. `span.Slots` is the number of output samples for this span (1 when `span.Hold`, else `factor` per source interval accumulated in span).

3. **Per output sample in span (`slots` samples)**
   - Sample 0 is the left source frame with duration `span.Duration(0)`; samples `1..<span.Slots` are interpolated frames at `span.Phase(i)` and duration `span.Duration(i)` (`VideoService.cs:983-993`); final endpoint emitted with `span.Duration(span.Slots - 1)` / track tail `FrameTimebase.TrackTail(...)` per `VideoService.cs:901-923`.
   - For RIFE `i` in `1..<span.Slots`:
     - Pre-scale `img0`, `img1` to `plan.W × plan.H` if different from source (C# `RifeService.cs:985-994` uses `Plan` output dims).
     - Effective `padAlign`: start from `plan.PadAlign` (`32` normal, `64` half-flow). On invalid/NaN output call `RifePolicy.Decide(...)` with current `backend` and `padAlign`: act on `.retryAlign64` (`padAlign = 64`, rerun same pair on same backend), `.downgradeBackend` / `.fallbackCpu` (switch `RifeBackend` via `RifePolicy.Next` and reset `padAlign` per decision, recreate network context for backend), `.scaleDown` (re-run `Plan` on `Int(Double(w) * decision.scale)` / `Int(Double(h) * decision.scale)` or pre-scale inputs by `decision.scale`).
     - Pad input tensors to `p.PaddedW × p.PaddedH` (`p = plan.WithPadAlign(padAlign)`), build time plane `in2` filled with `time` at dims `p.TimestepW × p.TimestepH` (`(PaddedW, PaddedH)` normal, `(PaddedW/2, PaddedH/2)` half-flow — `RifeService.cs:628,1049-1072`). Run network, crop to `plan.W × plan.H` (or padded-aligned origin crop) and resize back to source `w × h` (`RifeService.cs:1027-1034`).
     - Release cached ncnn nets after job if `RifePolicy.ReleaseAfterJob(plan.Budget)` (`VideoService.cs:975`).
   - **Throttle before each emitted sample** (`VideoService.cs:1001-1005`):
     ```swift
     let nowMs = /* monotonic ms since previous emit */;
     throttle.ReportFrameMs(emitIndex == 0 ? 0 : nowMs - pauseDeltaMs)
     if !optUpscaling { throttle.Wait() } // returns ms slept; subtracts via _sleptMs on next ReportFrameMs
     ```
     For upscale jobs paced per tile instead, call `throttle.AfterTile(gear, elapsedMs)` per tile (`JobThrottle.cs:110` comment) and do not double-wait in `Emit`.

4. **Encoding PTS & tail hold (choose A or B)**
   - **A — exact `FrameEncodeSession` 1:1 (`FrameTimebaseState`):**
     - Init `let encTB = FrameTimebaseState(fpsTimeline: fpsTimeline, fpsKey: fpsKey)`.
     - First frame sent at PTS 0: `encTB.NoteAlreadyQueuedFirst(0)`; `encTB.BeginAfterFirstAlreadyQueued(durations)` (sets `_nextPtsUs = ToUs(d0)` for the next sample, skipping re-sending `frames[0]`).
     - For each subsequent sample `i` with duration list `durations`: feed with PTS `encTB.PeekNextPtsUs()`, then call `encTB.Commit(durations, i)`. On skipped/failed frame call `encTB.Skip(durations, i)` (advances time, emits nothing).
     - Finish: for every PTS `q` in `encTB.PlanTailHold()`, enqueue a duplicate of the last frame and advance/commit (`lastPtsUs` becomes `q`). Muxer then closes container at `EndUs` (`±1 µs` rounding), matching `MediaFrameIO.cs:1490-1548`.
   - **B — convenience `FrameTimebase` accumulator:**
     - `let tb = FrameTimebase(fpsTimeline: fpsTimeline, fpsKey: fpsKey)`; call `tb.AddOutput(durationSec)` for every sample emitted in order (returns strictly increasing PTS).
     - Finish: for each `pts` in `tb.FinalizeClamp()` emit one more copy of the last frame with PTS `pts` (or pass your target duration via `FinalizeClamp(totalUs:)`).
   - Do **not** truncate `1/fps` to integer µs per frame (e.g. 33333) — always accumulate `Double` seconds and let `ToUs` round. `SourceStep` / `TrackTail` preserve VFR source intervals and real track tail duration.

---

## Honest deviations & source-vs-brief notes (verified against v1.1.0 `87ffb29`)

The brief's guessed names/constants differed from actual v1.1.0 C# in several places. Ground truth in the C# files wins; wrappers are provided where helpful and marked below:

1. **FrameTimebase names**: v1.1.0 `FrameTimebase.cs` is a *static* class plus `FrameTimebaseState` and `InterpolationSpan`. `AddOutput`, `RoundToSourceFps`, `WindowAverageSourceFps`, `FinalizeClamp`, `RoundUsToCfrTimebase` do **not** exist as literal C# names. We ported `FrameTimebase` static methods, `FrameTimebaseState`, and `InterpolationSpan` 1:1, and provided those convenience names with documented semantics on top. Rounding is C# `Math.Round(us, MidpointRounding.AwayFromZero)` (Swift `.toNearestOrAwayFromZero`), never banker's rounding.
2. **SceneDetector numbers**: `SceneDetector.cs` is a 5-line static formula. The surrounding code lives in `VideoStream.cs:136-152` + `VideoService.cs:1568-1654` + `VideoBuffer.cs:141-184`:
   - Histogram is **32 bins** (`a[i] >> 3` into `int[32]`), **not 64 bins**.
   - Motion median history uses `history.Count >= 8` and cap `> 30` removal (max **30** entries), **not** `min 4 / max 31`; median for even counts averages the middle two (`VideoService.Median`).
   - `SceneDetector` has no `SetSceneThreshold` method in C#; C# passes `opt.SceneCut / 100.0` (slider 0…100, default 40 → `0.4`) and `IsCut` clamps to `[0.2, 0.8]`. Our `SetSceneThreshold` sets exactly `slider / 100.0`.
3. **RifePolicy names**: `RifePolicy` is in `RifePolicy.cs` (134 lines), not top of `RifeService.cs`. Literal `Decide`, `DecideGridFallback`, `ClampInferenceScale`, `IsHalfResFlowModel` do not exist in C#. Ported 1:1: `Plan` (both overloads), `TimestepSize`, `Threads`, `ProbeKey`, `BenchmarkSide`, `PreferDetail`, `HalfResFlowMaxPixels=2_100_000`, `HalfResFlowMaxSide=1920`, `ReleaseAfterJob`, `Next`, `RifeModelSpec`/`RifeModels`. The retry/scale helpers compose exact `RifeService.cs` rules (`PadAlignFor`, 32→64 `"无效数值"` retry with exact `(w+31)&32` test, `Next` Half→Full→Cpu with `_padAlign` reset to 32). Only documented iOS additions are terminal `.scaleDown` when CPU itself fails (C# throws `InvalidOperationException` there) and `availableMemory` budget scale-down.
   - Note `Budget` uses 64-padded area (`(w+63)&~63`) per C# `Plan`, whereas runtime tensor `PaddedW/H` uses `PadAlign` (32 for normal, 64 for half-flow) — so `Budget` area can be slightly larger than `PaddedW*PaddedH` on normal runs. This matches C#.
4. **AlhFlow flags & thresholds**: C# `MakeV2Config` hardcodes `flags = ManagedDecisions = ALH_F_DEDUP_OFF | ALH_F_SCENE_OFF` (`10`) and `scene_cut_thr = 0f`, `dedup_thr = 0f`, and never passes `ALH_F_DETAIL_*`. UI `dedup` / `sceneCutEnabled` toggles do **not** change native flags because C# handles both outside the kernel. Native `scene_cut_thr` therefore stays `0` (not a formula from the slider); the slider formula `sceneCut / 100.0` is used by managed `SceneDetector`. `makeKernelConfig` is provided only if a caller explicitly wants native toggles. Tier fingerprints verified at runtime: tier 0 `0x5E8D2BBC`, tier 1 `0x6EE8B03F`, tier 2 `0x49173343`.
5. **JobThrottle factors / EMA / mapping**: C# `JobThrottle` + `ThrottlePolicy` use an **8-sample moving average** of `max(1, ms - _sleptMs)`, **not** EMA. Gear baseline ratios are gear 1 `0.04` visible / `0.30` background, gear 2 `0`, gear 3 `0` (with gear 3 bypassing thermal sensors) — **not** `0.65 / 0.85 / 1.0`. Sleep slice size is **100 ms**, delay caps are **100 ms** default, **300 ms** gear-1 background, **500 ms** when `remaining ∈ [0, 0.18]`. Carry is kept only for gear 1 and resets on visibility change. Android `FromStatus` maps `0/1→0.8, 2→0.45, 3→0.15, 4/5/6→0` (so Android Light=1 is `0.8`, and iOS `.critical` mapped to Android Severe(3) gives `0.15` per brief's Severe+ instruction; use `FromStatus(4)` / provider `0.0` for `0.0`). C# precise `GetThermalHeadroom` (10s cache) has no iOS API; coarse `thermalState` mapping + 2s cache is used.

---

## Test verification

- Standalone driver: `TestsStandalone/ALHTimebase/main.swift` — **2,253 assertions, 0 failures**, includes `alh_create`/`alh_destroy` for all 3 tiers and `alh_tier_fingerprint` checks.
- XCTest: `ios/Tests/ALHTimebaseTests/ALHTimebaseTests.swift` (`ALHTimebaseTests`, 10 test methods, `Placeholder.swift` removed) — typechecked and executed standalone (10/10 passed) without running root `swift test`.
- Note on `scripts/module-test.sh` (unmodified per scope rules): when a module imports `CAlhBridge` (`USE_BRIDGE=1`), script line 33 passes `-Wl,-rpath,...` directly to `swiftc` (rejected by Swift driver; needs `-Xlinker -rpath -Xlinker <path>`) and omits `-framework AppKit` needed by static `libMoltenVK.a` (`NSApplication`/`NSScreen`/`NSView`). To run the script unmodified, we used a temporary `xcrun` wrapper in `PATH` that rewrites `-Wl,-rpath,` to `-Xlinker` arguments and adds `-framework AppKit` when `-lvulkan.1` is linked. No repo script or manifest was edited.
