// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import CoreGraphics
import CoreMedia
import CoreVideo
import AVFoundation
import AudioToolbox
import ALHPixel

public struct VideoEncodeResult: Sendable {
    public var url: URL
    public var durationSeconds: Double
    public var frameCount: Int
    public var audioIncluded: Bool
    public var audioTranscoded: Bool
    public var codec: String
    public var bitrateBps: Int

    public init(
        url: URL = URL(fileURLWithPath: ""),
        durationSeconds: Double = 0,
        frameCount: Int = 0,
        audioIncluded: Bool = false,
        audioTranscoded: Bool = false,
        codec: String = "h264",
        bitrateBps: Int = 0
    ) {
        self.url = url
        self.durationSeconds = durationSeconds
        self.frameCount = frameCount
        self.audioIncluded = audioIncluded
        self.audioTranscoded = audioTranscoded
        self.codec = codec
        self.bitrateBps = bitrateBps
    }
}

/// 精确时间戳编码器：
/// - 使用 `CMSampleBufferCreateReadyWithImageBuffer` 传入逐帧显式 `duration` 与 `presentationTimeStamp`（timescale = 1,000,000），
///   并以 `AVVideoAllowFrameReorderingKey = false` 避免 B 帧重排，保证输出帧数、PTS 与容器时长精确；
/// - VBR 编码（`AVVideoAverageBitRateKey`，不设 `AVVideoQualityKey`），GOP = 1 秒；
/// - 视频先写入临时文件，音频在 `finish` 阶段完成 AAC 直通或非 AAC 转码 AAC-LC 后无损重封装到最终路径，
///   避免单遍多轨交错缓冲区饥饿导致的死锁，并保证音频失败不会留下“伪成功”的成片。
public final class VideoFrameWriter {
    private let url: URL
    private let spec: VideoEncodeSpec
    private let audioSourceURL: URL?

    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let videoTempURL: URL
    private var intermediateAACURL: URL?

    private let nominalFps: Double
    private let bitrate: Int
    private let codecName: String
    private let pixelFormatDesc: CMVideoFormatDescription
    private var pixelBufferPool: CVPixelBufferPool?

    private let lock = NSLock()
    private let workLock = NSLock()
    private var cancelled = false
    private var finished = false
    private var finishing = false

    private var pendingLast: (frame: PixelFrame, pts: Double)?
    private var firstPts: Double = 0
    private var frameCount = 0
    private var lastDelta: Double = 0

    public init(url: URL, spec: VideoEncodeSpec, audioSourceURL: URL?) async throws {
        guard spec.width >= 2, spec.height >= 2 else {
            throw VideoIOError.encodeFailed("编码尺寸无效：\(spec.width)×\(spec.height)")
        }
        self.url = url
        self.spec = spec
        self.audioSourceURL = audioSourceURL

        let effRate = spec.outputFrameRate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            ?? VideoEncodePolicy.nominalFps(sourceFps: spec.sourceFps, factor: max(1, spec.interpFactor))
        let nf = effRate > 0 ? effRate : 30
        self.nominalFps = nf
        self.bitrate = VideoEncodePolicy.bitrateBps(
            sourceBitrate: spec.sourceBitrateBps,
            width: spec.width,
            height: spec.height,
            fps: nf,
            exportQuality: spec.exportQuality,
            interpFactor: max(1, spec.interpFactor)
        )
        self.codecName = spec.useHevc ? "hevc" : "h264"

        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tempURL = dir.appendingPathComponent(".alh-video-\(UUID().uuidString).mp4")
        self.videoTempURL = tempURL
        try? FileManager.default.removeItem(at: tempURL)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }

        let w = try AVAssetWriter(url: tempURL, fileType: .mp4)
        let intRate = max(1, Int(nf.rounded()))
        // 码率/GOP 参数与上游一致：VBR（不设 AVVideoQualityKey 恒定质量）、i-frame-interval = 1s。
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: self.bitrate,
            AVVideoMaxKeyFrameIntervalDurationKey: 1.0,
            AVVideoMaxKeyFrameIntervalKey: intRate,
            AVVideoExpectedSourceFrameRateKey: intRate,
            AVVideoAllowFrameReorderingKey: false
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: spec.useHevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: spec.width,
            AVVideoHeightKey: spec.height,
            AVVideoCompressionPropertiesKey: compression
        ])
        input.expectsMediaDataInRealTime = false
        guard w.canAdd(input) else {
            throw VideoIOError.encodeFailed("无法添加视频编码输入")
        }
        w.add(input)
        guard w.startWriting() else {
            throw VideoIOError.encodeFailed("AVAssetWriter 启动失败: \(w.error?.localizedDescription ?? "")")
        }
        w.startSession(atSourceTime: .zero)
        self.writer = w
        self.videoInput = input

        // 预热一个像素缓冲并生成复用的 CMVideoFormatDescription
        var pbOpt: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, spec.width, spec.height, kCVPixelFormatType_32BGRA, [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ] as CFDictionary, &pbOpt)
        guard let pb = pbOpt else {
            w.cancelWriting()
            throw VideoIOError.encodeFailed("CVPixelBuffer 创建失败")
        }
        var fdOpt: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &fdOpt)
        guard let fd = fdOpt else {
            w.cancelWriting()
            throw VideoIOError.encodeFailed("CMVideoFormatDescription 创建失败")
        }
        self.pixelFormatDesc = fd

        var poolOpt: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: spec.width,
            kCVPixelBufferHeightKey as String: spec.height
        ] as CFDictionary, &poolOpt)
        self.pixelBufferPool = poolOpt
    }

    public func append(frame: PixelFrame, ptsSeconds: Double) async throws {
        try appendSync(frame: frame, ptsSeconds: ptsSeconds)
    }

    private func appendSync(frame: PixelFrame, ptsSeconds: Double) throws {
        workLock.lock()
        defer { workLock.unlock() }
        try checkActive()

        if let prev = pendingLast {
            var dur = ptsSeconds - prev.pts
            if !(dur > 0 && dur.isFinite) { dur = lastDelta > 0 ? lastDelta : nominalStep }
            try writeVideoSample(frame: prev.frame, pts: prev.pts, duration: dur)
            lastDelta = dur
        }
        if frameCount == 0 { firstPts = ptsSeconds }
        pendingLast = (frame, ptsSeconds)
        frameCount += 1
    }

    public func finish(expectedVideoDurationSeconds: Double, audioLimitSeconds: Double? = nil) async throws -> VideoEncodeResult {
        try lock.withLock {
            if cancelled { throw VideoIOError.cancelled }
            if finished || finishing {
                throw VideoIOError.encodeFailed("写入器已完成，不能重复 finish")
            }
            finishing = true
        }

        do {
            try writeTailAndMarkVideoFinished(expectedVideoDurationSeconds: expectedVideoDurationSeconds)

            await writer.finishWriting()
            guard writer.status == .completed else {
                throw VideoIOError.encodeFailed(writer.error?.localizedDescription ?? "视频编码写入失败")
            }

            var audioIncluded = false
            var audioTranscoded = false

            let wantAudio = spec.keepAudio && audioSourceURL != nil
            if wantAudio, let srcURL = audioSourceURL {
                let srcAsset = AVURLAsset(url: srcURL)
                let audioTracks = try await srcAsset.loadTracks(withMediaType: .audio)
                if let aTrack = audioTracks.first {
                    // 源文件有音轨且 keepAudio=true：必须保留，否则整任务失败并给出指定中文报错。
                    do {
                        let limitSec = max(0, audioLimitSeconds ?? expectedVideoDurationSeconds)
                        let originUs = max(0, VideoAudioMuxer.toUs(firstPts))
                        let originSec = Double(originUs) / 1_000_000.0
                        let info = await VideoProbe.audioFormatInfo(track: aTrack)
                        let isADTS = srcURL.pathExtension.lowercased() == "aac"
                        let canCopyAAC = info.isAAC && !isADTS

                        let nextAudioPacket: () throws -> CMSampleBuffer?
                        let audioHint: CMFormatDescription

                        if canCopyAAC {
                            guard info.sampleRate > 0, info.channels >= 1, info.channels <= 32 else {
                                throw VideoIOError.invalidAudio("无效的音频采样率或声道数")
                            }
                            let passthrough = try VideoAudioMuxer.PassthroughSupplier(
                                asset: srcAsset, track: aTrack, sampleRate: info.sampleRate,
                                originUs: originUs, limitUs: VideoAudioMuxer.toUs(limitSec)
                            )
                            var firstBuffered = try passthrough.next()
                            guard let first = firstBuffered else {
                                throw VideoIOError.audioPreserveFailed("没有读到有效的音频样本")
                            }
                            guard let hint = info.formatDescription ?? CMSampleBufferGetFormatDescription(first) else {
                                throw VideoIOError.audioPreserveFailed("无法获取 AAC 格式描述")
                            }
                            nextAudioPacket = {
                                if let b = firstBuffered {
                                    firstBuffered = nil
                                    return b
                                }
                                return try passthrough.next()
                            }
                            audioHint = hint
                            audioTranscoded = false
                        } else {
                            let dir = url.deletingLastPathComponent()
                            let aacURL = dir.appendingPathComponent(".alh-audio-\(UUID().uuidString).m4a")
                            intermediateAACURL = aacURL
                            try await VideoAudioMuxer.transcodeToAAC(
                                sourceAsset: srcAsset, track: aTrack,
                                srcRate: info.sampleRate, srcChannels: info.channels,
                                originSec: originSec, limitSeconds: limitSec, outputURL: aacURL
                            )
                            let aacAsset = AVURLAsset(url: aacURL)
                            guard let aacTrack = try await aacAsset.loadTracks(withMediaType: .audio).first else {
                                throw VideoIOError.audioPreserveFailed("AAC 转码结果无音轨")
                            }
                            let supplier = try VideoAudioMuxer.CompressedTrackSupplier(asset: aacAsset, track: aacTrack)
                            nextAudioPacket = { try supplier.next() }
                            guard let hint = try await aacTrack.load(.formatDescriptions).first else {
                                throw VideoIOError.audioPreserveFailed("无法获取转码后 AAC 格式描述")
                            }
                            audioHint = hint
                            audioTranscoded = true
                        }

                        try await remux(videoTrackURL: videoTempURL, nextAudioPacket: nextAudioPacket, audioFormatHint: audioHint)
                        audioIncluded = true
                    } catch {
                        try? FileManager.default.removeItem(at: url)
                        throw mapAudioError(error)
                    }
                }
            }

            // 无声或不需要保留音频：视频临时文件即为成片（不重编码，时长无损）
            if !audioIncluded {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                try FileManager.default.moveItem(at: videoTempURL, to: url)
            }

            cleanupTemps()
            lock.withLock {
                finished = true
                finishing = false
            }

            let probedDuration = (try? await VideoProbe.probe(url))?.durationSeconds
            return VideoEncodeResult(
                url: url,
                durationSeconds: probedDuration ?? max(0, expectedVideoDurationSeconds),
                frameCount: frameCount,
                audioIncluded: audioIncluded,
                audioTranscoded: audioTranscoded,
                codec: codecName,
                bitrateBps: bitrate
            )
        } catch {
            let isCancelled = lock.withLock { cancelled }
            if !isCancelled {
                writer.cancelWriting()
            }
            cleanupTemps()
            try? FileManager.default.removeItem(at: url)
            lock.withLock {
                finished = true
                finishing = false
            }
            throw error
        }
    }

    public func cancel() {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        cancelled = true
        lock.unlock()
        writer.cancelWriting()
        cleanupTemps()
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - Private

    private func checkActive() throws {
        let c = lock.withLock { cancelled || finished }
        if c { throw VideoIOError.cancelled }
    }

    private var nominalStep: Double { 1.0 / max(1.0, nominalFps) }

    private func writeVideoSample(frame: PixelFrame, pts: Double, duration: Double) throws {
        try checkActive()
        let w = spec.width, h = spec.height
        var pbOpt: CVPixelBuffer?
        if let pool = pixelBufferPool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOpt)
        }
        if pbOpt == nil {
            CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ] as CFDictionary, &pbOpt)
        }
        guard let pb = pbOpt else {
            throw VideoIOError.encodeFailed("CVPixelBuffer 分配失败")
        }
        CVPixelBufferLockBaseAddress(pb, [])
        guard let base = CVPixelBufferGetBaseAddress(pb),
              let cg = frame.cgImage else {
            CVPixelBufferUnlockBaseAddress(pb, [])
            throw VideoIOError.encodeFailed("帧像素图像转换失败")
        }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        if let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: cs, bitmapInfo: info) {
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        guard let sb = makeVideoSampleBuffer(pb: pb, format: pixelFormatDesc, ptsUs: VideoAudioMuxer.toUs(pts), durUs: max(1, VideoAudioMuxer.toUs(duration))) else {
            throw VideoIOError.encodeFailed("CMSampleBuffer 创建失败")
        }
        try VideoIOHelpers.waitForInputReady(videoInput, writer: writer, cancelCheck: { [weak self] in
            guard let self else { return false }
            return self.lock.withLock { self.cancelled }
        })
        if !videoInput.append(sb) {
            throw VideoIOError.encodeFailed(writer.error?.localizedDescription ?? "视频帧写入失败")
        }
    }

    private func makeVideoSampleBuffer(pb: CVPixelBuffer, format: CMVideoFormatDescription, ptsUs: Int64, durUs: Int64) -> CMSampleBuffer? {
        var ti = CMSampleTimingInfo(
            duration: CMTime(value: durUs, timescale: 1_000_000),
            presentationTimeStamp: CMTime(value: ptsUs, timescale: 1_000_000),
            decodeTimeStamp: .invalid
        )
        var sb: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pb,
            formatDescription: format, sampleTiming: &ti, sampleBufferOut: &sb
        )
        return status == noErr ? sb : nil
    }

    private func writeTailAndMarkVideoFinished(expectedVideoDurationSeconds: Double) throws {
        workLock.lock()
        defer { workLock.unlock() }
        guard frameCount > 0, let last = pendingLast else {
            throw VideoIOError.encodeFailed("没有可编码的视频帧")
        }
        let lastRelPts = last.pts - firstPts
        var tailDur = expectedVideoDurationSeconds - lastRelPts
        if !(tailDur > 0 && tailDur.isFinite) {
            tailDur = lastDelta > 0 ? lastDelta : nominalStep
        }
        try writeVideoSample(frame: last.frame, pts: last.pts, duration: tailDur)
        pendingLast = nil
        videoInput.markAsFinished()
    }

    private func remux(videoTrackURL: URL, nextAudioPacket: () throws -> CMSampleBuffer?, audioFormatHint: CMFormatDescription) async throws {
        let vAsset = AVURLAsset(url: videoTrackURL)
        guard let vTrack = try await vAsset.loadTracks(withMediaType: .video).first else {
            throw VideoIOError.encodeFailed("临时视频缺少视频轨")
        }
        let vFD = try await vTrack.load(.formatDescriptions).first

        let outW = try AVAssetWriter(url: url, fileType: .mp4)
        let vOut = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: vFD)
        let aOut = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: audioFormatHint)
        vOut.expectsMediaDataInRealTime = false
        aOut.expectsMediaDataInRealTime = false
        guard outW.canAdd(vOut), outW.canAdd(aOut) else {
            outW.cancelWriting()
            throw VideoIOError.audioPreserveFailed("无法添加重封装音视频轨")
        }
        outW.add(vOut)
        outW.add(aOut)
        guard outW.startWriting() else {
            throw VideoIOError.audioPreserveFailed("重封装启动失败: \(outW.error?.localizedDescription ?? "")")
        }
        outW.startSession(atSourceTime: .zero)

        do {
            let vr = try AVAssetReader(asset: vAsset)
            let vro = AVAssetReaderTrackOutput(track: vTrack, outputSettings: nil)
            vr.add(vro)
            guard vr.startReading() else { throw VideoIOError.audioPreserveFailed("已编码视频读取失败") }

            var vQueue: [CMSampleBuffer] = []
            var aQueue: [CMSampleBuffer] = []
            var vEof = false, aEof = false
            var audioWritten = 0

            func fillVideo() throws {
                while vQueue.isEmpty && !vEof {
                    if let sb = vro.copyNextSampleBuffer() {
                        vQueue.append(contentsOf: VideoAudioMuxer.expandPackets(sb))
                    } else {
                        vEof = true
                        if vr.status == .failed {
                            throw VideoIOError.encodeFailed(vr.error?.localizedDescription ?? "读取临时视频失败")
                        }
                    }
                }
            }

            while true {
                if vQueue.isEmpty && !vEof { try fillVideo() }
                while aQueue.isEmpty && !aEof {
                    if let ap = try nextAudioPacket() {
                        aQueue.append(ap)
                    } else {
                        aEof = true
                    }
                }
                if vQueue.isEmpty && aQueue.isEmpty { break }

                let takeVideo: Bool = !vQueue.isEmpty && (aQueue.isEmpty || VideoAudioMuxer.samplePTS(vQueue[0]) <= VideoAudioMuxer.samplePTS(aQueue[0]))
                if takeVideo {
                    try VideoIOHelpers.waitForInputReady(vOut, writer: outW, timeoutSeconds: 30)
                    if !vOut.append(vQueue.removeFirst()) {
                        throw VideoIOError.encodeFailed(outW.error?.localizedDescription ?? "重封装视频样本失败")
                    }
                } else if !aQueue.isEmpty {
                    try VideoIOHelpers.waitForInputReady(aOut, writer: outW, timeoutSeconds: 30)
                    if !aOut.append(aQueue.removeFirst()) {
                        throw VideoIOError.audioPreserveFailed(outW.error?.localizedDescription ?? "重封装音频样本失败")
                    }
                    audioWritten += 1
                } else {
                    // vQueue 为空但 vEof=false 已在循环顶部补货；防御性退出
                    if vEof { break }
                }
            }

            guard audioWritten > 0 else {
                outW.cancelWriting()
                throw VideoIOError.audioPreserveFailed("没有读到有效的音频样本")
            }

            vOut.markAsFinished()
            aOut.markAsFinished()
            await outW.finishWriting()
            guard outW.status == .completed else {
                throw VideoIOError.audioPreserveFailed("重封装完成失败: \(outW.error?.localizedDescription ?? "")")
            }
        } catch {
            if outW.status == .writing || outW.status == .unknown {
                outW.cancelWriting()
            }
            throw error
        }
    }

    private func mapAudioError(_ error: Error) -> Error {
        if let ve = error as? VideoIOError, case .cancelled = ve {
            return ve
        }
        let msg = error.localizedDescription
        if msg.contains(VideoAudioPolicy.preserveErrorPrefix) {
            return error
        }
        return VideoIOError.audioPreserveFailed(VideoAudioPolicy.preserveErrorPrefixWithPeriod + msg)
    }

    private func cleanupTemps() {
        try? FileManager.default.removeItem(at: videoTempURL)
        if let aac = intermediateAACURL {
            try? FileManager.default.removeItem(at: aac)
            intermediateAACURL = nil
        }
    }
}




internal enum VideoIOHelpers {
    static func waitForInputReady(_ input: AVAssetWriterInput, writer: AVAssetWriter, timeoutSeconds: Double = 60, cancelCheck: (() -> Bool)? = nil) throws {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while !input.isReadyForMoreMediaData {
            if writer.status == .failed || writer.status == .cancelled {
                throw VideoIOError.encodeFailed(writer.error?.localizedDescription ?? "编码写入中断")
            }
            if let cancelCheck, cancelCheck() { throw VideoIOError.cancelled }
            if Date() > deadline { throw VideoIOError.encodeFailed("视频编码写入超时") }
            Thread.sleep(forTimeInterval: 0.0005)
        }
    }
}
