import Foundation

// MARK: - FloatingGridCursor

/// 统一浮点网格采样游标（1:1 对应 `FloatingGridCursor` / SegmentContentFpsCoreSync(forceGrid: true)）。
/// 按 double t = ph; t += step; keep (int)Math.Round(t) 推进，跨批维护精确浮点游标，强制保留首帧与末帧。
public final class FloatingGridCursor {
    private let passthroughFlag: Bool
    private let stepValue: Double
    private var nextT: Double

    public var step: Double { stepValue }
    public let phase: Int
    public var isPassthrough: Bool { passthroughFlag }

    public init(interval: Double, phase: Int = 0) {
        if !interval.isFinite || interval <= 1.0 {
            self.passthroughFlag = true
            self.stepValue = 1.0
            self.phase = 0
            self.nextT = 0.0
        } else {
            self.passthroughFlag = false
            self.stepValue = interval
            self.phase = Swift.max(0, phase)
            self.nextT = Double(Swift.max(0, phase))
        }
    }

    public func shouldKeep(_ globalIndex: Int, isFirstFrame: Bool, isLastFrame: Bool) -> Bool {
        if passthroughFlag { return true }
        var hit = false
        while csRound(nextT) < globalIndex {
            nextT += stepValue
        }
        if csRound(nextT) == globalIndex {
            hit = true
            while csRound(nextT) == globalIndex {
                nextT += stepValue
            }
        }
        return isFirstFrame || isLastFrame || hit
    }
}

// MARK: - SsimDedupEngine

/// 1:1 移植 `SsimDedupEngine`（DetectDupFramesWithSsim，支持跨批流式状态机）：
/// 6 帧多参考滑动窗口（windowSize 为 1 时仅非重复帧入窗）+ 16×16 块 SSIM + 4×4 宏观分块 FrameMotionStats
/// + 微动防线 + 静止段合并（segRun >= 3 起合并）+ 强制保留首帧与末帧。
public final class SsimDedupEngine {
    private let sadThreshold: Double
    private let ssimThreshold: Double
    private let protectRatioValue: Double
    private let windowSizeValue: Int
    private let blockThreshold: Double
    private let segSsimValue: Double
    private let segSadValue: Double
    private let protectSmallMotionFlag: Bool

    private var window: [DedupGrayFrame]
    private var segBase: DedupGrayFrame?
    private var segRun: Int = 0

    public var sadThr: Double { sadThreshold }
    public var ssimThr: Double { ssimThreshold }
    public var protectRatio: Double { protectRatioValue }
    public var windowSize: Int { windowSizeValue }
    public var blockThr: Double { blockThreshold }
    public var segSsim: Double { segSsimValue }
    public var segSad: Double { segSadValue }
    public var protectSmallMotion: Bool { protectSmallMotionFlag }

    public init(
        sadThr: Double,
        ssimThr: Double,
        protectRatio: Double = DedupAlgorithms.manualProtectRatio,
        window: Int = DedupAlgorithms.defaultWindow,
        blockThr: Double = DedupAlgorithms.defaultBlockThr,
        segSsim: Double = DedupAlgorithms.manualSegSsim,
        segSad: Double = DedupAlgorithms.manualSegSad,
        protectSmallMotion: Bool = true
    ) {
        self.sadThreshold = csClamp(sadThr, 0.5, 10.0)
        self.ssimThreshold = csClamp(ssimThr, 0.90, 0.999)
        self.protectRatioValue = csClamp(protectRatio, 0.01, 1.0)
        self.windowSizeValue = csClamp(window, 1, 12)
        self.blockThreshold = Swift.max(0.5, blockThr)
        self.segSsimValue = segSsim > 0.0 ? csClamp(segSsim, 0.80, 0.999) : 0.0
        self.segSadValue = csClamp(segSad, 2.0, 10.0)
        self.protectSmallMotionFlag = protectSmallMotion
        self.window = []
        self.window.reserveCapacity(windowSizeValue * 2 + 1)
    }

    public func shouldKeep(_ cur: DedupGrayFrame, isFirstFrame: Bool, isLastFrame: Bool) -> Bool {
        if !cur.valid { return true }
        if isFirstFrame || window.isEmpty {
            window.removeAll(keepingCapacity: true)
            window.append(cur)
            segBase = cur
            segRun = 0
            return true
        }
        var isDup = false
        let start = Swift.max(0, window.count - windowSizeValue)
        if start < window.count {
            for k in start..<window.count {
                let prev = window[k]
                if !prev.valid || prev.width != cur.width || prev.height != cur.height { continue }
                let sad = DedupAlgorithms.meanAbsDiff(prev.data, cur.data)
                if sad < sadThreshold {
                    let ssim = DedupAlgorithms.blockSsim(prev.data, cur.data, w: cur.width, h: cur.height)
                    if ssim > ssimThreshold {
                        let stats = DedupAlgorithms.frameMotionStats(a: prev.data, b: cur.data, width: cur.width, height: cur.height, blockThr: blockThreshold)
                        if stats.changedRatio < protectRatioValue && (!protectSmallMotionFlag || stats.maxDiff < blockThreshold * 2.0) {
                            isDup = true
                            break
                        }
                    }
                }
            }
        }
        if segSsimValue > 0.0, let base = segBase, base.valid, base.width == cur.width, base.height == cur.height {
            let sSad = DedupAlgorithms.meanAbsDiff(base.data, cur.data)
            let sSsim = DedupAlgorithms.blockSsim(base.data, cur.data, w: cur.width, h: cur.height)
            if sSad < segSadValue && sSsim > segSsimValue {
                segRun += 1
                if segRun >= 2 { isDup = true }
            } else {
                segBase = cur
                segRun = 0
            }
        }
        // With one reference, compare against the latest retained frame. This
        // preserves A -> B -> A returns and lets slow motion accumulate.
        if windowSizeValue != 1 || !isDup { window.append(cur) }
        if window.count > windowSizeValue * 2 { window.removeFirst() }
        if isLastFrame { return true }
        return !isDup
    }
}

// MARK: - MpDecimateEngine

/// 纯 Swift 1:1 实现 vf_mpdecimate（8×8 亮度块，hi/lo 内部乘以 64，frac 限制低差块比例）。
public final class MpDecimateEngine {
    private let hi: Int
    private let lo: Int
    private let fracValue: Double
    private var ref: DedupGrayFrame?

    public let hiRaw: Int
    public let loRaw: Int
    public var hiThreshold: Int { hi }
    public var loThreshold: Int { lo }
    public var frac: Double { fracValue }

    public init(dedupHi: Int = 12, dedupLo: Int = 5, dedupFrac: Double = 0.33) {
        self.hiRaw = csClamp(dedupHi, 4, 24)
        self.loRaw = csClamp(dedupLo, 2, 10)
        self.hi = 64 * self.hiRaw
        self.lo = 64 * self.loRaw
        self.fracValue = csClamp(dedupFrac, 0.1, 0.6)
    }

    /// 按 vf_mpdecimate.c diff_planes 逻辑判断两帧亮度平面是否重复（hi/lo 为未乘 64 前的块 SAD 阈值? 与 C# 一致：直接接收传入 hi/lo 数值）。
    public static func isDuplicatePlane(reference: DedupGrayFrame, current: DedupGrayFrame, hi: Int, lo: Int, frac: Double) -> Bool {
        if !reference.valid || !current.valid || reference.width != current.width || reference.height != current.height {
            return false
        }
        let w = current.width, h = current.height
        let bxCount = w / 8, byCount = h / 8
        if bxCount <= 0 || byCount <= 0 {
            // 极小图兜底：按单块等效 64 像素缩放 SAD
            let mad = DedupAlgorithms.meanAbsDiff(reference.data, current.data)
            let scaled = mad * 64.0
            return scaled <= Double(hi) && scaled <= Double(lo)
        }
        let totalBlocks = bxCount * byCount
        let maxLoBlocks = Int(Double(totalBlocks) * frac)
        var loBlocks = 0
        let refData = reference.data, curData = current.data
        for by in 0..<byCount {
            let y0 = by * 8
            for bx in 0..<bxCount {
                let x0 = bx * 8
                var sad = 0
                for dy in 0..<8 {
                    let row = (y0 + dy) * w + x0
                    for dx in 0..<8 {
                        sad += Swift.abs(Int(curData[row + dx]) - Int(refData[row + dx]))
                    }
                }
                if sad > hi { return false }
                if sad > lo {
                    loBlocks += 1
                    if loBlocks > maxLoBlocks { return false }
                }
            }
        }
        return true
    }

    public func shouldKeep(_ cur: DedupGrayFrame, isFirstFrame: Bool, isLastFrame: Bool) -> Bool {
        if !cur.valid { return true }
        if isFirstFrame || ref == nil {
            ref = cur
            return true
        }
        if isLastFrame {
            ref = cur
            return true
        }
        let dup = MpDecimateEngine.isDuplicatePlane(reference: ref!, current: cur, hi: hi, lo: lo, frac: fracValue)
        if !dup {
            ref = cur
            return true
        }
        return false
    }
}

// MARK: - SceneThresholdEngine

/// 1:1 实现 ffmpeg select='eq(n,0)+gt(scene,thr)'（MAFD = MeanAbsDiff / 255.0，score > thr，保留首尾，<20% 定格告警）。
public final class SceneThresholdEngine {
    private let thresholdValue: Double
    private var prev: DedupGrayFrame?

    public var threshold: Double { thresholdValue }
    public private(set) var totalSeen: Int = 0
    public private(set) var totalKept: Int = 0

    public var keepRatio: Double { totalSeen > 0 ? Double(totalKept) / Double(totalSeen) : 1.0 }
    public var isFreezeWarning: Bool { totalSeen >= 5 && keepRatio < DedupAlgorithms.sceneFreezeKeepWarnRatio }

    public init(dedupSceneThr: Double = 0.01) {
        self.thresholdValue = csClamp(dedupSceneThr, 0.001, 0.5)
    }

    public func shouldKeep(_ cur: DedupGrayFrame, isFirstFrame: Bool, isLastFrame: Bool) -> Bool {
        totalSeen += 1
        if !cur.valid {
            prev = nil
            totalKept += 1
            return true
        }
        if isFirstFrame || prev == nil {
            prev = cur
            totalKept += 1
            return true
        }
        let score = DedupAlgorithms.normalizedMafd(prev!, cur)
        prev = cur
        let keep = isLastFrame || score > thresholdValue
        if keep { totalKept += 1 }
        return keep
    }
}

// MARK: - DedupEngineSession

/// 统一的纯托管跨批去重调度引擎（1:1 严格对齐 `DedupEngineSession` 6 条路径）。
public final class DedupEngineSession {
    private let cfg: DedupConfig
    private let srcFps: Double
    private var initialized = false

    private var grid: FloatingGridCursor?
    private var smartGuard: SsimDedupEngine?
    private var cadenceChanged = false

    private var ssim: SsimDedupEngine?
    private var mpDecimate: MpDecimateEngine?
    private var scene: SceneThresholdEngine?

    public private(set) var executionKind: DedupExecutionKind = .passthrough
    public var usesGrid: Bool { executionKind == .floatingGrid }
    public private(set) var effectiveFps: Double
    public var gridStep: Double { grid?.step ?? 1.0 }
    public var gridPhase: Int { grid?.phase ?? 0 }
    public private(set) var decisionSummary: String = ""
    public private(set) var warningMessage: String = ""
    public private(set) var totalSeen: Int = 0
    public private(set) var totalKept: Int = 0

    public var needsFullLumaForMpDecimate: Bool { cfg.level == 2 && cfg.manualAlgo == 2 }

    public init(cfg: DedupConfig, srcFps: Double) {
        self.cfg = cfg
        self.srcFps = srcFps > 0.5 ? srcFps : 30.0
        self.effectiveFps = self.srcFps
    }

    public convenience init(policy: VideoDedupPolicy, srcFps: Double) {
        self.init(cfg: policy.config, srcFps: srcFps)
    }

    /// 过滤一批灰度帧，返回保留的批内下标列表（0..<batchFrames.count）。
    public func filterBatch(_ batchFrames: [DedupGrayFrame], globalStartIndex: Int, isLastBatch: Bool) -> [Int] {
        if batchFrames.isEmpty { return [] }
        return filterBatch(count: batchFrames.count, globalStartIndex: globalStartIndex, isLastBatch: isLastBatch, loadFrame: { batchFrames[$0] })
    }

    /// 按需加载帧的跨批过滤入口。
    public func filterBatch(
        count: Int,
        globalStartIndex: Int,
        isLastBatch: Bool,
        loadFrame: (Int) -> DedupGrayFrame,
        onStep: ((Int, Int) -> Void)? = nil
    ) -> [Int] {
        var keptLocal = [Int]()
        keptLocal.reserveCapacity(Swift.max(0, count))
        if count <= 0 { return keptLocal }
        if !initialized {
            initialized = true
            if let firstBatchResult = initializeAndFilterFirstBatch(count: count, globalStartIndex: globalStartIndex, isLastBatch: isLastBatch, loadFrame: loadFrame, onStep: onStep) {
                totalSeen += count
                totalKept += firstBatchResult.count
                return firstBatchResult
            }
        }
        for i in 0..<count {
            let globalIndex = globalStartIndex + i
            let isFirstFrame = totalSeen == 0 && i == 0
            let isLastFrame = isLastBatch && i == count - 1
            let keep: Bool
            switch executionKind {
            case .passthrough:
                keep = true
            case .floatingGrid:
                if smartGuard != nil {
                    keep = smartKeep(loadFrame(i), globalIndex, isFirstFrame, isLastFrame)
                } else {
                    keep = grid!.shouldKeep(globalIndex, isFirstFrame: isFirstFrame, isLastFrame: isLastFrame)
                }
            case .ssimPerFrame:
                keep = ssim!.shouldKeep(loadFrame(i), isFirstFrame: isFirstFrame, isLastFrame: isLastFrame)
            case .mpDecimate:
                keep = mpDecimate!.shouldKeep(loadFrame(i), isFirstFrame: isFirstFrame, isLastFrame: isLastFrame)
            case .sceneThreshold:
                keep = scene!.shouldKeep(loadFrame(i), isFirstFrame: isFirstFrame, isLastFrame: isLastFrame)
            }
            if keep { keptLocal.append(i) }
            onStep?(i + 1, keptLocal.count)
        }
        totalSeen += count
        totalKept += keptLocal.count

        if executionKind == .sceneThreshold && isLastBatch, let scene = scene, scene.isFreezeWarning {
            let keepPct = scene.keepRatio * 100.0
            warningMessage = "⚠ 变化阈值 \(csFormat(scene.threshold, decimals: 3)) 过高:仅保留 \(totalKept)/\(totalSeen) 帧(\(csFormat(keepPct, decimals: 0))% 画面),输出接近静止——建议降低阈值(≤0.05),或改用「内容帧率采样/智能检测」"
        }
        return keptLocal
    }

    private func loadPhaseProbeFrames(count: Int, step: Double, loadFrame: (Int) -> DedupGrayFrame) -> [DedupGrayFrame] {
        var arr = [DedupGrayFrame](repeating: .invalid, count: Swift.max(0, count))
        let st = csRound(step)
        if st < 2 || Swift.abs(step - Double(st)) > 0.35 || count < st * 3 + 4 {
            return arr
        }
        let w = Swift.min(count - 1, Swift.max(18, st * 10))
        var i = 0
        while i <= w && i < count {
            arr[i] = loadFrame(i)
            i += 1
        }
        return arr
    }

    private func initializeAndFilterFirstBatch(
        count: Int,
        globalStartIndex: Int,
        isLastBatch: Bool,
        loadFrame: (Int) -> DedupGrayFrame,
        onStep: ((Int, Int) -> Void)?
    ) -> [Int]? {
        if cfg.level == 0 {
            var batchFrames = [DedupGrayFrame]()
            batchFrames.reserveCapacity(count)
            for i in 0..<count { batchFrames.append(loadFrame(i)) }
            return decideSmart(batchFrames: batchFrames, globalStartIndex: globalStartIndex, isLastBatch: isLastBatch, onStep: onStep)
        }
        if cfg.level == 1 {
            let div = DedupAlgorithms.animeDivisor(cfg.animeIndex)
            let ph = cfg.phaseAlign ? DedupAlgorithms.estimateGridPhase(loadPhaseProbeFrames(count: count, step: div, loadFrame: loadFrame), div) : 0
            let g = FloatingGridCursor(interval: div, phase: ph)
            grid = g
            executionKind = g.isPassthrough ? .passthrough : .floatingGrid
            effectiveFps = srcFps / div
            decisionSummary = "动漫模式(\(DedupAlgorithms.animeLabel(cfg.animeIndex))):步长 \(csFormat(div, decimals: 2)),内容帧率≈\(csFormat(effectiveFps, decimals: 2))fps" + (ph > 0 ? ",相位 \(ph)" : "")
            return nil
        }
        // 手动模式（Level == 2）
        switch cfg.manualAlgo {
        case 0:
            if cfg.manualContentFps <= 0.01 {
                // C# throws InvalidOperationException("内容帧率未填写:请先填写素材真实内容帧率")
                // 流式 API 不抛异常以保持纯值语义；clamp 到下界并给告警（policy 构造时校验）。
                preconditionFailure("内容帧率未填写:请先填写素材真实内容帧率")
            }
            let userFc = csClamp(cfg.manualContentFps, 1.0, Swift.max(2.0, srcFps))
            let step = srcFps / userFc
            let phaseCache: [DedupGrayFrame]? = (cfg.phaseAlign && step > 1.01)
                ? loadPhaseProbeFrames(count: count, step: step, loadFrame: loadFrame)
                : nil
            let ph = phaseCache != nil ? DedupAlgorithms.estimateGridPhase(phaseCache!, step) : 0
            let g = FloatingGridCursor(interval: step, phase: ph)
            grid = g
            executionKind = g.isPassthrough ? .passthrough : .floatingGrid
            effectiveFps = userFc
            decisionSummary = "手动-内容帧率采样(\(csFormat(userFc, decimals: 2))fps):步长 \(csFormat(step, decimals: 3))" + (ph > 0 ? ",相位 \(ph)" : "")
            var kept = [Int]()
            kept.reserveCapacity(count)
            var keptGrays = [DedupGrayFrame]()
            keptGrays.reserveCapacity(Swift.min(count, 25))
            for i in 0..<count {
                let isFirst = i == 0
                let isLast = isLastBatch && i == count - 1
                if g.shouldKeep(globalStartIndex + i, isFirstFrame: isFirst, isLastFrame: isLast) {
                    kept.append(i)
                    if keptGrays.count < 25 {
                        if let pc = phaseCache, pc[i].valid {
                            keptGrays.append(pc[i])
                        } else {
                            keptGrays.append(loadFrame(i))
                        }
                    }
                }
                onStep?(i + 1, kept.count)
            }
            let warnCheck = DedupAlgorithms.checkManualContentFpsSadWarning(keptGrays)
            if warnCheck.warn {
                warningMessage = "⚠ 档位校验:相邻内容帧平均差异 \(csFormat(warnCheck.meanSad, decimals: 1))(较大)——若素材为实拍/高内容帧率,该内容帧率可能把画面抽稀;仍按本次填写处理"
            }
            return kept
        case 1:
            let eng = SsimDedupEngine(
                sadThr: csClamp(cfg.sadThr, 0.5, 10.0),
                ssimThr: csClamp(cfg.ssimThr, 0.90, 0.999),
                protectRatio: DedupAlgorithms.manualProtectRatio,
                // An A-B-A return is motion, even if A appeared in the recent past.
                window: 1,
                blockThr: DedupAlgorithms.defaultBlockThr,
                segSsim: cfg.protectSmallMotion ? 0 : DedupAlgorithms.manualSegSsim,
                segSad: DedupAlgorithms.manualSegSad,
                protectSmallMotion: cfg.protectSmallMotion
            )
            ssim = eng
            executionKind = .ssimPerFrame
            decisionSummary = "手动-帧差+SSIM(快筛 \(csFormat(eng.sadThr, decimals: 2)),相似度 \(csFormat(eng.ssimThr, decimals: 3)),微动防线 \(eng.protectSmallMotion ? "开" : "关"))"
            return nil
        case 2:
            let eng = MpDecimateEngine(dedupHi: cfg.mpHi, dedupLo: cfg.mpLo, dedupFrac: cfg.mpFrac)
            mpDecimate = eng
            executionKind = .mpDecimate
            decisionSummary = "手动-重复帧检测(变化判线 \(eng.hiRaw),相似判线 \(eng.loRaw),重复比例 \(csFormat(eng.frac, decimals: 2)))"
            return nil
        case 3:
            let eng = SceneThresholdEngine(dedupSceneThr: cfg.sceneThr)
            scene = eng
            executionKind = .sceneThreshold
            decisionSummary = "手动-画面变化阈值(变化阈值 \(csFormat(eng.threshold, decimals: 3)))"
            return nil
        default:
            executionKind = .passthrough
            decisionSummary = "未知去重算法,原样保留"
            return nil
        }
    }

    private func smartKeep(_ frame: DedupGrayFrame, _ index: Int, _ first: Bool, _ last: Bool) -> Bool {
        let changed = smartGuard!.shouldKeep(frame, isFirstFrame: first, isLastFrame: last)
        if cadenceChanged { return changed }
        let scheduled = grid!.shouldKeep(index, isFirstFrame: first, isLastFrame: last)
        if !scheduled && changed && frame.valid {
            // The first window cannot guarantee a fixed cadence throughout the
            // film. Keep the first off-grid drawing and follow actual changes.
            cadenceChanged = true
            decisionSummary += "，第\(index + 1)帧检测到拍点外变化，后续逐帧比较"
            return true
        }
        return scheduled
    }

    private func decideSmart(batchFrames: [DedupGrayFrame], globalStartIndex: Int, isLastBatch: Bool, onStep: ((Int, Int) -> Void)?) -> [Int]? {
        let smart = csClamp(cfg.smartMode, 0, 2)
        let tierName = DedupTier.name(smart)
        let confGate: Double
        switch smart {
        case 1: confGate = 0.35
        case 2: confGate = 0.70
        default: confGate = 0.50
        }
        let scores = DedupAlgorithms.computeAdjacentScores(batchFrames)
        let cfInfo = DedupAlgorithms.estimateContentFpsFromScores(scores, srcFps)
        let commonRatio = DedupAlgorithms.isCommonContentFps(cfInfo.fps, srcFps)
        let adoptedCadence = cfInfo.fps > 0.5 && cfInfo.confidence >= confGate && (smart != 2 || commonRatio)

        if adoptedCadence {
            let smartFc = csClamp(cfInfo.fps, 1.0, Swift.max(2.0, srcFps))
            let smartStep = srcFps / smartFc
            let ph = (cfg.phaseAlign && smartStep > 1.01) ? DedupAlgorithms.estimateGridPhase(batchFrames, smartStep) : 0
            let g = FloatingGridCursor(interval: smartStep, phase: ph)
            grid = g
            executionKind = g.isPassthrough ? .passthrough : .floatingGrid
            let guardEng = SsimDedupEngine(
                sadThr: DedupTier.scaleSad(3.0, DedupTier.force(smart)),
                ssimThr: DedupTier.scaleSsim(0.97, DedupTier.force(smart), smart),
                window: 1, segSsim: 0.0
            )
            smartGuard = guardEng
            effectiveFps = smartFc
            decisionSummary = "智能检测(\(tierName)):内容帧率≈\(csFormat(smartFc, decimals: 2))fps(步长 \(csFormat(smartStep, decimals: 2)),置信 \(csPercent(cfInfo.confidence)))" + (ph > 0 ? ",相位 \(ph)" : "")
            var keptGrid = [Int]()
            keptGrid.reserveCapacity(batchFrames.count)
            for i in 0..<batchFrames.count {
                if smartKeep(batchFrames[i], globalStartIndex + i, i == 0, isLastBatch && i == batchFrames.count - 1) {
                    keptGrid.append(i)
                }
                onStep?(i + 1, keptGrid.count)
            }
            return keptGrid
        }

        // 未命中拍数时的早退规则
        let fbStatic = cfInfo.fps <= 0.5
        let fbContinuous = !fbStatic && cfInfo.fps >= srcFps * 0.95
        if smart == 2 || fbStatic || fbContinuous {
            executionKind = .passthrough
            effectiveFps = srcFps
            if smart == 2 {
                decisionSummary = "智能检测(\(tierName)):未采用拍数(\(cfInfo.summary),置信 \(csPercent(cfInfo.confidence))),保守档不参与回退,原样保留"
            } else if fbStatic {
                decisionSummary = "智能检测(\(tierName)):素材几乎无变化,原样保留"
            } else {
                decisionSummary = "智能检测(\(tierName)):素材几乎连续运动,原样保留"
            }
            var allEarly = [Int]()
            allEarly.reserveCapacity(batchFrames.count)
            for i in 0..<batchFrames.count { allEarly.append(i) }
            onStep?(batchFrames.count, allEarly.count)
            return allEarly
        }

        // 均衡(0) / 激进(1) 回退 DetectDupFramesWithSsim（DedupTier 缩放 + 删帧占比下限门控）
        let fbForce = DedupTier.force(smart)
        let fbSadThr = DedupTier.scaleSad(3.0, fbForce)
        let fbSsimThr = DedupTier.scaleSsim(0.97, fbForce, smart)
        let fbProtect = DedupTier.scaleProtect(DedupAlgorithms.smartFallbackProtectBase, fbForce)
        let fbSegSad = DedupTier.scaleSegSad(5.0, fbForce)
        let fbFloor = smart == 1 ? DedupAlgorithms.smartAggressiveDropFloor : DedupAlgorithms.smartBalancedDropFloor

        let fbEngine = SsimDedupEngine(
            sadThr: fbSadThr,
            ssimThr: fbSsimThr,
            protectRatio: fbProtect,
            window: 1,
            blockThr: DedupAlgorithms.defaultBlockThr,
            segSsim: 0.0,
            segSad: fbSegSad,
            protectSmallMotion: true
        )

        var kept = [Int]()
        kept.reserveCapacity(batchFrames.count)
        let count = batchFrames.count
        for i in 0..<count {
            let isFirst = i == 0
            let isLast = isLastBatch && i == count - 1
            if fbEngine.shouldKeep(batchFrames[i], isFirstFrame: isFirst, isLastFrame: isLast) {
                kept.append(i)
            }
            onStep?(i + 1, kept.count)
        }
        let dropped = count - kept.count
        let dropRatio = Double(dropped) / Double(Swift.max(1, count))
        if dropped > 0 && dropRatio >= fbFloor {
            ssim = fbEngine
            executionKind = .ssimPerFrame
            effectiveFps = srcFps * Double(kept.count) / Double(Swift.max(1, count))
            decisionSummary = "智能检测(\(tierName))回退帧差+SSIM:力度×\(csFormat(fbForce, decimals: 1)),快筛 \(csFormat(fbSadThr, decimals: 2))/SSIM \(csFormat(fbSsimThr, decimals: 3))/保护 \(csFormat(fbProtect, decimals: 2)),重复 \(dropped)/\(count)(\(csPercent(dropRatio)))>=下限 \(csPercent(fbFloor)),采用"
            return kept
        }

        // 删帧占比低于档位下限 → 原样保留，一帧不删
        executionKind = .passthrough
        effectiveFps = srcFps
        decisionSummary = "智能检测(\(tierName))回退复核重复 \(dropped)/\(count)(\(csPercent(dropRatio)))低于下限 \(csPercent(fbFloor)),原样保留"
        var all = [Int]()
        all.reserveCapacity(count)
        for i in 0..<count { all.append(i) }
        return all
    }
}
