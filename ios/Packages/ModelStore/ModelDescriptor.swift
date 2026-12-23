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
    /// MVP 默认模型，quinn 定版包到后接入 .mlpackage 并补 checksum。
    public static let generalX4V3 = ModelDescriptor(
        id: "realesrgan-general-x4v3", version: "待定版", scale: 4,
        tileSize: 256, license: "BSD-3", sizeMB: 2.5,
        note: "Real-ESRGAN general-x4v3，100% ANE（quinn 基准）")
    public static let all: [ModelDescriptor] = [generalX4V3]
}
