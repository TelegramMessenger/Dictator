import XCTest
@testable import HarnessCore

final class DictationLiveEditTests: XCTestCase {
    func testNewWordsAreAppendedAndAChangedWordIsReplacedInPlace() {
        var edit = DictationLiveEdit()
        XCTAssertEqual(edit.plan("Hello"), [.append("Hello")])
        XCTAssertEqual(edit.plan("Hello word"), [.append(" word")])
        XCTAssertEqual(edit.plan("Hello word"), [])
        XCTAssertEqual(edit.plan("Hello world."), [.replace(location: 9, length: 1, text: "ld.")])
        XCTAssertEqual(edit.region, "Hello world.")
        XCTAssertEqual(edit.heard, "Hello world.")
    }

    func testTheFirstWordsJoinTheTextBeforeTheCursorLikeAPaste() {
        var edit = DictationLiveEdit(previous: "Done.")
        XCTAssertEqual(edit.plan("next step"), [.append(" Next step")])
        var mid = DictationLiveEdit(previous: "and then")
        XCTAssertEqual(mid.plan("We went home"), [.append(" We went home")])
    }

    func testACleanUpThatChangesBothEndsReplacesTheWholeRegionAndLaterOnlyWhatChanged() {
        var edit = DictationLiveEdit()
        _ = edit.plan("so i think we should go")
        XCTAssertEqual(edit.plan("So, I think we should go."), [.replace(location: 0, length: 23, text: "So, I think we should go.")])
        XCTAssertEqual(edit.plan("So, I think we should go now."), [.replace(location: 24, length: 0, text: " now")])
        XCTAssertEqual(edit.region, "So, I think we should go now.")
    }

    func testNothingHeardTakesTheWordsBack() {
        var edit = DictationLiveEdit()
        _ = edit.plan("Hello there")
        XCTAssertEqual(edit.plan(""), [.replace(location: 0, length: 11, text: "")])
        XCTAssertEqual(edit.region, "")
        XCTAssertEqual(edit.plan("   "), [])
    }

    func testOffsetsAreInUTF16AndNeverSplitALetter() {
        var edit = DictationLiveEdit()
        _ = edit.plan("Привет мир 👋")
        XCTAssertEqual(edit.plan("Привет, мир 👋"), [.replace(location: 6, length: 0, text: ",")])
        _ = edit.plan("👋 hi")
        let steps = edit.plan("👋 ho")
        XCTAssertEqual(steps, [.replace(location: 4, length: 1, text: "o")])
        var cafe = DictationLiveEdit()
        _ = cafe.plan("Cafe")
        XCTAssertEqual(cafe.plan("Cafe\u{301}"), [.replace(location: 3, length: 1, text: "e\u{301}")])
    }

    func testMiddleEditKeepsTheUTF16OffsetsOfTheExistingText() {
        var edit = DictationLiveEdit()
        _ = edit.plan("👩\u{200D}🔬 cafe\u{301} notes 🇦🇧")
        XCTAssertEqual(
            edit.plan("👩\u{200D}🔬 caf\u{e9} records 🇦🇧"),
            [.replace(location: 12, length: 4, text: "record")]
        )
    }

    func testRevisionsKeepTheExactUnitsAlreadyTyped() {
        var edit = DictationLiveEdit()
        var field = ""
        for text in ["Cafe\u{301}", "Café now", "Café later", "Ok café later", "Ok cafe\u{301} later", ""] {
            for step in edit.plan(text) {
                field = DictationLiveEdit.applying(step, to: field)
            }
            XCTAssertEqual(field, text)
            XCTAssertTrue(edit.region.utf16.elementsEqual(field.utf16))
        }
    }

    func testEveryPlannedStepTurnsTheOldTextIntoTheNewOne() {
        let texts = ["", "a", "Hello", "Hello world", "Hello word", "Help, world!", "Привет мир", "Привет, мир!", "x 👋 y", "x 👍 y", "Hello", ""]
        var edit = DictationLiveEdit()
        var region = ""
        for text in texts {
            for step in edit.plan(text) {
                region = DictationLiveEdit.applying(step, to: region)
            }
            XCTAssertEqual(region, edit.region, text)
            XCTAssertEqual(region, edit.text(for: text), text)
        }
    }

    func testAnEditedRegionCanFallBackToTypingTheRest() {
        var typing = DictationLiveTyping(previous: nil, consumed: "Hello world", typed: "Hello world")
        XCTAssertTrue(typing.started)
        XCTAssertEqual(typing.remainder(final: "Hello world and more"), " and more")
    }
}
