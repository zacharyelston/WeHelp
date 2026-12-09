import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import PillSearch
import UIKit
import Vision

/// Reads candidate imprints from a photo with Apple Vision, on the device.
///
/// Lessons from OCRX (docs/LIT_REVIEW.md): language correction is off, because
/// it would "correct" codes such as L484; lighting is not flattened, because a
/// debossed imprint is only visible as shading. Untested on real pills (#278).
enum ImprintReader {
    /// Normalised readings, unranked and without duplicates.
    static func read(_ image: UIImage) async -> [String] {
        await Task.detached(priority: .userInitiated) { readSync(image) }.value
    }

    private static func readSync(_ image: UIImage) -> [String] {
        guard let cg = cgImage(from: image) else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        var found: [String] = []
        // The photo as taken, then a grey, higher-contrast copy: low-contrast
        // imprints sometimes read in one and not the other.
        for candidate in [cg, highContrast(cg)].compactMap({ $0 }) {
            found += recognise(candidate, orientation: orientation)
        }
        var seen = Set<String>()
        return found.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func recognise(_ image: CGImage, orientation: CGImagePropertyOrientation) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        request.automaticallyDetectsLanguage = false
        // A fraction of the image height. Imprints are small even in a close-up.
        request.minimumTextHeight = 0.01
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        guard (try? handler.perform([request])) != nil, let observations = request.results else { return [] }

        // Top to bottom, then left to right (Vision's origin is bottom-left).
        let ordered = observations.sorted {
            abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.05
                ? $0.boundingBox.midY > $1.boundingBox.midY
                : $0.boundingBox.minX < $1.boundingBox.minX
        }
        var out: [String] = []
        var firsts: [String] = []
        for observation in ordered {
            let texts = observation.topCandidates(3).map { text(of: $0.string) }.filter { !$0.isEmpty }
            if let first = texts.first { firsts.append(first) }
            out += texts
        }
        // Lines or halves of one imprint ("44" over "329") read as separate
        // pieces; also offer them joined. The search accepts either order.
        if firsts.count > 1 && firsts.count <= 4 { out.insert(firsts.joined(), at: 0) }
        return out
    }

    private static func text(of string: String) -> String {
        String(decoding: normalize(string), as: UTF8.self)
    }

    private static func cgImage(from image: UIImage) -> CGImage? {
        if let cg = image.cgImage { return cg }
        guard let ci = image.ciImage else { return nil }
        return CIContext().createCGImage(ci, from: ci.extent)
    }

    private static func highContrast(_ image: CGImage) -> CGImage? {
        let filter = CIFilter.colorControls()
        filter.inputImage = CIImage(cgImage: image)
        filter.saturation = 0
        filter.contrast = 1.8
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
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
