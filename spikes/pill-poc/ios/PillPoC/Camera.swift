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
    private var device: AVCaptureDevice?
    /// Zoom factor of the main (wide) lens: 1 on a single-camera phone, the
    /// first switch-over factor where zoom 1 is an ultra-wide.
    private var wideFactor: CGFloat = 1
    private var paused = false
    private var recording = false
    private var lastRecord = Date.distantPast
    private var lastRun = Date.distantPast
    private var lastBuffer: CVPixelBuffer?   // the last frame read, for when a still fails
    private let minInterval: TimeInterval = 0.25
    private var watchers: [NSObjectProtocol] = []

    /// Called on the main queue when the camera stops by itself (another
    /// session took it, the phone ran hot, an error) with why, and with nil
    /// when it runs again. The camera restarts itself where it can.
    var onProblem: ((String?) -> Void)?

    private func watchSession() {
        guard watchers.isEmpty else { return }
        let centre = NotificationCenter.default
        watchers.append(centre.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
            let reason = raw.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
            let why: String
            switch reason {
            case .videoDeviceInUseByAnotherClient: why = "another camera session took the camera"
            case .videoDeviceNotAvailableDueToSystemPressure: why = "the phone is too hot"
            case .videoDeviceNotAvailableWithMultipleForegroundApps: why = "another app is in front"
            case .videoDeviceNotAvailableInBackground: why = "the app went to the background"
            default: why = "reason \(raw.map(String.init) ?? "unknown")"
            }
            self?.onProblem?("Camera stopped: \(why).")
        })
        watchers.append(centre.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
            self?.onProblem?(nil)
            self?.restart()
        })
        watchers.append(centre.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            self?.onProblem?("Camera error \(error.map { String($0.code.rawValue) } ?? "?"); restarting.")
            self?.restart()
        })
    }

    private func restart() {
        queue.async {
            guard self.configured, !self.session.isRunning else { return }
            self.session.startRunning()
            let running = self.session.isRunning
            DispatchQueue.main.async { if running { self.onProblem?(nil) } }
        }
    }

    /// Nil when it started; otherwise why not.
    func start() async -> String? {
        guard Self.device() != nil else { return "This device has no camera. Choose a photo instead." }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            return "Camera access is off. Turn it on in Settings, or choose a photo."
        }
        return await withCheckedContinuation { done in
            queue.async {
                let error = self.configure()
                if error == nil {
                    self.watchSession()
                    self.session.startRunning()
                }
                done.resume(returning: error)
            }
        }
    }

    /// When the camera screen closes.
    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    func setPaused(_ value: Bool) {
        queue.async { self.paused = value }
    }

    /// Returns once the camera queue has switched, so no frame is lost or late.
    func setRecording(_ value: Bool) async {
        await withCheckedContinuation { done in
            queue.async {
                self.hold(value)
                self.recording = value
                self.lastRecord = .distantPast
                done.resume()
            }
        }
    }


    /// What the camera is doing, for the screen and for a saved record.
    struct Settings: Sendable, Codable {
        var zoom: Double             // relative to the main lens (1 = 1x)
        var maxZoom: Double
        var minFocusMM: Int          // closest the lens focuses, from the device
        var lensPosition: Double     // 0 near ... 1 far
        var iso: Double
        var exposureMS: Double
        var locked: Bool             // focus, exposure and white balance held
        var camera: String
    }

    func settings() async -> Settings? {
        await withCheckedContinuation { done in
            queue.async {
                guard let d = self.device else { return done.resume(returning: nil) }
                done.resume(returning: Settings(
                    zoom: Double(d.videoZoomFactor / self.wideFactor),
                    maxZoom: Double(self.maxZoomFactor(d) / self.wideFactor),
                    minFocusMM: d.minimumFocusDistance,
                    lensPosition: Double(d.lensPosition),
                    iso: Double(d.iso),
                    exposureMS: d.exposureDuration.seconds * 1000,
                    locked: d.focusMode == .locked,
                    camera: d.localizedName))
            }
        }
    }

    /// Digital zoom beyond about 10x of the main lens only enlarges pixels.
    private func maxZoomFactor(_ d: AVCaptureDevice) -> CGFloat {
        min(d.activeFormat.videoMaxZoomFactor, wideFactor * 10)
    }

    /// Zoom relative to the main lens (2 = 2x).
    func setZoom(_ zoom: Double) {
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            d.videoZoomFactor = max(d.minAvailableVideoZoomFactor, min(self.maxZoomFactor(d), CGFloat(zoom) * self.wideFactor))
            d.unlockForConfiguration()
        }
    }

    /// Focus and expose on a point: normalised, in the sensor's landscape
    /// orientation, as AVCaptureDevice wants it.
    func focus(at point: CGPoint) {
        queue.async {
            guard let d = self.device, d.focusMode != .locked, (try? d.lockForConfiguration()) != nil else { return }
            if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = point }
            if d.isFocusModeSupported(.autoFocus) { d.focusMode = .autoFocus }   // focus once on the point
            if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = point }
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            d.unlockForConfiguration()
        }
    }

    /// Back to focusing on the middle continuously.
    func resetFocus() {
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5) }
            if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5) }
            if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            d.unlockForConfiguration()
        }
    }

    /// While recording, hold focus, exposure and white balance where they
    /// are: the change in shading between frames is the signal, and auto
    /// exposure would even it out. Released after.
    private func hold(_ on: Bool) {
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        if on {
            if d.isFocusModeSupported(.locked) { d.focusMode = .locked }
            if d.isExposureModeSupported(.locked) { d.exposureMode = .locked }
            if d.isWhiteBalanceModeSupported(.locked) { d.whiteBalanceMode = .locked }
        } else {
            if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
        }
        d.unlockForConfiguration()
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
            wideFactor = wide
            device.videoZoomFactor = min(wide * 2, device.activeFormat.videoMaxZoomFactor)
            device.isSubjectAreaChangeMonitoringEnabled = false
            device.unlockForConfiguration()
        }
        self.device = device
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
