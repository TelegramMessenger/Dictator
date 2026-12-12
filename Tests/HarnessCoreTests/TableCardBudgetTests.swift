import LoomWidgetKit
import XCTest
@testable import HarnessCore

final class TableCardBudgetTests: XCTestCase {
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

    func testNumericAlignmentUsesAllNonemptyValuesIncludingHiddenRows() {
        let rows = [["1,000", "12%", "", "-2.4", "3e2"], ["2", "", "", "text"], ["", "8.5"]]
        XCTAssertEqual(TableCard(rows: rows).state["numeric"] as? [Bool], [true, true, false, false, true])
        var long = Array(repeating: ["1"], count: TableCard.maxRows)
        long.append(["other"])
        XCTAssertEqual(TableCard(rows: long).state["numeric"] as? [Bool], [false])
    }
}
