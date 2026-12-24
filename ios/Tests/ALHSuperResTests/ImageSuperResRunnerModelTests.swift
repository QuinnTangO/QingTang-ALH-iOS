import XCTest
import ALHCore
import ALHPixel
@testable import ALHSuperRes

final class ImageSuperResRunnerModelTests: XCTestCase {
    private func verify(_ r: ImageSRItemResult, w: Int, h: Int) {
        XCTAssertEqual(r.outputWidth, w)
        XCTAssertEqual(r.outputHeight, h)
        XCTAssertEqual(r.image.width, w)
        XCTAssertEqual(r.image.height, h)
        XCTAssertEqual(r.image.pixels.count, w * h * 4)
        XCTAssertGreaterThanOrEqual(r.tileCount, 1)
        var mn = 255, mx = 0
        for i in stride(from: 0, to: r.image.pixels.count, by: 4) {
            mn = min(mn, Int(r.image.pixels[i]))
            mx = max(mx, Int(r.image.pixels[i]))
        }
        XCTAssertGreaterThan(mx - mn, 10)
        XCTAssertFalse(r.usedModelLabel.isEmpty)
    }

    func testAllFiveModelsCPU() async throws {
        let runner = ImageSuperResRunner(modelRootURL: SRTestSupport.modelRoot(), preferGpu: false)
        let src = SRTestSupport.patternImage(width: 128, height: 128)

        let g2 = try await runner.upscale(src, params: ImageSRParameters(modelIndex: 0, scale: 2, blurMode: 2))
        verify(g2, w: 256, h: 256)
        let g4 = try await runner.upscale(src, params: ImageSRParameters(modelIndex: 0, scale: 4, blurMode: 2))
        verify(g4, w: 512, h: 512)

        let a2 = try await runner.upscale(src, params: ImageSRParameters(modelIndex: 1, scale: 2, blurMode: 2, preferNative4x: false))
        verify(a2, w: 256, h: 256)
        let a4 = try await runner.upscale(src, params: ImageSRParameters(modelIndex: 1, scale: 4, blurMode: 2))
        verify(a4, w: 512, h: 512)

        let l2 = try await runner.upscale(src, params: ImageSRParameters(modelIndex: 2, scale: 2, blurMode: 2))
        verify(l2, w: 256, h: 256)

        let c4 = try await runner.upscale(src, params: ImageSRParameters(modelIndex: 3, scale: 4, blurMode: 2))
        verify(c4, w: 512, h: 512)

        let p4 = try await runner.upscale(src, params: ImageSRParameters(modelIndex: 4, scale: 4, blurMode: 2))
        verify(p4, w: 512, h: 512)
    }

    func testGeneralVideoX2AndGPUPath() async throws {
        let src = SRTestSupport.patternImage(width: 128, height: 128)
        let cpu = ImageSuperResRunner(modelRootURL: SRTestSupport.modelRoot(), preferGpu: false)
        let vid = try await cpu.upscale(src, params: ImageSRParameters(modelIndex: 0, scale: 2, blurMode: 2, isVideoContext: true))
        verify(vid, w: 256, h: 256)

        let gpu = ImageSuperResRunner(modelRootURL: SRTestSupport.modelRoot(), preferGpu: true)
        let g = try await gpu.upscale(src, params: ImageSRParameters(modelIndex: 0, scale: 4, blurMode: 2))
        verify(g, w: 512, h: 512)
    }

    func testMultiTileAndBlurRepairExecution() async throws {
        let cpu = ImageSuperResRunner(modelRootURL: SRTestSupport.modelRoot(), preferGpu: false)
        let big = SRTestSupport.patternImage(width: 400, height: 400, seed: 11)
        let multi = try await cpu.upscale(big, params: ImageSRParameters(modelIndex: 0, scale: 2, blurMode: 2))
        verify(multi, w: 800, h: 800)
        XCTAssertEqual(multi.tileCount, 4)

        let fixed50 = try await cpu.upscale(SRTestSupport.stripeImage(width: 160, height: 160, period: 12), params: ImageSRParameters(modelIndex: 0, scale: 2, blurMode: 3))
        verify(fixed50, w: 320, h: 320)
    }

    func testCuganOddDimensionsAndAlphaRestore() async throws {
        let cpu = ImageSuperResRunner(modelRootURL: SRTestSupport.modelRoot(), preferGpu: false)
        let odd = SRTestSupport.patternImage(width: 131, height: 119, seed: 3)
        let r = try await cpu.upscale(odd, params: ImageSRParameters(modelIndex: 3, scale: 4, blurMode: 2))
        verify(r, w: 524, h: 476)

        var apx = [UInt8](repeating: 200, count: 64 * 64 * 4)
        for i in 0..<(64 * 64) { apx[i * 4 + 3] = i % 64 < 32 ? 0 : 220 }
        let alphaInput = PixelFrame(width: 64, height: 64, pixels: apx)
        let ar = try await cpu.upscale(alphaInput, params: ImageSRParameters(modelIndex: 1, scale: 2, blurMode: 2))
        verify(ar, w: 128, h: 128)
        XCTAssertEqual(ar.image.pixels[3], 0)
        XCTAssertGreaterThanOrEqual(ar.image.pixels[(10 * 128 + 100) * 4 + 3], 200)
    }
}
