// Combines a short run of frames of one pill under light from different
// directions into one picture of its relief, where a stamped imprint shows as
// bright strokes on dark whatever the light did. Either the light moves (a
// torch swept round a still pill) or the pill does (the stage turned under a
// fixed light and phone); both look the same once the frames are aligned on
// the paper under the pill.
//
// 1. Align: each frame is registered to its neighbour (Vision homography)
//    and the steps are chained to the middle frame; grid paper repeats, so
//    registering far-apart frames directly snaps to the wrong square. A
//    second registration straight to the middle frame removes the drift.
// 2. Relief: each aligned frame minus a blur of itself, so only local
//    shading is left.
// 3. Combine: per pixel, the spread (85th minus 15th percentile) of relief
//    over the frames. A stroke wall is lit in some frames and in shadow in
//    others, so it spreads; flat surface does not. Percentiles, not min and
//    max, so a blurred or misaligned frame does not dominate.
//
// Tried on a hand-held 8 s video of L484 (#287, docs/spikes/pill-poc.md):
// the spread image read as L484 with Vision and with the on-device model.

#if canImport(Vision) && canImport(CoreImage)
import Accelerate
import CoreGraphics
import CoreImage
import Foundation
import simd
import Vision

public enum LightStack {
    public struct Result: @unchecked Sendable {
        /// The relief spread, stretched to 8-bit grey: imprint bright on dark.
        public let relief: CGImage
        /// The aligned frames averaged, for a person to look at.
        public let mean: CGImage
        public let used: Int
        public let total: Int
        /// For each frame used, in order: how far it is turned from the middle
        /// frame, in degrees, anticlockwise as seen on screen. With the phone
        /// and light still and the stage turning, this is the direction the
        /// light came from relative to the pill, less a constant.
        public let angles: [Double]
    }

    /// `frames` are 8-bit grey, all the same size, in time order. Nil when
    /// fewer than eight could be aligned.
    public static func combine(_ frames: [CGImage], progress: (@Sendable (Double) -> Void)? = nil) -> Result? {
        guard frames.count >= 8, let first = frames.first else { return nil }
        let w = first.width, h = first.height
        let refIndex = frames.count / 2
        let ref = frames[refIndex]
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

        // Chain neighbour registrations out from the reference.
        var toRef = [simd_float3x3?](repeating: nil, count: frames.count)
        toRef[refIndex] = matrix_identity_float3x3
        var done = 0
        let steps = Double(frames.count * 2)
        for n in (refIndex + 1)..<frames.count {
            if let prev = toRef[n - 1], let step = register(frames[n], to: frames[n - 1]) { toRef[n] = prev * step }
            done += 1; progress?(Double(done) / steps)
        }
        for n in stride(from: refIndex - 1, through: 0, by: -1) {
            if let prev = toRef[n + 1], let step = register(frames[n], to: frames[n + 1]) { toRef[n] = prev * step }
            done += 1; progress?(Double(done) / steps)
        }

        let extent = CGRect(x: 0, y: 0, width: w, height: h)
        var reliefs: [[UInt8]] = []
        var angles: [Double] = []
        var sum = [Float](repeating: 0, count: w * h)
        for (n, frame) in frames.enumerated() {
            defer { done += 1; progress?(Double(done) / steps) }
            guard var m = toRef[n] else { continue }
            var aligned = warp(CIImage(cgImage: frame), m, extent)
            if n != refIndex, let warped = ctx.createCGImage(aligned, from: extent),
               let fix = register(warped, to: ref) {
                m = fix * m
                aligned = warp(CIImage(cgImage: frame), m, extent)
            }
            // Pixels the warp left empty would read as black: fill from the
            // reference so they do not spread.
            aligned = aligned.composited(over: CIImage(cgImage: ref))
            // Core Image's y axis points up, so this is anticlockwise on screen.
            angles.append(Double(atan2(m.columns.0.y, m.columns.0.x)) * 180 / .pi)
            var grey = [UInt8](repeating: 0, count: w * h)
            ctx.render(aligned, toBitmap: &grey, rowBytes: w, bounds: extent, format: .R8, colorSpace: nil)
            for i in 0..<grey.count { sum[i] += Float(grey[i]) }
            reliefs.append(relief(grey, w: w, h: h))
        }
        guard reliefs.count >= 8 else { return nil }

        // Per-pixel spread of relief over the frames.
        let count = reliefs.count
        var spread = [Float](repeating: 0, count: w * h)
        var column = [UInt8](repeating: 0, count: count)
        let lo = Int(Double(count - 1) * 0.15), hi = Int(Double(count - 1) * 0.85)
        for i in 0..<(w * h) {
            for k in 0..<count { column[k] = reliefs[k][i] }
            column.sort()
            spread[i] = Float(column[hi]) - Float(column[lo])
        }
        guard let reliefImage = greyImage(stretch(spread), w: w, h: h),
              let meanImage = greyImage(stretch(sum.map { $0 / Float(count) }), w: w, h: h) else { return nil }
        return Result(relief: reliefImage, mean: meanImage, used: count, total: frames.count, angles: angles)
    }

    /// The transform that lays `floating` over `reference`, in Core Image
    /// (bottom-left origin) pixel coordinates.
    private static func register(_ floating: CGImage, to reference: CGImage) -> simd_float3x3? {
        let request = VNHomographicImageRegistrationRequest(targetedCGImage: floating)
        try? VNImageRequestHandler(cgImage: reference).perform([request])
        return (request.results?.first as? VNImageHomographicAlignmentObservation)?.warpTransform
    }

    private static func warp(_ image: CIImage, _ m: simd_float3x3, _ e: CGRect) -> CIImage {
        func point(_ p: CGPoint) -> CIVector {
            let v = m * SIMD3<Float>(Float(p.x), Float(p.y), 1)
            return CIVector(x: CGFloat(v.x / v.z), y: CGFloat(v.y / v.z))
        }
        return image.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": point(CGPoint(x: e.minX, y: e.maxY)),
            "inputTopRight": point(CGPoint(x: e.maxX, y: e.maxY)),
            "inputBottomLeft": point(CGPoint(x: e.minX, y: e.minY)),
            "inputBottomRight": point(CGPoint(x: e.maxX, y: e.minY)),
        ]).cropped(to: e)
    }

    /// 128 + 4 × (frame − blur), clamped: local shading only.
    private static func relief(_ grey: [UInt8], w: Int, h: Int) -> [UInt8] {
        var src = grey
        var blurred = [UInt8](repeating: 0, count: w * h)
        // A tent of 37 pixels is close to a Gaussian of sigma 12 on a frame
        // about 650 pixels across.
        let kernel = UInt32(max(3, (min(w, h) / 18) | 1))
        src.withUnsafeMutableBytes { s in
            blurred.withUnsafeMutableBytes { d in
                var sb = vImage_Buffer(data: s.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
                var db = vImage_Buffer(data: d.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
                vImageTentConvolve_Planar8(&sb, &db, nil, 0, 0, kernel, kernel, 0, vImage_Flags(kvImageEdgeExtend))
            }
        }
        var out = [UInt8](repeating: 0, count: w * h)
        for i in 0..<out.count {
            out[i] = UInt8(max(0, min(255, 128 + 4 * (Int(grey[i]) - Int(blurred[i])))))
        }
        return out
    }

    /// 1st to 99th percentile onto 0...255.
    private static func stretch(_ v: [Float]) -> [UInt8] {
        let sorted = v.sorted()
        let lo = sorted[Int(Double(sorted.count - 1) * 0.01)], hi = sorted[Int(Double(sorted.count - 1) * 0.99)]
        let scale = 255 / max(hi - lo, 1e-3)
        return v.map { UInt8(max(0, min(255, ($0 - lo) * scale))) }
    }

    private static func greyImage(_ bytes: [UInt8], w: Int, h: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// An 8-bit grey copy of the square `rect` (top-left origin, pixels) of
    /// a camera frame's luma plane: what `combine` takes. Copies, so the
    /// camera's buffer goes back to its pool at once.
    public static func greyCrop(_ buffer: CVPixelBuffer, rect: CGRect) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let planar = CVPixelBufferIsPlanar(buffer)
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer),
              planar else { return nil }   // luma plane of 420 YpCbCr frames only
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let bw = CVPixelBufferGetWidthOfPlane(buffer, 0), bh = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: bw, height: bh))
        let x0 = Int(r.minX), y0 = Int(r.minY), w = Int(r.width), h = Int(r.height)
        guard w > 0, h > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h)
        let src = base.assumingMemoryBound(to: UInt8.self)
        bytes.withUnsafeMutableBufferPointer { dst in
            for y in 0..<h {
                memcpy(dst.baseAddress! + y * w, src + (y0 + y) * rowBytes + x0, w)
            }
        }
        return greyImage(bytes, w: w, h: h)
    }
}
#endif
