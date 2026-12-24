// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import Foundation

struct LicenseDocument: Identifiable {
    let id: String
    let title: String
    let resourceBase: String
    let fileExtension: String?

    var fullFileName: String {
        if let fileExtension, !fileExtension.isEmpty {
            return "\(resourceBase).\(fileExtension)"
        }
        return resourceBase
    }
}

enum LicenseCatalog {
    static let documents: [LicenseDocument] = [
        LicenseDocument(id: "gpl3", title: "GPL-3.0 许可证全文", resourceBase: "LICENSE", fileExtension: nil),
        LicenseDocument(id: "notices", title: "第三方声明 THIRD_PARTY_NOTICES", resourceBase: "THIRD_PARTY_NOTICES", fileExtension: "md"),
        LicenseDocument(id: "anti-claude", title: "反 Claude 附加限制", resourceBase: "ANTI-CLAUDE-LICENSE", fileExtension: "md"),
        LicenseDocument(id: "alhframe-license", title: "ALH Frame 许可证 (Apache-2.0)", resourceBase: "ALHFrame-LICENSE", fileExtension: "txt"),
        LicenseDocument(id: "alhframe-notice", title: "ALH Frame NOTICE", resourceBase: "ALHFrame-NOTICE", fileExtension: "txt"),
        LicenseDocument(id: "ncnn", title: "ncnn 许可证 (BSD-3-Clause)", resourceBase: "ncnn-LICENSE", fileExtension: "txt"),
        LicenseDocument(id: "moltenvk", title: "MoltenVK 许可证 (Apache-2.0)", resourceBase: "MoltenVK-LICENSE", fileExtension: "txt"),
        LicenseDocument(id: "bsd3", title: "BSD-3-Clause", resourceBase: "BSD-3-Clause", fileExtension: "txt"),
        LicenseDocument(id: "apache2", title: "Apache-2.0", resourceBase: "Apache-2.0", fileExtension: "txt")
    ]

    static func loadText(for doc: LicenseDocument) -> String? {
        let fm = FileManager.default
        var candidateURLs: [URL] = []

        if let rootURL = Bundle.main.url(forResource: doc.resourceBase, withExtension: doc.fileExtension) {
            candidateURLs.append(rootURL)
        }
        if let byFull = Bundle.main.url(forResource: doc.fullFileName, withExtension: nil) {
            candidateURLs.append(byFull)
        }

        for sub in ["License", "Licenses", "LICENSES", "licenses", "assets/legal"] {
            if let url = Bundle.main.url(forResource: doc.resourceBase, withExtension: doc.fileExtension, subdirectory: sub) {
                candidateURLs.append(url)
            }
            if let url = Bundle.main.url(forResource: doc.fullFileName, withExtension: nil, subdirectory: sub) {
                candidateURLs.append(url)
            }
        }

        for url in candidateURLs {
            if let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
                return text
            }
        }

        // Recursive fallback for folder references or prefixed resource filenames.
        if let resourceRoot = Bundle.main.resourceURL,
           let enumerator = fm.enumerator(at: resourceRoot, includingPropertiesForKeys: nil) {
            let exact = doc.fullFileName.lowercased()
            let base = doc.resourceBase.lowercased()
            for case let fileURL as URL in enumerator {
                let name = fileURL.lastPathComponent.lowercased()
                if name == exact || name == base || name.hasSuffix("-\(exact)") {
                    if let text = try? String(contentsOf: fileURL, encoding: .utf8), !text.isEmpty {
                        return text
                    }
                }
            }
        }

        return nil
    }
}

struct LicenseView: View {
    init() {}

    var body: some View {
        List {
            Section {
                ForEach(LicenseCatalog.documents) { doc in
                    NavigationLink {
                        LicenseDetailView(document: doc)
                    } label: {
                        Text(doc.title)
                            .font(.system(size: DesignTokens.labelSize))
                    }
                }
            } header: {
                Text("开源许可")
            } footer: {
                Text("本派生版本混合许可说明：上游 GPL-3.0 与青棠新写部分 ANTI-CLAUDE-LICENSE.md 并存；ALH Frame 与 ncnn、MoltenVK 等组件保留各自原始许可证与 NOTICE。Based on ALH Frame by AlLHHH — https://github.com/AlLHHH/ALH-Frame")
            }
        }
        .navigationTitle("开源许可")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LicenseDetailView: View {
    let document: LicenseDocument
    @State private var text: String?
    @State private var loaded = false

    init(document: LicenseDocument) {
        self.document = document
    }

    var body: some View {
        ScrollView {
            Text(displayText)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .background(Color(.systemBackground))
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !loaded {
                text = LicenseCatalog.loadText(for: document)
                loaded = true
            }
        }
    }

    private var displayText: String {
        if let text { return text }
        return "未在应用包内找到许可文件（\(document.fullFileName)）。完整原文可在仓库 https://github.com/QuinnTangO/QingTang-ALH-iOS 中查阅。"
    }
}
