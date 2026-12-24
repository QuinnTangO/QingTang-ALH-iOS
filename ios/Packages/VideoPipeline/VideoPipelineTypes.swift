// Ported from ALH-Pro-Mobile v1.1.0 Services/VideoJobModels.cs, MediaBatch.cs, VideoJobQueue.cs.
import Foundation
import ALHCore

public enum VideoJobMode: String, Sendable {
    case interpolation = "视频补帧"
    case upscale = "视频超分"
}

public struct VideoJobParams: Sendable {
    public var mode: VideoJobMode
    public var interpEngine: Int
    public var rifeModel: Int
    public var rifeQuality: Int
    public var alhTier: Int
    public var scale: Int
    public var exportQuality: Int
    public var videoTile: Int
    public var keepAudio: Bool
    public var sceneCutEnabled: Bool
    public var sceneCut: Int
    public var dedupEnabled: Bool
    public var dedupMode: Int
    public var dedupSmart: Int
    public var dedupAnime: Int
    public var dedupPhaseAlign: Bool
    public var dedupAlgo: Int
    public var dedupContentFps: Double
    public var dedupProtectScenes: Bool
    public var dedupSad: Double
    public var dedupSsim: Double
    public var dedupHi: Int
    public var dedupLo: Int
    public var dedupFrac: Double
    public var dedupSceneThr: Double
    /// 视频超分指定模型（0 通用 / 1 动漫）；nil 时沿用 `settings.videoModel`（对应 C# UpscaleModel = -1）。
    public var upscaleModel: Int?

    public init(settings: SettingsStore, mode: VideoJobMode, scale: Int, exportQuality: Int,
                upscaleModel: Int? = nil) {
        self.mode = mode
        self.interpEngine = settings.interpEngine
        self.rifeModel = settings.rifeModel
        self.rifeQuality = settings.rifeQuality
        self.alhTier = settings.alhTier
        self.scale = scale
        self.exportQuality = exportQuality
        self.videoTile = settings.videoTile
        self.keepAudio = settings.keepAudio
        self.sceneCutEnabled = settings.sceneCutEnabled
        self.sceneCut = settings.sceneCut
        self.dedupEnabled = settings.dedupEnabled
        self.dedupMode = settings.dedupMode
        self.dedupSmart = settings.dedupSmart
        self.dedupAnime = settings.dedupAnime
        self.dedupPhaseAlign = settings.dedupPhaseAlign
        self.dedupAlgo = settings.dedupAlgo
        self.dedupContentFps = settings.dedupContentFps
        self.dedupProtectScenes = settings.dedupProtectScenes
        self.dedupSad = settings.dedupSad
        self.dedupSsim = settings.dedupSsim
        self.dedupHi = settings.dedupHi
        self.dedupLo = settings.dedupLo
        self.dedupFrac = settings.dedupFrac
        self.dedupSceneThr = settings.dedupSceneThr
        self.upscaleModel = upscaleModel
    }

    public init(mode: VideoJobMode, interpEngine: Int, rifeModel: Int, rifeQuality: Int, alhTier: Int,
                scale: Int, exportQuality: Int, videoTile: Int, keepAudio: Bool, sceneCutEnabled: Bool,
                sceneCut: Int, dedupEnabled: Bool, dedupMode: Int, dedupSmart: Int, dedupAnime: Int,
                dedupPhaseAlign: Bool, dedupAlgo: Int, dedupContentFps: Double, dedupProtectScenes: Bool,
                dedupSad: Double, dedupSsim: Double, dedupHi: Int, dedupLo: Int, dedupFrac: Double,
                dedupSceneThr: Double, upscaleModel: Int? = nil) {
        self.mode = mode
        self.interpEngine = interpEngine
        self.rifeModel = rifeModel
        self.rifeQuality = rifeQuality
        self.alhTier = alhTier
        self.scale = scale
        self.exportQuality = exportQuality
        self.videoTile = videoTile
        self.keepAudio = keepAudio
        self.sceneCutEnabled = sceneCutEnabled
        self.sceneCut = sceneCut
        self.dedupEnabled = dedupEnabled
        self.dedupMode = dedupMode
        self.dedupSmart = dedupSmart
        self.dedupAnime = dedupAnime
        self.dedupPhaseAlign = dedupPhaseAlign
        self.dedupAlgo = dedupAlgo
        self.dedupContentFps = dedupContentFps
        self.dedupProtectScenes = dedupProtectScenes
        self.dedupSad = dedupSad
        self.dedupSsim = dedupSsim
        self.dedupHi = dedupHi
        self.dedupLo = dedupLo
        self.dedupFrac = dedupFrac
        self.dedupSceneThr = dedupSceneThr
        self.upscaleModel = upscaleModel
    }
}

public struct VideoItemResult: Sendable {
    public var inputURL: URL
    public var outputURL: URL
    public var width: Int
    public var height: Int
    public var fps: Double
    public var durationSeconds: Double
    public var frameCount: Int
    public var audioIncluded: Bool

    public init(inputURL: URL, outputURL: URL, width: Int, height: Int, fps: Double,
                durationSeconds: Double, frameCount: Int, audioIncluded: Bool) {
        self.inputURL = inputURL
        self.outputURL = outputURL
        self.width = width
        self.height = height
        self.fps = fps
        self.durationSeconds = durationSeconds
        self.frameCount = frameCount
        self.audioIncluded = audioIncluded
    }
}

public struct VideoBatchSummary: Sendable {
    public var total: Int
    public var succeeded: Int
    public var failed: Int
    public var stopped: Int
    public var results: [VideoItemResult]
    public var failures: [String]
    public var skippedReasons: [String]
    public var summaryText: String
    public var stoppedByUser: Bool

    public init(total: Int, succeeded: Int, failed: Int, stopped: Int, results: [VideoItemResult],
                failures: [String], skippedReasons: [String], summaryText: String, stoppedByUser: Bool) {
        self.total = total
        self.succeeded = succeeded
        self.failed = failed
        self.stopped = stopped
        self.results = results
        self.failures = failures
        self.skippedReasons = skippedReasons
        self.summaryText = summaryText
        self.stoppedByUser = stoppedByUser
    }
}

public protocol VideoExportSink: Sendable {
    func saveVideo(at url: URL) async throws
}
