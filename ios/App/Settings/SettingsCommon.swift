// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore
import ALHSystem
#if os(iOS)
import UIKit
#endif

/// Observes SettingsStore's thread-safe revision notifications on the main run loop so
/// views bound directly to SettingsStore (not @AppStorage) re-render immediately.
final class SettingsObserver: ObservableObject {
    private let store: SettingsStore
    private var token: UUID?

    init(store: SettingsStore = .shared) {
        self.store = store
        self.token = store.addObserver { [weak self] in
            DispatchQueue.main.async {
                self?.objectWillChange.send()
            }
        }
    }

    deinit {
        if let token {
            store.removeObserver(token)
        }
    }
}

/// Card container matching `cardStyle()` without redeclaring the app-wide symbol.
struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(.horizontal, DesignTokens.cardPaddingH)
        .padding(.vertical, DesignTokens.cardPaddingV)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(.secondarySystemBackground),
            in: RoundedRectangle(cornerRadius: DesignTokens.cardRadius)
        )
    }
}

struct SettingsNavRowLabel: View {
    let title: String
    var showsChevron: Bool = false
    var value: String? = nil
    var showsExternalIcon: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: DesignTokens.labelSize))
                .foregroundStyle(.primary)
            Spacer()
            if let value {
                Text(value)
                    .font(.system(size: DesignTokens.labelSize))
                    .foregroundStyle(.secondary)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            if showsExternalIcon {
                Image(systemName: "arrow.up.right")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: DesignTokens.rowMinHeight - 10)
        .contentShape(Rectangle())
    }
}

struct SettingsVersionBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .background(Color(.tertiarySystemFill), in: Capsule())
    }
}

/// 运行日志页（上游「查看日志」→「运行日志」，最近 100 条）。
struct LogDetailView: View {
    @State private var logText = ""
    @State private var isEmpty = true

    init() {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if isEmpty {
                    Text("暂无日志")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 60)
                } else {
                    Text(logText)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("运行日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("刷新") { reload() }
            }
        }
        .refreshable { reload() }
        .onAppear { reload() }
    }

    private func reload() {
        let lines = LogStore.shared.recentLines(100)
        isEmpty = lines.isEmpty
        logText = lines.joined(separator: "\n")
    }
}

struct ShareFileItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ExportFileItem: Identifiable {
    let id = UUID()
    let url: URL
}

#if os(iOS)
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var onCompletion: ((Bool) -> Void)? = nil

    init(items: [Any], onCompletion: ((Bool) -> Void)? = nil) {
        self.items = items
        self.onCompletion = onCompletion
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            onCompletion?(completed)
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ExportDocumentPicker: UIViewControllerRepresentable {
    let urls: [URL]
    let onFinish: (Bool) -> Void

    init(urls: [URL], onFinish: @escaping (Bool) -> Void) {
        self.urls = urls
        self.onFinish = onFinish
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        controller.delegate = context.coordinator
        controller.allowsMultipleSelection = false
        return controller
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onFinish: (Bool) -> Void

        init(onFinish: @escaping (Bool) -> Void) {
            self.onFinish = onFinish
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onFinish(!urls.isEmpty)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish(false)
        }
    }
}
#endif
