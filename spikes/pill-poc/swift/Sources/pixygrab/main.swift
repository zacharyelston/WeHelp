import AVFoundation
import CoreImage
import Foundation
import ImageIO

// pixygrab <camera name> <out dir> [frames]
//
// Saves still pictures from a USB camera on the Mac, for the EMEET PIXY
// hung over the stage. Opens the first camera whose name contains <camera
// name> ("PIXY"), lets focus and exposure settle for 3 s, then saves
// [frames] frames (default 5) half a second apart as pixy-NN.png. Prints
// the cameras and the frame sizes the camera offers.
//
// macOS asks for camera access only for an app with a usage description, so
// run it wrapped as an app: tools/pixygrab-app.sh builds PixyGrab.app and
// runs it. The first run asks; allow it.
//
// The PIXY offers 3840x2160, but frames come at 1920x1080 so far: setting
// the format after adding the input did not stick, and the 4K session
// preset is refused. Its pan and tilt are not reachable from AVFoundation
// (they are USB camera controls).
let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write(Data("usage: pixygrab <camera name> <out dir> [frames]\n".utf8))
    exit(2)
}
let filter = args[1]
let out = URL(fileURLWithPath: args[2])
let want = args.count > 3 ? Int(args[3]) ?? 5 : 5

let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .builtInWideAngleCamera],
                                               mediaType: .video, position: .unspecified).devices
print("cameras:", devices.map(\.localizedName))
guard let device = devices.first(where: { $0.localizedName.localizedCaseInsensitiveContains(filter) }) else {
    print("no camera matching", filter); exit(1)
}
let asked = DispatchSemaphore(value: 0)
var allowed = false
AVCaptureDevice.requestAccess(for: .video) { ok in allowed = ok; asked.signal() }
asked.wait()
guard allowed else { print("camera access refused: run it with tools/pixygrab-app.sh"); exit(1) }

var sizes = Set<String>()
for f in device.formats {
    let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
    sizes.insert("\(d.width)x\(d.height)")
}
print("sizes:", sizes.sorted())
let largest = device.formats.max { a, b in
    let x = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
    let y = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
    return Int(x.width) * Int(x.height) < Int(y.width) * Int(y.height)
}

final class Grabber: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private var latest: CVPixelBuffer?
    private let lock = NSLock()
    var frame: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return latest }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let b = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock(); latest = b; lock.unlock()
    }
}

let session = AVCaptureSession()
session.addInput(try AVCaptureDeviceInput(device: device))
if let largest {
    try device.lockForConfiguration()
    device.activeFormat = largest
    device.unlockForConfiguration()
}
let output = AVCaptureVideoDataOutput()
output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
let grabber = Grabber()
output.setSampleBufferDelegate(grabber, queue: DispatchQueue(label: "pixygrab"))
session.addOutput(output)
session.startRunning()
Thread.sleep(forTimeInterval: 3)

let ctx = CIContext()
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for i in 0..<want {
    guard let b = grabber.frame else { print("no frame"); continue }
    let image = CIImage(cvPixelBuffer: b)
    guard let cg = ctx.createCGImage(image, from: image.extent) else { continue }
    let url = out.appendingPathComponent(String(format: "pixy-%02d.png", i))
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { continue }
    CGImageDestinationAddImage(dest, cg, nil)
    CGImageDestinationFinalize(dest)
    print("saved", url.lastPathComponent, cg.width, "x", cg.height)
    Thread.sleep(forTimeInterval: 0.5)
}
session.stopRunning()
