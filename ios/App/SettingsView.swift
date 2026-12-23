// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore

struct SettingsView: View {
    @AppStorage("theme") private var theme = "system"
    @AppStorage("keepScreenOn") private var keepScreenOn = false
    @AppStorage("showLog") private var showLog = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DesignTokens.cardSpacing) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("处理设置").font(.system(size: DesignTokens.cardTitleSize, weight: .bold))
                        HStack {
                            Text("主题").font(.system(size: DesignTokens.labelSize))
                            Spacer()
                            Picker("主题", selection: $theme) {
                                Text("跟随系统").tag("system")
                                Text("浅色").tag("light")
                                Text("深色").tag("dark")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 220)
                        }
                        Toggle("处理时保持亮屏", isOn: $keepScreenOn)
                            .font(.system(size: DesignTokens.labelSize))
                        Toggle("显示运行日志", isOn: $showLog)
                            .font(.system(size: DesignTokens.labelSize))
                    }
                    .cardStyle()

                    VStack(alignment: .leading, spacing: 12) {
                        Text("关于").font(.system(size: DesignTokens.cardTitleSize, weight: .bold))
                        Link(destination: AppIdentity.githubURL) {
                            HStack {
                                Text("iOS 版维护：\(AppIdentity.maintainerName)")
                                Spacer()
                                Text(AppIdentity.githubHandle).foregroundStyle(.secondary)
                            }
                        }
                        Link(destination: AppIdentity.upstreamURL) {
                            HStack {
                                Text("原项目 \(AppIdentity.upstreamName)（\(AppIdentity.upstreamAuthor)）")
                                Spacer()
                                Text("GPL-3.0").foregroundStyle(.secondary)
                            }
                        }
                        NavigationLink("开源许可") { LicenseView() }
                        Text("本应用为基于开源项目的第三方派生版本，非官方版。青棠新写部分适用 ANTI-CLAUDE-LICENSE.md，混合许可，非 OSI 认可开源。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .cardStyle()

                    VStack(spacing: 4) {
                        Text(AppIdentity.maintainerName).font(.headline)
                        Link(destination: AppIdentity.githubURL) {
                            Label(AppIdentity.githubHandle, systemImage: "link")
                                .font(.subheadline)
                        }
                        Text("原作者 \(AppIdentity.upstreamAuthor) · GPL-3.0 · 占位名待定")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                }
                .padding(.horizontal, DesignTokens.pagePadding)
                .padding(.bottom, 102)
            }
        }
    }
}

struct LicenseView: View {
    var body: some View {
        ScrollView {
            Text("GPL-3.0 全文见仓库根目录 LICENSE；第三方模型与组件许可见 THIRD_PARTY_NOTICES.md；青棠新写部分见 ANTI-CLAUDE-LICENSE.md。打包时将三份文件随包内置并在此页展示全文。")
                .padding()
        }
        .navigationTitle("开源许可")
    }
}
