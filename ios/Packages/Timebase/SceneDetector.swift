// Ported from ALH-Pro-Mobile v1.1.0 Services/SceneDetector.cs,
// plus StreamCut / probe / HistCorr / MeanAbsDiff / Median from VideoStream.cs and VideoService.cs.
import Foundation
import ALHPixel

/// 32x32 luminance grid + integer mean RGB probe (C# 32x32 thumbnail / scene sample).
public struct SceneProbe: Equatable {
    public var gray: [UInt8]
    public var meanR: Int
    public var meanG: Int
    public var meanB: Int

    public init(gray: [UInt8], meanR: Int, meanG: Int, meanB: Int) {
        self.gray = gray
        self.meanR = meanR
        self.meanG = meanG
        self.meanB = meanB
    }
}

public struct SceneEvaluation {
    public var isCut: Bool
    public var threshold: Double
    public var lumaDifference: Double
    public var motionMedian: Double
    public var histogramCorrelation: Double
    public var rgbDifference: Int

    public init(isCut: Bool, threshold: Double, lumaDifference: Double, motionMedian: Double, histogramCorrelation: Double, rgbDifference: Int) {
        self.isCut = isCut
        self.threshold = threshold
        self.lumaDifference = lumaDifference
        self.motionMedian = motionMedian
        self.histogramCorrelation = histogramCorrelation
        self.rgbDifference = rgbDifference
    }
}

public final class SceneDetector {
    public static let HistoryMaxSize = 30       // VideoStream.cs:149 (Count > 30 -> RemoveAt(0))
    public static let HistoryMinForMedian = 8   // VideoStream.cs:144 (history.Count >= 8)

    /// Default slider value `VideoJobModels.SceneCut = 40` (VideoJobModels.cs:126).
    public static let DefaultSceneCut = 40

    public private(set) var sceneCut: Int
    /// Slider / 100.0, matching C# `opt.SceneCut / 100.0` (VideoService.cs:884,923).
    public private(set) var threshold: Double
    public private(set) var history: [Double] = []
    public private(set) var lastEvaluation: SceneEvaluation?

    public init(sceneCut: Int = SceneDetector.DefaultSceneCut) {
        let s = min(100, max(0, sceneCut))
        self.sceneCut = s
        self.threshold = Double(s) / 100.0
    }

    public convenience init(threshold: Double) {
        self.init(sceneCut: Int((threshold * 100.0).rounded(.toNearestOrAwayFromZero)))
    }

    /// Maps UI slider 0..100 to C# threshold `sceneCut / 100.0`.
    public static func ThresholdForSceneCut(_ sceneCut: Double) -> Double {
        sceneCut / 100.0
    }

    /// C# `SceneDetector.IsCut` clamps threshold to [0.2, 0.8] (SceneDetector.cs:12).
    public static func ClampedThreshold(_ threshold: Double) -> Double {
        if threshold < 0.2 { return 0.2 }
        if threshold > 0.8 { return 0.8 }
        return threshold
    }

    public func SetSceneThreshold(_ slider: Int) {
        let s = min(100, max(0, slider))
        sceneCut = s
        threshold = Double(s) / 100.0
    }

    public func setSceneThreshold(slider: Int) { SetSceneThreshold(slider) }

    public func ResetHistory() {
        history.removeAll(keepingCapacity: true)
    }

    /// Exact `SceneDetector.IsCut` (SceneDetector.cs:10-15).
    public static func IsCut(_ threshold: Double, _ lumaDifference: Double, _ motionMedian: Double,
                             _ histogramCorrelation: Double, _ rgbDifference: Int) -> Bool {
        let limit = ClampedThreshold(threshold)
        return (lumaDifference >= max(limit, 1.8 * motionMedian) && histogramCorrelation < 0.6)
            || Double(rgbDifference) >= 375.0 * limit
    }

    public static func IsCut(threshold: Double, lumaDifference: Double, motionMedian: Double,
                             histogramCorrelation: Double, rgbDifference: Int) -> Bool {
        IsCut(threshold, lumaDifference, motionMedian, histogramCorrelation, rgbDifference)
    }

    /// Evaluates two probes with stateful history and updates history when `record` is true.
    @discardableResult
    public func IsCut(_ a: SceneProbe, _ b: SceneProbe, record: Bool = true) -> Bool {
        makeEvaluation(a, b, threshold: threshold, record: record).isCut
    }

    public func IsCut(left: SceneProbe, right: SceneProbe, record: Bool = true) -> Bool {
        makeEvaluation(left, right, threshold: threshold, record: record).isCut
    }

    public func IsCut(_ left: PixelFrame, _ right: PixelFrame, record: Bool = true) -> Bool {
        let a = Self.Probe(left)
        let b = Self.Probe(right)
        return makeEvaluation(a, b, threshold: threshold, record: record).isCut
    }

    public func Evaluate(_ a: SceneProbe, _ b: SceneProbe, threshold: Double? = nil, record: Bool = true) -> SceneEvaluation {
        makeEvaluation(a, b, threshold: threshold ?? self.threshold, record: record)
    }

    /// Returns cut flag and metrics while updating the internal history in one place.
    private func makeEvaluation(_ a: SceneProbe, _ b: SceneProbe, threshold: Double, record: Bool) -> SceneEvaluation {
        let delta = Self.MeanAbsDiff(a.gray, b.gray) / 255.0
        let motionMedian = history.count >= Self.HistoryMinForMedian ? Self.MedianAverage(history) : 0.0
        let corr = Self.HistCorr(a.gray, b.gray)
        let rgbDiff = abs(a.meanR - b.meanR) + abs(a.meanG - b.meanG) + abs(a.meanB - b.meanB)
        let cut = SceneDetector.IsCut(threshold, delta, motionMedian, corr, rgbDiff)
        if record {
            history.append(delta)
            if history.count > Self.HistoryMaxSize { history.removeFirst() }
        }
        let eval = SceneEvaluation(isCut: cut, threshold: threshold, lumaDifference: delta,
                                   motionMedian: motionMedian, histogramCorrelation: corr, rgbDifference: rgbDiff)
        lastEvaluation = eval
        return eval
    }

    /// Exact stateless `StreamCut` formula (VideoStream.cs:136-152). Note `Evaluate` above returns
    /// the detailed evaluation; this returns just the Bool.
    public static func StreamCut(_ a: SceneProbe, _ b: SceneProbe, _ threshold: Double,
                                 history: inout [Double], record: Bool = true) -> Bool {
        let delta = MeanAbsDiff(a.gray, b.gray) / 255.0
        let motionMedian = history.count >= HistoryMinForMedian ? MedianAverage(history) : 0.0
        let cut = IsCut(threshold, delta, motionMedian, HistCorr(a.gray, b.gray),
                        abs(a.meanR - b.meanR) + abs(a.meanG - b.meanG) + abs(a.meanB - b.meanB))
        if record {
            history.append(delta)
            if history.count > HistoryMaxSize { history.removeFirst() }
        }
        return cut
    }

    /// Exact `ProbeBitmap` / scene-center sampling (VideoBuffer.cs:141-184 and VideoService.cs:1568-1583):
    /// 32x32 cells centered at ((2i+1)*W/64, (2j+1)*H/64), gray = (77R+150G+29B)>>8, integer mean R/G/B.
    public static func Probe(_ frame: PixelFrame) -> SceneProbe {
        let w = frame.width, h = frame.height
        guard w > 0, h > 0, frame.pixels.count >= w * h * 4 else {
            return SceneProbe(gray: [UInt8](repeating: 0, count: 1024), meanR: 0, meanG: 0, meanB: 0)
        }
        var gray = [UInt8](repeating: 0, count: 1024)
        var rSum = 0, gSum = 0, bSum = 0
        for j in 0..<32 {
            let y = min(h - 1, (2 * j + 1) * h / 64)
            for i in 0..<32 {
                let x = min(w - 1, (2 * i + 1) * w / 64)
                let p = (y * w + x) * 4
                let r = Int(frame.pixels[p]), g = Int(frame.pixels[p + 1]), b = Int(frame.pixels[p + 2])
                rSum += r; gSum += g; bSum += b
                gray[j * 32 + i] = UInt8((77 * r + 150 * g + 29 * b) >> 8)
            }
        }
        let n = gray.count
        return SceneProbe(gray: gray, meanR: rSum / n, meanG: gSum / n, meanB: bSum / n)
    }

    /// 32-bin histogram Pearson correlation (`gray >> 3`), 1.0 on degenerate/mismatched inputs.
    /// VideoService.cs:1598-1636 (C# uses 32 bins: stackalloc int[32], a[i] >> 3).
    public static func HistCorr(_ a: [UInt8], _ b: [UInt8]) -> Double {
        if a.count != b.count || a.isEmpty { return 1.0 }
        var ha = [Double](repeating: 0, count: 32)
        var hb = [Double](repeating: 0, count: 32)
        for i in 0..<a.count {
            ha[Int(a[i] >> 3)] += 1
            hb[Int(b[i] >> 3)] += 1
        }
        let meanA = ha.reduce(0, +) / 32.0
        let meanB = hb.reduce(0, +) / 32.0
        var num = 0.0, da = 0.0, db = 0.0
        for k in 0..<32 {
            let va = ha[k] - meanA, vb = hb[k] - meanB
            num += va * vb
            da += va * va
            db += vb * vb
        }
        if da <= 0.0 || db <= 0.0 { return 1.0 }
        return num / (da * db).squareRoot()
    }

    public static func MeanAbsDiff(_ a: [UInt8], _ b: [UInt8]) -> Double {
        if a.count != b.count { return Double.greatestFiniteMagnitude }
        var sum = 0
        for i in 0..<a.count { sum += abs(Int(a[i]) - Int(b[i])) }
        if a.isEmpty { return 0.0 }
        return Double(sum) / Double(a.count)
    }

    /// VideoService.cs:1585-1596 (average of two middle values for even counts).
    public static func MedianAverage(_ values: [Double]) -> Double {
        if values.isEmpty { return 0.0 }
        let s = values.sorted()
        let mid = s.count / 2
        if (s.count & 1) == 0 {
            return (s[mid - 1] + s[mid]) * 0.5
        }
        return s[mid]
    }
}
