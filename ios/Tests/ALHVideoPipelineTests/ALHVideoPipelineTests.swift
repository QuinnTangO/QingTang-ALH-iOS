import XCTest
import AVFoundation
import CoreMedia
import CoreVideo
import AudioToolbox
import ALHCore
import ALHPixel
import ALHVideoIO
import ALHVideoPipeline

final class ALHVideoPipelineTests: XCTestCase {
    private var tempURLs: [URL] = []
    private var tempDirs: [URL] = []

    private lazy var repoRoot: URL = {
        URL(fileURLWithPath: #file)
            .deletingLastPathComponent() // ALHVideoPipelineTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // ios
            .deletingLastPathComponent() // repo
    }()

    private lazy var modelRoot: URL = {
        repoRoot.appendingPathComponent("models/ncnn", isDirectory: true)
    }()

    override func tearDownWithError() throws {
        let fm = FileManager.default
        for u in tempURLs { try? fm.removeItem(at: u) }
        for d in tempDirs { try? fm.removeItem(at: d) }
        tempURLs.removeAll()
        tempDirs.removeAll()
        try super.tearDownWithError()
    }

    private func tempURL(_ name: String, ext: String = "mp4") -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ALHVideoPipelineTests", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appendingPathComponent("\(name)_\(UUID().uuidString.prefix(8)).\(ext)")
        try? FileManager.default.removeItem(at: u)
        tempURLs.append(u)
        return u
    }

    private func makeSettings() -> SettingsStore {
        let suite = "ALHVideoPipelineTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return SettingsStore(defaults: defaults)
    }

    private func makeJob(_ kind: JobKind) async throws -> JobContext {
        try await MainActor.run {
            let center = JobCenter.shared
            if center.summary.isActive { center.finish(message: "重置") }
            center.cancel()
            return try center.start(kind: kind, title: "视频测试")
        }
    }

    private func finishJob() async {
        await MainActor.run { JobCenter.shared.finish(message: "完成") }
    }

    // MARK: - Synthetic clip generation (AVAssetWriter, exact rational PTS, optional AAC)

    private final class SinkSpy: VideoExportSink, @unchecked Sendable {
        private let lock = NSLock()
        private var _saved: [URL] = []
        var saved: [URL] { lock.lock(); defer { lock.unlock() }; return _saved }
        func saveVideo(at url: URL) async throws {
            append(url)
        }
        private func append(_ url: URL) {
            lock.lock()
            _saved.append(url)
            lock.unlock()
        }
    }

    private func bgraPixelBuffer(width: Int, height: Int, rgbAt: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CVPixelBuffer {
        var pbOpt: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as AnyObject]
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pbOpt)
        let pb = pbOpt!
        CVPixelBufferLockBaseAddress(pb, [])
        let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(pb)
        for y in 0..<height {
            for x in 0..<width {
                let c = rgbAt(x, y)
                let p = base + y * stride + x * 4
                p[0] = c.2; p[1] = c.1; p[2] = c.0; p[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        return pb
    }

    private func makePCMBuffer(samples: [Int16], sampleRate: Double, ptsValue: Int64) -> CMSampleBuffer? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
            mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
        )
        var fmt: CMFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
        guard let formatDesc = fmt else { return nil }

        let byteCount = samples.count * 2
        var block: CMBlockBuffer?
        let alloc = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: byteCount, flags: 0, blockBufferOut: &block
        )
        guard alloc == kCMBlockBufferNoErr, let block else { return nil }
        let copied = samples.withUnsafeBytes { src in
            CMBlockBufferReplaceDataBytes(with: src.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }

        var timing = CMSampleTimingInfo(duration: CMTime(value: CMTimeValue(samples.count), timescale: CMTimeScale(sampleRate)),
                                       presentationTimeStamp: CMTime(value: ptsValue, timescale: CMTimeScale(sampleRate)),
                                       decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        let status = CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: block, dataReady: true,
                                              makeDataReadyCallback: nil, refcon: nil,
                                              formatDescription: formatDesc, sampleCount: samples.count,
                                              sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                              sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sb)
        return status == noErr ? sb : nil
    }

    private func writeAudioFile(durationSeconds: Double, sampleRate: Double = 44100, to url: URL) async throws {
        let writer = try AVAssetWriter(url: url, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Int(sampleRate),
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64000,
        ])
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let totalFrames = Int(durationSeconds * sampleRate)
        let chunk = 1024
        var offset = 0
        var idx = 0
        while offset < totalFrames {
            let count = min(chunk, totalFrames - offset)
            var samples = [Int16](repeating: 0, count: count)
            for i in 0..<count {
                let t = Double(offset + i) / sampleRate
                samples[i] = Int16(sin(2.0 * Double.pi * 440.0 * t) * 12000)
            }
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            if let sb = makePCMBuffer(samples: samples, sampleRate: sampleRate, ptsValue: Int64(offset)) {
                input.append(sb)
            }
            offset += count
            idx += 1
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw NSError(domain: "TestAudio", code: 1, userInfo: [NSLocalizedDescriptionKey: writer.error?.localizedDescription ?? "audio write failed"])
        }
    }

    private func makeClip(
        name: String, width: Int, height: Int, fpsInt: Int32, frameCount: Int,
        pixelAt: @escaping (Int, Int, Int) -> (UInt8, UInt8, UInt8),
        withAudio: Bool = false
    ) async throws -> URL {
        let videoOnly = tempURL("\(name)_video")
        let writer = try AVAssetWriter(url: videoOnly, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 12_000_000,
                AVVideoMaxKeyFrameIntervalKey: fpsInt,
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        for i in 0..<frameCount {
            let pb = bgraPixelBuffer(width: width, height: height) { x, y in pixelAt(i, x, y) }
            var ti = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: fpsInt),
                                       presentationTimeStamp: CMTime(value: CMTimeValue(i), timescale: fpsInt),
                                       decodeTimeStamp: .invalid)
            var sb: CMSampleBuffer?
            // Use format description from first sample via CMSampleBufferCreateReadyWithImageBuffer after reading track? Build directly:
            var fmt: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &fmt)
            if let fmt {
                CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescription: fmt, sampleTiming: &ti, sampleBufferOut: &sb)
            }
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            if let sb { input.append(sb) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw NSError(domain: "TestVideo", code: 1, userInfo: [NSLocalizedDescriptionKey: writer.error?.localizedDescription ?? "video write failed"])
        }
        guard withAudio else { return videoOnly }

        let audioURL = tempURL("\(name)_audio", ext: "m4a")
        let sourceDur = Double(frameCount) / Double(fpsInt)
        try await writeAudioFile(durationSeconds: sourceDur, to: audioURL)

        let comp = AVMutableComposition()
        let vAsset = AVURLAsset(url: videoOnly)
        let aAsset = AVURLAsset(url: audioURL)
        let vTracks = try await vAsset.loadTracks(withMediaType: .video)
        let aTracks = try await aAsset.loadTracks(withMediaType: .audio)
        guard let vt = vTracks.first, let at = aTracks.first else {
            throw NSError(domain: "TestCompose", code: 1)
        }
        let compV = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        let compA = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        let dur = try await vt.load(.timeRange).duration
        try compV!.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: vt, at: .zero)
        try compA!.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: at, at: .zero)

        let outURL = tempURL(name)
        guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw NSError(domain: "TestExport", code: 1)
        }
        export.outputURL = outURL
        export.outputFileType = .mp4
        await export.export()
        guard export.status == .completed else {
            throw NSError(domain: "TestExport", code: 2, userInfo: [NSLocalizedDescriptionKey: export.error?.localizedDescription ?? "export failed"])
        }
        return outURL
    }

    private func makeMovingSquareClip(name: String, width: Int = 128, height: Int = 64,
                                      fps: Int32 = 24, count: Int = 12,
                                      withAudio: Bool = false) async throws -> URL {
        let size = 20
        // Center moves from 32 to 96 across `count` frames.
        return try await makeClip(name: name, width: width, height: height, fpsInt: fps, frameCount: count, pixelAt: { i, x, y in
            let t = Double(i) / Double(max(1, count - 1))
            let centerX = 32.0 + t * 64.0
            let left = Int(centerX.rounded()) - size / 2
            let top = (height - size) / 2
            if x >= left && x < left + size && y >= top && y < top + size {
                return (242, 242, 238)
            }
            return (24, 28, 32)
        }, withAudio: withAudio)
    }

    // MARK: - Frame analysis helpers

    private func decodeAll(_ url: URL) async throws -> [DecodedFrame] {
        let reader = try await VideoFrameReader(url: url)
        var out: [DecodedFrame] = []
        while let f = try await reader.nextFrame() { out.append(f) }
        return out
    }

    private func brightCentroidX(_ frame: PixelFrame) -> Double {
        var sumX = 0.0, count = 0.0
        for y in 0..<frame.height {
            for x in 0..<frame.width {
                let i = (y * frame.width + x) * 4
                let r = Int(frame.pixels[i]), g = Int(frame.pixels[i + 1]), b = Int(frame.pixels[i + 2])
                if (r + g + b) / 3 > 150 {
                    sumX += Double(x)
                    count += 1
                }
            }
        }
        return count > 0 ? sumX / count : -1
    }

    private func meanRGB(_ frame: PixelFrame) -> (Double, Double, Double) {
        var r = 0.0, g = 0.0, b = 0.0
        let n = Double(frame.width * frame.height)
        for i in 0..<(frame.width * frame.height) {
            r += Double(frame.pixels[i * 4])
            g += Double(frame.pixels[i * 4 + 1])
            b += Double(frame.pixels[i * 4 + 2])
        }
        return (r / n, g / n, b / n)
    }

    private func lumaVariance(_ frame: PixelFrame) -> Double {
        var vals: [Double] = []
        vals.reserveCapacity(frame.width * frame.height)
        for i in 0..<(frame.width * frame.height) {
            vals.append(0.299 * Double(frame.pixels[i * 4]) + 0.587 * Double(frame.pixels[i * 4 + 1]) + 0.114 * Double(frame.pixels[i * 4 + 2]))
        }
        let mean = vals.reduce(0, +) / Double(vals.count)
        return vals.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(vals.count)
    }

    private func referenceUpscale(_ src: PixelFrame, dw: Int, dh: Int) -> [UInt8] {
        var dst = [UInt8](repeating: 0, count: dw * dh * 4)
        let sw = src.width, sh = src.height
        for y in 0..<dh {
            let sy = (Double(y) + 0.5) * Double(sh) / Double(dh) - 0.5
            let y0 = min(sh - 1, max(0, Int(floor(sy)))), y1 = min(sh - 1, max(0, Int(floor(sy))) + 1)
            let fy = min(1, max(0, sy - Double(y0)))
            for x in 0..<dw {
                let sx = (Double(x) + 0.5) * Double(sw) / Double(dw) - 0.5
                let x0 = min(sw - 1, max(0, Int(floor(sx)))), x1 = min(sw - 1, max(0, Int(floor(sx))) + 1)
                let fx = min(1, max(0, sx - Double(x0)))
                for c in 0..<4 {
                    let o00 = (y0 * sw + x0) * 4 + c, o01 = (y0 * sw + x1) * 4 + c
                    let o10 = (y1 * sw + x0) * 4 + c, o11 = (y1 * sw + x1) * 4 + c
                    let top = Double(src.pixels[o00]) * (1 - fx) + Double(src.pixels[o01]) * fx
                    let bot = Double(src.pixels[o10]) * (1 - fx) + Double(src.pixels[o11]) * fx
                    dst[(y * dw + x) * 4 + c] = UInt8(min(255, max(0, (top * (1 - fy) + bot * fy).rounded())))
                }
            }
        }
        return dst
    }

    private func psnr(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var mse = 0.0
        var count = 0
        for i in stride(from: 0, to: a.count, by: 4) {
            for c in 0..<3 {
                let d = Double(a[i + c]) - Double(b[i + c])
                mse += d * d
                count += 1
            }
        }
        mse /= Double(count)
        return mse < 1e-9 ? 99 : 10.0 * log10(255.0 * 255.0 / mse)
    }

    private func runSingle(
        url: URL, params: VideoJobParams, settings: SettingsStore,
        approve: Bool = true, progressCollector: ProgressRecorder? = nil
    ) async throws -> (VideoBatchSummary, SinkSpy) {
        let job = try await makeJob(params.mode == .interpolation ? .interpolation : .videoUpscale)
        let sink = SinkSpy()
        let runner = VideoPipelineRunner(modelRootURL: modelRoot, settings: settings)
        let prog: @Sendable (Double, String) -> Void = { p, m in
            progressCollector?.record(p, m)
        }
        let summary = try await runner.runBatch(
            urls: [url], params: params, job: job, sink: sink,
            approveSizeChange: { _ in approve }, progress: prog
        )
        await finishJob()
        return (summary, sink)
    }

    private final class ProgressRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [(Double, String)] = []
        func record(_ p: Double, _ m: String) { lock.lock(); items.append((p, m)); lock.unlock() }
        func all() -> [(Double, String)] { lock.lock(); defer { lock.unlock() }; return items }
    }

    private func assertInterpolatedMidpoint(
        decoded: [DecodedFrame], input0Centroid: Double, input1Centroid: Double,
        factor: Int, label: String
    ) {
        XCTAssertGreaterThan(decoded.count, factor + 1, "\(label): too few decoded output frames")
        let midIndex = factor / 2 // factor 2 -> 1, factor 4 -> 2
        let midCentroid = brightCentroidX(decoded[midIndex].image)
        let lo = min(input0Centroid, input1Centroid), hi = max(input0Centroid, input1Centroid)
        print("[\(label)] c0=\(input0Centroid) c1=\(input1Centroid) mid=\(midCentroid) count=\(decoded.count) dur=\(decoded.last?.ptsSeconds ?? 0)")
        XCTAssertGreaterThan(midCentroid, lo + 0.5, "\(label): midpoint frame not past start centroid (duplicate?)")
        XCTAssertLessThan(midCentroid, hi - 0.5, "\(label): midpoint frame not before end centroid")
        let expectedMid = (input0Centroid + input1Centroid) / 2.0
        let span = abs(input1Centroid - input0Centroid)
        XCTAssertEqual(midCentroid, expectedMid, accuracy: max(2.0, span * 0.35), "\(label): midpoint far from midpoint")
    }

    // MARK: - 1. RIFE interpolation

    func testRIFE2xAnd4xInterpolation() async throws {
        let settings = makeSettings()
        let clip = try await makeMovingSquareClip(name: "rife_src", width: 128, height: 64, fps: 24, count: 12)
        let srcMeta = try await VideoProbe.probe(clip)
        let srcDecoded = try await decodeAll(clip)
        let c0 = brightCentroidX(srcDecoded[0].image), c1 = brightCentroidX(srcDecoded[1].image)

        for (quality, scale, label) in [(0, 2, "RIFE2x标准"), (0, 4, "RIFE4x标准"), (2, 2, "RIFE半流2x")] {
            let params = VideoJobParams(
                mode: .interpolation, interpEngine: 0, rifeModel: 0, rifeQuality: quality, alhTier: 1,
                scale: scale, exportQuality: 2, videoTile: 0, keepAudio: true, sceneCutEnabled: true,
                sceneCut: 40, dedupEnabled: false, dedupMode: 0, dedupSmart: 0, dedupAnime: 0,
                dedupPhaseAlign: true, dedupAlgo: 0, dedupContentFps: 12, dedupProtectScenes: true,
                dedupSad: 3.0, dedupSsim: 0.97, dedupHi: 12, dedupLo: 5, dedupFrac: 0.33, dedupSceneThr: 0.01
            )
            let recorder = ProgressRecorder()
            let (summary, sink) = try await runSingle(url: clip, params: params, settings: settings, progressCollector: recorder)
            XCTAssertEqual(summary.failed, 0, "\(label) failures: \(summary.failures)")
            XCTAssertEqual(summary.succeeded, 1)
            XCTAssertEqual(sink.saved.count, 1)
            XCTAssertEqual(summary.summaryText, "完成 1 个，失败 0 个，停止 0 个")
            let item = summary.results[0]
            XCTAssertEqual(item.width, 128)
            XCTAssertEqual(item.height, 64)
            XCTAssertEqual(item.fps, Double(24 * scale), accuracy: 0.1)

            let outMeta = try await VideoProbe.probe(item.outputURL)
            XCTAssertEqual(outMeta.width, 128)
            XCTAssertEqual(outMeta.height, 64)
            let decoded = try await decodeAll(item.outputURL)
            // C# 12-frame CFR clip: 11 pairs * factor slots + factor tail slots = 12 * factor.
            XCTAssertEqual(decoded.count, 12 * scale, "\(label): expected \(12 * scale) output frames")
            let srcDur = srcMeta.durationSeconds
            let outDur = outMeta.durationSeconds
            let durErr = abs(outDur - srcDur)
            print("[\(label)] frames=\(decoded.count) srcDur=\(srcDur) outDur=\(outDur) durErr=\(durErr)")
            XCTAssertLessThanOrEqual(durErr, 0.002, "\(label): duration mismatch \(durErr)s")

            assertInterpolatedMidpoint(decoded: decoded, input0Centroid: c0, input1Centroid: c1, factor: scale, label: label)
            for f in decoded.prefix(min(6, decoded.count)) {
                XCTAssertGreaterThan(lumaVariance(f.image), 20, "\(label): blank/low-variance frame")
            }
            // Progress formula check: during processing pct <= 0.98, saving uses 0.99 message.
            let msgs = recorder.all().map { $0.1 }
            XCTAssertTrue(msgs.contains { $0.contains("正在保存 1/1 到相册") }, "\(label): missing saving message")
            for (p, m) in recorder.all() where !m.contains("正在保存") && m != "完成" {
                XCTAssertLessThanOrEqual(p, 0.98 + 1e-9)
            }
        }
    }

    func testRIFEInterpolationPreservesAACAudio() async throws {
        let settings = makeSettings()
        let clip = try await makeMovingSquareClip(name: "rife_audio_src", width: 96, height: 64, fps: 24, count: 12, withAudio: true)
        let srcAsset = AVURLAsset(url: clip)
        let srcAudioTracks = try await srcAsset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(srcAudioTracks.count, 1, "synthetic AAC track must exist")

        let params = VideoJobParams(settings: settings, mode: .interpolation, scale: 2, exportQuality: 2)
        let (summary, _) = try await runSingle(url: clip, params: params, settings: settings)
        XCTAssertEqual(summary.failed, 0, summary.failures.joinedString())
        XCTAssertTrue(summary.results[0].audioIncluded, "interpolation must keep audio by default")
        let outAsset = AVURLAsset(url: summary.results[0].outputURL)
        let outAudio = try await outAsset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(outAudio.count, 1)
    }

    // MARK: - 2. ALH Frame interpolation

    func testALHFrameInterpolationTiersAndScales() async throws {
        let settings = makeSettings()
        let clip = try await makeMovingSquareClip(name: "alh_src", width: 128, height: 64, fps: 24, count: 12)
        let srcMeta = try await VideoProbe.probe(clip)
        let srcDecoded = try await decodeAll(clip)
        let c0 = brightCentroidX(srcDecoded[0].image), c1 = brightCentroidX(srcDecoded[1].image)

        for (tier, scale, label) in [(1, 2, "ALH标准2x"), (1, 3, "ALH标准3x"), (0, 2, "ALH-Lite2x"), (2, 2, "ALH-Pro2x")] {
            let params = VideoJobParams(
                mode: .interpolation, interpEngine: 1, rifeModel: 0, rifeQuality: 0, alhTier: tier,
                scale: scale, exportQuality: 2, videoTile: 0, keepAudio: true, sceneCutEnabled: true,
                sceneCut: 40, dedupEnabled: false, dedupMode: 0, dedupSmart: 0, dedupAnime: 0,
                dedupPhaseAlign: true, dedupAlgo: 0, dedupContentFps: 12, dedupProtectScenes: true,
                dedupSad: 3.0, dedupSsim: 0.97, dedupHi: 12, dedupLo: 5, dedupFrac: 0.33, dedupSceneThr: 0.01
            )
            let (summary, _) = try await runSingle(url: clip, params: params, settings: settings)
            XCTAssertEqual(summary.failed, 0, "\(label): \(summary.failures)")
            let item = summary.results[0]
            let outMeta = try await VideoProbe.probe(item.outputURL)
            let decoded = try await decodeAll(item.outputURL)
            XCTAssertEqual(decoded.count, 12 * scale, "\(label): frame count mismatch")
            let durErr = abs(outMeta.durationSeconds - srcMeta.durationSeconds)
            print("[\(label)] frames=\(decoded.count) outDur=\(outMeta.durationSeconds) durErr=\(durErr)")
            XCTAssertLessThanOrEqual(durErr, 0.002)
            assertInterpolatedMidpoint(decoded: decoded, input0Centroid: c0, input1Centroid: c1, factor: scale, label: label)
            XCTAssertGreaterThan(lumaVariance(decoded[1].image), 20)
        }
    }

    // MARK: - 3. Video upscale

    func testVideoUpscaleDimensionsDurationAudioAndPSNR() async throws {
        let settings = makeSettings()
        let width = 64, height = 64, fps: Int32 = 24, count = 6
        let clip = try await makeClip(name: "upscale_src", width: width, height: height, fpsInt: fps, frameCount: count, pixelAt: { i, x, y in
            let lx = x + i * 3
            if (lx >= 14 && lx < 44 && y >= 16 && y < 48) {
                // Structured inner pattern so SR has texture to preserve.
                let checker = ((x / 4 + y / 4) % 2 == 0) ? 230 : 180
                return (UInt8(checker), UInt8(min(255, checker + 10)), 150)
            }
            return (30, 34, 40)
        }, withAudio: true)

        let srcMeta = try await VideoProbe.probe(clip)
        let srcDecoded = try await decodeAll(clip)
        var params = VideoJobParams(settings: settings, mode: .upscale, scale: 2, exportQuality: 2, upscaleModel: 0)
        params.keepAudio = true

        let (summary, sink) = try await runSingle(url: clip, params: params, settings: settings)
        XCTAssertEqual(summary.failed, 0, summary.failures.joinedString())
        XCTAssertEqual(summary.succeeded, 1)
        XCTAssertEqual(sink.saved.count, 1)
        let item = summary.results[0]
        XCTAssertEqual(item.width, width * 2)
        XCTAssertEqual(item.height, height * 2)
        XCTAssertEqual(item.frameCount, count, "upscale frame count must equal input frame count")
        XCTAssertTrue(item.audioIncluded, "upscale keepAudio=true should preserve audio")
        let outAsset = AVURLAsset(url: item.outputURL)
        let outAudio = try await outAsset.loadTracks(withMediaType: .audio)
        XCTAssertFalse(outAudio.isEmpty)

        let decoded = try await decodeAll(item.outputURL)
        XCTAssertEqual(decoded.count, count)
        let durErr = abs(item.durationSeconds - srcMeta.durationSeconds)
        print("[Upscale2x] frames=\(item.frameCount) size=\(item.width)x\(item.height) outDur=\(item.durationSeconds) srcDur=\(srcMeta.durationSeconds) durErr=\(durErr)")
        let outDur = try await VideoProbe.probe(item.outputURL).durationSeconds
        XCTAssertLessThanOrEqual(abs(outDur - srcMeta.durationSeconds), 0.02)

        let ref = referenceUpscale(srcDecoded[1].image, dw: width * 2, dh: height * 2)
        let measuredPSNR = psnr(decoded[1].image.pixels, ref)
        print("[Upscale2x] PSNR vs bilinear-ref frame1 = \(measuredPSNR) dB")
        XCTAssertGreaterThanOrEqual(measuredPSNR, 15.0)
    }


    // MARK: - 4. Dedup and scene cut

    func testDedupPreservesDurationAndHoldsIntervals() async throws {
        let settings = makeSettings()
        let width = 128, height = 64, fps: Int32 = 24, count = 16
        // Frames 0...4 identical; frames 5...15 move by 4px each.
        let clip = try await makeClip(name: "dedup_src", width: width, height: height, fpsInt: fps, frameCount: count, pixelAt: { i, x, y in
            let framePos = i < 5 ? 0 : i - 4
            let left = 20 + framePos * 5
            if x >= left && x < left + 20 && y >= 22 && y < 42 { return (240, 240, 240) }
            return (20, 24, 28)
        })
        let srcMeta = try await VideoProbe.probe(clip)
        var params = VideoJobParams(settings: settings, mode: .interpolation, scale: 2, exportQuality: 2)
        params.dedupEnabled = true
        params.dedupMode = 2   // 手动
        params.dedupAlgo = 2   // 重复帧检测 (mpdecimate)
        params.dedupPhaseAlign = false

        let (summary, _) = try await runSingle(url: clip, params: params, settings: settings)
        XCTAssertEqual(summary.failed, 0, summary.failures.joinedString())
        let item = summary.results[0]
        let decoded = try await decodeAll(item.outputURL)
        let outMeta = try await VideoProbe.probe(item.outputURL)
        let durErr = abs(outMeta.durationSeconds - srcMeta.durationSeconds)
        print("[Dedup] srcFrames=\(count) outFrames=\(item.frameCount) outDur=\(outMeta.durationSeconds) srcDur=\(srcMeta.durationSeconds) durErr=\(durErr)")
        XCTAssertLessThanOrEqual(durErr, 0.002, "dedup must preserve exact duration")
        XCTAssertGreaterThan(decoded.count, 4, "dedup clip must produce valid frames")
        let dedupLogs = LogStore.shared.recentLines(100).filter { $0.contains("去除重复帧完成") }
        XCTAssertFalse(dedupLogs.isEmpty, "dedup completion log must be emitted")
        if let log = dedupLogs.last, let range = log.range(of: "共去除 ") {
            let tail = log[range.upperBound...]
            let numStr = tail.prefix { $0.isNumber }
            let removed = Int(numStr) ?? 0
            print("[Dedup] removed duplicate frames count = \(removed)")
            XCTAssertGreaterThan(removed, 0, "repeated static frames should be deduplicated by engine")
        }
    }

    func testSceneCutNotInterpolatedAcrossAndCutPTSExists() async throws {
        let settings = makeSettings()
        let width = 128, height = 64, fps: Int32 = 24, count = 12, cutIndex = 6
        // Scene A (0..<6): bright square on dark bg, moving slowly. Scene B (>=6): totally different bg (200, 60, 60) and bright cyan square on right.
        let clip = try await makeClip(name: "cut_src", width: width, height: height, fpsInt: fps, frameCount: count, pixelAt: { i, x, y in
            if i < cutIndex {
                let left = 16 + i * 2
                if x >= left && x < left + 22 && y >= 20 && y < 42 { return (240, 240, 240) }
                return (22, 24, 28)
            } else {
                if x >= 92 && x < 114 && y >= 18 && y < 44 { return (30, 240, 240) }
                return (195, 55, 55)
            }
        })
        var params = VideoJobParams(settings: settings, mode: .interpolation, scale: 2, exportQuality: 2)
        params.sceneCutEnabled = true
        params.sceneCut = 40
        params.dedupEnabled = false

        let (summary, _) = try await runSingle(url: clip, params: params, settings: settings)
        XCTAssertEqual(summary.failed, 0, summary.failures.joinedString())
        let decoded = try await decodeAll(summary.results[0].outputURL)
        let cutPTS = Double(cutIndex) / Double(fps)
        let cutMatches = decoded.indices.filter { abs(decoded[$0].ptsSeconds - cutPTS) <= 0.001 }
        print("[SceneCut] output PTS around cut: \(decoded.map { String(format: "%.4f", $0.ptsSeconds) }.joined(separator: ","))")
        XCTAssertFalse(cutMatches.isEmpty, "must have output frame PTS within 1ms of cut PTS")

        if let firstAfterCut = cutMatches.first {
            let atCut = meanRGB(decoded[firstAfterCut].image)
            // At cut PTS the frame is scene B (high red ~195, low blue), not interpolated 50/50 blend.
            XCTAssertGreaterThan(atCut.0, 140, "cut frame should belong to new scene R channel, got \(atCut)")
            if firstAfterCut > 0 {
                let before = meanRGB(decoded[firstAfterCut - 1].image)
                XCTAssertLessThan(before.0, 90, "frame before cut PTS must remain scene A (held, not blended), got \(before)")
            }
            // Cut-span slots (indices (cutIndex-1)*2 ... cutIndex*2 - 1) all hold frame cutIndex-1 (scene A).
            for k in ((cutIndex - 1) * 2)..<(cutIndex * 2) where k < decoded.count {
                let m = meanRGB(decoded[k].image)
                XCTAssertLessThan(m.0, 90, "cut span slot \(k) should hold pre-cut frame, got meanRGB \(m)")
            }
        }
    }

    // MARK: - 5. High-fps skip (>= 120fps)

    func testHighFpsSourceSkipped() async throws {
        let settings = makeSettings()
        let clip = try await makeMovingSquareClip(name: "fps120", width: 96, height: 64, fps: 120, count: 8)
        let meta = try await VideoProbe.probe(clip)
        print("[120fps] probed fps=\(meta.fps) sourceFps=\(meta.sourceFps)")
        XCTAssertGreaterThanOrEqual(meta.fps, 119.0, "test fixture must have ~120fps metadata")

        var params = VideoJobParams(settings: settings, mode: .interpolation, scale: 2, exportQuality: 2)
        params.dedupEnabled = false
        let (summary, sink) = try await runSingle(url: clip, params: params, settings: settings)
        XCTAssertEqual(summary.skippedReasons.count, 1, "120fps clip should be skipped with reason")
        XCTAssertEqual(summary.succeeded, 0)
        XCTAssertEqual(summary.failed, 0)
        XCTAssertTrue(sink.saved.isEmpty)
        print("[120fps] skip reason: \(summary.skippedReasons[0])")
    }

    // MARK: - 6. Batch failure & cancellation semantics

    func testBatchPartialFailureContinuesAndSummaryMatchesCSharp() async throws {
        let settings = makeSettings()
        let corrupt = tempURL("corrupt")
        try Data("not an mp4 at all".utf8).write(to: corrupt)
        let valid = try await makeMovingSquareClip(name: "batch_valid", width: 96, height: 64, fps: 24, count: 10)
        var params = VideoJobParams(settings: settings, mode: .interpolation, scale: 2, exportQuality: 2)
        params.dedupEnabled = false

        let job = try await makeJob(.interpolation)
        let sink = SinkSpy()
        let runner = VideoPipelineRunner(modelRootURL: modelRoot, settings: settings)
        let multi = try await runner.runBatch(
            urls: [corrupt, valid], params: params, job: job, sink: sink,
            approveSizeChange: { _ in true }
        )
        await finishJob()
        XCTAssertEqual(multi.total, 2)
        XCTAssertEqual(multi.succeeded, 1)
        XCTAssertEqual(multi.failed, 1)
        XCTAssertEqual(multi.failures.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: multi.results[0].outputURL.path))
        XCTAssertEqual(sink.saved.count, 1)
        XCTAssertFalse(multi.stoppedByUser)
        XCTAssertEqual(multi.summaryText, "完成 1 个，失败 1 个，停止 0 个")

        // Single corrupt item: failed = 1, batch terminates with Failed 1 summary (C# BatchResult non-throwing).
        let job2 = try await makeJob(.interpolation)
        let single = try await runner.runBatch(
            urls: [corrupt], params: params, job: job2, sink: sink,
            approveSizeChange: { _ in true }
        )
        await finishJob()
        XCTAssertEqual(single.succeeded, 0)
        XCTAssertEqual(single.failed, 1)
        XCTAssertEqual(single.summaryText, "完成 0 个，失败 1 个，停止 0 个")
    }

    func testBatchCancellationDiscardsBatchOutputsAndCleansTemps() async throws {
        let settings = makeSettings()
        // 60-frame clip x4 gives enough RIFE pairs for cancellation to land mid-batch.
        let clip1 = try await makeMovingSquareClip(name: "cancel1", width: 128, height: 64, fps: 24, count: 60)
        let clip2 = try await makeMovingSquareClip(name: "cancel2", width: 128, height: 64, fps: 24, count: 60)
        var params = VideoJobParams(settings: settings, mode: .interpolation, scale: 4, exportQuality: 2)
        params.dedupEnabled = false

        let exportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ALHExports", isDirectory: true)
        let beforeFiles = (try? FileManager.default.contentsOfDirectory(atPath: exportDir.path)) ?? []

        let job = try await makeJob(.interpolation)
        let sink = SinkSpy()
        let runner = VideoPipelineRunner(modelRootURL: modelRoot, settings: settings)

        let cancelTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            await MainActor.run { JobCenter.shared.cancel() }
        }
        let summary = try await runner.runBatch(
            urls: [clip1, clip2], params: params, job: job, sink: sink,
            approveSizeChange: { _ in true }
        )
        cancelTask.cancel()
        await finishJob()

        XCTAssertTrue(summary.stoppedByUser, "summary should report stoppedByUser")
        XCTAssertEqual(summary.succeeded, 0)
        XCTAssertTrue(sink.saved.isEmpty, "album sink must not be called on cancelled batch")
        let afterFiles = (try? FileManager.default.contentsOfDirectory(atPath: exportDir.path)) ?? []
        XCTAssertEqual(Set(afterFiles), Set(beforeFiles), "no leaked mp4s or temp files from cancelled batch in output directory")
    }
}

private extension Array where Element == String {
    func joinedString() -> String { joined(separator: " | ") }
}
