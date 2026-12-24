// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation

public struct VideoEncodeSpec: Sendable {
    public var width: Int
    public var height: Int
    public var sourceFps: Double
    public var outputFrameRate: Double?
    public var exportQuality: Int
    public var interpFactor: Int
    public var sourceBitrateBps: Double
    public var keepAudio: Bool
    public var useHevc: Bool

    public init(
        width: Int,
        height: Int,
        sourceFps: Double,
        outputFrameRate: Double? = nil,
        exportQuality: Int = 2,
        interpFactor: Int = 1,
        sourceBitrateBps: Double,
        keepAudio: Bool = true,
        useHevc: Bool = false
    ) {
        self.width = width
        self.height = height
        self.sourceFps = sourceFps
        self.outputFrameRate = outputFrameRate
        self.exportQuality = exportQuality
        self.interpFactor = interpFactor
        self.sourceBitrateBps = sourceBitrateBps
        self.keepAudio = keepAudio
        self.useHevc = useHevc
    }
}

/// 与上游 `VideoExportQuality`（VideoUpscalePolicy.cs）一致的码率与名义帧率策略。
public enum VideoEncodePolicy {
    public static let qualityFactors: [Double] = [0.04, 0.07, 0.14, 0.24]
    public static let minBitratesBps: [Int] = [1_000_000, 2_000_000, 3_000_000, 4_000_000]
    /// 插帧高/极高画质对原片码率附加系数的系数增量：High(q=2) 为 0.20，Ultra(q=3) 为 0.35。
    public static let interpolationIncrementHigh: Double = 0.20
    public static let interpolationIncrementUltra: Double = 0.35

    public static func clampQuality(_ quality: Int) -> Int {
        min(3, max(0, quality))
    }

    public static func qualityName(_ quality: Int) -> String {
        switch clampQuality(quality) {
        case 0: return "低"
        case 1: return "中"
        case 2: return "高"
        default: return "极高"
        }
    }

    public static func bitrateFactor(quality: Int) -> Double {
        qualityFactors[clampQuality(quality)]
    }

    /// C# `VideoExportQuality.TargetBitrate`：`(px * max(1, fps) * factor)` 截断为 int 后夹在 `[min, Int32.max]`。
    public static func targetBitrateBps(width: Int, height: Int, fps: Double, exportQuality: Int) -> Int {
        let q = clampQuality(exportQuality)
        let fpsInt = max(1, Int((fps.isFinite && fps > 0 ? fps : 30).rounded()))
        let px = Double(max(0, width)) * Double(max(0, height))
        let raw = px * Double(fpsInt) * qualityFactors[q]
        let minBps = Double(minBitratesBps[q])
        let clamped = min(Double(Int32.max), max(minBps, raw))
        return Int(clamped)
    }

    /// C# `VideoExportQuality.InterpolationFloor`：
    /// `sourceBits <= 0 || q < 2` 时为 0；否则 `round(sourceBits * (1 + inc * (max(1, factor) - 1)))`。
    public static func interpolationFloorBps(sourceBitrate: Double, interpFactor: Int, exportQuality: Int) -> Int {
        let q = clampQuality(exportQuality)
        guard sourceBitrate > 0, sourceBitrate.isFinite, q >= 2 else { return 0 }
        let inc = q == 3 ? interpolationIncrementUltra : interpolationIncrementHigh
        let value = sourceBitrate * (1.0 + inc * Double(max(1, interpFactor) - 1))
        guard value.isFinite, value > 0 else { return 0 }
        return Int(min(Double(Int32.max), value.rounded(.toNearestOrEven)))
    }

    public static func bitrateBps(sourceBitrate: Double, width: Int, height: Int, fps: Double, exportQuality: Int, interpFactor: Int) -> Int {
        let target = targetBitrateBps(width: width, height: height, fps: fps, exportQuality: exportQuality)
        let floor = interpolationFloorBps(sourceBitrate: sourceBitrate, interpFactor: interpFactor, exportQuality: exportQuality)
        return max(target, floor)
    }

    /// C# `outFps`：补帧时 `round(srcFps * factor)`，超分/普通为 `round(srcFps)`（factor=1），下限 1。
    public static func nominalFps(sourceFps: Double, factor: Int) -> Double {
        let src = (sourceFps.isFinite && sourceFps > 0) ? sourceFps : 1.0
        let n = max(1, Int((src * Double(max(1, factor))).rounded(.toNearestOrEven)))
        return Double(n)
    }
}

/// 与上游 `AudioPolicy.cs` / `AudioExport.cs` 对齐的音频常量与纯函数。
public enum VideoAudioPolicy {
    /// AAC 支持采样率白名单（C# `AudioPolicy.Rates`，末项精确为 7350）。
    public static let sampleRateWhitelist: [Int] = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]

    public static let preserveErrorPrefix = "无法保留原片声音，请先将音频转为 AAC 再试"
    public static let preserveErrorPrefixWithPeriod = "无法保留原片声音，请先将音频转为 AAC 再试。"

    public static func isWhitelistedRate(_ rate: Int) -> Bool {
        sampleRateWhitelist.contains(rate)
    }

    /// 源采样率在白名单内则原样保留（与 C# `AacConfig` 一致）；不在白名单时映射到最接近的白名单采样率（平局取较低值），
    /// 以便非标准采样率经重采样后仍能得到合法的 AAC 流。
    public static func targetSampleRate(for rate: Int) -> Int {
        if sampleRateWhitelist.contains(rate) { return rate }
        var best = sampleRateWhitelist[0]
        var bestDiff = abs(best - rate)
        for candidate in sampleRateWhitelist.dropFirst() {
            let d = abs(candidate - rate)
            if d < bestDiff || (d == bestDiff && candidate < best) {
                best = candidate
                bestDiff = d
            }
        }
        return best
    }

    /// C# `AudioExport` 转码 AAC 码率：`min(target * 96000, rate * target * 3)`。
    public static func aacBitrate(sampleRate: Int, targetChannels: Int) -> Int {
        min(targetChannels * 96_000, sampleRate * targetChannels * 3)
    }

    /// C# `AudioPolicy.EndsInsidePacket`。
    public static func endsInsidePacket(previous: Int64, last: Int64, end: Int64) -> Bool {
        previous >= 0 && last > previous && (last - previous) <= 150_000 && end > last && (end - last) < (last - previous) && (end - last) >= 250
    }

    /// C# `AudioPolicy.Downmix` 逐样本精确移植（输入输出均为 `channels`/`target` 声道交错的 Int16 PCM）。
    /// - `target == 1`：全部声道整数和除以声道数（向零截断）。
    /// - `target == 2`：前两个声道为左右主声道；额外声道权重 0.707；当声道数 >= 6 时索引 3 为 LFE 直接丢弃；
    ///   中置声道（c==2 且 channels != 4）同时进左右声道并累加权重，偶数声道进 L 并累加权重，奇数声道仅进 R 不累加权重。
    public static func downmix(pcm: [Int16], frames: Int, channels: Int, target: Int) -> [Int16] {
        guard frames > 0, channels > 0, target > 0 else { return [] }
        guard pcm.count >= frames * channels else { return [] }
        if channels == target {
            return Array(pcm.prefix(frames * channels))
        }
        var out = [Int16](repeating: 0, count: frames * target)
        if target == 1 {
            for i in 0..<frames {
                var sum = 0
                let base = i * channels
                for c in 0..<channels { sum += Int(pcm[base + c]) }
                out[i] = Int16(sum / channels)
            }
            return out
        }
        let tCh = target >= 2 ? 2 : target
        for i in 0..<frames {
            let at = i * channels
            var l = Double(pcm[at])
            var r = Double(tCh >= 2 ? pcm[at + 1] : pcm[at])
            var weight = 1.0
            if channels > 2 {
                for c in 2..<channels {
                    if channels >= 6 && c == 3 { continue } // LFE 丢弃
                    let sample = Double(pcm[at + c]) * 0.707
                    if c == 2 && channels != 4 {
                        l += sample; r += sample; weight += 0.707
                    } else if (c & 1) == 0 {
                        l += sample; weight += 0.707
                    } else {
                        r += sample
                    }
                }
            }
            let lv = min(32767.0, max(-32768.0, l / weight)).rounded(.towardZero)
            let rv = min(32767.0, max(-32768.0, r / weight)).rounded(.towardZero)
            out[i * target] = Int16(lv)
            if target >= 2 { out[i * target + 1] = Int16(rv) }
        }
        return out
    }
}
