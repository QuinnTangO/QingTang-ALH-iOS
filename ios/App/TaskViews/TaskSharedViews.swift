// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import Combine
import PhotosUI
import UniformTypeIdentifiers
import ALHCore
import ALHVideoIO
import ALHVideoPipeline

enum TaskFormat {
    static func byteSize(_ bytes: Int) -> String {
        let value = Double(bytes)
        if value >= 1024 * 1024 * 1024 {
            return String(format: "%.2f GB", value / (1024 * 1024 * 1024))
        }
        if value >= 1024 * 1024 {
            return String(format: "%.1f MB", value / (1024 * 1024))
        }
        if value >= 1024 {
            return String(format: "%.0f KB", value / 1024)
        }
        return "\(bytes) B"
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}

struct TaskSegmentedRow: View {
    let title: String
    @Binding var selection: Int
    let options: [String]
    var tags: [Int]? = nil
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: DesignTokens.labelSize))
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Picker(title, selection: $selection) {
                ForEach(Array(options.enumerated()), id: \.offset) { index, label in
                    Text(label).tag(tags?[safe: index] ?? index)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .frame(minHeight: DesignTokens.rowMinHeight, alignment: .leading)
    }
}

struct TaskOptionMenuRow: View {
    let title: String
    @Binding var selection: Int
    let options: [(value: Int, title: String)]
    var subtitle: String? = nil

    private var currentTitle: String {
        options.first(where: { $0.value == selection })?.title ?? options.first?.title ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: DesignTokens.labelSize))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Menu {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                        Button {
                            selection = option.value
                        } label: {
                            if option.value == selection {
                                Label(option.title, systemImage: "checkmark")
                            } else {
                                Text(option.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(currentTitle)
                            .font(.system(size: DesignTokens.labelSize))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: DesignTokens.rowMinHeight, alignment: .leading)
    }
}

struct TaskSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let decimals: Int
    var onReset: (() -> Void)? = nil

    private var valueText: String {
        String(format: "%.\(decimals)f", value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: DesignTokens.labelSize))
                Spacer(minLength: 6)
                Text(valueText)
                    .font(.system(size: 14, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let onReset {
                    Button("重置", action: onReset)
                        .font(.footnote)
                        .buttonStyle(.borderless)
                        .padding(.horizontal, 4)
                }
            }
            Slider(value: $value, in: range, step: step)
                .frame(minHeight: 28)
        }
        .padding(.vertical, 2)
    }
}

struct TaskToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $isOn) {
                Text(title)
                    .font(.system(size: DesignTokens.labelSize))
            }
            .toggleStyle(.switch)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 8)
            }
        }
        .frame(minHeight: DesignTokens.rowMinHeight, alignment: .leading)
    }
}

struct ImageImportCard: View {
    let items: [ImportedImageItem]
    let isImporting: Bool
    var isLocked: Bool = false
    let onPhotosPicked: ([PhotosPickerItem]) async -> Void
    let onFilesPicked: ([URL]) async -> Void
    let onRemove: (UUID) -> Void
    let onClear: () -> Void

    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var showClearConfirm = false

    var body: some View {
        Group {
            if items.isEmpty {
                emptyState
            } else {
                populatedCard
            }
        }
        .onChange(of: photoSelection) { _, selection in
            guard !selection.isEmpty else { return }
            let snapshot = selection
            photoSelection = []
            Task { await onPhotosPicked(snapshot) }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await onFilesPicked(urls) }
            }
        }
        .alert("清空已选图片？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { onClear() }
        } message: {
            Text("确定要移除全部已选图片吗？不会删除原图文件。")
        }
        .disabled(isLocked)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            PhotosPicker(selection: $photoSelection, maxSelectionCount: nil, matching: .images) {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(DesignTokens.accentSoft)
                            .frame(width: DesignTokens.importIconCircle, height: DesignTokens.importIconCircle)
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: DesignTokens.importIconSize))
                            .foregroundStyle(DesignTokens.accent)
                    }
                    Text(isImporting ? "正在读取素材…" : "选择图片")
                        .font(.system(size: 17, weight: .semibold))
                    Text("支持单选或批量选择，也可从文件导入原图")
                        .font(.system(size: DesignTokens.importHintSize))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                showFileImporter = true
            } label: {
                Label("从文件导入", systemImage: "folder")
                    .font(.system(size: 15, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .padding(.horizontal, DesignTokens.cardPaddingH)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: DesignTokens.cardRadius))
    }

    private var populatedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("已选 \(items.count) 张图片")
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))
                Spacer()
                Button("清空", role: .destructive) { showClearConfirm = true }
                    .font(.system(size: 14, weight: .medium))
                    .buttonStyle(.borderless)
            }

            HStack(spacing: 10) {
                PhotosPicker(selection: $photoSelection, maxSelectionCount: nil, matching: .images) {
                    Text("继续添加")
                        .font(.system(size: 14, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button { showFileImporter = true } label: {
                    Label("从文件导入", systemImage: "folder")
                        .font(.system(size: 14, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if isImporting {
                Text("正在读取素材…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            let listHeight = min(CGFloat(items.count) * 68 + 4, 280)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items) { item in
                        HStack(spacing: 12) {
                            Group {
                                if let thumb = item.thumb {
                                    Image(uiImage: thumb).resizable().scaledToFill()
                                } else {
                                    Image(systemName: "photo").foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 48, height: 48)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.thumbnailRadius))

                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.fileName)
                                    .font(.system(size: 15, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text("\(TaskFormat.byteSize(item.byteSize)) · \(item.pixelWidth)×\(item.pixelHeight)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Button {
                                onRemove(item.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(.tertiary)
                                    .padding(6)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("移除 \(item.fileName)")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(.tertiarySystemBackground).opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .frame(height: listHeight)
        }
        .cardStyle()
    }
}

struct VideoImportCard: View {
    let items: [TaskVideoItem]
    let isImporting: Bool
    var isLocked: Bool = false
    let onPhotosPicked: ([PhotosPickerItem]) async -> Void
    let onFilesPicked: ([URL]) async -> Void
    let onRemove: (UUID) -> Void
    let onClear: () -> Void

    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var showClearConfirm = false

    var body: some View {
        Group {
            if items.isEmpty {
                emptyState
            } else {
                populatedCard
            }
        }
        .onChange(of: photoSelection) { _, selection in
            guard !selection.isEmpty else { return }
            let snapshot = selection
            photoSelection = []
            Task { await onPhotosPicked(snapshot) }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.movie, .video], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await onFilesPicked(urls) }
            }
        }
        .alert("清空已选视频？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { onClear() }
        } message: {
            Text("确定要移除全部已选视频吗？不会删除原视频文件。")
        }
        .disabled(isLocked)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            PhotosPicker(selection: $photoSelection, maxSelectionCount: nil, matching: .videos) {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(DesignTokens.accentSoft)
                            .frame(width: DesignTokens.importIconCircle, height: DesignTokens.importIconCircle)
                        Image(systemName: "video.badge.plus")
                            .font(.system(size: DesignTokens.importIconSize))
                            .foregroundStyle(DesignTokens.accent)
                    }
                    Text(isImporting ? "正在读取素材…" : "选择视频")
                        .font(.system(size: 17, weight: .semibold))
                    Text("支持批量导入多个视频，按顺序逐个处理")
                        .font(.system(size: DesignTokens.importHintSize))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                showFileImporter = true
            } label: {
                Label("从文件导入", systemImage: "folder")
                    .font(.system(size: 15, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .padding(.horizontal, DesignTokens.cardPaddingH)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: DesignTokens.cardRadius))
    }

    private var populatedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("已选 \(items.count) 个视频")
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))
                Spacer()
                Button("清空", role: .destructive) { showClearConfirm = true }
                    .font(.system(size: 14, weight: .medium))
                    .buttonStyle(.borderless)
            }

            HStack(spacing: 10) {
                PhotosPicker(selection: $photoSelection, maxSelectionCount: nil, matching: .videos) {
                    Text("继续添加")
                        .font(.system(size: 14, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button { showFileImporter = true } label: {
                    Label("从文件导入", systemImage: "folder")
                        .font(.system(size: 14, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if isImporting {
                Text("正在读取素材…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            let listHeight = min(CGFloat(items.count) * 98 + 4, 300)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items) { item in
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: DesignTokens.thumbnailRadius)
                                    .fill(DesignTokens.accentSoft)
                                    .frame(width: 48, height: 48)
                                Image(systemName: "film")
                                    .font(.system(size: 20))
                                    .foregroundStyle(DesignTokens.accent)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.fileName)
                                    .font(.system(size: 15, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(item.subtitleText)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                Text(TaskFormat.byteSize(item.byteSize))
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer(minLength: 4)
                            Button {
                                onRemove(item.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(.tertiary)
                                    .padding(6)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("移除 \(item.fileName)")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color(.tertiarySystemBackground).opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .frame(height: listHeight)
        }
        .cardStyle()
    }
}

struct OtherTaskNoticeCard: View {
    let kind: JobKind?
    let isPaused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isPaused ? "pause.circle" : "clock")
                .font(.system(size: 24))
                .foregroundStyle(DesignTokens.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(kind?.rawValue ?? "另一项任务")\(isPaused ? "已暂停" : "处理中")")
                    .font(.system(size: 15, weight: .semibold))
                Text("可先选择素材、调整参数，任务结束后再开始")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .cardStyle()
    }
}

struct TaskProgressCardView: View {
    let summary: JobSummary
    let expectedKind: JobKind
    var itemLabel: String = ""
    var onStopExtra: (() -> Void)? = nil

    @ObservedObject private var jobCenter: JobCenter = .shared

    private var isOwnerActive: Bool {
        summary.isActive && summary.kind == expectedKind
    }

    private var statusText: String {
        if summary.phase == .paused { return "已暂停" }
        if !itemLabel.isEmpty { return itemLabel }
        return summary.message.isEmpty ? summary.phase.rawValue : summary.message
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(summary.title.isEmpty ? expectedKind.rawValue : summary.title)
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))
                Spacer()
                Text(summary.phase == .saving ? "保存中" : "\(Int((min(1, max(0, summary.progress)) * 100).rounded()))%")
                    .font(.system(size: 14, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.accent)
            }

            if summary.phase == .saving {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                ProgressView(value: min(1, max(0, summary.progress)))
                    .progressViewStyle(.linear)
                    .tint(DesignTokens.accent)
            }

            Text(statusText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !summary.detail.isEmpty {
                Text(summary.detail)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }

            HStack(spacing: 12) {
                Button(summary.isPaused ? "继续" : "暂停") {
                    if summary.isPaused { jobCenter.resume() } else { jobCenter.pause() }
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, minHeight: 38)

                Button("停止", role: .destructive) {
                    onStopExtra?()
                    jobCenter.cancel()
                }
                .buttonStyle(.borderedProminent)
                .tint(DesignTokens.destructive)
                .frame(maxWidth: .infinity, minHeight: 38)
            }
            .disabled(!isOwnerActive)
        }
        .cardStyle()
    }
}

struct RunLogPanelView: View {
    @State private var lines: [String] = []
    @State private var showLogSheet = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("运行日志")
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))
                Spacer()
                Button("查看日志") { showLogSheet = true }
                    .font(.footnote.weight(.medium))
                    .buttonStyle(.borderless)
            }

            if lines.isEmpty {
                Text("暂无运行日志")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .cardStyle()
        .onAppear(perform: refresh)
        .onReceive(timer) { _ in refresh() }
        .sheet(isPresented: $showLogSheet) {
            NavigationStack {
                LogDetailView()
            }
        }
    }

    private func refresh() {
        lines = LogStore.shared.recentLines(6)
    }
}

struct TaskErrorCardView: View {
    let message: String
    var onRetry: (() -> Void)? = nil
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(DesignTokens.destructive)
                Text("处理失败")
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))
                Spacer()
            }
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button("关闭", action: onClose)
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                if let onRetry {
                    Button("重试", action: onRetry)
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .cardStyle()
    }
}

struct BatchSummaryCardView: View {
    let title: String
    let message: String
    var failures: [String] = []
    var skipped: [String] = []
    var onClose: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))
                Spacer()
                if let onClose {
                    Button("关闭", action: onClose)
                        .font(.footnote)
                        .buttonStyle(.borderless)
                }
            }
            Text(message)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if !failures.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("失败明细")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(DesignTokens.destructive)
                    ForEach(Array(failures.prefix(8).enumerated()), id: \.offset) { _, failure in
                        Text("· \(failure)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !skipped.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("已跳过")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(Array(skipped.prefix(6).enumerated()), id: \.offset) { _, reason in
                        Text("· \(reason)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .cardStyle()
    }
}

struct VideoResultsListCard: View {
    let results: [VideoItemResult]
    let onSave: (VideoItemResult) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("成片列表（\(results.count)）")
                .font(.system(size: DesignTokens.cardTitleSize, weight: .semibold))

            VStack(spacing: 10) {
                ForEach(Array(results.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.inputURL.lastPathComponent)
                                .font(.system(size: 14, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("\(item.width)×\(item.height) · \(String(format: "%.1f", item.fps)) fps · \(TaskFormat.duration(item.durationSeconds))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text("\(item.audioIncluded ? "已保留音频" : "无音频") · 共 \(item.frameCount) 帧")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 4)
                        Button("保存到相册") { onSave(item) }
                            .font(.footnote.weight(.medium))
                            .buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .background(Color(.tertiarySystemBackground).opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .cardStyle()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
