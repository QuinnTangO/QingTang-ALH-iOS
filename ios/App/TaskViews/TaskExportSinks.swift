// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import Photos
import ALHVideoPipeline

enum TaskExportError: Error, LocalizedError {
    case permissionDenied
    case sourceMissing(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "没有相册添加权限，请到系统设置开启"
        case .sourceMissing(let name):
            return "找不到结果文件：\(name)"
        }
    }
}

enum PhotoLibraryTaskSaver {
    static func ensureAddOnlyAccess() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw TaskExportError.permissionDenied
        }
    }

    static func saveImages(at urls: [URL], progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> Int {
        guard !urls.isEmpty else { return 0 }
        try await ensureAddOnlyAccess()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = formatter.string(from: Date())
        var saved = 0
        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw TaskExportError.sourceMissing(url.lastPathComponent)
            }
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = "青棠ALH_\(stamp)_\(String(format: "%02d", index + 1)).\(ext)"
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: url, options: options)
            }
            saved += 1
            progress?(index + 1, urls.count)
        }
        return saved
    }
}

struct TaskVideoExportSink: VideoExportSink {
    func saveVideo(at url: URL) async throws {
        try await PhotoLibraryTaskSaver.ensureAddOnlyAccess()
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw TaskExportError.sourceMissing(url.lastPathComponent)
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = formatter.string(from: Date())
        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
        let options = PHAssetResourceCreationOptions()
        options.originalFilename = "青棠ALH_\(stamp)_\(String(UUID().uuidString.prefix(4))).\(ext)"
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .video, fileURL: url, options: options)
        }
    }
}

@MainActor
final class SizeApprovalBridge: ObservableObject {
    @Published var prompt: String?

    private var continuation: CheckedContinuation<Bool, Never>?

    func request(_ reason: String) async -> Bool {
        if continuation != nil { finish(false) }
        return await withCheckedContinuation { cont in
            continuation = cont
            prompt = reason
        }
    }

    func finish(_ approved: Bool) {
        let cont = continuation
        continuation = nil
        prompt = nil
        cont?.resume(returning: approved)
    }
}
