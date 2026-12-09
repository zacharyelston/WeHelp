import Foundation

// Pill search over an in-memory index. A port of ../../pillsearch.py; the two
// must give the same answers (`pillsearch parity`). Scoring is trigram
// similarity plus edit distance on the normalised imprint, with look-alike
// characters folded together; colour, shape and size adjust the score.

/// One distinct appearance of one ingredient-and-strength group.
public struct Pill: Sendable {
    public let group: String
    public let kind: String          // "otc", "rx" or "other"
    public let dea: String           // "" or CII ... CV
    public let imprint: String       // as printed on the label, parts joined by ";"
    public let parts: [String]       // normalised parts
    public let colors: [String]
    public let shape: String
    public let sizeMM: Double?
    public let products: Int         // label products with this appearance
    public let setID: String         // DailyMed SPL set ID
    public let labeler: String       // one example

    let joined: [UInt8]
    let tJoined: Set<UInt32>
    let tFold: Set<UInt32>
    let tRev: Set<UInt32>?
    let tParts: [Set<UInt32>]

    public var labelURL: URL? {
        setID.isEmpty ? nil : URL(string: "https://dailymed.nlm.nih.gov/dailymed/lookup.cfm?setid=\(setID)")
    }
}

public struct Candidate: Sendable {
    public let group: String
    public let score: Double
    public let products: Int
    public let best: Pill
}

public struct SearchResult: Sendable {
    public let query: String
    /// False when the best score is too low to offer as a match.
    public let confident: Bool
    public let candidates: [Candidate]
    public let source: String
}

public enum PillIndexError: Error {
    case badHeader
    case badRow(Int)
}

public final class PillIndex: Sendable {
    /// Below this, the top result is not offered as a match.
    public static let confidentScore = 0.55
    /// Shapes people do not reliably tell apart on a caplet.
    static let nearShapes: [Set<String>] = [
        ["oval", "capsule", "rectangle", "bullet"], ["round", "double circle"],
        ["diamond", "square"], ["triangle", "tear"],
    ]

    public let pills: [Pill]
    public let source: String
    private let byTrigram: [UInt32: [Int32]]

    public convenience init(contentsOf url: URL) throws {
        try self.init(tsv: String(contentsOf: url, encoding: .utf8))
    }

    /// Loads the file written by export_index.py.
    public init(tsv: String) throws {
        var lines = tsv.split(separator: "\n", omittingEmptySubsequences: true)
        guard lines.count >= 2, lines[0].hasPrefix("#source=") else { throw PillIndexError.badHeader }
        source = String(lines[0].dropFirst("#source=".count))
        lines.removeFirst(2)   // source line, column names
        var pills: [Pill] = []
        pills.reserveCapacity(lines.count)
        var index: [UInt32: [Int32]] = [:]
        for (n, line) in lines.enumerated() {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 13 else { throw PillIndexError.badRow(n + 3) }
            let parts = f[4].split(separator: ";").map(String.init)
            let joined = Array(parts.joined().utf8)
            let tParts = parts.count > 1 ? parts.map { trigrams(Array($0.utf8)) } : []
            let pill = Pill(
                group: f[0], kind: f[1], dea: f[2], imprint: f[3], parts: parts,
                colors: f[5].split(separator: ",").map(String.init), shape: f[6],
                sizeMM: Double(f[7]), products: Int(f[9]) ?? 1, setID: f[11], labeler: f[12],
                joined: joined, tJoined: trigrams(joined), tFold: trigrams(fold(joined)),
                tRev: parts.count > 1 ? trigrams(Array(parts.reversed().joined().utf8)) : nil,
                tParts: tParts)
            var all = pill.tJoined.union(pill.tFold)
            for t in tParts { all.formUnion(t) }
            for t in all { index[t, default: []].append(Int32(pills.count)) }
            pills.append(pill)
        }
        self.pills = pills
        self.byTrigram = index
    }

    /// 1.0 for the whole imprint; a little less for a misread; less again for one side only.
    func imprintScore(_ q: [UInt8], _ tq: Set<UInt32>, _ tqFold: Set<UInt32>, _ p: Pill) -> Double {
        var best = max(similarity(tq, p.tJoined), 0.9 * editSimilarity(q, p.joined))
        if let rev = p.tRev {
            best = max(best, similarity(tq, rev))                                    // sides in the other order
            best = max(best, 0.8 * (p.tParts.map { similarity(tq, $0) }.max() ?? 0))  // one side only
        }
        return max(best, 0.95 * similarity(tqFold, p.tFold))
    }

    public func search(imprint: String, color: String? = nil, shape: String? = nil,
                       kind: String? = nil, sizeMM: Double? = nil, limit: Int = 5) -> SearchResult {
        let q = normalize(imprint)
        let query = String(decoding: q, as: UTF8.self)
        let tq = trigrams(q), tqFold = trigrams(fold(q))
        // Candidates must share at least two trigrams with the query (one for
        // very short imprints).
        var hits: [Int32: Int] = [:]
        for t in tq.union(tqFold) {
            for i in byTrigram[t] ?? [] { hits[i, default: 0] += 1 }
        }
        let need = q.count >= 3 ? 2 : 1
        var groups: [String: (score: Double, products: Int, best: Pill)] = [:]
        for (i, count) in hits where count >= need {
            let p = pills[Int(i)]
            if let kind, !kind.isEmpty, p.kind != kind { continue }
            var s = imprintScore(q, tq, tqFold, p)
            if s < 0.2 { continue }
            if let color, !color.isEmpty {
                s *= p.colors.contains(color) ? 1.0 : 0.7
            }
            if let shape, !shape.isEmpty, shape != p.shape {
                let near = Self.nearShapes.contains { $0.contains(shape) && $0.contains(p.shape) }
                s *= near ? 0.9 : 0.7
            }
            if let sizeMM, sizeMM != 0, let have = p.sizeMM, have != 0 {
                let d = abs(sizeMM - have)
                s *= d <= 1.5 ? 1.0 : d <= 3 ? 0.85 : 0.6
            }
            var g = groups[p.group] ?? (score: 0.0, products: 0, best: p)
            g.products += p.products
            if s > g.score { g.score = s; g.best = p }
            groups[p.group] = g
        }
        let ranked = groups
            .map { Candidate(group: $0.key, score: $0.value.score, products: $0.value.products, best: $0.value.best) }
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                if a.products != b.products { return a.products > b.products }
                return a.group < b.group
            }
            .prefix(limit)
        return SearchResult(query: query,
                            confident: (ranked.first?.score ?? 0) >= Self.confidentScore,
                            candidates: Array(ranked), source: source)
    }
}

// MARK: - Text helpers (ASCII bytes; imprints are normalised to A-Z and 0-9)

/// Upper-case letters and digits only.
public func normalize(_ s: String) -> [UInt8] {
    s.uppercased().utf8.filter { ($0 >= 65 && $0 <= 90) || ($0 >= 48 && $0 <= 57) }
}

/// Characters that text recognition and people confuse on small imprints.
private let foldTable: [UInt8: UInt8] = [
    UInt8(ascii: "O"): UInt8(ascii: "0"), UInt8(ascii: "Q"): UInt8(ascii: "0"),
    UInt8(ascii: "D"): UInt8(ascii: "0"), UInt8(ascii: "I"): UInt8(ascii: "1"),
    UInt8(ascii: "L"): UInt8(ascii: "1"), UInt8(ascii: "Z"): UInt8(ascii: "2"),
    UInt8(ascii: "S"): UInt8(ascii: "5"), UInt8(ascii: "B"): UInt8(ascii: "8"),
    UInt8(ascii: "G"): UInt8(ascii: "6"),
]

func fold(_ s: [UInt8]) -> [UInt8] { s.map { foldTable[$0] ?? $0 } }

/// Trigrams of the string padded with two spaces before and one after, as pg_trgm does.
func trigrams(_ s: [UInt8]) -> Set<UInt32> {
    let p: [UInt8] = [32, 32] + s + [32]
    var out = Set<UInt32>()
    for i in 0..<(p.count - 2) {
        out.insert(UInt32(p[i]) << 16 | UInt32(p[i + 1]) << 8 | UInt32(p[i + 2]))
    }
    return out
}

/// Shared trigrams over all trigrams.
func similarity(_ a: Set<UInt32>, _ b: Set<UInt32>) -> Double {
    if a.isEmpty || b.isEmpty { return 0 }
    let inter = a.intersection(b).count
    return Double(inter) / Double(a.count + b.count - inter)
}

/// 1 - (edit distance / longer length). Catches a dropped or extra character on
/// short imprints, where trigram similarity falls off too fast.
func editSimilarity(_ a: [UInt8], _ b: [UInt8]) -> Double {
    if abs(a.count - b.count) > 2 { return 0 }
    if a.isEmpty && b.isEmpty { return 1 }
    var prev = Array(0...b.count)
    for (i, ca) in a.enumerated() {
        var cur = [i + 1]
        cur.reserveCapacity(b.count + 1)
        for (j, cb) in b.enumerated() {
            cur.append(min(prev[j + 1] + 1, cur[j] + 1, prev[j] + (ca == cb ? 0 : 1)))
        }
        prev = cur
    }
    return 1.0 - Double(prev[b.count]) / Double(max(a.count, b.count))
}
