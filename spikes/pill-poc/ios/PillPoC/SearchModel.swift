import Foundation
import Observation
import PillSearch
import UIKit

/// What Vision read, with how well it matches the index.
struct ImprintRead: Identifiable {
    let text: String
    let score: Double        // best index match for this reading, 0...1
    var id: String { text }
}

@Observable
final class SearchModel {
    static let colors = ["", "white", "yellow", "orange", "pink", "red", "brown", "blue", "green", "purple", "gray", "black", "turquoise"]
    static let shapes = ["", "round", "oval", "capsule", "rectangle", "triangle", "square", "diamond", "pentagon", "hexagon", "octagon", "tear"]

    var imprint = ""
    var color = ""
    var shape = ""
    var sizeText = ""

    private(set) var index: PillIndex?
    private(set) var loadError: String?
    private(set) var reading = false
    private(set) var reads: [ImprintRead] = []
    private(set) var readNote: String?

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

    var sizeMM: Double? { Double(sizeText.replacingOccurrences(of: ",", with: ".")) }

    /// The shortlist for what is typed now. Searching takes a few milliseconds.
    var result: SearchResult? {
        guard let index, !imprint.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return index.search(imprint: imprint, color: color, shape: shape, sizeMM: sizeMM)
    }

    /// Reads a photo with Vision, then ranks what it read by how well each
    /// reading matches a real imprint with the colour and shape already chosen.
    /// Vision cannot be given the list of valid imprints (its custom words are
    /// ignored when language correction is off), so the index is applied here.
    @MainActor
    func read(_ image: UIImage) async {
        guard let index else { return }
        reading = true
        reads = []
        readNote = nil
        let texts = await ImprintReader.read(image)
        let color = color, shape = shape, size = sizeMM
        var ranked = texts.map { text in
            ImprintRead(text: text, score: index.search(imprint: text, color: color, shape: shape, sizeMM: size, limit: 1).candidates.first?.score ?? 0)
        }
        ranked.sort { $0.score > $1.score }
        reads = Array(ranked.prefix(6))
        reading = false
        if let best = reads.first, best.score >= PillIndex.confidentScore {
            imprint = best.text
            readNote = "Check this against the pill and correct it if needed."
        } else if reads.isEmpty {
            readNote = "No text found. Fill the frame with the pill, light it from the side, and try again, or type the imprint."
        } else {
            readNote = "Nothing read matches a known imprint well. Tap a reading to try it, or type the imprint."
        }
    }
}
