// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import CoreMedia
import CoreAudioTypes
import AVFoundation

/// 内部音频工具：AAC 直通（按 C# 规则丢负偏移包、截断末包时长）与非 AAC 转 AAC-LC（精确 C# 下混矩阵 + 采样率白名单 + 对齐截断）。
internal enum VideoAudioMuxer {
    static let timescaleUs: CMTimeScale = 1_000_000

    static func toUs(_ seconds: Double) -> Int64 {
        guard seconds.isFinite else { return 0 }
        return Int64((seconds * 1_000_000.0).rounded(.awayFromZero))
    }

    /// 将单个或多样本 `CMSampleBuffer` 拆分为独立单包缓冲（忽略 `numSamples == 0` 的尾标缓冲）。
    static func expandPackets(_ sb: CMSampleBuffer) -> [CMSampleBuffer] {
        let n = CMSampleBufferGetNumSamples(sb)
        if n <= 0 { return [] }
        if n == 1 { return [sb] }
        var out: [CMSampleBuffer] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            var one: CMSampleBuffer?
            if CMSampleBufferCopySampleBufferForRange(allocator: kCFAllocatorDefault, sampleBuffer: sb, sampleRange: CFRange(location: i, length: 1), sampleBufferOut: &one) == noErr, let s = one {
                out.append(s)
            }
        }
        return out
    }

    static func samplePTS(_ sb: CMSampleBuffer) -> Double {
        let t = CMSampleBufferGetPresentationTimeStamp(sb)
        return t.isValid && t.seconds.isFinite ? t.seconds : Double.greatestFiniteMagnitude
    }

    /// 将压缩 AAC 数据包重排到 `relUs` 时间轴并赋予精确时长（避免最后一片沿用前一个间隔而超出 `limitUs`）。
    static func retimedCopy(of sb: CMSampleBuffer, ptsUs: Int64, durUs: Int64) -> CMSampleBuffer? {
        var ti = CMSampleTimingInfo(
            duration: CMTime(value: max(1, durUs), timescale: timescaleUs),
            presentationTimeStamp: CMTime(value: max(0, ptsUs), timescale: timescaleUs),
            decodeTimeStamp: .invalid
        )
        var out: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sb,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &ti,
            sampleBufferOut: &out
        )
        return status == noErr ? out : nil
    }

    /// 延迟从源 AAC 直通读取并逐包对齐/截断的迭代器（对应 C# `WriteAudioSamples` + `AudioExport.FinishTrack`）。
    final class PassthroughSupplier {
        private let reader: AVAssetReader
        private let output: AVAssetReaderTrackOutput
        private var batch: [CMSampleBuffer] = []
        private let originUs: Int64
        private let limitUs: Int64
        private let defaultDurUs: Int64
        private var lastPtsUs: Int64 = -1
        private var prevDurUs: Int64
        private var exhausted = false

        init(asset: AVAsset, track: AVAssetTrack, sampleRate: Int, originUs: Int64, limitUs: Int64) throws {
            self.originUs = originUs
            self.limitUs = max(0, limitUs)
            let d = Int64(1_024 * 1_000_000 / max(1, sampleRate))
            self.defaultDurUs = max(1, d)
            self.prevDurUs = max(1, d)
            let r = try AVAssetReader(asset: asset)
            let o = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            r.add(o)
            guard r.startReading() else {
                throw VideoIOError.audioPreserveFailed("原片音轨读取启动失败: \(r.error?.localizedDescription ?? "")")
            }
            self.reader = r
            self.output = o
        }

        func next() throws -> CMSampleBuffer? {
            if exhausted && batch.isEmpty { return nil }
            while batch.isEmpty && !exhausted {
                guard let sb = output.copyNextSampleBuffer() else {
                    exhausted = true
                    if reader.status == .failed {
                        throw VideoIOError.audioPreserveFailed(reader.error?.localizedDescription ?? "原片音频读取失败")
                    }
                    break
                }
                for pkt in VideoAudioMuxer.expandPackets(sb) {
                    let pt = CMSampleBufferGetPresentationTimeStamp(pkt)
                    guard pt.isValid, pt.seconds.isFinite else { continue }
                    var relUs = VideoAudioMuxer.toUs(pt.seconds) - originUs
                    let dSec = CMTimeGetSeconds(CMSampleBufferGetDuration(pkt))
                    let durUs = (dSec.isFinite && dSec > 0) ? VideoAudioMuxer.toUs(dSec) : prevDurUs
                    // C#: AAC priming / 视频原点之前的包直接丢弃
                    if relUs < 0 {
                        prevDurUs = max(1, durUs)
                        continue
                    }
                    // C#: num6 >= maxPtsUs 时停止
                    if relUs >= limitUs {
                        exhausted = true
                        break
                    }
                    // C# 单调保护
                    if lastPtsUs >= 0 && relUs <= lastPtsUs {
                        relUs = lastPtsUs + 1
                    }
                    var outDur = max(1, durUs)
                    // C# EndsInsidePacket / FinishTrack：只缩短跨界末包，绝不拉长音频
                    if limitUs > relUs && limitUs - relUs < outDur {
                        outDur = limitUs - relUs
                    }
                    if let retimed = VideoAudioMuxer.retimedCopy(of: pkt, ptsUs: relUs, durUs: outDur) {
                        batch.append(retimed)
                    }
                    lastPtsUs = relUs
                    prevDurUs = outDur
                }
            }
            if batch.isEmpty { return nil }
            return batch.removeFirst()
        }
    }

    /// 延迟读取中间 AAC `.m4a` 的压缩包（用于转码或重封装）。
    final class CompressedTrackSupplier {
        private let reader: AVAssetReader
        private let output: AVAssetReaderTrackOutput
        private var batch: [CMSampleBuffer] = []
        private var eof = false

        init(asset: AVAsset, track: AVAssetTrack) throws {
            let r = try AVAssetReader(asset: asset)
            let o = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            r.add(o)
            guard r.startReading() else { throw VideoIOError.audioPreserveFailed("中间音频读取启动失败") }
            self.reader = r
            self.output = o
        }

        func next() throws -> CMSampleBuffer? {
            while batch.isEmpty && !eof {
                if let sb = output.copyNextSampleBuffer() {
                    batch.append(contentsOf: VideoAudioMuxer.expandPackets(sb))
                } else {
                    eof = true
                    if reader.status == .failed {
                        throw VideoIOError.audioPreserveFailed(reader.error?.localizedDescription ?? "中间音频读取失败")
                    }
                }
            }
            return batch.isEmpty ? nil : batch.removeFirst()
        }
    }

    /// 解码非 AAC（或需要重封装的 AAC）音轨为交错 Int16 PCM，执行 C# 下混矩阵与采样率白名单映射，
    /// 必要时用 `AVAudioConverter` 重采样，最后按 C# `Convert` 规则对齐并截断到 `limitSeconds`，编码为 AAC-LC `.m4a`。
    static func transcodeToAAC(
        sourceAsset: AVAsset,
        track: AVAssetTrack,
        srcRate: Int,
        srcChannels: Int,
        originSec: Double,
        limitSeconds: Double,
        outputURL: URL
    ) async throws {
        guard srcRate > 0, srcChannels >= 1, srcChannels <= 32 else {
            throw VideoIOError.invalidAudio("无效的音频采样率或声道数")
        }
        let targetCh = min(2, srcChannels)
        let targetRate = VideoAudioPolicy.targetSampleRate(for: srcRate)
        guard targetRate > 0 else { throw VideoIOError.invalidAudio("无效的音频采样率") }

        let reader = try AVAssetReader(asset: sourceAsset)
        let pcmSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsFloatKey: false
        ]
        let mixOut = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: pcmSettings)
        guard reader.canAdd(mixOut) else {
            throw VideoIOError.audioPreserveFailed("无法解码原片音轨")
        }
        reader.add(mixOut)
        guard reader.startReading() else {
            throw VideoIOError.audioPreserveFailed("原片音频解码启动失败: \(reader.error?.localizedDescription ?? "")")
        }

        let limitSec = max(0, limitSeconds)
        var downmixed = [Int16]() // targetCh 声道交错 PCM
        var startOffsetSec: Double = 0
        var foundFirst = false

        while let sb = mixOut.copyNextSampleBuffer() {
            let numSamples = CMSampleBufferGetNumSamples(sb)
            if numSamples <= 0 { continue }
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            let totalBytes = CMBlockBufferGetDataLength(bb)
            let frames = min(numSamples, totalBytes / max(1, srcChannels * 2))
            if frames <= 0 { continue }

            var pcm = [Int16](repeating: 0, count: frames * srcChannels)
            pcm.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: frames * srcChannels * 2, destination: raw.baseAddress!)
            }

            let ptsSec = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb))
            guard ptsSec.isFinite else { continue }
            let relSec = ptsSec - originSec
            // 对应 C# `stamp - startUs >= durationUs ? -1`：超出片尾足够余量即停止解码
            if relSec > limitSec + 1.0 { break }

            let outPCM = srcChannels > targetCh
                ? VideoAudioPolicy.downmix(pcm: pcm, frames: frames, channels: srcChannels, target: targetCh)
                : Array(pcm.prefix(frames * targetCh))

            // C# `Feed`: `skip = min(frames, max(0, -pts) * rate / 1000000)`，丢弃负时间部分
            let relUs = Int64((relSec * 1_000_000.0).rounded())
            let skip = relUs < 0 ? min(frames, Int((-relUs) * Int64(srcRate) / 1_000_000)) : 0
            if skip >= frames { continue }
            if !foundFirst {
                foundFirst = true
                let firstTimeSec = relSec + Double(skip) / Double(srcRate)
                startOffsetSec = max(0, firstTimeSec)
            }
            downmixed.append(contentsOf: outPCM[skip * targetCh ..< frames * targetCh])

            // 已覆盖到视频呈现结束时间 + 少量余量即可停止
            let accumulatedSec = Double(downmixed.count / targetCh) / Double(srcRate)
            if accumulatedSec + max(0, startOffsetSec) >= limitSec + 0.05 { break }
        }

        if reader.status == .failed {
            throw VideoIOError.audioPreserveFailed(reader.error?.localizedDescription ?? "原片音频解码失败")
        }
        guard !downmixed.isEmpty else {
            throw VideoIOError.audioPreserveFailed("没有读到有效的音频样本")
        }

        // 需要时重采样到目标白名单采样率（Float32 非交错 AVAudioConverter）
        let pcmForEncode: [Int16]
        if targetRate != srcRate {
            pcmForEncode = try resampleInt16Interleaved(downmixed, channels: targetCh, fromRate: srcRate, toRate: targetRate)
        } else {
            pcmForEncode = downmixed
        }

        // 对齐并截断：起始样本索引（对应 C# 首个 time）+ 总长度不超过 limitSeconds。
        // pcmForEncode[0] 对应时间 startOffsetSec，样本索引即 startSample。
        let startSample = max(0, Int64((startOffsetSec * Double(targetRate)).rounded(.awayFromZero)))
        let limitSampleExclusive = Int64((limitSec * Double(targetRate)).rounded(.awayFromZero))
        let endSample = min(startSample + Int64(pcmForEncode.count / targetCh), limitSampleExclusive)
        guard endSample > startSample else {
            throw VideoIOError.audioPreserveFailed("没有读到有效的音频样本")
        }
        let countToWrite = Int(endSample - startSample)
        guard pcmForEncode.count >= countToWrite * targetCh else {
            throw VideoIOError.audioPreserveFailed("PCM 样本长度不足")
        }

        // 优先使用 C# 精确码率 min(target*96000, rate*target*3)；Apple AAC 编码器对部分非标准码率（如 22050Hz 单声道的 66150bps）
        // 报 -12651 不支持时，回退为编码器默认码率重试，保证 C# 精确码率可用处完全一致、特殊码率处也能成功。
        let bitrate = VideoAudioPolicy.aacBitrate(sampleRate: targetRate, targetChannels: targetCh)
        do {
            try await encodePCMToAAC(outputURL: outputURL, pcm: pcmForEncode, targetChannels: targetCh, targetRate: targetRate, countToWrite: countToWrite, startSample: startSample, customBitrate: bitrate)
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            try await encodePCMToAAC(outputURL: outputURL, pcm: pcmForEncode, targetChannels: targetCh, targetRate: targetRate, countToWrite: countToWrite, startSample: startSample, customBitrate: nil)
        }
    }

    private static func encodePCMToAAC(
        outputURL: URL,
        pcm: [Int16],
        targetChannels: Int,
        targetRate: Int,
        countToWrite: Int,
        startSample: Int64,
        customBitrate: Int?
    ) async throws {
        try? FileManager.default.removeItem(at: outputURL)
        let aacWriter = try AVAssetWriter(url: outputURL, fileType: .m4a)
        var settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: targetRate,
            AVNumberOfChannelsKey: targetChannels
        ]
        if let customBitrate { settings[AVEncoderBitRateKey] = customBitrate }
        let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        aIn.expectsMediaDataInRealTime = false
        guard aacWriter.canAdd(aIn) else {
            throw VideoIOError.audioPreserveFailed("无法添加 AAC 编码输入")
        }
        aacWriter.add(aIn)
        guard aacWriter.startWriting() else {
            throw VideoIOError.audioPreserveFailed("AAC 编码器启动失败: \(aacWriter.error?.localizedDescription ?? "")")
        }
        aacWriter.startSession(atSourceTime: .zero)

        var asbd = AudioStreamBasicDescription(
            mSampleRate: Double(targetRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: UInt32(targetChannels * 2),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(targetChannels * 2),
            mChannelsPerFrame: UInt32(targetChannels),
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var fmtOpt: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmtOpt)
        guard let pcmFormat = fmtOpt else {
            throw VideoIOError.audioPreserveFailed("无法创建 PCM 格式描述")
        }

        var writtenSamples = 0
        while writtenSamples < countToWrite {
            let n = min(4096, countToWrite - writtenSamples)
            let slice = Array(pcm[(writtenSamples * targetChannels) ..< ((writtenSamples + n) * targetChannels)])
            guard let sb = makePCMSampleBuffer(interleavedInt16: slice, frames: n, channels: targetChannels, rate: targetRate, startSample: startSample + Int64(writtenSamples), format: pcmFormat) else {
                aacWriter.cancelWriting()
                throw VideoIOError.audioPreserveFailed("PCM 缓冲创建失败")
            }
            do {
                try VideoIOHelpers.waitForInputReady(aIn, writer: aacWriter, timeoutSeconds: 20)
            } catch {
                aacWriter.cancelWriting()
                throw error
            }
            if !aIn.append(sb) {
                aacWriter.cancelWriting()
                throw VideoIOError.audioPreserveFailed("AAC 样本写入失败: \(aacWriter.error?.localizedDescription ?? "")")
            }
            writtenSamples += n
        }
        aIn.markAsFinished()
        await aacWriter.finishWriting()
        guard aacWriter.status == .completed else {
            throw VideoIOError.audioPreserveFailed("AAC 编码失败: \(aacWriter.error?.localizedDescription ?? "")")
        }
    }

    static func makePCMSampleBuffer(
        interleavedInt16 samples: [Int16],
        frames: Int,
        channels: Int,
        rate: Int,
        startSample: Int64,
        format: CMAudioFormatDescription
    ) -> CMSampleBuffer? {
        let byteCount = samples.count * 2
        guard byteCount > 0 else { return nil }
        var bbOpt: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &bbOpt
        ) == noErr, let bb = bbOpt else { return nil }
        let copied = samples.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: bb, offsetIntoDestination: 0, dataLength: byteCount)
        }
        guard copied == noErr else { return nil }
        var ti = CMSampleTimingInfo(
            duration: CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(rate)),
            presentationTimeStamp: CMTime(value: CMTimeValue(startSample), timescale: CMTimeScale(rate)),
            decodeTimeStamp: .invalid
        )
        var sbOpt: CMSampleBuffer?
        guard CMSampleBufferCreate(
            allocator: kCFAllocatorDefault, dataBuffer: bb, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
            sampleCount: frames, sampleTimingEntryCount: 1, sampleTimingArray: &ti,
            sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sbOpt
        ) == noErr else { return nil }
        return sbOpt
    }

    private static func resampleInt16Interleaved(_ pcm: [Int16], channels: Int, fromRate: Int, toRate: Int) throws -> [Int16] {
        let srcFrames = pcm.count / channels
        guard srcFrames > 0 else { return [] }
        let srcFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(fromRate), channels: AVAudioChannelCount(channels), interleaved: false)!
        let dstFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(toRate), channels: AVAudioChannelCount(channels), interleaved: false)!
        guard let converter = AVAudioConverter(from: srcFmt, to: dstFmt) else {
            throw VideoIOError.audioPreserveFailed("音频重采样器创建失败")
        }

        var cursor = 0
        func makeSlice(_ start: Int, _ count: Int) -> AVAudioPCMBuffer? {
            guard let buf = AVAudioPCMBuffer(pcmFormat: srcFmt, frameCapacity: AVAudioFrameCount(count)) else { return nil }
            buf.frameLength = AVAudioFrameCount(count)
            for c in 0..<channels {
                let dst = buf.floatChannelData![c]
                for i in 0..<count {
                    dst[i] = Float(pcm[(start + i) * channels + c]) / 32768.0
                }
            }
            return buf
        }

        var outFloats = [Float]()
        let cap: AVAudioFrameCount = 16384
        var inputEnded = false
        while true {
            guard let outBuf = AVAudioPCMBuffer(pcmFormat: dstFmt, frameCapacity: cap) else {
                throw VideoIOError.audioPreserveFailed("重采样缓冲分配失败")
            }
            var err: NSError?
            let status = converter.convert(to: outBuf, error: &err) { _, outStatus in
                if inputEnded {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                if cursor >= srcFrames {
                    inputEnded = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                let n = min(8192, srcFrames - cursor)
                guard let slice = makeSlice(cursor, n) else {
                    inputEnded = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                cursor += n
                outStatus.pointee = .haveData
                return slice
            }
            let produced = Int(outBuf.frameLength)
            if produced > 0 {
                for i in 0..<produced {
                    for c in 0..<channels {
                        outFloats.append(outBuf.floatChannelData![c][i])
                    }
                }
            }
            if status == .endOfStream || status == .error {
                if status == .error {
                    throw VideoIOError.audioPreserveFailed("音频重采样失败: \(err?.localizedDescription ?? "")")
                }
                break
            }
            if status == .inputRanDry && inputEnded {
                // 再跑一次以便 flush，若仍无产出则结束
                if produced == 0 { break }
            }
        }

        var result = [Int16](repeating: 0, count: outFloats.count)
        for i in 0..<outFloats.count {
            let scaled = min(32767.0, max(-32768.0, outFloats[i] * 32768.0)).rounded(.towardZero)
            result[i] = Int16(scaled)
        }
        return result
    }
}
