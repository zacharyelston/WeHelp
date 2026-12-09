import Foundation
import PillSearch
import PillVision

// pillread <pills.tsv> <sample dir> [--crop 0.5] [--out results.tsv]
//
// Measures how well Apple Vision reads imprints on labelled photos (macOS
// only). <sample dir> is what c3pi_sample.py writes: images/ and manifest.tsv.
// For each photo it reports whether any reading was exactly the true imprint,
// whether one part of it was read, and whether the true imprint reached the
// top five after the readings were matched against the index.
//
// Compiles on macOS (Xcode 27.2); not yet run on photos (#287).

#if canImport(Vision) && canImport(CoreImage)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

func option(_ name: String, in args: [String]) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

struct Tally { var n = 0, exact = 0, part = 0, inIndex = 0, top5 = 0 }

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else { fail("usage: pillread <pills.tsv> <sample dir> [--crop 0.5] [--out results.tsv]") }
let index: PillIndex
do { index = try PillIndex(contentsOf: URL(fileURLWithPath: args[0])) } catch { fail("cannot load index: \(error)") }
let dir = URL(fileURLWithPath: args[1])
let crop = option("--crop", in: args).flatMap(Double.init) ?? 1.0
guard let manifest = try? String(contentsOf: dir.appendingPathComponent("manifest.tsv"), encoding: .utf8) else {
    fail("no manifest.tsv in \(dir.path)")
}

var tallies: [String: Tally] = [:]
var lines = ["file\ttype\trating\ttruth\texact\tpart\tin_index\ttop5\tbest_reading\treadings"]
for row in manifest.split(separator: "\n").dropFirst() {
    let f = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    guard f.count >= 7 else { continue }
    let file = f[0], type = f[2], rating = f[3]
    let color = f[4].split(separator: ",").first.map(String.init), shape = f[5]
    let parts = f[1].split(separator: ";").map { String(decoding: normalize(String($0)), as: UTF8.self) }.filter { !$0.isEmpty }
    let truth = parts.joined(), truthReversed = parts.reversed().joined()
    let url = dir.appendingPathComponent("images").appendingPathComponent(file)
    guard let image = ImprintReading.load(url) else {
        FileHandle.standardError.write(Data("cannot read \(file)\n".utf8))
        continue
    }
    let readings = ImprintReading.readings(in: image, orientation: ImprintReading.orientation(of: url), centerCrop: crop)

    func isTruth(_ p: Pill) -> Bool {
        let joined = p.parts.joined()
        return joined == truth || joined == truthReversed
    }
    let exact = readings.contains { $0 == truth || $0 == truthReversed }
    let part = readings.contains { r in parts.contains { $0.count >= 2 && $0 == r } }
    // Is the true imprint in the index at all? Otherwise a miss says nothing about reading.
    let inIndex = index.search(imprint: truth, limit: 20).candidates.contains { isTruth($0.best) }
    // Rank the readings by how well each matches the index, then look for the truth in the shortlist.
    let scored = readings
        .map { ($0, index.search(imprint: $0, color: color, shape: shape)) }
        .sorted { ($0.1.candidates.first?.score ?? 0) > ($1.1.candidates.first?.score ?? 0) }
    let top5 = scored.first.map { $0.1.candidates.contains { isTruth($0.best) } } ?? false

    for key in ["\(type) / \(rating)", "\(type) / all", "all / all"] {
        var t = tallies[key] ?? Tally()
        t.n += 1
        t.exact += exact ? 1 : 0
        t.part += (exact || part) ? 1 : 0
        t.inIndex += inIndex ? 1 : 0
        t.top5 += (inIndex && top5) ? 1 : 0
        tallies[key] = t
    }
    lines.append([file, type, rating, truth, "\(exact)", "\(part)", "\(inIndex)", "\(top5)",
                  scored.first?.0 ?? "", readings.prefix(8).joined(separator: " ")].joined(separator: "\t"))
}

func pct(_ a: Int, _ b: Int) -> String { b == 0 ? "    -" : String(format: "%4.0f%%", 100.0 * Double(a) / Double(b)) }
print("crop \(crop)   index \(index.source)")
print("imprint type / NLM rating         photos  exact  exact or a part  in index  top 5 (of in index)")
for key in tallies.keys.sorted() {
    let t = tallies[key]!
    let name = key.padding(toLength: 32, withPad: " ", startingAt: 0)
    print("\(name)  \(String(format: "%6d", t.n))  \(pct(t.exact, t.n))  \(pct(t.part, t.n))             \(String(format: "%6d", t.inIndex))    \(pct(t.top5, t.inIndex))")
}
if let out = option("--out", in: args) {
    try? lines.joined(separator: "\n").appending("\n").write(toFile: out, atomically: true, encoding: .utf8)
    print("per-photo results -> \(out)")
}

#else
print("pillread needs macOS: it uses Apple Vision.")
#endif
