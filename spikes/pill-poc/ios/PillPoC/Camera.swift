import AVFoundation
import CoreImage
import SwiftUI
import UIKit

/// The back camera, for reading imprints live. Frames are delivered upright
/// (portrait) on a background queue, a few per second, and never saved.
/// `capturePhoto` takes a full-resolution still when the person asks.
/// Its mutable state is touched only on `queue`, hence the unchecked Sendable.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    /// Called on the camera queue with an upright frame.
    var onFrame: ((CVPixelBuffer) -> Void)?
    /// While recording, called on the camera queue instead of `onFrame`, up
    /// to ten frames a second.
    var onRecordFrame: ((CVPixelBuffer) -> Void)?

    private let queue = DispatchQueue(label: "pillpoc.camera")
    private let photoOutput = AVCapturePhotoOutput()
    private var photoDone: CheckedContinuation<UIImage?, Never>?
    private var configured = false
    private var paused = false
    private var recording = false
    private var lastRecord = Date.distantPast
    private var lastRun = Date.distantPast
    private var lastBuffer: CVPixelBuffer?   // the last frame read, for when a still fails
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

    /// Returns once the camera queue has switched, so no frame is lost or late.
    func setRecording(_ value: Bool) async {
        await withCheckedContinuation { done in
            queue.async {
                self.recording = value
                self.lastRecord = .distantPast
                done.resume()
            }
        }
    }


    /// A full-resolution still, upright. If the still fails or takes more
    /// than five seconds, the last live frame instead, so the shutter always
    /// gives a picture while the camera runs. Nil only if there is neither.
    func capturePhoto() async -> UIImage? {
        await withCheckedContinuation { done in
            queue.async {
                guard self.configured, self.photoDone == nil else { return done.resume(returning: self.lastFrameImage()) }
                self.photoDone = done
                let settings = AVCapturePhotoSettings()
                settings.maxPhotoDimensions = self.photoOutput.maxPhotoDimensions
                settings.photoQualityPrioritization = .quality
                self.photoOutput.capturePhoto(with: settings, delegate: self)
                self.queue.asyncAfter(deadline: .now() + 5) { self.finishPhoto(nil) }
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = photo.fileDataRepresentation().flatMap(UIImage.init(data:))
        queue.async { self.finishPhoto(image) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        // Covers a capture that failed before any photo was processed.
        if error != nil { queue.async { self.finishPhoto(nil) } }
    }

    /// On `queue`. Resumes the waiting capture once; later calls do nothing.
    private func finishPhoto(_ image: UIImage?) {
        guard let done = photoDone else { return }
        photoDone = nil
        done.resume(returning: image ?? lastFrameImage())
    }

    /// On `queue`.
    private func lastFrameImage() -> UIImage? {
        guard let buffer = lastBuffer else { return nil }
        let ci = CIImage(cvPixelBuffer: buffer)
        return CIContext().createCGImage(ci, from: ci.extent).map { UIImage(cgImage: $0) }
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

        // Stills at the largest size this format allows, not the 1080p of the
        // live frames: an imprint is a small part of the picture.
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            if let largest = device.activeFormat.supportedMaxPhotoDimensions.max(by: { $0.width * $0.height < $1.width * $1.height }) {
                photoOutput.maxPhotoDimensions = largest
            }
            photoOutput.maxPhotoQualityPrioritization = .quality
            if let connection = photoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
        session.commitConfiguration()

        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
            // Start at 2x the main (wide) camera so a pill fills more of the
            // frame from a distance the camera can focus at. On a multi-camera
            // phone, zoom 1 is the ultra-wide; the wide starts at the first
            // switch-over factor.
            let wide = device.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat(truncating: $0) } ?? 1
            device.videoZoomFactor = min(wide * 2, device.activeFormat.videoMaxZoomFactor)
            device.unlockForConfiguration()
        }
        configured = true
        return nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if recording {
            guard Date().timeIntervalSince(lastRecord) >= 0.1,
                  let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            lastRecord = Date()
            onRecordFrame?(buffer)
            return
        }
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
