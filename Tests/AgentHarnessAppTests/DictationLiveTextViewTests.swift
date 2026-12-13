import CoreGraphics
import HarnessCore
import XCTest
@testable import AgentHarnessApp

final class DictationLiveTextViewTests: XCTestCase {
    @MainActor
    func testLiveTextReusesWidthsForExactlyTheVisibleWordSpelling() {
        var widths = DictationLiveTextView.WordWidths()
        let first = DictationLiveWord(id: 1, text: "é", committed: true)
        let second = DictationLiveWord(id: 2, text: "é", committed: false)
        var measurements = 0

        func measure(_ text: String) -> CGFloat {
            measurements += 1
            return CGFloat(text.utf8.count)
        }

        XCTAssertEqual(widths.update([first, second], visibleIDs: [1, 2], measure: measure), [2, 2])
        XCTAssertEqual(measurements, 2)
        var committed = second
        committed.committed = true
        XCTAssertEqual(widths.update([committed, first], visibleIDs: [1, 2], measure: measure), [2, 2])
        XCTAssertEqual(measurements, 2)

        var revised = committed
        revised.text = "e\u{301}"
        XCTAssertEqual(widths.update([revised], visibleIDs: [2], measure: measure), [3])
        XCTAssertEqual(measurements, 3)
        XCTAssertEqual(widths.update([first, revised], visibleIDs: [1, 2], measure: measure), [2, 3])
        XCTAssertEqual(measurements, 4)
    }
}
