// Faithful port of ALH-Pro-Mobile v1.1.0 video orchestration:
// - VideoService.cs (ProcessCoreAsync / Render / Emit / Pair / tail TrackTail / StreamCut / VFR & timebase)
// - VideoJobQueue.cs (per-item failure recorded, batch continues on non-cancel failure)
// - MediaBatch.cs & GallerySaver.cs (one album save pass at batch end, cancel discards batch, Chinese summary strings)
import Foundation
import AVFoundation
import CoreMedia
import ALHCore
import ALHPixel
import ALHSuperRes
import ALHVideoIO
import ALHTimebase
import ALHDedup

public final class VideoPipelineRunner: @unchecked Sendable {
    public let modelRootURL: URL?
    public let settings: SettingsStore

    /// Source fps >= this threshold is skipped (avoids blowing up already very high fps sources).
    public static let maxSupportedSourceFps: Double = 120
    private static let maxSizeProposals = 4

    public init(modelRootURL: URL? = nil, settings: SettingsStore = .shared) {
        self.modelRootURL = modelRootURL
        self.settings = settings
    }

    private enum ItemOutcome {
        case success(VideoItemResult)
        case skipped(String)
    }

    private enum PlanDecision {
        case approved(VideoSizePlan)
        case declined(String)
    }

    public func runBatch(
        urls: [URL],
        params: VideoJobParams,
        job: JobContext,
        sink: any VideoExportSink,
        approveSizeChange: @escaping @Sendable (String) async -> Bool,
        progress: @escaping @Sendable (Double, String) -> Void = { _, _ in }
    ) async throws -> VideoBatchSummary {
        let exportDir = Self.exportDirectory()
        let startTime = Date()
        var results: [VideoItemResult] = []
        var failures: [String] = []
        var skipped: [String] = []

        func cancelledSummary() -> VideoBatchSummary {
            // Cancel discards all outputs produced during this batch (MediaBatch.cs:35-37 returns Done=0 on cancel).
            for item in results { try? FileManager.default.removeItem(at: item.outputURL) }
            Self.cleanupTempFiles(in: exportDir)
            let text = params.mode.rawValue + "已停止"
            job.log("批次已停止: \(text)")
            return VideoBatchSummary(
                total: urls.count, succeeded: 0, failed: 0, stopped: 1,
                results: [], failures: [], skippedReasons: skipped,
                summaryText: text, stoppedByUser: true
            )
        }

        job.log("开始任务 \(params.mode.rawValue) · 共 \(urls.count) 个文件")
        report(job, progress, pct: 0, message: "准备中")

        do {
            for (index, url) in urls.enumerated() {
                try job.checkpoint()
                if Task.isCancelled { throw CancellationError() }
                do {
                    let outcome = try await processOne(
                        url: url, index: index, params: params, job: job,
                        exportDir: exportDir, approveSizeChange: approveSizeChange, progress: progress
                    )
                    try job.checkpoint()
                    switch outcome {
                    case .success(let item):
                        results.append(item)
                    case .skipped(let reason):
                        skipped.append(reason)
                        job.log("跳过: \(reason)")
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error where Self.isCancellationError(error) {
                    throw CancellationError()
                } catch {
                    // VideoJobQueue.WorkerLoop: item failure marks Failed and continues next item.
                    // For a single-item batch this also terminates the whole batch with Failed = 1.
                    let reason = "\(url.lastPathComponent): \(Self.errorMessage(error))"
                    failures.append(reason)
                    job.log("视频处理失败: \(reason)")
                    report(job, progress, pct: 1, message: reason)
                }
            }

            // MediaBatch.cs:32-33 + GallerySaver.SaveBatchAsync: save to album ONCE at batch end when not cancelled.
            for (j, item) in results.enumerated() {
                try job.checkpoint()
                let status = "正在保存 \(j + 1)/\(results.count) 到相册"
                report(job, progress, pct: 99, message: status)
                do {
                    try await sink.saveVideo(at: item.outputURL)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    job.log("相册保存失败(\(item.inputURL.lastPathComponent)): \(Self.errorMessage(error))，成片保留于 \(item.outputURL.lastPathComponent)")
                }
            }
            try job.checkpoint()
            if Task.isCancelled { throw CancellationError() }

            let elapsed = Date().timeIntervalSince(startTime)
            let text = "完成 \(results.count) 个，失败 \(failures.count) 个，停止 0 个"
            job.log("\(text) · 总耗时 \(String(format: "%.1f", elapsed)) 秒")
            report(job, progress, pct: 100, message: "完成")
            return VideoBatchSummary(
                total: urls.count, succeeded: results.count, failed: failures.count,
                stopped: 0, results: results, failures: failures, skippedReasons: skipped,
                summaryText: text, stoppedByUser: false
            )
        } catch is CancellationError {
            return cancelledSummary()
        } catch let error where Self.isCancellationError(error) {
            return cancelledSummary()
        }
    }

    // MARK: - Single item

    private func processOne(
        url: URL, index: Int, params: VideoJobParams, job: JobContext,
        exportDir: URL, approveSizeChange: @escaping @Sendable (String) async -> Bool,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> ItemOutcome {
        try job.checkpoint()
        let meta = try await VideoProbe.probe(url)
        let isInterpolation = params.mode == .interpolation
        let srcFps = meta.sourceFps > 0 ? meta.sourceFps : (meta.fps > 0 ? meta.fps : 30.0)
        let name = url.lastPathComponent

        job.log("探测: 时长 \(Self.fmt(meta.durationSeconds, 2)) 秒 · 源帧率 \(Self.fmt(srcFps, 3))fps · 尺寸 \(meta.width)×\(meta.height) · 音频 \(meta.hasAudio ? "有" : "无")")
        report(job, progress, pct: 1, message: "视频 \(Self.fmt(meta.durationSeconds, 1)) 秒 · \(Self.fmt(srcFps, 1))fps")

        let nominalFpsRaw = max(meta.fps, srcFps)
        if srcFps >= Self.maxSupportedSourceFps || nominalFpsRaw >= Self.maxSupportedSourceFps {
            let reason = "\(name): 源帧率 \(Self.fmt(nominalFpsRaw, 1))fps 过高（≥120fps），为避免成片帧率过大已跳过"
            job.log("⚠ \(reason)")
            return .skipped(reason)
        }

        let trackDur = await videoTrackDurationSeconds(url: url)
        let srcDur: Double = {
            if trackDur > 0 { return trackDur }
            if meta.durationSeconds > 0 { return meta.durationSeconds }
            return 1.0 / max(1.0, srcFps)
        }()

        let planScale = min(4, max(1, params.scale))
        let resolvedPlan = try await planWithApproval(
            meta: meta, isInterpolation: isInterpolation, scale: planScale,
            exportQuality: params.exportQuality, job: job, approveSizeChange: approveSizeChange
        )
        let plan: VideoSizePlan
        switch resolvedPlan {
        case .approved(let p): plan = p
        case .declined(let reason): return .skipped("\(name): \(reason)")
        }

        let keepAudio = isInterpolation ? true : params.keepAudio
        let audioSourceURL: URL? = (keepAudio && meta.hasAudio) ? url : nil
        let outW = plan.width, outH = plan.height
        let factor = isInterpolation ? planScale : 1
        let outFps = VideoEncodePolicy.nominalFps(sourceFps: srcFps, factor: factor)

        let spec = VideoEncodeSpec(
            width: outW, height: outH, sourceFps: srcFps, outputFrameRate: outFps,
            exportQuality: params.exportQuality, interpFactor: factor,
            sourceBitrateBps: meta.bitrateBps, keepAudio: keepAudio, useHevc: false
        )
        let outURL = exportDir.appendingPathComponent(
            "ALH_\(Int(Date().timeIntervalSince1970))_\(index)_\(UUID().uuidString.prefix(8)).mp4"
        )
        try? FileManager.default.removeItem(at: outURL)
        let writer = try await VideoFrameWriter(url: outURL, spec: spec, audioSourceURL: audioSourceURL)
        var finished = false
        defer {
            if !finished {
                writer.cancel()
                try? FileManager.default.removeItem(at: outURL)
                Self.cleanupTempFiles(in: exportDir)
            }
        }

        let fpsTimeline = isInterpolation ? srcFps * Double(factor) : srcFps
        let tbState = FrameTimebaseState(fpsTimeline: fpsTimeline, fpsKey: srcFps)
        let totalEstSafe = max(1, Int((srcDur * srcFps).rounded()))
        let nominal = 1.0 / max(1.0, srcFps)
        let throttle = JobThrottle(settings: settings)
        let stage = isInterpolation ? "补帧" : "超分"
        var emittedCount = 0

        func emit(_ frame: PixelFrame, _ duration: Double) async throws {
            try job.checkpoint()
            if isInterpolation {
                // VideoService.cs:1002 — RIFE/ALH emits are throttled; upscale is paced by tile instead.
                throttle.Wait(isCancelled: { Task.isCancelled })
            }
            let ptsSec = Double(tbState.PeekNextPtsUs()) / 1_000_000.0
            try await writer.append(frame: frame, ptsSeconds: ptsSec)
            tbState.Commit([duration], 0)

            // VideoService.cs:1004-1017 Emit progress formula.
            let leftIndex = (emittedCount) / factor + 1
            let current = min(leftIndex, totalEstSafe)
            emittedCount += 1
            let pct = min(98, Self.pctIn(2, 98, current, totalEstSafe))
            let msg = "\(stage) 第\(current)帧/共\(totalEstSafe)帧"
            report(job, progress, pct: pct, message: msg)
        }

        if isInterpolation {
            try await runInterpolation(
                url: url, srcFps: srcFps, srcDur: srcDur, factor: factor, nominal: nominal,
                params: params, job: job, emit: emit
            )
        } else {
            try await runUpscale(
                url: url, nominal: nominal, params: params, job: job, emit: emit
            )
        }

        try job.checkpoint()
        let expectedEndSec = Double(tbState.EndUs) / 1_000_000.0
        let finishTarget = expectedEndSec > 0 ? expectedEndSec : srcDur
        let result = try await writer.finish(
            expectedVideoDurationSeconds: finishTarget,
            audioLimitSeconds: finishTarget
        )
        finished = true

        let item = VideoItemResult(
            inputURL: url, outputURL: outURL,
            width: outW, height: outH, fps: outFps,
            durationSeconds: result.durationSeconds,
            frameCount: result.frameCount, audioIncluded: result.audioIncluded
        )
        job.log("成片输出: \(outW)×\(outH) · \(Self.fmt(outFps, 3))fps · \(result.frameCount) 帧 · \(Self.fmt(result.durationSeconds, 3)) 秒 · 音频 \(result.audioIncluded ? "已保留" : "无")")
        return .success(item)
    }

    private func planWithApproval(
        meta: VideoMeta, isInterpolation: Bool, scale: Int, exportQuality: Int,
        job: JobContext, approveSizeChange: @escaping @Sendable (String) async -> Bool
    ) async throws -> PlanDecision {
        var approvedSize: (width: Int, height: Int)? = nil
        for _ in 0..<Self.maxSizeProposals {
            try job.checkpoint()
            let p = try VideoPlanner.plan(
                meta: meta, isInterpolation: isInterpolation, scale: scale,
                exportQuality: exportQuality, approvedSize: approvedSize
            )
            for line in p.logLines { job.log(line) }
            if !p.needsApproval { return .approved(p) }
            let ok = await approveSizeChange(p.approvalReason)
            try job.checkpoint()
            if !ok { return .declined("用户取消了尺寸调整，未处理") }
            approvedSize = (p.width, p.height)
        }
        return .declined("尺寸调整超过最大确认次数，已跳过")
    }

    // MARK: - Upscale

    private func runUpscale(
        url: URL, nominal: Double, params: VideoJobParams, job: JobContext,
        emit: (PixelFrame, Double) async throws -> Void
    ) async throws {
        let upscaleModel = params.upscaleModel.map { min(1, max(0, $0)) } ?? settings.videoModel
        let scale = min(4, max(1, params.scale))
        job.log("超分模型(本作业): \(upscaleModel == 0 ? "通用 general-x4v3" : "动漫/视频 animevideov3") · 倍率 \(scale)×")

        let srRunner = ImageSuperResRunner(modelRootURL: modelRootURL, preferGpu: true)
        let cpuRunner = ImageSuperResRunner(modelRootURL: modelRootURL, preferGpu: false)
        let srParams = ImageSRParameters(
            modelIndex: upscaleModel, scale: scale, format: .png,
            blurMode: BlurRepairMode.off.rawValue, preferNative4x: false, isVideoContext: true
        )

        let reader = try await VideoFrameReader(url: url)
        var decodedCount = 0
        var prevInput: PixelFrame? = nil
        var prevOutput: PixelFrame? = nil

        while let frame = try await reader.nextFrame() {
            try job.checkpoint()
            decodedCount += 1

            let outImage: PixelFrame
            if let pi = prevInput, let po = prevOutput, pi == frame.image {
                outImage = po // C# allowReuse: static identical frame reuse
            } else {
                outImage = try await runSuperResWithFallback(
                    srRunner: srRunner, cpuRunner: cpuRunner, frame: frame.image,
                    params: srParams, job: job
                )
            }
            prevInput = frame.image
            prevOutput = outImage

            let duration = frame.durationSeconds > 0 && frame.durationSeconds.isFinite ? frame.durationSeconds : nominal
            try await emit(outImage, duration)
        }
        if decodedCount < 2 {
            throw VideoIOError.encodeFailed("视频帧太少,无法处理")
        }
    }

    private func runSuperResWithFallback(
        srRunner: ImageSuperResRunner, cpuRunner: ImageSuperResRunner,
        frame: PixelFrame, params: ImageSRParameters, job: JobContext
    ) async throws -> PixelFrame {
        do {
            return try await srRunner.upscale(frame, params: params, job: nil, progress: { _, _ in }).image
        } catch is CancellationError {
            throw CancellationError()
        } catch let e where Self.isCancellationError(e) {
            throw e
        } catch {
            job.log("GPU 超分失败，改用 CPU 重试本帧: \(Self.errorMessage(error))")
            return try await cpuRunner.upscale(frame, params: params, job: nil, progress: { _, _ in }).image
        }
    }

    // MARK: - Interpolation

    private func runInterpolation(
        url: URL, srcFps: Double, srcDur: Double, factor: Int, nominal: Double,
        params: VideoJobParams, job: JobContext,
        emit: (PixelFrame, Double) async throws -> Void
    ) async throws {
        let useAlh = params.interpEngine == 1
        let tier = AlhFlowPolicy.ClampTier(params.alhTier)

        let resolver = ModelFileResolver(rootURL: modelRootURL)
        var rifeEngine: RifeEngine?
        if !useAlh {
            let rife = try RifeEngine(
                modelRootURL: modelRootURL, modelIndex: params.rifeModel,
                quality: params.rifeQuality, resolver: resolver
            )
            rife.onBackendSelected = { label in job.log("RIFE 推理后端: \(label)") }
            rifeEngine = rife
            job.log("补帧模型: \(rife.modelLabel)")
        } else {
            if let rifeFallback = try? RifeEngine(
                modelRootURL: modelRootURL, modelIndex: params.rifeModel,
                quality: params.rifeQuality, resolver: resolver
            ) {
                rifeFallback.onBackendSelected = { label in job.log("RIFE 回退推理后端: \(label)") }
                rifeEngine = rifeFallback
            }
        }

        let alhEngine: AlhFrameEngine?
        if useAlh {
            let alh = AlhFrameEngine(tier: tier)
            job.log("ALH Frame \(AlhFlowPolicy.BuildTag()) · \(AlhFlowPolicy.TierName(tier)) · 线程 \(AlhFlowPolicy.DefaultThreads()) · 转场和去重由应用控制")
            alhEngine = alh
        } else {
            alhEngine = nil
        }

        // C# VideoService uses StreamingDedup online (`dedup?.Streaming(...)`), not batch analysis.
        let dedupPolicy = VideoDedupPolicy(
            enabled: params.dedupEnabled,
            level: params.dedupMode,
            smartMode: params.dedupSmart,
            animeIndex: params.dedupAnime,
            manualAlgo: params.dedupAlgo,
            manualContentFps: params.dedupContentFps,
            phaseAlign: params.dedupPhaseAlign,
            sadThr: params.dedupSad,
            ssimThr: params.dedupSsim,
            protectSmallMotion: true,
            mpHi: params.dedupHi,
            mpLo: params.dedupLo,
            mpFrac: params.dedupFrac,
            sceneThr: params.dedupSceneThr,
            protectScenes: params.dedupProtectScenes,
            sceneCutEnabled: params.sceneCutEnabled,
            sceneCut: params.sceneCut
        )
        let detector: StreamingDedup? = dedupPolicy.enabled
            ? StreamingDedup(policy: dedupPolicy, fps: srcFps, originalBatch: 48)
            : nil

        let sceneGuard = SceneCutGuard()
        let sceneThreshold = Double(params.sceneCut) / 100.0
        let span = InterpolationSpan(factor: factor)

        let reader = try await VideoFrameReader(url: url)

        // C# VideoStream.DecodeFrames:14-53 — bounded prefix priming with one-frame lookahead for isLast.
        var buffered: [(frame: PixelFrame, pts: Double)] = []
        var bufferedIndex = 0
        if let detector, detector.probeCount > 0 {
            while buffered.count < detector.probeCount, let d = try await reader.nextFrame() {
                buffered.append((d.image, d.ptsSeconds))
            }
            var isLastPrime = true
            if buffered.count >= detector.probeCount, let extra = try await reader.nextFrame() {
                buffered.append((extra.image, extra.ptsSeconds))
                isLastPrime = false
            }
            let grays = buffered.prefix(detector.probeCount).map { DedupGrayFrame(pixelFrame: $0.frame, full: false, scene: false) }
            detector.prime(Array(grays), last: isLastPrime)
            job.log("去重首窗 \(grays.count) 帧 · 流式去重")
        }

        func pullFrame() async throws -> (frame: PixelFrame, pts: Double)? {
            if bufferedIndex < buffered.count {
                defer { bufferedIndex += 1 }
                return buffered[bufferedIndex]
            }
            guard let d = try await reader.nextFrame() else { return nil }
            return (d.image, d.ptsSeconds)
        }

        var left: PixelFrame? = nil
        var firstPtsUs: Int64 = 0
        var lastPtsUs: Int64 = 0
        var lastDelta = nominal
        var totalSrc = 0
        var inputIndex = 0
        var recoveredCuts = 0
        let trackDurationUs = Int64((srcDur * 1_000_000.0).rounded())

        func pair(_ a: PixelFrame, _ b: PixelFrame) async throws {
            let slots = span.Slots
            try await emit(a, span.Duration(0))
            if slots == 1 { return }

            let cut = !span.Hold && params.sceneCutEnabled && sceneGuard.isCut(
                between: a, and: b, threshold: sceneThreshold, record: true
            )
            if span.Hold || cut || a == b {
                for i in 1..<slots {
                    try await emit(a, span.Duration(i))
                }
                return
            }

            if let alhEngine, ((a.width | a.height) & 1) == 0,
               AlhFlowPolicy.CanInterpPair(a.width, a.height, slots) {
                let results = alhEngine.interpPair(a, b, slots: slots, phases: span.Phases)
                // C# VideoService.cs:920-967 Output(index, result) + tail fill.
                var got = 0
                var cursor = 1
                for (idx, res) in results.enumerated() where idx < slots - 1 {
                    let targetIndex = idx + 1
                    while cursor < targetIndex {
                        try await emit(got == 0 ? a : res, span.Duration(cursor))
                        cursor += 1
                    }
                    try await emit(res, span.Duration(cursor))
                    cursor += 1
                    got += 1
                }
                while cursor < slots {
                    try await emit(got == 0 ? a : b, span.Duration(cursor))
                    cursor += 1
                }
                return
            }

            if useAlh {
                job.log("ALH Frame 当前尺寸单对最多 \(AlhFlowPolicy.MaxPairFrames(a.width, a.height)) 帧，超限或尺寸不符，改走 RIFE 补帧")
            }
            for i in 1..<slots {
                try job.checkpoint()
                guard let rife = rifeEngine else {
                    for k in i..<slots { try await emit(a, span.Duration(k)) }
                    return
                }
                let interpolated = try rife.interp(a, b, time: span.Phase(i))
                try await emit(interpolated, span.Duration(i))
            }
        }

        var pending = try await pullFrame()
        while let current = pending {
            try job.checkpoint()
            if Task.isCancelled { throw CancellationError() }
            pending = try await pullFrame()
            let isLastInput = pending == nil
            let idx = inputIndex
            inputIndex += 1
            totalSrc = inputIndex

            let ptsUs = Int64((current.pts * 1_000_000.0).rounded(.toNearestOrAwayFromZero))
            if totalSrc == 1 {
                firstPtsUs = ptsUs
            } else {
                lastDelta = FrameTimebase.SourceStep(lastPtsUs, ptsUs, nominal, true)
            }
            lastPtsUs = ptsUs

            var nextKeep = true
            if let detector {
                nextKeep = try detector.keep(index: idx, last: isLastInput, read: {
                    DedupGrayFrame(pixelFrame: current.frame, full: detector.fullLuma, scene: false)
                })
            }

            if let leftFrame = left {
                if leftFrame.width != current.frame.width || leftFrame.height != current.frame.height {
                    throw VideoIOError.decodeFailed("视频中途变更尺寸或格式，请分段处理")
                }
                if !nextKeep && params.sceneCutEnabled && sceneGuard.isCut(
                    between: leftFrame, and: current.frame, threshold: sceneThreshold, record: false
                ) {
                    nextKeep = true
                    recoveredCuts += 1
                }
                let gridStep = detector?.session.gridStep ?? 1.0
                if !span.Append(lastDelta, nextKeep, gridStep, lastDelta > 4 * nominal) {
                    continue
                }
                try await pair(leftFrame, current.frame)
                if !nextKeep { continue }
            }
            left = current.frame
        }

        if totalSrc < 2 {
            throw VideoIOError.encodeFailed("视频帧太少,无法处理")
        }
        if let leftFrame = left {
            // VideoService.cs:900-907 tail hold for the true remaining track duration.
            let tail = FrameTimebase.TrackTail(
                trackDurationUs, firstPtsUs, lastPtsUs,
                lastDelta > nominal * 4 ? nominal : lastDelta
            )
            for _ in 0..<factor {
                try await emit(leftFrame, tail / Double(factor))
            }
        }
        if let detector, detector.seen > 0 {
            let removed = detector.seen - detector.kept
            job.log("去除重复帧完成: 一共 \(detector.seen) 帧 · 共去除 \(removed) 帧 · 保留 \(detector.kept) 帧" + (recoveredCuts > 0 ? "（恢复切点 \(recoveredCuts)）" : ""))
            if !detector.warning.isEmpty { job.log(detector.warning) }
        }
    }

    // MARK: - Helpers

    private func report(_ job: JobContext, _ progress: @escaping @Sendable (Double, String) -> Void,
                        pct: Int, message: String) {
        let normalized = Double(pct) / 100.0
        job.report(progress: normalized, message: message, detail: "")
        progress(normalized, message)
    }

    private static func fmt(_ value: Double, _ decimals: Int) -> String {
        String(format: "%.\(decimals)f", value)
    }

    private static func pctIn(_ from: Int, _ to: Int, _ idx: Int, _ total: Int) -> Int {
        if to <= from { return from }
        let frac = total <= 0 ? 0.0 : min(1.0, max(0.0, Double(idx) / Double(total)))
        return min(to, max(from, from + Int(Double(to - from) * frac)))
    }

    private static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let e = error as? VideoIOError, case .cancelled = e { return true }
        if Task.isCancelled { return true }
        return false
    }

    private static func errorMessage(_ error: Error) -> String {
        let raw: String
        if let le = error as? LocalizedError, let desc = le.errorDescription {
            raw = desc
        } else {
            raw = error.localizedDescription
        }
        return raw.components(separatedBy: "\n").first ?? raw
    }

    private func videoTrackDurationSeconds(url: URL) async -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let range = try? await track.load(.timeRange) else { return 0 }
        let sec = CMTimeGetSeconds(range.duration)
        return (sec.isFinite && sec > 0) ? sec : 0
    }

    private static func exportDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("ALHExports", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func cleanupTempFiles(in dir: URL) {
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for f in files where f.lastPathComponent.hasPrefix(".alh-video-") {
                try? fm.removeItem(at: f)
            }
        }
    }
}
