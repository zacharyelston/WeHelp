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

    let camera = Camera()
    private var history: [String] = []   // best matching reading per recent frame, "" for none

    init() {
        camera.onFrame = { [weak self] buffer in
            // On the camera queue: Vision only. Matching runs on the main actor.
            let lines = ImprintReading.lines(in: buffer)
            let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
            Task { @MainActor in self?.handle(lines, frame: size) }
        }
        Task { @MainActor in
            await self.load()
            self.cameraError = await self.camera.start()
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

    /// Freeze the screen on the last frame read, or go back to live.
    @MainActor
    func togglePause() async {
        if paused {
            paused = false
            still = nil
            history = []
            camera.setPaused(false)
        } else {
            paused = true
            camera.setPaused(true)
            still = await camera.snapshot()
        }
    }

    /// Reads a chosen photo the same way as a camera frame (the simulator has no camera).
    @MainActor
    func read(photo: UIImage) async {
        paused = true
        camera.setPaused(true)
        still = photo
        history = []
        let size = photo.size
        let lines: [TextLine] = await Task.detached(priority: .userInitiated) {
            guard let cg = photo.cgImage else { return [] }
            return ImprintReading.lines(in: cg, orientation: CGImagePropertyOrientation(photo.imageOrientation))
        }.value
        handle(lines, frame: size, steady: false)
    }

    @MainActor
    private func handle(_ lines: [TextLine], frame: CGSize, steady: Bool = true) {
        guard index != nil else { return }
        if frame != frameSize {
            frameSize = frame
            // A square, 60% of the frame's narrower side, centred a little above
            // the middle so the shortlist panel does not cover it.
            let side = min(frame.width, frame.height) * 0.6
            let w = side / frame.width, h = side / frame.height
            guide = CGRect(x: (1 - w) / 2, y: max(0, 0.36 - h / 2), width: w, height: h)
        }
        let inGuide = lines.filter { guide.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }

        seen = inGuide.compactMap { line in
            let scored = line.readings.filter { $0.count >= 2 }.map { ($0, score($0)) }
            guard let best = scored.max(by: { $0.1 < $1.1 }) else { return nil }
            return SeenText(text: best.0, box: line.box, score: best.1)
        }

        // Lines or halves of one imprint ("44" over "329") read as separate
        // pieces; also try them joined. The search accepts either order.
        var options = seen.map { ($0.text, $0.score) }
        if (2...4).contains(seen.count) {
            let ordered = seen.sorted { abs($0.box.midY - $1.box.midY) > 0.02 ? $0.box.midY < $1.box.midY : $0.box.minX < $1.box.minX }
            let joined = ordered.map(\.text).joined()
            options.append((joined, score(joined)))
        }
        let best = options.filter { $0.1 >= PillIndex.confidentScore }.max(by: { $0.1 < $1.1 })?.0 ?? ""

        // Live frames flicker; keep the reading most frames agree on.
        if steady {
            history = Array((history + [best]).suffix(6))
            let counts = Dictionary(history.filter { !$0.isEmpty }.map { ($0, 1) }, uniquingKeysWith: +)
            if let top = counts.max(by: { $0.value < $1.value }), top.value >= 2 { setReading(top.key) }
            else if history.allSatisfy(\.isEmpty) { setReading(nil) }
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
        index?.search(imprint: text, color: color, shape: shape, limit: 1).candidates.first?.score ?? 0
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
