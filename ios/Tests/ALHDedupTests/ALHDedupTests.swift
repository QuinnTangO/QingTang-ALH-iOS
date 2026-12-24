import XCTest
import Foundation
import CoreGraphics
import ALHCore
import ALHPixel
import ALHDedup

final class ALHDedupTests: XCTestCase {

    // MARK: - Helpers

    private func uniform(_ v: UInt8, w: Int = 64, h: Int = 48) -> DedupGrayFrame {
        DedupGrayFrame(data: [UInt8](repeating: v, count: w * h), width: w, height: h)
    }

    private func gradient(drawing: Int, w: Int = 64, h: Int = 48) -> DedupGrayFrame {
        var d = [UInt8](repeating: 0, count: w * h)
        let shift = (drawing % 32) * 2
        for y in 0..<h {
            for x in 0..<w {
                d[y * w + x] = UInt8(((x + shift) * 255 / 96 + (y % 8) * 10 + drawing * 2) % 256)
            }
        }
        return DedupGrayFrame(data: d, width: w, height: h)
    }

    private func rgba(from g: DedupGrayFrame) -> PixelFrame {
        var px = [UInt8](repeating: 255, count: g.width * g.height * 4)
        for i in 0..<(g.width * g.height) {
            px[i * 4] = g.data[i]
            px[i * 4 + 1] = g.data[i]
            px[i * 4 + 2] = g.data[i]
        }
        return PixelFrame(width: g.width, height: g.height, pixels: px)
    }

    // MARK: - Enums & Policy

    func testEnumRawValuesAndDivisorTable() {
        XCTAssertEqual(VideoDedupMode.smart.rawValue, 0)
        XCTAssertEqual(VideoDedupMode.anime.rawValue, 1)
        XCTAssertEqual(VideoDedupMode.manual.rawValue, 2)
        XCTAssertEqual(DedupSmartPreset.balanced.rawValue, 0)
        XCTAssertEqual(DedupSmartPreset.aggressive.rawValue, 1)
        XCTAssertEqual(DedupSmartPreset.conservative.rawValue, 2)
        XCTAssertEqual(DedupManualAlgorithm.contentFps.rawValue, 0)
        XCTAssertEqual(DedupManualAlgorithm.frameDiffSsim.rawValue, 1)
        XCTAssertEqual(DedupManualAlgorithm.mpDecimate.rawValue, 2)
        XCTAssertEqual(DedupManualAlgorithm.sceneThreshold.rawValue, 3)
        XCTAssertEqual(DedupAlgorithms.animeDivisors, [2.0, 3.0, 2.5, 1.6, 4.0])
        XCTAssertEqual(DedupAlgorithms.animeLabels, ["去除一拍二", "去除一拍三", "去除一拍二与一拍三", "半拍二", "去除一拍四"])
        XCTAssertEqual(DedupTier.force(0), 1.0)
        XCTAssertEqual(DedupTier.force(1), 1.5)
        XCTAssertEqual(DedupTier.force(2), 0.7)
    }

    func testSettingsStoreMapping() {
        let suite = "ALHDedupTests.\(UUID().uuidString)"
        let s = SettingsStore(suiteName: suite)
        s.dedupEnabled = true
        s.dedupMode = 1
        s.dedupSmart = 2
        s.dedupAnime = 3
        s.dedupAlgo = 1
        s.dedupContentFps = 15.5
        s.dedupPhaseAlign = false
        s.dedupProtectScenes = false
        s.dedupSad = 4.0
        s.dedupSsim = 0.98
        s.dedupHi = 16
        s.dedupLo = 7
        s.dedupFrac = 0.5
        s.dedupSceneThr = 0.03
        let p = VideoDedupPolicy(settings: s)
        XCTAssertTrue(p.enabled)
        XCTAssertEqual(p.level, 1)
        XCTAssertEqual(p.smartMode, 2)
        XCTAssertEqual(p.animeIndex, 3)
        XCTAssertEqual(p.manualAlgo, 1)
        XCTAssertEqual(p.manualContentFps, 15.5)
        XCTAssertFalse(p.phaseAlign)
        XCTAssertFalse(p.protectScenes)
        XCTAssertEqual(p.sadThr, 4.0)
        XCTAssertEqual(p.ssimThr, 0.98)
        XCTAssertEqual(p.mpHi, 16)
        XCTAssertEqual(p.mpLo, 7)
        XCTAssertEqual(p.mpFrac, 0.5)
        XCTAssertEqual(p.sceneThr, 0.03)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: - FloatingGridCursor exact C# ToEven grid steps

    func testFloatingGridCursorExactSteps() {
        let expected: [[Int]] = [
            [0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 29],
            [0, 3, 6, 9, 12, 15, 18, 21, 24, 27, 29],
            [0, 2, 5, 8, 10, 12, 15, 18, 20, 22, 25, 28, 29],
            [0, 2, 3, 5, 6, 8, 10, 11, 13, 14, 16, 18, 19, 21, 22, 24, 26, 27, 29],
            [0, 4, 8, 12, 16, 20, 24, 28, 29],
        ]
        for gear in 0..<5 {
            let g = FloatingGridCursor(interval: DedupAlgorithms.animeDivisor(gear), phase: 0)
            let kept = (0..<30).filter { g.shouldKeep($0, isFirstFrame: $0 == 0, isLastFrame: $0 == 29) }
            XCTAssertEqual(kept, expected[gear], "gear \(gear)")
        }
    }

    func testPhaseAlignmentTrueVsFalse() {
        var frames = [gradient(drawing: 0)]
        for i in 1..<40 { frames.append(gradient(drawing: (i + 1) / 2)) }
        XCTAssertEqual(DedupAlgorithms.estimateGridPhase(frames, 2.0), 1)
        let pAlign = VideoDedupPolicy(enabled: true, level: 1, animeIndex: 0, phaseAlign: true)
        let pNo = VideoDedupPolicy(enabled: true, level: 1, animeIndex: 0, phaseAlign: false)
        let planA = DedupAnalyzer.analyze(frames: frames, policy: pAlign, srcFps: 24)
        let planN = DedupAnalyzer.analyze(frames: frames, policy: pNo, srcFps: 24)
        XCTAssertEqual(planA.gridPhase, 1)
        XCTAssertEqual(planN.gridPhase, 0)
        XCTAssertNotEqual(planA.keptIndices, planN.keptIndices)
        XCTAssertFalse(planA.summary.isEmpty)
    }

    // MARK: - BlockSsim / FrameMotionStats / ContentFpsConfidence

    func testBlockSsimAndMotionStats() {
        // Two 16x16 blocks: first identical (1.0), second uniform 100 vs 200.
        var a = [UInt8](repeating: 128, count: 32 * 16)
        var b = [UInt8](repeating: 128, count: 32 * 16)
        for y in 0..<16 {
            for x in 16..<32 { a[y * 32 + x] = 100; b[y * 32 + x] = 200 }
        }
        let expectedB2 = (2.0 * 100.0 * 200.0 + 6.5025) / (10000.0 + 40000.0 + 6.5025)
        XCTAssertEqual(DedupAlgorithms.blockSsim(a, b, w: 32, h: 16), (1.0 + expectedB2) / 2.0, accuracy: 1e-9)

        let ma = [UInt8](repeating: 100, count: 1600)
        var mb = ma
        for y in 0..<10 { for x in 0..<20 { mb[y * 40 + x] = 120 } }
        let st = DedupAlgorithms.frameMotionStats(a: ma, b: mb, width: 40, height: 40, blockThr: 20.0)
        XCTAssertEqual(st.changedRatio, 0.0, "strict > blockThr")
        let st2 = FrameMotionStats(a: ma, b: mb, width: 40, height: 40, blockThr: 19.0)
        XCTAssertEqual(st2.changedRatio, 0.125, accuracy: 1e-12)
        XCTAssertEqual(st2.maxDiff, 20.0, accuracy: 1e-12)
        XCTAssertEqual(ContentFpsConfidence.median([1, 2, 3, 4]), 3.0)
    }

    // MARK: - Four manual algorithms and boundaries

    func testManualAlgorithms() {
        // 0 content fps grid
        let knownDup = (0..<24).map { gradient(drawing: $0 / 2) }
        let s0 = DedupEngineSession(cfg: DedupConfig(level: 2, manualAlgo: 0, manualContentFps: 12, phaseAlign: false), srcFps: 24)
        XCTAssertEqual(s0.filterBatch(knownDup, globalStartIndex: 0, isLastBatch: true), Array(stride(from: 0, to: 22, by: 2)) + [22, 23])

        // 1 SSIM
        let a = gradient(drawing: 2)
        let b = gradient(drawing: 40)
        let c = gradient(drawing: 80)
        let s1 = DedupEngineSession(cfg: DedupConfig(level: 2, manualAlgo: 1, sadThr: 3, ssimThr: 0.97), srcFps: 24)
        XCTAssertEqual(s1.filterBatch([a, a, a, b, b, c], globalStartIndex: 0, isLastBatch: true), [0, 3, 5])

        // 2 mpdecimate hi/lo boundaries
        let black = uniform(0, w: 16, h: 16)
        var sad320 = black
        for y in 0..<8 { for x in 0..<8 { sad320.data[y * 16 + x] = 5 } }
        XCTAssertTrue(MpDecimateEngine.isDuplicatePlane(reference: black, current: sad320, hi: 320, lo: 128, frac: 0.33))
        sad320.data[0] = 6 // 321
        XCTAssertFalse(MpDecimateEngine.isDuplicatePlane(reference: black, current: sad320, hi: 320, lo: 128, frac: 0.33))

        // 3 scene threshold & freeze warning
        let sc = SceneThresholdEngine(dedupSceneThr: 0.01)
        let seq = [uniform(100), uniform(102), uniform(105), uniform(105), uniform(105)]
        let ks = seq.enumerated().map { sc.shouldKeep($0.element, isFirstFrame: $0.offset == 0, isLastFrame: $0.offset == 4) }
        XCTAssertEqual(ks, [true, false, true, false, true])
    }

    func testMicroMotionAndSegmentMerge() {
        let f0 = uniform(100, w: 64, h: 64)
        var f1 = f0
        for y in 0..<16 { for x in 0..<16 { f1.data[y * 64 + x] = 110 } }
        var f2 = f1
        for y in 0..<16 { for x in 16..<32 { f2.data[y * 64 + x] = 110 } }

        let guardOn = SsimDedupEngine(sadThr: 3, ssimThr: 0.97, protectRatio: 0.3, window: 6, blockThr: 4, segSsim: 0, protectSmallMotion: true)
        XCTAssertTrue(guardOn.shouldKeep(f0, isFirstFrame: true, isLastFrame: false))
        XCTAssertTrue(guardOn.shouldKeep(f1, isFirstFrame: false, isLastFrame: false))

        let guardOff = SsimDedupEngine(sadThr: 3, ssimThr: 0.97, protectRatio: 0.3, window: 6, blockThr: 4, segSsim: 0, protectSmallMotion: false)
        XCTAssertTrue(guardOff.shouldKeep(f0, isFirstFrame: true, isLastFrame: false))
        XCTAssertFalse(guardOff.shouldKeep(f1, isFirstFrame: false, isLastFrame: false))

        let seg = SsimDedupEngine(sadThr: 3, ssimThr: 0.97, protectRatio: 0.3, window: 1, blockThr: 4, segSsim: 0.92, segSad: 5, protectSmallMotion: true)
        XCTAssertTrue(seg.shouldKeep(f0, isFirstFrame: true, isLastFrame: false))
        XCTAssertTrue(seg.shouldKeep(f1, isFirstFrame: false, isLastFrame: false))
        XCTAssertFalse(seg.shouldKeep(f2, isFirstFrame: false, isLastFrame: false))
        XCTAssertTrue(seg.shouldKeep(f2, isFirstFrame: false, isLastFrame: true))
    }

    // MARK: - Smart modes & Scene-cut protection

    func testSmartConservativeVsAggressive() {
        let holds = [2, 2, 2, 1]
        var seq: [DedupGrayFrame] = []
        for rep in 0..<12 {
            for h in 0..<4 {
                let g = gradient(drawing: rep * 4 + h + 1)
                for _ in 0..<holds[h] { seq.append(g) }
            }
        }
        seq = Array(seq.prefix(72))
        func run(_ smart: Int) -> (Int, DedupExecutionKind) {
            let s = DedupEngineSession(cfg: DedupConfig(level: 0, smartMode: smart), srcFps: 24)
            let k = s.filterBatch(seq, globalStartIndex: 0, isLastBatch: true)
            return (k.count, s.executionKind)
        }
        let bal = run(0), agg = run(1), con = run(2)
        XCTAssertEqual(con.1, .passthrough)
        XCTAssertEqual(con.0, seq.count)
        XCTAssertLessThan(bal.0, seq.count)
        XCTAssertGreaterThan(con.0, agg.0)
    }

    func testSceneCutProtectionAcrossModes() {
        let frames: [PixelFrame] = (0..<40).map { i in
            if i < 10 { return rgba(from: uniform(40)) }
            var px = [UInt8](repeating: 255, count: 64 * 48 * 4)
            for k in 0..<(64 * 48) { px[k * 4] = 235; px[k * 4 + 1] = 225; px[k * 4 + 2] = 215 }
            return PixelFrame(width: 64, height: 48, pixels: px)
        }
        let pts = (0..<40).map { Double($0) / 24 }
        var off = VideoDedupPolicy(enabled: true, level: 1, animeIndex: 1, phaseAlign: false)
        off.protectScenes = false
        off.sceneCutEnabled = false
        let rOff = DedupAnalyzer.filter(frames: frames, ptsSeconds: pts, policy: off, srcFps: 24)
        XCTAssertFalse(rOff.keptIndices.contains(10))

        var on = off
        on.protectScenes = true
        on.sceneCutEnabled = true
        let rOn = DedupAnalyzer.filter(frames: frames, ptsSeconds: pts, policy: on, srcFps: 24)
        XCTAssertTrue(rOn.keptIndices.contains(10))
        XCTAssertEqual(rOn.decisions.first { $0.index == 10 }?.sceneCutRecovered, true)
    }

    // MARK: - Streaming 64 frames + VFR + StreamingDedup reference match

    func testStreaming64WithVFR() {
        var frames: [PixelFrame] = []
        for d in 0..<32 {
            let g = gradient(drawing: d * 3 + 1)
            frames.append(rgba(from: g))
            frames.append(rgba(from: g))
        }
        var pts = [Double](repeating: 0, count: 64)
        var t = 0.0
        for i in 0..<64 {
            pts[i] = t
            t += (i == 39) ? (0.35 + 1.0 / 24.0) : (1.0 / 24.0)
        }
        var p = VideoDedupPolicy(enabled: true, level: 2, manualAlgo: 0, manualContentFps: 12, phaseAlign: true)
        p.protectScenes = false
        p.sceneCutEnabled = false

        let online = OnlineDedupSession(policy: p, fps: 24, originalBatch: 64)
        var decs: [DedupStreamDecision] = []
        for i in 0..<64 { decs.append(contentsOf: online.process(frame: frames[i], ptsSeconds: pts[i], isLast: i == 63)) }
        decs.append(contentsOf: online.flush())
        decs.sort { $0.index < $1.index }
        XCTAssertEqual(decs.count, 64)
        XCTAssertEqual(decs.filter { $0.keep }.map { $0.index }, Array(stride(from: 0, to: 63, by: 2)) + [63])
        for d in decs where d.keep { XCTAssertEqual(d.ptsSeconds, pts[d.index], accuracy: 1e-12) }

        // Compare with C# StreamingDedup contract directly.
        let st = StreamingDedup(config: p.config, fps: 24, originalBatch: 64)
        XCTAssertEqual(st.probeCount, 21)
        let grays = frames.map { DedupGrayFrame(pixelFrame: $0, full: st.fullLuma) }
        st.prime(Array(grays[0..<21]), last: false)
        var refKeeps: [Bool] = []
        for i in 0..<64 { refKeeps.append(try! st.keep(index: i, last: i == 63, read: { grays[i] })) }
        XCTAssertEqual(decs.map { $0.keep }, refKeeps)
    }

    func testDedupAnalyzerWindowsAndPlans() {
        XCTAssertEqual(DedupAnalyzer.probeWindowFrames(step: 2.0, maxFrames: 100), 21)
        XCTAssertEqual(DedupAnalyzer.computeWindowFrames(contentFps: 12, srcFps: 24), 25)
        let w = (0..<24).map { gradient(drawing: $0 / 2) }
        for level in 0...2 {
            let p = VideoDedupPolicy(enabled: true, level: level)
            let plan = DedupAnalyzer.analyze(frames: w, policy: p, srcFps: 24)
            XCTAssertEqual(plan.windowFrames, 24)
            XCTAssertFalse(plan.summary.isEmpty)
            XCTAssertEqual(plan.keptCount + plan.droppedCount, 24)
        }
    }
}
