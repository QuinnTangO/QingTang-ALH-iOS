// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation

public struct ModelDescriptor: Codable, Identifiable, Sendable {
    public var id: String
    public var version: String
    public var scale: Int
    public var tileSize: Int?
    public var overlap: Int?
    public var checksumSHA256: String?
    public var license: String
    public var sizeMB: Double?
    public var note: String?

    public init(id: String, version: String, scale: Int, tileSize: Int? = nil,
                overlap: Int? = nil, checksumSHA256: String? = nil,
                license: String, sizeMB: Double? = nil, note: String? = nil) {
        self.id = id; self.version = version; self.scale = scale
        self.tileSize = tileSize; self.overlap = overlap
        self.checksumSHA256 = checksumSHA256; self.license = license
        self.sizeMB = sizeMB; self.note = note
    }
}

public enum BuiltinModels {
    /// MVP 默认模型：Real-ESRGAN general-x4v3（dn=0.5），输入 256、4 倍放大。
    /// overlap 80 配合每块裁边 40 实现无缝拼接（感受野半径约 34px）。
    public static let generalX4V3 = ModelDescriptor(
        id: "realesrgan-general-x4v3", version: "160fa0a", scale: 4,
        tileSize: 256, overlap: 80,
        checksumSHA256: "4391bfe9a533849ac5d558633a25210d94b630c0d2dae5552b35f1ba47feca5e",
        license: "BSD-3-Clause", sizeMB: 2.5,
        note: "Real-ESRGAN general-x4v3，ANE 优先")
    public static let all: [ModelDescriptor] = [generalX4V3]
}
