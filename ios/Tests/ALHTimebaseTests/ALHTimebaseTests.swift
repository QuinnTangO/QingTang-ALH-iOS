import XCTest
import Foundation
import ALHCore
import ALHPixel
import ALHTimebase
import CAlhBridge

final class ALHTimebaseTests: XCTestCase {
    private func csToUs(_ seconds: Double) -> Int64 {
        if seconds.isNaN || seconds.isInfinite || seconds <= 0.0 { return 0 }
        let us = seconds * 1_000_000.0
        if us >= 9.0e18 { return Int64.max }
        return Int64(us.rounded(.toNearestOrAwayFromZero))
    }

    func testFrameTimebaseStaticAndRounding() {
        XCTAssertEqual(FrameTimebase.UsPerSecond, 1_000_000)
        XCTAssertEqual(FrameTimebase.NormalizeFps(23.976, 30), 23.976, accuracy: 1e-12)
        XCTAssertEqual(FrameTimebase.NormalizeFps(.nan, 29.97), 29.97, accuracy: 1e-12)
        XCTAssertEqual(FrameTimebase.NormalizeFps(.infinity, 0), 1.0)
        XCTAssertEqual(FrameTimebase.FallbackStepSec(25, 30), 0.04, accuracy: 1e-12)
        XCTAssertEqual(FrameTimebase.ToUs(2.5e-6), 3) // MidpointRounding.AwayFromZero, not banker's 2
        XCTAssertEqual(FrameTimebase.ToUs(3.5e-6), 4)
        XCTAssertEqual(FrameTimebase.ToUs(-0.5), 0)
        XCTAssertEqual(FrameTimebase.ToUs(.nan), 0)
        XCTAssertEqual(FrameTimebase.SourceStep(1_000_000, 1_050_000, 0.033, true), 0.05, accuracy: 1e-12)
        XCTAssertEqual(FrameTimebase.SourceStep(1_000_000, 900_000, 0.033, true), 0.033, accuracy: 1e-12)
        XCTAssertEqual(FrameTimebase.EffectiveDuration([0.04, -1], 1, 0.05), 0.05, accuracy: 1e-12)
    }

    func testFrameTimebaseVFRAccumulationAndTailHold() {
        let tb = FrameTimebase(fpsTimeline: 25.0, fpsKey: 30.0)
        let durations = [0.04, 0.05, 0.033, 0.1, 0.02, 0.04, 0.041, 0.0125, 0.08]
        var csTime = 0.0
        var expected: [Int64] = []
        for d in durations {
            let p = tb.AddOutput(d)
            expected.append(csToUs(csTime))
            csTime += d
            XCTAssertEqual(p, expected.last!)
        }
        XCTAssertEqual(tb.QueuedPtsUs, expected)
        XCTAssertTrue(zip(tb.QueuedPtsUs.dropFirst(), tb.QueuedPtsUs).allSatisfy { $0 > $1 })

        // Tail hold split lands container duration on EndUs (±1 µs for odd µs remainder).
        let full = tb.FinalizedPTS()
        XCTAssertTrue(zip(full.dropFirst(), full).allSatisfy { $0 > $1 })
        let lastDelta = full[full.count - 1] - full[full.count - 2]
        let containerEnd = full[full.count - 1] + lastDelta
        XCTAssertLessThanOrEqual(abs(containerEnd - tb.EndUs), 1)
        XCTAssertTrue(tb.FinalizeClamp().allSatisfy { $0 < tb.EndUs })

        // Exact PlanTailHoldPtsUs branches.
        XCTAssertEqual(FrameTimebase.PlanTailHoldPtsUs(1_000_000, 1_040_001, 40_001, 25, 25), [])
        XCTAssertEqual(FrameTimebase.PlanTailHoldPtsUs(1_000_000, 1_040_000, 900_000, 25, 25), [1_020_000])
        XCTAssertLessThanOrEqual(FrameTimebase.PlanTailHoldPtsUs(0, 100_000_000, 40_000, 25, 25).count, 63)

        // RoundUsToCfrTimebase fold-zero & midpoint edge cases.
        XCTAssertEqual(FrameTimebase.RoundUsToCfrTimebase(20_000, fps: 25), 40_000)
        XCTAssertEqual(FrameTimebase.RoundUsToCfrTimebase(39_900, fps: 25, previousPtsUs: 40_000), 40_001)
        XCTAssertEqual(FrameTimebase.RoundUsToCfrTimebase(39_900, fps: 25, previousPtsUs: 40_000, foldZero: false), 40_000)
        XCTAssertEqual(FrameTimebase.RoundUsToCfrTimebase(-10, fps: 25), 0)
    }

    func testFrameTimebaseStateMatchesCSharpLifecycle() {
        let st = FrameTimebaseState(fpsTimeline: 25, fpsKey: 30)
        st.NoteAlreadyQueuedFirst(0)
        st.BeginAfterFirstAlreadyQueued([0.04, 0.04])
        XCTAssertEqual(st.PeekNextPtsUs(), 40_000)
        st.Commit([0.04, 0.04], 1)
        XCTAssertEqual(st.NextPtsUs, 80_000)
        st.Skip([0.04, 0.04, 0.1], 2)
        XCTAssertEqual(st.NextPtsUs, 180_000)
        XCTAssertEqual(st.QueuedFrames, 2)

        let span = InterpolationSpan(factor: 2)
        XCTAssertFalse(span.Append(0.04, false, 1.0, false)) // count 1 < limit 4
        XCTAssertTrue(span.Append(0.05, true, 1.0, false))  // keep flushes span
        XCTAssertEqual(span.Slots, 4)
        for i in 1..<span.Slots {
            XCTAssertGreaterThan(span.Phase(i), span.Phase(i - 1))
        }
    }

    func testSceneDetectorCutThresholdAndHistory() {
        XCTAssertEqual(SceneDetector.DefaultSceneCut, 40)
        let det = SceneDetector(sceneCut: 40)
        XCTAssertEqual(det.threshold, 0.4, accuracy: 1e-12)
        XCTAssertEqual(SceneDetector.ThresholdForSceneCut(40), 0.4)

        var last = -1.0
        for s in [0, 20, 40, 60, 80, 100] {
            det.SetSceneThreshold(s)
            XCTAssertEqual(det.threshold, Double(s) / 100.0, accuracy: 1e-12)
            XCTAssertGreaterThanOrEqual(det.threshold, last)
            last = det.threshold
        }

        // IsCut exact formula at threshold 0.4 (RGB threshold 375*0.4 = 150).
        XCTAssertFalse(SceneDetector.IsCut(0.4, 0.5, 0.0, 0.9, 0))
        XCTAssertTrue(SceneDetector.IsCut(0.4, 0.5, 0.0, 0.59, 0))
        XCTAssertFalse(SceneDetector.IsCut(0.4, 0.4, 0.3, 0.1, 0))
        XCTAssertTrue(SceneDetector.IsCut(0.4, 0.6, 0.3, 0.1, 0))
        XCTAssertTrue(SceneDetector.IsCut(0.4, 0.0, 0.0, 1.0, 150))
        XCTAssertFalse(SceneDetector.IsCut(0.4, 0.0, 0.0, 1.0, 149))

        let a = PixelFrame(fillingRGBA: (30, 40, 50, 255), width: 64, height: 64)
        let a2 = PixelFrame(fillingRGBA: (30, 40, 50, 255), width: 64, height: 64)
        let cutFrame = PixelFrame(fillingRGBA: (240, 20, 200, 255), width: 64, height: 64)
        let detector = SceneDetector()
        XCTAssertFalse(detector.IsCut(a, a2))
        XCTAssertTrue(detector.IsCut(a, cutFrame))
        checkHistoryCap(detector)
    }

    private func checkHistoryCap(_ detector: SceneDetector) {
        let p = SceneDetector.Probe(PixelFrame(fillingRGBA: (30, 40, 50, 255), width: 32, height: 32))
        for _ in 0..<40 { _ = detector.IsCut(p, p) }
        XCTAssertEqual(detector.history.count, 30) // C# VideoStream.cs:149 max 30 (not 31)
        XCTAssertEqual(SceneDetector.HistoryMinForMedian, 8)
    }

    func testRifePolicyPlanExactNumbers() throws {
        let small = try RifePolicy.Plan(width: 640, height: 360, quality: 0)
        XCTAssertEqual(small.W, 640)
        XCTAssertEqual(small.H, 360)
        XCTAssertEqual(small.scale, 1.0)
        XCTAssertEqual(small.PadAlign, 32)
        XCTAssertEqual(small.PaddedW, 640)
        XCTAssertEqual(small.PaddedH, 384) // 360 padded to 32
        XCTAssertEqual(small.TimestepW, 640)
        XCTAssertEqual(small.TimestepH, 384)

        let big = try RifePolicy.Plan(width: 1920, height: 1080, quality: 0)
        XCTAssertEqual(big.W, 960)
        XCTAssertEqual(big.H, 540)
        XCTAssertEqual(big.scale, 0.5, accuracy: 1e-12)
        XCTAssertEqual(big.PaddedW, 960)
        XCTAssertEqual(big.PaddedH, 544) // 540 pad32 -> 544 (budget estimate uses 64-pad 576 per C#)

        let q1 = try RifePolicy.Plan(width: 1920, height: 1080, quality: 1)
        XCTAssertLessThanOrEqual(Int64((q1.W + 63) & ~63) * Int64((q1.H + 63) & ~63), 320_000)
        XCTAssertGreaterThanOrEqual(q1.W, 32)
        XCTAssertGreaterThanOrEqual(q1.H, 32)

        let tsH = RifePolicy.TimestepSize(640, 360, true)
        XCTAssertEqual(tsH.w, 320)
        XCTAssertEqual(tsH.h, 180)
        let tsF = RifePolicy.TimestepSize(640, 360, false)
        XCTAssertEqual(tsF.w, 640)
        XCTAssertEqual(tsF.h, 360)

        // Half-res flow: 2.1 MP / 1920 max side and mandatory 64 alignment (PadAlignFor).
        let half = try RifePolicy.Plan(width: 3840, height: 2160, quality: 0, halfResFlow: true)
        XCTAssertEqual(half.W, 1920)
        XCTAssertEqual(half.H, 1080)
        XCTAssertEqual(half.PadAlign, 64)
        XCTAssertEqual(half.PaddedW % 64, 0)
        XCTAssertEqual(half.PaddedH % 64, 0)
        XCTAssertEqual(half.TimestepW, half.PaddedW / 2)
        XCTAssertEqual(half.TimestepH, half.PaddedH / 2)

        XCTAssertTrue(RifePolicy.IsHalfResFlowModel(RifeModels.Resolve(0, true)))
        XCTAssertFalse(RifePolicy.IsHalfResFlowModel(RifeModels.Resolve(1, true)))
    }

    func testRifePolicyDecideRetryChain() throws {
        XCTAssertEqual(try RifePolicy.Next(.half), .full)
        XCTAssertEqual(try RifePolicy.Next(.full), .cpu)
        XCTAssertThrowsError(try RifePolicy.Next(.cpu))
        XCTAssertEqual(RifePolicy.ClampInferenceScale(.nan), 1.0)
        XCTAssertEqual(RifePolicy.ClampInferenceScale(2.0), 1.0)

        let d1 = RifePolicy.Decide(width: 1920, height: 1080, quality: 0, outputInvalid: true, errorText: "无效数值")
        XCTAssertEqual(d1.action, .retryAlign64)
        XCTAssertEqual(d1.padAlign, 64)
        XCTAssertEqual(d1.backend, .half)

        let d2 = RifePolicy.Decide(width: 1920, height: 1080, quality: 0, backend: .full, padAlign: 64, outputInvalid: true)
        XCTAssertEqual(d2.action, .fallbackCpu)
        XCTAssertEqual(d2.backend, .cpu)
        XCTAssertEqual(d2.padAlign, 32)

        let d3 = RifePolicy.Decide(width: 192, height: 192, quality: 0, backend: .cpu, outputInvalid: true)
        XCTAssertEqual(d3.action, .scaleDown)
        XCTAssertLessThan(d3.scale, 1.0)
    }

    func testAlhFlowConfigAllTiersAndFlags() {
        XCTAssertEqual(MemoryLayout<AlhConfig>.size, 60)
        XCTAssertEqual(AlhFlowPolicy.ManagedDecisions, Int32(ALH_F_DEDUP_OFF) | Int32(ALH_F_SCENE_OFF))
        let fps: [UInt32] = [0x5E8D2BBC, 0x6EE8B03F, 0x49173343]
        for tier in 0..<3 {
            var cfg = AlhFlowPolicy.makeConfig(tier: tier, width: 640, height: 360)
            XCTAssertEqual(cfg.abi_version, Int32(ALH_ABI_VERSION))
            XCTAssertEqual(cfg.struct_size, Int32(MemoryLayout<AlhConfig>.size))
            XCTAssertEqual(cfg.tier, Int32(tier))
            XCTAssertEqual(cfg.flags, AlhFlowPolicy.ManagedDecisions)
            XCTAssertTrue(cfg.threads >= 1 && cfg.threads <= 8)
            XCTAssertEqual(cfg.scene_cut_thr, 0)
            XCTAssertEqual(cfg.dedup_thr, 0)
            let ctx = alh_create(&cfg)
            XCTAssertNotNil(ctx, "alh_create failed for tier \(tier)")
            if let ctx = ctx { alh_destroy(ctx) }
            XCTAssertEqual(alh_tier_fingerprint(Int32(tier)), fps[tier])
        }

        let on = AlhFlowPolicy.makeKernelConfig(tier: 1, width: 320, height: 180, kernelDedup: true, kernelSceneCut: true, detail: false)
        XCTAssertNotEqual(on.flags & AlhFlowPolicy.FlagDedupOn, 0)
        XCTAssertNotEqual(on.flags & AlhFlowPolicy.FlagSceneOn, 0)
        XCTAssertNotEqual(on.flags & AlhFlowPolicy.FlagDetailOff, 0)
        XCTAssertEqual(AlhFlowPolicy.SceneCutThreshold(40), 0.4, accuracy: 1e-12)
    }

    func testJobThrottlePacingAndCarry() {
        XCTAssertEqual(JobThrottle.Ratio(true, 1, 0.8), 0.04, accuracy: 1e-12)
        XCTAssertEqual(JobThrottle.Ratio(false, 1, 0.8), 0.30, accuracy: 1e-12)
        XCTAssertEqual(JobThrottle.Ratio(true, 2, 0.8), 0.0)
        XCTAssertEqual(JobThrottle.Ratio(true, 3, 0.05), 0.0)
        XCTAssertEqual(JobThrottle.Ratio(true, 1, 0.05), 0.04 + 0.96 * 0.5, accuracy: 1e-12)
        XCTAssertEqual(JobThrottle.FromStatus(0), 0.8)
        XCTAssertEqual(JobThrottle.FromStatus(2), 0.45)
        XCTAssertEqual(JobThrottle.FromStatus(3), 0.15)
        XCTAssertEqual(JobThrottle.FromStatus(4), 0.0)
        XCTAssertEqual(JobThrottle.HeadroomForThermalState(.nominal), 0.8)
        XCTAssertEqual(JobThrottle.HeadroomForThermalState(.serious), 0.45)

        var carry = 0.0
        XCTAssertEqual(JobThrottle.PacedDelay(true, 1, 0.8, 5.0, carry: &carry), 0)
        XCTAssertGreaterThan(carry, 0)
        XCTAssertEqual(JobThrottle.PacedDelay(true, 1, 0.8, 50.0, carry: &carry), 2)
        var carry2 = 10.0
        _ = JobThrottle.PacedDelay(true, 2, 0.8, 100.0, carry: &carry2)
        XCTAssertEqual(carry2, 0)
        var carry3 = 0.0
        XCTAssertEqual(JobThrottle.PacedDelay(false, 1, -1, 100_000, carry: &carry3), 300)
        XCTAssertEqual(JobThrottle.PacedDelay(true, 2, 0.1, 100_000, carry: &carry3), 500)
    }

    func testJobThrottleInjectedClockSleepAndThermal() {
        var now = 100.0
        var sleptSeconds: [Double] = []
        var remaining = 0.8
        let th = JobThrottle(nowSeconds: { now }, sleep: { s in sleptSeconds.append(s); now += s }, thermalRemainingProvider: { remaining })
        th.SetGear(1)
        th.ReportFrameMs(100)
        let normal = th.Wait()
        XCTAssertEqual(normal, 4) // 100ms compute * 4% = 4ms
        XCTAssertTrue(sleptSeconds.allSatisfy { $0 <= 0.1 + 1e-9 })

        remaining = 0.05
        now += 2.1 // expire C# 2000ms headroom cache
        let hot = th.Wait()
        XCTAssertGreaterThan(hot, normal)
        XCTAssertGreaterThan(th.ThermalPenalty(), 0.4)

        th.SetGear(3)
        remaining = 0.0
        now += 2.1
        XCTAssertEqual(th.Factor(), 0.0) // Gear 3 bypasses thermal sensors

        // Window bounds after extreme slow/fast reports (C# 8-sample moving average, not EMA).
        for ms in [300_000.0, 0.2, 250_000.0, 0.1, 1.0, 100_000.0, 0.5, 50.0] {
            th.ReportFrameMs(ms)
            XCTAssertGreaterThanOrEqual(th.LastFrameMs, 1.0)
            XCTAssertLessThanOrEqual(th.LastFrameMs, 300_000.0)
        }
    }

    func testJobThrottleSettingsAndSliceLoop() {
        let ud = UserDefaults(suiteName: "ALHTimebaseXCTest.\(UUID().uuidString)")!
        let store = SettingsStore(defaults: ud)
        store.perfGear = 3
        let th = JobThrottle(settings: store)
        XCTAssertEqual(th.Gear, 3)
        store.perfGear = 1
        th.ApplySettingsGear()
        XCTAssertEqual(th.ActiveGear, 1)

        var sleeps: [Double] = []
        let sliceTh = JobThrottle(sleep: { sleeps.append($0) }, thermalRemainingProvider: { 0.8 })
        sliceTh.SetGear(1)
        sliceTh.Resumed = false
        sliceTh.ReportFrameMs(2000) // background ratio 0.3 -> 600ms capped to limit 300 -> 3 x 100ms slices
        sliceTh.Wait()
        XCTAssertEqual(sleeps.count, 3)
        XCTAssertTrue(sleeps.allSatisfy { abs($0 - 0.1) < 1e-9 })
    }
}
