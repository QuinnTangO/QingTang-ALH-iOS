// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore

struct SettingsThemeStyleView: View {
    private let settings = SettingsStore.shared
    @StateObject private var settingsObserver = SettingsObserver()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {}

    var body: some View {
        ScrollView {
            VStack(spacing: DesignTokens.cardSpacing) {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("主题")
                            .font(.system(size: DesignTokens.labelSize))
                        Picker("主题", selection: binding(\.themeMode)) {
                            Text("跟随系统").tag(AppThemeMode.system)
                            Text("浅色").tag(AppThemeMode.light)
                            Text("深色").tag(AppThemeMode.dark)
                        }
                        .pickerStyle(.segmented)
                    }
                }

                SettingsCard {
                    Text("动效与手势")
                        .font(.system(size: DesignTokens.cardTitleSize, weight: .bold))

                    Toggle("界面动画", isOn: binding(\.animations))
                        .font(.system(size: DesignTokens.labelSize))
                    Text("控制页面切换、卡片展开与弹窗过渡动画。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Divider()

                    Toggle("液态玻璃", isOn: binding(\.liquidGlass))
                        .font(.system(size: DesignTokens.labelSize))
                    Text("关闭后可减少底部导航与弹窗的折射动效开销。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Divider()

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("丝滑回弹", isOn: binding(\.sliderBounce))
                            .font(.system(size: DesignTokens.labelSize))
                            .disabled(reduceMotion)
                        if reduceMotion {
                            Text("系统已开启「减弱动态效果」，回弹暂时停用。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Divider()

                    Toggle("左右滑动切换页面", isOn: binding(\.swipePages))
                        .font(.system(size: DesignTokens.labelSize))
                }

                SettingsCard {
                    Toggle("显示运行日志", isOn: binding(\.showLogPanel))
                        .font(.system(size: DesignTokens.labelSize))
                    Text("关闭只隐藏处理卡片下方的实时日志，不影响本机日志记录。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                SettingsCard {
                    Toggle("处理时削弱界面动效", isOn: binding(\.reduceMotionWhileProcessing))
                        .font(.system(size: DesignTokens.labelSize))
                    Text("任务运行期间自动减少非必要动画与折射效果，降低界面功耗。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, DesignTokens.pagePadding)
            .padding(.top, 4)
            .padding(.bottom, 32)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("主题和样式")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(settingsColorScheme(settings.themeMode))
    }

    private func binding<T>(_ keyPath: ReferenceWritableKeyPath<SettingsStore, T>) -> Binding<T> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { newValue in
                settings[keyPath: keyPath] = newValue
                settingsObserver.objectWillChange.send()
            }
        )
    }
}

/// iOS 后台运行说明（替代上游 Android 电池白名单/最近任务锁定说明）。
struct iOSBackgroundGuideView: View {
    @Environment(\.dismiss) private var dismiss
    private let settings = SettingsStore.shared

    init() {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("iOS 后台处理说明")
                    .font(.title3.bold())

                guideBlock(
                    title: "1. 本机处理与短时后台执行",
                    body: "图片放大、超分与补帧全部在本机离线完成。切到后台或锁屏时，应用会向 iOS 申请短时后台执行时间来完成当前计算，并通过通知栏 / 锁屏通知显示进度（通知内可点「停止」）。"
                )
                guideBlock(
                    title: "2. 长任务建议保持亮屏",
                    body: "iOS 系统可能限制长时间锁屏或后台的全速运行。建议保持「处理时保持亮屏」开启（默认开启），让屏幕在处理期间保持点亮，减少任务被系统中断的概率。"
                )
                guideBlock(
                    title: "3. 通知权限与性能模式",
                    body: "开启通知权限后可在通知栏查看进度与停止任务；「性能模式」中的均衡与保守档位会在系统发热时自动调节节奏。若任务异常中断，可在「设置 → 存储与日志 → 查看日志」中查看原因。"
                )

                Text("保持亮屏当前状态：\(settings.keepScreenOn ? "已开启" : "已关闭")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Button {
                    settings.lockConfirmed = true
                    dismiss()
                } label: {
                    Text("知道了")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: DesignTokens.primaryButtonHeight - 4)
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 8)
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("后台运行指南")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(settingsColorScheme(settings.themeMode))
    }

    private func guideBlock(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            Text(body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}
