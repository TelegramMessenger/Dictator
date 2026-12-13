import LoomWidgetKit
import XCTest
@testable import HarnessCore

final class TableCardBudgetTests: XCTestCase {
    func testObjectRowsOnlyUseTheFirstSixSortedFields() {
        let row: [String: Any] = [
            "h": 8, "a": "  begins\nhere ", "g": 7, "d": "four", "f": false, "e": 5, "c": NSNull(), "b": true,
            "résumé": "later", "e\u{301}xt": "also later"
        ]
        let ascii = row.filter { $0.key.utf8.allSatisfy { $0 < 128 } }
        let leadingEmpty: [String: Any] = ["a": "", "b": "", "c": "", "d": "", "e": "", "f": "", "g": "ignored"]
        XCTAssertEqual(
            TableCard.cells([ascii, row, leadingEmpty, ["b": "second", "a": "first"], ["array", 2], "scalar"]),
            [["begins here", "Yes", "", "four", "5", "No"], ["begins here", "Yes", "", "four", "5", "No"], ["first", "second"], ["array", "2"], ["scalar"]]
        )
    }

    func testWideUnicodeRowsRetainTheExistingSortOrder() {
        let keys = ["e\u{301}25", "a\u{308}2", "ä28", "a\u{308}20", "a\u{308}24", "中", "🙂", "e\u{301}4", "Ω"]
        let row: [String: Any] = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($0.element, "\($0.offset)") })
        let expected = row.keys.sorted().prefix(TableCard.maxColumns).compactMap { row[$0] as? String }
        XCTAssertEqual(TableCard.cells([row]), [expected])
    }

    func testTableKeepsTheSameRowsAtItsJSONBudget() throws {
        for count in [1, 40, 100, 300, 350] {
            for length in [0, 3, 32] {
                let rows = (0..<count).map { row in
                    (0..<6).map { column in
                        "\(row):\(column) " + String(repeating: "résumé Ａ ” / ", count: length)
                    }
                }
                let card = TableCard(title: "Fixture", rows: rows)
                let state = card.state
                let visible = try XCTUnwrap(state["rows"] as? [[String]])
                let budget = LoomWidget.maxStateBytes - 2_048 - card.title.utf8.count
                var expected = rows.prefix(TableCard.maxRows).map { $0.map(TableCard.cell) }
                while !expected.isEmpty {
                    if try JSONSerialization.data(withJSONObject: expected).count <= budget { break }
                    expected.removeLast(max(1, expected.count / 10))
                }
                XCTAssertEqual(visible, expected, "\(count) rows and \(length) repetitions")
                XCTAssertEqual(state["hidden"] as? Int, count - expected.count)
            }
        }
    }

    func testSkippedRowsStillDetermineShrinkStepsAndAlignment() throws {
        let row = [String(repeating: "x", count: 150), "1"]
        var rows = Array(repeating: row, count: 300)
        rows[299][1] = "pending"
        let state = TableCard(rows: rows).state
        let visible = try XCTUnwrap(state["rows"] as? [[String]])
        XCTAssertEqual(visible, Array(rows.prefix(89)))
        XCTAssertEqual(state["hidden"] as? Int, 211)
        XCTAssertEqual(state["numeric"] as? [Bool], [false, false])
    }

    func testExhaustedRowBudgetLeavesTheTableEmpty() {
        let card = TableCard(title: String(repeating: "x", count: LoomWidget.maxStateBytes), rows: [["row"]])
        XCTAssertEqual(card.state["rows"] as? [[String]], [])
        XCTAssertEqual(card.state["hidden"] as? Int, 1)
    }

    func testPlainCellsStillClipAndMarkdownLinksStillKeepTheirLabels() {
        let prefix = String(repeating: "e\u{301}", count: TableCard.maxCell - 1)
        XCTAssertEqual(TableCard.cell(prefix + "a"), prefix + "a")
        XCTAssertEqual(TableCard.cell(prefix + "ab"), prefix + "…")
        XCTAssertEqual(TableCard.cell("see [one](first) and [two](next)"), "see one and two")
        XCTAssertEqual(TableCard.cell("keep [unfinished"), "keep [unfinished")
        XCTAssertEqual(TableCard.cell("[\u{301}mark](target)"), "\u{301}mark")
    }

    func testCellClipsTheDisplayedTextAtAWholeCharacter() {
        let start = String(repeating: "界", count: TableCard.maxCell - 2)
        let mark = "e\u{301}"
        let label = start + mark
        XCTAssertEqual(TableCard.cell("[\(label)](target)!"), label + "!")
        let long = "[\(label)](target)" + String(repeating: "文", count: 2000)
        XCTAssertEqual(Array(TableCard.cell(long).utf8), Array((label + "…").utf8))
    }

    func testNumericAlignmentUsesAllNonemptyValuesIncludingHiddenRows() {
        let rows = [["1,000", "12%", "", "-2.4", "3e2"], ["2", "", "", "text"], ["", "8.5"]]
        XCTAssertEqual(TableCard(rows: rows).state["numeric"] as? [Bool], [true, true, false, false, true])
        var long = Array(repeating: ["1"], count: TableCard.maxRows)
        long.append(["other"])
        XCTAssertEqual(TableCard(rows: long).state["numeric"] as? [Bool], [false])
    }
}
