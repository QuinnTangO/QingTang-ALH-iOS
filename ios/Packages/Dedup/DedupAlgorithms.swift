import Foundation

// MARK: - ContentFpsConfidence

/// 内容帧率(拍数)估计的置信度打分（1:1 移植 `ContentFpsConfidence`）。
public enum ContentFpsConfidence {
    public static let continuousMotionMeanGap = 1.2
    public static let nearToleranceRatio = 0.20

    public struct Score: Equatable, Sendable {
        public var contentFps: Double
        public var period: Int
        public var confidence: Double
        public var meanGap: Double
        public var medianGap: Double
        public var madRelative: Double
        public var nearCount: Int
        public var usedGaps: Int
        public var totalGaps: Int
        public var continuous: Bool

        public init(
            contentFps: Double,
            period: Int,
            confidence: Double,
            meanGap: Double,
            medianGap: Double,
            madRelative: Double,
            nearCount: Int,
            usedGaps: Int,
            totalGaps: Int,
            continuous: Bool
        ) {
            self.contentFps = contentFps
            self.period = period
            self.confidence = confidence
            self.meanGap = meanGap
            self.medianGap = medianGap
            self.madRelative = madRelative
            self.nearCount = nearCount
            self.usedGaps = usedGaps
            self.totalGaps = totalGaps
            self.continuous = continuous
        }
    }

    public static func compute(gaps: [Double]?, inFps: Double) -> Score {
        let total = gaps?.count ?? 0
        guard total >= 3, let gaps = gaps else {
            return Score(
                contentFps: inFps, period: 1, confidence: 0.25,
                meanGap: 0.0, medianGap: 0.0, madRelative: 1.0,
                nearCount: 0, usedGaps: 0, totalGaps: total, continuous: true
            )
        }
        let sorted = gaps.sorted()
        let med = median(sorted)
        var trimmed = sorted.filter { $0 >= med * 0.5 && $0 <= med * 2.0 }
        if trimmed.count < 3 { trimmed = sorted }
        let meanGap = trimmed.reduce(0.0, +) / Double(trimmed.count)
        if meanGap < continuousMotionMeanGap {
            return Score(
                contentFps: inFps, period: 1, confidence: 0.25,
                meanGap: meanGap, medianGap: med, madRelative: 1.0,
                nearCount: 0, usedGaps: trimmed.count, totalGaps: total, continuous: true
            )
        }
        let fc = csClamp(inFps / meanGap, 0.5, inFps)
        let period = csRound(meanGap)
        let nearTol = Swift.max(1.0, nearToleranceRatio * med)
        let near = trimmed.filter { Swift.abs($0 - med) <= nearTol }.count
        let mad = median(trimmed.map { Swift.abs($0 - med) })
        let madRel = med > 0.0 ? mad / med : 1.0
        let stability = Swift.max(0.0, 1.0 - madRel)
        let coverage = (Double(trimmed.count) / Double(Swift.max(1, total))).squareRoot()
        let conf = csClamp(Double(near) / Double(Swift.max(1, trimmed.count)) * stability * coverage, 0.0, 1.0)
        return Score(
            contentFps: fc, period: period, confidence: conf,
            meanGap: meanGap, medianGap: med, madRelative: madRel,
            nearCount: near, usedGaps: trimmed.count, totalGaps: total, continuous: false
        )
    }

    /// 上中位数（偶数个取 count/2，与电脑免费版同约定）。
    public static func median(_ values: [Double]?) -> Double {
        guard let values = values, !values.isEmpty else { return 0.0 }
        let s = values.sorted()
        return s[s.count / 2]
    }
}

// MARK: - DedupTier

/// 智能检测三档力度缩放（0=均衡(1.0)、1=激进(1.5)、2=保守(0.7)）。
public enum DedupTier {
    public static let aggressiveForce = 1.5
    public static let balancedForce = 1.0
    public static let conservativeForce = 0.7

    public static func force(_ smartMode: Int) -> Double {
        switch smartMode {
        case 1: return aggressiveForce
        case 2: return conservativeForce
        default: return balancedForce
        }
    }

    public static func name(_ smartMode: Int) -> String {
        switch smartMode {
        case 1: return "激进"
        case 2: return "保守"
        default: return "均衡"
        }
    }

    public static func scaleSad(_ sadThr: Double, _ force: Double) -> Double {
        csClamp(sadThr * force, 1.0, 7.0)
    }

    public static func scaleSsim(_ ssimThr: Double, _ force: Double, _ smartMode: Int) -> Double {
        Swift.max(1.0 - (1.0 - ssimThr) * force, smartMode == 1 ? 0.985 : (smartMode == 2 ? 0.995 : 0.99))
    }

    public static func scaleProtect(_ protectRatio: Double, _ force: Double) -> Double {
        csClamp(protectRatio * force, 0.05, 0.60)
    }

    public static func scaleSegSad(_ segSad: Double, _ force: Double) -> Double {
        csClamp(segSad * force, 2.0, 8.0)
    }
}

// MARK: - DedupAlgorithms

/// 电脑免费版去重算法纯托管原语（1:1 移植 `DedupCore.cs` 的 `DedupAlgorithms` 及 VideoService 直方图/切点辅助）。
public enum DedupAlgorithms {
    public static let defaultScale = 16
    public static let defaultWindow = 6
    public static let defaultBlockThr = 4.0
    public static let manualProtectRatio = 0.10
    public static let manualSegSsim = 0.92
    public static let manualSegSad = 5.0
    public static let smartFallbackProtectBase = 0.30
    public static let smartBalancedDropFloor = 0.10
    public static let smartAggressiveDropFloor = 0.05
    public static let manualContentFpsWarnSad = 3.5
    public static let sceneFreezeKeepWarnRatio = 0.20

    public static let animeDivisors: [Double] = [2.0, 3.0, 2.5, 1.6, 4.0]
    public static let animeLabels: [String] = [
        "去除一拍二", "去除一拍三", "去除一拍二与一拍三", "半拍二", "去除一拍四",
    ]

    public static func grayStep(width: Int, height: Int) -> Int {
        csClamp((Swift.max(width, height) + 119) / 120, 1, defaultScale)
    }

    public static func animeDivisor(_ animeIndex: Int) -> Double {
        switch animeIndex {
        case 1: return 3.0
        case 2: return 2.5
        case 3: return 1.6
        case 4: return 4.0
        default: return 2.0
        }
    }

    public static func animeLabel(_ animeIndex: Int) -> String {
        switch animeIndex {
        case 1: return "去除一拍三"
        case 2: return "去除一拍二与一拍三"
        case 3: return "半拍二"
        case 4: return "去除一拍四"
        default: return "去除一拍二"
        }
    }

    /// 1:1 对齐 `IsCommonContentFps`：{8,10,12,15,20,24,30,60} + inFps/(1..6)，容差 ±8%。
    public static func isCommonContentFps(_ fps: Double, _ inFps: Double) -> Bool {
        if fps <= 0.0 { return false }
        let common = [8.0, 10.0, 12.0, 15.0, 20.0, 24.0, 30.0, 60.0]
        for c in common where Swift.abs(fps - c) <= c * 0.08 {
            return true
        }
        if inFps > 0.0 {
            for n in 1...6 {
                let c = inFps / Double(n)
                if Swift.abs(fps - c) <= c * 0.08 { return true }
            }
        }
        return false
    }

    /// 1:1 对齐 `MeanAbsDiff`。
    public static func meanAbsDiff(_ a: [UInt8], _ b: [UInt8]) -> Double {
        if a.isEmpty || a.count != b.count { return Double.greatestFiniteMagnitude }
        var sum: Int64 = 0
        for i in 0..<a.count {
            sum += Int64(Swift.abs(Int(a[i]) - Int(b[i])))
        }
        return Double(sum) / Double(a.count)
    }

    /// 相邻帧归一化平均绝对亮度差（MAFD ∈ [0,1]）。
    public static func normalizedMafd(_ a: DedupGrayFrame, _ b: DedupGrayFrame) -> Double {
        if !a.valid || !b.valid || a.width != b.width || a.height != b.height {
            return 1.0
        }
        return csClamp(meanAbsDiff(a.data, b.data) / 255.0, 0.0, 1.0)
    }

    /// 1:1 对齐 `BlockSsim`（16×16 块，C1=6.5025, C2=58.5225，总体方差，逐块平均）。
    public static func blockSsim(_ a: [UInt8], _ b: [UInt8], w: Int, h: Int) -> Double {
        if w <= 0 || h <= 0 || a.count != w * h || b.count != w * h {
            return 0.0
        }
        let c1 = (0.01 * 255.0) * (0.01 * 255.0)
        let c2 = (0.03 * 255.0) * (0.03 * 255.0)
        let bs = 16
        var total = 0.0
        var blocks = 0
        var by = 0
        while by < h {
            var bx = 0
            while bx < w {
                let bwe = Swift.min(w, bx + bs)
                let bhe = Swift.min(h, by + bs)
                var sumA: Int64 = 0, sumB: Int64 = 0, sumAA: Int64 = 0, sumBB: Int64 = 0, sumAB: Int64 = 0
                var n = 0
                for y in by..<bhe {
                    let row = y * w
                    for x in bx..<bwe {
                        let va = Int64(a[row + x])
                        let vb = Int64(b[row + x])
                        sumA += va
                        sumB += vb
                        sumAA += va * va
                        sumBB += vb * vb
                        sumAB += va * vb
                        n += 1
                    }
                }
                if n != 0 {
                    let dn = Double(n)
                    let mA = Double(sumA) / dn
                    let mB = Double(sumB) / dn
                    let vA = Double(sumAA) / dn - mA * mA
                    let vB = Double(sumBB) / dn - mB * mB
                    let cov = Double(sumAB) / dn - mA * mB
                    let ssim = (2.0 * mA * mB + c1) * (2.0 * cov + c2) / ((mA * mA + mB * mB + c1) * (vA + vB + c2))
                    total += ssim
                    blocks += 1
                }
                bx += bs
            }
            by += bs
        }
        return blocks > 0 ? total / Double(blocks) : 0.0
    }

    /// 1:1 对齐 `FrameMotionStats`（固定 4×4 宏观分块，blockThr 默认 4；每块均值截断为整数累加）。
    public static func frameMotionStats(
        a: [UInt8], b: [UInt8], width w: Int, height h: Int,
        blockThr: Double = defaultBlockThr
    ) -> (changedRatio: Double, avgDiff: Double, maxDiff: Double) {
        if w <= 0 || h <= 0 || a.count != w * h || b.count != w * h {
            return (1.0, 255.0, 255.0)
        }
        let blocksX = 4, blocksY = 4
        let bw = Swift.max(1, w / blocksX)
        let bh = Swift.max(1, h / blocksY)
        var changed = 0
        let total = blocksX * blocksY
        var sum: Int64 = 0
        var maxD = 0.0
        for by in 0..<blocksY {
            for bx in 0..<blocksX {
                var s: Int64 = 0
                var cnt = 0
                let x0 = bx * bw, x1 = Swift.min(w, (bx + 1) * bw)
                let y0 = by * bh, y1 = Swift.min(h, (by + 1) * bh)
                for y in y0..<y1 {
                    let row = y * w
                    for x in x0..<x1 {
                        s += Int64(Swift.abs(Int(a[row + x]) - Int(b[row + x])))
                        cnt += 1
                    }
                }
                let d = cnt > 0 ? Double(s) / Double(cnt) : 0.0
                sum += Int64(d)
                if d > maxD { maxD = d }
                if d > blockThr { changed += 1 }
            }
        }
        return (Double(changed) / Double(total), Double(sum) / Double(total), maxD)
    }

    public static func frameMotionStats(_ a: DedupGrayFrame, _ b: DedupGrayFrame, blockThr: Double = defaultBlockThr) -> FrameMotionStats {
        let r = frameMotionStats(a: a.data, b: b.data, width: a.width, height: a.height, blockThr: blockThr)
        return FrameMotionStats(changedRatio: r.changedRatio, avgDiff: r.avgDiff, maxDiff: r.maxDiff)
    }

    /// 逐帧连续计算相邻变化分（不跳帧），与 scdet 语义对齐。
    public static func computeAdjacentScores(_ frames: [DedupGrayFrame]) -> [Double] {
        if frames.count < 2 { return [] }
        var scores = [Double]()
        scores.reserveCapacity(frames.count - 1)
        for i in 1..<frames.count {
            scores.append(normalizedMafd(frames[i - 1], frames[i]))
        }
        return scores
    }

    /// 按 0.02 → 0.01 → 0.005 自适应提取变化事件，事件数 < 4 判几乎静止(Fps=0, Conf=0.3)，否则交 ContentFpsConfidence。
    public static func estimateContentFpsFromScores(_ scores: [Double], _ inFps: Double) -> ContentFpsEstimate {
        if scores.count < 4 {
            return ContentFpsEstimate(fps: 0.0, period: 0, confidence: 0.0, meanGap: 0.0, medianGap: 0.0, continuous: false, summary: "帧数过少,无法估计内容帧率")
        }
        var events = [Int]()
        let thresholds = [0.02, 0.01, 0.005]
        for thr in thresholds {
            events.removeAll(keepingCapacity: true)
            for i in 0..<scores.count where scores[i] > thr {
                events.append(i)
            }
            if events.count >= 4 { break }
        }
        if events.count < 4 {
            return ContentFpsEstimate(fps: 0.0, period: 0, confidence: 0.3, meanGap: 0.0, medianGap: 0.0, continuous: false, summary: "素材几乎无变化(整段接近静止)")
        }
        var gaps = [Double]()
        gaps.reserveCapacity(events.count - 1)
        for j in 1..<events.count {
            gaps.append(Double(events[j] - events[j - 1]))
        }
        let sc = ContentFpsConfidence.compute(gaps: gaps, inFps: inFps)
        if sc.continuous {
            return ContentFpsEstimate(fps: inFps, period: 1, confidence: 0.25, meanGap: sc.meanGap, medianGap: sc.medianGap, continuous: true, summary: "素材几乎连续运动(无保持帧,内容帧率≈输入帧率)")
        }
        let confTxt = sc.confidence >= 0.7 ? "高" : (sc.confidence >= 0.45 ? "中" : "低")
        return ContentFpsEstimate(
            fps: sc.contentFps, period: sc.period, confidence: sc.confidence,
            meanGap: sc.meanGap, medianGap: sc.medianGap, continuous: false,
            summary: "内容节奏≈\(csFormat(sc.contentFps, decimals: 2)) fps(间隔≈\(csFormat(sc.meanGap, decimals: 2)) 帧,中位 \(csFormat(sc.medianGap, decimals: 2)) 帧,置信度\(confTxt))"
        )
    }

    /// 1:1 对齐 `EstimateGridPhase`（高置信三关众数相位对齐）。
    public static func estimateGridPhase(_ frames: [DedupGrayFrame], _ step: Double) -> Int {
        let st = csRound(step)
        if st < 2 || Swift.abs(step - Double(st)) > 0.35 { return 0 }
        let len = frames.count
        if len < st * 3 + 4 { return 0 }
        let w = Swift.min(len - 1, Swift.max(18, st * 10))
        var sads = [Double](repeating: 0, count: w)
        for i in 1...w {
            sads[i - 1] = (frames[i - 1].valid && frames[i].valid && frames[i - 1].data.count == frames[i].data.count)
                ? meanAbsDiff(frames[i - 1].data, frames[i].data)
                : 0.0
        }
        let sorted = sads.sorted()
        let med = sorted[(sorted.count - 1) / 2]
        let thrEv = Swift.max(1.4, med * 1.5)
        var evs = [Int]()
        for i in 0..<w where sads[i] > thrEv {
            // Difference i compares pictures i and i+1. The new drawing starts at i+1.
            evs.append(i + 1)
        }
        if evs.count < 3 { return 0 }
        var gaps = [Double]()
        for j in 1..<evs.count {
            gaps.append(Double(evs[j] - evs[j - 1]))
        }
        gaps.sort()
        let gmed = gaps[gaps.count / 2]
        if Swift.abs(gmed - step) > 1.0 { return 0 }
        var counts = [Int](repeating: 0, count: st)
        for ev in evs {
            counts[((ev % st) + st) % st] += 1
        }
        var best = 0, bestCnt = 0
        for p in 0..<st where counts[p] > bestCnt {
            bestCnt = counts[p]
            best = p
        }
        if Double(bestCnt) / Double(evs.count) < 0.6 { return 0 }
        return best
    }

    /// 手动-内容帧率采样档位校验：取前 24 对相邻保留帧算 scale=16 灰度 SAD 均值（>3.5 告警）。
    public static func checkManualContentFpsSadWarning(_ keptGrays: [DedupGrayFrame]) -> (warn: Bool, meanSad: Double) {
        if keptGrays.count < 4 { return (false, 0.0) }
        var pairN = 0
        var sum = 0.0
        var i = 1
        while i < keptGrays.count && pairN < 24 {
            let a = keptGrays[i - 1], b = keptGrays[i]
            if a.valid && b.valid && a.data.count == b.data.count {
                sum += meanAbsDiff(a.data, b.data)
                pairN += 1
            }
            i += 1
        }
        if pairN < 3 { return (false, 0.0) }
        let meanSad = sum / Double(pairN)
        return (meanSad > manualContentFpsWarnSad, meanSad)
    }

    // MARK: Scene cut detection (SceneDetector.cs + VideoService.HistCorr + VideoStream.StreamCut)

    /// 1:1 `SceneDetector.IsCut`：threshold 夹到 [0.2, 0.8]。
    public static func sceneDetectorIsCut(threshold: Double, lumaDifference: Double, motionMedian: Double, histogramCorrelation: Double, rgbDifference: Int) -> Bool {
        let limit = csClamp(threshold, 0.2, 0.8)
        return (lumaDifference >= Swift.max(limit, 1.8 * motionMedian) && histogramCorrelation < 0.6)
            || Double(rgbDifference) >= 375.0 * limit
    }

    /// 1:1 `VideoService.HistCorr`（32 桶灰度直方图 Pearson 相关系数）。
    public static func histCorr(_ a: [UInt8], _ b: [UInt8]) -> Double {
        if a.count != b.count || a.isEmpty { return 1.0 }
        var span = [Int](repeating: 0, count: 32)
        var span2 = [Int](repeating: 0, count: 32)
        for i in 0..<a.count {
            span[Int(a[i]) >> 3] += 1
            span2[Int(b[i]) >> 3] += 1
        }
        var mean1 = 0.0, mean2 = 0.0
        for j in 0..<32 {
            mean1 += Double(span[j])
            mean2 += Double(span2[j])
        }
        mean1 /= 32.0
        mean2 /= 32.0
        var num = 0.0, var1 = 0.0, var2 = 0.0
        for k in 0..<32 {
            let d1 = Double(span[k]) - mean1
            let d2 = Double(span2[k]) - mean2
            num += d1 * d2
            var1 += d1 * d1
            var2 += d2 * d2
        }
        if var1 <= 0.0 || var2 <= 0.0 { return 1.0 }
        return num / (var1 * var2).squareRoot()
    }
}
