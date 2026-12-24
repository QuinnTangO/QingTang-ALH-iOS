# ALHDedup — Public API Reference (for downstream pipeline integration)

Swift 5 module `ALHDedup` (`ios/Packages/Dedup/`).
Dependencies: `Foundation`, `CoreGraphics`, `ALHCore` (`SettingsStore`), `ALHPixel` (`PixelFrame`). **Does NOT depend on `ALHTimebase`.**

All frame pixels are **RGBA8 interleaved, top-left origin** (`PixelFrame.pixels`, `4` bytes/pixel). Grayscale uses C# BT.601 integer weights `(77*R + 150*G + 29*B) >> 8`.

> **Upstream fidelity note**: upstream Android v1.1.0 `DedupCore.cs` defines `DedupConfig`, `DedupEngineSession`, `SsimDedupEngine`, `MpDecimateEngine`, `SceneThresholdEngine`, `FloatingGridCursor`, `DedupAlgorithms`, `ContentFpsConfidence`, `DedupTier`, `ContentFpsEstimate`, `DedupGrayFrame`, `DedupExecutionKind`, plus `StreamingDedup.cs` and `SceneDetector.cs` / `InterpolationSpan` in `VideoService`/`VideoStream`/`FrameTimebase`. The `VideoDedupPolicy` / `VideoDedupPlan` / `DedupAnalyzer` wrappers are provided here around those exact engines so callers have both idiomatic policy/plan types and C#-exact engine types.

---

## 1. Recommended integration for Wave 2 pipeline

### Option A — Online streaming (feed decoded frames one by one; handles probe priming, lookahead, scene-cut protection, VFR & hold spans)

```swift
import ALHDedup

let policy = VideoDedupPolicy(settings: SettingsStore.shared)   // enabled reflects dedupEnabled
let session = OnlineDedupSession(policy: policy, fps: srcFps, originalBatch: 48, spanFactor: interpFactor, vfrActive: vfrEnabled)

// Feed frames in decode order. `isLast: true` MUST be set on the final input frame.
var decisions: [DedupStreamDecision] = []
for input in inputs {
    decisions.append(contentsOf: session.process(frame: input.frame, ptsSeconds: input.ptsSeconds, isLast: input.isLast))
}
// If the loop ended without passing isLast: true on any frame, call flush():
decisions.append(contentsOf: session.flush())
// If policy.enabled == false, all frames have keep == true (pass-through).
```

- `process(...)` returns `0..N` decisions in strictly increasing `index` order (0-based global input index). It buffers internally for `probeCount` priming and a **1-frame lookahead** (matching upstream `DecodeFrames` so the real last frame gets `isLastFrame = true`), so drain via `flush()` at EOF.
- `summary` / `warning`: Chinese summary & warning strings from the underlying engine (`session.summary`, `session.warning`). Log after first decisions or EOF (`summary` updates after probe/decide).

### Option B — Batch convenience

```swift
let result = DedupAnalyzer.filter(frames: frames, ptsSeconds: ptsArray /* optional */, policy: policy, srcFps: srcFps, originalBatch: 48)
// result.keptIndices: [Int], result.keptTimestampsSeconds: [Double] (original VFR pts preserved),
// result.decisions: [DedupStreamDecision], result.summary: String, result.warning: String
```

### Option C — C#-exact engine session on precomputed luma / gray

```swift
let engine = DedupEngineSession(cfg: policy.config, srcFps: srcFps)
// Prefer `DedupGrayFrame(pixelFrame: f, full: engine.needsFullLumaForMpDecimate)` (1:1 VideoBuffer.Gray sampling).
let keptLocal: [Int] = engine.filterBatch(batchGrays, globalStartIndex: batchFirstGlobalIndex, isLastBatch: isLast)
```

Or C# `StreamingDedup` contract (`prime` + `keep`):
```swift
let st = StreamingDedup(policy: policy, fps: srcFps, originalBatch: batchSize)
if st.probeCount > 0 { st.prime(probeGrays, last: inputEndedInProbe) }
let keep = try st.keep(index: globalIndex, last: isFinalFrame, read: { loadGray() })
```

---

## 2. Enums (exact raw Int values)

| Swift type | Cases (`rawValue`) | Notes / C# source |
|---|---|---|
| `VideoDedupMode: Int, CaseIterable` | `.smart = 0`, `.anime = 1`, `.manual = 2` | `dedupMode` / `DedupLevel` (`VideoJobModels.cs:81`, `VideoService.cs:64`). `.title` → `"智能检测"` / `"动漫模式"` / `"手动"` |
| `DedupSmartPreset: Int, CaseIterable` | `.balanced = 0`, `.aggressive = 1`, `.conservative = 2` | `dedupSmart` / `DedupSmart` (`DedupCore.cs:82-107` `DedupTier`). `.title` → `"均衡"`/`"激进"`/`"保守"`, `.force` → `1.0`/`1.5`/`0.7` |
| `DedupAnimeGear: Int, CaseIterable` | `.removeOneTwo = 0`, `.removeOneThree = 1`, `.mixedOneTwoOneThree = 2`, `.halfOneTwo = 3`, `.removeOneFour = 4` | Divisors `2.0, 3.0, 2.5, 1.6, 4.0` (`DedupCore.cs:220` `AnimeDivisors`). Labels `"去除一拍二"`, `"去除一拍三"`, `"去除一拍二与一拍三"`, `"半拍二"`, `"去除一拍四"` via `.divisor` / `.label` |
| `DedupManualAlgorithm: Int, CaseIterable` | `.contentFps = 0`, `.frameDiffSsim = 1`, `.mpDecimate = 2`, `.sceneThreshold = 3` | `dedupAlgo` (`VideoJobModels.cs:89`). `.label` → `"内容帧率采样"`, `"帧差+SSIM"`, `"重复帧检测"`, `"画面变化阈值"` |
| `DedupExecutionKind: Int` | `.passthrough = 0`, `.floatingGrid = 1`, `.ssimPerFrame = 2`, `.mpDecimate = 3`, `.sceneThreshold = 4` | `DedupCore.cs:992-998` |
| `DedupError: Error, Equatable` | `.outOfOrderFrame(expected: Int, actual: Int)` | Thrown by `StreamingDedup.keep(index:last:read:)` when `index` is non-contiguous outside primed prefix |

`DedupEngineSession` path selection (1:1 `DedupCore.cs:1147-1384`):
- `level == 0` (smart): estimates content fps from first batch (`0.02 → 0.01 → 0.005` MAFD event extraction, `ContentFpsConfidence`), confidence gate `0.50 / 0.35 / 0.70` for smart `0/1/2`, conservative also requires common fps (`±8%`). Adopted cadence → floating grid + `SsimDedupEngine` guard (`SmartKeep` cadence-change fallback). Non-adopted: conservative or static (`Fps<=0.5`) or continuous (`Fps>=0.95*srcFps`) → passthrough; otherwise SSIM fallback with `DedupTier` scaling and drop floor `10%` (balanced) / `5%` (aggressive).
- `level == 1` (anime): `FloatingGridCursor(divisor)` + optional `EstimateGridPhase`. EffectiveFps = `srcFps / divisor`.
- `level == 2` manual: `0` content fps grid (`step = srcFps / clamp(manualContentFps, 1, max(2, srcFps))`, `manualContentFps <= 0.01` triggers `preconditionFailure` matching C# exception; adjacent kept SAD > 3.5 warning), `1` SSIM (`window: 1`, thresholds clamped `[0.5,10]`/`[0.90,0.999]`, `segSsim = protectSmallMotion ? 0 : 0.92`), `2` mpdecimate (8×8 blocks), `3` scene MAFD (`score > thr`, freeze warning `keepRatio < 0.20` when `totalSeen >= 5`).

---

## 3. Types and signatures

### `VideoDedupPolicy` (`struct, Equatable, Sendable`)
Stored properties:
- `enabled: Bool = false`, `level: Int = 0`, `smartMode: Int = 0`, `animeIndex: Int = 0`, `manualAlgo: Int = 0`
- `manualContentFps: Double = 12.0`, `phaseAlign: Bool = true`
- `sadThr: Double = 3.0`, `ssimThr: Double = 0.97`, `protectSmallMotion: Bool = true`
- `mpHi: Int = 12`, `mpLo: Int = 5`, `mpFrac: Double = 0.33`, `sceneThr: Double = 0.01`
- `protectScenes: Bool = true` (scene-cut recovery on dropped grid frames), `sceneCutEnabled: Bool = true`, `sceneCut: Int = 40` (`SceneCut` percent, threshold passed as `sceneCut/100.0`)

Initializers:
- `init(enabled:level:smartMode:animeIndex:manualAlgo:manualContentFps:phaseAlign:sadThr:ssimThr:protectSmallMotion:mpHi:mpLo:mpFrac:sceneThr:protectScenes:sceneCutEnabled:sceneCut:)` — all defaulted as above.
- `init(settings: SettingsStore)` — maps `dedupEnabled→enabled`, `dedupMode→level`, `dedupSmart→smartMode`, `dedupAnime→animeIndex`, `dedupAlgo→manualAlgo`, `dedupContentFps→manualContentFps`, `dedupPhaseAlign→phaseAlign`, `dedupSad→sadThr`, `dedupSsim→ssimThr`, `dedupProtectScenes→protectScenes`, `dedupHi→mpHi`, `dedupLo→mpLo`, `dedupFrac→mpFrac`, `dedupSceneThr→sceneThr`, `sceneCutEnabled`, `sceneCut`; `protectSmallMotion = true`.
- `init(config: DedupConfig, enabled: Bool = true)`
- `init(policy:)` N/A (standard value copy).

Computed properties:
- `config: DedupConfig` (get), `dedupPerFrame: Bool` (C# `VideoOptions.DedupPerFrame`), `modeName: String` (C# `DedupModeName`), `summary: String` (C# `DescribeOptions` dedup value, e.g. `"开(...)"` / `"关"`).
- Read/write aliases: `mode`, `dedupMode` (`level`), `dedupSmart` (`smartMode`), `dedupAnime` (`animeIndex`), `dedupAlgo` (`manualAlgo`), `dedupContentFps`, `dedupFps` (`manualContentFps`), `dedupPhaseAlign` (`phaseAlign`), `dedupSad` (`sadThr`), `dedupSsim` (`ssimThr`), `dedupProtectScenes` (`protectScenes`), `dedupHi` (`mpHi`), `dedupLo` (`mpLo`), `dedupFrac` (`mpFrac`), `dedupSceneThr` (`sceneThr`), `protect` (`protectScenes`).

### `DedupConfig` (`struct, Equatable, Sendable`) — 1:1 C# `DedupConfig`
- Fields (all mutable vars): `level`, `smartMode`, `animeIndex`, `manualAlgo: Int`, `manualContentFps`, `sadThr`, `ssimThr`, `mpFrac`, `sceneThr: Double`, `phaseAlign`, `protectSmallMotion: Bool`, `mpHi`, `mpLo: Int` (all lowercase camelCase matching C# PascalCase names).
- `init(level: Int = 0, smartMode: Int = 0, animeIndex: Int = 0, manualAlgo: Int = 0, manualContentFps: Double = 12.0, phaseAlign: Bool = true, sadThr: Double = 3.0, ssimThr: Double = 0.97, protectSmallMotion: Bool = true, mpHi: Int = 12, mpLo: Int = 5, mpFrac: Double = 0.33, sceneThr: Double = 0.01)`
- `init(policy: VideoDedupPolicy)`

### `DedupGrayFrame` (`struct, Equatable, Sendable`)
- `data: [UInt8]`, `width: Int`, `height: Int`, `valid: Bool`
- `init(data: [UInt8], width: Int, height: Int)`
- `init(luma: [UInt8], width: Int, height: Int)`
- `init(pixelFrame frame: PixelFrame, full: Bool = false, scene: Bool = false)` — 1:1 C# `VideoBuffer.Gray(full:scene:)`. Use `full: true` when `engine.needsFullLumaForMpDecimate` or `st.fullLuma` is true; `full: false` uses `grayStep` with 2×2 quadrant-center samples.
- Static: `invalid: DedupGrayFrame`, `fullLuma(of frame: PixelFrame) -> DedupGrayFrame`, `fromArgbDownsampled(pixels: [Int]?, srcW: Int, srcH: Int, scale: Int = 16) -> DedupGrayFrame`, `fromArgbFull(pixels: [Int]?, w: Int, h: Int) -> DedupGrayFrame` (`pixels` packed `0xAARRGGBB` / `R<<16|G<<8|B` ints).

### `ContentFpsEstimate` (`struct, Equatable, Sendable`)
- Fields: `fps: Double`, `period: Int`, `confidence: Double`, `meanGap: Double`, `medianGap: Double`, `continuous: Bool`, `summary: String`
- `init(fps:period:confidence:meanGap:medianGap:continuous:summary:)` (all explicit labels, same order)

### `FrameMotionStats` (`struct, Equatable, Sendable`)
- Fields: `changedRatio: Double`, `avgDiff: Double`, `maxDiff: Double` (note: `avgDiff` and `maxDiff` are over 4×4 macro blocks; `avgDiff` sums integer-truncated block means per C#)
- `init(changedRatio: Double, avgDiff: Double, maxDiff: Double)`
- `init(a: [UInt8], b: [UInt8], width: Int, height: Int, blockThr: Double = DedupAlgorithms.defaultBlockThr)`
- `init(a: DedupGrayFrame, b: DedupGrayFrame, blockThr: Double = DedupAlgorithms.defaultBlockThr)`
- Static: `compute(a: DedupGrayFrame, b: DedupGrayFrame, blockThr: Double = DedupAlgorithms.defaultBlockThr) -> FrameMotionStats`

### `ContentFpsConfidence` (`enum` namespace) & `Score` (`struct`)
- Constants: `continuousMotionMeanGap = 1.2`, `nearToleranceRatio = 0.20`
- `Score` fields: `contentFps: Double`, `period: Int`, `confidence: Double`, `meanGap: Double`, `medianGap: Double`, `madRelative: Double`, `nearCount`, `usedGaps`, `totalGaps: Int`, `continuous: Bool`
- `Score.init(contentFps:period:confidence:meanGap:medianGap:madRelative:nearCount:usedGaps:totalGaps:continuous:)`
- `static func compute(gaps: [Double]?, inFps: Double) -> Score`
- `static func median(_ values: [Double]?) -> Double` — C# upper median `sorted[count/2]`.

### `DedupTier` (`enum` namespace)
- Constants: `aggressiveForce = 1.5`, `balancedForce = 1.0`, `conservativeForce = 0.7`
- `static func force(_ smartMode: Int) -> Double`
- `static func name(_ smartMode: Int) -> String`
- `static func scaleSad(_ sadThr: Double, _ force: Double) -> Double` (`[1,7]`)
- `static func scaleSsim(_ ssimThr: Double, _ force: Double, _ smartMode: Int) -> Double` (floor `0.985` aggressive / `0.995` conservative / `0.99` balanced)
- `static func scaleProtect(_ protectRatio: Double, _ force: Double) -> Double` (`[0.05,0.60]`)
- `static func scaleSegSad(_ segSad: Double, _ force: Double) -> Double` (`[2,8]`)

### `DedupAlgorithms` (`enum` namespace)
Constants: `defaultScale = 16`, `defaultWindow = 6`, `defaultBlockThr = 4.0`, `manualProtectRatio = 0.10`, `manualSegSsim = 0.92`, `manualSegSad = 5.0`, `smartFallbackProtectBase = 0.30`, `smartBalancedDropFloor = 0.10`, `smartAggressiveDropFloor = 0.05`, `manualContentFpsWarnSad = 3.5`, `sceneFreezeKeepWarnRatio = 0.20`, `animeDivisors = [2.0, 3.0, 2.5, 1.6, 4.0]`, `animeLabels: [String]` (5 Chinese labels).

Static methods:
- `grayStep(width: Int, height: Int) -> Int`
- `animeDivisor(_ animeIndex: Int) -> Double`
- `animeLabel(_ animeIndex: Int) -> String`
- `isCommonContentFps(_ fps: Double, _ inFps: Double) -> Bool`
- `meanAbsDiff(_ a: [UInt8], _ b: [UInt8]) -> Double` (mismatched/empty → `Double.greatestFiniteMagnitude`)
- `normalizedMafd(_ a: DedupGrayFrame, _ b: DedupGrayFrame) -> Double`
- `blockSsim(_ a: [UInt8], _ b: [UInt8], w: Int, h: Int) -> Double` — C# 16×16 block-averaged SSIM (`C1=6.5025`, `C2=58.5225`, population variance). **Not global SSIM.**
- `frameMotionStats(a: [UInt8], b: [UInt8], width: Int, height: Int, blockThr: Double = defaultBlockThr) -> (changedRatio: Double, avgDiff: Double, maxDiff: Double)` (external labels `a:b:width:height:blockThr:`)
- `frameMotionStats(_ a: DedupGrayFrame, _ b: DedupGrayFrame, blockThr: Double = defaultBlockThr) -> FrameMotionStats`
- `computeAdjacentScores(_ frames: [DedupGrayFrame]) -> [Double]`
- `estimateContentFpsFromScores(_ scores: [Double], _ inFps: Double) -> ContentFpsEstimate`
- `estimateGridPhase(_ frames: [DedupGrayFrame], _ step: Double) -> Int`
- `checkManualContentFpsSadWarning(_ keptGrays: [DedupGrayFrame]) -> (warn: Bool, meanSad: Double)`
- `sceneDetectorIsCut(threshold: Double, lumaDifference: Double, motionMedian: Double, histogramCorrelation: Double, rgbDifference: Int) -> Bool`
- `histCorr(_ a: [UInt8], _ b: [UInt8]) -> Double`

### Engines (all `public final class`)

**`FloatingGridCursor`**
- `init(interval: Double, phase: Int = 0)` (`interval <= 1` or non-finite → passthrough; `step = 1`)
- Props: `step: Double`, `phase: Int`, `isPassthrough: Bool`
- `func shouldKeep(_ globalIndex: Int, isFirstFrame: Bool, isLastFrame: Bool) -> Bool` — uses C# banker's rounding `(int)Math.Round(t)` (`.toNearestOrEven`), advances `t += step` continuously across calls.

**`SsimDedupEngine`**
- `init(sadThr: Double, ssimThr: Double, protectRatio: Double = 0.10, window: Int = 6, blockThr: Double = 4.0, segSsim: Double = 0.92, segSad: Double = 5.0, protectSmallMotion: Bool = true)` (clamps per C#; default constants from `DedupAlgorithms`)
- Read-only props: `sadThr`, `ssimThr`, `protectRatio`, `windowSize` (`Int`), `blockThr`, `segSsim`, `segSad`, `protectSmallMotion`
- `func shouldKeep(_ cur: DedupGrayFrame, isFirstFrame: Bool, isLastFrame: Bool) -> Bool`

**`MpDecimateEngine`**
- `init(dedupHi: Int = 12, dedupLo: Int = 5, dedupFrac: Double = 0.33)` (`hiRaw` `[4,24]`, `loRaw` `[2,10]`, `hi = 64*hiRaw`, `lo = 64*loRaw`, `frac` `[0.1,0.6]`)
- Props: `hiRaw: Int`, `loRaw: Int`, `hiThreshold: Int`, `loThreshold: Int`, `frac: Double`
- `static func isDuplicatePlane(reference: DedupGrayFrame, current: DedupGrayFrame, hi: Int, lo: Int, frac: Double) -> Bool` — `hi`/`lo` here are **pre-multiplied block SAD values** (pass `mp.hiThreshold`/`mp.loThreshold` to match `shouldKeep`). 8×8 block grid; `sad > hi` rejects immediately; `sad > lo` increments `loBlocks` up to `Int(totalBlocks * frac)`.
- `func shouldKeep(_ cur: DedupGrayFrame, isFirstFrame: Bool, isLastFrame: Bool) -> Bool` — compares against last kept `_ref` (first and last always kept).

**`SceneThresholdEngine`**
- `init(dedupSceneThr: Double = 0.01)` (`threshold` clamped `[0.001, 0.5]`)
- Props: `threshold: Double`, `totalSeen: Int`, `totalKept: Int`, `keepRatio: Double`, `isFreezeWarning: Bool`
- `func shouldKeep(_ cur: DedupGrayFrame, isFirstFrame: Bool, isLastFrame: Bool) -> Bool`

**`DedupEngineSession`**
- `init(cfg: DedupConfig, srcFps: Double)`, `convenience init(policy: VideoDedupPolicy, srcFps: Double)`
- Props: `executionKind: DedupExecutionKind`, `usesGrid: Bool`, `effectiveFps: Double`, `gridStep: Double`, `gridPhase: Int`, `decisionSummary: String`, `warningMessage: String`, `totalSeen: Int`, `totalKept: Int`, `needsFullLumaForMpDecimate: Bool`
- `func filterBatch(_ batchFrames: [DedupGrayFrame], globalStartIndex: Int, isLastBatch: Bool) -> [Int]` — returns **local** indices into `batchFrames`.
- `func filterBatch(count: Int, globalStartIndex: Int, isLastBatch: Bool, loadFrame: (Int) -> DedupGrayFrame, onStep: ((Int, Int) -> Void)? = nil) -> [Int]` — lazy frame loading.

### `StreamingDedup` (`public final class`, 1:1 C# `StreamingDedup.cs`)
- `init(config: DedupConfig, fps: Double, originalBatch: Int, session: DedupEngineSession? = nil)`
- `convenience init(policy: VideoDedupPolicy, fps: Double, originalBatch: Int, session: DedupEngineSession? = nil)`
- Props: `probeCount: Int` (var), `seen: Int`, `kept: Int`, `fullLuma: Bool`, `summary: String`, `warning: String`, `session: DedupEngineSession`
- `func prime(_ gray: [DedupGrayFrame], last: Bool)` — call once with first `min(available, probeCount)` frames before calling `keep` on later frames.
- `func keep(index: Int, last: Bool, read: () -> DedupGrayFrame) throws -> Bool`
- `func keepNext(_ gray: DedupGrayFrame, last: Bool = false) -> Bool` — convenience non-throwing (`index = seen`).

### `OnlineDedupSession` (`public final class`)
- `init(policy: VideoDedupPolicy, fps: Double, originalBatch: Int = 48, spanFactor: Int = 1, vfrActive: Bool = true)`
- Props: `policy`, `fps`, `nominalInterval`, `vfrActive`, `spanFactor`, `summary`, `warning`, `seen`, `kept`, `gridStep`, `effectiveFps`
- `func process(frame: PixelFrame, ptsSeconds: Double, isLast: Bool = false) -> [DedupStreamDecision]`
- `func flush() -> [DedupStreamDecision]` — safe to call once after EOF; returns any remaining decisions (`[]` if already flushed or empty).

`DedupStreamDecision` (`struct, Equatable, Sendable`):
- Fields: `index: Int`, `keep: Bool` (after `protectScenes` recovery), `engineKeep: Bool` (engine decision before cut recovery), `ptsSeconds: Double` (original input PTS), `intervalSeconds: Double` (C# `SourceStep` interval to previous input frame: `pts - prevPts` if `vfrActive && pts > prevPts`, else `1/fps`), `sceneCutRecovered: Bool`, `spanReady: Bool`, `spanHold: Bool`, `spanSlots: Int`, `spanPhases: [Float]?`.
- `init(index:keep:engineKeep:ptsSeconds:intervalSeconds:sceneCutRecovered:spanReady:spanHold:spanSlots:spanPhases:)`

### `DedupSpanTracker`, `SceneCutGuard`, `DedupFilterResult`
- `DedupSpanTracker` (C# `InterpolationSpan` port):
  - `init(factor: Int = 1)` (precondition `factor >= 1`)
  - Props: `hold: Bool`, `phases: [Float]?`, `slots: Int`, `intervalCount: Int`
  - `func append(seconds: Double, keep: Bool, gridStep: Double, pause: Bool) -> Bool` (`pause` = `interval > 4*nominal` extended still / timestamp pause)
  - `func duration(slot: Int) -> Double`, `func phase(slot: Int) -> Float`
- `SceneCutGuard`:
  - `init()`, `func isCut(between left: PixelFrame, and right: PixelFrame, threshold: Double, record: Bool = true) -> Bool` (32×32 probe + `SceneDetector.IsCut` + 30-sample MAFD history).
- `DedupFilterResult` (`struct, Equatable, Sendable`):
  - `keptIndices: [Int]`, `keptTimestampsSeconds: [Double]`, `decisions: [DedupStreamDecision]`, `summary: String`, `warning: String`
  - `init(keptIndices:keptTimestampsSeconds:decisions:summary:warning:)`

### `VideoDedupPlan` & `DedupAnalyzer`
`VideoDedupPlan` (`struct, Equatable, Sendable`):
- Fields: `policy: VideoDedupPolicy`, `srcFps: Double`, `windowFrames: Int`, `globalStartIndex: Int`, `probeCount: Int`, `executionKind: DedupExecutionKind`, `effectiveFps: Double`, `gridStep: Double`, `gridPhase: Int`, `usesGrid: Bool`, `estimatedContentFps: ContentFpsEstimate`, `keptIndices: [Int]` (batch-local indices), `summary: String`, `warning: String`.
- Computed: `keptCount: Int`, `droppedCount: Int`, `keepRatio: Double`, `dropRatio: Double`, `fullSummary: String` (`summary` + `\n` + `warning` if non-empty).
- `init(policy: VideoDedupPolicy, srcFps: Double, windowFrames: Int, globalStartIndex: Int = 0, probeCount: Int = 0, executionKind: DedupExecutionKind, effectiveFps: Double, gridStep: Double = 1.0, gridPhase: Int = 0, usesGrid: Bool = false, estimatedContentFps: ContentFpsEstimate, keptIndices: [Int], summary: String, warning: String = "")`

`DedupAnalyzer` (`enum` namespace of static methods):
- `probeWindowFrames(step: Double, maxFrames: Int) -> Int` — exact C# `StreamingDedup` probe window formula (`min(maxFrames, max(18, st*10)+1)` when `st>=2` and `|step-st|<=0.35`, else `min(maxFrames, 6)`).
- `probeWindowFrames(policy: VideoDedupPolicy, srcFps: Double, maxFrames: Int) -> Int`
- `computeWindowFrames(contentFps: Double, srcFps: Double, minWindow: Int = 16, maxWindow: Int = 240) -> Int` — helper: `clamp(round(srcFps/contentFps * 12) + 1, minWindow, maxWindow)` (covers 12 content periods; helper formula not a C# symbol).
- `computeHalfWindowFrames(contentFps: Double, srcFps: Double, minWindow: Int = 16, maxWindow: Int = 240) -> Int` — `max(1, computeWindowFrames / 2)`.
- `estimateContentFps(_ frames: [DedupGrayFrame], srcFps: Double) -> ContentFpsEstimate`
- `estimateContentFps(_ frames: [PixelFrame], srcFps: Double) -> ContentFpsEstimate`
- `analyze(frames: [DedupGrayFrame], policy: VideoDedupPolicy, srcFps: Double, globalStartIndex: Int = 0, isLastBatch: Bool = true) -> VideoDedupPlan` — runs a fresh `DedupEngineSession` (ignores `policy.enabled`, like C# `DedupEngineSession`).
- `analyze(frames: [PixelFrame], policy: VideoDedupPolicy, srcFps: Double, globalStartIndex: Int = 0, isLastBatch: Bool = true) -> VideoDedupPlan` — converts frames using `full` luma automatically for mpdecimate.
- `summary(for plan: VideoDedupPlan) -> String`
- `summary(frames: [DedupGrayFrame], policy: VideoDedupPolicy, srcFps: Double) -> String`
- `describeOptions(_ policy: VideoDedupPolicy) -> String` — `"去除重复帧 " + policy.summary`.
- `filter(frames: [PixelFrame], ptsSeconds: [Double]? = nil, policy: VideoDedupPolicy, srcFps: Double, originalBatch: Int = 48) -> DedupFilterResult` — wraps `OnlineDedupSession` (respects `policy.enabled` and `protectScenes`).

---

## 4. Key verified constants & behaviors

- Anime divisors: `2.0, 3.0, 2.5, 1.6, 4.0`; `FloatingGridCursor` uses banker's rounding (`Round(2.5)=2`, `Round(12.5)=12`), always keeps first and last frame.
- `SsimDedupEngine`: `blockSsim` is 16×16 block-averaged SSIM (`C1=6.5025, C2=58.5225`), not global SSIM. Dup requires `sad < sadThr && ssim > ssimThr && changedRatio < protectRatio && (!protectSmallMotion || maxDiff < blockThr*2)`. Window-1 engines only append non-dup frames to the comparison window (preserves `A→B→A`). Segment merge sets `isDup` when `segRun >= 2`.
- `MpDecimateEngine`: 8×8 blocks, `hi = 64*clamp(dedupHi,4,24)`, `lo = 64*clamp(dedupLo,2,10)`, `maxLoBlocks = Int(totalBlocks * clamp(dedupFrac,0.1,0.6))`. Strict `sad > hi` reject and `sad > lo` count. Compares against last kept frame.
- Scene-cut recovery (`OnlineDedupSession`): active when `policy.enabled && policy.protectScenes && policy.sceneCutEnabled`; restores `keep = true` for `!engineKeep` frames where `SceneDetector.IsCut(threshold: sceneCut/100.0 clamped [0.2,0.8])` matches (`delta >= max(limit, 1.8*median)` & `histCorr < 0.6`, or `rgbDiff >= 375*limit`).
