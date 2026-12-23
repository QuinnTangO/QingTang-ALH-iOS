// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import CoreGraphics

public struct TileRect: Equatable, Sendable {
    public var origin: CGPoint
    public var size: CGSize
}

public enum TilePlanner {
    /// 按 tileSize + overlap 切分，边缘 tile 收缩到图像边界。
    public static func plan(imageSize: CGSize, tileSize: Int, overlap: Int) -> [TileRect] {
        let step = max(1, tileSize - overlap)
        var rects: [TileRect] = []
        var y = 0
        while y < Int(imageSize.height) {
            var x = 0
            while x < Int(imageSize.width) {
                let w = min(tileSize, Int(imageSize.width) - x)
                let h = min(tileSize, Int(imageSize.height) - y)
                rects.append(TileRect(origin: CGPoint(x: x, y: y), size: CGSize(width: w, height: h)))
                if x + tileSize >= Int(imageSize.width) { break }
                x += step
            }
            if y + tileSize >= Int(imageSize.height) { break }
            y += step
        }
        return rects
    }
}
