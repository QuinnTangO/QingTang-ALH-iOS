import Foundation
import CoreGraphics
import ALHCore
import ALHPixel

// MARK: - Errors

public enum DedupError: Error, Equatable {
    case outOfOrderFrame(expected: Int, actual: Int)
}

// MARK: - StreamingDedup (1:1 C# StreamingDedup.cs)

/// 跨批流式去重包装器（1:1 移植 `StreamingDedup.cs`）。
/// 首批原始窗口是智能检测统计契约的一部分：先 `prime` 前 `probeCount` 帧，再按连续下标 `keep`。
public final class StreamingDedup {
    private let engine: DedupEngineSession
    private var validation: [DedupGrayFrame]?
    private let originalBatch: Int
    private var prefix: [Bool] = []

    public var probeCount: Int
    public var seen: Int { engine.totalSeen }
    public var kept: Int { engine.totalKept }
    public var fullLuma: Bool { engine.needsFullLumaForMpDecimate }
    public var summary: String { engine.decisionSummary }
    public var warning: String {
        if validation == nil { return engine.warningMessage }
        let chk = DedupAlgorithms.checkManualContentFpsSadWarning(validation ?? [])
        if chk.warn {
            return "⚠ 档位校验:相邻内容帧平均差异 \(csFormat(chk.meanSad, decimals: 1))(较大)，该内容帧率可能把画面抽稀"
        }
        return ""
    }

    /// 暴露底层会话以便查询 ExecutionKind / GridStep / EffectiveFps 等。
    public var session: DedupEngineSession { engine }

    public init(config: DedupConfig, fps: Double, originalBatch: Int, session: DedupEngineSession? = nil) {
        self.engine = session ?? DedupEngineSession(cfg: config, srcFps: fps)
        self.originalBatch = originalBatch
        var probe = 0
        if config.level == 2 && config.manualAlgo == 0 {
            self.validation = []
            self.validation?.reserveCapacity(25)
        }
        if config.level == 0 {
            probe = originalBatch
        } else if config.phaseAlign && (config.level == 1 || config.manualAlgo == 0) {
            let step = config.level == 1
                ? DedupAlgorithms.animeDivisor(config.animeIndex)
                : fps / csClamp(config.manualContentFps, 1.0, Swift.max(2.0, fps))
            let st = csRound(step)
            if st >= 2 && Swift.abs(step - Double(st)) <= 0.35 {
                probe = Swift.min(originalBatch, Swift.max(18, st * 10) + 1)
            }
        }
        self.probeCount = probe
    }

    public convenience init(policy: VideoDedupPolicy, fps: Double, originalBatch: Int, session: DedupEngineSession? = nil) {
        self.init(config: policy.config, fps: fps, originalBatch: originalBatch, session: session)
    }

    public func prime(_ gray: [DedupGrayFrame], last: Bool) {
        prefix = [Bool](repeating: false, count: gray.count)
        let kept = engine.filterBatch(count: gray.count, globalStartIndex: 0, isLastBatch: last, loadFrame: { gray[$0] })
        for i in kept {
            prefix[i] = true
            if let count = validation?.count, count < 25 {
                validation?.append(gray[i])
            }
        }
    }

    /// 返回第 `index` 帧是否保留。`index` 超出已 prime 前缀时必须与 `engine.TotalSeen` 连续，否则抛 `DedupError.outOfOrderFrame`。
    @discardableResult
    public func keep(index: Int, last: Bool, read: () -> DedupGrayFrame) throws -> Bool {
        if index >= 0 && index < prefix.count { return prefix[index] }
        if index != engine.totalSeen {
            throw DedupError.outOfOrderFrame(expected: engine.totalSeen, actual: index)
        }
        let keepFlag = engine.filterBatch(count: 1, globalStartIndex: index, isLastBatch: last, loadFrame: { _ in read() }, onStep: nil).count != 0
        if keepFlag, let val = validation, val.count < 25, index < originalBatch {
            validation?.append(read())
        }
        return keepFlag
    }

    /// 非抛错便捷接口：喂入下一帧灰度（index 自动取 seen）。越序时返回 true 保留。
    public func keepNext(_ gray: DedupGrayFrame, last: Bool = false) -> Bool {
        let idx = seen
        return (try? keep(index: idx, last: last, read: { gray })) ?? true
    }
}

// MARK: - Span tracking (C# InterpolationSpan, VFR-preserving hold spans)

/// 1:1 移植 C# `InterpolationSpan` 的窗口/保持段状态机（用于去重后跨度与停格 Hold 判定，VFR 间隔不平坦化）。
public final class DedupSpanTracker {
    private let factor: Int
    private var steps = [Double]()
    private var ready = false
    private var longStill = false

    public private(set) var hold = false
    public private(set) var phases: [Float]?

    public var slots: Int { steps.count * factor }
    public var intervalCount: Int { steps.count }

    public init(factor: Int = 1) {
        precondition(factor >= 1, "factor must be >= 1")
        self.factor = factor
        self.steps.reserveCapacity(4)
    }

    /// 返回 true 表示当前窗口闭合可输出。seconds 为当前源帧与前一源帧的间隔（秒）。
    public func append(seconds: Double, keep: Bool, gridStep: Double, pause: Bool) -> Bool {
        if ready { steps.removeAll(keepingCapacity: true) }
        steps.append(seconds / Double(factor))
        let limit = csClamp(Int(ceil(gridStep)), 4, 240)
        ready = keep || pause || longStill || steps.count >= limit
        if !ready { return false }
        longStill = !keep && !pause
        hold = pause || !keep
        phases = nil
        if hold || steps.count == 1 { return true }
        var total = 0.0
        var uniform = true
        for s in steps {
            uniform = uniform && (s == steps[0])
            total += s * Double(factor)
        }
        if !uniform {
            var ph = [Float](repeating: 0, count: Swift.max(0, slots - 1))
            var elapsed = 0.0
            if slots >= 2 {
                for i in 1..<slots {
                    elapsed += duration(slot: i - 1)
                    ph[i - 1] = Float(elapsed / total)
                }
            }
            phases = ph
        }
        return true
    }

    public func duration(slot: Int) -> Double {
        let idx = slot / factor
        return idx >= 0 && idx < steps.count ? steps[idx] : 0.0
    }

    public func phase(slot: Int) -> Float {
        guard let ph = phases else { return Float(slot) / Float(slots) }
        if slot <= 0 || ph.isEmpty { return 0 }
        return ph[Swift.min(slot - 1, ph.count - 1)]
    }
}

// MARK: - Scene cut guard (SceneDetector + VideoService StreamCut)

/// 有状态转场判定历史（最多保留 30 个 MAFD 样本，前 8 个样本内 motionMedian 取 0）。
public final class SceneCutGuard {
    private var history = [Double]()

    public init() {}

    private struct Probe {
        var gray: [UInt8]
        var r: Int
        var g: Int
        var b: Int
    }

    private func probe(_ frame: PixelFrame) -> Probe {
        let g = DedupGrayFrame(pixelFrame: frame, full: false, scene: true)
        let W = frame.width, H = frame.height
        let px = frame.pixels
        var r = 0, gg = 0, b = 0
        for j in 0..<32 {
            let y = (2 * j + 1) * H / 64
            for i in 0..<32 {
                let x = (2 * i + 1) * W / 64
                let idx = (y * W + x) * 4
                r += Int(px[idx])
                gg += Int(px[idx + 1])
                b += Int(px[idx + 2])
            }
        }
        let n = max(1, g.data.count)
        return Probe(gray: g.data, r: r / n, g: gg / n, b: b / n)
    }

    private func medianOfHistory() -> Double {
        if history.count < 8 { return 0.0 }
        let arr = history.sorted()
        let mid = arr.count / 2
        if arr.count % 2 != 0 { return arr[mid] }
        return (arr[mid - 1] + arr[mid]) * 0.5
    }

    /// 1:1 `VideoStream.StreamCut`。
    public func isCut(between left: PixelFrame, and right: PixelFrame, threshold: Double, record: Bool = true) -> Bool {
        let a = probe(left), b = probe(right)
        let delta = DedupAlgorithms.meanAbsDiff(a.gray, b.gray) / 255.0
        let rgbDiff = abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b)
        let cut = DedupAlgorithms.sceneDetectorIsCut(
            threshold: threshold,
            lumaDifference: delta,
            motionMedian: medianOfHistory(),
            histogramCorrelation: DedupAlgorithms.histCorr(a.gray, b.gray),
            rgbDifference: rgbDiff
        )
        if record {
            history.append(delta)
            if history.count > 30 { history.removeFirst() }
        }
        return cut
    }
}

// MARK: - Online per-frame streaming dedup with PTS, spans and scene protection

/// 单帧流式去重结果。
public struct DedupStreamDecision: Equatable, Sendable {
    public var index: Int
    public var keep: Bool
    public var engineKeep: Bool
    public var ptsSeconds: Double
    public var intervalSeconds: Double
    public var sceneCutRecovered: Bool
    public var spanReady: Bool
    public var spanHold: Bool
    public var spanSlots: Int
    public var spanPhases: [Float]?

    public init(
        index: Int,
        keep: Bool,
        engineKeep: Bool,
        ptsSeconds: Double,
        intervalSeconds: Double,
        sceneCutRecovered: Bool,
        spanReady: Bool,
        spanHold: Bool,
        spanSlots: Int,
        spanPhases: [Float]?
    ) {
        self.index = index
        self.keep = keep
        self.engineKeep = engineKeep
        self.ptsSeconds = ptsSeconds
        self.intervalSeconds = intervalSeconds
        self.sceneCutRecovered = sceneCutRecovered
        self.spanReady = spanReady
        self.spanHold = spanHold
        self.spanSlots = spanSlots
        self.spanPhases = spanPhases
    }
}

/// 面向管线逐帧喂入 `(PixelFrame, ptsSeconds)` 的在线去重器：
/// - 内部按 `StreamingDedup.probeCount` 缓冲首批并自动 prime；
/// - prime 后采用 C# `DecodeFrames` 的 1 帧前瞻（最后一条输入标记 `isLast: true` 时立即吐出）；
/// - 保留原始 PTS，按 `FrameTimebase.SourceStep` 计算 VFR 间隔（非 VFR 或倒退 PTS 回落到 nominal）；
/// - 按 C# `VideoService` 循环对 `!keep` 帧做 `StreamCut` 恢复（受 `protectScenes && sceneCutEnabled` 控制）；
/// - 内置 `DedupSpanTracker` 输出 hold / phases / spanSlots。
public final class OnlineDedupSession {
    public let policy: VideoDedupPolicy
    public let fps: Double
    public let nominalInterval: Double
    public let vfrActive: Bool
    public let spanFactor: Int

    private let streaming: StreamingDedup
    private let sceneGuard = SceneCutGuard()
    private let spanTracker: DedupSpanTracker

    private var primed = false
    private var prefixCount = 0
    private var nextInputIndex = 0
    private var queue: [(frame: PixelFrame, pts: Double)] = []
    private var leftKeptFrame: PixelFrame?
    private var previousInputPts: Double?
    private var flushed = false

    public var summary: String { streaming.summary }
    public var warning: String { streaming.warning }
    public var seen: Int { streaming.seen }
    public var kept: Int { streaming.kept }
    public var gridStep: Double { streaming.session.gridStep }
    public var effectiveFps: Double { streaming.session.effectiveFps }

    public init(policy: VideoDedupPolicy, fps: Double, originalBatch: Int = 48, spanFactor: Int = 1, vfrActive: Bool = true) {
        self.policy = policy
        let resolvedFps = fps > 0.5 ? fps : 30.0
        self.fps = resolvedFps
        self.nominalInterval = 1.0 / resolvedFps
        self.vfrActive = vfrActive
        self.spanFactor = Swift.max(1, spanFactor)
        self.streaming = StreamingDedup(config: policy.config, fps: resolvedFps, originalBatch: Swift.max(1, originalBatch))
        self.spanTracker = DedupSpanTracker(factor: Swift.max(1, spanFactor))
        // C# VideoStream：ProbeCount == 0 时不进入 prime，直接从 index=0 调用 Keep。
        self.primed = self.streaming.probeCount <= 0
        self.prefixCount = 0
    }

    /// 喂入一帧，返回当前已能确定的判定（按下标严格递增）。`isLast` 标记整个流的真实最后一帧。
    @discardableResult
    public func process(frame: PixelFrame, ptsSeconds: Double, isLast: Bool = false) -> [DedupStreamDecision] {
        if flushed { return [] }
        queue.append((frame: frame, pts: ptsSeconds))
        if !primed {
            let target = Swift.max(1, streaming.probeCount)
            if queue.count < target && !isLast { return [] }
            primed = true
            let grays = queue.map { DedupGrayFrame(pixelFrame: $0.frame, full: streaming.fullLuma) }
            // queue 里全是前缀帧（或 EOF 前的全部短前缀），prime 一次性决定其 keep 位。
            streaming.prime(grays, last: isLast)
            prefixCount = grays.count
            return emitReady(isLast: isLast)
        }
        return emitReady(isLast: isLast)
    }

    /// 流结束但未在最后一帧传 `isLast: true` 时调用，吐出剩余帧并将最后一帧按末帧处理。
    public func flush() -> [DedupStreamDecision] {
        if flushed { return [] }
        if !primed {
            primed = true
            let grays = queue.map { DedupGrayFrame(pixelFrame: $0.frame, full: streaming.fullLuma) }
            streaming.prime(grays, last: true)
            prefixCount = grays.count
        }
        let out = emitReady(isLast: true, forceAll: true)
        flushed = true
        return out
    }

    private func emitReady(isLast: Bool, forceAll: Bool = false) -> [DedupStreamDecision] {
        var out = [DedupStreamDecision]()
        while !queue.isEmpty {
            let isPrefixItem = (nextInputIndex < prefixCount)
            // 非前缀帧且非 EOF 时保留 1 帧前瞻，确保真实末帧以 isLast=true 送入引擎。
            if !isPrefixItem && !isLast && !forceAll && queue.count == 1 { break }
            let item = queue.removeFirst()
            let localLast = isLast && queue.isEmpty
            let keep: Bool
            if isPrefixItem {
                keep = try! streaming.keep(index: nextInputIndex, last: localLast, read: { DedupGrayFrame(pixelFrame: item.frame, full: streaming.fullLuma) })
            } else {
                let g = DedupGrayFrame(pixelFrame: item.frame, full: streaming.fullLuma)
                keep = (try? streaming.keep(index: streaming.seen, last: localLast, read: { g })) ?? true
            }
            out.append(evaluate(index: nextInputIndex, frame: item.frame, pts: item.pts, engineKeep: keep))
            nextInputIndex += 1
        }
        if isLast || forceAll { flushed = true }
        return out
    }

    private func evaluate(index: Int, frame: PixelFrame, pts: Double, engineKeep: Bool) -> DedupStreamDecision {
        var keep = policy.enabled ? engineKeep : true
        var recovered = false
        if policy.enabled && !keep && policy.protectScenes && policy.sceneCutEnabled {
            if let left = leftKeptFrame,
               left.width == frame.width, left.height == frame.height,
               sceneGuard.isCut(between: left, and: frame, threshold: Double(policy.sceneCut) / 100.0, record: false) {
                keep = true
                recovered = true
            }
        }

        let delta: Double
        if let prevPts = previousInputPts {
            // C# FrameTimebase.SourceStep(priorUs, currentUs, nominal, usePts)
            delta = (vfrActive && pts > prevPts) ? (pts - prevPts) : nominalInterval
        } else {
            delta = nominalInterval
        }
        previousInputPts = pts

        let pause = delta > 4.0 * nominalInterval
        let spanReady = spanTracker.append(seconds: delta, keep: keep, gridStep: gridStep, pause: pause)
        // C# 循环：Pair(left, next) 在 span 闭合且 SceneCutEnabled 时更新 history；next.Keep 时推进 left。
        if policy.sceneCutEnabled && spanReady, let left = leftKeptFrame {
            _ = sceneGuard.isCut(between: left, and: frame, threshold: Double(policy.sceneCut) / 100.0, record: true)
        }
        if keep || spanReady {
            if keep { leftKeptFrame = frame }
        }

        return DedupStreamDecision(
            index: index,
            keep: keep,
            engineKeep: engineKeep,
            ptsSeconds: pts,
            intervalSeconds: delta,
            sceneCutRecovered: recovered,
            spanReady: spanReady,
            spanHold: spanReady && spanTracker.hold,
            spanSlots: spanTracker.slots,
            spanPhases: spanTracker.phases
        )
    }
}

/// 批量去重结果（含 VFR 保留时间戳与保持段摘要）。
public struct DedupFilterResult: Equatable, Sendable {
    public var keptIndices: [Int]
    public var keptTimestampsSeconds: [Double]
    public var decisions: [DedupStreamDecision]
    public var summary: String
    public var warning: String

    public init(keptIndices: [Int], keptTimestampsSeconds: [Double], decisions: [DedupStreamDecision], summary: String, warning: String) {
        self.keptIndices = keptIndices
        self.keptTimestampsSeconds = keptTimestampsSeconds
        self.decisions = decisions
        self.summary = summary
        self.warning = warning
    }
}
