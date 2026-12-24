// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore
import ALHSystem

struct SettingsView: View {
    private let settings = SettingsStore.shared
    @StateObject private var settingsObserver = SettingsObserver()
    @ObservedObject private var updateService: UpdateService
    @ObservedObject private var jobCenter: JobCenter

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var notificationsGranted = true
    @State private var cacheUsageText = "正在计算…"
    @State private var showCleanCacheConfirm = false
    @State private var showResetDefaultsConfirm = false
    @State private var showBackgroundGuideSheet = false
    @State private var shareItem: ShareFileItem?
    @State private var exportItem: ExportFileItem?

    init() {
        _updateService = ObservedObject(wrappedValue: UpdateService.shared)
        _jobCenter = ObservedObject(wrappedValue: JobCenter.shared)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DesignTokens.cardSpacing) {
                    if !notificationsGranted || !settings.lockConfirmed {
                        keepAliveCard
                    }
                    processingCard
                    storageCard
                    aboutCard
                    footerView
                }
                .padding(.horizontal, DesignTokens.pagePadding)
                .padding(.top, 4)
                .padding(.bottom, DesignTokens.bottomReserve)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .preferredColorScheme(settingsColorScheme(settings.themeMode))
        }
        .task { await refreshAsyncState() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await refreshAsyncState() }
            }
        }
        .alert("清理缓存", isPresented: $showCleanCacheConfirm) {
            Button("取消", role: .cancel) {}
            Button("清理", role: .destructive) { cleanCache() }
        } message: {
            Text("将删除临时处理文件和 GPU 编译缓存，保留原片、相册中的成品、模型和本机诊断日志。下次首次使用 GPU 时可能稍慢。")
        }
        .alert("恢复默认设置", isPresented: $showResetDefaultsConfirm) {
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) {
                settings.resetParametersToDefaults()
                JobCenter.shared.showBanner("已恢复默认设置")
            }
        } message: {
            Text("重置处理参数和显示偏好，保留更新提醒选择和已导出的文件。")
        }
        .sheet(isPresented: $showBackgroundGuideSheet) {
            NavigationStack {
                iOSBackgroundGuideView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showBackgroundGuideSheet = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
        }
        .sheet(item: $exportItem) { item in
            ExportDocumentPicker(urls: [item.url]) { success in
                exportItem = nil
                if success {
                    JobCenter.shared.showBanner("日志已保存")
                }
            }
        }
    }

    // MARK: - 后台保活

    private var keepAliveCard: some View {
        SettingsCard {
            Text("后台保活")
                .font(.system(size: DesignTokens.cardTitleSize, weight: .bold))

            if !notificationsGranted {
                Button {
                    requestNotifications()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("开启通知权限")
                                .font(.system(size: DesignTokens.labelSize))
                                .foregroundStyle(.primary)
                            Text("在通知栏查看处理进度")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: DesignTokens.rowMinHeight)
                }
                .buttonStyle(.plain)
            }

            if !settings.lockConfirmed {
                Button {
                    showBackgroundGuideSheet = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("后台运行说明")
                                .font(.system(size: DesignTokens.labelSize))
                                .foregroundStyle(.primary)
                            Text("查看 iOS 后台处理与通知说明")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: DesignTokens.rowMinHeight)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 处理设置

    private var processingCard: some View {
        SettingsCard {
            Text("处理设置")
                .font(.system(size: DesignTokens.cardTitleSize, weight: .bold))

            NavigationLink {
                SettingsThemeStyleView()
            } label: {
                SettingsNavRowLabel(title: "主题和样式")
            }
            .buttonStyle(.plain)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("性能模式")
                    .font(.system(size: DesignTokens.labelSize))
                Picker("性能模式", selection: settingsBinding(\.perfGear)) {
                    Text("保守").tag(1)
                    Text("均衡").tag(2)
                    Text("全速").tag(3)
                }
                .pickerStyle(.segmented)
                Text("立即生效。控制前后台处理节奏与温控策略，不改变模型、倍率或导出质量。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("推理设备")
                    .font(.system(size: DesignTokens.labelSize))
                Picker("推理设备", selection: settingsBinding(\.inferenceBackend)) {
                    Text("自动").tag(InferenceBackendMode.auto)
                    Text("GPU").tag(InferenceBackendMode.gpu)
                    Text("CPU").tag(InferenceBackendMode.cpu)
                }
                .pickerStyle(.segmented)
                Text("从下次任务生效")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Divider()

            Toggle("处理时保持亮屏", isOn: settingsBinding(\.keepScreenOn))
                .font(.system(size: DesignTokens.labelSize))

            Divider()

            NavigationLink {
                iOSBackgroundGuideView()
            } label: {
                SettingsNavRowLabel(title: "后台运行指南")
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 存储与日志

    private var storageCard: some View {
        SettingsCard {
            Text("存储与日志")
                .font(.system(size: DesignTokens.cardTitleSize, weight: .bold))

            HStack {
                Text("缓存占用")
                    .font(.system(size: DesignTokens.labelSize))
                Spacer()
                Text(cacheUsageText)
                    .font(.system(size: DesignTokens.labelSize))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: DesignTokens.rowMinHeight - 10)

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("清理缓存")
                        .font(.system(size: DesignTokens.labelSize))
                    if jobCenter.summary.isActive {
                        Text("任务结束后可用")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("清理") {
                    showCleanCacheConfirm = true
                }
                .font(.system(size: DesignTokens.labelSize, weight: .medium))
                .foregroundStyle(DesignTokens.destructive)
                .disabled(jobCenter.summary.isActive)
            }
            .frame(minHeight: DesignTokens.rowMinHeight)

            Divider()

            NavigationLink {
                LogDetailView()
            } label: {
                SettingsNavRowLabel(title: "查看日志")
            }
            .buttonStyle(.plain)

            Divider()

            Button(action: shareLog) {
                SettingsNavRowLabel(title: "分享日志", showsChevron: false, value: nil, showsExternalIcon: true)
            }
            .buttonStyle(.plain)

            Divider()

            Button(action: exportLog) {
                SettingsNavRowLabel(title: "导出日志", showsChevron: false, value: nil, showsExternalIcon: true)
            }
            .buttonStyle(.plain)

            Divider()

            Button {
                showResetDefaultsConfirm = true
            } label: {
                HStack {
                    Text("恢复默认设置")
                        .font(.system(size: DesignTokens.labelSize))
                        .foregroundStyle(DesignTokens.destructive)
                    Spacer()
                    if jobCenter.summary.isActive {
                        Text("任务结束后可用")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: DesignTokens.rowMinHeight - 8)
            }
            .buttonStyle(.plain)
            .disabled(jobCenter.summary.isActive)
        }
    }

    // MARK: - 关于

    private var aboutCard: some View {
        SettingsCard {
            HStack {
                Text("关于")
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .bold))
                Spacer()
                SettingsVersionBadge(text: "v\(AppIdentity.version)")
            }

            Divider()

            HStack {
                Text("版本")
                    .font(.system(size: DesignTokens.labelSize))
                Spacer()
                Text("v\(AppIdentity.version) (\(AppIdentity.build))")
                    .font(.system(size: DesignTokens.labelSize))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: DesignTokens.rowMinHeight - 10)

            Divider()

            NavigationLink {
                ReleaseNotesView()
            } label: {
                SettingsNavRowLabel(title: "更新详情")
            }
            .buttonStyle(.plain)

            Divider()

            Button {
                checkForUpdatesManually()
            } label: {
                HStack {
                    Text(updateCheckLabel)
                        .font(.system(size: DesignTokens.labelSize))
                        .foregroundStyle(.primary)
                    Spacer()
                    if updateService.isChecking {
                        ProgressView()
                    } else {
                        Image(systemName: updateService.hasNewVersion ? "arrow.down.circle.fill" : "arrow.clockwise")
                            .foregroundStyle(DesignTokens.accent)
                    }
                }
                .frame(minHeight: DesignTokens.rowMinHeight - 6)
            }
            .buttonStyle(.plain)
            .disabled(updateService.isChecking)

            Toggle("不再提示更新", isOn: Binding(
                get: { settings.muteUpdates },
                set: { newValue in
                    settings.muteUpdates = newValue
                    if newValue {
                        UpdateService.shared.stop()
                    } else {
                        UpdateService.shared.startIfNeeded()
                    }
                }
            ))
            .font(.system(size: DesignTokens.labelSize))

            Divider()

            SettingsExternalLinkRow(title: "查看发布页", url: SettingsExternalLinks.releasesURL, openURL: openURL)
            Divider()
            SettingsExternalLinkRow(title: "查看 GitHub", url: AppIdentity.repoURL, openURL: openURL)
            Divider()
            SettingsExternalLinkRow(title: "反馈与问题", url: SettingsExternalLinks.issuesURL, openURL: openURL)
            Divider()

            Link(destination: AppIdentity.upstreamURL) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("原项目来源")
                            .font(.system(size: DesignTokens.labelSize))
                            .foregroundStyle(.primary)
                        Text("上游原项目（Android） · ALH-Pro-Mobile · AlLHHH · GPL-3.0")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: DesignTokens.rowMinHeight)
            }

            Link(destination: AppIdentity.githubURL) {
                HStack {
                    Text("iOS 版维护：\(AppIdentity.maintainerName)")
                        .font(.system(size: DesignTokens.labelSize))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(AppIdentity.githubHandle)
                        .font(.system(size: DesignTokens.labelSize))
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(minHeight: DesignTokens.rowMinHeight - 8)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Based on ALH Frame by AlLHHH — https://github.com/AlLHHH/ALH-Frame")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("本应用为基于开源项目的第三方派生版本，非官方版。青棠新写部分适用 ANTI-CLAUDE-LICENSE.md，混合许可，非 OSI 认可开源。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Divider()

            NavigationLink {
                AgreementTextView()
            } label: {
                SettingsNavRowLabel(title: "使用协议与免责声明")
            }
            .buttonStyle(.plain)

            Divider()

            NavigationLink {
                LicenseView()
            } label: {
                SettingsNavRowLabel(title: "开源许可")
            }
            .buttonStyle(.plain)
        }
    }

    private var footerView: some View {
        VStack(spacing: 8) {
            Text(AppIdentity.maintainerName)
                .font(.headline)
            Link(destination: AppIdentity.githubURL) {
                Label(AppIdentity.githubHandle, systemImage: "link")
                    .font(.subheadline)
            }
            Text("原作者 AlLHHH · GPL-3.0 · v\(AppIdentity.version) (\(AppIdentity.build))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .padding(.bottom, 8)
    }

    // MARK: - Actions & bindings

    private func settingsBinding<T>(_ keyPath: ReferenceWritableKeyPath<SettingsStore, T>) -> Binding<T> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { newValue in
                settings[keyPath: keyPath] = newValue
                settingsObserver.objectWillChange.send()
            }
        )
    }

    private var updateCheckLabel: String {
        if updateService.isChecking { return "正在检查" }
        if updateService.hasNewVersion { return "有新版本" }
        return "检查更新"
    }

    private func checkForUpdatesManually() {
        Task { @MainActor in
            let result = await UpdateService.shared.checkManually()
            switch result {
            case .upToDate:
                JobCenter.shared.showBanner("当前已是最新版本 \(AppIdentity.version)")
            case .failed(let message):
                JobCenter.shared.showBanner(message)
            case .updateAvailable:
                AppDialogPresenter.shared.presentUpdate(result)
            }
        }
    }

    private func refreshAsyncState() async {
        let granted = await NotificationSupport.authorizationStatus()
        notificationsGranted = granted
        let usage = CacheManager.shared.usageString()
        cacheUsageText = usage
    }

    private func requestNotifications() {
        Task { @MainActor in
            _ = await NotificationSupport.requestAuthorization()
            let granted = await NotificationSupport.authorizationStatus()
            notificationsGranted = granted
            if !granted {
                NotificationSupport.openNotificationSettings()
            }
        }
    }

    private func cleanCache() {
        guard !jobCenter.summary.isActive else { return }
        _ = CacheManager.shared.clearTemporaryFiles()
        cacheUsageText = CacheManager.shared.usageString()
        JobCenter.shared.showBanner("已清理缓存")
    }

    private func shareLog() {
        do {
            let url = try LogExporter.writeSanitizedCopy()
            shareItem = ShareFileItem(url: url)
        } catch {
            JobCenter.shared.showBanner("日志分享失败：\(error.localizedDescription)")
        }
    }

    private func exportLog() {
        do {
            let url = try LogExporter.writeFullExportCopy()
            exportItem = ExportFileItem(url: url)
        } catch {
            JobCenter.shared.showBanner("日志导出失败：\(error.localizedDescription)")
        }
    }
}

func settingsColorScheme(_ mode: AppThemeMode) -> ColorScheme? {
    switch mode {
    case .system: return nil
    case .light: return .light
    case .dark: return .dark
    }
}

struct SettingsExternalLinkRow: View {
    let title: String
    let url: URL
    let openURL: OpenURLAction

    var body: some View {
        Button {
            openURL(url)
        } label: {
            SettingsNavRowLabel(title: title, showsChevron: false, value: nil, showsExternalIcon: true)
        }
        .buttonStyle(.plain)
        .frame(minHeight: DesignTokens.rowMinHeight - 10)
    }
}

struct SettingsExternalLinks {
    static let releasesURL = URL(string: "https://github.com/QuinnTangO/QingTang-ALH-iOS/releases")!
    static let issuesURL = URL(string: "https://github.com/QuinnTangO/QingTang-ALH-iOS/issues")!

    /// Only allow http/https links to GitHub or the configured gh-proxy mirror host.
    static func allowedUpdateURL(_ string: String) -> URL? {
        guard let comps = URLComponents(string: string),
              let scheme = comps.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = comps.host?.lowercased() else { return nil }
        let allowed = host == "github.com"
            || host == "www.github.com"
            || host == "gh-proxy.com"
            || host == "www.gh-proxy.com"
            || host == "objects.githubusercontent.com"
            || host.hasSuffix(".githubusercontent.com")
        guard allowed, comps.user == nil, comps.password == nil else { return nil }
        return comps.url
    }
}
