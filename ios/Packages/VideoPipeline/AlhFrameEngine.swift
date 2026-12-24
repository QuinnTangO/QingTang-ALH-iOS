// Ported from ALH-Pro-Mobile v1.1.0 Services/AlhFlowService.cs (BeginRun / MakeV2Config /
// InterpPairTiered / InterpPairTieredV2 / RunPairV2) using v2 ctx alh_interp_planes.
import Foundation
import ALHPixel
import ALHTimebase
import CAlhBridge

/// ALH Frame 5.1 v2 context wrapper. Core dedup & scene decisions are disabled (`ManagedDecisions`),
/// matching C# `AlhFlowService` where `VideoService` handles hold/scene-cut/dedup spans.
final class AlhFrameEngine {
    private var ctx: OpaquePointer?
    private var tier: Int
    private var width = 0
    private var height = 0

    init(tier: Int) {
        self.tier = AlhFlowPolicy.ClampTier(tier)
    }

    deinit {
        if let c = ctx { alh_destroy(c) }
    }

    @discardableResult
    private func configure(width: Int, height: Int, tier: Int, reset: Bool) -> Bool {
        var cfg = AlhFlowPolicy.makeConfig(tier: tier, width: width, height: height)
        if let existing = ctx {
            let rc = alh_reconfigure(existing, &cfg)
            guard rc == 0 else { return false }
            if reset { alh_reset_sequence(existing) }
            self.width = width
            self.height = height
            self.tier = tier
            return true
        }
        guard let created = alh_create(&cfg) else { return false }
        ctx = created
        if reset { alh_reset_sequence(created) }
        self.width = width
        self.height = height
        self.tier = tier
        return true
    }

    func beginRun(width: Int, height: Int) -> Bool {
        configure(width: width, height: height, tier: tier, reset: true)
    }

    /// Runs native ALH interpolation for `slots - 1` intermediate frames (C# `InterpPair` `nk = slots`).
    /// - Parameter phases: `span.Phases` for non-uniform spans, otherwise nil (native uniform `(i+1)/(n_out+1)`).
    /// - Returns up to `slots - 1` intermediate RGBA8 frames in output order. On negative rc, downgrades
    ///   tier Pro(2) -> Standard(1) -> Lite(0) sticky for the job (AlhFlowService.cs:389-409), and returns
    ///   however many frames the kernel wrote (0 on total failure — caller holds source frames like C#).
    func interpPair(_ a: PixelFrame, _ b: PixelFrame, slots: Int, phases: [Float]?) -> [PixelFrame] {
        let w = a.width, h = a.height
        let nOut = slots - 1
        guard nOut >= 1, (w | h) & 1 == 0, b.width == w, b.height == h else { return [] }
        let frameBytes = w * h * 3 / 2
        let outCap = nOut * frameBytes
        guard Int64(outCap) <= AlhFlowPolicy.OutCapBytes else { return [] }

        let planesA = rgbaToI420(a)
        let planesB = rgbaToI420(b)

        var activeTier = tier
        while true {
            if width != w || height != h || ctx == nil {
                guard configure(width: w, height: h, tier: activeTier, reset: true) else {
                    if activeTier > 0 { activeTier -= 1; continue }
                    return []
                }
            }
            let (rcCode, frames) = runRaw(planesA, planesB, nOut: nOut, phases: phases,
                                          frameBytes: frameBytes, outCap: outCap, width: w, height: h)
            if rcCode >= 0 {
                tier = activeTier
                return frames
            }
            if activeTier <= 0 { return [] }
            activeTier -= 1
            // Force reconfigure with downgraded tier on next iteration.
            width = 0
        }
    }

    private func runRaw(_ planesA: I420Planes, _ planesB: I420Planes, nOut: Int, phases: [Float]?,
                        frameBytes: Int, outCap: Int, width: Int, height: Int) -> (Int32, [PixelFrame]) {
        guard let context = ctx else { return (-1, []) }
        let y0 = UnsafeMutablePointer<UInt8>.allocate(capacity: planesA.y.count)
        let u0 = UnsafeMutablePointer<UInt8>.allocate(capacity: planesA.u.count)
        let v0 = UnsafeMutablePointer<UInt8>.allocate(capacity: planesA.v.count)
        let y1 = UnsafeMutablePointer<UInt8>.allocate(capacity: planesB.y.count)
        let u1 = UnsafeMutablePointer<UInt8>.allocate(capacity: planesB.u.count)
        let v1 = UnsafeMutablePointer<UInt8>.allocate(capacity: planesB.v.count)
        let out = UnsafeMutablePointer<UInt8>.allocate(capacity: outCap)
        defer {
            y0.deallocate(); u0.deallocate(); v0.deallocate()
            y1.deallocate(); u1.deallocate(); v1.deallocate()
            out.deallocate()
        }
        planesA.y.withUnsafeBytes { src in memcpy(y0, src.baseAddress, src.count) }
        planesA.u.withUnsafeBytes { src in memcpy(u0, src.baseAddress, src.count) }
        planesA.v.withUnsafeBytes { src in memcpy(v0, src.baseAddress, src.count) }
        planesB.y.withUnsafeBytes { src in memcpy(y1, src.baseAddress, src.count) }
        planesB.u.withUnsafeBytes { src in memcpy(u1, src.baseAddress, src.count) }
        planesB.v.withUnsafeBytes { src in memcpy(v1, src.baseAddress, src.count) }

        let rc: Int32
        if let phases, phases.count >= nOut {
            rc = phases.withUnsafeBufferPointer { tp in
                alh_interp_planes(context, y0, u0, v0, y1, u1, v1, Int32(nOut), tp.baseAddress, out, outCap)
            }
        } else {
            rc = alh_interp_planes(context, y0, u0, v0, y1, u1, v1, Int32(nOut), nil, out, outCap)
        }
        guard rc > 0 else { return (rc, []) }
        let written = min(Int(rc), nOut)
        let cw = width / 2, ch = height / 2
        var frames: [PixelFrame] = []
        frames.reserveCapacity(written)
        for i in 0..<written {
            let base = out + i * frameBytes
            frames.append(i420ToRGBA(y: base, u: base + width * height, v: base + width * height + cw * ch,
                                     width: width, height: height))
        }
        return (rc, frames)
    }

}
