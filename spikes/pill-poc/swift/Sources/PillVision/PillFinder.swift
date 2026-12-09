// Finds the pill in a photo taken with any camera app, so the reading and
// the combining can work on a square round it instead of a fixed guide.
// Vision's objectness saliency gives the boxes of things that stand out from
// the background; on graph paper the pill does.

#if canImport(Vision)
import CoreGraphics
import Foundation
import Vision

public enum PillFinder {
    /// The pill's box in pixels, top-left origin; nil if nothing stood out.
    /// Of the salient boxes, the one nearest the middle of the picture,
    /// skipping any that cover most of it (the stage, a can rim).
    public static func find(in image: CGImage) -> CGRect? {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        guard let objects = request.results?.first?.salientObjects, !objects.isEmpty else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let boxes = objects.map { o -> CGRect in
            let b = o.boundingBox   // normalised, bottom-left origin
            return CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h)
        }
        .filter { $0.width * $0.height < 0.5 * w * h }
        let centre = CGPoint(x: w / 2, y: h / 2)
        return boxes.min { distance($0, centre) < distance($1, centre) }
    }

    /// A square round `box`, `scale` times its longer side, inside the picture.
    public static func square(around box: CGRect, scale: CGFloat, in size: CGSize) -> CGRect {
        let side = min(max(box.width, box.height) * scale, min(size.width, size.height))
        var r = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
        r.origin.x = max(0, min(size.width - side, r.minX))
        r.origin.y = max(0, min(size.height - side, r.minY))
        return r.integral
    }

    private static func distance(_ r: CGRect, _ p: CGPoint) -> CGFloat {
        hypot(r.midX - p.x, r.midY - p.y)
    }
}
#endif
