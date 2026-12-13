import CoreGraphics
import Foundation
import XCTest
@testable import HarnessCore

final class MediaReadingOrderTests: XCTestCase {
    func testRowsKeepStableTiesAndSplitAtTheHeightThreshold() {
        let lines: [(CGRect, String)] = [
            (CGRect(x: 25, y: 94, width: 10, height: 10), "later tie"),
            (CGRect(x: 40, y: 100, width: 10, height: 10), "right"),
            (CGRect(x: 10, y: 96, width: 10, height: 10), "Cafe\u{301}"),
            (CGRect(x: 25, y: 95, width: 10, height: 10), "earlier tie"),
            (CGRect(x: 25, y: 60, width: 10, height: 10), "last")
        ]
        let actual = MediaAnalyzer.readingOrder(lines).map { Array($0.utf8) }
        let expected = ["Cafe\u{301} right", "earlier tie later tie", "last"].map { Array($0.utf8) }
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(MediaAnalyzer.readingOrder([]), [])
    }
}
