# ALHSystem 模块 API（供 SwiftUI UI Agent 对接）

模块依赖：`ALHCore`（`SettingsStore` / `LogStore` / `JobCenter` / `AppIdentity`）+ `Combine` / `Foundation`。
仅 iOS 分支使用 `#if os(iOS)` 引入 `UIKit`、`UserNotifications`；macOS 可直接编译测试。

## 1. 更新检查 `UpdateService`（`@MainActor ObservableObject`）

```swift
public struct ReleaseInfo: Sendable, Equatable {
    public var tagName: String        // 如 "v0.3.0"
    public var versionName: String    // 如 "0.3.0"（去 v 后的数字段）
    public var body: String           // 已经 _readable 清洗后的纯文本更新说明（不含 HTML/markdown 链接/加粗等）
    public var publishedAt: String    // ISO8601 字符串，来自缓存恢复时为 ""
    public var assetURLs: [String]    // 缓存恢复的 ReleaseInfo 恒为 []（公告缓存绝不恢复下载目标）
    public init(tagName: String, versionName: String, body: String, publishedAt: String, assetURLs: [String])
}

public enum UpdateCheckResult: Sendable, Equatable {
    case upToDate(currentVersion: String)
    case updateAvailable(ReleaseInfo, downloadURL: String, mirrorURL: String, summary: String)
    case failed(String)
}
```

- `UpdateService.shared`：默认更新源 `QuinnTangO/QingTang-ALH-iOS`（本 fork，非上游官方仓库）。
- `init(repoOwnerRepo: String = "QuinnTangO/QingTang-ALH-iOS", currentVersion: String = AppIdentity.version, settings: SettingsStore = .shared, fetcher: (@Sendable (URL, Bool) async throws -> (Data, HTTPURLResponse))? = nil)`
  - 初始化时从 `settings.releaseAnnouncementCache` 恢复公告：`latestTag`、`hasNewVersion`（若缓存版本新于当前版本）、`bannerText`（`"有新版本 x.y.z"` 或 `""`），不发起网络。
- `@Published public private(set) var isChecking: Bool` / `hasNewVersion: Bool` / `latestTag: String?` / `bannerText: String`
- `startIfNeeded()`：在**协议同意后**调用。静音或未同意协议时不启动。启动 2 小时周期定时器并触发到期启动检查（幂等，可重复调用）。
- `stop()`：停止定时器并取消进行中的检查（`isChecking` 复位为 false）。
- `appEnteredForeground()` / `appEnteredBackground()`：回前台时若距上次检查 ≥2 小时且未静音/已同意协议则补查。退后台期间定时器到期不触发网络。
- `checkManually() async -> UpdateCheckResult`：**静音更新开启时仍允许手动检查**（上游规则）；未同意协议时直接返回 `.failed` 不联网。并发重复调用合并到同一任务。
- `checkQuietly(reason: String) async -> UpdateCheckResult`：`muteUpdates == true` 或 `needsDisclaimer == true` 时直接跳过返回 `.upToDate`，不请求网络。
- `cachedAnnouncementText() -> String`：返回本地缓存清洗后的完整更新说明（无缓存返回 `""`）。
- `loadCachedRelease() -> ReleaseInfo?` / `saveReleaseCache(_ info: ReleaseInfo)` / `clearCacheForTests()`
- 静态工具与常量（`nonisolated` 可在任意上下文调用）：
  - `UpdateService.checkInterval` = `7200`（`2 * 3600`）
  - `UpdateService.maxResponseBytes` = `1_048_576`（1 MiB），`requestTimeout` = 4s，`apiTimeout` = 5s，`fallbackTimeout` = 7s，`maxCacheCharacters` = 64000，`mirrorBase` = `"https://gh-proxy.com/"`
  - `UpdateService.previewText(_ notes: String) -> String`：前 4 行摘要（见下方规则）
  - `UpdateService.readableBody(_ body: String) -> String`
  - `UpdateService.isVersionNewer(_ candidate: String, than current: String) -> Bool`（`1.10.0 > 1.9.9`，支持去 `v`/`V`）
  - `UpdateService.isAllowedDownloadURL(_ urlString: String, repo: String = "QuinnTangO/QingTang-ALH-iOS") -> Bool`

下载与更新行为要点（UI 展示注意）：
- 仅接受 `https://github.com/<repo>/releases/download/<tag>/<name>.ipa` 白名单地址作为安装包下载地址；`mirrorURL` 为 `"https://gh-proxy.com/" + downloadURL`（注意镜像 URL 内嵌完整 `https://...`）。
- `.updateAvailable` 的 `downloadURL` 可直接交给 Safari/`SFSafariViewController` 或下载器，由用户在 Safari 下载/侧载安装；建议提供「GitHub 直连」与「第三方镜像」两个按钮，并注明镜像为第三方服务。
- 新版无 `.ipa` 或 `.ipa` 链接不在白名单内 → 返回 `.failed`（不上报 `updateAvailable`）。非 beta/draft、3 段版本号规则 `^[vV]?\d{1,9}\.\d{1,9}\.\d{1,9}$`。

## 2. 日志脱敏与导出

```swift
public enum LogSanitizer {
    public static func sanitize(_ text: String) -> String          // 上游 FilterText：整行过滤非安全行并去掉末尾空白
    public static func isSafe(_ text: String) -> Bool
    public static func isStoredRecord(_ line: String) -> Bool      // 仅带 [HH:mm:ss] / [HH:mm:ss.fff] 等成帧前缀的安全行
    public static func filterStoredExport(_ text: String) -> String // 上游 Export：仅输出 \n 结束的安全成帧行
}
public enum LogExporter {
    public static func writeSanitizedCopy() throws -> URL  // 分享日志：脱敏副本 .log（UI 用 ShareLink / UIActivityViewController 分享）
    public static func writeFullExportCopy() throws -> URL // 导出日志：完整未脱敏日志文本副本 .log
}
```
注意：上游脱敏策略是**整行剔除**（含路径、URL、`file://`/`content://`、手机号/11 位连续数字、IP、MAC、IPv6、邮箱、UUID、32/24 位 hex ID、令牌/密码/账号/设备字段、`QQ`/`微信`/`姓名` 字段等行），不是替换为 `<路径>` 占位符。普通尺寸/帧数/耗时/编码器参数日志行保留。

## 3. 缓存清理 `CacheManager`（`@unchecked Sendable`）

```swift
CacheManager.shared                       // 或 CacheManager(rootDirectory: nil)
usageBytes() -> Int64                     // 仅统计白名单临时前缀与合规 GPU 编译缓存的字节数
usageString() -> String                   // 上游 SizeText："500B" / "1.5KB"（0.#KB）/ "12.34MB"（0.##MB，无空格）
clearTemporaryFiles() -> Int64            // 手动清理，返回实际释放字节数
cleanStaleOnLaunch()                      // 启动清理：同步删除修改时间早于 1 小时前的临时前缀条目（不动 GPU 编译缓存）
```
- 白名单前缀（大小写不敏感）：`alh_`、`vid_`、`vidout_`、`src_`、`upx_`、`cut_`、`cutout_`、`thumb_`，位于 Caches 与 tmp 目录顶层（子目录递归计入，跳过符号链接）。
- GPU 编译缓存：`Application Support/ncnn_pipe_<12 位大写十六进制>.bin`（仅手动清理删除，启动清理保留）。
- **永不触碰**：相册成品、Documents 导出文件、模型文件、日志文件、偏好设置。符合上游「清理缓存」确认文案（删除临时处理文件和 GPU 编译缓存，保留原片、成品、模型和诊断日志）。

## 4. 通知与后台任务（iOS 实实现，macOS 安全空实现）

```swift
public enum NotificationSupport {
    static let categoryIdentifier = "ALH_JOB_PROGRESS"
    static let stopActionIdentifier = "ALH_STOP_JOB"
    static let progressNotificationID = "ALH_PROGRESS_ACTIVE"
    static func installDelegate(stopHandler: @escaping @Sendable () -> Void)
    static func requestAuthorization() async -> Bool
    static func authorizationStatus() async -> Bool
    static func openNotificationSettings()
    static func showProgress(title: String, progress: Double, message: String, isPaused: Bool)
    static func clearProgress()
    static func scheduleCompletionNotice(title: String, body: String)
}
```
- App 启动/任务开始时调用一次：
  `NotificationSupport.installDelegate(stopHandler: { Task { @MainActor in JobCenter.shared.cancel() } })`
  （若未调用注入，`NotificationActionHandler` 默认回退也在 iOS 上调用 `JobCenter.shared.cancel()`。）
- `showProgress`：进度本地通知，category 含「停止」action；限频最多每秒 1 次（暂停状态变化与 `progress >= 1.0` 立即发送），无声音、前台不弹横幅。任务结束后调用 `clearProgress()`。完成提醒用 `scheduleCompletionNotice`（有提示音，前台显示 `.banner`）。

```swift
public final class BackgroundTaskGuard: @unchecked Sendable {
    public init(onExpire: @escaping () -> Void = {})
    public func begin()   // iOS 申请后台执行时间，macOS 空实现
    public func end()     // 结束申请；过期回调先调用 onExpire 再 endBackgroundTask（可多次安全调用 end）
}
```
使用建议：长任务开始/暂停恢复时 `begin()`，收到过期回调在 `onExpire` 里触发取消逻辑，任务结束或取消时务必调用 `end()`。iOS 不支持 Android 式「锁定最近任务卡片」和精确常驻保活，UI 后台指南只展示系统设置入口与说明文案。

## 协议文本
`AgreementTexts` 不在本模块内，协议 10 节全文由 UI 模块自行维护（协议同意后调用 `SettingsStore.markDisclaimerAccepted()`，再调用 `UpdateService.shared.startIfNeeded()`）。
