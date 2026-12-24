// Ported from ALH-Pro-Mobile v1.1.0 Services/JobThrottle.cs and Services/ThrottlePolicy.cs.
// Android PowerManager thermal status/headroom replaced by ProcessInfo.thermalState mapping
// (or an injectable thermalRemainingProvider for deterministic tests).
import Foundation
import ALHCore

public final class JobThrottle {
    /// Slice cap in milliseconds used by C# WaitAsync / AfterTile (JobThrottle.cs:103,119).
    public static let MaxSleepSliceMs = 100

    private let lock = NSLock()
    private var _resumed: Bool = true
    private var _lastFrameMs: Double = 0
    private var _sleptMs: Double = 0
    private var _carryMs: Double = 0
    private var _lastVisible: Bool = false
    private var _gear: Int = 2
    private var _win = [Double](repeating: 0, count: 8)
    private var _winI = 0
    private var _winN = 0
    private var _gearText: String?

    private var _head: Double = -1.0
    private var _headAt: Double = 0.0

    private weak var settings: SettingsStore?
    private let nowSeconds: () -> Double
    private let sleep: (Double) -> Void

    /// When non-nil, supplies remaining thermal headroom in [0, 1] (-1 for unknown).
    /// Takes precedence over ProcessInfo.thermalState mapping.
    public var thermalRemainingProvider: (() -> Double)?

    public init(settings: SettingsStore? = nil,
                nowSeconds: (() -> Double)? = nil,
                sleep: ((Double) -> Void)? = nil,
                thermalRemainingProvider: (() -> Double)? = nil) {
        self.settings = settings
        self.nowSeconds = nowSeconds ?? { ProcessInfo.processInfo.systemUptime }
        self.sleep = sleep ?? { seconds in
            if seconds > 0 {
                let clamped = min(seconds, 1.0)
                usleep(UInt32(clamped * 1_000_000.0))
            }
        }
        let initial = settings?.perfGear ?? 2
        self._gear = min(3, max(1, initial))
        self.thermalRemainingProvider = thermalRemainingProvider
    }

    // MARK: - Gear & visibility

    public var Resumed: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _resumed }
        set { lock.lock(); _resumed = newValue; lock.unlock() }
    }

    public var Gear: Int {
        get { ActiveGear }
        set { SetGear(newValue) }
    }

    public var ActiveGear: Int {
        lock.lock(); defer { lock.unlock() }
        return _gear
    }

    public func SetGear(_ value: Int) {
        lock.lock()
        _gear = min(3, max(1, value))
        lock.unlock()
    }

    public var GearText: String {
        lock.lock(); defer { lock.unlock() }
        return _gearText ?? Self.GearName(_gear)
    }

    public var LastFrameMs: Double {
        lock.lock(); defer { lock.unlock() }
        return _lastFrameMs
    }

    /// AppSettings.PerfGearName (AppSettings.cs:575-581).
    public static func GearName(_ gear: Int) -> String {
        switch gear {
        case 1: return "保守"
        case 3: return "全速"
        default: return "均衡"
        }
    }

    /// Applies live `settings.perfGear` change (when constructed with `settings:`).
    public func ApplySettingsGear() {
        guard let s = settings else { return }
        SetGear(s.perfGear)
    }

    // MARK: - Exact ThrottlePolicy (ThrottlePolicy.cs)

    public static func Remaining(_ raw: Double) -> Double {
        raw.isFinite && raw >= 0 ? 1 - min(1, raw) : -1
    }

    public static func Ratio(_ visible: Bool, _ gear: Int, _ remaining: Double) -> Double {
        if gear >= 3 { return 0 }
        let pacing = gear <= 1 ? (visible ? 0.04 : 0.30) : 0.0
        if !remaining.isFinite || remaining < 0 { return pacing }
        let heat: Double
        if remaining <= 0.05 {
            heat = gear <= 1 ? 0.50 : 0.35
        } else if remaining <= 0.18 {
            heat = gear <= 1 ? 0.25 : 0.15
        } else if remaining < 0.30 {
            heat = gear <= 1 ? 0.12 : 0.05
        } else {
            heat = 0
        }
        return pacing + (1 - pacing) * heat
    }

    public static func PacedDelay(_ visible: Bool, _ gear: Int, _ remaining: Double,
                                  _ averageMs: Double, carry: inout Double) -> Int {
        if gear != 1 { carry = 0 }
        let ms = averageMs * Ratio(visible, gear, remaining) + carry
        let limit = (remaining >= 0 && remaining <= 0.18) ? 500 : (gear == 1 && !visible ? 300 : 100)
        let delay = (!ms.isFinite || ms < 2) ? 0 : Int(min(ms, Double(limit)))
        carry = (gear == 1 && ms > 0 && ms < Double(limit)) ? (ms - Double(delay)) : 0
        return delay
    }

    public static func Delay(_ visible: Bool, _ gear: Int, _ remaining: Double, _ averageMs: Double) -> Int {
        var carry = 0.0
        return PacedDelay(visible, gear, remaining, averageMs, carry: &carry)
    }

    /// Thermal penalty component (Ratio minus baseline non-thermal pacing), >= 0.
    public static func ThermalPenalty(_ visible: Bool, _ gear: Int, _ remaining: Double) -> Double {
        let pacing = gear <= 1 ? (visible ? 0.04 : 0.30) : 0.0
        if gear >= 3 { return 0 }
        return Ratio(visible, gear, remaining) - pacing
    }

    // MARK: - ThrottlePolicy instance convenience

    public func Factor(visible: Bool? = nil, remaining: Double? = nil) -> Double {
        lock.lock()
        let v = visible ?? _resumed
        let g = _gear
        lock.unlock()
        let head = remaining ?? CurrentHeadroom(gear: g)
        return Self.Ratio(v, g, head)
    }

    public func ThermalPenalty(visible: Bool? = nil, remaining: Double? = nil) -> Double {
        lock.lock()
        let v = visible ?? _resumed
        let g = _gear
        lock.unlock()
        let head = remaining ?? CurrentHeadroom(gear: g)
        return Self.ThermalPenalty(v, g, head)
    }

    // MARK: - Exact JobThrottle sampling and pacing (JobThrottle.cs)

    /// JobThrottle.cs:70-91 — 8-sample moving window of compute time `ms - _sleptMs` (min 1 ms).
    public func ReportFrameMs(_ ms: Double) {
        lock.lock()
        defer { lock.unlock() }
        if !(ms <= 0.0) && !ms.isNaN && !(ms > 300000.0) {
            var num = ms - _sleptMs
            _sleptMs = 0.0
            if num < 1.0 { num = 1.0 }
            _win[_winI] = num
            _winI = (_winI + 1) % _win.count
            if _winN < _win.count { _winN += 1 }
            var sum = 0.0
            for i in 0..<_winN { sum += _win[i] }
            _lastFrameMs = sum / Double(_winN)
        }
    }

    /// JobThrottle.cs:145-152 — reloads gear from settings when constructed with `settings:`.
    public func ResetSamples() {
        lock.lock()
        _gear = min(3, max(1, settings?.perfGear ?? _gear))
        _lastFrameMs = 0
        _sleptMs = 0
        _carryMs = 0
        _winI = 0
        _winN = 0
        _gearText = nil
        _headAt = 0
        lock.unlock()
    }

    /// JobThrottle.cs:96-108 `WaitAsync` — sleeps in <=100 ms slices until delay is consumed
    /// or `Resumed` / `Gear` changes. `sleep` closure receives seconds. Returns total ms slept.
    @discardableResult
    public func Wait(isCancelled: (() -> Bool)? = nil) -> Int {
        lock.lock()
        _sleptMs = 0
        let visible = _resumed
        let gear = _gear
        var delay = DelayForWorkLocked(gear: gear, visible: visible, ms: _lastFrameMs)
        lock.unlock()

        var sleptTotal = 0
        while delay > 0 {
            if isCancelled?() == true { break }
            lock.lock()
            let proceed = (visible == _resumed && gear == _gear)
            lock.unlock()
            if !proceed { break }
            let slice = min(Self.MaxSleepSliceMs, delay)
            sleep(Double(slice) / 1000.0)
            lock.lock()
            _sleptMs += Double(slice)
            lock.unlock()
            sleptTotal += slice
            delay -= slice
        }
        return sleptTotal
    }

    public func WaitAsync() { _ = Wait() }

    /// Alias for pipeline loops calling a per-frame throttle step.
    @discardableResult
    public func Tick() -> Int { Wait() }

    /// Mirrors `JobThrottle.AfterTile` (JobThrottle.cs:111-123). Note C# AfterTile does NOT
    /// accumulate `_sleptMs` (unlike WaitAsync), faithfully preserved here.
    public func AfterTile(_ gear: Int, _ elapsedMs: Double, isCancelled: (() -> Bool)? = nil) {
        lock.lock()
        let visible = _resumed
        let atStart = _gear
        var delay = DelayForWorkLocked(gear: gear, visible: visible, ms: elapsedMs)
        lock.unlock()
        while delay > 0 {
            if isCancelled?() == true { return }
            lock.lock()
            let proceed = (visible == _resumed && atStart == _gear)
            lock.unlock()
            if !proceed { return }
            let slice = min(Self.MaxSleepSliceMs, delay)
            sleep(Double(slice) / 1000.0)
            delay -= slice
        }
    }

    /// Non-sleeping preview of the delay that `Wait` would perform right now (does not mutate carry).
    public func PreviewDelayMs() -> Int {
        lock.lock(); defer { lock.unlock() }
        let head = _gear >= 3 ? -1.0 : HeadroomLocked()
        var carry = _carryMs
        return Self.PacedDelay(_resumed, _gear, head, _lastFrameMs, carry: &carry)
    }

    private func DelayForWorkLocked(gear: Int, visible: Bool, ms: Double) -> Int {
        let head = gear >= 3 ? -1.0 : HeadroomLocked()
        let ratio = Self.Ratio(visible, gear, head)
        let state = visible ? "前台" : "后台"
        let tag: String
        if head >= 0 && head < 0.30 {
            tag = "温控"
        } else {
            tag = "让速"
        }
        let percent = Int((ratio * 100.0).rounded())
        _gearText = ratio > 0 ? "\(state)\(tag) · 等待 \(percent)%" : state + "全速"
        if _lastVisible != visible { _carryMs = 0 }
        _lastVisible = visible
        return Self.PacedDelay(visible, gear, head, ms, carry: &_carryMs)
    }

    private func CurrentHeadroom(gear: Int) -> Double {
        if gear >= 3 { return -1 }
        lock.lock(); defer { lock.unlock() }
        return HeadroomLocked()
    }

    /// C# Headroom() caches coarse status for 2000 ms (JobThrottle.cs:158-173).
    private func HeadroomLocked() -> Double {
        let now = nowSeconds()
        if _headAt != 0 && now - _headAt < 2.0 { return _head }
        let value: Double
        if let provider = thermalRemainingProvider {
            value = provider()
        } else {
            value = Self.HeadroomForThermalState(ProcessInfo.processInfo.thermalState)
        }
        _headAt = now
        _head = value
        return value
    }

    /// Android FromStatus exact table (JobThrottle.cs:223-241).
    public static func FromStatus(_ status: Int) -> Double {
        switch status {
        case 0, 1: return 0.8
        case 2: return 0.45
        case 3: return 0.15
        case 4, 5, 6: return 0.0
        default: return -1.0
        }
    }

    /// iOS mapping per port spec: nominal -> Android STATUS_NONE(0)=0.8,
    /// fair -> Light(1)=0.8, serious -> Moderate(2)=0.45, critical -> Severe(3)=0.15.
    public static func HeadroomForThermalState(_ state: ProcessInfo.ThermalState) -> Double {
        switch state {
        case .nominal: return FromStatus(0)
        case .fair: return FromStatus(1)
        case .serious: return FromStatus(2)
        case .critical: return FromStatus(3)
        @unknown default: return -1.0
        }
    }
}
