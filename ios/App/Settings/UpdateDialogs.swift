// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore
import ALHSystem

enum AppDialogSheet: Identifiable, Equatable {
    case firstRunNotes
    case releaseNotes
    case releaseDetail
    case updateAvailable
    case backgroundGuide

    var id: String {
        switch self {
        case .firstRunNotes: return "firstRunNotes"
        case .releaseNotes: return "releaseNotes"
        case .releaseDetail: return "releaseDetail"
        case .updateAvailable: return "updateAvailable"
        case .backgroundGuide: return "backgroundGuide"
        }
    }
}

struct UpdateDialogPayload: Equatable {
    var info: ReleaseInfo
    var downloadURL: String
    var mirrorURL: String
    var summary: String
}

@MainActor
final class AppDialogPresenter: ObservableObject {
    static let shared = AppDialogPresenter()

    @Published var activeSheet: AppDialogSheet?

    @Published var showFirstRunReleaseDetail = false
    @Published var showUpdateDetailPage = false
    @Published var showUpdateAvailable = false

    @Published var pendingRelease: ReleaseInfo?
    @Published var pendingDownloadURL = ""
    @Published var pendingMirrorURL = ""
    @Published var pendingSummary = ""

    @Published var updateDialogPayload: UpdateDialogPayload? {
        didSet {
            if let payload = updateDialogPayload {
                applyUpdatePayload(payload)
            }
        }
    }

    /// Optional body override for the full announcement (`releaseNotes`) sheet.
    @Published var releaseNotesOverride: String?

    private init() {}

    private func applyUpdatePayload(_ payload: UpdateDialogPayload) {
        pendingRelease = payload.info
        pendingDownloadURL = payload.downloadURL
        pendingMirrorURL = payload.mirrorURL
        pendingSummary = payload.summary
        showUpdateAvailable = true
        activeSheet = .updateAvailable
    }

    func presentUpdate(_ result: UpdateCheckResult) {
        switch result {
        case .updateAvailable(let info, let downloadURL, let mirrorURL, let summary):
            updateDialogPayload = UpdateDialogPayload(
                info: info,
                downloadURL: downloadURL,
                mirrorURL: mirrorURL,
                summary: summary
            )
        case .upToDate:
            JobCenter.shared.showBanner("当前已是最新版本 \(AppIdentity.version)")
        case .failed(let message):
            JobCenter.shared.showBanner(message)
        }
    }

    func presentUpdate(info: ReleaseInfo, downloadURL: String, mirrorURL: String, summary: String) {
        updateDialogPayload = UpdateDialogPayload(
            info: info,
            downloadURL: downloadURL,
            mirrorURL: mirrorURL,
            summary: summary
        )
    }

    func clearFlags() {
        showFirstRunReleaseDetail = false
        showUpdateDetailPage = false
        showUpdateAvailable = false
    }

    var effectiveUpdatePayload: UpdateDialogPayload? {
        if let payload = updateDialogPayload { return payload }
        guard let info = pendingRelease else { return nil }
        return UpdateDialogPayload(
            info: info,
            downloadURL: pendingDownloadURL,
            mirrorURL: pendingMirrorURL,
            summary: pendingSummary
        )
    }
}

/// Root-level host for update dialogs & release note sheets. Safe to place in a ZStack
/// (renders a zero-size clear view). Presents at most one sheet at a time.
struct GlobalDialogHost: View {
    @ObservedObject private var presenter: AppDialogPresenter
    @StateObject private var settingsObserver = SettingsObserver()
    private let settings = SettingsStore.shared

    @State private var pendingNextSheet: AppDialogSheet?
    @State private var openedDetailFromFirstRun = false

    init() {
        _presenter = ObservedObject(wrappedValue: AppDialogPresenter.shared)
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .sheet(item: $presenter.activeSheet, onDismiss: handleSheetDismissed) { sheet in
                sheetContent(for: sheet)
            }
            .task { await scheduleFirstRunCheck() }
            .onChange(of: settings.needsDisclaimer) { _, needed in
                if !needed {
                    Task { await scheduleFirstRunCheck() }
                }
            }
            .onChange(of: presenter.activeSheet) { _, newValue in
                if let newValue, pendingNextSheet == nil {
                    if newValue != .releaseDetail && newValue != .releaseNotes {
                        openedDetailFromFirstRun = false
                    }
                }
            }
            .onChange(of: presenter.showFirstRunReleaseDetail) { _, value in
                if value, presenter.activeSheet != .firstRunNotes {
                    presenter.activeSheet = .firstRunNotes
                }
            }
            .onChange(of: presenter.showUpdateDetailPage) { _, value in
                if value, presenter.activeSheet != .releaseDetail {
                    presenter.activeSheet = .releaseDetail
                }
            }
            .onChange(of: presenter.showUpdateAvailable) { _, value in
                if value, presenter.activeSheet != .updateAvailable, presenter.effectiveUpdatePayload != nil {
                    presenter.activeSheet = .updateAvailable
                }
            }
    }

    @ViewBuilder
    private func sheetContent(for sheet: AppDialogSheet) -> some View {
        switch sheet {
        case .firstRunNotes:
            FirstRunReleaseNotesSheet(
                version: AppIdentity.version,
                onShowDetails: {
                    openedDetailFromFirstRun = true
                    settings.changesSeenVersion = AppIdentity.version
                    switchSheet(to: .releaseDetail)
                },
                onAcknowledge: {
                    settings.changesSeenVersion = AppIdentity.version
                    closeSheet()
                }
            )
        case .releaseNotes:
            FullAnnouncementSheet(
                text: presenter.releaseNotesOverride ?? UpdateService.shared.cachedAnnouncementText(),
                onDone: { closeSheet() }
            )
        case .releaseDetail:
            NavigationStack {
                ReleaseNotesView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { closeSheet() }
                        }
                    }
            }
            .preferredColorScheme(settingsColorScheme(settings.themeMode))
        case .updateAvailable:
            if let payload = presenter.effectiveUpdatePayload {
                UpdateAvailableDialogSheet(
                    payload: payload,
                    onShowFullText: { body in
                        presenter.releaseNotesOverride = body
                        switchSheet(to: .releaseNotes)
                    },
                    onLater: { closeSheet() }
                )
            } else {
                FullAnnouncementSheet(text: "", onDone: { closeSheet() })
            }
        case .backgroundGuide:
            NavigationStack {
                iOSBackgroundGuideView()
            }
            .preferredColorScheme(settingsColorScheme(settings.themeMode))
        }
    }

    private func switchSheet(to target: AppDialogSheet) {
        pendingNextSheet = target
        presenter.activeSheet = nil
    }

    private func closeSheet() {
        pendingNextSheet = nil
        presenter.activeSheet = nil
    }

    private func handleSheetDismissed() {
        if let next = pendingNextSheet {
            pendingNextSheet = nil
            presenter.activeSheet = next
            return
        }
        presenter.clearFlags()
        presenter.releaseNotesOverride = nil
        if openedDetailFromFirstRun {
            settings.changesSeenVersion = AppIdentity.version
            openedDetailFromFirstRun = false
        }
    }

    @MainActor
    private func scheduleFirstRunCheck() async {
        guard !settings.needsDisclaimer else { return }
        guard settings.changesSeenVersion != AppIdentity.version else { return }
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard !Task.isCancelled else { return }
        guard !settings.needsDisclaimer,
              settings.changesSeenVersion != AppIdentity.version,
              presenter.activeSheet == nil else { return }
        openedDetailFromFirstRun = true
        presenter.showFirstRunReleaseDetail = true
        presenter.activeSheet = .firstRunNotes
    }
}

// MARK: - Built-in changelog

enum BuiltinChangelog {
    static let records: [(version: String, notes: String)] = [
        ("0.3.0", """
        • 完善更新详情与联网公告展示，支持 GitHub 直连与镜像下载并校验链接域名。
        • 增加日志脱敏分享、导出与系统缓存清理。
        • 优化「主题和样式」与性能模式、推理设备说明。
        """),
        ("0.2.0", """
        • 图片放大使用 CoreML Real-ESRGAN 模型在本机离线运行，支持 2× / 3× / 4× 与 PNG / JPEG 导出。
        • 支持原图与结果对比，处理结果可保存到相册。
        • 新增首次启动「使用协议与免责声明」确认门与更新检查。
        • 新增「主题和样式」「性能模式」「推理设备」「处理时保持亮屏」设置项。
        • 新增日志查看、分享与导出功能。
        """)
    ]

    static func notes(for version: String) -> String {
        let clean = version.hasPrefix("v") ? String(version.dropFirst()) : version
        if let match = records.first(where: { $0.version == clean }) {
            return match.notes
        }
        return "暂无本地记录，可刷新公告查看最新发布内容。"
    }
}

// MARK: - Sheet views

private struct FirstRunReleaseNotesSheet: View {
    let version: String
    let onShowDetails: () -> Void
    let onAcknowledge: () -> Void

    private var cachedAnnouncement: String {
        UpdateService.shared.cachedAnnouncementText()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsCard {
                        Text("本机更新记录")
                            .font(.headline)
                        Text(BuiltinChangelog.notes(for: version))
                            .font(.subheadline)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                    }

                    if !cachedAnnouncement.isEmpty {
                        SettingsCard {
                            Text("最新发布说明")
                                .font(.headline)
                            Text(cachedAnnouncement)
                                .font(.subheadline)
                                .lineSpacing(3)
                                .lineLimit(8)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("更新详情 \(AppIdentity.version)")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button("查看详情", action: onShowDetails)
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                    Button("知道了", action: onAcknowledge)
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)
                }
                .frame(minHeight: 44)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

private struct FullAnnouncementSheet: View {
    let text: String
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "暂无公告正文，可前往发布页查看。" : text)
                    .font(.body)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("更新详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", action: onDone)
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

private struct UpdateAvailableDialogSheet: View {
    let payload: UpdateDialogPayload
    let onShowFullText: (String) -> Void
    let onLater: () -> Void

    private let settings = SettingsStore.shared
    @StateObject private var settingsObserver = SettingsObserver()
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Text("发现新版本")
                        .font(.title3.bold())
                    SettingsVersionBadge(text: payload.info.tagName.isEmpty ? "v\(payload.info.versionName)" : payload.info.tagName)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text("当前版本 \(AppIdentity.version)　→　\(payload.info.tagName.isEmpty ? payload.info.versionName : payload.info.tagName)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("更新公告")
                            .font(.subheadline.bold())
                        Spacer()
                        Button {
                            onShowFullText(fullBody)
                        } label: {
                            HStack(spacing: 2) {
                                Text("查看全文")
                                    .font(.caption)
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    Text(summaryText)
                        .font(.subheadline)
                        .lineSpacing(3)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 16))

                Toggle("不再提示更新", isOn: Binding(
                    get: { settings.muteUpdates },
                    set: { newValue in
                        settings.muteUpdates = newValue
                        if !newValue { UpdateService.shared.startIfNeeded() }
                    }
                ))
                .font(.subheadline)

                if githubURL != nil {
                    Button {
                        openValidated(payload.downloadURL)
                    } label: {
                        Label("GitHub 直连", systemImage: "arrow.down.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                    }
                    .buttonStyle(.borderedProminent)
                }

                if mirrorURL != nil {
                    Button {
                        openValidated(payload.mirrorURL)
                    } label: {
                        Text("镜像下载")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                    }
                    .buttonStyle(.bordered)
                }

                if githubURL == nil {
                    Text("当前版本 \(AppIdentity.version)。安装包暂未就绪，请稍后到发布页查看。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Text("更新文件为 .ipa（由浏览器下载）。安装方式与自签说明请见发布页。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    Button {
                        openURL(SettingsExternalLinks.releasesURL)
                    } label: {
                        Text("查看发布页")
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                    }
                    .buttonStyle(.bordered)

                    Button("稍后再说", action: onLater)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                }
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var fullBody: String {
        let body = payload.info.body.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? payload.summary : body
    }

    private var summaryText: String {
        let summary = payload.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !summary.isEmpty { return summary }
        return fullBody.isEmpty ? "新版本已发布，点击查看全文了解详情。" : fullBody
    }

    private var githubURL: URL? {
        SettingsExternalLinks.allowedUpdateURL(payload.downloadURL)
    }

    private var mirrorURL: URL? {
        SettingsExternalLinks.allowedUpdateURL(payload.mirrorURL)
    }

    private func openValidated(_ string: String) {
        guard let url = SettingsExternalLinks.allowedUpdateURL(string) else {
            JobCenter.shared.showBanner("下载链接域名不受信任，已拦截")
            return
        }
        openURL(url)
    }
}

// MARK: - Settings -> Release Notes page

struct ReleaseNotesView: View {
    private let settings = SettingsStore.shared
    @ObservedObject private var updateService: UpdateService

    @State private var cachedBody = ""
    @State private var remoteRelease: ReleaseInfo?
    @State private var statusText = "本机更新记录"
    @State private var errorText: String?

    init() {
        _updateService = ObservedObject(wrappedValue: UpdateService.shared)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: DesignTokens.cardSpacing) {
                HStack(alignment: .center) {
                    Text(statusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("刷新公告") {
                        refreshAnnouncement()
                    }
                    .font(.footnote.weight(.medium))
                    .disabled(updateService.isChecking)
                }
                .padding(.horizontal, 4)

                if let errorText, !errorText.isEmpty {
                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(DesignTokens.destructive)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }

                SettingsCard {
                    HStack {
                        Text("当前版本")
                            .font(.system(size: DesignTokens.cardTitleSize, weight: .bold))
                        Spacer()
                        SettingsVersionBadge(text: AppIdentity.version)
                    }
                    Text(BuiltinChangelog.notes(for: AppIdentity.version))
                        .font(.subheadline)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                }

                SettingsCard {
                    HStack {
                        Text("联网公告")
                            .font(.system(size: DesignTokens.cardTitleSize, weight: .bold))
                        Spacer()
                        if remoteRelease?.versionName == AppIdentity.version {
                            Text("当前版本")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("最近发布")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(cachedBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "暂无公告正文，可前往发布页查看。" : cachedBody)
                        .font(.subheadline)
                        .lineSpacing(3)
                        .textSelection(.enabled)

                    if updateService.hasNewVersion, let latest = updateService.latestTag {
                        Divider()
                        Button {
                            let info = remoteRelease ?? updateService.loadCachedRelease()
                            let ipaURL = info?.assetURLs.first(where: { $0.lowercased().hasSuffix(".ipa") }) ?? ""
                            if let info, !ipaURL.isEmpty {
                                let mirror = UpdateService.mirrorBase + ipaURL
                                AppDialogPresenter.shared.presentUpdate(info: info, downloadURL: ipaURL, mirrorURL: mirror, summary: String(info.body.prefix(160)))
                            } else {
                                openReleasePage()
                            }
                        } label: {
                            Text("查看发现的新版本 (\(latest))")
                                .font(.subheadline.weight(.medium))
                        }
                    }

                    Divider()

                    Button {
                        openReleasePage()
                    } label: {
                        HStack {
                            Text("查看发布页")
                                .font(.subheadline)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }

                SettingsCard {
                    Text("历史版本")
                        .font(.system(size: DesignTokens.cardTitleSize, weight: .bold))
                    ForEach(BuiltinChangelog.records, id: \.version) { record in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("v\(record.version)")
                                    .font(.subheadline.bold())
                                if record.version == AppIdentity.version {
                                    Text("当前")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(record.notes)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineSpacing(2)
                                .textSelection(.enabled)
                        }
                        if record.version != BuiltinChangelog.records.last?.version {
                            Divider()
                        }
                    }
                }
            }
            .padding(.horizontal, DesignTokens.pagePadding)
            .padding(.top, 4)
            .padding(.bottom, 28)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("更新详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { loadCached() }
    }

    @Environment(\.openURL) private var openURL

    private func loadCached() {
        if let cached = updateService.loadCachedRelease(), !cached.body.isEmpty {
            remoteRelease = cached
            cachedBody = cached.body
            if cached.versionName != AppIdentity.version {
                statusText = "上次保存的公告"
            }
        } else {
            cachedBody = updateService.cachedAnnouncementText()
        }
    }

    private func refreshAnnouncement() {
        errorText = nil
        statusText = "正在获取公告…"
        Task { @MainActor in
            let result = await UpdateService.shared.checkManually()
            switch result {
            case .upToDate:
                statusText = "当前已是最新版本"
                cachedBody = updateService.cachedAnnouncementText()
                remoteRelease = updateService.loadCachedRelease()
            case .updateAvailable(let info, _, _, _):
                remoteRelease = info
                cachedBody = info.body.isEmpty ? updateService.cachedAnnouncementText() : info.body
                statusText = "来自 GitHub 的最新公告"
            case .failed(let message):
                statusText = "暂时无法联网，已显示本机记录"
                errorText = message
                cachedBody = updateService.cachedAnnouncementText()
            }
        }
    }

    private func openReleasePage() {
        openURL(SettingsExternalLinks.releasesURL)
    }
}
