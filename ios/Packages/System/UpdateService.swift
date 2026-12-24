// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import Combine
import ALHCore

private final class RedirectPolicyDelegate: NSObject, URLSessionTaskDelegate {
    let followRedirects: Bool
    init(followRedirects: Bool) { self.followRedirects = followRedirects }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard followRedirects else {
            completionHandler(nil)
            return
        }
        guard let url = request.url,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              host == "github.com" || host == "api.github.com" else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

@MainActor
public final class UpdateService: ObservableObject {
    public static let shared = UpdateService()

    public static let checkInterval: TimeInterval = 2 * 3600
    public static let maxCacheCharacters = 64_000
    public static let maxResponseBytes = 1_048_576
    public static let requestTimeout: TimeInterval = 4
    public static let apiTimeout: TimeInterval = 5
    public static let fallbackTimeout: TimeInterval = 7
    public static let mirrorBase = "https://gh-proxy.com/"

    @Published public private(set) var isChecking: Bool = false
    @Published public private(set) var hasNewVersion: Bool = false
    @Published public private(set) var latestTag: String? = nil
    @Published public private(set) var bannerText: String = ""

    public let repoOwnerRepo: String
    public let currentVersion: String
    private let settings: SettingsStore
    private let fetcher: @Sendable (URL, Bool) async throws -> (Data, HTTPURLResponse)
    private var timer: Timer?
    private var lastCheckAt: Date?
    private var isStarted = false
    private var inBackground = false
    private var inFlight: Task<UpdateCheckResult, Never>?
    private var activeRunID: UUID?

    public init(repoOwnerRepo: String = "QuinnTangO/QingTang-ALH-iOS",
                currentVersion: String = AppIdentity.version,
                settings: SettingsStore = .shared,
                fetcher: (@Sendable (URL, Bool) async throws -> (Data, HTTPURLResponse))? = nil) {
        self.repoOwnerRepo = repoOwnerRepo
        self.currentVersion = currentVersion
        self.settings = settings
        self.fetcher = fetcher ?? Self.makeDefaultFetcher()
        // Restore cached announcement locally without restoring any download target.
        if let cached = loadCachedRelease() {
            latestTag = cached.tagName
            if ReleaseText.isNewer(candidate: cached.tagName, than: currentVersion) {
                hasNewVersion = true
                bannerText = "有新版本 \(cached.versionName)"
            }
        }
    }

    public nonisolated static func previewText(_ notes: String) -> String {
        ReleaseText.preview(notes)
    }

    public nonisolated static func readableBody(_ body: String) -> String {
        ReleaseText.readable(body)
    }

    public nonisolated static func isVersionNewer(_ candidate: String, than current: String) -> Bool {
        ReleaseText.isNewer(candidate: candidate, than: current)
    }

    /// Strict GitHub asset URL whitelist: HTTPS github.com, configured repo releases/download/<tag>/<name>.ipa.
    public nonisolated static func isAllowedDownloadURL(_ urlString: String, repo: String = "QuinnTangO/QingTang-ALH-iOS") -> Bool {
        guard let comps = URLComponents(string: urlString),
              comps.scheme?.lowercased() == "https",
              comps.host?.lowercased() == "github.com",
              comps.port == nil || comps.port == 443,
              comps.user == nil, comps.password == nil,
              comps.query == nil, comps.fragment == nil else { return false }
        let prefix = "/\(repo)/releases/download/"
        let lowerPath = comps.path.lowercased()
        guard comps.path.hasPrefix(prefix), !lowerPath.contains("%2f"), !comps.path.contains("..") else { return false }
        let rest = String(comps.path.dropFirst(prefix.count))
        let pieces = rest.split(separator: "/", omittingEmptySubsequences: false)
        guard pieces.count == 2, !pieces[0].isEmpty, !pieces[1].isEmpty else { return false }
        let file = pieces[1].lowercased()
        return file.hasSuffix(".ipa") && file.count > 4
    }

    // MARK: - Scheduling & state

    public func startIfNeeded() {
        guard !settings.muteUpdates, !settings.needsDisclaimer else { return }
        if !isStarted {
            isStarted = true
            scheduleTimer()
        }
        if isDueForCheck() {
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.checkQuietly(reason: "launch")
            }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        isStarted = false
        inFlight?.cancel()
        inFlight = nil
        activeRunID = nil
        isChecking = false
    }

    public func appEnteredForeground() {
        inBackground = false
        guard !settings.muteUpdates, !settings.needsDisclaimer else { return }
        if isDueForCheck() {
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.checkQuietly(reason: "foreground")
            }
        }
    }

    public func appEnteredBackground() {
        inBackground = true
    }

    private func scheduleTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.inBackground else { return }
                _ = await self.checkQuietly(reason: "timer")
            }
        }
    }

    private func isDueForCheck() -> Bool {
        guard let last = lastCheckAt else { return true }
        return Date().timeIntervalSince(last) >= Self.checkInterval
    }

    // MARK: - Public check APIs

    public func checkManually() async -> UpdateCheckResult {
        // Upstream main.dart: manual check ignores muteUpdates but never bypasses agreement.
        guard !settings.needsDisclaimer else {
            return .failed("请先阅读并同意用户协议后再检查更新")
        }
        return await runNetworkCheck()
    }

    public func checkQuietly(reason: String) async -> UpdateCheckResult {
        guard !settings.muteUpdates, !settings.needsDisclaimer else {
            return .upToDate(currentVersion: currentVersion)
        }
        return await runNetworkCheck()
    }

    private func runNetworkCheck() async -> UpdateCheckResult {
        if let task = inFlight { return await task.value }
        lastCheckAt = Date()
        isChecking = true
        let runID = UUID()
        activeRunID = runID
        let task = Task { @MainActor [weak self] () -> UpdateCheckResult in
            guard let self else { return .failed("已取消") }
            defer {
                if self.activeRunID == runID {
                    self.isChecking = false
                    self.inFlight = nil
                }
            }
            do {
                let primary: UpdateCheckResult = try await withTimeoutGroup(seconds: Self.apiTimeout) {
                    try await self.fetchPrimary()
                }
                return primary
            } catch {
                if let releaseErr = error as? UpdateFetchError,
                   case .releaseRejected(let message) = releaseErr {
                    return .failed(message)
                }
            }
            do {
                return try await withTimeoutGroup(seconds: Self.fallbackTimeout) {
                    try await self.fetchFallback()
                }
            } catch is CancellationError {
                return .failed("检查更新已取消")
            } catch {
                return .failed("检查更新失败，请稍后重试")
            }
        }
        inFlight = task
        return await task.value
    }

    // MARK: - Cache

    public func cachedAnnouncementText() -> String {
        loadCachedRelease()?.body ?? ""
    }

    public func loadCachedRelease() -> ReleaseInfo? {
        let raw = settings.releaseAnnouncementCache
        guard !raw.isEmpty, raw.count <= Self.maxCacheCharacters, raw.utf16.count <= Self.maxCacheCharacters else { return nil }
        guard let data = raw.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let parts = ReleaseText.tagParts(tag),
              let rawBody = obj["body"] as? String else { return nil }
        let notes = ReleaseText.readable(rawBody)
        // Upstream fromCache requires non-empty cleaned notes and never restores download URLs.
        guard !notes.isEmpty else { return nil }
        return ReleaseInfo(tagName: tag, versionName: parts.map(String.init).joined(separator: "."),
                           body: notes, publishedAt: "", assetURLs: [])
    }

    public func saveReleaseCache(_ info: ReleaseInfo) {
        var body = info.body
        while !body.isEmpty {
            let json: [String: Any] = ["tag_name": info.tagName, "body": body]
            guard let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]),
                  let raw = String(data: data, encoding: .utf8) else { return }
            if raw.count <= Self.maxCacheCharacters && raw.utf16.count <= Self.maxCacheCharacters {
                settings.releaseAnnouncementCache = raw
                return
            }
            body = String(body.prefix(max(0, body.count - max(64, body.count / 32))))
        }
        let fallback: [String: Any] = ["tag_name": info.tagName, "body": ""]
        if let data = try? JSONSerialization.data(withJSONObject: fallback),
           let raw = String(data: data, encoding: .utf8), raw.count <= Self.maxCacheCharacters {
            settings.releaseAnnouncementCache = raw
        }
    }

    public func clearCacheForTests() {
        settings.releaseAnnouncementCache = ""
        hasNewVersion = false
        latestTag = nil
        bannerText = ""
    }

    // MARK: - Fetch & parse

    private func parseAPIRelease(_ data: Data) throws -> UpdateCheckResult {
        guard data.count <= Self.maxResponseBytes else { throw UpdateFetchError.oversizedBody }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = obj["tag_name"] as? String else {
            throw UpdateFetchError.invalidResponse
        }
        if (obj["draft"] as? Bool) == true || (obj["prerelease"] as? Bool) == true {
            throw UpdateFetchError.invalidResponse
        }
        guard let parts = ReleaseText.tagParts(tag) else { throw UpdateFetchError.invalidResponse }
        let versionName = parts.map(String.init).joined(separator: ".")
        let notes = ReleaseText.readable(obj["body"] as? String ?? "")
        let publishedAt = obj["published_at"] as? String ?? ""
        let assets = obj["assets"] as? [[String: Any]] ?? []
        let allAssetURLs = assets.compactMap { $0["browser_download_url"] as? String }

        let info = ReleaseInfo(tagName: tag, versionName: versionName, body: notes, publishedAt: publishedAt, assetURLs: allAssetURLs)

        // Cache notes (upstream caches announcement notes even when version is not newer).
        if !notes.isEmpty { saveReleaseCache(info) }
        latestTag = tag

        guard ReleaseText.isNewer(candidate: tag, than: currentVersion) else {
            hasNewVersion = false
            bannerText = ""
            return .upToDate(currentVersion: currentVersion)
        }

        // Select only allowlisted github.com .ipa assets; reject non-.ipa or non-GitHub download targets.
        var candidates: [(name: String, url: String)] = []
        for asset in assets {
            guard let urlStr = asset["browser_download_url"] as? String,
                  Self.isAllowedDownloadURL(urlStr, repo: repoOwnerRepo) else { continue }
            if let state = asset["state"] as? String, state != "uploaded" { continue }
            if let size = asset["size"] as? NSNumber, size.int64Value <= 0 { continue }
            let name = (asset["name"] as? String) ?? (urlStr as NSString).lastPathComponent
            candidates.append((name, urlStr))
        }
        // Prefer canonical names if present, else first valid .ipa asset.
        let canonicalNames = ["QingTang-ALH-iOS.ipa", "QingTang-ALH-iOS-\(versionName).ipa"]
        let chosen = canonicalNames.compactMap { n in candidates.first(where: { $0.name == n })?.url }.first
            ?? candidates.first?.url
        guard let downloadURL = chosen else {
            let hasIpaLike = allAssetURLs.contains { ($0 as NSString).pathExtension.lowercased() == "ipa" || $0.lowercased().contains(".ipa") }
            if hasIpaLike {
                throw UpdateFetchError.releaseRejected("安装包下载地址未通过 GitHub 白名单校验")
            }
            throw UpdateFetchError.releaseRejected("该版本暂未包含本端安装包（.ipa），可能仍在发布中")
        }

        hasNewVersion = true
        bannerText = "有新版本 \(versionName)"
        let mirrorURL = Self.mirrorBase + downloadURL
        return .updateAvailable(info, downloadURL: downloadURL, mirrorURL: mirrorURL, summary: ReleaseText.preview(notes))
    }

    private func fetchPrimary() async throws -> UpdateCheckResult {
        let apiURL = URL(string: "https://api.github.com/repos/\(repoOwnerRepo)/releases/latest")!
        let (data, response) = try await fetcher(apiURL, false)
        guard data.count <= Self.maxResponseBytes else { throw UpdateFetchError.oversizedBody }
        guard response.statusCode == 200 else { throw UpdateFetchError.invalidResponse }
        return try parseAPIRelease(data)
    }

    private func isValidReleaseTagLocation(_ location: String) -> String? {
        guard let comps = URLComponents(string: location),
              comps.scheme?.lowercased() == "https",
              comps.host?.lowercased() == "github.com",
              comps.port == nil || comps.port == 443,
              comps.query == nil, comps.fragment == nil else { return nil }
        let prefix = "/\(repoOwnerRepo)/releases/tag/"
        guard comps.path.hasPrefix(prefix) else { return nil }
        let tag = String(comps.path.dropFirst(prefix.count))
        guard !tag.contains("/"), ReleaseText.tagParts(tag) != nil else { return nil }
        return tag
    }

    private func fetchFallback() async throws -> UpdateCheckResult {
        var tag: String?
        var notes = ""
        var publishedAt = ""
        var scrapedIPA: String?

        let latestURL = URL(string: "https://github.com/\(repoOwnerRepo)/releases/latest")!
        if let (data, resp) = try? await fetcher(latestURL, false), data.count <= Self.maxResponseBytes {
            if (300..<400).contains(resp.statusCode) {
                if let loc = headerValue("Location", in: resp) {
                    tag = isValidReleaseTagLocation(loc)
                }
            } else if resp.statusCode == 200, let html = String(data: data, encoding: .utf8) {
                tag = ReleaseText.tagFromHTMLTitle(html)
                scrapedIPA = scrapeIPALinks(html)
            }
        }

        // Atom feed supplies escaped plain-text release notes (and tag if redirect/page didn't).
        let atomURL = URL(string: "https://github.com/\(repoOwnerRepo)/releases.atom")!
        if let (atomData, atomResp) = try? await fetcher(atomURL, false),
           atomResp.statusCode == 200, atomData.count <= Self.maxResponseBytes,
           let feedText = String(data: atomData, encoding: .utf8) {
            if let entry = parseFirstFeedEntry(feedText, preferredTag: tag) {
                if tag == nil { tag = entry.tag }
                if notes.isEmpty { notes = entry.notes }
                if publishedAt.isEmpty { publishedAt = entry.publishedAt }
            }
        }

        guard let finalTag = tag, let parts = ReleaseText.tagParts(finalTag) else {
            throw UpdateFetchError.invalidResponse
        }
        let versionName = parts.map(String.init).joined(separator: ".")
        let info = ReleaseInfo(tagName: finalTag, versionName: versionName, body: notes, publishedAt: publishedAt,
                               assetURLs: scrapedIPA.map { [$0] } ?? [])
        if !notes.isEmpty { saveReleaseCache(info) }
        latestTag = finalTag

        guard ReleaseText.isNewer(candidate: finalTag, than: currentVersion) else {
            hasNewVersion = false
            bannerText = ""
            return .upToDate(currentVersion: currentVersion)
        }
        let downloadURL = scrapedIPA ?? "https://github.com/\(repoOwnerRepo)/releases/download/\(finalTag)/QingTang-ALH-iOS.ipa"
        guard Self.isAllowedDownloadURL(downloadURL, repo: repoOwnerRepo) else {
            throw UpdateFetchError.releaseRejected("安装包下载地址未通过 GitHub 白名单校验")
        }
        hasNewVersion = true
        bannerText = "有新版本 \(versionName)"
        let mirrorURL = Self.mirrorBase + downloadURL
        return .updateAvailable(info, downloadURL: downloadURL, mirrorURL: mirrorURL, summary: ReleaseText.preview(notes))
    }

    private func scrapeIPALinks(_ html: String) -> String? {
        let ns = html as NSString
        guard let re = try? NSRegularExpression(pattern: #"href="([^"]+/releases/download/[^"]+\.ipa)""#) else { return nil }
        let range = NSRange(location: 0, length: ns.length)
        for m in re.matches(in: html, options: [], range: range) {
            let raw = ns.substring(with: m.range(at: 1))
            let full = raw.hasPrefix("https://") ? raw : "https://github.com" + raw
            if Self.isAllowedDownloadURL(full, repo: repoOwnerRepo) { return full }
        }
        return nil
    }

    private func parseFirstFeedEntry(_ text: String, preferredTag: String?) -> (tag: String, notes: String, publishedAt: String)? {
        let chunks = text.components(separatedBy: "<entry>").dropFirst()
        for item in chunks {
            guard let end = item.range(of: "</entry>") else { continue }
            let entry = String(item[item.startIndex..<end.lowerBound])
            let rawTitle = ReleaseText.firstGroup(#"<title[^>]*>\s*([^<]*?)\s*</title>"#, in: entry) ?? ""
            let title = ReleaseText.entities(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
            let link = ReleaseText.firstGroup(#"<link[^>]*href="([^"]+)""#, in: entry) ?? ""
            var candidateTag = ReleaseText.tagParts(title) != nil ? title : nil
            if candidateTag == nil, let fromLink = isValidReleaseTagLocation(link) {
                candidateTag = fromLink
            }
            guard let t = candidateTag else { continue }
            if let preferred = preferredTag, preferred != t { continue }
            let page = "https://github.com/\(repoOwnerRepo)/releases/tag/\(t)"
            let notes = ReleaseText.notesFromFeed(text, pageURL: page, tag: t)
            let published = ReleaseText.firstGroup(#"<published>([^<]+)</published>"#, in: entry)
                ?? ReleaseText.firstGroup(#"<updated>([^<]+)</updated>"#, in: entry) ?? ""
            return (t, notes, published)
        }
        return nil
    }

    private nonisolated func headerValue(_ name: String, in response: HTTPURLResponse) -> String? {
        for (k, v) in response.allHeaderFields {
            if String(describing: k).caseInsensitiveCompare(name) == .orderedSame {
                return String(describing: v)
            }
        }
        return nil
    }

    // MARK: - Default URLSession fetcher (4s request / 5s resource+group timeout, 1 MiB cap, redirect policy)

    public nonisolated static func makeDefaultFetcher() -> @Sendable (URL, Bool) async throws -> (Data, HTTPURLResponse) {
        { url, followRedirects in
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 4
            config.timeoutIntervalForResource = 5
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCache = nil
            config.waitsForConnectivity = false
            let delegate = RedirectPolicyDelegate(followRedirects: followRedirects)
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            defer { session.invalidateAndCancel() }

            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
            req.httpMethod = "GET"
            req.setValue("QingTang-ALH-iOS", forHTTPHeaderField: "User-Agent")
            if url.path.hasSuffix(".atom") {
                req.setValue("application/atom+xml", forHTTPHeaderField: "Accept")
            } else if url.host?.lowercased() == "api.github.com" {
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            }

            let request = req
            return try await withTimeoutGroup(seconds: 5) {
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else { throw UpdateFetchError.invalidResponse }
                guard http.statusCode == 200 else {
                    session.invalidateAndCancel()
                    return (Data(), http)
                }
                var acc = BoundedBodyAccumulator(maxBytes: 1_048_576)
                var chunk = Data()
                chunk.reserveCapacity(65_536)
                for try await byte in bytes {
                    chunk.append(byte)
                    if chunk.count >= 65_536 {
                        try acc.append(chunk)
                        chunk.removeAll(keepingCapacity: true)
                    }
                }
                if !chunk.isEmpty { try acc.append(chunk) }
                return (acc.data, http)
            }
        }
    }
}

private func withTimeoutGroup<T: Sendable>(seconds: TimeInterval,
                                           operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw UpdateFetchError.timedOut
        }
        defer { group.cancelAll() }
        guard let value = try await group.next() else { throw UpdateFetchError.timedOut }
        return value
    }
}
