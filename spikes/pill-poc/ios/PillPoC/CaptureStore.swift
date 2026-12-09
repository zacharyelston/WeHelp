import Foundation
import Observation
import UIKit

/// One saved test: a photo of a pill, what the app made of it, and what the
/// person says it really is. This is the record #287 asks for ("what Vision
/// read, whether the right drug was in the shortlist").
struct CaptureRecord: Codable, Identifiable {
    struct Read: Codable { let text: String; let score: Double; var live: Bool? = nil; var source: String? = nil }   // source: model, photo or live   // live: seen by the camera before the photo
    struct Entry: Codable { let group: String; let imprint: String; let score: Double; let setID: String }

    let id: String               // also the folder name
    let date: Date
    var color: String            // "" when not set
    var shape: String
    var reads: [Read]            // Vision's readings, best match first
    var reading: String?         // the reading the shortlist is for
    var shortlist: [Entry]
    var chosenRank: Int?         // 1-based place of the right drug; nil if not in the list
    var chosenGroup: String?
    var note: String
    var index: String            // RxNorm file the index was built from
    var photo = "photo.jpg"
    var kind: String? = nil      // photo, photos or movie (older records: nil for a photo, movie for a recording)
    var frames: Int? = nil       // combined: frames or photos used for the relief picture in photo.jpg
    var extras: [String]? = nil  // other pictures beside photo.jpg: mean.jpg and still.jpg, or photo2.jpg
    var angles: [Double]? = nil  // combined: each frame's turn from the middle one, degrees (LightStack)
    var media: MediaInfo? = nil  // what was picked or taken (of the front, when both sides)
    var camera: Camera.Settings? = nil   // the app's camera: zoom, focus, exposure
    var sides: [String: SideRecord]? = nil   // front and/or back: where each came from and what was read on it
}

/// Saved tests, in the app's Documents folder: captures/<id>/photo.jpg and
/// record.json. The folder shows in the Files app (On My iPhone, Pill PoC),
/// so it can be copied to a Mac. Nothing is sent anywhere.
@Observable
final class CaptureStore {
    private(set) var records: [CaptureRecord] = []

    static let root: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("captures", isDirectory: true)

    init() { reload() }

    func reload() {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        records = folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("record.json")) else { return nil }
            return try? decoder.decode(CaptureRecord.self, from: data)
        }
        .sorted { $0.date > $1.date }
    }

    func save(_ record: CaptureRecord, photo: UIImage, extras: [String: UIImage] = [:]) throws {
        let folder = Self.root.appendingPathComponent(record.id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let jpeg = photo.jpegData(compressionQuality: 0.9) else { throw CocoaError(.fileWriteUnknown) }
        try jpeg.write(to: folder.appendingPathComponent(record.photo))
        for (name, image) in extras {
            try image.jpegData(compressionQuality: 0.9)?.write(to: folder.appendingPathComponent(name))
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: folder.appendingPathComponent("record.json"))
        reload()
    }

    func delete(_ record: CaptureRecord) {
        try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(record.id, isDirectory: true))
        reload()
    }

    func photoURL(_ record: CaptureRecord) -> URL {
        Self.root.appendingPathComponent(record.id, isDirectory: true).appendingPathComponent(record.photo)
    }

    /// A new id, sortable and safe as a folder name: 20261208-192701.
    static func newID(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }
}
