import Foundation

/// Resolves ncnn `.param` / `.bin` files for RIFE and passes consistent root to `ImageSuperResRunner`.
/// `modelRootURL` points to `<repo>/models/ncnn` (containing `upx/` and `video/`). When nil, scans
/// `Bundle.main.resourceURL` recursively (cached filename -> URL) so flattened Xcode resources work too.
final class ModelFileResolver: @unchecked Sendable {
    let rootURL: URL?
    private let lock = NSLock()
    private var indexed: [String: URL]?
    private var bundleIndex: [String: URL]?

    init(rootURL: URL?) {
        self.rootURL = rootURL
    }

    func url(for filename: String, subfolder: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        if let root = rootURL {
            let candidates = [
                root.appendingPathComponent(subfolder, isDirectory: true).appendingPathComponent(filename),
                root.appendingPathComponent(filename),
                root.appendingPathComponent("ncnn", isDirectory: true)
                    .appendingPathComponent(subfolder, isDirectory: true).appendingPathComponent(filename),
            ]
            for c in candidates where fm.fileExists(atPath: c.path) {
                return c
            }
            if indexed == nil { indexed = Self.indexFiles(under: root) }
            if let hit = indexed?[filename] { return hit }
            return nil
        }

        if bundleIndex == nil, let res = Bundle.main.resourceURL {
            bundleIndex = Self.indexFiles(under: res)
        }
        if let hit = bundleIndex?[filename], fm.fileExists(atPath: hit.path) {
            return hit
        }
        // Command-line / standalone fallback: <cwd>/models/ncnn/<subfolder>/<filename>
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        let direct = cwd.appendingPathComponent("models/ncnn/\(subfolder)/\(filename)")
        if fm.fileExists(atPath: direct.path) { return direct }
        return nil
    }

    private static func indexFiles(under root: URL) -> [String: URL] {
        let fm = FileManager.default
        var map: [String: URL] = [:]
        guard let enumerator = fm.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ) else { return map }
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]), values.isRegularFile == true else {
                continue
            }
            let name = url.lastPathComponent
            if map[name] == nil { map[name] = url }
        }
        return map
    }
}
