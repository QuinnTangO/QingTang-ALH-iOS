// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore
import ALHVideoPipeline

struct VideoUpscaleView: View {
    @StateObject private var controller = VideoTaskController()
    @StateObject private var settingsObserver = SettingsObserver()
    @StateObject private var approvalBridge = SizeApprovalBridge()
    @ObservedObject private var jobCenter: JobCenter = .shared

    private var settings: SettingsStore { .shared }
    private var summary: JobSummary { jobCenter.summary }
    private var isOwnerRunning: Bool { summary.isActive && summary.kind == .videoUpscale }
    private var otherTaskRunning: Bool { summary.isActive && summary.kind != .videoUpscale }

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

                parameterCard
                    .disabled(isOwnerRunning)

                startButton

                if summary.isActive && summary.kind == .videoUpscale {
                    TaskProgressCardView(
                        summary: summary,
                        expectedKind: .videoUpscale,
                        onStopExtra: { controller.stopBatch(approval: approvalBridge) }
                    )
                }

                if let errorMessage = controller.errorMessage {
                    TaskErrorCardView(
                        message: errorMessage,
                        onRetry: summary.isActive ? nil : {
                            controller.start(settings: settings, jobCenter: jobCenter, mode: .upscale, kind: .videoUpscale, title: "视频超分", approval: approvalBridge)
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

    private var parameterCard: some View {
        VStack(spacing: DesignTokens.cardSpacing) {
            VStack(alignment: .leading, spacing: 16) {
                Text("视频超分")
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))

                TaskSegmentedRow(
                    title: "超分模型",
                    selection: intBinding(\.videoModel),
                    options: ["通用", "动漫"]
                )

                TaskSegmentedRow(
                    title: "放大倍率",
                    selection: intBinding(\.scale2),
                    options: ["2×", "3×", "4×"]
                )

                TaskOptionMenuRow(
                    title: "分块大小",
                    selection: intBinding(\.videoTile),
                    options: [
                        (value: 0, title: "自动"),
                        (value: 1, title: "128 × 128 px"),
                        (value: 2, title: "256 × 256 px"),
                        (value: 3, title: "384 × 384 px"),
                        (value: 4, title: "512 × 512 px")
                    ]
                )
            }
            .cardStyle()

            VStack(alignment: .leading, spacing: 16) {
                TaskSegmentedRow(
                    title: "导出质量",
                    selection: intBinding(\.export2),
                    options: ["低", "中", "高", "极高"]
                )

                TaskToggleRow(title: "保留音频", isOn: boolBinding(\.keepAudio))
            }
            .cardStyle()
        }
    }

    private var startButton: some View {
        VStack(spacing: 8) {
            Button {
                controller.start(settings: settings, jobCenter: jobCenter, mode: .upscale, kind: .videoUpscale, title: "视频超分", approval: approvalBridge)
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

    private func intBinding(_ keyPath: ReferenceWritableKeyPath<SettingsStore, Int>) -> Binding<Int> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { settings[keyPath: keyPath] = $0 }
        )
    }

    private func boolBinding(_ keyPath: ReferenceWritableKeyPath<SettingsStore, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { settings[keyPath: keyPath] = $0 }
        )
    }
}
