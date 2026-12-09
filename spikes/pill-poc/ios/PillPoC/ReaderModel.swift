import CoreImage
import Foundation
import ImageIO
import Observation
import PillSearch
import PillVision
import UIKit

/// A piece of text Vision found in the current frame, drawn over the picture.
struct SeenText: Identifiable {
    let id = UUID()
    let text: String         // the reading that best matches a real imprint
    let box: CGRect          // normalised, origin top-left
    let score: Double        // best index match for `text`, 0...1
    var matches: Bool { score >= PillIndex.confidentScore }
}

/// Reads imprints from the camera (or a chosen photo), matches each reading
/// against the bundled index, and keeps a shortlist for the steadiest one.
/// Vision cannot be given the list of valid imprints (its custom words are
/// ignored when language correction is off), so the index is applied here.
@Observable
final class ReaderModel {
    static let colors = ["", "white", "yellow", "orange", "pink", "red", "brown", "blue", "green", "purple", "gray", "black", "turquoise"]
    static let shapes = ["", "round", "oval", "capsule", "rectangle", "triangle", "square", "diamond", "pentagon", "hexagon", "octagon", "tear"]

    /// Only text whose centre is in this part of the frame is read as an
    /// imprint, so labels and packaging around the pill are ignored.
    /// Normalised; recomputed as a square once the frame size is known.
    private(set) var guide = CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.32)

    var color = "" { didSet { refreshResult() } }
    var shape = "" { didSet { refreshResult() } }

    private(set) var index: PillIndex?
    private(set) var loadError: String?
    private(set) var cameraError: String?
    private(set) var frameSize: CGSize = .zero
    private(set) var seen: [SeenText] = []
    private(set) var reading: String?
    private(set) var result: SearchResult?
    /// A frozen frame or a chosen photo; nil while the camera is live.
    private(set) var still: UIImage?
    private(set) var paused = false
    private(set) var capturing = false
    /// Recording frames for a relief picture (the record button).
    private(set) var recording = false
    private(set) var recordedFrames = 0
    /// While frames are combined, 0...1; nil otherwise.
    private(set) var combining: Double?
    static let maxRecordSeconds = 9.0
    private let recorder = FrameRecorder()
    /// Zoom relative to the main lens, as last set or read.
    private(set) var zoom = 2.0
    private(set) var settings: Camera.Settings?
    /// Where the person last tapped to focus, in view points; cleared after a moment.
    private(set) var focusMark: CGPoint?
    private var settingsAt = Date.distantPast
    /// A photo waiting for its note; the note sheet is open while this is set.
    var draft: CaptureDraft?
    let store = CaptureStore()

    let camera = Camera()
    private var history: [String] = []   // best matching reading per recent frame, "" for none
    private var recentPieces: [(text: String, at: Date)] = []   // live readings from the last ~2 s
    private var liveLog: [String: Date] = [:]   // every live reading (and join) from the last 10 s, for the note sheet
    private var readingAt = Date.distantPast    // when the panel's reading last had support
    /// The on-device model's last live reading. Slower than Vision (about a
    /// second), so it runs on one frame every two seconds at most.
    private var modelReading: (text: String, at: Date)?
    private let modelGate = ModelGate()

    init() {
        camera.onFrame = { [weak self] buffer in
            // On the camera queue: Vision only. Matching runs on the main actor.
            let lines = ImprintReading.lines(in: buffer)
            let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
            Task { @MainActor in self?.handle(lines, frame: size) }
            // Vision misses stamped two-line and curved imprints; now and then
            // ask the on-device model about the guide square of this frame.
            if let self, self.modelGate.start(every: 2), let square = Self.guideImage(buffer, size: size) {
                Task {
                    let text = await ModelReader.read(square)
                    self.modelGate.finish()
                    await MainActor.run { if let text { self.modelReading = (text, Date()) } }
                }
            }
        }
        camera.onRecordFrame = { [weak self] buffer in
            // On the camera queue: copy the band round the guide square, grey.
            guard let self else { return }
            let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
            if let frame = LightStack.greyCrop(buffer, rect: Self.recordBand(for: size)) {
                let n = self.recorder.append(frame, size: size)
                Task { @MainActor in self.recordedFrames = n }
            }
        }
        Task { @MainActor in
            await self.load()
            self.cameraError = await self.camera.start()
            await self.refreshSettings()
        }
    }

    @MainActor
    private func load() async {
        guard let url = Bundle.main.url(forResource: "pills", withExtension: "tsv") else {
            loadError = "pills.tsv is not in the app. Run spikes/pill-poc/prepare.sh, then build again."
            return
        }
        do {
            index = try await Task.detached(priority: .userInitiated) { try PillIndex(contentsOf: url) }.value
        } catch {
            loadError = "The index could not be read: \(error)"
        }
    }

    /// Takes a full-resolution photo, reads it, and opens the note sheet.
    @MainActor
    func capture() async {
        guard !capturing else { return }
        capturing = true
        defer { capturing = false }
        paused = true
        camera.setPaused(true)
        // What the camera saw just before the shutter: readings come and go
        // faster than a finger, so the sheet offers them alongside the photo's.
        let cutoff = Date().addingTimeInterval(-10)
        let live = liveLog.filter { $0.value > cutoff }.map(\.key)
            .map { ($0, score($0)) }.sorted { $0.1 > $1.1 }.prefix(12).map(\.0)
        guard let photo = await camera.capturePhoto() else { resume(); return }
        await read(photo: photo, live: Array(live))
        draft?.camera = settings
    }

    /// Reads a photo (taken, or chosen from the library: the simulator has no
    /// camera), shows the readings over it, and opens the note sheet. A photo
    /// gets the slower reading `pillread` uses: a grey high-contrast copy too.
    @MainActor
    func read(photo: UIImage, live: [String] = []) async {
        paused = true
        camera.setPaused(true)
        history = []
        recentPieces = []
        modelReading = nil
        guard let upright = photo.upright() else { resume(); return }
        still = UIImage(cgImage: upright)
        let size = CGSize(width: upright.width, height: upright.height)
        let guide = guideRect(for: size)
        let (lines, readings): ([TextLine], [String]) = await Task.detached(priority: .userInitiated) {
            let crop = CGRect(x: guide.minX * size.width, y: guide.minY * size.height,
                              width: guide.width * size.width, height: guide.height * size.height).integral
            let inGuide = upright.cropping(to: crop) ?? upright
            return (ImprintReading.lines(in: upright), ImprintReading.readings(in: inGuide))
        }.value
        // The on-device model on the guide square, and on its middle: on the
        // test photos the tighter crop read curved text better.
        let model = await Self.modelReadings(upright, guide: guide)
        handle(lines, frame: size, steady: false)
        var seenTexts = Set<String>()
        let all = (seen.map(\.text) + readings).filter { $0.count >= 2 && seenTexts.insert($0).inserted }
        draft = CaptureDraft(photo: UIImage(cgImage: upright), readings: all, live: live, model: model, color: color, shape: shape)
        if let best = (model + all).max(by: { score($0) < score($1) }), score(best) >= PillIndex.confidentScore {
            setReading(best)
        }
    }

    private static func modelReadings(_ image: CGImage, guide: CGRect) async -> [String] {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let square = CGRect(x: guide.minX * w, y: guide.minY * h, width: guide.width * w, height: guide.height * h).integral
        let middle = CGRect(x: square.minX + square.width / 4, y: square.minY + square.height / 6,
                            width: square.width / 2, height: square.height / 2).integral
        var out: [String] = []
        for rect in [square, middle] {
            if let crop = image.cropping(to: rect), let text = await ModelReader.read(crop), !out.contains(text) {
                out.append(text)
            }
        }
        return out
    }

    /// Starts or stops recording. Recording stops by itself after
    /// `maxRecordSeconds`. Keep the phone and the light still and turn the
    /// stage (or keep the pill still and move the light).
    @MainActor
    func toggleRecording() async {
        if recording { await stopRecording(); return }
        guard !capturing, combining == nil else { return }
        recorder.reset()
        recordedFrames = 0
        seen = []
        setReading(nil)
        recording = true
        await camera.setRecording(true)
        await refreshSettings()
        let started = Date()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.maxRecordSeconds))
            if recording, Date().timeIntervalSince(started) >= Self.maxRecordSeconds - 0.1 { await stopRecording() }
        }
    }

    @MainActor
    private func stopRecording() async {
        guard recording else { return }
        recording = false
        await camera.setRecording(false)
        paused = true
        camera.setPaused(true)
        let held = settings
        let (frames, size) = recorder.take()
        guard frames.count >= 8 else {
            resume()
            return
        }
        combining = 0
        let progress: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in self?.combining = value }
        }
        let result = await Task.detached(priority: .userInitiated) { LightStack.combine(frames, progress: progress) }.value
        combining = nil
        guard let result else { resume(); return }

        // The guide square within the band, for reading and for the record.
        let band = Self.recordBand(for: size)
        let g = Self.guideRect(for: size)
        let square = CGRect(x: g.minX * size.width, y: g.minY * size.height - band.minY,
                            width: g.width * size.width, height: g.height * size.height).integral
        let relief = result.relief.cropping(to: square) ?? result.relief
        let mean = result.mean.cropping(to: square) ?? result.mean
        still = UIImage(cgImage: relief)
        let readings = await Task.detached(priority: .userInitiated) {
            ImprintReading.readings(in: relief) + ImprintReading.readings(in: Self.inverted(relief) ?? relief)
        }.value
        var model: [String] = []
        for image in [relief, mean] {
            if let text = await ModelReader.read(image), !model.contains(text) { model.append(text) }
        }
        var seenTexts = Set<String>()
        let all = readings.filter { $0.count >= 2 && seenTexts.insert($0).inserted }
        if let best = (model + all).max(by: { score($0) < score($1) }), score(best) >= PillIndex.confidentScore {
            setReading(best)
        }
        draft = CaptureDraft(photo: UIImage(cgImage: relief), readings: all, model: model,
                             frames: result.used, extras: ["mean.jpg": UIImage(cgImage: mean)],
                             angles: result.angles.map { ($0 * 10).rounded() / 10 }, camera: held,
                             color: color, shape: shape)
        await refreshSettings()
    }

    /// The rows of a frame kept while recording: the full width, from a bit
    /// above the guide square to a bit below. Lining frames up needs the
    /// paper round the pill; the square alone was too little (pillstack).
    static func recordBand(for frame: CGSize) -> CGRect {
        let g = guideRect(for: frame)
        let margin = 0.08 * frame.height
        let top = max(0, g.minY * frame.height - margin)
        let bottom = min(frame.height, g.maxY * frame.height + margin)
        return CGRect(x: 0, y: top, width: frame.width, height: bottom - top).integral
    }

    private static func inverted(_ image: CGImage) -> CGImage? {
        let ci = CIImage(cgImage: image).applyingFilter("CIColorInvert")
        return ciContext.createCGImage(ci, from: ci.extent)
    }

    @MainActor
    func refreshSettings() async {
        settings = await camera.settings()
        if let z = settings?.zoom { zoom = z }
    }

    @MainActor
    func setZoom(_ value: Double) {
        let top = settings?.maxZoom ?? 10
        zoom = max(1, min(top, value))
        camera.setZoom(zoom)
    }

    /// Tap to focus: `point` in a view of `viewSize` showing the frame filled.
    @MainActor
    func focus(at point: CGPoint, viewSize: CGSize) {
        guard !recording, still == nil, viewSize.width > 0 else { return }
        let frame = frameSize == .zero ? viewSize : frameSize
        let scale = max(viewSize.width / frame.width, viewSize.height / frame.height)
        let shown = CGSize(width: frame.width * scale, height: frame.height * scale)
        let nx = (point.x - (viewSize.width - shown.width) / 2) / shown.width
        let ny = (point.y - (viewSize.height - shown.height) / 2) / shown.height
        // Upright portrait frame to the back camera's landscape sensor.
        camera.focus(at: CGPoint(x: min(max(ny, 0), 1), y: min(max(1 - nx, 0), 1)))
        focusMark = point
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            if focusMark == point { focusMark = nil }
            await refreshSettings()
        }
    }

    /// Back to the live camera.
    @MainActor
    func resume() {
        paused = false
        still = nil
        history = []
        recentPieces = []
        liveLog = [:]
        seen = []
        draft = nil
        setReading(nil)
        if cameraError == nil { camera.setPaused(false) }
    }

    /// Readings with how well each matches a real imprint, best first.
    func ranked(_ readings: [String], color: String, shape: String) -> [ScoredRead] {
        readings.map { ScoredRead(text: $0, score: score($0, color: color, shape: shape)) }
            .sorted { $0.score > $1.score }
    }

    /// A longer shortlist than the live panel's, so a right answer in sixth
    /// place can still be picked.
    func shortlist(for reading: String, color: String, shape: String) -> SearchResult? {
        index?.search(imprint: reading, color: color, shape: shape, limit: 10)
    }

    @MainActor
    private func handle(_ lines: [TextLine], frame: CGSize, steady: Bool = true) {
        guard index != nil else { return }
        if frame != frameSize {
            frameSize = frame
            guide = guideRect(for: frame)
        }
        let inGuide = lines.filter { guide.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }

        seen = inGuide.compactMap { line in
            let scored = line.readings.filter { $0.count >= 2 }.map { ($0, score($0)) }
            guard let best = scored.max(by: { $0.1 < $1.1 }) else { return nil }
            return SeenText(text: best.0, box: line.box, score: best.1)
        }

        // Lines or halves of one imprint ("44" over "329") read as separate
        // pieces; also try them joined. The search accepts either order.
        let now = Date()
        var options = seen.map { ($0.text, $0.score) }
        if (2...4).contains(seen.count) {
            let ordered = seen.sorted { abs($0.box.midY - $1.box.midY) > 0.02 ? $0.box.midY < $1.box.midY : $0.box.minX < $1.box.minX }
            let joined = ordered.map(\.text).joined()
            options.append((joined, score(joined)))
        }
        if steady, let m = modelReading, now.timeIntervalSince(m.at) < 4, !options.contains(where: { $0.0 == m.text }) {
            options.append((m.text, score(m.text)))
        }
        // Live, Vision often reads only one line of a two-line imprint per
        // frame ("44" in one, "291" in the next). Pool the pieces seen in the
        // last couple of seconds (each line's other candidates too, not only
        // its best) and try each pair joined as well.
        if steady {
            let pieces = inGuide.flatMap { $0.readings.filter { $0.count >= 2 } }
            for piece in pieces {
                recentPieces.removeAll { $0.text == piece }
                recentPieces.append((piece, now))
            }
            recentPieces = Array(recentPieces.filter { now.timeIntervalSince($0.at) < 2 }.suffix(8))
            let texts = recentPieces.map(\.text)
            for i in texts.indices {
                for j in texts.indices where j > i {
                    let a = texts[i], b = texts[j]
                    guard !a.contains(b), !b.contains(a) else { continue }
                    let joined = a + b
                    if !options.contains(where: { $0.0 == joined }) { options.append((joined, score(joined))) }
                }
            }
        }
        // A tie goes to the longer reading: "44291" over "291" when both match.
        let best = options.filter { $0.1 >= PillIndex.confidentScore }
            .max(by: { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.count < $1.0.count })?.0 ?? ""

        // The lens moves as it focuses: show where it is about once a second.
        if steady, now.timeIntervalSince(settingsAt) > 1 {
            settingsAt = now
            Task { @MainActor in await refreshSettings() }
        }
        // Live frames flicker; keep the reading most frames agree on, and keep
        // it up for five seconds after the last frame that supported it.
        if steady {
            for (text, _) in options { liveLog[text] = now }
            if liveLog.count > 60 { liveLog = liveLog.filter { now.timeIntervalSince($0.value) < 10 } }
            history = Array((history + [best]).suffix(6))
            let counts = Dictionary(history.filter { !$0.isEmpty }.map { ($0, 1) }, uniquingKeysWith: +)
            if let top = counts.max(by: { $0.value < $1.value }), top.value >= 2 {
                readingAt = now
                setReading(top.key)
            } else if now.timeIntervalSince(readingAt) > 5 {
                setReading(nil)
            }
        } else {
            setReading(best.isEmpty ? nil : best)
        }
    }

    private func setReading(_ text: String?) {
        guard text != reading else { return }
        reading = text
        refreshResult()
    }

    private func refreshResult() {
        guard let index, let reading else { result = nil; return }
        result = index.search(imprint: reading, color: color, shape: shape)
    }

    private func score(_ text: String) -> Double {
        score(text, color: color, shape: shape)
    }

    private func score(_ text: String, color: String, shape: String) -> Double {
        index?.search(imprint: text, color: color, shape: shape, limit: 1).candidates.first?.score ?? 0
    }

    /// A square, 60% of the frame's narrower side, centred a little above the
    /// middle so the shortlist panel does not cover it. Normalised, top-left.
    private func guideRect(for frame: CGSize) -> CGRect { Self.guideRect(for: frame) }

    /// The guide square of a live frame as an image, for the model.
    private static func guideImage(_ buffer: CVPixelBuffer, size: CGSize) -> CGImage? {
        let g = guideRect(for: size)
        // Core Image's origin is bottom-left; the guide's is top-left.
        let rect = CGRect(x: g.minX * size.width, y: (1 - g.maxY) * size.height,
                          width: g.width * size.width, height: g.height * size.height).integral
        let image = CIImage(cvPixelBuffer: buffer).cropped(to: rect)
        return ciContext.createCGImage(image, from: rect)
    }
    private static let ciContext = CIContext()

    private static func guideRect(for frame: CGSize) -> CGRect {
        let side = min(frame.width, frame.height) * 0.6
        let w = side / frame.width, h = side / frame.height
        return CGRect(x: (1 - w) / 2, y: max(0, 0.36 - h / 2), width: w, height: h)
    }
}

/// Frames copied while recording, from the camera queue. Capped at ten a
/// second for `maxRecordSeconds`; about 1 MB each.
final class FrameRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var frames: [CGImage] = []
    private var size: CGSize = .zero     // the camera frame the crops came from

    func append(_ frame: CGImage, size: CGSize) -> Int {
        lock.lock(); defer { lock.unlock() }
        if frames.count < 100 { frames.append(frame) }
        self.size = size
        return frames.count
    }

    func take() -> ([CGImage], CGSize) {
        lock.lock(); defer { lock.unlock() }
        let out = (frames, size)
        frames = []
        return out
    }

    func reset() { _ = take() }
}

/// Lets one model request run at a time, at most once per interval.
/// Called from the camera queue and from tasks, hence the lock.
final class ModelGate: @unchecked Sendable {
    private let lock = NSLock()
    private var busy = false
    private var last = Date.distantPast

    func start(every interval: TimeInterval) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !busy, Date().timeIntervalSince(last) >= interval, ModelReader.unavailableReason == nil else { return false }
        busy = true
        last = Date()
        return true
    }

    func finish() {
        lock.lock(); busy = false; lock.unlock()
    }
}

/// A reading with how well it matches a real imprint, 0...1.
struct ScoredRead: Identifiable {
    let text: String
    let score: Double
    var id: String { text }
}

/// A photo waiting for the person's note.
struct CaptureDraft: Identifiable {
    let id = UUID()
    let date = Date()
    let photo: UIImage
    let readings: [String]       // from the photo
    var live: [String] = []      // seen live in the seconds before it, best first
    var model: [String] = []     // read from the photo by the on-device model
    var frames: Int? = nil       // a recording: frames combined into `photo`
    var extras: [String: UIImage] = [:]   // saved beside the photo
    var angles: [Double]? = nil  // a recording: each frame's turn, degrees
    var camera: Camera.Settings? = nil
    var color: String
    var shape: String
}

extension UIImage {
    /// The picture drawn upright, so pixel positions match what is on screen
    /// and Vision needs no orientation.
    func upright() -> CGImage? {
        if imageOrientation == .up, let cg = cgImage { return cg }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size.width * scale, height: size.height * scale), format: format)
            .image { _ in draw(in: CGRect(origin: .zero, size: CGSize(width: size.width * scale, height: size.height * scale))) }
            .cgImage
    }
}
