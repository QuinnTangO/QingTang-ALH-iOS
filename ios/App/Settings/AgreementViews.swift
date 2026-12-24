// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore
import ALHSystem

struct AgreementSection: Identifiable {
    let id: Int
    let head: String
    let body: String
    let important: Bool
}

/// 10-section text ported from upstream `DisclaimerPage.cs` (`Sections`, lines 22–33),
/// with fork-specific network, background, package and support-channel adaptations.
enum AgreementTextData {
    static let sections: [AgreementSection] = [
        AgreementSection(
            id: 1,
            head: "一、请先备份原件",
            body: "请先备份重要文件，预留存储空间，长视频建议先试一小段。应用会另存结果。确认画面、声音和时长正常后，再决定是否删除原件。\n\n软件缺陷、设备兼容性问题、存储不足或系统结束后台任务，都可能导致处理失败、文件损坏或数据丢失。任务中断后，未保存的进度可能无法恢复。",
            important: true
        ),
        AgreementSection(
            id: 2,
            head: "二、设备负荷与后台运行",
            body: "超分和补帧会持续使用处理器、内存和存储空间，可能增加耗电和发热，引起卡顿或降频。「全速」会关闭应用自身的温控调速，系统仍可限制性能。设备异常发热或出现温度警告时，请停止处理并按系统提示操作。\n\n后台运行和通知权限可按需开启。即使已开启，系统仍可能中断任务。在 iOS 上，素材在本机处理，处理中应用会申请短时后台执行时间，并通过通知栏 / 锁屏通知显示进度（可点「停止」）。iOS 系统可能限制长时间锁屏后台全速运行，建议开启「处理时保持亮屏」（默认开启）。",
            important: false
        ),
        AgreementSection(
            id: 3,
            head: "三、处理结果的局限",
            body: "超分和修复可能生成原片中不存在的细节。补帧、去重和转码可能产生重影、漏帧、色差、压缩损失或音画偏差。请保留原件，不要仅凭处理结果判断真实细节或作出重要决定。",
            important: false
        ),
        AgreementSection(
            id: 4,
            head: "四、素材与他人权益",
            body: "请仅处理有权使用的图片、视频和音频，尊重著作权、肖像权及个人隐私。不得利用本软件伪造证据、冒充他人或传播违法内容。",
            important: false
        ),
        AgreementSection(
            id: 5,
            head: "五、导出免责声明",
            body: "导出不代表获得素材授权。发布或商用前，请确认已取得所需许可。",
            important: false
        ),
        AgreementSection(
            id: 6,
            head: "六、本地处理与日志隐私",
            body: "你选择的素材在设备上处理，处理过程不向开发者上传素材。临时文件可在任务结束后通过「清理缓存」清理。保存到相册的成品可能被设备上的同步服务备份。\n\n诊断日志在本机记录处理参数、系统环境、耗时和错误类型，自动过滤可识别的文件名、路径和敏感字段。日志过大时会移除较早的记录。关闭「显示运行日志」只隐藏界面显示。仅在你主动分享或导出时，才会将处理后的副本交给你选择的应用或存储位置。",
            important: false
        ),
        AgreementSection(
            id: 7,
            head: "七、联网与第三方服务",
            body: "本地处理完全离线、无需联网，处理过程不上传素材；超分推理本身不访问网络。RIFE、ALH Frame 与超分模型均随应用包离线运行，不在运行时下载模型。\n\n仅在你启用自动检查或手动点击「检查更新」时，应用才会联网查询版本：启用自动检查后，应用在启动时和前台使用期间每两小时检查一次版本。检查更新会访问 GitHub（api.github.com/repos/QuinnTangO/QingTang-ALH-iOS 等），对方可接收 IP 地址等网络请求信息；可在设置中开启「不再提示更新」关闭自动检查。\n\n更新安装包格式为 .ipa，下载由浏览器完成。选择镜像下载会访问第三方镜像站 gh-proxy.com，请对照发布页 https://github.com/QuinnTangO/QingTang-ALH-iOS/releases 核对安装包。分享文件或日志时，你选择的接收方或存储服务按各自的条款处理信息。",
            important: false
        ),
        AgreementSection(
            id: 8,
            head: "八、开源许可与品牌",
            body: "上游 ALH-Pro-Mobile 采用 GNU GPL 第 3 版（GPL-3.0）。本派生版本在履行 GPL-3.0 义务的同时，青棠新写部分另适用 ANTI-CLAUDE-LICENSE.md（混合许可，非 OSI 认可开源）。分发修改版时，请按相应许可证保留声明并履行源码提供义务；仅在本地修改和使用，无需向公众发布源码。\n\n开源许可不授予冒用上游作者、维护者或应用官方名称与图标的权利。本应用包名为 com.qingtang.alh，是基于开源项目的第三方非官方派生版本，不收取费用，也不设任何付费项目或打赏渠道。\n\nALH Frame 部分基于 AlLHHH 的 ALH-Frame（Apache-2.0，Based on ALH Frame by AlLHHH — https://github.com/AlLHHH/ALH-Frame）。第三方组件与模型各自适用相应许可，许可原文及第三方声明可在「设置 → 开源许可」中查看，或访问 https://github.com/QuinnTangO/QingTang-ALH-iOS 与上游仓库 https://github.com/AlLHHH/ALH-Pro-Mobile。",
            important: false
        ),
        AgreementSection(
            id: 9,
            head: "九、责任限制与用户权利",
            body: "本软件按现状提供，无法保证在所有设备上持续运行、处理成功或满足特定用途。因使用或无法使用本软件发生损失时，责任依适用法律确定。开发者仅在法律允许的范围内限制责任。\n\n本声明不排除或限制依法不得免除或限制的责任，包括造成人身损害，或因故意、重大过失造成财产损失的责任。你依法享有的权利不受影响。",
            important: true
        ),
        AgreementSection(
            id: 10,
            head: "十、查阅、更新与反馈",
            body: "可在「设置」中重新查阅本协议。重要条款变更后，应用会再次提示你阅读并确认。如有疑问、问题反馈或需要解释，请通过本仓库 GitHub Issues 提交：https://github.com/QuinnTangO/QingTang-ALH-iOS/issues",
            important: false
        )
    ]
}

/// Shared 10-section body used by both the read-only page and the first-run gate.
struct AgreementContent: View {
    init() {}

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(AgreementTextData.sections) { section in
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.head)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(section.body)
                        .font(.system(size: 15, weight: section.important ? .semibold : .regular))
                        .lineSpacing(4)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(section.important ? 14 : 0)
                        .background {
                            if section.important {
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(Color(.tertiarySystemFill))
                            }
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Read-only agreement page for Settings (`使用协议与免责声明`).
struct AgreementTextView: View {
    init() {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("青棠 ALH")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)

                Text("使用协议与免责声明")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity, alignment: .center)

                AgreementContent()
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("使用协议")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// First-run agreement gate. Never terminates the process directly: declining locks the
/// screen and asks the user to close the app with the iOS system gesture.
struct DisclaimerGateView: View {
    private let settings = SettingsStore.shared
    @StateObject private var settingsObserver = SettingsObserver()
    @Environment(\.dismiss) private var dismiss

    @State private var declined = false
    @State private var accepted = false

    init() {}

    private var autoCheckBinding: Binding<Bool> {
        Binding(
            get: { !settings.muteUpdates },
            set: { newValue in
                settings.muteUpdates = !newValue
                settingsObserver.objectWillChange.send()
            }
        )
    }

    var body: some View {
        Group {
            if accepted || !settings.needsDisclaimer {
                Color.clear
            } else if declined {
                declinedView
            } else {
                agreementGate
            }
        }
        .preferredColorScheme(settingsColorScheme(settings.themeMode))
        .onChange(of: settings.needsDisclaimer) { _, needed in
            if !needed {
                dismiss()
            }
        }
    }

    private var agreementGate: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(AppIdentity.appName)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 8)

                    Text("使用协议与免责声明")
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity, alignment: .center)

                    AgreementContent()
                }
                .padding(20)
            }

            VStack(spacing: 10) {
                Toggle("启动时自动检查更新", isOn: autoCheckBinding)
                    .font(.system(size: 15, weight: .medium))

                Text("启动时和前台使用期间每两小时向 GitHub 查询版本。处理时不自动弹窗，可在设置中关闭。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    acceptAgreement()
                } label: {
                    Text("我已阅读并同意")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: DesignTokens.primaryButtonHeight - 4)
                }
                .buttonStyle(.borderedProminent)

                Button("不同意，退出", role: .destructive) {
                    declined = true
                }
                .font(.subheadline)
                .padding(.bottom, 4)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .background(Color(.systemBackground).shadow(color: .black.opacity(0.06), radius: 8, y: -2))
        }
        .background(Color(.systemGroupedBackground))
    }

    private var declinedView: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("你未同意使用协议，应用功能已锁定。请通过系统上滑手势关闭应用。")
                .font(.body)
                .multilineTextAlignment(.center)
            Button("重新阅读协议") {
                declined = false
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    private func acceptAgreement() {
        let autoCheck = !settings.muteUpdates
        settings.muteUpdates = !autoCheck
        settings.markDisclaimerAccepted()
        accepted = true
        if autoCheck {
            UpdateService.shared.startIfNeeded()
        }
        settingsObserver.objectWillChange.send()
        dismiss()
    }
}
