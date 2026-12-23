// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation

/// 青棠标识与应用信息。
public enum AppIdentity {
    public static let appName = "青棠 ALH"
    public static let maintainerName = "青棠"
    public static let githubHandle = "QuinnTangO"
    public static let githubURL = URL(string: "https://github.com/QuinnTangO")!
    public static let repoURL = URL(string: "https://github.com/QuinnTangO/QingTang-ALH-iOS")!
    public static let upstreamName = "ALH-Pro-Mobile"
    public static let upstreamAuthor = "AlLHHH"
    public static let upstreamURL = URL(string: "https://github.com/AlLHHH/ALH-Pro-Mobile")!

    public static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.0"
    }

    public static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }
}
