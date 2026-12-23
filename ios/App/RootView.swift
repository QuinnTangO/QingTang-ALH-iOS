// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore

enum AppTab: String, CaseIterable {
    case imageUpscale = "图片放大"
    case frameInterpolation = "视频补帧"
    case videoUpscale = "视频超分"
    case settings = "设置"
    var icon: String {
        switch self {
        case .imageUpscale: return "photo"
        case .frameInterpolation: return "film.stack"
        case .videoUpscale: return "video"
        case .settings: return "gearshape"
        }
    }
}

struct RootView: View {
    @State private var tab: AppTab = .imageUpscale
    @State private var showSplash = true

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                brandRow
                Group {
                    switch tab {
                    case .imageUpscale: ImageUpscaleView()
                    case .frameInterpolation: VideoPlaceholderView(title: "视频补帧", note: "RIFE 二期，参数规格见 docs/ui-mapping-spec.md 第 3 节")
                    case .videoUpscale: VideoPlaceholderView(title: "视频超分", note: "逐帧管线 M3，参数规格见 docs/ui-mapping-spec.md 第 4 节")
                    case .settings: SettingsView()
                    }
                }
                .frame(maxWidth: DesignTokens.contentMaxWidth)
                .frame(maxWidth: .infinity)
            }
            bottomBar
                .padding(.horizontal, DesignTokens.bottomBarMarginH)
                .padding(.bottom, DesignTokens.bottomBarMarginBottom)
            if showSplash { splash }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(570))
            withAnimation { showSplash = false }
        }
    }

    private var brandRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 22))
            Text(AppIdentity.placeholderAppName)
                .font(.system(size: DesignTokens.brandTitleSize, weight: .bold))
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.icon).font(.system(size: DesignTokens.dockIconSize))
                        Text(item.rawValue).font(.system(size: DesignTokens.tabLabelSize))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(tab == item ? DesignTokens.accentSoft : Color.clear,
                                in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .frame(height: DesignTokens.bottomBarHeight)
        .frame(maxWidth: DesignTokens.bottomBarMaxWidth)
        .background(.ultraThinMaterial, in: Capsule())
        .shadow(radius: 8, y: 2)
    }

    private var splash: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 76))
                Text("\(AppIdentity.maintainerName) · \(AppIdentity.githubHandle)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .transition(.opacity)
    }
}
