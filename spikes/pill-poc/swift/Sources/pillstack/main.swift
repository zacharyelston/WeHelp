import CoreImage
import Foundation
import ImageIO
import PillVision

// pillstack <frames dir> <x> <y> <w> <h> <out dir>
//
// Runs LightStack on a folder of frames (JPEG or PNG, sorted by name) as the
// app does on a recording: crops each to the rectangle (top-left origin,
// pixels), makes it grey, combines, and writes relief.png and mean.png.
// macOS only. Frames from a movie: export them with any tool, or see
// docs/spikes/pill-poc.md.

#if canImport(Vision) && canImport(CoreImage)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 6, let x = Int(args[1]), let y = Int(args[2]), let w = Int(args[3]), let h = Int(args[4]) else {
    fail("usage: pillstack <frames dir> <x> <y> <w> <h> <out dir>")
}
let dir = URL(fileURLWithPath: args[0]), out = URL(fileURLWithPath: args[5])
let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
    .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
let frames: [CGImage] = files.compactMap { url in
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let rect = CGRect(x: x, y: image.height - y - h, width: w, height: h)   // Core Image is bottom-left
    let grey = CIImage(cgImage: image).applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0)])
    var bytes = [UInt8](repeating: 0, count: w * h)
    ctx.render(grey, toBitmap: &bytes, rowBytes: w, bounds: rect, format: .R8, colorSpace: nil)
    guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
    return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}
let start = Date()
guard let result = LightStack.combine(frames) else { fail("fewer than eight frames could be aligned") }
print(String(format: "%d of %d frames used, %.1f s", result.used, result.total, Date().timeIntervalSince(start)))

func writePNG(_ image: CGImage, _ name: String) {
    let url = out.appendingPathComponent(name)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
writePNG(result.relief, "relief.png")
writePNG(result.mean, "mean.png")
print("turn per frame (degrees):", result.angles.map { String(format: "%.1f", $0) }.joined(separator: " "))
print("reads (Vision):", ImprintReading.readings(in: result.relief).prefix(6).joined(separator: ", "))
#else
print("pillstack needs Vision and Core Image (macOS).")
#endif
