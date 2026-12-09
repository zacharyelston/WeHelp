import CoreImage
import Foundation
import ImageIO
import Observation
import PhotosUI
import PillSearch
import PillVision
import SwiftUI
import UIKit

/// One test of one pill, front and back. Each side comes from the app's
/// camera (CameraModel) or from photos and movies the person picks from
/// their library, taken with the Camera app (it has the zoom, focus and
/// steadiness the app's camera lacks). Library media: the pill is found and
/// read with Vision and the on-device model. When both sides are read, the
/// note sheet also tries each front reading joined to each back reading
/// ("J;44"), which is how the index stores two-sided imprints.
///
/// - One photo: the square round the pill is read.
/// - Two photos: each is read.
/// - Three or more photos, or a movie: under light from different sides
///   (the light moved, or the stage turned under it). The frames are lined
///   up on the paper and combined into one relief picture where a stamped
///   imprint shows (LightStack), and that is read too.
@Observable
final class ReaderModel {
    static let colors = ["", "white", "yellow", "orange", "pink", "red", "brown", "blue", "green", "purple", "gray", "black", "turquoise"]
    static let shapes = ["", "round", "oval", "capsule", "rectangle", "triangle", "square", "diamond", "pentagon", "hexagon", "octagon", "tear"]

    /// Carried into each note sheet; set there.
    var color = ""
    var shape = ""

    private(set) var index: PillIndex?
    private(set) var loadError: String?
    enum Side: String, CaseIterable, Identifiable {
        case front, back
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    /// What is being done, while picked media are read, and for which side.
    private(set) var status: String?
    private(set) var progress: Double?
    private(set) var problem: String?
    private(set) var busySide: Side?
    private(set) var problemSide: Side?
    /// Each side once read, from the camera or the library.
    private(set) var sides: [Side: CaptureDraft] = [:]
    /// The submission waiting for its note; the note sheet is open while set.
    var draft: CaptureDraft?
    let store = CaptureStore()
    /// A side just read from the library, before it is filed under its side.
    @ObservationIgnored private var pending: CaptureDraft?

    func set(_ side: Side, _ read: CaptureDraft) {
        sides[side] = read
        problem = nil
    }

    func clear(_ side: Side) { sides[side] = nil }

    /// After a save: start the next pill.
    func saved() { sides = [:] }

    /// The best reading of a side, for its card.
    func best(of side: Side) -> ScoredRead? {
        guard let d = sides[side] else { return nil }
        return ranked(Self.unique(d.model + d.readings + d.live), color: color, shape: shape).first
    }

    /// Opens the note sheet for whatever sides are read. With both, the
    /// front is the main photo, the back is saved beside it, and the top
    /// readings of each are tried joined.
    func review() {
        guard let first = sides[.front] ?? sides[.back] else { return }
        guard let front = sides[.front], let back = sides[.back] else {
            var only = first
            only.sideOf = Dictionary(Self.unique(first.model + first.readings + first.live).map { ($0, sides[.front] == nil ? "back" : "front") },
                                     uniquingKeysWith: { a, _ in a })
            only.sides = [(sides[.front] == nil ? "back" : "front"): SideRecord(first)]
            draft = only
            return
        }
        func top(_ d: CaptureDraft) -> [String] {
            ranked(Self.unique(d.model + d.readings + d.live), color: color, shape: shape).prefix(3).map(\.text)
        }
        var joined: [String] = []
        for a in top(front) { for b in top(back) where a != b { joined.append("\(a);\(b)") } }
        var sideOf: [String: String] = [:]
        for t in front.model + front.readings + front.live { sideOf[t] = "front" }
        for t in back.model + back.readings + back.live { sideOf[t] = sideOf[t] == nil ? "back" : "both" }
        for t in joined where sideOf[t] == nil { sideOf[t] = "front;back" }
        var extras = front.extras
        extras["back.jpg"] = back.photo
        for (name, image) in back.extras { extras["back-" + name] = image }
        draft = CaptureDraft(photo: front.photo, readings: Self.unique(front.readings + back.readings),
                             live: Self.unique(front.live + back.live), model: Self.unique(front.model + back.model),
                             frames: front.frames, extras: extras, angles: front.angles, media: front.media,
                             camera: front.camera, backPhoto: back.photo, joined: joined, sideOf: sideOf,
                             sides: ["front": SideRecord(front), "back": SideRecord(back)],
                             color: color, shape: shape)
    }

    init() {
        Task { @MainActor in await self.load() }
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

    // MARK: Picked media

    /// Reads picked photos or a movie as one side.
    @MainActor
    func open(_ items: [PhotosPickerItem], side: Side) async {
        guard status == nil, !items.isEmpty else { return }
        problem = nil
        progress = nil
        busySide = side
        problemSide = side
        defer { status = nil; progress = nil; busySide = nil }
        pending = nil
        defer { if let read = pending { pending = nil; set(side, read) } }
        if let movie = items.first(where: { $0.supportedContentTypes.contains { $0.conforms(to: .movie) } }) {
            status = "Opening the movie…"
            guard let file = try? await movie.loadTransferable(type: MovieFile.self) else {
                problem = "The movie could not be opened."
                return
            }
            defer { try? FileManager.default.removeItem(at: file.url) }
            await readMovie(file.url)
        } else {
            status = items.count == 1 ? "Opening the photo…" : "Opening \(items.count) photos…"
            var photos: [CGImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self), let image = Self.image(from: data) {
                    photos.append(image)
                }
            }
            guard !photos.isEmpty else { problem = "The photos could not be opened."; return }
            await readPhotos(photos)
        }
    }

    @MainActor
    private func readMovie(_ url: URL) async {
        status = "Taking frames out of the movie…"
        let frames = (try? await PillStack.frames(fromMovie: url)) ?? []
        guard frames.count >= 8 else { problem = "The movie gave only \(frames.count) frames; it needs about a second or more."; return }
        await combineAndRead(frames, minFrames: 8, kind: "movie")
    }

    @MainActor
    private func readPhotos(_ photos: [CGImage]) async {
        if photos.count >= 3 {
            await combineAndRead(photos, minFrames: 3, kind: "photos")
            return
        }
        status = "Finding the pill and reading it…"
        var visionReads: [String] = []
        var modelReads: [String] = []
        var squares: [CGImage] = []
        for photo in photos {
            let (square, vision, model) = await Self.readOne(photo)
            squares.append(square)
            visionReads += vision
            modelReads += model
        }
        var extras: [String: UIImage] = [:]
        for (i, square) in squares.enumerated().dropFirst() { extras["photo\(i + 1).jpg"] = UIImage(cgImage: square) }
        pending = CaptureDraft(photo: UIImage(cgImage: squares[0]), readings: Self.unique(visionReads), model: Self.unique(modelReads),
                             extras: extras, media: MediaInfo(kind: photos.count == 1 ? "photo" : "photos", count: photos.count,
                                                             size: [photos[0].width, photos[0].height], from: "library"),
                             color: color, shape: shape)
    }

    /// Lines the frames up, combines the light, and reads the relief picture,
    /// the averaged frames and the middle frame.
    @MainActor
    private func combineAndRead(_ frames: [CGImage], minFrames: Int, kind: String) async {
        status = "Lining up \(frames.count) \(kind == "movie" ? "frames" : "photos") and combining the light…"
        progress = 0
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in self?.progress = value }
        }
        let output = await Task.detached(priority: .userInitiated) {
            PillStack.combine(frames, minFrames: minFrames, progress: report)
        }.value
        progress = nil
        guard let output else {
            problem = "Could not line up enough of the \(kind == "movie" ? "frames" : "photos"). Keep the paper under the pill in view, and move slowly."
            return
        }
        status = "Reading the combined picture…"
        let relief = output.relief, mean = output.mean, still = output.still
        var vision = await Task.detached(priority: .userInitiated) {
            ImprintReading.readings(in: relief) + ImprintReading.readings(in: Self.inverted(relief) ?? relief)
                + ImprintReading.readings(in: still)
        }.value
        var model: [String] = []
        for image in [relief, mean, still] {
            if let text = await ModelReader.read(image) { model.append(text) }
        }
        // A short set of photos: read each one as well.
        if kind == "photos" {
            for photo in frames.prefix(6) {
                let (_, v, m) = await Self.readOne(photo)
                vision += v
                model += m
            }
        }
        pending = CaptureDraft(photo: UIImage(cgImage: relief), readings: Self.unique(vision), model: Self.unique(model),
                             frames: output.used,
                             extras: ["mean.jpg": UIImage(cgImage: mean), "still.jpg": UIImage(cgImage: still)],
                             angles: output.angles.map { ($0 * 10).rounded() / 10 },
                             media: MediaInfo(kind: kind, count: output.total, size: [frames[0].width, frames[0].height], from: "library"),
                             color: color, shape: shape)
    }

    /// The square round the pill in one photo, and what Vision and the model
    /// read in it. The model also gets a tighter square: on the test photos
    /// it read curved text better close up.
    private static func readOne(_ photo: CGImage) async -> (CGImage, [String], [String]) {
        let size = CGSize(width: photo.width, height: photo.height)
        let (vision, square, tight): ([String], CGImage, CGImage) = await Task.detached(priority: .userInitiated) {
            let box = PillFinder.find(in: photo) ?? CGRect(x: size.width * 0.3, y: size.height * 0.3,
                                                             width: size.width * 0.4, height: size.height * 0.4)
            let square = photo.cropping(to: PillFinder.square(around: box, scale: 1.4, in: size)) ?? photo
            let tight = photo.cropping(to: PillFinder.square(around: box, scale: 1.05, in: size)) ?? square
            return (ImprintReading.readings(in: square), square, tight)
        }.value
        var model: [String] = []
        for image in [square, tight] {
            if let text = await ModelReader.read(image) { model.append(text) }
        }
        return (square, vision, model)
    }

    // MARK: Matching

    /// Readings with how well each matches a real imprint, best first.
    func ranked(_ readings: [String], color: String, shape: String) -> [ScoredRead] {
        // On a tie, the longer reading first: a misread usually drops a
        // character ("L43" for "L484") and can still match some other pill.
        readings.map { ScoredRead(text: $0, score: score($0, color: color, shape: shape)) }
            .sorted { abs($0.score - $1.score) < 0.01 ? $0.text.count > $1.text.count : $0.score > $1.score }
    }

    /// A top-ten shortlist, so a right answer in sixth place can still be picked.
    func shortlist(for reading: String, color: String, shape: String) -> SearchResult? {
        index?.search(imprint: reading, color: color, shape: shape, limit: 10)
    }

    private func score(_ text: String, color: String, shape: String) -> Double {
        index?.search(imprint: text, color: color, shape: shape, limit: 1).candidates.first?.score ?? 0
    }

    // MARK: Helpers

    private static func unique(_ readings: [String]) -> [String] {
        var seen = Set<String>()
        return readings.filter { $0.count >= 2 && seen.insert($0).inserted }
    }

    private static let ciContext = CIContext()

    private static func inverted(_ image: CGImage) -> CGImage? {
        let ci = CIImage(cgImage: image).applyingFilter("CIColorInvert")
        return ciContext.createCGImage(ci, from: ci.extent)
    }

    /// Upright, the longer side at most 3024 pixels (12 MP): enough for an
    /// imprint once the pill fills a good part of the frame, and several
    /// fit in memory for combining. A 48 MP photo is scaled down.
    private static func image(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3024,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// A picked movie, copied out of the library to a temporary file that is
/// removed once read.
struct MovieFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return MovieFile(url: copy)
        }
    }
}

/// What was picked, for the saved record.
struct MediaInfo: Codable, Sendable {
    var kind: String      // photo, photos or movie
    var count: Int        // photos, or frames taken from the movie
    var size: [Int]       // width, height of each picture or frame as read
    var from: String? = nil   // camera (this app's) or library
}

/// One side of a submission, for the saved record.
struct SideRecord: Codable, Sendable {
    var media: MediaInfo?
    var frames: Int?
    var angles: [Double]?
    var camera: Camera.Settings?
    var vision: [String]
    var model: [String]
    var live: [String]

    init(_ d: CaptureDraft) {
        media = d.media; frames = d.frames; angles = d.angles; camera = d.camera
        vision = d.readings; model = d.model; live = d.live
    }
}

/// A reading with how well it matches a real imprint, 0...1.
struct ScoredRead: Identifiable {
    let text: String
    let score: Double
    var id: String { text }
}

/// One side, read; or, from `review()`, a whole submission waiting for the
/// person's note.
struct CaptureDraft: Identifiable {
    let id = UUID()
    let date = Date()
    let photo: UIImage           // the pill square, or the relief picture when combined
    let readings: [String]       // Vision
    var live: [String] = []      // the app's camera: seen live in the seconds before the photo
    var model: [String] = []     // the on-device model
    var frames: Int? = nil       // combined: frames or photos used
    var extras: [String: UIImage] = [:]   // saved beside the photo
    var angles: [Double]? = nil  // combined: each frame's turn, degrees
    var media: MediaInfo? = nil
    var camera: Camera.Settings? = nil    // the app's camera: zoom, focus, exposure
    var backPhoto: UIImage? = nil         // a submission with both sides
    var joined: [String] = []             // front readings joined to back ones, "J;44"
    var sideOf: [String: String] = [:]    // reading → front, back, both or front;back
    var sides: [String: SideRecord]? = nil
    var color: String
    var shape: String
}
