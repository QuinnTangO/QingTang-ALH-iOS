// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation

public enum JobState: Equatable, Sendable {
    case idle
    case running(progress: Double, status: String)
    case paused(progress: Double)
    case finished
    case failed(message: String)
}

public enum UpscaleScale: Int, CaseIterable, Sendable {
    case x2 = 2, x3 = 3, x4 = 4
    public var label: String { "\(rawValue)×" }
}

public enum OutputFormat: String, CaseIterable, Sendable {
    case png = "PNG", jpg = "JPG"
}
