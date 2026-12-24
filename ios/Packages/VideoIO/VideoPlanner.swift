// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation

public struct VideoSizePlan: Sendable {
    public var width: Int
    public var height: Int
    public var needsApproval: Bool
    public var approvalReason: String
    public var logLines: [String]
    public var sourceBitrateBps: Double
    public var targetBitrateBps: Int
    public var nominalFps: Double

    public init(
        width: Int,
        height: Int,
        needsApproval: Bool,
        approvalReason: String,
        logLines: [String],
        sourceBitrateBps: Double,
        targetBitrateBps: Int,
        nominalFps: Double
    ) {
        self.width = width
        self.height = height
        self.needsApproval = needsApproval
        self.approvalReason = approvalReason
        self.logLines = logLines
        self.sourceBitrateBps = sourceBitrateBps
        self.targetBitrateBps = targetBitrateBps
        self.nominalFps = nominalFps
    }
}

/// 对应上游 `VideoUpscalePolicy`（MaxInputSide=4096、64 MiB 画布预算回退、16 像素长边步进收缩、审批文案与日志）。
public enum VideoPlanner {
    public static let maxInputSide: Int = 4096
    /// 输出编码尺寸长边上限（对应手机硬编常见的 4096 上限）。
    public static let maxOutputSide: Int = 4096
    /// C# `VideoUpscalePolicy` 在未测量可用内存时的 `64L * MiB` 画布预算。
    public static let maxCanvasBytes: Int64 = 64 * 1024 * 1024
    public static let approvalSuffix = "保留原片帧数和时长。仅对本次任务生效。"

    private static func even(_ n: Double) -> Int {
        max(2, Int((n / 2.0).rounded(.toNearestOrEven)) * 2)
    }

    private static func requestedSize(meta: VideoMeta, isInterpolation: Bool, scale: Int) -> (w: Int, h: Int) {
        let sw = meta.width, sh = meta.height
        if isInterpolation {
            // 补帧不改变画布尺寸（scale 为插帧倍率，只影响帧率）。
            return (even(Double(sw)), even(Double(sh)))
        }
        return (even(Double(sw) * Double(scale)), even(Double(sh) * Double(scale)))
    }

    public static func plan(
        meta: VideoMeta,
        isInterpolation: Bool,
        scale: Int,
        exportQuality: Int,
        approvedSize: (width: Int, height: Int)? = nil
    ) throws -> VideoSizePlan {
        let sw = meta.width, sh = meta.height
        if sw < 2 || sh < 2 {
            throw VideoIOError.invalidInputSize("无法读取视频尺寸，请检查原片能否正常播放。")
        }
        if max(sw, sh) > maxInputSide {
            throw VideoIOError.inputTooLarge("原片为 \(sw)×\(sh)，视频超分支持长边不超过 \(maxInputSide) 像素的原片。")
        }
        if scale < 1 || scale > 4 {
            throw VideoIOError.invalidScale("无效的超分倍率或帧率")
        }

        let (rw, rh) = requestedSize(meta: meta, isInterpolation: isInterpolation, scale: scale)
        let fpsFactor = isInterpolation ? max(1, scale) : 1
        let srcFps = meta.sourceFps > 0 ? meta.sourceFps : (meta.fps > 0 ? meta.fps : 30)
        let nominalFps = VideoEncodePolicy.nominalFps(sourceFps: srcFps, factor: fpsFactor)
        let sourceBitrateBps = max(0, meta.bitrateBps)

        var memoryLimited = false
        var encoderLimited = false

        func trySize(_ w: Int, _ h: Int) -> (Int, Int)? {
            let pixels = Int64(w) * Int64(h)
            if Int64(max(w, h)) > Int64(maxOutputSide) || w < 2 || h < 2 {
                encoderLimited = true
                return nil
            }
            if pixels * 4 > maxCanvasBytes {
                memoryLimited = true
                return nil
            }
            return (w, h)
        }

        var chosen: (Int, Int)
        if let approved = approvedSize, approved.width >= 2, approved.height >= 2 {
            chosen = (approved.width, approved.height)
        } else if let exact = trySize(rw, rh) {
            chosen = exact
        } else {
            let wide = sw >= sh
            let maxEdge = max(rw, rh), minEdge = max(sw, sh)
            var fit: (Int, Int)?
            var edge = (maxEdge - 1) & ~15
            while edge > minEdge {
                let other = even(Double(edge) * Double(min(sw, sh)) / Double(minEdge))
                if other >= min(sw, sh) && other <= min(rw, rh) {
                    let pickW = wide ? edge : other
                    let pickH = wide ? other : edge
                    if let t = trySize(pickW, pickH) {
                        fit = t
                        break
                    }
                }
                edge -= 16
            }
            if let fit {
                chosen = fit
            } else {
                let origW = (sw + 1) & ~1, origH = (sh + 1) & ~1
                if let orig = trySize(origW, origH) {
                    chosen = orig
                } else {
                    throw VideoIOError.inputTooLarge(
                        encoderLimited
                            ? "本机视频编码器无法按原片 \(sw)×\(sh) 或更大尺寸导出，请使用更小的原片。"
                            : "当前内存不足以处理 \(sw)×\(sh) 原片，请关闭其他应用后重试，或使用更小的原片。"
                    )
                }
            }
        }

        // 目标码率按最终画布计算（含插帧高码率下限保护）。
        let finalBitrate = VideoEncodePolicy.bitrateBps(
            sourceBitrate: sourceBitrateBps, width: chosen.0, height: chosen.1, fps: nominalFps,
            exportQuality: exportQuality, interpFactor: fpsFactor
        )

        let isApprovedInput = approvedSize != nil
        let needsApproval = isApprovedInput ? false : (chosen.0 != rw || chosen.1 != rh)
        var adjustment = "\(sw)×\(sh) 原片，目标 \(rw)×\(rh)，可输出 \(chosen.0)×\(chosen.1)"
        if chosen.0 == sw && chosen.1 == sh { adjustment += "（仅增强，不放大）" }
        if memoryLimited && encoderLimited {
            adjustment += "。内存和编码器受限"
        } else if memoryLimited {
            adjustment += "。可用内存受限"
        } else if encoderLimited {
            adjustment += "。编码器受限"
        }
        let approvalReason = needsApproval ? adjustment + "\n\n" + approvalSuffix : ""

        var logLines: [String] = []
        logLines.append("视频超分 \(sw)×\(sh) → \(chosen.0)×\(chosen.1)，目标 \(rw)×\(rh)，画布 \(String(format: "%.1f", Double(chosen.0 * chosen.1) * 4.0 / 1048576.0)) MiB")
        logLines.append("MP4 导出质量 \(VideoEncodePolicy.qualityName(exportQuality))")
        logLines.append("输出尺寸 \(chosen.0)×\(chosen.1) · 名义帧率 \(String(format: "%.0f", nominalFps))fps · 目标码率 \(String(format: "%.2f", Double(finalBitrate) / 1_000_000.0)) Mbps")
        if needsApproval {
            logLines.append("确认超分尺寸: \(adjustment)")
            logLines.append(approvalSuffix)
        }

        return VideoSizePlan(
            width: chosen.0,
            height: chosen.1,
            needsApproval: needsApproval,
            approvalReason: approvalReason,
            logLines: logLines,
            sourceBitrateBps: sourceBitrateBps,
            targetBitrateBps: finalBitrate,
            nominalFps: nominalFps
        )
    }

    public static func nextShrinkProposal(
        meta: VideoMeta,
        currentWidth: Int,
        currentHeight: Int,
        isInterpolation: Bool,
        scale: Int
    ) -> (width: Int, height: Int)? {
        let sw = meta.width, sh = meta.height
        guard sw >= 2, sh >= 2, currentWidth > 0, currentHeight > 0 else { return nil }
        let effScale = min(4, max(1, scale))
        let (rw, rh) = requestedSize(meta: meta, isInterpolation: isInterpolation, scale: effScale)
        let wide = sw >= sh
        let srcMin = min(sw, sh), srcMax = max(sw, sh)

        let maxEdge = max(currentWidth, currentHeight)
        var edge = (maxEdge - 1) & ~15
        while edge > srcMax {
            let other = even(Double(edge) * Double(srcMin) / Double(srcMax))
            if other >= srcMin && other <= min(rw, rh) {
                let w = wide ? edge : other
                let h = wide ? other : edge
                let smaller = w < currentWidth || h < currentHeight
                let fits = max(w, h) <= maxOutputSide && Int64(w) * Int64(h) * 4 <= maxCanvasBytes
                if smaller && fits { return (w, h) }
            }
            edge -= 16
        }
        let origW = (sw + 1) & ~1, origH = (sh + 1) & ~1
        if (origW != currentWidth || origH != currentHeight) && (origW < currentWidth || origH < currentHeight) {
            return (origW, origH)
        }
        return nil
    }
}
