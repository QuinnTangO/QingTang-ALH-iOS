// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation

public struct ReleaseInfo: Sendable, Equatable {
    public var tagName: String
    public var versionName: String
    public var body: String
    public var publishedAt: String
    public var assetURLs: [String]
    public init(tagName: String, versionName: String, body: String, publishedAt: String, assetURLs: [String]) {
        self.tagName = tagName
        self.versionName = versionName
        self.body = body
        self.publishedAt = publishedAt
        self.assetURLs = assetURLs
    }
}

public enum UpdateCheckResult: Sendable, Equatable {
    case upToDate(currentVersion: String)
    case updateAvailable(ReleaseInfo, downloadURL: String, mirrorURL: String, summary: String)
    case failed(String)
}

public enum UpdateFetchError: Error, Equatable, Sendable {
    case oversizedBody
    case timedOut
    case invalidResponse
    case releaseRejected(String)
}

/// Bounded byte accumulator enforcing the 1 MiB (1,048,576 bytes) upstream response cap.
public struct BoundedBodyAccumulator: Sendable {
    public let maxBytes: Int
    public private(set) var data: Data
    public init(maxBytes: Int = 1_048_576) {
        self.maxBytes = maxBytes
        self.data = Data()
    }
    public var byteCount: Int { data.count }
    public mutating func append(_ chunk: Data) throws {
        if chunk.count > maxBytes - data.count { throw UpdateFetchError.oversizedBody }
        data.append(chunk)
    }
}

/// Port of upstream `flutter_ui/lib/updates.dart` text cleaning, tag rules and feed parsing.
enum ReleaseText {
    private static let regexLock = NSLock()
    private static var regexCache: [String: NSRegularExpression] = [:]

    static func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        let key = "\(options.rawValue)|\(pattern)"
        regexLock.lock()
        defer { regexLock.unlock() }
        if let cached = regexCache[key] { return cached }
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        regexCache[key] = re
        return re
    }

    static func isMatch(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> Bool {
        guard let re = regex(pattern, options: options) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return re.firstMatch(in: text, options: [], range: range) != nil
    }

    static func firstGroup(_ pattern: String, in text: String, group: Int = 1, options: NSRegularExpression.Options = []) -> String? {
        guard let re = regex(pattern, options: options) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, options: [], range: range), m.numberOfRanges > group, m.range(at: group).location != NSNotFound else { return nil }
        return (text as NSString).substring(with: m.range(at: group))
    }

    static func replaceAll(_ pattern: String, in text: String, with replacement: String, options: NSRegularExpression.Options = []) -> String {
        guard let re = regex(pattern, options: options) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return re.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: replacement)
    }

    static func replaceFirstLiteral(_ pattern: String, in text: String, with replacement: String, options: NSRegularExpression.Options = []) -> String {
        guard let re = regex(pattern, options: options) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, options: [], range: range) else { return text }
        return (text as NSString).replacingCharacters(in: m.range, with: replacement)
    }

    /// Upstream `_stableTag = ^[vV]?(\d{1,9})\.(\d{1,9})\.(\d{1,9})$`.
    static func tagParts(_ value: String) -> [Int]? {
        guard isMatch(#"^[vV]?(\d{1,9})\.(\d{1,9})\.(\d{1,9})$"#, in: value) else { return nil }
        return versionParts(value)
    }

    /// Numeric dot-separated segment compare supporting stripping a leading v/V.
    static func versionParts(_ value: String) -> [Int]? {
        var s = Substring(value)
        if s.first == "v" || s.first == "V" { s = s.dropFirst() }
        guard !s.isEmpty else { return nil }
        let pieces = s.split(separator: ".", omittingEmptySubsequences: false)
        var out: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.count <= 9, piece.allSatisfy({ $0 >= "0" && $0 <= "9" }), let n = Int(piece) else { return nil }
            out.append(n)
        }
        return out
    }

    static func isNewer(candidate: String, than current: String) -> Bool {
        guard let a = versionParts(candidate), let b = versionParts(current) else { return false }
        let n = max(a.count, b.count)
        for i in 0..<n {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Upstream `_entities` — exact replacement order (`&amp;` last).
    static func entities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Verbatim port of upstream `_readable`.
    static func readable(_ body: String) -> String {
        let clipped = body.utf16.count > 12000
        let source: String
        if clipped {
            var view = String.UnicodeScalarView()
            for scalar in body.unicodeScalars.prefix(6000) { view.append(scalar) }
            source = String(view)
        } else {
            source = body
        }
        var text = replaceAll(#"<[^>\n]{1,512}>"#, in: source, with: "")
        // Markdown links/images -> keep label only (`m[1]`).
        if let re = regex(#"!?\[([^\]\n]{0,512})\]\([^\)\n]{0,2048}\)"#) {
            let ns = text as NSString
            var out = ""
            var cursor = 0
            while let m = re.firstMatch(in: text, options: [], range: NSRange(location: cursor, length: ns.length - cursor)) {
                out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                out += ns.substring(with: m.range(at: 1))
                cursor = m.range.location + m.range.length
            }
            out += ns.substring(from: cursor)
            text = out
        }
        text = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
        text = replaceAll(#"[\x00-\x08\x0b\x0c\x0e-\x1f\x{202a}-\x{202e}\x{2066}-\x{2069}]"#, in: text, with: "")
        var lines = entities(text)
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isMatch(#"^[-_*]{3,}$"#, in: $0) }
            .map { replaceFirstLiteral(#"^[-*+]\s+"#, in: $0, with: "• ") }
        if let first = lines.first,
           isMatch(#"^#{0,6}\s*ALH Pro(?: 手机版)?\s*v?[\d.]+$"#, in: first, options: [.caseInsensitive]) {
            lines.removeFirst()
        }
        let headingPattern = #"^(#{1,6})\s+(.+)$"#
        let installPattern = #"^安装(?:说明|指南)?[：:]?$"#
        var visible: [String] = []
        var hiddenLevel: Int?
        for line in lines {
            var level: Int?
            var headingTitle: String?
            if let re = regex(headingPattern) {
                let ns = line as NSString
                if let m = re.firstMatch(in: line, options: [], range: NSRange(location: 0, length: ns.length)) {
                    level = ns.substring(with: m.range(at: 1)).count
                    headingTitle = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : nil
                }
            }
            if let hidden = hiddenLevel {
                if level == nil || level! > hidden { continue }
                hiddenLevel = nil
            }
            let probe = headingTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? line
            if isMatch(installPattern, in: probe) {
                hiddenLevel = level ?? 6
                continue
            }
            visible.append(line)
        }
        if clipped && hiddenLevel == nil {
            visible.append("其余内容请查看发布页。")
        }
        return visible.joined(separator: "\n")
    }

    /// Upstream `update_dialog.dart` `_announcementLine`.
    static func announcementLine(_ text: String) -> String {
        replaceFirstLiteral(#"^[•·]\s*"#, in: text, with: "")
            .replacingOccurrences(of: " · ", with: "  ")
    }

    /// Upstream `previewText`: first 4 lines after `_announcementLine` and `#{1,6}` stripping.
    static func preview(_ notes: String) -> String {
        notes
            .components(separatedBy: "\n")
            .prefix(4)
            .map { replaceFirstLiteral(#"^#{1,6}\s+"#, in: announcementLine($0), with: "") }
            .joined(separator: "\n")
    }

    /// Upstream `notesFromFeed` (escaped HTML content inside Atom `<content type="html">`).
    static func notesFromFeed(_ text: String, pageURL: String, tag: String) -> String {
        let chunks = text.components(separatedBy: "<entry>").dropFirst()
        for item in chunks {
            guard let end = item.range(of: "</entry>") else { continue }
            let entry = String(item[item.startIndex..<end.lowerBound])
            // Prefer upstream exact `<content\s+type="html"[^>]*>` opener; tolerate attribute order variants.
            let openerPattern = #"<content\s+type="html"[^>]*>"#
            var contentStart: Int?
            var contentEndOffset = 0
            if let re = regex(openerPattern), let m = re.firstMatch(in: entry, options: [], range: NSRange(location: 0, length: (entry as NSString).length)) {
                contentStart = m.range.location
                contentEndOffset = NSMaxRange(m.range)
            } else if let re = regex(#"<content[^>]*>"#), let m = re.firstMatch(in: entry, options: [], range: NSRange(location: 0, length: (entry as NSString).length)) {
                contentStart = m.range.location
                contentEndOffset = NSMaxRange(m.range)
            }
            guard let contentStartOffset = contentStart else { continue }
            let prefix = (entry as NSString).substring(to: contentStartOffset)
            let hrefMatch = prefix.contains("href=\"\(pageURL)\"") ||
                (firstGroup(#"<title[^>]*>\s*([^<]+?)\s*</title>"#, in: entry).map { $0 == tag } ?? false)
            guard hrefMatch else { continue }
            let ns = entry as NSString
            let restRange = NSRange(location: contentEndOffset, length: ns.length - contentEndOffset)
            let stopRange = ns.range(of: "</content>", options: [], range: restRange)
            guard stopRange.location != NSNotFound else { continue }
            let rawHTML = ns.substring(with: NSRange(location: contentEndOffset, length: stopRange.location - contentEndOffset))
            let html = entities(rawHTML)
            // Order matches upstream notesFromFeed: <li> -> "\n• ", <h1-6> -> "\n## ", closings/br -> "\n", then _readable.
            let step1 = replaceAll(#"<li\b[^>]*>"#, in: html, with: "\n• ")
            let step2 = replaceAll(#"<h[1-6]\b[^>]*>"#, in: step1, with: "\n## ")
            let step3 = replaceAll(#"</(?:li|p|h[1-6]|div)>|<br\s*/?>"#, in: step2, with: "\n")
            return readable(step3)
        }
        return ""
    }

    /// Extract stable version tag from GitHub release page HTML `<title>` (e.g. `Release v9.9.9 · ...`).
    static func tagFromHTMLTitle(_ html: String) -> String? {
        guard let rawTitle = firstGroup(#"(?is)<title[^>]*>(.*?)</title>"#, in: html) else { return nil }
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if let tag = firstGroup(#"[vV]?\d{1,9}\.\d{1,9}\.\d{1,9}(?![\d.])"#, in: title, group: 0), tagParts(tag) != nil {
            return tag
        }
        return nil
    }
}
