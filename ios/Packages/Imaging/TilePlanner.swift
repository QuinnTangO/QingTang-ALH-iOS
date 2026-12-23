// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import CoreGraphics

public struct TileRect: Equatable, Sendable {
    public var origin: CGPoint
    public var size: CGSize
}

public enum TilePlanner {
    /// 按 tileSize + overlap 切分；最后一列/行贴边取满块，避免细窄块与漏边。
    /// 相邻块间距不超过 tileSize - overlap，配合「裁边 overlap/2」可无缝拼接。
    public static func plan(imageSize: CGSize, tileSize: Int, overlap: Int) -> [TileRect] {
        let width = Int(imageSize.width)
        let height = Int(imageSize.height)
        let step = max(1, tileSize - overlap)
        func origins(_ length: Int) -> [Int] {
            if length <= tileSize { return [0] }
            var values: [Int] = []
            var x = 0
            while x + tileSize < length {
                values.append(x)
                x += step
            }
            let last = length - tileSize
            if values.last != last { values.append(last) }
            return values
        }
        let xs = origins(width)
        let ys = origins(height)
        var rects: [TileRect] = []
        for y in ys {
            for x in xs {
                rects.append(TileRect(origin: CGPoint(x: x, y: y),
                                      size: CGSize(width: min(tileSize, width - x),
                                                   height: min(tileSize, height - y))))
            }
        }
        return rects
    }
}
