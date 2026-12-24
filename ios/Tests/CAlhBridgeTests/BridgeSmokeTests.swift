import XCTest
import Foundation
@testable import CAlhBridge

final class BridgeSmokeTests: XCTestCase {
    func testSRAndRIFEAndALHLoad() throws {
        let root = URL(fileURLWithPath: #file).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let mdir = root.appendingPathComponent("models/ncnn").path
        _ = alh_ncnn_init_gpu()
        let plusStem = "realesrgan"
        let sr = [
            ("general", "upx/realesr_general_x4v3.ncnn.param", "upx/realesr_general_x4v3.ncnn.bin", Int32(4)),
            ("anime", "upx/realesr_animevideov3_x4.ncnn.param", "upx/realesr_animevideov3_x4.ncnn.bin", Int32(4)),
            ("lsdir", "upx/lsdir_compact_r3_x4.ncnn.param", "upx/lsdir_compact_r3_x4.ncnn.bin", Int32(4)),
            ("cugan", "upx/realesr_cugan_up4x_denoise3x.ncnn.param", "upx/realesr_cugan_up4x_denoise3x.ncnn.bin", Int32(4)),
            ("plus", "upx/\(plusStem)-x4plus.param", "upx/\(plusStem)-x4plus.bin", Int32(4)),
        ]
        for (label, p, b, scale) in sr {
            guard let h = alh_net_create("\(mdir)/\(p)", "\(mdir)/\(b)", 4, 1, 1, 0) else {
                XCTFail("create SR failed \(label): \(String(cString: alh_last_error()))"); continue
            }
            var ow: Int32 = 0, oh: Int32 = 0, oc: Int32 = 0
            let inBuf = [Float](repeating: 0.5, count: 64*64*3)
            let out = alh_net_run_nchw(h, inBuf, 64, 64, 3, &ow, &oh, &oc)
            XCTAssertNotNil(out, "\(label): \(String(cString: alh_last_error()))")
            print("Bridge SR \(label): \(ow)x\(oh)x\(oc)")
            if label == "cugan" { XCTAssertEqual(ow, (64 - 38) * scale, label) } else { XCTAssertEqual(ow, 64 * scale, label) }
            XCTAssertEqual(oc, 3, label)
            if let out { alh_free(out) }
            alh_net_destroy(h)
        }
        // RIFE 3 variants
        let rifeCases: [(String, String, String, Int32)] = [
            ("r413", "video/rife413_flownet.param", "video/rife413_flownet.bin", 0),
            ("r413half", "video/rife413_halfresflow.param", "video/rife413_flownet.bin", 1),
            ("r46", "video/rife46.param", "video/rife46.bin", 0),
        ]
        for (label, p, bin, half) in rifeCases {
            guard let h = alh_net_create("\(mdir)/\(p)", "\(mdir)/\(bin)", 4, 0, 0, 1) else {
                XCTFail("create RIFE failed \(label): \(String(cString: alh_last_error()))"); continue
            }
            let w: Int32 = 128, ht: Int32 = 64
            let a = [Float](repeating: 0.4, count: Int(w*ht*3)), b = [Float](repeating: 0.6, count: Int(w*ht*3))
            let tw: Int32 = half != 0 ? w/2 : w, th: Int32 = half != 0 ? ht/2 : ht
            let tp = [Float](repeating: 0.5, count: Int(tw*th))
            var ow: Int32 = 0, oh: Int32 = 0, oc: Int32 = 0
            let out = alh_net_run_rife(h, a, w, ht, b, w, ht, tp, tw, th, &ow, &oh, &oc)
            XCTAssertNotNil(out, "\(label): \(String(cString: alh_last_error()))")
            XCTAssertEqual(ow, w); XCTAssertEqual(oh, ht)
            if let out { alh_free(out) }
            alh_net_destroy(h)
        }
        XCTAssertEqual(alh_tier_fingerprint(0), 0x5E8D2BBC)
        XCTAssertEqual(alh_tier_fingerprint(1), 0x6EE8B03F)
        XCTAssertEqual(alh_tier_fingerprint(2), 0x49173343)
        XCTAssertEqual(String(cString: alh_build_tag()), "alhift-5.1+gcca8b3c2+abi2")
    }
}
