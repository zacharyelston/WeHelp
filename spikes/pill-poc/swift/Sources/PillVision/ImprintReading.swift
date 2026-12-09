import Foundation
import PillSearch

// Reads candidate imprints from a picture with Apple Vision, on the device.
// Shared by the iPhone app and the `pillread` command on a Mac. Compiles to
// nothing where Vision is missing (Linux), so the package still builds there.
//
// Lessons from OCRX (docs/LIT_REVIEW.md): language correction is off, because
// it would "correct" codes such as L484; lighting is not flattened, because a
// debossed imprint is only visible as shading.
//
// Compiles on macOS (Xcode 27.2); not yet run on photos (#287).

#if canImport(Vision) && canImport(CoreImage)
import CoreGraphics
import CoreImage
import ImageIO
import Vision

public enum ImprintReading {
    /// Normalised readings (A-Z, 0-9), unranked, without duplicates.
    /// - Parameter centerCrop: keep this central fraction of each side before
    ///   reading (1 = the whole picture). Text recognition needs the imprint to
    ///   be a reasonable share of the picture.
    public static func readings(in image: CGImage,
                                orientation: CGImagePropertyOrientation = .up,
                                centerCrop: Double = 1.0) -> [String] {
        let base = crop(image, to: centerCrop)
        var found: [String] = []
        // The picture as taken, then a grey, higher-contrast copy: low-contrast
        // imprints sometimes read in one and not the other.
        for candidate in [base, highContrast(base)].compactMap({ $0 }) {
            found += recognise(candidate, orientation: orientation)
        }
        var seen = Set<String>()
        return found.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Loads a picture file without applying its orientation; pass `orientation(of:)` to `readings`.
    public static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public static func orientation(of url: URL) -> CGImagePropertyOrientation {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let raw = props[kCGImagePropertyOrientation] as? UInt32,
              let orientation = CGImagePropertyOrientation(rawValue: raw) else { return .up }
        return orientation
    }

    private static func recognise(_ image: CGImage, orientation: CGImagePropertyOrientation) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        // A fraction of the picture height. Imprints are small even in a close-up.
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
            let texts = observation.topCandidates(3)
                .map { String(decoding: normalize($0.string), as: UTF8.self) }
                .filter { !$0.isEmpty }
            if let first = texts.first { firsts.append(first) }
            out += texts
        }
        // Lines or halves of one imprint ("44" over "329") read as separate
        // pieces; also offer them joined. The search accepts either order.
        if firsts.count > 1 && firsts.count <= 4 { out.insert(firsts.joined(), at: 0) }
        return out
    }

    private static func crop(_ image: CGImage, to fraction: Double) -> CGImage {
        guard fraction > 0, fraction < 1 else { return image }
        let w = Double(image.width) * fraction, h = Double(image.height) * fraction
        let rect = CGRect(x: (Double(image.width) - w) / 2, y: (Double(image.height) - h) / 2, width: w, height: h)
        return image.cropping(to: rect.integral) ?? image
    }

    private static func highContrast(_ image: CGImage) -> CGImage? {
        guard let filter = CIFilter(name: "CIColorControls") else { return nil }
        filter.setValue(CIImage(cgImage: image), forKey: kCIInputImageKey)
        filter.setValue(0.0, forKey: kCIInputSaturationKey)
        filter.setValue(1.8, forKey: kCIInputContrastKey)
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
#endif
