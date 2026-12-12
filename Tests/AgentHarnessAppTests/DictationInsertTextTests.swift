import HarnessCore
import XCTest
@testable import AgentHarnessApp

final class DictationInsertTextTests: XCTestCase {
    private let vocabulary = DictationVocabulary(entries: [DictationTerm(written: "Claude", heard: ["клод"], source: DictationTerm.manual, added: nil)])

    func testAPasswordFieldGetsTheTextAsHeard() {
        var cleaned: [String] = []
        let asHeard = DictationLink.finalText("пароль клод", vocabulary: vocabulary, cleanUp: false, passwordField: true) { text in
            cleaned.append(text)
            return text
        }
        XCTAssertEqual(asHeard, "пароль клод")
        XCTAssertEqual(cleaned, [])
        let withCleanUp = DictationLink.finalText("пароль клод", vocabulary: vocabulary, cleanUp: true, passwordField: true) { text in
            cleaned.append(text)
            return text
        }
        XCTAssertEqual(withCleanUp, "пароль клод")
        XCTAssertEqual(cleaned, ["пароль клод"])
    }

    func testOtherFieldsGetTheVocabularyBeforeAndAfterCleanUp() {
        let plain = DictationLink.finalText("спроси клод", vocabulary: vocabulary, cleanUp: false, passwordField: false) { _ in
            XCTFail("clean-up is off")
            return ""
        }
        XCTAssertEqual(plain, "спроси Claude")
        var seen: String?
        let cleaned = DictationLink.finalText("спроси клод", vocabulary: vocabulary, cleanUp: true, passwordField: false) { text in
            seen = text
            return "Спроси клод."
        }
        XCTAssertEqual(seen, "спроси Claude")
        XCTAssertEqual(cleaned, "Спроси Claude.")
    }

    func testAnEmptyVocabularyChangesNothing() {
        let empty = DictationVocabulary(entries: [])
        for password in [false, true] {
            XCTAssertEqual(DictationLink.finalText("спроси клод", vocabulary: empty, cleanUp: false, passwordField: password) { $0 }, "спроси клод")
            XCTAssertEqual(DictationLink.finalText("спроси клод", vocabulary: empty, cleanUp: true, passwordField: password) { _ in "Спроси клод." }, "Спроси клод.")
        }
    }
}
