// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import SwiftUI
import UIKit
import ImageIO
import PhotosUI
import UniformTypeIdentifiers
import ALHCore
import ALHPixel
import ALHSuperRes
import ALHVideoIO
import ALHVideoPipeline
import ALHSystem

struct ImportedImageItem: Identifiable, @unchecked Sendable {
    let id: UUID
    let url: URL
    let fileName: String
    let byteSize: Int
    let thumb: UIImage?
    let pixelWidth: Int
    let pixelHeight: Int
    let dedupKey: String
}

struct ImageResultItem: Identifiable, @unchecked Sendable {
    let id: UUID
    let fileName: String
    let outputURL: URL
    let byteSize: Int
    let outputWidth: Int
    let outputHeight: Int
    let sourcePreview: UIImage?
    let displayImage: UIImage?
}

struct TaskVideoItem: Identifiable, Sendable {
    let id: UUID
    let url: URL
    let fileName: String
    let byteSize: Int
    let meta: VideoMeta?
    let dedupKey: String

    var subtitleText: String {
        guard let meta else { return "正在读取视频信息…" }
        let dims = meta.width > 0 && meta.height > 0 ? "\(meta.width)×\(meta.height)" : "分辨率未知"
        return "\(TaskFormat.duration(meta.durationSeconds)) · \(dims) · \(String(format: "%.1f", meta.fps)) fps"
    }
}

private enum TaskFileIO {
    static func directory(inTemporary: Bool, name: String) throws -> URL {
        let base = inTemporary
            ? FileManager.default.temporaryDirectory
            : FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent(name, isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func imageInbox() throws -> URL {
        try directory(inTemporary: true, name: "ALHImageInbox")
    }

    static func videoInbox() throws -> URL {
        try directory(inTemporary: true, name: "ALHVideoInbox")
    }

    static func resultsDirectory() throws -> URL {
        try directory(inTemporary: false, name: "ALHResults")
    }

    static func thumbnail(url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func thumbnail(data: Data, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func makeImageItem(url: URL, fileName: String, dedupKey: String) -> ImportedImageItem {
        let byteSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        var width = 0
        var height = 0
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            if let rawOrientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue, (5...8).contains(rawOrientation) {
                swap(&width, &height)
            }
        }
        return ImportedImageItem(
            id: UUID(),
            url: url,
            fileName: fileName,
            byteSize: byteSize,
            thumb: thumbnail(url: url, maxPixel: 104),
            pixelWidth: width,
            pixelHeight: height,
            dedupKey: dedupKey
        )
    }

    static func errorText(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

@MainActor
enum TaskNotificationSetup {
    private static var installed = false

    static func prepare() {
        if !installed {
            installed = true
            NotificationSupport.installDelegate {
                Task { @MainActor in
                    JobCenter.shared.cancel()
                }
            }
        }
        Task.detached {
            _ = await NotificationSupport.requestAuthorization()
        }
    }
}

@MainActor
final class ImageTaskController: ObservableObject {
    @Published var items: [ImportedImageItem] = []
    @Published var isImporting = false
    @Published var results: [ImageResultItem] = []
    @Published var batchSummary: String?
    @Published var batchFailures: [String] = []
    @Published var errorMessage: String?
    @Published var currentItemLabel = ""
    @Published var hasUnsavedResults = false
    @Published var noticeMessage: String?

    private var batchTask: Task<Void, Never>?

    func addPhotos(_ selection: [PhotosPickerItem]) async {
        guard !selection.isEmpty else { return }
        isImporting = true
        defer { isImporting = false }

        var keys = Set(items.map(\.dedupKey))
        var photoIndex = items.count
        var failedCount = 0

        for pickerItem in selection {
            if let identifier = pickerItem.itemIdentifier, keys.contains("photo:\(identifier)") {
                continue
            }
            do {
                guard let data = try await pickerItem.loadTransferable(type: Data.self) else {
                    failedCount += 1
                    continue
                }
                let ext = normalizedExtension(pickerItem.supportedContentTypes.first?.preferredFilenameExtension, fallback: "png")
                let dir = try TaskFileIO.imageInbox()
                let dest = dir.appendingPathComponent("\(UUID().uuidString).\(ext)")
                try await Task.detached(priority: .userInitiated) {
                    try data.write(to: dest, options: .atomic)
                }.value
                photoIndex += 1
                let displayName = "相册图片_\(photoIndex).\(ext)"
                let dedupKey = pickerItem.itemIdentifier.map { "photo:\($0)" } ?? "bytes:\(data.count):\(data.hashValue)"
                let prepared = await Task.detached(priority: .userInitiated) {
                    TaskFileIO.makeImageItem(url: dest, fileName: displayName, dedupKey: dedupKey)
                }.value
                if keys.insert(dedupKey).inserted {
                    items.append(prepared)
                } else {
                    try? FileManager.default.removeItem(at: dest)
                }
            } catch {
                failedCount += 1
            }
        }
        if failedCount > 0 {
            noticeMessage = "\(failedCount) 张图片读取失败，已跳过"
        }
    }

    func addFiles(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        isImporting = true
        defer { isImporting = false }

        var keys = Set(items.map(\.dedupKey))
        var failedCount = 0

        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing { url.stopAccessingSecurityScopedResource() }
            }
            let name = url.lastPathComponent
            do {
                let ext = normalizedExtension(url.pathExtension, fallback: "png")
                let dest = try TaskFileIO.imageInbox().appendingPathComponent("\(UUID().uuidString).\(ext)")
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.copyItem(at: url, to: dest)
                }.value
                let byteSize = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.intValue ?? 0
                let dedupKey = "file:\(name)|\(byteSize)"
                guard keys.insert(dedupKey).inserted else {
                    try? FileManager.default.removeItem(at: dest)
                    continue
                }
                let prepared = await Task.detached(priority: .userInitiated) {
                    TaskFileIO.makeImageItem(url: dest, fileName: name, dedupKey: dedupKey)
                }.value
                items.append(prepared)
            } catch {
                failedCount += 1
            }
        }
        if failedCount > 0 {
            noticeMessage = "\(failedCount) 个文件导入失败，已跳过"
        }
    }

    func remove(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: index)
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: item.url)
        }
    }

    func clear() {
        let urls = items.map(\.url)
        items.removeAll()
        Task.detached(priority: .utility) {
            for url in urls { try? FileManager.default.removeItem(at: url) }
        }
    }

    func stopBatch() {
        batchTask?.cancel()
    }

    func start(settings: SettingsStore, jobCenter: JobCenter) {
        guard !items.isEmpty else { return }
        guard !jobCenter.summary.isActive else {
            jobCenter.showBanner("已有任务在运行，同一时间只能运行一项任务")
            return
        }

        TaskNotificationSetup.prepare()
        let params = ImageSRParameters(settings: settings)
        let preferGpu = settings.inferenceBackend != .cpu
        let inputs = items.map { (url: $0.url, fileName: $0.fileName) }

        let job: JobContext
        do {
            job = try jobCenter.start(kind: .image, title: "图片放大")
        } catch {
            jobCenter.showBanner(error.localizedDescription)
            errorMessage = TaskFileIO.errorText(error)
            return
        }

        results = []
        batchSummary = nil
        batchFailures = []
        errorMessage = nil
        currentItemLabel = ""
        hasUnsavedResults = false

        batchTask = Task.detached(priority: .userInitiated) { [weak self, weak jobCenter] in
            guard let self, let jobCenter else { return }
            let total = inputs.count
            let runner = ImageSuperResRunner(modelRootURL: nil, preferGpu: preferGpu)
            let format = params.format
            let ext = format == .jpg ? "jpg" : "png"
            var stagedURLs: [URL] = []
            var failures: [String] = []

            do {
                for (index, input) in inputs.enumerated() {
                    try job.checkpoint()
                    if Task.isCancelled { throw CancellationError() }
                    do {
                        guard let data = try? Data(contentsOf: input.url, options: .mappedIfSafe),
                              let decoded = ImageCodec.decode(data: data) else {
                            throw TaskImageError.decodeFailed(input.fileName)
                        }
                        let output = try await runner.upscale(decoded.frame, params: params, job: job) { pct, msg in
                            let shownPct = Int(min(99, max(0, pct)).rounded())
                            Task { @MainActor in
                                self.currentItemLabel = "第 \(index + 1)/\(total) 张 · \(shownPct)% · \(msg)"
                            }
                        }
                        try job.throwIfCancelled()
                        let encoded = try ImageEncoder.encode(output.image, format: format, quality: ImageEncoder.defaultJpegQuality)
                        let outURL = try TaskFileIO.resultsDirectory().appendingPathComponent("\(UUID().uuidString)_\(index).\(ext)")
                        try encoded.write(to: outURL, options: .atomic)

                        let result = await Task.detached(priority: .userInitiated) {
                            ImageResultItem(
                                id: UUID(),
                                fileName: input.fileName,
                                outputURL: outURL,
                                byteSize: encoded.count,
                                outputWidth: output.outputWidth,
                                outputHeight: output.outputHeight,
                                sourcePreview: TaskFileIO.thumbnail(url: input.url, maxPixel: 1200),
                                displayImage: TaskFileIO.thumbnail(data: encoded, maxPixel: 1400)
                            )
                        }.value
                        stagedURLs.append(outURL)
                        await MainActor.run { self.results.append(result) }
                        job.report(progress: min(0.98, Double(index + 1) / Double(total)), message: "第 \(index + 1)/\(total) 张完成")
                        job.log("图片完成: \(input.fileName) → \(output.outputWidth)×\(output.outputHeight)")
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        if job.isCancelled || Task.isCancelled { throw CancellationError() }
                        let reason = "\(input.fileName): \(TaskFileIO.errorText(error))"
                        failures.append(reason)
                        job.log("图片处理失败: \(reason)")
                        if total == 1 {
                            throw TaskImageError.singleItemFailed(reason)
                        }
                    }
                }

                let summaryBase = "完成 \(stagedURLs.count) 个，失败 \(failures.count) 个，停止 0 个"
                var finalMessage = summaryBase

                if !stagedURLs.isEmpty {
                    let stagedCount = stagedURLs.count
                    await MainActor.run { jobCenter.markSaving("正在保存 0/\(stagedCount) 到相册") }
                    do {
                        _ = try await PhotoLibraryTaskSaver.saveImages(at: stagedURLs) { current, count in
                            Task { @MainActor in
                                jobCenter.markSaving("正在保存 \(current)/\(count) 到相册")
                            }
                        }
                        finalMessage += "\n已保存到手机相册"
                        await MainActor.run { self.hasUnsavedResults = false }
                    } catch {
                        let saveError = TaskFileIO.errorText(error)
                        finalMessage += "\n未保存到相册：\(saveError)"
                        await MainActor.run {
                            self.hasUnsavedResults = true
                            self.noticeMessage = "图片已处理完成，但保存到相册失败：\(saveError)。成品已保留，可点击「全部保存到相册」重试。"
                        }
                    }
                }

                let allFailed = stagedURLs.isEmpty && !failures.isEmpty
                let completedMessage = finalMessage
                let completedFailures = failures
                await MainActor.run {
                    self.batchSummary = completedMessage
                    self.batchFailures = completedFailures
                    self.currentItemLabel = ""
                    if allFailed {
                        jobCenter.fail(message: completedMessage)
                    } else {
                        jobCenter.finish(message: completedMessage)
                    }
                }
            } catch is CancellationError {
                for url in stagedURLs { try? FileManager.default.removeItem(at: url) }
                await MainActor.run {
                    self.results = []
                    self.currentItemLabel = ""
                    jobCenter.endCancelled(message: "图片放大已停止")
                }
            } catch {
                for url in stagedURLs { try? FileManager.default.removeItem(at: url) }
                let message: String
                if case TaskImageError.singleItemFailed(let detail) = error {
                    message = detail
                } else {
                    message = TaskFileIO.errorText(error)
                }
                let failureSnapshot = failures
                await MainActor.run {
                    self.errorMessage = message
                    self.batchFailures = failureSnapshot
                    self.results = []
                    self.currentItemLabel = ""
                    jobCenter.fail(message: message)
                }
            }
        }
    }

    func saveAllResults() async {
        let urls = results.map(\.outputURL)
        guard !urls.isEmpty else { return }
        do {
            _ = try await PhotoLibraryTaskSaver.saveImages(at: urls)
            hasUnsavedResults = false
            noticeMessage = "已保存到相册"
        } catch {
            noticeMessage = TaskFileIO.errorText(error)
        }
    }

    func saveResult(_ result: ImageResultItem) async {
        do {
            _ = try await PhotoLibraryTaskSaver.saveImages(at: [result.outputURL])
            hasUnsavedResults = false
            noticeMessage = "已保存到相册"
        } catch {
            noticeMessage = TaskFileIO.errorText(error)
        }
    }

    private func normalizedExtension(_ ext: String?, fallback: String) -> String {
        guard let ext, !ext.isEmpty else { return fallback }
        let lower = ext.lowercased()
        return lower == "jpeg" ? "jpg" : lower
    }
}

private enum TaskImageError: Error {
    case decodeFailed(String)
    case singleItemFailed(String)
}

extension TaskImageError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .decodeFailed(let name): return "无法解码图片：\(name)"
        case .singleItemFailed(let reason): return reason
        }
    }
}

@MainActor
final class VideoTaskController: ObservableObject {
    @Published var items: [TaskVideoItem] = []
    @Published var isImporting = false
    @Published var lastSummary: VideoBatchSummary?
    @Published var errorMessage: String?
    @Published var noticeMessage: String?

    private var batchTask: Task<Void, Never>?

    func addPhotos(_ selection: [PhotosPickerItem]) async {
        guard !selection.isEmpty else { return }
        isImporting = true
        defer { isImporting = false }

        var keys = Set(items.map(\.dedupKey))
        var index = items.count
        var failedCount = 0

        for pickerItem in selection {
            if let identifier = pickerItem.itemIdentifier, keys.contains("photo:\(identifier)") {
                continue
            }
            do {
                guard let data = try await pickerItem.loadTransferable(type: Data.self) else {
                    failedCount += 1
                    continue
                }
                let rawExt = pickerItem.supportedContentTypes.first?.preferredFilenameExtension ?? "mov"
                let ext = rawExt.isEmpty ? "mov" : rawExt.lowercased()
                let dest = try TaskFileIO.videoInbox().appendingPathComponent("\(UUID().uuidString).\(ext)")
                try await Task.detached(priority: .userInitiated) {
                    try data.write(to: dest, options: .atomic)
                }.value
                index += 1
                let fileName = "相册视频_\(index).\(ext)"
                let dedupKey = pickerItem.itemIdentifier.map { "photo:\($0)" } ?? "bytes:\(data.count):\(data.hashValue)"
                let meta = try? await VideoProbe.probe(dest)
                let byteSize = data.count
                if keys.insert(dedupKey).inserted {
                    items.append(TaskVideoItem(id: UUID(), url: dest, fileName: fileName, byteSize: byteSize, meta: meta, dedupKey: dedupKey))
                } else {
                    try? FileManager.default.removeItem(at: dest)
                }
            } catch {
                failedCount += 1
            }
        }
        if failedCount > 0 {
            noticeMessage = "\(failedCount) 个视频读取失败，已跳过"
        }
    }

    func addFiles(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        isImporting = true
        defer { isImporting = false }

        var keys = Set(items.map(\.dedupKey))
        var failedCount = 0

        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing { url.stopAccessingSecurityScopedResource() }
            }
            let name = url.lastPathComponent
            do {
                let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension.lowercased()
                let dest = try TaskFileIO.videoInbox().appendingPathComponent("\(UUID().uuidString).\(ext)")
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.copyItem(at: url, to: dest)
                }.value
                let byteSize = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.intValue ?? 0
                let dedupKey = "file:\(name)|\(byteSize)"
                guard keys.insert(dedupKey).inserted else {
                    try? FileManager.default.removeItem(at: dest)
                    continue
                }
                let meta = try? await VideoProbe.probe(dest)
                items.append(TaskVideoItem(id: UUID(), url: dest, fileName: name, byteSize: byteSize, meta: meta, dedupKey: dedupKey))
            } catch {
                failedCount += 1
            }
        }
        if failedCount > 0 {
            noticeMessage = "\(failedCount) 个视频文件导入失败，已跳过"
        }
    }

    func remove(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: index)
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: item.url)
        }
    }

    func clear() {
        let urls = items.map(\.url)
        items.removeAll()
        Task.detached(priority: .utility) {
            for url in urls { try? FileManager.default.removeItem(at: url) }
        }
    }

    func stopBatch(approval: SizeApprovalBridge) {
        approval.finish(false)
        batchTask?.cancel()
    }

    func start(settings: SettingsStore, jobCenter: JobCenter, mode: VideoJobMode, kind: JobKind, title: String, approval: SizeApprovalBridge) {
        guard !items.isEmpty else { return }
        guard !jobCenter.summary.isActive else {
            jobCenter.showBanner("已有任务在运行，同一时间只能运行一项任务")
            return
        }

        TaskNotificationSetup.prepare()
        let scaleIndex = min(2, max(0, mode == .interpolation ? settings.scale1 : settings.scale2))
        let scale = settings.scaleValues[scaleIndex]
        let exportQuality = mode == .interpolation ? settings.export1 : settings.export2
        var params = VideoJobParams(
            settings: settings,
            mode: mode,
            scale: scale,
            exportQuality: exportQuality,
            upscaleModel: mode == .upscale ? settings.videoModel : nil
        )
        if params.interpEngine == 0, params.rifeModel != 0, params.rifeQuality == 2 {
            params.rifeQuality = 0
        }

        let urls = items.map(\.url)
        let job: JobContext
        do {
            job = try jobCenter.start(kind: kind, title: title)
        } catch {
            jobCenter.showBanner(error.localizedDescription)
            errorMessage = TaskFileIO.errorText(error)
            return
        }

        lastSummary = nil
        errorMessage = nil
        let runner = VideoPipelineRunner(modelRootURL: nil, settings: settings)
        let sink = TaskVideoExportSink()

        batchTask = Task.detached(priority: .userInitiated) { [weak self, weak jobCenter] in
            guard let self, let jobCenter else { return }
            do {
                let summary = try await runner.runBatch(
                    urls: urls,
                    params: params,
                    job: job,
                    sink: sink,
                    approveSizeChange: { reason in
                        await approval.request(reason)
                    },
                    progress: { _, _ in }
                )
                await approval.finish(false)
                await MainActor.run {
                    self.lastSummary = summary
                    if summary.stoppedByUser {
                        jobCenter.endCancelled(message: summary.summaryText)
                    } else if summary.succeeded == 0 && summary.failed > 0 {
                        jobCenter.fail(message: summary.summaryText)
                    } else {
                        jobCenter.finish(message: summary.summaryText)
                    }
                }
            } catch is CancellationError {
                await approval.finish(false)
                await MainActor.run {
                    jobCenter.endCancelled(message: "\(title)已停止")
                }
            } catch {
                await approval.finish(false)
                let message = TaskFileIO.errorText(error)
                await MainActor.run {
                    self.errorMessage = message
                    jobCenter.fail(message: message)
                }
            }
        }
    }

    func resave(_ result: VideoItemResult) async {
        do {
            try await TaskVideoExportSink().saveVideo(at: result.outputURL)
            noticeMessage = "已保存到相册"
        } catch {
            noticeMessage = TaskFileIO.errorText(error)
        }
    }
}
