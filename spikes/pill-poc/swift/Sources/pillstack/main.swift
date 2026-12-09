import CoreGraphics
import Foundation
import ImageIO
import PillVision

// pillstack <movie or frames dir or photos...> <out dir>
//
// What the app does with a picked movie or a set of photos: frames out of
// the movie (10 a second, at most 90), the pill found in the middle one, the
// paper round it aligned and the light combined. Writes relief.png, mean.png
// and still.png (the pill square) and prints what Vision reads. macOS only.

#if canImport(Vision) && canImport(CoreImage) && canImport(AVFoundation)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

func loadImage(_ url: URL) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
}

func writePNG(_ image: CGImage, _ url: URL) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

@main
struct PillStackCommand {
    static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count >= 2 else { fail("usage: pillstack <movie | frames dir | photos...> <out dir>") }
        let out = URL(fileURLWithPath: args.last!)
        let inputs = args.dropLast().map { URL(fileURLWithPath: $0) }
        var frames: [CGImage] = []
        var minFrames = 8
        var isDir: ObjCBool = false
        let movieTypes: Set = ["mov", "mp4", "m4v"]
        if inputs.count == 1, movieTypes.contains(inputs[0].pathExtension.lowercased()) {
            frames = try await PillStack.frames(fromMovie: inputs[0])
        } else if inputs.count == 1, FileManager.default.fileExists(atPath: inputs[0].path, isDirectory: &isDir), isDir.boolValue {
            let files = ((try? FileManager.default.contentsOfDirectory(at: inputs[0], includingPropertiesForKeys: nil)) ?? [])
                .filter { ["jpg", "jpeg", "png", "heic"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            frames = files.compactMap(loadImage)
        } else {
            frames = inputs.compactMap(loadImage)
            minFrames = 3
        }
        let start = Date()
        guard let result = PillStack.combine(frames, minFrames: minFrames) else {
            fail("\(frames.count) frames: no pill found, or too few lined up")
        }
        print(String(format: "%d of %d frames used, %.1f s", result.used, result.total, Date().timeIntervalSince(start)))
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        writePNG(result.relief, out.appendingPathComponent("relief.png"))
        writePNG(result.mean, out.appendingPathComponent("mean.png"))
        writePNG(result.still, out.appendingPathComponent("still.png"))
        print("turn per frame (degrees):", result.angles.map { String(format: "%.1f", $0) }.joined(separator: " "))
        print("reads (Vision):", ImprintReading.readings(in: result.relief).prefix(6).joined(separator: ", "))
    }
}
#else
@main
struct PillStackCommand {
    static func main() { print("pillstack needs Vision, Core Image and AVFoundation (macOS).") }
}
#endif
