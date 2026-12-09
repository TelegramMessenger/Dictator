import XCTest
@testable import HarnessCore

final class DictationVocabularyImportTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testHandy() throws {
        let json = """
        {"settings": {"custom_words": ["Делаю заметки, термины пишу латиницей.", "Lanivor", "Claude Code", "a@b.c", "один два три четыре пять шесть", "a->b"]}}
        """
        let found = try XCTUnwrap(DictationVocabularyImport.handy(Data(json.utf8), now: now))
        XCTAssertEqual(found.map(\.term.written), ["Делаю заметки, термины пишу латиницей.", "Lanivor", "Claude Code", "a@b.c", "один два три четыре пять шесть", "a->b"])
        XCTAssertTrue(found.allSatisfy { $0.term.source == DictationTerm.imported && $0.term.heard.isEmpty && $0.term.added == now })
        XCTAssertTrue(found.allSatisfy { $0.origin == "Handy" })
        XCTAssertNil(DictationVocabularyImport.handy(Data("{not json".utf8), now: now))
        XCTAssertNil(DictationVocabularyImport.handy(Data("{\"other\": {}}".utf8), now: now))
        XCTAssertNil(DictationVocabularyImport.handy(Data("{\"settings\": {}}".utf8), now: now))
        XCTAssertNil(DictationVocabularyImport.handy(Data("{\"settings\": {\"custom_words\": \"x\"}}".utf8), now: now))
        XCTAssertEqual(DictationVocabularyImport.handy(Data("{\"settings\": {\"custom_words\": []}}".utf8), now: now)?.count, 0)
    }
}
