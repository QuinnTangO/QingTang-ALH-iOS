// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore
import ALHSystem

enum AppTab: String, CaseIterable {
    case imageUpscale = "图片放大"
    case frameInterpolation = "视频补帧"
    case videoUpscale = "视频超分"
    case settings = "设置"

    var icon: String { icon(isSelected: false) }

    func icon(isSelected: Bool) -> String {
        switch self {
        case .imageUpscale: return isSelected ? "photo.fill" : "photo"
        case .frameInterpolation: return isSelected ? "film.fill" : "film"
        case .videoUpscale: return isSelected ? "video.fill" : "video"
        case .settings: return isSelected ? "gearshape.fill" : "gearshape"
        }
    }

    var index: Int {
        switch self {
        case .imageUpscale: return 0
        case .frameInterpolation: return 1
        case .videoUpscale: return 2
        case .settings: return 3
        }
    }
}

struct RootView: View {
    private let settings = SettingsStore.shared
    @StateObject private var settingsObs = SettingsObserver(store: .shared)
    @ObservedObject private var jobCenter: JobCenter
    @ObservedObject private var updateService: UpdateService

    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: AppTab = .imageUpscale
    @State private var showSplash = true
    @State private var didInstallNotificationDelegate = false

    init() {
        _jobCenter = ObservedObject(wrappedValue: JobCenter.shared)
        _updateService = ObservedObject(wrappedValue: UpdateService.shared)
    }

    /// 上游 main.dart:79-80 —— animations=false，或处理中且开启「处理时削弱动效」时减少动效。
    private var reduceMotionNow: Bool {
        !settings.animations || (settings.reduceMotionWhileProcessing && jobCenter.summary.isActive)
    }

    private var preferredScheme: ColorScheme? {
        switch settings.themeMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// 上游深浅背景色（main.dart:797 / 822）：浅色 0xF5F6F8，深色 0x101113。
    private var appBackground: Color {
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0x10 / 255, green: 0x11 / 255, blue: 0x13 / 255, alpha: 1)
            }
            return UIColor(red: 0xF5 / 255, green: 0xF6 / 255, blue: 0xF8 / 255, alpha: 1)
        })
    }

    private var ownerTabIndex: Int? {
        guard let kind = jobCenter.summary.kind else { return nil }
        switch kind {
        case .image: return 0
        case .interpolation: return 1
        case .videoUpscale: return 2
        }
    }

    /// 上游 main.dart:930 —— `running && i < 3 && !processing(i)`：
    /// 仅在运行中、当前为 0/1/2 任务页且非任务归属页时显示（「设置」页不显示）。
    private var showsOtherTaskCard: Bool {
        guard jobCenter.summary.isActive, let owner = ownerTabIndex else { return false }
        return tab.index < 3 && tab.index != owner
    }

    private var toastText: String? {
        if let message = jobCenter.bannerMessage, !message.isEmpty {
            return message
        }
        if !updateService.bannerText.isEmpty {
            return updateService.bannerText
        }
        return nil
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                BrandHeaderView()

                if showsOtherTaskCard, let owner = ownerTabIndex {
                    otherTaskCard(ownerIndex: owner)
                        .padding(.horizontal, DesignTokens.pagePadding)
                        .padding(.top, 7)
                }

                PageSwipeContainer(
                    index: tab.index,
                    count: AppTab.allCases.count,
                    isEnabled: settings.swipePages,
                    animationsEnabled: !reduceMotionNow,
                    onSelect: { selectTab(index: $0) }
                ) {
                    // 各页 ScrollView 内部已含 102pt（bottomReserve）底部留白，底栏以悬浮层覆盖。
                    activePageContent
                        .frame(maxWidth: DesignTokens.contentMaxWidth)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            bottomDockLayer
        }
        .background(appBackground.ignoresSafeArea())
        .preferredColorScheme(preferredScheme)
        .transaction { tx in
            if reduceMotionNow {
                tx.disablesAnimations = true
            }
        }
        // GlobalDialogHost 渲染 0×0 Color.clear，作为非阻塞弹窗宿主放在 background 层。
        .background { GlobalDialogHost() }
        .overlay(alignment: .bottom) {
            if let toastText {
                toastView(toastText)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay {
            if settings.needsDisclaimer {
                DisclaimerGateView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(appBackground.ignoresSafeArea())
                    .contentShape(Rectangle())
                    .zIndex(100)
            }
        }
        .overlay {
            if showSplash {
                splashView
                    .zIndex(200)
                    .transition(.opacity)
            }
        }
        .task {
            installNotificationDelegateIfNeeded()
            if !settings.needsDisclaimer {
                updateService.startIfNeeded()
            }
            try? await Task.sleep(for: .milliseconds(570))
            guard !Task.isCancelled else { return }
            if reduceMotionNow {
                withAnimation(nil) { showSplash = false }
            } else {
                withAnimation(.easeOut(duration: 0.28)) { showSplash = false }
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                updateService.appEnteredForeground()
            case .background:
                updateService.appEnteredBackground()
            default:
                break
            }
        }
        .onChange(of: settings.needsDisclaimer) { _, needed in
            if !needed {
                updateService.startIfNeeded()
            }
        }
        .animation(reduceMotionNow ? nil : .easeOut(duration: 0.22), value: toastText)
    }

    @ViewBuilder
    private var activePageContent: some View {
        switch tab {
        case .imageUpscale:
            ImageUpscaleView()
        case .frameInterpolation:
            VideoInterpView()
        case .videoUpscale:
            VideoUpscaleView()
        case .settings:
            SettingsView()
        }
    }

    private var bottomDockLayer: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            // 上游 main.dart:884-905 —— 底栏上方 28pt 渐隐遮罩，不拦截滚动触摸。
            LinearGradient(
                stops: [
                    .init(color: appBackground.opacity(0), location: 0),
                    .init(color: appBackground.opacity(0.30), location: 0.52),
                    .init(color: appBackground.opacity(0.96), location: 0.92),
                    .init(color: appBackground.opacity(1.0), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 28)
            .allowsHitTesting(false)

            DockView(
                selected: tab.index,
                glass: settings.liquidGlass,
                animationsEnabled: !reduceMotionNow,
                sliderBounce: settings.sliderBounce,
                activeJobIndex: jobCenter.summary.isActive ? ownerTabIndex : nil,
                onSelect: { selectTab(index: $0) }
            )
            .padding(.horizontal, DesignTokens.bottomBarMarginH)
            .padding(.bottom, DesignTokens.bottomBarMarginBottom)
        }
    }

    private func otherTaskCard(ownerIndex: Int) -> some View {
        Button {
            // main.dart:1068-1069 —— 仅在任务仍运行时跳转；若已结束不触发切换。
            guard jobCenter.summary.isActive, ownerTabIndex != nil else { return }
            selectTab(index: ownerIndex)
        } label: {
            HStack(spacing: 11) {
                Image(systemName: jobCenter.summary.isPaused ? "pause.circle" : "clock")
                    .font(.system(size: 22))
                    .foregroundStyle(DesignTokens.accent)
                    .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 3) {
                    // main.dart:1087 —— `${titles[owner]}${paused ? '已暂停' : '处理中'}`
                    Text("\(jobCenter.summary.kind?.rawValue ?? AppTab.allCases[ownerIndex].rawValue)\(jobCenter.summary.isPaused ? "已暂停" : "处理中")")
                        .font(.system(size: DesignTokens.labelSize, weight: .semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)

                    Text("可先选择素材、调整参数，任务结束后再开始")
                        .font(.system(size: DesignTokens.importHintSize))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, DesignTokens.cardPaddingH)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(.secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: DesignTokens.cardRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(DesignTokens.accentSoft, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("轻点返回正在处理的任务页")
    }

    private func toastView(_ text: String) -> some View {
        Text(text)
            .font(.system(size: DesignTokens.labelSize, weight: .medium))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(.regularMaterial, in: Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.14), radius: 16, x: 0, y: 6)
            .padding(.horizontal, 24)
            // 悬浮在底栏上方，不遮挡底栏按钮。
            .padding(.bottom, DesignTokens.bottomBarHeight + DesignTokens.bottomBarMarginBottom + 14)
            .allowsHitTesting(false)
    }

    private var splashView: some View {
        ZStack {
            appBackground
            VStack(spacing: 16) {
                BrandMarkView(size: 64)
                Text(AppIdentity.appName)
                    .font(.system(size: DesignTokens.brandTitleSize, weight: .heavy))
                    .kerning(-0.9)
                    .foregroundStyle(.primary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }

    private func selectTab(index newIndex: Int) {
        guard newIndex >= 0, newIndex < AppTab.allCases.count else { return }
        let next = AppTab.allCases[newIndex]
        guard next != tab else { return }
        if reduceMotionNow {
            withAnimation(nil) { tab = next }
        } else {
            withAnimation(.timingCurve(0.22, 0.68, 0.24, 1, duration: 0.24)) {
                tab = next
            }
        }
    }

    private func installNotificationDelegateIfNeeded() {
        guard !didInstallNotificationDelegate else { return }
        didInstallNotificationDelegate = true
        #if os(iOS)
        NotificationSupport.installDelegate {
            Task { @MainActor in
                JobCenter.shared.cancel()
            }
        }
        #endif
    }
}
