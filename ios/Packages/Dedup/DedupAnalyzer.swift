import Foundation
import CoreGraphics
import ALHCore
import ALHPixel

// MARK: - VideoDedupPlan

/// 离线/窗口分析结果：包含执行路径、网格步长与相位、有效内容帧率、保留帧下标与中文 Summary/告警。
public struct VideoDedupPlan: Equatable, Sendable {
    public var policy: VideoDedupPolicy
    public var srcFps: Double
    public var windowFrames: Int
    public var globalStartIndex: Int
    public var probeCount: Int
    public var executionKind: DedupExecutionKind
    public var effectiveFps: Double
    public var gridStep: Double
    public var gridPhase: Int
    public var usesGrid: Bool
    public var estimatedContentFps: ContentFpsEstimate
    public var keptIndices: [Int]
    public var summary: String
    public var warning: String

    public init(
        policy: VideoDedupPolicy,
        srcFps: Double,
        windowFrames: Int,
        globalStartIndex: Int = 0,
        probeCount: Int = 0,
        executionKind: DedupExecutionKind,
        effectiveFps: Double,
        gridStep: Double = 1.0,
        gridPhase: Int = 0,
        usesGrid: Bool = false,
        estimatedContentFps: ContentFpsEstimate,
        keptIndices: [Int],
        summary: String,
        warning: String = ""
    ) {
        self.policy = policy
        self.srcFps = srcFps
        self.windowFrames = windowFrames
        self.globalStartIndex = globalStartIndex
        self.probeCount = probeCount
        self.executionKind = executionKind
        self.effectiveFps = effectiveFps
        self.gridStep = gridStep
        self.gridPhase = gridPhase
        self.usesGrid = usesGrid
        self.estimatedContentFps = estimatedContentFps
        self.keptIndices = keptIndices
        self.summary = summary
        self.warning = warning
    }

    public var keptCount: Int { keptIndices.count }
    public var droppedCount: Int { Swift.max(0, windowFrames - keptCount) }
    public var keepRatio: Double { windowFrames > 0 ? Double(keptCount) / Double(windowFrames) : 1.0 }
    public var dropRatio: Double { windowFrames > 0 ? Double(droppedCount) / Double(windowFrames) : 0.0 }

    public var fullSummary: String {
        warning.isEmpty ? summary : "\(summary)\n\(warning)"
    }
}

// MARK: - DedupAnalyzer

/// 去重预分析与窗口工具（静态方法命名空间）。
/// 底层严格调用 `DedupEngineSession` / `StreamingDedup` / `DedupAlgorithms`，保证离线窗口与在线流式语义一致。
public enum DedupAnalyzer {
    /// 与 C# `StreamingDedup` 探测窗口完全一致的公式：
    /// `step` 近似整数且 `st >= 2, |step-st| <= 0.35` 时为 `min(maxFrames, max(18, st*10) + 1)`，否则为 `min(maxFrames, 6)`。
    public static func probeWindowFrames(step: Double, maxFrames: Int) -> Int {
        let limit = Swift.max(1, maxFrames)
        let st = csRound(step)
        if st >= 2 && Swift.abs(step - Double(st)) <= 0.35 {
            return Swift.min(limit, Swift.max(18, st * 10) + 1)
        }
        return Swift.min(limit, DedupAlgorithms.defaultWindow)
    }

    public static func probeWindowFrames(policy: VideoDedupPolicy, srcFps: Double, maxFrames: Int) -> Int {
        let step: Double
        switch policy.level {
        case 1:
            step = DedupAlgorithms.animeDivisor(policy.animeIndex)
        case 2 where policy.manualAlgo == 0:
            step = srcFps / csClamp(policy.manualContentFps, 1.0, Swift.max(2.0, srcFps))
        default:
            return Swift.max(1, maxFrames)
        }
        guard policy.phaseAlign else { return Swift.min(Swift.max(1, maxFrames), DedupAlgorithms.defaultWindow) }
        return probeWindowFrames(step: step, maxFrames: maxFrames)
    }

    /// 内容帧率分析窗口建议帧数：覆盖约 12 个内容拍周期 + 1 帧（夹在 [minWindow, maxWindow]）。
    public static func computeWindowFrames(contentFps: Double, srcFps: Double, minWindow: Int = 16, maxWindow: Int = 240) -> Int {
        guard contentFps > 0.5, srcFps > 0.5 else { return minWindow }
        let step = srcFps / contentFps
        return csClamp(csRound(step * 12.0) + 1, minWindow, maxWindow)
    }

    public static func computeHalfWindowFrames(contentFps: Double, srcFps: Double, minWindow: Int = 16, maxWindow: Int = 240) -> Int {
        Swift.max(1, computeWindowFrames(contentFps: contentFps, srcFps: srcFps, minWindow: minWindow, maxWindow: maxWindow) / 2)
    }

    public static func estimateContentFps(_ frames: [DedupGrayFrame], srcFps: Double) -> ContentFpsEstimate {
        DedupAlgorithms.estimateContentFpsFromScores(DedupAlgorithms.computeAdjacentScores(frames), srcFps)
    }

    public static func estimateContentFps(_ frames: [PixelFrame], srcFps: Double) -> ContentFpsEstimate {
        let grays = frames.map { DedupGrayFrame(pixelFrame: $0, full: false) }
        return estimateContentFps(grays, srcFps: srcFps)
    }

    /// 对一批灰度帧运行离线分析会话（不受 `policy.enabled` 开关影响，与 C# `DedupEngineSession` 一致）。
    public static func analyze(
        frames: [DedupGrayFrame],
        policy: VideoDedupPolicy,
        srcFps: Double,
        globalStartIndex: Int = 0,
        isLastBatch: Bool = true
    ) -> VideoDedupPlan {
        let session = DedupEngineSession(cfg: policy.config, srcFps: srcFps)
        // 与 C# DedupEngineSession 一致：分析会话只看 policy.config，不受 VideoOptions.Dedup 开关影响。
        let kept = session.filterBatch(frames, globalStartIndex: globalStartIndex, isLastBatch: isLastBatch)
        let cf = estimateContentFps(frames, srcFps: srcFps)
        let probe = StreamingDedup(config: policy.config, fps: srcFps, originalBatch: Swift.max(1, frames.count)).probeCount
        let summary = session.decisionSummary.isEmpty ? (cf.summary.isEmpty ? "原样保留" : cf.summary) : session.decisionSummary
        return VideoDedupPlan(
            policy: policy,
            srcFps: srcFps,
            windowFrames: frames.count,
            globalStartIndex: globalStartIndex,
            probeCount: probe,
            executionKind: session.executionKind,
            effectiveFps: session.effectiveFps,
            gridStep: session.gridStep,
            gridPhase: session.gridPhase,
            usesGrid: session.usesGrid,
            estimatedContentFps: cf,
            keptIndices: kept,
            summary: summary,
            warning: session.warningMessage
        )
    }

    public static func analyze(
        frames: [PixelFrame],
        policy: VideoDedupPolicy,
        srcFps: Double,
        globalStartIndex: Int = 0,
        isLastBatch: Bool = true
    ) -> VideoDedupPlan {
        let fullLuma = policy.level == 2 && policy.manualAlgo == 2
        let grays = frames.map { DedupGrayFrame(pixelFrame: $0, full: fullLuma) }
        return analyze(frames: grays, policy: policy, srcFps: srcFps, globalStartIndex: globalStartIndex, isLastBatch: isLastBatch)
    }

    public static func summary(for plan: VideoDedupPlan) -> String { plan.fullSummary }
    public static func summary(frames: [DedupGrayFrame], policy: VideoDedupPolicy, srcFps: Double) -> String {
        analyze(frames: frames, policy: policy, srcFps: srcFps).fullSummary
    }

    public static func describeOptions(_ policy: VideoDedupPolicy) -> String {
        "去除重复帧 \(policy.summary)"
    }

    /// 使用 `OnlineDedupSession` 对整段序列做含场景切点保护、VFR 时间戳与 hold 段的流式过滤。
    public static func filter(
        frames: [PixelFrame],
        ptsSeconds: [Double]? = nil,
        policy: VideoDedupPolicy,
        srcFps: Double,
        originalBatch: Int = 48
    ) -> DedupFilterResult {
        let resolvedFps = srcFps > 0.5 ? srcFps : 30.0
        let session = OnlineDedupSession(policy: policy, fps: resolvedFps, originalBatch: originalBatch)
        var decisions = [DedupStreamDecision]()
        for (i, f) in frames.enumerated() {
            let pts = (ptsSeconds != nil && i < ptsSeconds!.count) ? ptsSeconds![i] : Double(i) / resolvedFps
            decisions.append(contentsOf: session.process(frame: f, ptsSeconds: pts, isLast: i == frames.count - 1))
        }
        decisions.append(contentsOf: session.flush())
        decisions.sort { $0.index < $1.index }
        let keptDecisions = decisions.filter { $0.keep }
        return DedupFilterResult(
            keptIndices: keptDecisions.map { $0.index },
            keptTimestampsSeconds: keptDecisions.map { $0.ptsSeconds },
            decisions: decisions,
            summary: session.summary,
            warning: session.warning
        )
    }
}
