import AppKit
import XCTest
@testable import AgentHarnessApp

@MainActor
final class DictationHistoryTests: XCTestCase {
    func testFailedPasteStillRecoversTheFinalText() {
        var copied: [String] = []
        let history = DictationHistory { copied.append($0) }
        XCTAssertNil(history.dockMenu())
        history.record("first", outcome: .typed, secure: false)
        history.record("final text", outcome: .failed("focus lost"), secure: false)
        let menu = history.dockMenu()
        XCTAssertEqual(menu?.items.first?.action, #selector(DictationHistory.copyLast))
        XCTAssertTrue(menu?.items.first?.target === history)
        history.copyLast()
        XCTAssertEqual(copied, ["final text"])
    }

    func testSkippedInputDoesNotReplaceTheLastDictation() {
        let history = DictationHistory()
        history.record("keep", outcome: .copied(""), secure: false)
        history.record("cancelled", outcome: .cancelled, secure: false)
        history.record("password", outcome: .secureField, secure: false)
        history.record("secure input", outcome: .copied(""), secure: true)
        history.record("  ", outcome: .pasted, secure: false)
        XCTAssertEqual(history.lastText, "keep")
    }
}
