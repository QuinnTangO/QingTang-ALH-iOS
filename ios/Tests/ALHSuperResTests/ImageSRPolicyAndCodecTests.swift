import XCTest
import CoreGraphics
import ImageIO
import ALHCore
import ALHPixel
@testable import ALHSuperRes

final class ImageSRPolicyAndCodecTests: XCTestCase {
    func testModelCatalogMatchesUpstream() {
        let all = SRModelCatalog.all
        XCTAssertEqual(all.count, 5)
        let expectedKeys = [
            "general-x4v3",
            "animevideov3",
            "lsdir-r3",
            SRTestSupport.hexString("637567616e2d757034782d64656e6f6973653378"),
            SRTestSupport.hexString("7265616c65737267616e2d7834706c7573"),
        ]
        XCTAssertEqual(all.map(\.key), expectedKeys)
        XCTAssertEqual(all.map(\.menuName), ["通用", "动漫", "细节", "高清", "超高清"])
        XCTAssertEqual(all.map(\.detail), [
            "realesr-general-x4v3",
            "realesr-animevideov3",
            "4xLSDIRCompactR3",
            "Real-CUGAN up4x-denoise3x",
            "Real-ESRGAN x4plus",
        ])
        let badPrefix = "{{" + "SECRET"
        for m in all {
            XCTAssertEqual(m.nativeScale, 4)
            XCTAssertFalse(m.key.contains(badPrefix))
            XCTAssertFalse(m.detail.contains(badPrefix))
        }
        XCTAssertEqual(Set(SRModelCatalog.blurMenuOptions().map(\.value)), Set([0, 2, 3, 4, 5]))
        XCTAssertEqual(BlurRepairMode.from(settingsValue: 1), .auto)
        XCTAssertEqual(BlurRepairMode.from(settingsValue: 4), .fixed25)
        XCTAssertEqual(ImageEncoder.defaultJpegQuality, 92)
    }

    func testParametersFromSettingsStore() {
        let s = SettingsStore.shared
        let p = ImageSRParameters(settings: s)
        XCTAssertTrue([2, 3, 4].contains(p.scale))
        XCTAssertTrue((0...4).contains(p.modelIndex))
        XCTAssertFalse(p.preferNative4x)
        XCTAssertFalse(p.isVideoContext)
    }

    func testBlurEdgeEstimateAndPlan() {
        let sharp = SRTestSupport.stripeImage(width: 256, height: 256, period: 4)
        let blurred = SRTestSupport.boxBlur(SRTestSupport.stripeImage(width: 256, height: 256, period: 16), radius: 5)
        let flat = BlurPreScalePolicy.estimateEdge(PixelFrame(fillingRGBA: (120, 120, 120, 255), width: 128, height: 128))
        XCTAssertEqual(flat.edgeWidth, 0)

        let se = BlurPreScalePolicy.estimateEdge(sharp)
        let be = BlurPreScalePolicy.estimateEdge(blurred)
        XCTAssertLessThan(se.edgeWidth, BlurPreScalePolicy.mildEdgeThresholdPx)
        XCTAssertGreaterThan(be.edgeWidth, se.edgeWidth)
        XCTAssertGreaterThanOrEqual(be.edgeWidth, BlurPreScalePolicy.mildEdgeThresholdPx)

        let sp = BlurPreScalePolicy.plan(srcW: 256, srcH: 256, requestedScale: 4, mode: .auto, edgeWidth: se.edgeWidth)
        XCTAssertFalse(sp.applyPreScale)
        XCTAssertEqual(sp.preScale, 1.0)
        let bp = BlurPreScalePolicy.plan(srcW: 256, srcH: 256, requestedScale: 4, mode: .auto, edgeWidth: be.edgeWidth)
        XCTAssertTrue(bp.applyPreScale)
        XCTAssertLessThan(bp.preScale, 1.0)
        XCTAssertEqual(bp.step1ModelWidth, bp.preScaleInputWidth * 4)

        for (mode, expected) in [(BlurRepairMode.fixed50, 0.5), (.fixed25, 0.25), (.fixed75, 0.75)] {
            let p = BlurPreScalePolicy.plan(srcW: 256, srcH: 200, requestedScale: 2, mode: mode, edgeWidth: 0)
            XCTAssertEqual(p.preScale, expected, accuracy: 1e-12)
            XCTAssertTrue(p.applyPreScale)
        }
        let off = BlurPreScalePolicy.plan(srcW: 256, srcH: 200, requestedScale: 2, mode: .off, edgeWidth: 8)
        XCTAssertFalse(off.applyPreScale)
        XCTAssertEqual(off.outputWidth, 512)
    }

    func testFitOutputSizeLimits() {
        let normal = BlurPreScalePolicy.fitOutputSize(srcW: 1000, srcH: 500, scale: 2)
        XCTAssertEqual(normal.width, 2000)
        XCTAssertEqual(normal.height, 1000)
        XCTAssertFalse(normal.capped)

        let capped = BlurPreScalePolicy.fitOutputSize(srcW: 12000, srcH: 6000, scale: 4)
        XCTAssertTrue(capped.capped)
        XCTAssertEqual(capped.width, 4096)
        XCTAssertEqual(capped.desiredWidth, 48000)
        XCTAssertLessThan(capped.height, capped.desiredHeight)
        XCTAssertLessThanOrEqual(Int64(capped.width * capped.height), BlurPreScalePolicy.maxOutputPixels)
        XCTAssertEqual(BlurPreScalePolicy.effectiveScale(srcW: 6000, srcH: 1000, scale: 4), 1.0)
    }

    func testPreviewBlurPlan() {
        let runner = ImageSuperResRunner(modelRootURL: SRTestSupport.modelRoot(), preferGpu: false)
        let sharp = SRTestSupport.stripeImage(width: 256, height: 256, period: 4)
        let s = runner.previewBlurPlan(sharp, params: ImageSRParameters(modelIndex: 0, scale: 2, blurMode: 0))
        XCTAssertEqual(s.preScale, 1.0)
        XCTAssertEqual(s.plannedWidth, 512)
        XCTAssertEqual(s.plannedHeight, 512)
        XCTAssertFalse(s.qualityLevel.isEmpty)
    }

    func testFeatherBlendWeightsAndContinuity() {
        let cw = 100, ch = 30
        var canvas = [UInt8](repeating: 255, count: cw * ch * 4)
        func ideal(_ x: Int, _ y: Int) -> UInt8 {
            UInt8(min(255, max(0, Int((40.0 + 0.3 * Double(x) + 0.2 * Double(y)).rounded(.toNearestOrAwayFromZero)))))
        }
        for y in 0..<ch {
            for x in 0..<60 {
                let i = (y * cw + x) * 4
                let v = ideal(x, y)
                canvas[i] = v; canvas[i + 1] = v; canvas[i + 2] = v
            }
        }
        let tx0 = 40, tx1 = 100, seamX = 50
        let oldLeft = SRTestSupport.extractRect(canvas, canvasWidth: cw, x: tx0, y: 0, w: seamX - tx0, h: ch)
        for y in 0..<ch {
            for x in tx0..<tx1 {
                let i = (y * cw + x) * 4
                let v = ideal(x, y)
                canvas[i] = v; canvas[i + 1] = v; canvas[i + 2] = v
            }
        }
        SRTileFeather.blendFeather(pixels: &canvas, canvasWidth: cw, canvasHeight: ch, tx0: tx0, ty0: 0, tx1: tx1, ty1: ch, seamX: seamX, seamY: 0, oldTop: nil, oldLeft: oldLeft)
        for y in 0..<ch {
            for x in 0..<cw {
                XCTAssertLessThanOrEqual(abs(Int(canvas[(y * cw + x) * 4]) - Int(ideal(x, y))), 1)
            }
        }
        let den = Float(seamX - tx0)
        for x in tx0..<(seamX) {
            let wgt = (Float(x) + 0.5 - Float(tx0)) / den
            XCTAssertGreaterThan(wgt, 0)
            XCTAssertLessThan(wgt, 1)
            XCTAssertEqual(Double(wgt + (1 - wgt)), 1.0, accuracy: 1e-6)
        }
    }

    func testComposeCuganResidualFormula() {
        let raw = [Float](repeating: 0.25, count: 4) + [Float](repeating: 0.5, count: 4) + [Float](repeating: 0.75, count: 4)
        let res = [Float](repeating: 0.5, count: 64) + [Float](repeating: -1.0, count: 64) + [Float](repeating: 1.0, count: 64)
        let out = ImageSuperResRunner.composeCuganResidual(rawPlanes: raw, rawWidth: 2, rawHeight: 2, residual: res, residualWidth: 8, residualHeight: 8)
        XCTAssertEqual(out.width, 8)
        XCTAssertEqual(out.height, 8)
        XCTAssertEqual(out.pixels[0], 191)
        XCTAssertEqual(out.pixels[1], 0)
        XCTAssertEqual(out.pixels[2], 255)
        XCTAssertEqual(out.pixels[3], 255)
    }

    func testExifOrientationsAllEight() {
        let src = SRTestSupport.cornerImage()
        for exif in 1...8 {
            let out = ImageCodec.applyExifOrientation(src, exifOrientation: exif)
            let swap = exif >= 5
            XCTAssertEqual(out.width, swap ? 20 : 40)
            XCTAssertEqual(out.height, swap ? 40 : 20)

            // Independent forward mapping from EXIF specification.
            var filled = [Bool](repeating: false, count: out.width * out.height)
            for sy in 0..<20 {
                for sx in 0..<40 {
                    let dx: Int, dy: Int
                    switch exif {
                    case 1: dx = sx; dy = sy
                    case 2: dx = 39 - sx; dy = sy
                    case 3: dx = 39 - sx; dy = 19 - sy
                    case 4: dx = sx; dy = 19 - sy
                    case 5: dx = sy; dy = sx
                    case 6: dx = 19 - sy; dy = sx
                    case 7: dx = 19 - sy; dy = 39 - sx
                    default: dx = sy; dy = 39 - sx
                    }
                    let idx = dy * out.width + dx
                    XCTAssertFalse(filled[idx])
                    filled[idx] = true
                    XCTAssertEqual(Int(out.pixels[idx * 4]), sx * 6)
                    XCTAssertEqual(Int(out.pixels[idx * 4 + 1]), sy * 12)
                }
            }

            if let data = SRTestSupport.makeExifPNGData(exif: exif, image: src), let decoded = ImageCodec.decode(data: data) {
                XCTAssertEqual(decoded.exifOrientation, exif)
                XCTAssertEqual(decoded.frame.width, out.width)
                XCTAssertEqual(decoded.frame.height, out.height)
                for i in 0..<(out.width * out.height) {
                    XCTAssertEqual(decoded.frame.pixels[i * 4], out.pixels[i * 4])
                    XCTAssertEqual(decoded.frame.pixels[i * 4 + 1], out.pixels[i * 4 + 1])
                }
            } else {
                XCTFail("EXIF \(exif) PNG data decode failed")
            }
        }
        XCTAssertEqual(ImageCodec.applyExifOrientation(src, exifOrientation: 2).width, 40)
        let cg = ImageCodec.applyExifOrientation(src.cgImage!, rawExif: 6)
        XCTAssertEqual(cg.width, 20)
        XCTAssertEqual(cg.height, 40)
    }

    func testSevenEnhanceSliders() {
        let texture = SRTestSupport.patternImage(width: 96, height: 96)
        let base = ImageSuperResRunner.applyEnhance(texture, params: ImageSRParameters())
        XCTAssertEqual(base.pixels, texture.pixels)
        let hf0 = SRTestSupport.highFreqEnergy(texture)
        let std0 = SRTestSupport.stdDev(texture)

        for level in [1, 2, 3] {
            var p = ImageSRParameters()
            p.denoise = level
            let out = ImageSuperResRunner.applyEnhance(texture, params: p)
            XCTAssertNotEqual(out.pixels, texture.pixels)
            XCTAssertLessThan(SRTestSupport.highFreqEnergy(out), hf0)
        }

        var p1 = ImageSRParameters(); p1.clarity = 100
        var p2 = ImageSRParameters(); p2.sharpen = 100
        var p3 = ImageSRParameters(); p3.unsharp = 100
        var p4 = ImageSRParameters(); p4.dehaze = 100
        var p5 = ImageSRParameters(); p5.detail = 100
        var p6 = ImageSRParameters(); p6.deblur = 100
        for p in [p1, p2, p3, p5, p6] {
            let out = ImageSuperResRunner.applyEnhance(texture, params: p)
            XCTAssertNotEqual(out.pixels, texture.pixels)
            XCTAssertGreaterThan(SRTestSupport.highFreqEnergy(out), hf0)
        }
        let dehazed = ImageSuperResRunner.applyEnhance(texture, params: p4)
        XCTAssertNotEqual(dehazed.pixels, texture.pixels)
        XCTAssertGreaterThan(SRTestSupport.stdDev(dehazed), std0)

        var all = ImageSRParameters()
        all.denoise = 2; all.clarity = 40; all.sharpen = 40; all.unsharp = 40; all.dehaze = 40; all.detail = 40; all.deblur = 40
        var prog: [(Double, String)] = []
        _ = ImageSuperResRunner.applyEnhance(texture, params: all) { p, m in prog.append((p, m)) }
        XCTAssertEqual(prog.map(\.0), [91, 92, 93, 94, 95, 96, 97])
        XCTAssertEqual(prog.map(\.1), ["降噪…", "清晰度…", "锐化…", "钝化蒙版…", "去雾…", "细节…", "去模糊…"])
    }

    func testEncoderPNGAndJPEG() throws {
        let sample = SRTestSupport.patternImage(width: 64, height: 48)
        let png = try ImageEncoder.encode(sample, format: .png)
        XCTAssertFalse(png.isEmpty)
        let pngSrc = CGImageSourceCreateWithData(png as CFData, nil)
        XCTAssertNotNil(pngSrc)
        let pngCG = CGImageSourceCreateImageAtIndex(pngSrc!, 0, nil)!
        XCTAssertEqual(pngCG.width, 64)
        XCTAssertEqual(pngCG.height, 48)
        XCTAssertEqual(PixelFrame(cgImage: pngCG).pixels, sample.pixels)

        let jpg = try ImageEncoder.encode(sample, format: .jpg)
        XCTAssertFalse(jpg.isEmpty)
        let jpgSrc = CGImageSourceCreateWithData(jpg as CFData, nil)!
        let jpgCG = CGImageSourceCreateImageAtIndex(jpgSrc, 0, nil)!
        XCTAssertEqual(jpgCG.width, 64)
        XCTAssertEqual(jpgCG.height, 48)
        let ai = jpgCG.alphaInfo
        XCTAssertTrue(ai == .none || ai == .noneSkipFirst || ai == .noneSkipLast)

        let decoded = try XCTUnwrap(ImageCodec.decode(data: png))
        XCTAssertEqual(decoded.frame.width, 64)
        XCTAssertEqual(decoded.frame.height, 48)
    }
}
