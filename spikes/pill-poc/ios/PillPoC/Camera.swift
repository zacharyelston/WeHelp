import AVFoundation
import CoreImage
import SwiftUI
import UIKit

/// The back camera, for reading imprints live. Frames are delivered upright
/// (portrait) on a background queue, a few per second, and never saved.
/// Its mutable state is touched only on `queue`, hence the unchecked Sendable.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    /// Called on the camera queue with an upright frame.
    var onFrame: ((CVPixelBuffer) -> Void)?

    private let queue = DispatchQueue(label: "pillpoc.camera")
    private var configured = false
    private var paused = false
    private var lastRun = Date.distantPast
    private var lastBuffer: CVPixelBuffer?
    private let minInterval: TimeInterval = 0.25

    /// Nil when it started; otherwise why not.
    func start() async -> String? {
        guard Self.device() != nil else { return "This device has no camera. Choose a photo instead." }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            return "Camera access is off. Turn it on in Settings, or choose a photo."
        }
        return await withCheckedContinuation { done in
            queue.async {
                let error = self.configure()
                if error == nil { self.session.startRunning() }
                done.resume(returning: error)
            }
        }
    }

    func setPaused(_ value: Bool) {
        queue.async { self.paused = value }
    }

    /// The last frame that was read, as a picture, to freeze the screen on.
    func snapshot() async -> UIImage? {
        await withCheckedContinuation { done in
            queue.async {
                guard let buffer = self.lastBuffer else { return done.resume(returning: nil) }
                let ci = CIImage(cvPixelBuffer: buffer)
                let cg = CIContext().createCGImage(ci, from: ci.extent)
                done.resume(returning: cg.map { UIImage(cgImage: $0) })
            }
        }
    }

    /// A camera that switches to macro on its own where the phone has one,
    /// because a pill is read from a few centimetres away.
    private static func device() -> AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera],
            mediaType: .video, position: .back
        ).devices.first
    }

    private func configure() -> String? {
        if configured { return nil }
        guard let device = Self.device(), let input = try? AVCaptureDeviceInput(device: device) else {
            return "The camera could not be opened."
        }
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080
        guard session.canAddInput(input) else { session.commitConfiguration(); return "The camera could not be opened." }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { session.commitConfiguration(); return "The camera could not be opened." }
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        session.commitConfiguration()

        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
            device.unlockForConfiguration()
        }
        configured = true
        return nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !paused, Date().timeIntervalSince(lastRun) >= minInterval,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastRun = Date()
        lastBuffer = buffer
        onFrame?(buffer)
    }
}

/// Shows the camera full screen, cropped to fill like the frames are drawn over it.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        if let connection = view.previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        if let connection = view.previewLayer.connection, connection.isVideoRotationAngleSupported(90),
           connection.videoRotationAngle != 90 {
            connection.videoRotationAngle = 90
        }
    }
}
