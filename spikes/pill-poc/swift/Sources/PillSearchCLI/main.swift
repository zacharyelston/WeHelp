import Foundation
import PillSearch

// pillsearch search <pills.tsv> <imprint> [--color c] [--shape s] [--size mm] [--kind otc|rx]
// pillsearch parity <pills.tsv> <parity.json>     check against the Python reference
// pillsearch bench  <pills.tsv>                   time some searches

struct ParityCase: Decodable {
    struct Top: Decodable { let group: String; let score: Double; let products: Int }
    let imprint: String
    let color: String?
    let shape: String?
    let size: Double?
    let kind: String?
    let confident: Bool
    let top: [Top]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

func option(_ name: String, in args: [String]) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else { fail("usage: pillsearch search|parity|bench <pills.tsv> ...") }
let index: PillIndex
do { index = try PillIndex(contentsOf: URL(fileURLWithPath: args[1])) } catch { fail("cannot load index: \(error)") }

switch args[0] {
case "search":
    guard args.count >= 3 else { fail("usage: pillsearch search <pills.tsv> <imprint> [--color c] [--shape s] [--size mm]") }
    let res = index.search(imprint: args[2], color: option("--color", in: args), shape: option("--shape", in: args),
                           kind: option("--kind", in: args), sizeMM: option("--size", in: args).flatMap(Double.init))
    if !res.confident { print("No confident match." + (res.candidates.isEmpty ? "" : " Closest:")) }
    for c in res.candidates {
        let b = c.best
        let size = b.sizeMM.map { String(format: "%g mm", $0) } ?? "size ?"
        print(String(format: "  %.2f  %@", c.score, c.group))
        print("        imprint \(b.imprint) | \(b.colors.joined(separator: ",")) | \(b.shape) | \(size) | \(b.kind.uppercased())"
              + (b.dea.isEmpty ? "" : " | DEA \(b.dea)") + " | \(c.products) product(s), e.g. \(b.labeler)")
    }
    print("Appearance does not confirm contents. Poison Control: 1-800-222-1222.")
    print("Source: National Library of Medicine (\(res.source)).")

case "parity":
    guard args.count >= 3 else { fail("usage: pillsearch parity <pills.tsv> <parity.json>") }
    let cases: [ParityCase]
    do {
        cases = try JSONDecoder().decode([ParityCase].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
    } catch { fail("cannot read cases: \(error)") }
    var bad = 0
    for c in cases {
        let res = index.search(imprint: c.imprint, color: c.color, shape: c.shape, kind: c.kind, sizeMM: c.size)
        var same = res.confident == c.confident && res.candidates.count == c.top.count
        if same {
            for (got, want) in zip(res.candidates, c.top)
            where got.group != want.group || abs(got.score - want.score) > 1e-9 || got.products != want.products {
                same = false
            }
        }
        if !same {
            bad += 1
            if bad <= 5 {
                print("MISMATCH imprint=\(c.imprint) color=\(c.color ?? "-") shape=\(c.shape ?? "-") size=\(c.size.map { "\($0)" } ?? "-") kind=\(c.kind ?? "-")")
                print("  python:", c.top.map { String(format: "%@ %.4f (%d)", $0.group, $0.score, $0.products) })
                print("  swift: ", res.candidates.map { String(format: "%@ %.4f (%d)", $0.group, $0.score, $0.products) })
            }
        }
    }
    print("\(cases.count - bad) of \(cases.count) cases match the Python reference")
    exit(bad == 0 ? 0 : 1)

case "bench":
    let queries = ["L484", "TYLENOL500", "I2", "M30", "44329", "WATSON405", "5", "XQZ99", "ALEVE", "L612"]
    let rounds = 50
    let start = Date()
    var n = 0
    for _ in 0..<rounds {
        for q in queries { n += index.search(imprint: q, color: "white", shape: "round").candidates.count }
    }
    let ms = Date().timeIntervalSince(start) * 1000 / Double(rounds * queries.count)
    print(String(format: "%d pills, %.2f ms per search (%d results)", index.pills.count, ms, n))

default:
    fail("unknown command \(args[0])")
}
