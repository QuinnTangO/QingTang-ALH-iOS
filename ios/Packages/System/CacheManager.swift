// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation

/// Port of upstream `Cleanup.cs` + `AppDebug.SizeText`.
/// Allowlisted temporary prefixes only; models, logs, preferences, exports and user originals are never touched.
public final class CacheManager: @unchecked Sendable {
    public static let shared = CacheManager()

    public static let prefixes = ["alh_", "vid_", "vidout_", "src_", "upx_", "cut_", "cutout_", "thumb_"]
    /// Upstream `StartupCleanMinAge` = 1 hour (启动清理 1 小时超龄；不是 1 天).
    public static let startupMinAge: TimeInterval = 3600
    /// Upstream MAUI manual clean default = 10 minutes (`ManualCleanMinAge`); Flutter endpoint manual clean passes zero.
    public static let manualMinAge: TimeInterval = 600

    private let lock = NSLock()
    private let appDataRoot: URL
    private let scanRoots: [URL]

    public init(rootDirectory: URL? = nil) {
        let fm = FileManager.default
        if let root = rootDirectory {
            appDataRoot = root
            let candidates = [
                root.appendingPathComponent("Caches", isDirectory: true),
                root.appendingPathComponent("Library/Caches", isDirectory: true),
                root.appendingPathComponent("tmp", isDirectory: true),
                root.appendingPathComponent("Temporary", isDirectory: true),
                root,
            ]
            scanRoots = Self.uniqueURLs(candidates)
        } else {
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
            let temp = fm.temporaryDirectory
            appDataRoot = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? temp
            scanRoots = Self.uniqueURLs([caches, temp])
        }
    }

    private static func uniqueURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var out: [URL] = []
        for u in urls {
            let key = u.standardizedFileURL.resolvingSymlinksInPath().path
            if !seen.contains(key) {
                seen.insert(key)
                out.append(u.standardizedFileURL)
            }
        }
        return out
    }

    private func isSymlink(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
        return values?.isSymbolicLink ?? false
    }

    private func matchesPrefix(_ name: String) -> Bool {
        let lower = name.lowercased()
        return Self.prefixes.contains { lower.hasPrefix($0) }
    }

    /// Upstream GPU pipeline allowlist: `ncnn_pipe_<12 uppercase hex>.bin` (stem length 22, suffix chars in 0-9A-F only).
    private func isAllowedPipelineName(_ name: String) -> Bool {
        guard name.hasSuffix(".bin") else { return false }
        let stem = (name as NSString).deletingPathExtension
        guard stem.count == 22, stem.hasPrefix("ncnn_pipe_") else { return false }
        let suffix = stem.dropFirst(10)
        let hex = Set("0123456789ABCDEF")
        return suffix.allSatisfy { hex.contains($0) }
    }

    private func pipelineFiles() -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: appDataRoot, includingPropertiesForKeys: [.isRegularFileKey], options: []) else { return [] }
        return entries.filter { !isSymlink($0) && isAllowedPipelineName($0.lastPathComponent) }
    }

    private func sizeBytes(of url: URL) -> Int64 {
        if isSymlink(url) { return 0 }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        }
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey, .isSymbolicLinkKey], options: []) {
            for case let child as URL in enumerator {
                if isSymlink(child) {
                    enumerator.skipDescendants()
                    continue
                }
                let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if vals?.isDirectory == true { continue }
                total += Int64(vals?.fileSize ?? 0)
            }
        }
        return total
    }

    private func modificationDate(_ url: URL) -> Date? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attrs?[.modificationDate] as? Date
    }

    public func usageBytes() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        var total: Int64 = 0
        let fm = FileManager.default
        for root in scanRoots {
            guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: []) else { continue }
            for entry in entries where matchesPrefix(entry.lastPathComponent) {
                total += sizeBytes(of: entry)
            }
        }
        for pipe in pipelineFiles() {
            total += sizeBytes(of: pipe)
        }
        return total
    }

    public func usageString() -> String {
        Self.sizeText(usageBytes())
    }

    /// Exact upstream `AppDebug.SizeText` (`0.#KB` / `0.##MB` / integer `B`, invariant decimal point, no space).
    public static func sizeText(_ bytes: Int64) -> String {
        func trim(_ value: Double, decimals: Int) -> String {
            var s = String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), value)
            if s.contains(".") {
                while s.hasSuffix("0") { s.removeLast() }
                if s.hasSuffix(".") { s.removeLast() }
            }
            return s
        }
        if bytes < 1_048_576 {
            if bytes >= 1024 { return trim(Double(bytes) / 1024.0, decimals: 1) + "KB" }
            return "\(bytes)B"
        }
        return trim(Double(bytes) / 1_048_576.0, decimals: 2) + "MB"
    }

    /// 手动清理（对应上游 Flutter 端 `clean` → `Cleanup.CleanCache(TimeSpan.Zero)`）：
    /// 清理全部临时前缀文件/目录（不限龄）+ 合规的 ncnn_pipe GPU 程序缓存；返回实际释放的字节数。
    public func clearTemporaryFiles() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        var freed: Int64 = 0
        let fm = FileManager.default
        for root in scanRoots {
            guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: []) else { continue }
            for entry in entries where matchesPrefix(entry.lastPathComponent) && !isSymlink(entry) {
                let size = sizeBytes(of: entry)
                if (try? fm.removeItem(at: entry)) != nil { freed += size }
            }
        }
        for pipe in pipelineFiles() {
            let size = sizeBytes(of: pipe)
            if (try? fm.removeItem(at: pipe)) != nil { freed += size }
        }
        return freed
    }

    /// 启动清理（对应上游 `CleanOnStartup` → `CleanCache(StartupCleanMinAge = 1h)`）：
    /// 同步删除超龄（严格早于 now - 1h，按条目自身修改时间）的临时前缀文件/目录；跳过 GPU 编译缓存，保留新文件。
    public func cleanStaleOnLaunch() {
        lock.lock()
        defer { lock.unlock() }
        let cutoff = Date().addingTimeInterval(-Self.startupMinAge)
        let fm = FileManager.default
        for root in scanRoots {
            guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: []) else { continue }
            for entry in entries where matchesPrefix(entry.lastPathComponent) && !isSymlink(entry) {
                guard let mtime = modificationDate(entry), mtime < cutoff else { continue }
                try? fm.removeItem(at: entry)
            }
        }
    }
}
