import XCTest
import ALHCore
import ALHSystem

private final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    func inc() { lock.lock(); value += 1; lock.unlock() }
}

final class ALHSystemTests: XCTestCase {
    private let repo = "QuinnTangO/QingTang-ALH-iOS"

    private func makeSettings(accept: Bool = true) -> (SettingsStore, UserDefaults, String) {
        let suite = "alh.xctest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = SettingsStore(defaults: defaults)
        store.muteUpdates = false
        if accept { store.markDisclaimerAccepted() }
        return (store, defaults, suite)
    }

    private func http(_ url: URL, _ status: Int, headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    private func json(tag: String, body: String, assets: [[String: Any]]) -> Data {
        let d: [String: Any] = ["tag_name": tag, "body": body, "assets": assets, "draft": false, "prerelease": false]
        return try! JSONSerialization.data(withJSONObject: d)
    }

    @MainActor
    func testUpdateAvailableAndWhitelistAndNonIPA() async throws {
        let (settings, defaults, suite) = makeSettings()
        defer { defaults.removePersistentDomain(forName: suite) }
        let ipa = "https://github.com/\(repo)/releases/download/v9.9.9/x.ipa"
        let s = UpdateService(currentVersion: "0.2.0", settings: settings) { url, flag in
            XCTAssertFalse(flag)
            let assets: [[String: Any]] = [
                ["name": "x.ipa", "browser_download_url": ipa, "state": "uploaded", "size": 100],
                ["name": "a.txt", "browser_download_url": "https://github.com/\(self.repo)/releases/download/v9.9.9/a.txt"],
            ]
            return (self.json(tag: "v9.9.9", body: "## 标题\n- 一条", assets: assets), self.http(url, 200))
        }
        let r = await s.checkManually()
        guard case .updateAvailable(let info, let dl, let mirror, _) = r else {
            return XCTFail("expected updateAvailable, got \(r)")
        }
        XCTAssertEqual(dl, ipa)
        XCTAssertEqual(mirror, "https://gh-proxy.com/\(ipa)")
        XCTAssertEqual(info.tagName, "v9.9.9")
        XCTAssertTrue(s.hasNewVersion && !s.isChecking)
        XCTAssertTrue(s.bannerText.contains("有新版本"))

        // Non-.ipa release rejected
        let noIPA = UpdateService(currentVersion: "0.2.0", settings: settings) { url, _ in
            (self.json(tag: "v9.9.9", body: "x", assets: [["name": "a.apk", "browser_download_url": "https://github.com/\(self.repo)/releases/download/v9.9.9/a.apk"]]), self.http(url, 200))
        }
        guard case .failed = await noIPA.checkManually() else { return XCTFail("non-ipa should fail") }

        // Malicious host .ipa rejected
        let evil = UpdateService(currentVersion: "0.2.0", settings: settings) { url, _ in
            (self.json(tag: "v9.9.9", body: "x", assets: [["name": "x.ipa", "browser_download_url": "https://evil.example/x.ipa"]]), self.http(url, 200))
        }
        guard case .failed = await evil.checkManually() else { return XCTFail("evil host ipa should fail") }

        // Older/same version upToDate
        let older = UpdateService(currentVersion: "0.2.0", settings: settings) { url, _ in
            (self.json(tag: "v0.1.0", body: "x", assets: [["name": "x.ipa", "browser_download_url": ipa]]), self.http(url, 200))
        }
        let rOlder = await older.checkManually()
        XCTAssertEqual(rOlder, .upToDate(currentVersion: "0.2.0"))
    }

    @MainActor
    func testFallbackAtomAndHTMLTitle() async throws {
        let (settings, defaults, suite) = makeSettings()
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = """
        <feed><entry><title>v9.9.9</title>
        <link href="https://github.com/\(repo)/releases/tag/v9.9.9"/>
        <published>2025-12-20T00:00:00Z</published>
        <content type="html">&lt;p&gt;修复&lt;/p&gt;&lt;ul&gt;&lt;li&gt;优化&lt;/li&gt;&lt;/ul&gt;</content></entry></feed>
        """
        let s = UpdateService(currentVersion: "0.2.0", settings: settings) { url, _ in
            if url.host == "api.github.com" { throw URLError(.cannotFindHost) }
            if url.path.hasSuffix("releases/latest") {
                return (Data(), self.http(url, 302, headers: ["Location": "https://github.com/\(self.repo)/releases/tag/v9.9.9"]))
            }
            if url.path.hasSuffix(".atom") { return (feed.data(using: .utf8)!, self.http(url, 200)) }
            return (Data(), self.http(url, 404))
        }
        guard case .updateAvailable(let info, let dl, _, _) = await s.checkManually() else {
            return XCTFail("expected fallback updateAvailable")
        }
        XCTAssertEqual(info.tagName, "v9.9.9")
        XCTAssertTrue(info.body.contains("修复") && info.body.contains("• 优化"))
        XCTAssertTrue(dl.hasSuffix(".ipa"))

        let htmlS = UpdateService(currentVersion: "0.2.0", settings: settings) { url, _ in
            if url.path.hasSuffix("releases/latest") {
                return ("<title>v8.8.8</title>".data(using: .utf8)!, self.http(url, 200))
            }
            return (Data(), self.http(url, 404))
        }
        guard case .updateAvailable(let info2, _, _, _) = await htmlS.checkManually() else {
            return XCTFail("expected HTML title fallback updateAvailable")
        }
        XCTAssertEqual(info2.tagName, "v8.8.8")
    }

    @MainActor
    func testMuteAgreementAndCacheRules() async throws {
        XCTAssertEqual(UpdateService.checkInterval, 2 * 3600)
        XCTAssertEqual(UpdateService.maxResponseBytes, 1_048_576)
        let (settings, defaults, suite) = makeSettings(accept: false)
        defer { defaults.removePersistentDomain(forName: suite) }
        let callsBox = CounterBox()
        let s = UpdateService(currentVersion: "0.2.0", settings: settings) { url, _ in
            callsBox.inc()
            return (self.json(tag: "v9.9.9", body: "x", assets: []), self.http(url, 200))
        }
        s.startIfNeeded()
        s.appEnteredForeground()
        _ = await s.checkQuietly(reason: "t")
        guard case .failed = await s.checkManually() else { return XCTFail("manual blocked before disclaimer") }
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(callsBox.count, 0)

        settings.markDisclaimerAccepted()
        settings.muteUpdates = true
        s.stop()
        s.startIfNeeded()
        _ = await s.checkQuietly(reason: "t2")
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(callsBox.count, 0)
        _ = await s.checkManually()
        XCTAssertEqual(callsBox.count, 1)

        // Cache round-trip & corruption
        s.saveReleaseCache(ReleaseInfo(tagName: "v9.9.9", versionName: "9.9.9", body: "第一条\n第二条", publishedAt: "", assetURLs: []))
        let fresh = UpdateService(currentVersion: "0.2.0", settings: settings) { _, _ in
            XCTFail("no network expected on cached restore")
            throw URLError(.cancelled)
        }
        XCTAssertEqual(fresh.loadCachedRelease()?.tagName, "v9.9.9")
        XCTAssertEqual(fresh.loadCachedRelease()?.assetURLs, [])
        settings.releaseAnnouncementCache = "not-json"
        XCTAssertNil(fresh.loadCachedRelease())

        // 64000 cap
        s.saveReleaseCache(ReleaseInfo(tagName: "v9.9.9", versionName: "9.9.9", body: String(repeating: "好", count: 40_000), publishedAt: "", assetURLs: []))
        XCTAssertLessThanOrEqual(settings.releaseAnnouncementCache.count, 64_000)
    }

    @MainActor
    func testReadablePreviewAndCap() throws {
        var acc = BoundedBodyAccumulator()
        XCTAssertNoThrow(try acc.append(Data(count: 1_048_576)))
        XCTAssertThrowsError(try acc.append(Data(count: 1)))
        XCTAssertEqual(UpdateService.previewText("## 一\n• 二 · 三\n普通\n尾"), "一\n二  三\n普通\n尾")
        XCTAssertEqual(UpdateService.readableBody("- a\n- b\n安装\n忽略\n## 后"), "• a\n• b\n## 后")
        XCTAssertEqual(UpdateService.readableBody("**粗体** `码` [链](https://x.example)"), "粗体 码 链")
    }

    func testLogSanitizerAndExporter() throws {
        XCTAssertFalse(LogSanitizer.isSafe("/var/mobile/a.png"))
        XCTAssertFalse(LogSanitizer.isSafe("https://example.com/?a=1"))
        XCTAssertFalse(LogSanitizer.isSafe("13800138000"))
        XCTAssertFalse(LogSanitizer.isSafe("密码: abc"))
        XCTAssertTrue(LogSanitizer.isSafe("补帧完成:新增 165 帧"))
        XCTAssertEqual(LogSanitizer.sanitize("补帧完成:新增 1 帧\n姓名：张三\n耗时 2 秒"), "补帧完成:新增 1 帧\n耗时 2 秒")
        let stamp = "[01:02:03.456] "
        let mixed = "\(stamp)正常参数 4x\n\(stamp)token=secret123\norphan line\n\(stamp)未写完的最后一行"
        XCTAssertEqual(LogSanitizer.filterStoredExport(mixed), "\(stamp)正常参数 4x\n")

        let marker = "exportmarkerfixedtextok"
        LogStore.shared.log(marker)
        LogStore.shared.log("password=\(marker) /private/var/mobile/x.mp4")
        let cleanURL = try LogExporter.writeSanitizedCopy()
        let cleanText = try String(contentsOf: cleanURL, encoding: .utf8)
        XCTAssertTrue(cleanText.contains(marker))
        XCTAssertFalse(cleanText.contains("password="))
        try? FileManager.default.removeItem(at: cleanURL)

        let fullURL = try LogExporter.writeFullExportCopy()
        let fullText = try String(contentsOf: fullURL, encoding: .utf8)
        XCTAssertTrue(fullText.contains("password=\(marker)"))
        try? FileManager.default.removeItem(at: fullURL)
    }

    func testCacheManagerRules() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("CMTest-\(UUID().uuidString)")
        try fm.createDirectory(at: root.appendingPathComponent("Caches/sub"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("tmp"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("logs"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try Data(count: 100).write(to: root.appendingPathComponent("Caches/src_a.bin"))
        let sub = root.appendingPathComponent("Caches/vid_1")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data(count: 30).write(to: sub.appendingPathComponent("a.yuv"))
        try Data(count: 40).write(to: root.appendingPathComponent("logs/src_log.bin"))
        try Data(count: 20).write(to: root.appendingPathComponent("ncnn_pipe_AABBCCDDEEFF.bin"))
        try Data(count: 99).write(to: root.appendingPathComponent("ncnn_pipe_model.bin"))

        let cm = CacheManager(rootDirectory: root)
        // src_a (100) + vid_1/a.yuv (30) + pipe (20) = 150
        XCTAssertEqual(cm.usageBytes(), 150)

        let old = root.appendingPathComponent("tmp/upx_old.bin")
        try Data(count: 11).write(to: old)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: old.path)
        let fresh = root.appendingPathComponent("tmp/upx_new.bin")
        try Data(count: 12).write(to: fresh)
        cm.cleanStaleOnLaunch()
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        XCTAssertTrue(fm.fileExists(atPath: fresh.path))

        let freed = cm.clearTemporaryFiles()
        XCTAssertEqual(freed, 150 + 12)
        XCTAssertEqual(cm.usageBytes(), 0)
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("logs/src_log.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("ncnn_pipe_model.bin").path))
        XCTAssertEqual(CacheManager.sizeText(1536), "1.5KB")
        XCTAssertEqual(CacheManager.sizeText(1_048_576), "1MB")
    }
}
