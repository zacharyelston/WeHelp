// From a movie (or a set of photos) of one pill under changing light to a
// square relief picture of the pill: frames out of the movie, the pill found
// in the middle frame, the paper round it aligned and combined (LightStack),
// and the relief cropped back to the pill. The movie comes from any camera
// app; the person picks it.

#if canImport(Vision) && canImport(CoreImage) && canImport(AVFoundation)
import AVFoundation
import CoreGraphics
import CoreImage
import Foundation

public enum PillStack {
    public struct Output: @unchecked Sendable {
        public let relief: CGImage      // square round the pill
        public let mean: CGImage        // same square, frames averaged
        public let still: CGImage       // same square of the middle frame, in colour
        public let used: Int
        public let total: Int
        public let angles: [Double]
    }

    /// Upright frames, evenly spread over the movie, at most `fps` a second
    /// and `maxFrames` in all, the longer side at most `maxDimension`.
    public static func frames(fromMovie url: URL, fps: Double = 10, maxFrames: Int = 90,
                              maxDimension: CGFloat = 1920) async throws -> [CGImage] {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration > 0 else { return [] }
        let count = max(1, min(maxFrames, Int(duration * fps)))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        let tolerance = CMTime(seconds: 0.5 / fps, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        var frames: [CGImage] = []
        for i in 0..<count {
            let t = CMTime(seconds: duration * (Double(i) + 0.5) / Double(count), preferredTimescale: 600)
            if let (image, _) = try? await generator.image(at: t) { frames.append(image) }
        }
        return frames
    }

    /// Nil if no pill was found or too few frames lined up. `minFrames` is 8
    /// for a movie; a set of photos can be as few as 3.
    public static func combine(_ frames: [CGImage], minFrames: Int = 8,
                               progress: (@Sendable (Double) -> Void)? = nil) -> Output? {
        guard frames.count >= minFrames else { return nil }
        let middle = frames[frames.count / 2]
        let size = CGSize(width: middle.width, height: middle.height)
        let box = PillFinder.find(in: middle) ?? CGRect(x: size.width * 0.3, y: size.height * 0.3,
                                                         width: size.width * 0.4, height: size.height * 0.4)
        // Aligning needs paper round the pill; reading needs only the pill.
        let band = PillFinder.square(around: box, scale: 3.5, in: size)
        let square = PillFinder.square(around: box, scale: 1.4, in: size)
        let grey = frames.compactMap { frame -> CGImage? in
            guard frame.width == middle.width, frame.height == middle.height else { return nil }
            return greyCrop(frame, rect: band)
        }
        guard let result = LightStack.combine(grey, minFrames: minFrames, progress: progress) else { return nil }
        let inBand = square.offsetBy(dx: -band.minX, dy: -band.minY)
        guard let relief = result.relief.cropping(to: inBand), let mean = result.mean.cropping(to: inBand),
              let still = middle.cropping(to: square) else { return nil }
        return Output(relief: relief, mean: mean, still: still, used: result.used, total: frames.count, angles: result.angles)
    }

    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    /// 8-bit grey copy of `rect` (pixels, top-left origin).
    public static func greyCrop(_ image: CGImage, rect: CGRect) -> CGImage? {
        let w = Int(rect.width), h = Int(rect.height)
        guard w > 0, h > 0 else { return nil }
        let ciRect = CGRect(x: rect.minX, y: CGFloat(image.height) - rect.maxY, width: rect.width, height: rect.height)
        let grey = CIImage(cgImage: image).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0)])
        var bytes = [UInt8](repeating: 0, count: w * h)
        context.render(grey, toBitmap: &bytes, rowBytes: w, bounds: ciRect, format: .R8, colorSpace: nil)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
#endif
