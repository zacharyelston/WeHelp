import XCTest
@testable import PillSearch

final class PillSearchTests: XCTestCase {
    // A tiny index in the format export_index.py writes.
    static let tsv = [
        "#source=test",
        "group\tkind\tdea\timprint\tparts\tcolors\tshape\tsize_mm\tscore\tproducts\tlabelers\tset_id\tlabeler",
        "ACETAMINOPHEN 500 MG\totc\t\tL484\tL484\twhite\toval\t16.0\t1\t57\t36\tabc\tTopco",
        "CALCIUM CARBONATE 1000 MG\totc\t\tL484\tL484\twhite\tround\t19.0\t1\t3\t1\t\tWhole Foods",
        "IBUPROFEN 200 MG\totc\t\tI-2\tI2\tbrown\tround\t10.0\t1\t50\t50\t\tH E B",
        "AMITRIPTYLINE HYDROCHLORIDE 25 MG\trx\t\tI2\tI2\tbrown\tround\t7.0\t1\t1\t1\t\tAccord",
        "OXYCODONE HYDROCHLORIDE 30 MG\trx\tCII\tM;30\tM;30\tblue\tround\t6.0\t2\t1\t1\t\tSpecGx",
        "CLORAZEPATE DIPOTASSIUM 3.75 MG\trx\tCIV\tM;30\tM;30\tblue\tround\t7.0\t2\t1\t1\t\tAurolife",
        "HYDROCODONE BITARTRATE 5 MG / ACETAMINOPHEN 325 MG\trx\tCII\tWATSON;853\tWATSON;853\twhite\toval\t15.0\t2\t4\t2\t\tActavis",
    ].joined(separator: "\n")

    func index() throws -> PillIndex { try PillIndex(tsv: Self.tsv) }

    func testExactImprintWithColourAndShapeComesFirst() throws {
        let r = try index().search(imprint: "L484", color: "white", shape: "oval")
        XCTAssertTrue(r.confident)
        XCTAssertEqual(r.candidates.first?.group, "ACETAMINOPHEN 500 MG")
        XCTAssertEqual(r.candidates.first?.score ?? 0, 1.0, accuracy: 1e-9)
        XCTAssertEqual(r.candidates.count, 2)   // the same imprint on another drug stays in the list
    }

    func testPunctuationAndCaseAreIgnored() throws {
        XCTAssertEqual(try index().search(imprint: " l-484 ").query, "L484")
    }

    func testMisreadCharacterStillMatches() throws {
        // "1" read for "I", "O" for "0".
        XCTAssertEqual(try index().search(imprint: "12", color: "brown", sizeMM: 10).candidates.first?.group, "IBUPROFEN 200 MG")
        XCTAssertEqual(try index().search(imprint: "M3O", color: "blue").candidates.first?.best.imprint, "M;30")
    }

    func testDroppedCharacterStillMatches() throws {
        let r = try index().search(imprint: "L48", color: "white", shape: "oval")
        XCTAssertTrue(r.confident)
        XCTAssertEqual(r.candidates.first?.group, "ACETAMINOPHEN 500 MG")
    }

    func testOneSideOrEitherOrder() throws {
        let ix = try index()
        XCTAssertEqual(ix.search(imprint: "853 WATSON").candidates.first?.score ?? 0, 1.0, accuracy: 1e-9)
        let oneSide = ix.search(imprint: "WATSON")
        XCTAssertEqual(oneSide.candidates.first?.group, "HYDROCODONE BITARTRATE 5 MG / ACETAMINOPHEN 325 MG")
        XCTAssertEqual(oneSide.candidates.first?.score ?? 0, 0.8, accuracy: 1e-9)
    }

    func testSizeSeparatesLookAlikes() throws {
        let ix = try index()
        XCTAssertEqual(ix.search(imprint: "M 30", color: "blue", shape: "round", sizeMM: 6).candidates.count, 2)
        // Both are 1.0 without a size and within 1.5 mm of each other, so both stay at 1.0:
        // the shortlist, not the ranking, is what keeps the nurse safe here.
        let scores = ix.search(imprint: "M 30", color: "blue", shape: "round", sizeMM: 6).candidates.map(\.score)
        XCTAssertEqual(scores, [1.0, 1.0])
        let far = ix.search(imprint: "I2", color: "brown", shape: "round", sizeMM: 10)
        XCTAssertEqual(far.candidates.map(\.group), ["IBUPROFEN 200 MG", "AMITRIPTYLINE HYDROCHLORIDE 25 MG"])
        XCTAssertEqual(far.candidates[1].score, 0.85, accuracy: 1e-9)
    }

    func testKindFilter() throws {
        XCTAssertEqual(try index().search(imprint: "I2", kind: "rx").candidates.map(\.group), ["AMITRIPTYLINE HYDROCHLORIDE 25 MG"])
    }

    func testNonsenseAndEmptyAreDeclined() throws {
        let ix = try index()
        XCTAssertFalse(ix.search(imprint: "XQZ99").confident)
        XCTAssertFalse(ix.search(imprint: "").confident)
        XCTAssertTrue(ix.search(imprint: "").candidates.isEmpty)
    }

    func testBadFileIsRejected() {
        XCTAssertThrowsError(try PillIndex(tsv: "no header"))
        XCTAssertThrowsError(try PillIndex(tsv: "#source=x\ncols\ntoo\tfew"))
    }
}
