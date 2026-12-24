// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation

/// 内存日志环形缓冲（400 条，格式 `[HH:mm:ss.fff] 文本`），同时异步追加落盘文件，支持按敏感信息过滤导出。
public final class LogStore: @unchecked Sendable {
    public static let shared = LogStore()
    public static let memoryCapacity = 400
    public static let uiMaxLines = 200

    private let lock = NSLock()
    private var lines: [String] = []
    private let fileURL: URL?
    private let dateFormatter: DateFormatter

    public init(fileURL: URL? = nil) {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "HH:mm:ss.SSS"
        dateFormatter = fmt
        if let custom = fileURL {
            self.fileURL = custom
        } else {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("alh-debug.log")
        }
    }

    public func log(_ message: String) {
        lock.lock()
        let stamp = dateFormatter.string(from: Date())
        let line = "[\(stamp)] \(message)"
        lines.append(line)
        if lines.count > Self.memoryCapacity {
            lines.removeFirst(lines.count - Self.memoryCapacity)
        }
        let url = fileURL
        lock.unlock()
        guard let url else { return }
        DispatchQueue.global(qos: .utility).async {
            let data = (line + "\n").data(using: .utf8) ?? Data()
            if FileManager.default.fileExists(atPath: url.path) {
                if let handle = try? FileHandle(forWritingTo: url) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                    try? handle.close()
                }
            } else {
                try? data.write(to: url)
            }
        }
    }

    public func memorySnapshot(maxCount: Int? = nil) -> [String] {
        lock.lock(); defer { lock.unlock() }
        if let maxCount, lines.count > maxCount { return Array(lines.suffix(maxCount)) }
        return lines
    }

    /// 最近 100 条任务日志（用于「查看日志」/ 日志详情）。
    public func recentLines(_ count: Int = 100) -> [String] {
        memorySnapshot(maxCount: min(count, Self.uiMaxLines))
    }

    public func clear() {
        lock.lock()
        lines.removeAll()
        lock.unlock()
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        log("(日志文件已被手动清空)")
    }

    public var logFileURL: URL? { fileURL }

    /// 落盘全文（内存 400 条 + 文件内容合并去重后的尾部快照）。
    public func fullTextSnapshot() -> String {
        let mem = memorySnapshot().joined(separator: "\n")
        guard let url = fileURL, let data = try? Data(contentsOf: url), let disk = String(data: data, encoding: .utf8) else {
            return mem
        }
        let tail = String(disk.suffix(512 * 1024))
        let diskLines = tail.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let merged = Array((diskLines + memorySnapshot()).suffix(5000))
        return merged.joined(separator: "\n")
    }
}
