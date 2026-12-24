#if os(iOS)
// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import UIKit

public enum ImageProcessing {
    /// 方向归一化：把 EXIF orientation 烘焙进像素，后续 tile 按像素坐标处理。
    public static func normalized(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    /// 占位拼接/缩放：模型接入前用系统插值放大到目标尺寸，仅联调链路。
    public static func resized(_ image: UIImage, scale: Int) -> UIImage {
        let target = CGSize(width: image.size.width * CGFloat(scale),
                            height: image.size.height * CGFloat(scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

#endif
