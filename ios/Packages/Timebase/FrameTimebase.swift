// Ported from ALH-Pro-Mobile v1.1.0 Services/FrameTimebase.cs (and InterpolationSpan).
import Foundation

/// 1:1 port of C# `FrameTimebase` static timeline helpers plus an instance timeline facade.
/// All accumulation is performed in seconds (`Double`); values are rounded to microseconds
/// only where C# calls `FrameTimebase.ToUs` (MidpointRounding.AwayFromZero).
public final class FrameTimebase {
    public static let UsPerSecond: Int64 = 1_000_000
    public static let MaxTailIntervals = 64
    public static let AlignToleranceUs: Int64 = 2

    private let state: FrameTimebaseState
    private let fpsKeyValue: Double
    private var _queuedPtsUs: [Int64] = []

    /// Construct a timeline accumulator. `fpsKey` falls back to `fpsTimeline` when omitted.
    public init(fpsTimeline: Double, fpsKey: Double? = nil) {
        let key = fpsKey ?? fpsTimeline
        self.fpsKeyValue = key
        self.state = FrameTimebaseState(fpsTimeline: fpsTimeline, fpsKey: key)
    }

    public convenience init(fps: Double) {
        self.init(fpsTimeline: fps, fpsKey: fps)
    }

    // MARK: - Exact C# static API (FrameTimebase.cs)

    /// FrameTimebase.cs:24-32
    public static func NormalizeFps(_ fpsTimeline: Double, _ fpsKey: Double) -> Double {
        var value = (fpsTimeline > 0.0 && !fpsTimeline.isNaN && !fpsTimeline.isInfinite) ? fpsTimeline : fpsKey
        if !(value > 0.0) || value.isNaN || value.isInfinite {
            value = 1.0
        }
        return value
    }

    /// FrameTimebase.cs:34-37
    public static func FallbackStepSec(_ fpsTimeline: Double, _ fpsKey: Double) -> Double {
        return 1.0 / NormalizeFps(fpsTimeline, fpsKey)
    }

    /// FrameTimebase.cs:42-46
    public static func SourceStep(_ priorUs: Int64, _ currentUs: Int64, _ nominal: Double, _ usePts: Bool) -> Double {
        if !usePts || currentUs <= priorUs { return nominal }
        return (Double(currentUs) - Double(priorUs)) / Double(UsPerSecond)
    }

    /// FrameTimebase.cs:48-52
    public static func TrackTail(_ trackUs: Int64, _ firstUs: Int64, _ lastUs: Int64, _ fallback: Double) -> Double {
        let remainingUs = Double(trackUs) - (Double(lastUs) - Double(firstUs))
        return trackUs > 0 && lastUs >= firstUs && remainingUs > 0 ? remainingUs / Double(UsPerSecond) : fallback
    }

    /// FrameTimebase.cs:54-66 (MidpointRounding.AwayFromZero; <= 0 / NaN / Inf -> 0).
    public static func ToUs(_ seconds: Double) -> Int64 {
        if seconds.isNaN || seconds.isInfinite || seconds <= 0.0 {
            return 0
        }
        let us = seconds * 1_000_000.0
        if us >= 9.0e18 {
            return Int64.max
        }
        return Int64(us.rounded(.toNearestOrAwayFromZero))
    }

    /// FrameTimebase.cs:68-71
    public static func IsValidStep(_ seconds: Double) -> Bool {
        return seconds > 0.0 && !seconds.isNaN && !seconds.isInfinite
    }

    /// FrameTimebase.cs:74-85
    public static func EffectiveDuration(_ durations: [Double]?, _ index: Int, _ fallbackStepSec: Double) -> Double {
        if let durations = durations, index >= 0, index < durations.count {
            let d = durations[index]
            if IsValidStep(d) { return d }
        }
        return IsValidStep(fallbackStepSec) ? fallbackStepSec : 1.0
    }

    /// FrameTimebase.cs:91-144. PTS values are strictly increasing and < totalUs.
    public static func PlanTailHoldPtsUs(_ lastPtsUs: Int64, _ totalUs: Int64, _ prevDeltaUs: Int64, _ fpsTimeline: Double, _ fpsKey: Double) -> [Int64] {
        var result: [Int64] = []
        if totalUs <= lastPtsUs {
            return result
        }
        let holdUs = totalUs - lastPtsUs
        let fps = NormalizeFps(fpsTimeline, fpsKey)
        let nominalStepUs = 1_000_000.0 / fps
        var intervals = Int((Double(holdUs) / nominalStepUs).rounded(.toNearestOrAwayFromZero))
        if intervals < 1 { intervals = 1 }
        if intervals > MaxTailIntervals { intervals = MaxTailIntervals }
        if intervals == 1 && (prevDeltaUs <= 0 || abs(prevDeltaUs - holdUs) > AlignToleranceUs) {
            intervals = 2
        }
        if Int64(intervals) > holdUs {
            intervals = Int(max(1, holdUs))
        }
        if intervals <= 1 {
            return result
        }
        var minPts = lastPtsUs + 1
        for j in 1..<intervals {
            let offset = Int64((Double(holdUs) * Double(j) / Double(intervals)).rounded(.toNearestOrAwayFromZero))
            var q = lastPtsUs + offset
            if j == intervals - 1 {
                let prevQ = result.count > 0 ? result[result.count - 1] : lastPtsUs
                q = (totalUs + prevQ) / 2
            }
            if q < minPts { q = minPts }
            if q >= totalUs { break }
            result.append(q)
            minPts = q + 1
        }
        return result
    }

    // Idiomatic camelCase aliases for the C# static methods.
    public static func normalizeFps(fpsTimeline: Double, fpsKey: Double) -> Double {
        NormalizeFps(fpsTimeline, fpsKey)
    }
    public static func fallbackStepSec(fpsTimeline: Double, fpsKey: Double) -> Double {
        FallbackStepSec(fpsTimeline, fpsKey)
    }
    public static func sourceStep(priorUs: Int64, currentUs: Int64, nominal: Double, usePts: Bool) -> Double {
        SourceStep(priorUs, currentUs, nominal, usePts)
    }
    public static func trackTail(trackUs: Int64, firstUs: Int64, lastUs: Int64, fallback: Double) -> Double {
        TrackTail(trackUs, firstUs, lastUs, fallback)
    }
    public static func toUs(_ seconds: Double) -> Int64 { ToUs(seconds) }
    public static func effectiveDuration(durations: [Double]?, index: Int, fallbackStepSec: Double) -> Double {
        EffectiveDuration(durations, index, fallbackStepSec)
    }
    public static func planTailHoldPtsUs(lastPtsUs: Int64, totalUs: Int64, prevDeltaUs: Int64, fpsTimeline: Double, fpsKey: Double) -> [Int64] {
        PlanTailHoldPtsUs(lastPtsUs, totalUs, prevDeltaUs, fpsTimeline, fpsKey)
    }

    // MARK: - Instance timeline state (delegates to FrameTimebaseState)

    public var TimelineFps: Double { state.TimelineFps }
    public var NextPtsUs: Int64 { state.NextPtsUs }
    public var EndUs: Int64 { state.EndUs }
    public var LastQueuedPtsUs: Int64 { state.LastQueuedPtsUs }
    public var QueuedFrames: Int { state.QueuedFrames }
    public var PrevDeltaUs: Int64 { state.PrevDeltaUs }
    public var TailHoldUs: Int64 { state.TailHoldUs }
    public var QueuedPtsUs: [Int64] { _queuedPtsUs }

    public func Reset() {
        state.Reset()
        _queuedPtsUs = []
    }

    public func PeekNextPtsUs() -> Int64 { state.PeekNextPtsUs() }

    @discardableResult
    public func Commit(durations: [Double]?, index: Int) -> Int64 {
        let pts = state.PeekNextPtsUs()
        state.Commit(durations, index)
        _queuedPtsUs.append(pts)
        return pts
    }

    public func Skip(durations: [Double]?, index: Int) {
        state.Skip(durations, index)
    }

    public func NoteAlreadyQueuedFirst(_ ptsUs: Int64) {
        state.NoteAlreadyQueuedFirst(ptsUs)
        _queuedPtsUs = [ptsUs]
    }

    public func BeginAfterFirstAlreadyQueued(_ durations: [Double]?) {
        state.BeginAfterFirstAlreadyQueued(durations)
    }

    /// Appends one output sample at the current accumulated PTS (`ToUs(_timeSec)` — first sample at 0)
    /// and then advances `_timeSec += durationSec` using C#'s exact Double-second accumulation and
    /// `ToUs` rounding (mirrors `FrameTimebaseState.PeekNextPtsUs` + `Commit`). Returns assigned PTS.
    @discardableResult
    public func AddOutput(_ durationSec: Double) -> Int64 {
        Commit(durations: [durationSec], index: 0)
    }

    @discardableResult
    public func addOutput(durationSec: Double) -> Int64 { AddOutput(durationSec) }

    /// Nearest source-CFR tick in microseconds for an arbitrary presentation PTS (iOS convenience helper).
    public func RoundToSourceFps(_ ptsUs: Int64) -> Int64 {
        let fps = TimelineFps
        let ticks = (Double(ptsUs) / 1_000_000.0 * fps).rounded(.toNearestOrAwayFromZero)
        return Self.ToUs(ticks / fps)
    }

    /// Mean source FPS over the trailing `window` PTS intervals (defaults to queued output PTS).
    /// Falls back to `TimelineFps` when fewer than 2 timestamps or non-positive span exist.
    public func WindowAverageSourceFps(_ sourcePtsUs: [Int64]? = nil, window: Int = 32) -> Double {
        let pts = sourcePtsUs ?? _queuedPtsUs
        guard window > 0, pts.count >= 2 else { return TimelineFps }
        let slice = Array(pts.suffix(min(window, pts.count)))
        let spanUs = slice[slice.count - 1] - slice[0]
        guard spanUs > 0 else { return TimelineFps }
        return Double(slice.count - 1) * 1_000_000.0 / Double(spanUs)
    }

    /// Tail-hold duplicate-frame PTS list to enqueue after the last queued sample so the muxer
    /// (which reuses the last sample interval for the final sample duration) lands on EndUs / totalUs.
    /// Mirrors `FrameTimebaseState.PlanTailHold` (FrameTimebase.cs:294-297).
    public func FinalizeClamp(totalUs: Int64? = nil) -> [Int64] {
        if let totalUs = totalUs {
            return Self.PlanTailHoldPtsUs(state.LastQueuedPtsUs, totalUs, state.PrevDeltaUs, TimelineFps, fpsKeyValue)
        }
        return state.PlanTailHold()
    }

    /// Full strictly-increasing PTS list including tail-hold repeats (if any).
    public func FinalizedPTS(totalUs: Int64? = nil) -> [Int64] {
        return _queuedPtsUs + FinalizeClamp(totalUs: totalUs)
    }

    /// Rounds a microsecond PTS onto a CFR grid `k / fps` (same AwayFromZero ToUs rounding as C#).
    /// When `previousPtsUs` is provided and `foldZero` is true, rounds/folds a colliding (delta <= 0)
    /// PTS forward to `previousPtsUs + 1` so container timestamps stay strictly increasing.
    /// Note: this named helper is an iOS convenience wrapper around `ToUs`; v1.1.0 C# uses
    /// `FrameTimebaseState` + `PlanTailHold` directly rather than a CFR folding function.
    public static func RoundUsToCfrTimebase(_ ptsUs: Int64, fps: Double, previousPtsUs: Int64? = nil, foldZero: Bool = true) -> Int64 {
        let normFps = NormalizeFps(fps, 1.0)
        let ticks = (Double(ptsUs) / 1_000_000.0 * normFps).rounded(.toNearestOrAwayFromZero)
        let rounded = max(0, ToUs(ticks / normFps))
        guard foldZero, let prev = previousPtsUs else { return rounded }
        return rounded <= prev ? prev + 1 : rounded
    }
}

/// 1:1 port of C# `FrameTimebaseState` (FrameTimebase.cs:212-305), used by MediaFrameIO FrameEncodeSession.
public final class FrameTimebaseState {
    private let _fpsTimeline: Double
    private let _fpsKey: Double
    private let _fallbackStepSec: Double

    private var _timeSec: Double = 0.0
    private var _nextPtsUs: Int64 = 0
    private var _lastQueuedPtsUs: Int64 = 0
    private var _prevQueuedPtsUs: Int64 = 0
    private var _queuedFrames: Int = 0

    public init(fpsTimeline: Double, fpsKey: Double) {
        _fpsKey = fpsKey
        _fpsTimeline = FrameTimebase.NormalizeFps(fpsTimeline, fpsKey)
        _fallbackStepSec = 1.0 / _fpsTimeline
    }

    public var TimelineFps: Double { _fpsTimeline }
    public var NextPtsUs: Int64 { _nextPtsUs }
    public var EndUs: Int64 { _nextPtsUs }
    public var LastQueuedPtsUs: Int64 { _lastQueuedPtsUs }
    public var QueuedFrames: Int { _queuedFrames }
    public var PrevDeltaUs: Int64 { _queuedFrames >= 2 ? _lastQueuedPtsUs - _prevQueuedPtsUs : 0 }
    public var TailHoldUs: Int64 { max(0, EndUs - LastQueuedPtsUs) }

    public func Reset() {
        _timeSec = 0.0
        _nextPtsUs = 0
        _lastQueuedPtsUs = 0
        _prevQueuedPtsUs = 0
        _queuedFrames = 0
    }

    public func NoteAlreadyQueuedFirst(_ ptsUs: Int64) {
        Reset()
        RecordQueued(ptsUs)
    }

    public func BeginAfterFirstAlreadyQueued(_ durations: [Double]?) {
        _timeSec = FrameTimebase.EffectiveDuration(durations, 0, _fallbackStepSec)
        _nextPtsUs = FrameTimebase.ToUs(_timeSec)
    }

    public func PeekNextPtsUs() -> Int64 { _nextPtsUs }

    public func Commit(_ durations: [Double]?, _ index: Int) {
        RecordQueued(_nextPtsUs)
        _timeSec += FrameTimebase.EffectiveDuration(durations, index, _fallbackStepSec)
        _nextPtsUs = FrameTimebase.ToUs(_timeSec)
    }

    public func Skip(_ durations: [Double]?, _ index: Int) {
        _timeSec += FrameTimebase.EffectiveDuration(durations, index, _fallbackStepSec)
        _nextPtsUs = FrameTimebase.ToUs(_timeSec)
    }

    public func PlanTailHold() -> [Int64] {
        FrameTimebase.PlanTailHoldPtsUs(_lastQueuedPtsUs, _nextPtsUs, PrevDeltaUs, _fpsTimeline, _fpsKey)
    }

    private func RecordQueued(_ ptsUs: Int64) {
        _prevQueuedPtsUs = _lastQueuedPtsUs
        _lastQueuedPtsUs = ptsUs
        _queuedFrames += 1
    }
}

/// 1:1 port of C# `InterpolationSpan` (FrameTimebase.cs:153-206).
public final class InterpolationSpan {
    private let _factor: Int
    private var _steps: [Double] = []
    private var _phases: [Float]?
    private var _ready = false
    private var _longStill = false

    public private(set) var Hold: Bool = false
    public private(set) var Phases: [Float]?

    public init(factor: Int) {
        precondition(factor >= 1, "factor must be >= 1")
        _factor = factor
    }

    public var Slots: Int { _steps.count * _factor }

    @discardableResult
    public func Append(_ seconds: Double, _ keep: Bool, _ gridStep: Double, _ pause: Bool) -> Bool {
        if _ready { _steps.removeAll(keepingCapacity: true) }
        _steps.append(seconds / Double(_factor))
        let limit = Int(min(240.0, max(4.0, gridStep.rounded(.up))))
        _ready = keep || pause || _longStill || _steps.count >= limit
        if !_ready { return false }
        _longStill = !keep && !pause
        Hold = pause || !keep
        Phases = nil
        if Hold || _steps.count == 1 { return true }
        var total = 0.0
        var uniform = true
        for step in _steps {
            uniform = uniform && step == _steps[0]
            total += step * Double(_factor)
        }
        if !uniform {
            if _phases == nil || _phases!.count < Slots - 1 { _phases = [Float](repeating: 0, count: max(0, Slots - 1)) }
            var elapsed = 0.0
            for i in 1..<Slots {
                elapsed += Duration(i - 1)
                _phases![i - 1] = Float(elapsed / total)
            }
            Phases = _phases
        }
        return true
    }

    public func Duration(_ slot: Int) -> Double {
        _steps[slot / _factor]
    }

    public func Phase(_ slot: Int) -> Float {
        if let phases = Phases {
            return slot == 0 ? 0.0 : phases[slot - 1]
        }
        return Float(slot) / Float(Slots)
    }
}
