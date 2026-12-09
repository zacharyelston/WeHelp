import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import PillSearch
import PillVision

// pixyread <pills.tsv> <image> <out dir> name:x,y,w,h ...
//
// Reads several pills in one overhead picture (the EMEET PIXY over the
// stage; see pixygrab). Each box is cut out, enlarged three times and read
// at four turns, since the pills lie at any angle: with Vision and with the
// on-device model (macOS 27, Apple Intelligence on). Every reading is
// matched against the index and the best drug is printed. The 180° crop is
// saved as <name>.png in <out dir>. Boxes are in pixels, top-left origin.
let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 4 else {
    FileHandle.standardError.write(Data("usage: pixyread <pills.tsv> <image> <out dir> name:x,y,w,h ...\n".utf8))
    exit(2)
}
let index = try PillIndex(contentsOf: URL(fileURLWithPath: args[0]))
guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
    FileHandle.standardError.write(Data("cannot read \(args[1])\n".utf8)); exit(1)
}
let out = URL(fileURLWithPath: args[2])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let ctx = CIContext()
if let why = ModelReader.unavailableReason { print("model:", why) }

func save(_ cg: CGImage, _ name: String) {
    guard let dest = CGImageDestinationCreateWithURL(out.appendingPathComponent(name) as CFURL,
                                                     "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dest, cg, nil)
    CGImageDestinationFinalize(dest)
}

for spec in args.dropFirst(3) {
    let parts = spec.split(separator: ":")
    let n = parts.count == 2 ? parts[1].split(separator: ",").compactMap { Double($0) } : []
    guard n.count == 4, let crop = image.cropping(to: CGRect(x: n[0], y: n[1], width: n[2], height: n[3])) else {
        print("bad box", spec); continue
    }
    let name = String(parts[0])
    let up = CIImage(cgImage: crop).transformed(by: CGAffineTransform(scaleX: 3, y: 3))
    var readings: [String] = []
    for turn in [0, 90, 180, 270] {
        let turned = up.transformed(by: CGAffineTransform(rotationAngle: CGFloat(turn) * .pi / 180))
        let moved = turned.transformed(by: CGAffineTransform(translationX: -turned.extent.minX, y: -turned.extent.minY))
        guard let cg = ctx.createCGImage(moved, from: moved.extent) else { continue }
        if turn == 180 { save(cg, "\(name).png") }
        let vision = ImprintReading.readings(in: cg)
        let model = await ModelReader.read(cg)
        print(name, turn, "vision", vision, "model", model ?? "-")
        readings += vision + (model.map { [$0] } ?? [])
    }
    // The reading that best matches a real imprint, and its drug.
    let scored = Set(readings).compactMap { r -> (String, Candidate)? in
        index.search(imprint: r).candidates.first.map { (r, $0) }
    }
    // On a tie (short readings like "44" match many imprints) the longer one.
    if let (r, c) = scored.max(by: { abs($0.1.score - $1.1.score) < 0.01 ? $0.0.count < $1.0.count : $0.1.score < $1.1.score }) {
        print(name, "best", String(format: "%.2f", c.score), r, "→", c.group, "(\(c.best.imprint), \(c.best.colors.joined(separator: "/")), \(c.best.shape))")
    } else {
        print(name, "no match")
    }
}
