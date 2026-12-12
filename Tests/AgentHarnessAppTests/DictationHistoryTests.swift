import AppKit
import XCTest
@testable import AgentHarnessApp

@MainActor
final class DictationHistoryTests: XCTestCase {
    func testHistoryTrimsImmediatelyAndStaleActionsCannotCopy() throws {
        var copied: [String] = []
        let history = DictationHistory { copied.append($0) }
        history.limit = .ten
        for i in 1...11 {
            history.record(String(i), outcome: .pasted, secure: false)
        }
        XCTAssertEqual(history.entries.map(\.text), (2...11).reversed().map(String.init))
        let old = try XCTUnwrap(history.entries.last)
        let menu = try XCTUnwrap(history.dockMenu()?.items.last?.submenu)
        XCTAssertEqual(menu.items.count, 10)
        XCTAssertEqual(menu.items.first?.representedObject as? String, history.entries.first?.id)
        history.limit = .five
        XCTAssertEqual(history.entries.count, 5)
        history.copyEntry(id: old.id)
        XCTAssertTrue(copied.isEmpty)
        history.limit = .last
        XCTAssertEqual(history.entries.count, 1)
        history.limit = .off
        history.record("skipped", outcome: .typed, secure: false)
        XCTAssertNil(history.lastText)
        XCTAssertNil(history.dockMenu())
        history.limit = .ten
        XCTAssertTrue(history.entries.isEmpty)
    }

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
