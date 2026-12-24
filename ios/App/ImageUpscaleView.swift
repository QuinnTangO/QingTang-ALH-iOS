// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore
import ALHSuperRes

struct ImageUpscaleView: View {
    @StateObject private var controller = ImageTaskController()
    @StateObject private var settingsObserver = SettingsObserver()
    @ObservedObject private var jobCenter: JobCenter = .shared

    @State private var showModelSheet = false
    @State private var enhanceExpanded = true
    @State private var selectedResultID: UUID?

    private var settings: SettingsStore { .shared }
    private var summary: JobSummary { jobCenter.summary }
    private var isOwnerRunning: Bool { summary.isActive && summary.kind == .image }
    private var otherTaskRunning: Bool { summary.isActive && summary.kind != .image }

    private var selectedModel: SRModelInfo {
        let models = SRModelCatalog.all
        let index = min(max(0, settings.upscaleModel), max(0, models.count - 1))
        return models.isEmpty ? SRModelInfo(index: 0, key: "", label: "通用", menuName: "通用", detail: "realesr-general-x4v3", nativeScale: 4) : models[index]
    }

    private var selectedResult: ImageResultItem? {
        if let selectedResultID, let match = controller.results.first(where: { $0.id == selectedResultID }) {
            return match
        }
        return controller.results.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.cardSpacing) {
                if otherTaskRunning {
                    OtherTaskNoticeCard(kind: summary.kind, isPaused: summary.isPaused)
                }

                ImageImportCard(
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

                if summary.isActive && summary.kind == .image {
                    TaskProgressCardView(
                        summary: summary,
                        expectedKind: .image,
                        itemLabel: controller.currentItemLabel,
                        onStopExtra: { controller.stopBatch() }
                    )
                }

                if let errorMessage = controller.errorMessage {
                    TaskErrorCardView(
                        message: errorMessage,
                        onRetry: summary.isActive ? nil : { controller.start(settings: settings, jobCenter: jobCenter) },
                        onClose: { controller.errorMessage = nil }
                    )
                }

                if let message = controller.batchSummary {
                    BatchSummaryCardView(
                        title: "处理结果",
                        message: message,
                        failures: controller.batchFailures,
                        onClose: { controller.batchSummary = nil }
                    )
                } else if !controller.batchFailures.isEmpty {
                    BatchSummaryCardView(
                        title: "失败明细",
                        message: "以下图片处理失败：",
                        failures: controller.batchFailures,
                        onClose: { controller.batchFailures = [] }
                    )
                }

                if let result = selectedResult {
                    resultCard(result)
                }

                if settings.showLogPanel {
                    RunLogPanelView()
                }
            }
            .padding(.horizontal, DesignTokens.pagePadding)
            .padding(.bottom, DesignTokens.bottomReserve)
        }
        .background(Color(.systemGroupedBackground))
        .sheet(isPresented: $showModelSheet) {
            modelPickerSheet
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

    private var parameterCard: some View {
        VStack(spacing: DesignTokens.cardSpacing) {
            VStack(alignment: .leading, spacing: 16) {
                Text("图片放大")
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))

                TaskSegmentedRow(
                    title: "放大倍率",
                    selection: Binding(
                        get: { settings.scale0 },
                        set: { settings.scale0 = $0 }
                    ),
                    options: ["2×", "3×", "4×"]
                )

                Button {
                    showModelSheet = true
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("超分模型")
                                .font(.system(size: DesignTokens.labelSize))
                                .foregroundStyle(.primary)
                            Text(selectedModel.menuName)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(DesignTokens.accent)
                            Text(selectedModel.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: DesignTokens.rowMinHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                TaskOptionMenuRow(
                    title: "模糊图智能修复",
                    selection: Binding(
                        get: { settings.blurRepairMode },
                        set: { settings.blurRepairMode = $0 }
                    ),
                    options: SRModelCatalog.blurMenuOptions(),
                    subtitle: "自动检测图片清晰度并修复；固定缩放按选定比例预缩后再超分"
                )
            }
            .cardStyle()

            DisclosureGroup(isExpanded: $enhanceExpanded) {
                VStack(spacing: 14) {
                    TaskSegmentedRow(
                        title: "降噪",
                        selection: Binding(
                            get: { settings.denoise },
                            set: { settings.denoise = $0 }
                        ),
                        options: ["关闭", "轻度", "中度", "强度"]
                    )
                    .padding(.top, 6)

                    TaskSliderRow(
                        title: "清晰度",
                        value: intSlider(\.clarity),
                        range: 0...100,
                        step: 1,
                        decimals: 0,
                        onReset: { settings.clarity = 0 }
                    )
                    TaskSliderRow(
                        title: "锐化",
                        value: intSlider(\.sharpen),
                        range: 0...100,
                        step: 1,
                        decimals: 0,
                        onReset: { settings.sharpen = 0 }
                    )
                    TaskSliderRow(
                        title: "反锐化遮罩",
                        value: intSlider(\.unsharp),
                        range: 0...100,
                        step: 1,
                        decimals: 0,
                        onReset: { settings.unsharp = 0 }
                    )
                    TaskSliderRow(
                        title: "去雾",
                        value: intSlider(\.dehaze),
                        range: 0...100,
                        step: 1,
                        decimals: 0,
                        onReset: { settings.dehaze = 0 }
                    )
                    TaskSliderRow(
                        title: "细节",
                        value: intSlider(\.detail),
                        range: 0...100,
                        step: 1,
                        decimals: 0,
                        onReset: { settings.detail = 0 }
                    )
                    TaskSliderRow(
                        title: "去模糊",
                        value: intSlider(\.deblur),
                        range: 0...100,
                        step: 1,
                        decimals: 0,
                        onReset: { settings.deblur = 0 }
                    )
                }
                .padding(.top, 12)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(DesignTokens.accent)
                    Text("画面增强")
                        .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))
                }
            }
            .cardStyle()

            VStack(alignment: .leading, spacing: 14) {
                TaskSegmentedRow(
                    title: "输出格式",
                    selection: Binding(
                        get: { settings.jpeg },
                        set: { settings.jpeg = $0 }
                    ),
                    options: ["PNG", "JPG"]
                )
            }
            .cardStyle()
        }
    }

    private var startButton: some View {
        VStack(spacing: 8) {
            Button {
                controller.start(settings: settings, jobCenter: jobCenter)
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
                Text("已选 \(controller.items.count) 张图片，将按顺序批量处理")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func resultCard(_ result: ImageResultItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("结果对比")
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))
                Spacer()
                if controller.results.count > 1 {
                    Menu {
                        ForEach(Array(controller.results.enumerated()), id: \.element.id) { index, item in
                            Button("第 \(index + 1) 张 · \(item.fileName)") {
                                selectedResultID = item.id
                            }
                        }
                    } label: {
                        Text("共 \(controller.results.count) 张")
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(DesignTokens.accentSoft, in: Capsule())
                    }
                }
            }

            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 8) {
                    Text("原图")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    previewBox(result.sourcePreview, placeholder: "photo")
                    Text(result.fileName)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 8) {
                    Text("超分后")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(DesignTokens.accent)
                    previewBox(result.displayImage, placeholder: "sparkles.rectangle.stack")
                    Text("\(result.outputWidth)×\(result.outputHeight) · \(TaskFormat.byteSize(result.byteSize))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await controller.saveResult(result) }
                } label: {
                    Text("保存到相册")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    Task { await controller.saveAllResults() }
                } label: {
                    Text(controller.hasUnsavedResults ? "全部保存到相册（重试）" : "全部保存到相册")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .disabled(isOwnerRunning)
        }
        .cardStyle()
    }

    private func previewBox(_ image: UIImage?, placeholder: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(.tertiarySystemBackground))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                Image(systemName: placeholder)
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 180)
        .clipped()
    }

    private var modelPickerSheet: some View {
        NavigationStack {
            List(SRModelCatalog.all, id: \.index) { model in
                Button {
                    settings.upscaleModel = model.index
                    showModelSheet = false
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(model.menuName)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.primary)
                            Text(model.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        if settings.upscaleModel == model.index {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(DesignTokens.accent)
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("超分模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showModelSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func intSlider(_ keyPath: ReferenceWritableKeyPath<SettingsStore, Int>) -> Binding<Double> {
        Binding(
            get: { Double(settings[keyPath: keyPath]) },
            set: { settings[keyPath: keyPath] = Int($0.rounded()) }
        )
    }
}

extension View {
    func cardStyle() -> some View {
        self
            .padding(.horizontal, DesignTokens.cardPaddingH)
            .padding(.vertical, DesignTokens.cardPaddingV)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: DesignTokens.cardRadius))
    }
}
