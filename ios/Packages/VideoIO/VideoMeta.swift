// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import CoreGraphics
import CoreMedia
import AVFoundation
import AudioToolbox

/// 模块错误。`localizedDescription` 始终给出中文可读原因（与上游 Android v1.1.0 文案对齐）。
public enum VideoIOError: Error, LocalizedError, Sendable {
    case noVideoTrack
    case invalidInputSize(String)
    case inputTooLarge(String)
    case invalidScale(String)
    case invalidAudio(String)
    case audioPreserveFailed(String)
    case decodeFailed(String)
    case encodeFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return "找不到视频轨"
        case .invalidInputSize(let msg), .inputTooLarge(let msg), .invalidScale(let msg),
             .invalidAudio(let msg), .audioPreserveFailed(let msg), .decodeFailed(let msg),
             .encodeFailed(let msg):
            return msg
        case .cancelled:
            return "已取消"
        }
    }
}

public struct VideoMeta: Sendable, Equatable {
    public var durationSeconds: Double
    public var width: Int            // display width (after rotation)
    public var height: Int           // display height
    public var codedWidth: Int
    public var codedHeight: Int
    public var fps: Double           // nominal/average fps (for display & default)
    public var sourceFps: Double     // exact source frame rate double used in timebase
    public var bitrateBps: Double
    public var hasAudio: Bool
    public var audioIsAAC: Bool
    public var audioChannels: Int
    public var audioSampleRate: Int
    public var audioTrackCount: Int
    public var rotationDegrees: Int  // 0/90/180/270
    public var isMirrored: Bool

    public init(
        durationSeconds: Double = 0,
        width: Int = 0,
        height: Int = 0,
        codedWidth: Int = 0,
        codedHeight: Int = 0,
        fps: Double = 0,
        sourceFps: Double = 0,
        bitrateBps: Double = 0,
        hasAudio: Bool = false,
        audioIsAAC: Bool = false,
        audioChannels: Int = 0,
        audioSampleRate: Int = 0,
        audioTrackCount: Int = 0,
        rotationDegrees: Int = 0,
        isMirrored: Bool = false
    ) {
        self.durationSeconds = durationSeconds
        self.width = width
        self.height = height
        self.codedWidth = codedWidth
        self.codedHeight = codedHeight
        self.fps = fps
        self.sourceFps = sourceFps
        self.bitrateBps = bitrateBps
        self.hasAudio = hasAudio
        self.audioIsAAC = audioIsAAC
        self.audioChannels = audioChannels
        self.audioSampleRate = audioSampleRate
        self.audioTrackCount = audioTrackCount
        self.rotationDegrees = rotationDegrees
        self.isMirrored = isMirrored
    }
}

internal enum VideoOrientation {
    /// 将轨道 `preferredTransform` 映射为屏幕像素坐标（左上角原点、y 向下）下的仿射矩阵，
    /// 与 `AVAssetImageGenerator.appliesPreferredTrackTransform = true` 的显示方向一致。
    /// 配合 `box = CGRect(0,0,w,h).applying(m)` 与 `translate(-box.minX, -box.minY)` 绘制即可。
    static func screenMatrix(from t: CGAffineTransform) -> CGAffineTransform {
        CGAffineTransform(a: t.a, b: -t.b, c: -t.c, d: t.d, tx: t.tx, ty: t.ty)
    }

    static func info(from t: CGAffineTransform, codedWidth w: Int, codedHeight h: Int) -> (degrees: Int, mirrored: Bool, displayWidth: Int, displayHeight: Int) {
        let m = screenMatrix(from: t)
        let det = t.a * t.d - t.b * t.c
        let mirrored = det < -1e-6
        let aAngle = mirrored ? -t.a : t.a
        let bAngle = mirrored ? -t.b : t.b
        let rawAngle = atan2(Double(bAngle), Double(aAngle)) * 180.0 / .pi
        var deg = (Int(rawAngle.rounded()) % 360 + 360) % 360
        // 吸附到最近的 90° 整数倍（处理浮点矩阵误差）
        let nearest = ((deg + 45) / 90) * 90
        if abs(deg - nearest) <= 2 || abs(deg - (nearest - 360)) <= 2 {
            deg = ((nearest % 360) + 360) % 360
        }
        let box = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)).applying(m)
        let dw = Int(abs(box.width).rounded())
        let dh = Int(abs(box.height).rounded())
        return (deg, mirrored, max(0, dw), max(0, dh))
    }
}

public enum VideoProbe {
    public static func probe(_ url: URL) async throws -> VideoMeta {
        let asset = AVURLAsset(url: url)
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoIOError.noVideoTrack
        }
        let naturalSize = try await vTrack.load(.naturalSize)
        let transform = try await vTrack.load(.preferredTransform)
        let codedW = max(0, Int(naturalSize.width.rounded()))
        let codedH = max(0, Int(naturalSize.height.rounded()))
        let orient = VideoOrientation.info(from: transform, codedWidth: codedW, codedHeight: codedH)

        let assetDuration = CMTimeGetSeconds(try await asset.load(.duration))
        let trackDuration = CMTimeGetSeconds(try await vTrack.load(.timeRange).duration)
        let durationSeconds: Double = {
            if assetDuration.isFinite && assetDuration > 0 { return assetDuration }
            if trackDuration.isFinite && trackDuration > 0 { return trackDuration }
            return 0
        }()

        var fps = Double(try await vTrack.load(.nominalFrameRate))
        if !(fps.isFinite && fps >= 1 && fps <= 480) {
            fps = sampleMedianFps(url: url, track: vTrack, durationSeconds: durationSeconds)
        }
        if !(fps.isFinite && fps > 0) { fps = 30 }
        let sourceFps = fps

        var bitrateBps = Double(try await vTrack.load(.estimatedDataRate))
        if !(bitrateBps.isFinite && bitrateBps > 0) {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? NSNumber, durationSeconds > 0 {
                bitrateBps = size.doubleValue * 8.0 / durationSeconds
            } else {
                bitrateBps = 0
            }
        }

        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        var audioIsAAC = false, audioChannels = 0, audioSampleRate = 0
        if let aTrack = audioTracks.first {
            let info = await audioFormatInfo(track: aTrack)
            audioIsAAC = info.isAAC
            audioChannels = info.channels
            audioSampleRate = info.sampleRate
        }

        return VideoMeta(
            durationSeconds: durationSeconds,
            width: orient.displayWidth > 0 ? orient.displayWidth : codedW,
            height: orient.displayHeight > 0 ? orient.displayHeight : codedH,
            codedWidth: codedW,
            codedHeight: codedH,
            fps: fps,
            sourceFps: sourceFps,
            bitrateBps: bitrateBps,
            hasAudio: !audioTracks.isEmpty,
            audioIsAAC: audioIsAAC,
            audioChannels: audioChannels,
            audioSampleRate: audioSampleRate,
            audioTrackCount: audioTracks.count,
            rotationDegrees: orient.degrees,
            isMirrored: orient.mirrored
        )
    }

    internal struct AudioFormatSummary {
        var formatID: FourCharCode
        var isAAC: Bool
        var sampleRate: Int
        var channels: Int
        var formatDescription: CMFormatDescription?
    }

    internal static func audioFormatInfo(track: AVAssetTrack) async -> AudioFormatSummary {
        if let desc = try? await track.load(.formatDescriptions).first {
            if let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(desc) {
                let asbd = asbdPtr.pointee
                return AudioFormatSummary(
                    formatID: asbd.mFormatID,
                    isAAC: asbd.mFormatID == kAudioFormatMPEG4AAC,
                    sampleRate: Int(asbd.mSampleRate.rounded()),
                    channels: Int(asbd.mChannelsPerFrame),
                    formatDescription: desc
                )
            }
            let st = CMFormatDescriptionGetMediaSubType(desc)
            return AudioFormatSummary(formatID: st, isAAC: st == kAudioFormatMPEG4AAC, sampleRate: 0, channels: 0, formatDescription: desc)
        }
        return AudioFormatSummary(formatID: 0, isAAC: false, sampleRate: 0, channels: 0, formatDescription: nil)
    }

    private static func sampleMedianFps(url: URL, track: AVAssetTrack, durationSeconds: Double) -> Double {
        guard durationSeconds > 0 else { return 0 }
        // 轻量回退：统计首段 PTS 间隔中位数（对应 C# ProbeFpsFromDeltas 思路）。
        guard let reader = try? AVAssetReader(asset: AVURLAsset(url: url)) else { return 0 }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        guard reader.canAdd(out) else { return 0 }
        reader.add(out)
        guard reader.startReading() else { return 0 }
        defer { reader.cancelReading() }
        var pts: [Double] = []
        while pts.count < 64, let sb = out.copyNextSampleBuffer() {
            let t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb))
            if t.isFinite { pts.append(t) }
        }
        var deltas: [Double] = []
        for i in 1..<pts.count where pts[i] > pts[i - 1] { deltas.append(pts[i] - pts[i - 1]) }
        guard deltas.count >= 4 else { return 0 }
        deltas.sort()
        let med = deltas[deltas.count / 2]
        let f = 1.0 / med
        return (f >= 1 && f <= 480) ? f : 0
    }
}
