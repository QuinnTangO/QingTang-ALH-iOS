// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import XCTest
import AVFoundation
import CoreMedia
import CoreGraphics
import AudioToolbox
import ALHVideoIO

final class ALHVideoIOTests: XCTestCase {
    private var tempFiles: [URL] = []

    override func tearDownWithError() throws {
        for u in tempFiles { try? FileManager.default.removeItem(at: u) }
        tempFiles.removeAll()
        try super.tearDownWithError()
    }

    private func tempURL(_ prefix: String, ext: String = "mp4") -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ALHVideoIOTests", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appendingPathComponent("\(prefix)_\(UUID().uuidString.prefix(8)).\(ext)")
        try? FileManager.default.removeItem(at: u)
        tempFiles.append(u)
        return u
    }

    private func makeQuadrantCGImage(w: Int, h: Int) -> CGImage {
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                if x * 2 < w && y * 2 < h { px[i] = 255; px[i + 1] = 0; px[i + 2] = 0 }
                else if x * 2 >= w && y * 2 < h { px[i] = 0; px[i + 1] = 255; px[i + 2] = 0 }
                else if x * 2 < w && y * 2 >= h { px[i] = 0; px[i + 1] = 0; px[i + 2] = 255 }
                else { px[i] = 255; px[i + 1] = 255; px[i + 2] = 0 }
            }
        }
        return px.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        }
    }

    private func makeVideoSample(pb: CVPixelBuffer, format: CMVideoFormatDescription, pts: Double, dur: Double) -> CMSampleBuffer? {
        var ti = CMSampleTimingInfo(duration: CMTime(seconds: dur, preferredTimescale: 1_000_000), presentationTimeStamp: CMTime(seconds: pts, preferredTimescale: 1_000_000), decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescription: format, sampleTiming: &ti, sampleBufferOut: &sb)
        return sb
    }

    private func makeSyntheticSource(width: Int = 320, height: Int = 180, fps: Double = 30, frameCount: Int = 48, transform: CGAffineTransform? = nil, audio: String? = nil, audioRate: Int = 44100, audioChannels: Int = 2) async throws -> URL {
        let vTemp = tempURL("v_only")
        let vWriter = try AVAssetWriter(url: vTemp, fileType: .mp4)
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000, AVVideoAllowFrameReorderingKey: false]
        ])
        if let t = transform { vIn.transform = t }
        vWriter.add(vIn); vWriter.startWriting(); vWriter.startSession(atSourceTime: .zero)
        let img = makeQuadrantCGImage(w: width, h: height)
        var fd: CMVideoFormatDescription?
        for i in 0..<frameCount {
            var pbOpt: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &pbOpt)
            let pb = pbOpt!
            CVPixelBufferLockBaseAddress(pb, [])
            let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue))!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
            CVPixelBufferUnlockBaseAddress(pb, [])
            if fd == nil { CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &fd) }
            while !vIn.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 200_000) }
            vIn.append(makeVideoSample(pb: pb, format: fd!, pts: Double(i) / fps, dur: 1.0 / fps)!)
        }
        vIn.markAsFinished()
        await vWriter.finishWriting()

        guard let audioKind = audio else { return vTemp }

        // Audio track via AVAssetReader on temp audio file, muxed via AVAssetWriter with concurrent-safe interleave
        let aExt = audioKind == "alac" ? "m4a" : "mp4"
        let aTemp = tempURL("a_only", ext: aExt)
        let aWriter = try AVAssetWriter(url: aTemp, fileType: audioKind == "alac" ? .m4a : .mp4)
        let aSettings: [String: Any] = audioKind == "alac"
            ? [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: audioRate, AVNumberOfChannelsKey: audioChannels, AVEncoderBitDepthHintKey: 16]
            : [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: audioRate, AVNumberOfChannelsKey: audioChannels, AVEncoderBitRateKey: 128_000]
        let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: aSettings)
        aWriter.add(aIn); aWriter.startWriting(); aWriter.startSession(atSourceTime: .zero)
        var asbd = AudioStreamBasicDescription(mSampleRate: Double(audioRate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked, mBytesPerPacket: UInt32(audioChannels * 2), mFramesPerPacket: 1, mBytesPerFrame: UInt32(audioChannels * 2), mChannelsPerFrame: UInt32(audioChannels), mBitsPerChannel: 16, mReserved: 0)
        var pfmtOpt: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &pfmtOpt)
        let total = Int(Double(audioRate) * (Double(frameCount) / fps + 0.4))
        var offset = 0
        while offset < total {
            let n = min(1024, total - offset)
            let pcm = [Int16](repeating: 1000, count: n * audioChannels)
            let len = pcm.count * 2
            var bbOpt: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: len, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: len, flags: 0, blockBufferOut: &bbOpt)
            let bb = bbOpt!
            pcm.withUnsafeBytes { raw in _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: bb, offsetIntoDestination: 0, dataLength: len) }
            var ti = CMSampleTimingInfo(duration: CMTime(value: Int64(n), timescale: CMTimeScale(audioRate)), presentationTimeStamp: CMTime(value: Int64(offset), timescale: CMTimeScale(audioRate)), decodeTimeStamp: .invalid)
            var sb: CMSampleBuffer?
            CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: bb, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: pfmtOpt!, sampleCount: n, sampleTimingEntryCount: 1, sampleTimingArray: &ti, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sb)
            while !aIn.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 200_000) }
            aIn.append(sb!)
            offset += n
        }
        aIn.markAsFinished()
        await aWriter.finishWriting()

        // Mux via AVAssetExportSession-free path: AVAssetWriter with two concurrent feeder tasks
        let out = tempURL("src_mux")
        let mw = try AVAssetWriter(url: out, fileType: .mp4)
        let mva = AVURLAsset(url: vTemp), maa = AVURLAsset(url: aTemp)
        let vt = try await mva.loadTracks(withMediaType: .video).first!
        let at = try await maa.loadTracks(withMediaType: .audio).first!
        let mvIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: try await vt.load(.formatDescriptions).first)
        let maIn = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: try await at.load(.formatDescriptions).first)
        mw.add(mvIn); mw.add(maIn)
        mw.startWriting(); mw.startSession(atSourceTime: .zero)
        async let feedV: Void = feedTrack(asset: mva, track: vt, input: mvIn)
        async let feedA: Void = feedTrack(asset: maa, track: at, input: maIn)
        _ = try await (feedV, feedA)
        mvIn.markAsFinished(); maIn.markAsFinished()
        await mw.finishWriting()
        try? FileManager.default.removeItem(at: vTemp)
        try? FileManager.default.removeItem(at: aTemp)
        tempFiles.removeAll { $0 == vTemp || $0 == aTemp }
        return out
    }

    private func feedTrack(asset: AVAsset, track: AVAssetTrack, input: AVAssetWriterInput) async throws {
        let r = try AVAssetReader(asset: asset)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        r.add(o); r.startReading()
        while let sb = o.copyNextSampleBuffer() {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 200_000) }
            input.append(sb)
        }
    }

    func testProbeAndDecodeCFRAndScaling() async throws {
        let url = try await makeSyntheticSource(width: 320, height: 180, fps: 30, frameCount: 48)
        let meta = try await VideoProbe.probe(url)
        XCTAssertEqual(meta.width, 320)
        XCTAssertEqual(meta.height, 180)
        XCTAssertEqual(meta.codedWidth, 320)
        XCTAssertEqual(meta.codedHeight, 180)
        XCTAssertEqual(meta.fps, 30, accuracy: 0.01)
        XCTAssertEqual(meta.durationSeconds, 1.6, accuracy: 0.01)
        XCTAssertFalse(meta.hasAudio)

        let reader = try await VideoFrameReader(url: url)
        var count = 0
        var lastPts = -1.0
        while let f = try await reader.nextFrame() {
            if count > 0 { XCTAssertGreaterThan(f.ptsSeconds, lastPts) }
            XCTAssertEqual(f.ptsSeconds, Double(count) / 30.0, accuracy: 1e-4)
            XCTAssertEqual(f.image.width, 320)
            XCTAssertEqual(f.image.height, 180)
            lastPts = f.ptsSeconds
            count += 1
        }
        XCTAssertEqual(count, 48)

        let scaled = try await VideoFrameReader(url: url, targetWidth: 160)
        let firstScaled = try await scaled.nextFrame()
        XCTAssertEqual(firstScaled?.image.width, 160)
        XCTAssertEqual(firstScaled?.image.height, 90)
    }

    func testRotationAndMirror() async throws {
        let rot = try await makeSyntheticSource(width: 40, height: 20, fps: 30, frameCount: 4, transform: CGAffineTransform(rotationAngle: .pi / 2))
        let meta = try await VideoProbe.probe(rot)
        XCTAssertEqual(meta.width, 20)
        XCTAssertEqual(meta.height, 40)
        XCTAssertEqual(meta.rotationDegrees, 90)
        let r = try await VideoFrameReader(url: rot)
        let f = try await r.nextFrame()
        XCTAssertEqual(f?.image.width, 20)
        XCTAssertEqual(f?.image.height, 40)
        if let img = f?.image {
            let tl = (Int(img.pixels[0]), Int(img.pixels[1]), Int(img.pixels[2]))
            XCTAssertGreaterThan(tl.2, 180) // TL blue after 90 CW
            XCTAssertLessThan(tl.0, 50)
        }

        let mirT = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 40, ty: 0)
        let mir = try await makeSyntheticSource(width: 40, height: 20, fps: 30, frameCount: 4, transform: mirT)
        let mMeta = try await VideoProbe.probe(mir)
        XCTAssertTrue(mMeta.isMirrored)
    }

    func testBitrateFormulaAndVFRDuration() async throws {
        XCTAssertEqual(VideoEncodePolicy.bitrateBps(sourceBitrate: 0, width: 1920, height: 1080, fps: 30, exportQuality: 0, interpFactor: 1), 2_488_320)
        XCTAssertEqual(VideoEncodePolicy.bitrateBps(sourceBitrate: 0, width: 640, height: 360, fps: 30, exportQuality: 2, interpFactor: 1), 3_000_000)
        XCTAssertEqual(VideoEncodePolicy.bitrateBps(sourceBitrate: 50_000_000, width: 640, height: 360, fps: 30, exportQuality: 2, interpFactor: 3), 70_000_000)
        XCTAssertEqual(VideoEncodePolicy.bitrateBps(sourceBitrate: 40_000_000, width: 1280, height: 720, fps: 60, exportQuality: 3, interpFactor: 2), 54_000_000)
        XCTAssertEqual(VideoEncodePolicy.nominalFps(sourceFps: 29.97, factor: 2), 60)

        let src = try await makeSyntheticSource()
        let srcReader = try await VideoFrameReader(url: src)
        var frames: [DecodedFrame] = []
        while let f = try await srcReader.nextFrame() { frames.append(f) }

        let out = tempURL("vfr_out")
        let spec = VideoEncodeSpec(width: 320, height: 180, sourceFps: 30, exportQuality: 2, sourceBitrateBps: 10_000_000, keepAudio: false)
        let w = try await VideoFrameWriter(url: out, spec: spec, audioSourceURL: nil)
        var expectedDur = 0.0
        var pts = 0.0
        for i in 0..<40 {
            let d = (i % 2 == 0) ? 1.0 / 30.0 : 1.0 / 60.0
            try await w.append(frame: frames[i % frames.count].image, ptsSeconds: pts)
            pts += d
            expectedDur += d
        }
        let res = try await w.finish(expectedVideoDurationSeconds: expectedDur)
        XCTAssertEqual(res.frameCount, 40)
        let p = try await VideoProbe.probe(out)
        XCTAssertEqual(p.durationSeconds, expectedDur, accuracy: 0.002)
    }

    func testAudioPassthroughTranscodeAndSilentRules() async throws {
        // AAC passthrough
        let aacSrc = try await makeSyntheticSource(audio: "aac")
        let passOut = tempURL("pass")
        let specKeep = VideoEncodeSpec(width: 320, height: 180, sourceFps: 30, exportQuality: 2, sourceBitrateBps: 5_000_000, keepAudio: true)
        let frames = try await decodeFrames(aacSrc)
        let w1 = try await VideoFrameWriter(url: passOut, spec: specKeep, audioSourceURL: aacSrc)
        for f in frames { try await w1.append(frame: f.image, ptsSeconds: f.ptsSeconds) }
        let r1 = try await w1.finish(expectedVideoDurationSeconds: 1.6)
        XCTAssertTrue(r1.audioIncluded && !r1.audioTranscoded)
        let m1 = try await VideoProbe.probe(passOut)
        XCTAssertTrue(m1.hasAudio && m1.audioIsAAC)
        XCTAssertEqual(m1.durationSeconds, 1.6, accuracy: 0.04)

        // ALAC transcode to AAC
        let alacSrc = try await makeSyntheticSource(audio: "alac")
        let transOut = tempURL("trans")
        let w2 = try await VideoFrameWriter(url: transOut, spec: specKeep, audioSourceURL: alacSrc)
        for f in frames { try await w2.append(frame: f.image, ptsSeconds: f.ptsSeconds) }
        let r2 = try await w2.finish(expectedVideoDurationSeconds: 1.6)
        XCTAssertTrue(r2.audioIncluded && r2.audioTranscoded)
        let m2 = try await VideoProbe.probe(transOut)
        XCTAssertTrue(m2.audioIsAAC)
        XCTAssertEqual(m2.audioChannels, 2)
        XCTAssertTrue(VideoAudioPolicy.isWhitelistedRate(m2.audioSampleRate))
        XCTAssertEqual(m2.durationSeconds, 1.6, accuracy: 0.04)

        // keepAudio false -> no audio track
        let specOff = VideoEncodeSpec(width: 320, height: 180, sourceFps: 30, exportQuality: 2, sourceBitrateBps: 5_000_000, keepAudio: false)
        let offOut = tempURL("off")
        let w3 = try await VideoFrameWriter(url: offOut, spec: specOff, audioSourceURL: aacSrc)
        for f in frames { try await w3.append(frame: f.image, ptsSeconds: f.ptsSeconds) }
        _ = try await w3.finish(expectedVideoDurationSeconds: 1.6)
        let mOff = try await VideoProbe.probe(offOut)
        XCTAssertFalse(mOff.hasAudio)

        // Silent source with keepAudio=true -> succeeds video-only
        let silentSrc = try await makeSyntheticSource()
        let silOut = tempURL("silent")
        let w4 = try await VideoFrameWriter(url: silOut, spec: specKeep, audioSourceURL: silentSrc)
        for f in frames { try await w4.append(frame: f.image, ptsSeconds: f.ptsSeconds) }
        let r4 = try await w4.finish(expectedVideoDurationSeconds: 1.6)
        XCTAssertFalse(r4.audioIncluded)
    }

    func testPlannerShrinkAndMaxInputSide() throws {
        var meta = VideoMeta(durationSeconds: 1, width: 3840, height: 2160, codedWidth: 3840, codedHeight: 2160, fps: 30, sourceFps: 30, bitrateBps: 20_000_000)
        let plan = try VideoPlanner.plan(meta: meta, isInterpolation: false, scale: 4, exportQuality: 2)
        XCTAssertTrue(plan.needsApproval)
        XCTAssertTrue(plan.approvalReason.contains("保留原片帧数和时长。仅对本次任务生效。"))
        if let n = VideoPlanner.nextShrinkProposal(meta: meta, currentWidth: 4096, currentHeight: 2304, isInterpolation: false, scale: 4) {
            XCTAssertEqual(n.width, 4080) // 4096 - 16 exact 16px step
        } else {
            XCTFail("expected shrink proposal")
        }
        meta.width = 8000
        XCTAssertThrowsError(try VideoPlanner.plan(meta: meta, isInterpolation: false, scale: 1, exportQuality: 2)) { err in
            XCTAssertTrue(err.localizedDescription.contains("4096"))
        }
        XCTAssertTrue(VideoAudioPolicy.preserveErrorPrefix == "无法保留原片声音，请先将音频转为 AAC 再试")
    }

    private func decodeFrames(_ url: URL) async throws -> [DecodedFrame] {
        let r = try await VideoFrameReader(url: url)
        var out: [DecodedFrame] = []
        while let f = try await r.nextFrame() { out.append(f) }
        return out
    }
}
