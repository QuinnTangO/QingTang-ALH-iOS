// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore
import ALHVideoPipeline

struct VideoInterpView: View {
    @StateObject private var controller = VideoTaskController()
    @StateObject private var settingsObserver = SettingsObserver()
    @StateObject private var approvalBridge = SizeApprovalBridge()
    @ObservedObject private var jobCenter: JobCenter = .shared

    private var settings: SettingsStore { .shared }
    private var summary: JobSummary { jobCenter.summary }
    private var isOwnerRunning: Bool { summary.isActive && summary.kind == .interpolation }
    private var otherTaskRunning: Bool { summary.isActive && summary.kind != .interpolation }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.cardSpacing) {
                if otherTaskRunning {
                    OtherTaskNoticeCard(kind: summary.kind, isPaused: summary.isPaused)
                }

                VideoImportCard(
                    items: controller.items,
                    isImporting: controller.isImporting,
                    isLocked: isOwnerRunning,
                    onPhotosPicked: { selection in await controller.addPhotos(selection) },
                    onFilesPicked: { urls in await controller.addFiles(urls) },
                    onRemove: { controller.remove(id: $0) },
                    onClear: { controller.clear() }
                )

                parameterCards
                    .disabled(isOwnerRunning)

                startButton

                if summary.isActive && summary.kind == .interpolation {
                    TaskProgressCardView(
                        summary: summary,
                        expectedKind: .interpolation,
                        onStopExtra: { controller.stopBatch(approval: approvalBridge) }
                    )
                }

                if let errorMessage = controller.errorMessage {
                    TaskErrorCardView(
                        message: errorMessage,
                        onRetry: summary.isActive ? nil : {
                            controller.start(settings: settings, jobCenter: jobCenter, mode: .interpolation, kind: .interpolation, title: "视频补帧", approval: approvalBridge)
                        },
                        onClose: { controller.errorMessage = nil }
                    )
                }

                if let batch = controller.lastSummary {
                    BatchSummaryCardView(
                        title: "批次结果",
                        message: batch.summaryText,
                        failures: batch.failures,
                        skipped: batch.skippedReasons,
                        onClose: { controller.lastSummary = nil }
                    )
                    if !batch.results.isEmpty {
                        VideoResultsListCard(results: batch.results) { item in
                            Task { await controller.resave(item) }
                        }
                    }
                }

                if settings.showLogPanel {
                    RunLogPanelView()
                }
            }
            .padding(.horizontal, DesignTokens.pagePadding)
            .padding(.bottom, DesignTokens.bottomReserve)
        }
        .background(Color(.systemGroupedBackground))
        .onChange(of: settings.rifeModel) { _, newModel in
            if newModel != 0 && settings.rifeQuality == 2 {
                settings.rifeQuality = 0
            }
        }
        .alert("确认调整分辨率", isPresented: Binding(
            get: { approvalBridge.prompt != nil },
            set: { if !$0 { approvalBridge.finish(false) } }
        )) {
            Button("取消本次", role: .cancel) { approvalBridge.finish(false) }
            Button("继续（调整后尺寸）") { approvalBridge.finish(true) }
        } message: {
            Text(approvalMessage)
        }
        .alert("提示", isPresented: Binding(
            get: { controller.noticeMessage != nil },
            set: { if !$0 { controller.noticeMessage = nil } }
        )) {
            Button("好") { controller.noticeMessage = nil }
        } message: {
            Text(controller.noticeMessage ?? "")
        }
    }

    private var approvalMessage: String {
        let reason = approvalBridge.prompt ?? ""
        return reason.contains("保留原片帧数和时长") ? reason : "\(reason)\n\n保留原片帧数和时长。仅对本次任务生效。"
    }

    private var parameterCards: some View {
        VStack(spacing: DesignTokens.cardSpacing) {
            VStack(alignment: .leading, spacing: 16) {
                Text("视频补帧")
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))

                TaskSegmentedRow(
                    title: "补帧倍率",
                    selection: intBinding(\.scale1),
                    options: ["2×", "3×", "4×"]
                )

                TaskSegmentedRow(
                    title: "补帧算法",
                    selection: intBinding(\.interpEngine),
                    options: ["RIFE", "ALH Frame"]
                )

                if settings.interpEngine == 0 {
                    TaskSegmentedRow(
                        title: "模型",
                        selection: intBinding(\.rifeModel),
                        options: ["均衡", "高质量"]
                    )
                    let qualityLabels = settings.rifeModel == 0 ? ["标准", "快速", "半分辨率光流"] : ["标准", "快速"]
                    TaskSegmentedRow(
                        title: "质量",
                        selection: intBinding(\.rifeQuality),
                        options: qualityLabels,
                        tags: settings.rifeModel == 0 ? [0, 1, 2] : [0, 1],
                        subtitle: settings.rifeModel == 0 ? nil : "RIFE 4.6 支持标准与快速光流质量"
                    )
                } else {
                    TaskSegmentedRow(
                        title: "质量",
                        selection: intBinding(\.alhTier),
                        options: ["Lite", "标准", "Pro"]
                    )
                }

                TaskToggleRow(
                    title: "转场判定",
                    isOn: boolBinding(\.sceneCutEnabled),
                    subtitle: "镜头切换处不做插帧，避免转场画面叠影"
                )
                if settings.sceneCutEnabled {
                    TaskSliderRow(
                        title: "转场阈值",
                        value: intDoubleBinding(\.sceneCut),
                        range: 0...100,
                        step: 1,
                        decimals: 0
                    )
                }
            }
            .cardStyle()

            dedupCard

            VStack(alignment: .leading, spacing: 12) {
                TaskSegmentedRow(
                    title: "导出质量",
                    selection: intBinding(\.export1),
                    options: ["低", "中", "高", "极高"]
                )
                Text("补帧默认保留原片声音")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .cardStyle()
        }
    }

    private var dedupCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: boolBinding(\.dedupEnabled)) {
                Text("去重复帧")
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))
            }
            .toggleStyle(.switch)

            if settings.dedupEnabled {
                Divider()

                TaskOptionMenuRow(
                    title: "检测模式",
                    selection: intBinding(\.dedupMode),
                    options: enumOptions(["智能检测", "动漫模式", "手动模式"])
                )

                if settings.dedupMode == 0 {
                    TaskSegmentedRow(
                        title: "检测策略",
                        selection: intBinding(\.dedupSmart),
                        options: ["均衡", "激进", "保守"]
                    )
                }

                if settings.dedupMode == 1 {
                    TaskOptionMenuRow(
                        title: "动漫节奏",
                        selection: intBinding(\.dedupAnime),
                        options: enumOptions([
                            "去除一拍二",
                            "去除一拍三",
                            "去除一拍二与一拍三",
                            "半拍二",
                            "去除一拍四"
                        ])
                    )
                }

                if settings.dedupMode == 2 {
                    TaskOptionMenuRow(
                        title: "算法",
                        selection: intBinding(\.dedupAlgo),
                        options: enumOptions([
                            "内容帧率采样",
                            "帧差 + SSIM",
                            "重复帧检测",
                            "画面变化阈值"
                        ])
                    )

                    switch settings.dedupAlgo {
                    case 0:
                        TaskSliderRow(
                            title: "内容帧率",
                            value: binding(\.dedupContentFps),
                            range: 1...120,
                            step: 0.1,
                            decimals: 1
                        )
                    case 1:
                        TaskSliderRow(
                            title: "帧差阈值",
                            value: binding(\.dedupSad),
                            range: 0.5...10,
                            step: 0.1,
                            decimals: 1
                        )
                        TaskSliderRow(
                            title: "相似度",
                            value: binding(\.dedupSsim),
                            range: 0.9...0.999,
                            step: 0.001,
                            decimals: 3
                        )
                        TaskToggleRow(title: "微动防线", isOn: boolBinding(\.dedupProtectScenes))
                    case 2:
                        TaskSliderRow(
                            title: "变化判线",
                            value: intDoubleBinding(\.dedupHi),
                            range: 4...24,
                            step: 1,
                            decimals: 0
                        )
                        TaskSliderRow(
                            title: "相似判线",
                            value: intDoubleBinding(\.dedupLo),
                            range: 2...10,
                            step: 1,
                            decimals: 0
                        )
                        TaskSliderRow(
                            title: "重复比例",
                            value: binding(\.dedupFrac),
                            range: 0.1...0.6,
                            step: 0.01,
                            decimals: 2
                        )
                    default:
                        TaskSliderRow(
                            title: "变化阈值",
                            value: binding(\.dedupSceneThr),
                            range: 0.001...0.5,
                            step: 0.001,
                            decimals: 3
                        )
                    }
                }

                if settings.dedupMode == 1 || (settings.dedupMode == 2 && settings.dedupAlgo == 0) {
                    TaskToggleRow(title: "相位自动对齐", isOn: boolBinding(\.dedupPhaseAlign))
                }
            }
        }
        .cardStyle()
    }

    private var startButton: some View {
        VStack(spacing: 8) {
            Button {
                controller.start(settings: settings, jobCenter: jobCenter, mode: .interpolation, kind: .interpolation, title: "视频补帧", approval: approvalBridge)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                    Text("开始处理")
                        .fontWeight(.semibold)
                }
                .font(.system(size: 17))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: DesignTokens.primaryButtonHeight)
                .background(
                    (controller.items.isEmpty || summary.isActive) ? Color.gray.opacity(0.45) : DesignTokens.accent,
                    in: RoundedRectangle(cornerRadius: DesignTokens.buttonRadius)
                )
            }
            .buttonStyle(.plain)
            .disabled(controller.items.isEmpty || summary.isActive)

            if otherTaskRunning {
                Text("另一项任务正在处理，完成后可开始")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if !controller.items.isEmpty {
                Text("已选 \(controller.items.count) 个视频，将按顺序批量处理")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func binding(_ keyPath: ReferenceWritableKeyPath<SettingsStore, Double>) -> Binding<Double> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { settings[keyPath: keyPath] = $0 }
        )
    }

    private func intBinding(_ keyPath: ReferenceWritableKeyPath<SettingsStore, Int>) -> Binding<Int> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { settings[keyPath: keyPath] = $0 }
        )
    }

    private func intDoubleBinding(_ keyPath: ReferenceWritableKeyPath<SettingsStore, Int>) -> Binding<Double> {
        Binding(
            get: { Double(settings[keyPath: keyPath]) },
            set: { settings[keyPath: keyPath] = Int($0.rounded()) }
        )
    }

    private func boolBinding(_ keyPath: ReferenceWritableKeyPath<SettingsStore, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { settings[keyPath: keyPath] = $0 }
        )
    }

    private func enumOptions(_ titles: [String]) -> [(value: Int, title: String)] {
        titles.enumerated().map { (value: $0.offset, title: $0.element) }
    }
}
