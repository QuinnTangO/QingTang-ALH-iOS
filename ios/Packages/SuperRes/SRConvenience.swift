import Foundation
import ALHPixel

public extension ImageSuperResRunner {
    static func estimateEdge(_ image: PixelFrame) -> EdgeStats {
        BlurPreScalePolicy.estimateEdge(image)
    }

    static func estimateEdge(gray: [UInt8], width: Int, height: Int) -> EdgeStats {
        BlurPreScalePolicy.estimateEdge(gray: gray, width: width, height: height)
    }

    static func fitOutputSize(srcW: Int, srcH: Int, scale: Double) -> BlurPreScalePolicy.FitResult {
        BlurPreScalePolicy.fitOutputSize(srcW: srcW, srcH: srcH, scale: scale)
    }

    static func planBlur(srcW: Int, srcH: Int, requestedScale: Double, mode: BlurRepairMode, edgeWidth: Double) -> BlurPlan {
        BlurPreScalePolicy.plan(srcW: srcW, srcH: srcH, requestedScale: requestedScale, mode: mode, edgeWidth: edgeWidth)
    }
}
