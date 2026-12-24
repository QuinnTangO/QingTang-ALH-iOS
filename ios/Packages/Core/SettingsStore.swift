// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation

/// 推理设备模式（与 Android InferenceBackendMode 对齐）。
public enum InferenceBackendMode: Int, CaseIterable, Sendable {
    case auto = 0
    case gpu = 1
    case cpu = 2
}

/// 主题模式（与 Android AppThemeMode 对齐）。
public enum AppThemeMode: Int, CaseIterable, Sendable {
    case system = 0
    case light = 1
    case dark = 2
}

/// 应用设置（默认值与键名对齐上游 ALH Pro Mobile 1.1.0 AppSettings + Flutter defaults）。
/// 线程安全，持久化到 UserDefaults。UI 可通过 revision 触发刷新。
public final class SettingsStore: @unchecked Sendable {
    public static let shared = SettingsStore()

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var observers: [UUID: () -> Void] = [:]
    public private(set) var revision: Int = 0

    public static let disclaimerRevision = 6

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        registerDefaults()
    }

    public convenience init(suiteName: String) {
        self.init(defaults: UserDefaults(suiteName: suiteName)!)
    }

    public func addObserver(_ block: @escaping () -> Void) -> UUID {
        lock.lock(); defer { lock.unlock() }
        let id = UUID()
        observers[id] = block
        return id
    }

    public func removeObserver(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        observers.removeValue(forKey: id)
    }

    private func registerDefaults() {
        lock.lock(); defer { lock.unlock() }
        defaults.register(defaults: [
            "theme_mode": 0,
            "animations": true,
            "liquid_glass": true,
            "slider_bounce": true,
            "swipe_pages": false,
            "reduce_motion_while_processing": true,
            "mute_updates": false,
            "show_log_panel": true,
            "perf_gear": 2,
            "inference_backend": 0,
            "keep_screen_on": true,
            "lock_confirmed": false,
            "upscale_model": 0,
            "blur_repair_mode": 0,
            "scale0": 0, "scale1": 0, "scale2": 0,
            "jpeg": 0,
            "export1": 2, "export2": 2,
            "video_tile": 0,
            "video_model": 1,
            "keep_audio": true,
            "interp_engine": 0,
            "rife_model": 0,
            "rife_quality": 0,
            "alh_tier": 1,
            "scene": true,
            "scene_cut": 40,
            "dedup": false,
            "mode": 0,
            "smart": 0,
            "anime": 0,
            "algo": 0,
            "fps": 12.0,
            "align": true,
            "protect": true,
            "sad": 3.0,
            "ssim": 0.97,
            "hi": 12,
            "lo": 5,
            "frac": 0.33,
            "thr": 0.01,
            "denoise": 0, "clarity": 0, "sharpen": 0, "unsharp": 0,
            "dehaze": 0, "detail": 0, "deblur": 0,
            "disclaimer_accepted": "",
            "changes_seen_version": "",
            "release_announcement_cache": "",
            "session_first_start_done": false,
        ])
    }

    private func getI(_ key: String) -> Int { lock.lock(); defer { lock.unlock() }; return defaults.integer(forKey: key) }
    private func setI(_ key: String, _ value: Int) { lock.lock(); defaults.set(value, forKey: key); lock.unlock(); notify() }
    private func getD(_ key: String) -> Double { lock.lock(); defer { lock.unlock() }; return defaults.double(forKey: key) }
    private func setD(_ key: String, _ value: Double) { lock.lock(); defaults.set(value, forKey: key); lock.unlock(); notify() }
    private func getB(_ key: String) -> Bool { lock.lock(); defer { lock.unlock() }; return defaults.bool(forKey: key) }
    private func setB(_ key: String, _ value: Bool) { lock.lock(); defaults.set(value, forKey: key); lock.unlock(); notify() }
    private func getS(_ key: String) -> String { lock.lock(); defer { lock.unlock() }; return defaults.string(forKey: key) ?? "" }
    private func setS(_ key: String, _ value: String) { lock.lock(); defaults.set(value, forKey: key); lock.unlock(); notify() }

    private func notify() {
        lock.lock()
        revision &+= 1
        let blocks = Array(observers.values)
        lock.unlock()
        for b in blocks { b() }
    }

    // 外观与动效
    public var themeMode: AppThemeMode { get { AppThemeMode(rawValue: getI("theme_mode")) ?? .system } set { setI("theme_mode", newValue.rawValue) } }
    public var animations: Bool { get { getB("animations") } set { setB("animations", newValue) } }
    public var liquidGlass: Bool { get { getB("liquid_glass") } set { setB("liquid_glass", newValue) } }
    public var sliderBounce: Bool { get { getB("slider_bounce") } set { setB("slider_bounce", newValue) } }
    public var swipePages: Bool { get { getB("swipe_pages") } set { setB("swipe_pages", newValue) } }
    public var reduceMotionWhileProcessing: Bool { get { getB("reduce_motion_while_processing") } set { setB("reduce_motion_while_processing", newValue) } }
    public var showLogPanel: Bool { get { getB("show_log_panel") } set { setB("show_log_panel", newValue) } }
    public var muteUpdates: Bool { get { getB("mute_updates") } set { setB("mute_updates", newValue) } }

    // 处理与性能
    public var perfGear: Int { get { getI("perf_gear") } set { setI("perf_gear", min(3, max(1, newValue))) } }
    public var inferenceBackend: InferenceBackendMode { get { InferenceBackendMode(rawValue: getI("inference_backend")) ?? .auto } set { setI("inference_backend", newValue.rawValue) } }
    public var keepScreenOn: Bool { get { getB("keep_screen_on") } set { setB("keep_screen_on", newValue) } }
    public var lockConfirmed: Bool { get { getB("lock_confirmed") } set { setB("lock_confirmed", newValue) } }

    // 图片超分
    public var upscaleModel: Int { get { getI("upscale_model") } set { setI("upscale_model", min(4, max(0, newValue))) } }
    /// 0 自动 / 2 关 / 3 50% / 4 25% / 5 75%（1 已废弃映射为 0）
    public var blurRepairMode: Int {
        get { let v = getI("blur_repair_mode"); return v == 1 ? 0 : v }
        set { let v = newValue == 1 ? 0 : newValue; setI("blur_repair_mode", min(5, max(0, v))) }
    }
    /// 0→2×, 1→3×, 2→4×
    public var scale0: Int { get { min(2, max(0, getI("scale0"))) } set { setI("scale0", min(2, max(0, newValue))) } }
    public var scale1: Int { get { min(2, max(0, getI("scale1"))) } set { setI("scale1", min(2, max(0, newValue))) } }
    public var scale2: Int { get { min(2, max(0, getI("scale2"))) } set { setI("scale2", min(2, max(0, newValue))) } }
    public var scaleLabels: [String] { ["2×", "3×", "4×"] }
    public var scaleValues: [Int] { [2, 3, 4] }
    /// 0 PNG / 1 JPG
    public var jpeg: Int { get { min(1, max(0, getI("jpeg"))) } set { setI("jpeg", min(1, max(0, newValue))) } }

    public var denoise: Int { get { min(3, max(0, getI("denoise"))) } set { setI("denoise", min(3, max(0, newValue))) } }
    public var clarity: Int { get { getI("clarity") } set { setI("clarity", newValue) } }
    public var sharpen: Int { get { getI("sharpen") } set { setI("sharpen", newValue) } }
    public var unsharp: Int { get { getI("unsharp") } set { setI("unsharp", newValue) } }
    public var dehaze: Int { get { getI("dehaze") } set { setI("dehaze", newValue) } }
    public var detail: Int { get { getI("detail") } set { setI("detail", newValue) } }
    public var deblur: Int { get { getI("deblur") } set { setI("deblur", newValue) } }

    // 视频（补帧与超分）
    public var videoModel: Int { get { getI("video_model") == 0 ? 0 : 1 } set { setI("video_model", newValue == 0 ? 0 : 1) } }
    public var keepAudio: Bool { get { getB("keep_audio") } set { setB("keep_audio", newValue) } }
    /// 0..4 对应 videoTiles [0,128,256,384,512]
    public var videoTile: Int { get { min(4, max(0, getI("video_tile"))) } set { setI("video_tile", min(4, max(0, newValue))) } }
    public static let videoTiles = [0, 128, 256, 384, 512]
    public var videoTileValue: Int { Self.videoTiles[videoTile] }

    public var export1: Int { get { min(3, max(0, getI("export1"))) } set { setI("export1", min(3, max(0, newValue))) } }
    public var export2: Int { get { min(3, max(0, getI("export2"))) } set { setI("export2", min(3, max(0, newValue))) } }

    /// 0 RIFE / 1 ALH Frame
    public var interpEngine: Int { get { min(1, max(0, getI("interp_engine"))) } set { setI("interp_engine", min(1, max(0, newValue))) } }
    /// 0 均衡(RIFE4.13) / 1 高质量(RIFE4.6)
    public var rifeModel: Int { get { min(1, max(0, getI("rife_model"))) } set { setI("rife_model", min(1, max(0, newValue))) } }
    /// 0 标准 / 1 快速 / 2 半分辨率光流
    public var rifeQuality: Int { get { min(2, max(0, getI("rife_quality"))) } set { setI("rife_quality", min(2, max(0, newValue))) } }
    /// 0 Lite / 1 标准 / 2 Pro
    public var alhTier: Int { get { min(2, max(0, getI("alh_tier"))) } set { setI("alh_tier", min(2, max(0, newValue))) } }

    // 补帧去重与转场
    public var sceneCutEnabled: Bool { get { getB("scene") } set { setB("scene", newValue) } }
    public var sceneCut: Int { get { getI("scene_cut") } set { setI("scene_cut", newValue) } }
    public var dedupEnabled: Bool { get { getB("dedup") } set { setB("dedup", newValue) } }
    public var dedupMode: Int { get { min(2, max(0, getI("mode"))) } set { setI("mode", min(2, max(0, newValue))) } }
    public var dedupSmart: Int { get { min(2, max(0, getI("smart"))) } set { setI("smart", min(2, max(0, newValue))) } }
    public var dedupAnime: Int { get { min(4, max(0, getI("anime"))) } set { setI("anime", min(4, max(0, newValue))) } }
    public var dedupAlgo: Int { get { min(3, max(0, getI("algo"))) } set { setI("algo", min(3, max(0, newValue))) } }
    public var dedupContentFps: Double { get { getD("fps") } set { setD("fps", newValue) } }
    public var dedupPhaseAlign: Bool { get { getB("align") } set { setB("align", newValue) } }
    public var dedupProtectScenes: Bool { get { getB("protect") } set { setB("protect", newValue) } }
    public var dedupSad: Double { get { getD("sad") } set { setD("sad", newValue) } }
    public var dedupSsim: Double { get { getD("ssim") } set { setD("ssim", newValue) } }
    public var dedupHi: Int { get { getI("hi") } set { setI("hi", newValue) } }
    public var dedupLo: Int { get { getI("lo") } set { setI("lo", newValue) } }
    public var dedupFrac: Double { get { getD("frac") } set { setD("frac", newValue) } }
    public var dedupSceneThr: Double { get { getD("thr") } set { setD("thr", newValue) } }

    // 协议与更新
    public var disclaimerStamp: String { get { getS("disclaimer_accepted") } set { setS("disclaimer_accepted", newValue) } }
    public var changesSeenVersion: String { get { getS("changes_seen_version") } set { setS("changes_seen_version", newValue) } }
    public var releaseAnnouncementCache: String { get { getS("release_announcement_cache") } set { setS("release_announcement_cache", newValue) } }
    public var sessionFirstStartDone: Bool { get { getB("session_first_start_done") } set { setB("session_first_start_done", newValue) } }

    public var needsDisclaimer: Bool {
        disclaimerStamp != "\(Self.disclaimerRevision):\(AppIdentity.version)"
    }

    public func markDisclaimerAccepted() {
        disclaimerStamp = "\(Self.disclaimerRevision):\(AppIdentity.version)"
    }

    /// 恢复默认参数；保留静音更新与协议同意，不动导出文件。可在任务结束后调用。
    public func resetParametersToDefaults() {
        let keepMute = muteUpdates
        let keepStamp = disclaimerStamp
        let keepCache = releaseAnnouncementCache
        let keepSeen = changesSeenVersion
        registerDefaultsForced()
        muteUpdates = keepMute
        disclaimerStamp = keepStamp
        releaseAnnouncementCache = keepCache
        changesSeenVersion = keepSeen
        notify()
    }

    private func registerDefaultsForced() {
        let keys = [
            "theme_mode", "animations", "liquid_glass", "slider_bounce", "swipe_pages",
            "reduce_motion_while_processing", "show_log_panel", "perf_gear", "inference_backend",
            "keep_screen_on", "lock_confirmed", "upscale_model", "blur_repair_mode",
            "scale0", "scale1", "scale2", "jpeg", "export1", "export2", "video_tile", "video_model",
            "keep_audio", "interp_engine", "rife_model", "rife_quality", "alh_tier",
            "scene", "scene_cut", "dedup", "mode", "smart", "anime", "algo", "fps", "align",
            "protect", "sad", "ssim", "hi", "lo", "frac", "thr",
            "denoise", "clarity", "sharpen", "unsharp", "dehaze", "detail", "deblur",
        ]
        lock.lock()
        defaults.removeObject(forKey: "session_first_start_done")
        for k in keys { defaults.removeObject(forKey: k) }
        lock.unlock()
        registerDefaults()
    }
}
