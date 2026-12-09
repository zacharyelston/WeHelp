import ImageIO
import PillVision
import UIKit

/// Reads candidate imprints from a photo on the device. The Vision work is in
/// the PillVision package, shared with the `pillread` command on a Mac.
/// Untested on real pills (#278).
enum ImprintReader {
    /// Normalised readings, unranked and without duplicates.
    static func read(_ image: UIImage) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            guard let cg = cgImage(from: image) else { return [] }
            return ImprintReading.readings(in: cg, orientation: CGImagePropertyOrientation(image.imageOrientation))
        }.value
    }

    private static func cgImage(from image: UIImage) -> CGImage? {
        if let cg = image.cgImage { return cg }
        guard let ci = image.ciImage else { return nil }
        return CIContext().createCGImage(ci, from: ci.extent)
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
