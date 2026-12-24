// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import CoreGraphics
import CoreMedia
import CoreVideo
import AVFoundation
import ALHPixel

public struct DecodedFrame: Sendable {
    public var image: PixelFrame
    public var ptsSeconds: Double
    public var durationSeconds: Double

    public init(image: PixelFrame, ptsSeconds: Double, durationSeconds: Double) {
        self.image = image
        self.ptsSeconds = ptsSeconds
        self.durationSeconds = durationSeconds
    }

    public init(image: PixelFrame, ptsSeconds: Double) {
        self.init(image: image, ptsSeconds: ptsSeconds, durationSeconds: 0)
    }
}

/// 顺序解码器：`AVAssetReader` 按呈现顺序输出帧，`preferredTransform`（含旋转与镜像）已应用到像素方向。
/// 缩放规则：仅给 `targetWidth` 时按显示宽高比换算高度（四舍五入，最小 1）；仅给 `targetHeight` 时同理；
/// 两者同时给出时精确缩放到该尺寸；都不给则输出应用变换后的显示尺寸。
public final class VideoFrameReader {
    public let meta: VideoMeta

    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let screenTransform: CGAffineTransform
    private let outWidth: Int
    private let outHeight: Int

    private let lock = NSLock()
    private var cancelled = false
    private var finished = false
    private var pending: (image: PixelFrame, pts: Double, durHint: Double)?
    private var lastDelta: Double = 0
    private let nominalStep: Double

    public init(url: URL, targetWidth: Int? = nil, targetHeight: Int? = nil) async throws {
        let meta = try await VideoProbe.probe(url)
        self.meta = meta
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoIOError.noVideoTrack
        }
        let t = try await track.load(.preferredTransform)
        let m = VideoOrientation.screenMatrix(from: t)
        self.screenTransform = m

        let cw = max(1, meta.codedWidth), ch = max(1, meta.codedHeight)
        let box = CGRect(x: 0, y: 0, width: CGFloat(cw), height: CGFloat(ch)).applying(m)
        let orientW = max(1, Int(abs(box.width).rounded()))
        let orientH = max(1, Int(abs(box.height).rounded()))

        var tw = targetWidth.flatMap { $0 > 0 ? $0 : nil }
        var th = targetHeight.flatMap { $0 > 0 ? $0 : nil }
        if tw != nil && th == nil {
            th = max(1, Int((Double(orientH) * Double(tw!) / Double(orientW)).rounded()))
        } else if th != nil && tw == nil {
            tw = max(1, Int((Double(orientW) * Double(th!) / Double(orientH)).rounded()))
        }
        self.outWidth = max(1, tw ?? orientW)
        self.outHeight = max(1, th ?? orientH)
        let baseRate = meta.sourceFps > 0 ? meta.sourceFps : (meta.fps > 0 ? meta.fps : 30)
        self.nominalStep = 1.0 / max(1.0, baseRate)

        let r = try AVAssetReader(asset: asset)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        guard r.canAdd(o) else {
            throw VideoIOError.decodeFailed("无法添加视频解码输出")
        }
        r.add(o)
        guard r.startReading() else {
            throw VideoIOError.decodeFailed(r.error?.localizedDescription ?? "AVAssetReader 启动失败")
        }
        self.reader = r
        self.output = o
    }

    public func nextFrame() async throws -> DecodedFrame? {
        return try nextFrameSync()
    }

    private func nextFrameSync() throws -> DecodedFrame? {
        lock.lock()
        defer { lock.unlock() }
        if cancelled || finished { return nil }

        while true {
            if let cur = pending {
                if let next = try pullNext() {
                    var d = next.pts - cur.pts
                    if !(d > 0 && d.isFinite) {
                        d = cur.durHint > 0 && cur.durHint.isFinite ? cur.durHint : nominalStep
                    }
                    lastDelta = d
                    pending = next
                    return DecodedFrame(image: cur.image, ptsSeconds: cur.pts, durationSeconds: d)
                } else {
                    finished = true
                    pending = nil
                    var tail = lastDelta
                    if !(tail > 0 && tail.isFinite) {
                        tail = cur.durHint > 0 && cur.durHint.isFinite ? cur.durHint : nominalStep
                    }
                    return DecodedFrame(image: cur.image, ptsSeconds: cur.pts, durationSeconds: tail)
                }
            } else {
                if let first = try pullNext() {
                    pending = first
                    continue
                } else {
                    finished = true
                    return nil
                }
            }
        }
    }

    public func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        pending = nil
        if reader.status == .reading {
            reader.cancelReading()
        }
    }

    deinit {
        cancel()
    }

    private func pullNext() throws -> (image: PixelFrame, pts: Double, durHint: Double)? {
        if cancelled { return nil }
        while let sb = output.copyNextSampleBuffer() {
            if cancelled { return nil }
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb))
            guard pts.isFinite else { continue }
            let durSec = CMTimeGetSeconds(CMSampleBufferGetDuration(sb))
            let durHint = (durSec.isFinite && durSec > 0) ? durSec : 0
            let img = try makePixelFrame(from: pb)
            return (img, pts, durHint)
        }
        if reader.status == .failed {
            throw VideoIOError.decodeFailed(reader.error?.localizedDescription ?? "视频解码中途失败")
        }
        return nil
    }

    private func makePixelFrame(from pb: CVPixelBuffer) throws -> PixelFrame {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(pb) else {
            throw VideoIOError.decodeFailed("CVPixelBuffer 无有效像素数据")
        }
        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let srcInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        guard let srcCtx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bpr, space: cs, bitmapInfo: srcInfo),
              let srcImage = srcCtx.makeImage() else {
            throw VideoIOError.decodeFailed("无法构建源帧图像")
        }

        let m = screenTransform
        let box = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)).applying(m)
        let orientW = max(1, Int(abs(box.width).rounded()))
        let orientH = max(1, Int(abs(box.height).rounded()))

        var pixels = [UInt8](repeating: 0, count: outWidth * outHeight * 4)
        let ok = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let dst = CGContext(data: raw.baseAddress, width: outWidth, height: outHeight, bitsPerComponent: 8, bytesPerRow: outWidth * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            dst.interpolationQuality = .high
            dst.scaleBy(x: CGFloat(outWidth) / CGFloat(orientW), y: CGFloat(outHeight) / CGFloat(orientH))
            dst.translateBy(x: -box.origin.x, y: -box.origin.y)
            dst.concatenate(m)
            dst.draw(srcImage, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
            return true
        }
        guard ok else { throw VideoIOError.decodeFailed("像素缩放上下文创建失败") }
        return PixelFrame(width: outWidth, height: outHeight, pixels: pixels)
    }
}
