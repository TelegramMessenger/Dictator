import AppKit
import XCTest
@testable import AgentHarnessApp

final class DictatorNativeTextFieldTests: XCTestCase {
    func testShiftAndOptionReturnInsertNewlineButPlainReturnSubmits() {
        let enter = #selector(NSResponder.insertNewline(_:))
        XCTAssertTrue(DictatorNativeTextField.insertsNewline(enter, modifiers: .shift))
        XCTAssertTrue(DictatorNativeTextField.insertsNewline(enter, modifiers: .option))
        XCTAssertFalse(DictatorNativeTextField.insertsNewline(enter, modifiers: []))
        XCTAssertTrue(DictatorNativeTextField.insertsNewline(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), modifiers: []))
    }
}
