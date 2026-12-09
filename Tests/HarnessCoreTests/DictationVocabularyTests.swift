import XCTest
@testable import HarnessCore

final class DictationVocabularyTests: XCTestCase {
    private func term(_ json: String) throws -> DictationTerm {
        DictationTerm(fields: try XCTUnwrap(try JSONDecoder().decode(DictationJSON.self, from: Data(json.utf8)).object))
    }

    func testTermKeepsUnknownFieldsAndReadsAccessors() throws {
        let source = "{\"written\":\"OlmaBek\",\"source\":\"manual\",\"uses\":3,\"extra\":{\"a\":true}}"
        let value = try JSONDecoder().decode(DictationJSON.self, from: Data(source.utf8))
        let again = try JSONDecoder().decode(DictationJSON.self, from: try JSONEncoder().encode(value))
        XCTAssertEqual(again, value)
        XCTAssertEqual(again.object?["uses"], .number(3))
        XCTAssertEqual(again.object?["extra"], .object(["a": .bool(true)]))
        let entry = try term(source)
        XCTAssertEqual(entry.written, "OlmaBek")
        XCTAssertEqual(entry.heard, [])
        XCTAssertEqual(entry.source, DictationTerm.manual)
        XCTAssertTrue(entry.isOwn)
        XCTAssertNil(entry.added)
        let noSource = try term("{\"written\":\"a\"}")
        XCTAssertEqual(noSource.source, DictationTerm.manual)
        XCTAssertTrue(noSource.isOwn)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let made = DictationTerm(written: "HLTB", heard: ["холом 2-бит"], source: DictationTerm.imported, added: date)
        XCTAssertEqual(made.added, date)
        XCTAssertEqual(made.fields["added"], .string("2027-01-15T08:00:00Z"))
        XCTAssertEqual(made.heard, ["холом 2-бит"])
    }

    func testTermToleratesBrokenFields() throws {
        let broken = try term("{\"written\":\"k\",\"heard\":\"not an array\"}")
        XCTAssertEqual(broken.heard, [])
        XCTAssertEqual(broken.fields["heard"], .string("not an array"))
        XCTAssertTrue(broken.isOwn)
        let mixed = try term("{\"written\":\"k\",\"heard\":[\"a\",1,\"b\"]}")
        XCTAssertEqual(mixed.heard, ["a", "b"])
        XCTAssertFalse(try term("{\"written\":\"a\",\"source\":5}").isOwn)
        XCTAssertNil(try term("{\"written\":\"a\",\"added\":\"x\"}").added)
        XCTAssertFalse(try term("{\"written\":\"a\",\"apps\":[\"x\"]}").isOwn)
        XCTAssertTrue(try term("{\"written\":\"a\",\"apps\":[]}").isOwn)
        XCTAssertFalse(try term("{\"written\":\"a\",\"source\":\"learned\"}").isOwn)
        XCTAssertFalse(try term("{\"heard\":[\"x\"]}").isOwn)
        XCTAssertFalse(try term("{\"written\":\"a->b\"}").isOwn)
        XCTAssertFalse(try term("{\"written\":\"x\\ny\"}").isOwn)
        XCTAssertFalse(try term("{\"written\":\"k\",\"heard\":[\"p → q\"]}").isOwn)
        let plain = DictationTerm(written: "Lanivor", heard: [], source: DictationTerm.manual, added: nil)
        let data = try JSONEncoder().encode(DictationJSON.object(plain.fields))
        XCTAssertEqual(try JSONDecoder().decode(DictationJSON.self, from: data), .object(["written": .string("Lanivor"), "source": .string("manual")]))
    }
}

extension DictationVocabularyTests {
    static func pair(_ heard: String, _ written: String) -> DictationTerm {
        DictationTerm(written: written, heard: [heard], source: DictationTerm.manual, added: nil)
    }

    static func word(_ written: String) -> DictationTerm {
        DictationTerm(written: written, heard: [], source: DictationTerm.manual, added: nil)
    }

    static let fixture: [DictationTerm] = [
        word("HLTB"), word("CLAUDE.md"),
        pair("блунвор", "Lanivor"), pair("порт 3", "worktree"), pair("Glab", "glab"), pair("OlmaBok", "OlmaBek"), pair("холом 2-бит", "HLTB")
    ]

    static func rejected(_ pairs: [(String, String)], terms: [String] = []) -> [String] {
        DictationVocabulary(entries: terms.map(word) + pairs.map { pair($0.0, $0.1) }).rejected
    }
}

extension DictationVocabularyTests {
    func testConflictsAreRejected() {
        XCTAssertEqual(DictationVocabulary(entries: Self.fixture).rejected, [])
        XCTAssertEqual(Self.rejected([("a", "b"), ("b", "c")]), ["b"])
        XCTAssertEqual(Self.rejected([("a", "b"), ("b", "a")]), ["a", "b"])
        XCTAssertEqual(Self.rejected([("x", "1"), ("X", "2")]), ["X"])
        XCTAssertEqual(Self.rejected([("клод код", "Claude Code"), ("код ревью", "code review")]), ["код ревью"])
        XCTAssertEqual(Self.rejected([("ха ха", "haha")]), ["ха ха"])
        XCTAssertEqual(Self.rejected([("лаб", "lab")], terms: ["гит лаб"]), ["гит лаб"])
        XCTAssertEqual(Self.rejected([("клод", "Claude Code"), ("код ревью", "code review")]), ["код ревью"])
        XCTAssertEqual(Self.rejected([("клод", "Claude Code")], terms: ["code review"]), ["code review"])
        XCTAssertEqual(Self.rejected([("b", "D"), ("c b", "d")]), ["c b"])
        XCTAssertEqual(Self.rejected([("claude", "Claude"), ("claude code", "Claude Code")], terms: ["Claude"]), [])
        XCTAssertEqual(Self.rejected([("claude", "Claude Code")]), [])
        let extended = Self.fixture + [Self.pair("клод", "Claude Code"), Self.pair("эй ай", "AI"), Self.pair("гит", "git")]
        XCTAssertEqual(DictationVocabulary(entries: extended).rejected, [])
    }

    func testLimits() {
        let lines = (0 ..< 301).map { Self.word("term\($0)") }
        let capped = DictationVocabulary(entries: lines)
        XCTAssertEqual(capped.rejected, ["term300"])
        XCTAssertEqual(capped.terms.count, 300)
        XCTAssertEqual(capped.hints.count, 100)
        let wide = DictationVocabulary(entries: [Self.pair("один два три четыре пять шесть", "6"), Self.pair("один два три четыре пять", "5"), Self.word("раз два три четыре пять шесть")])
        XCTAssertEqual(wide.rejected, ["раз два три четыре пять шесть", "один два три четыре пять шесть"])
        XCTAssertEqual(DictationVocabulary(entries: [Self.word(String(repeating: "x", count: 101))]).rejected, [String(repeating: "x", count: 101)])
        XCTAssertEqual(DictationVocabulary(entries: [Self.word("  ")]).rejected, ["  "])
        let composed = "caf\u{e9}"
        let decomposed = "cafe\u{301}"
        XCTAssertNotEqual(composed.unicodeScalars.count, decomposed.unicodeScalars.count)
        XCTAssertEqual(DictationVocabulary.key(composed), DictationVocabulary.key(decomposed))
        XCTAssertEqual(DictationVocabulary(entries: [Self.pair(composed, "Cafe"), Self.pair(decomposed, "Coffee")]).rejected, [decomposed])
    }

    func testOnlyOwnEntriesApplyAndHiddenIsCounted() throws {
        let foreign = """
        [{"written":"Auto","source":"learned"},{"written":"Fut","source":"future","extra":1},{"written":"App","apps":["com.apple.Terminal"]},
        {"heard":["x"]},7,{"written":"a->b"},{"written":"x\\ny"},{"written":"k","heard":["p → q"]}]
        """
        let hiddenEntries = try JSONDecoder().decode([DictationJSON].self, from: Data(foreign.utf8)).map(DictationTerm.init(json:))
        XCTAssertEqual(hiddenEntries.count, 8)
        let own = [Self.word("T1"), Self.pair("т два", "T2"), Self.word("T2"), Self.pair("з", "Z")]
        let vocabulary = DictationVocabulary(entries: hiddenEntries + own)
        XCTAssertEqual(vocabulary.hidden, 8)
        XCTAssertEqual(vocabulary.terms, ["T1", "T2"])
        XCTAssertEqual(vocabulary.rejected, [])
        XCTAssertEqual(vocabulary.hints, ["T1", "T2", "Z"])
        XCTAssertFalse(vocabulary.isEmpty)
        let nothing = DictationVocabulary(entries: hiddenEntries)
        XCTAssertTrue(nothing.isEmpty)
        XCTAssertEqual(nothing.hidden, 8)
        XCTAssertEqual(nothing.hints, [])
        XCTAssertTrue(DictationVocabulary(entries: []).isEmpty)
    }

    func testBuildTimeOn300Lines() {
        var entries = (0 ..< 100).map { Self.word("term\($0)") }
        entries += (0 ..< 200).map { Self.pair("слово\($0) хвост\($0)", "Word\($0) Tail\($0)") }
        var best = Double.infinity
        for _ in 0 ..< 3 {
            let started = Date()
            let vocabulary = DictationVocabulary(entries: entries)
            best = min(best, Date().timeIntervalSince(started))
            XCTAssertEqual(vocabulary.rejected, [])
            XCTAssertEqual(vocabulary.terms.count, 100)
        }
        XCTAssertLessThan(best, 0.1)
    }
}

extension DictationVocabularyTests {
    func testFixture() {
        let vocabulary = DictationVocabulary(entries: Self.fixture)
        XCTAssertEqual(vocabulary.rejected, [])
        XCTAssertEqual(vocabulary.apply("Блунвор открыл. Порт 3 через Glab, Secret OlmaBok, время через HLTB."), "Lanivor открыл. Worktree через glab, Secret OlmaBek, время через HLTB.")
    }

    func testWholeWords() {
        let vocabulary = DictationVocabulary(entries: Self.fixture)
        XCTAssertEqual(vocabulary.apply("Портал 3 блунворый"), "Портал 3 блунворый")
    }

    func testLongestFirst() {
        let vocabulary = DictationVocabulary(entries: [Self.pair("claude", "Claude"), Self.pair("claude code", "Claude Code")])
        XCTAssertEqual(vocabulary.apply("claude code и claude"), "Claude Code и Claude")
        XCTAssertEqual(vocabulary.rejected, [])
        let withTerm = DictationVocabulary(entries: [Self.word("Claude"), Self.pair("claude code", "Claude Code")])
        XCTAssertEqual(withTerm.rejected, [])
        XCTAssertEqual(withTerm.apply("claude code и Claude"), "Claude Code и Claude")
    }

    func testWrittenIsProtected() {
        let vocabulary = DictationVocabulary(entries: [Self.pair("claude", "Claude Code")])
        XCTAssertEqual(vocabulary.apply("claude"), "Claude Code")
        XCTAssertEqual(vocabulary.apply("Claude Code"), "Claude Code")
        XCTAssertEqual(vocabulary.apply(vocabulary.apply("claude code")), "Claude Code")
    }

    func testBoundariesAndCase() {
        let vocabulary = DictationVocabulary(entries: Self.fixture + [Self.pair("клод", "Claude Code"), Self.pair("эй ай", "AI"), Self.pair("гит", "git")])
        for text in ["порт 3.5", "порт 3,5", "порт 3-й", "https://x.com/порт 3/a", "сайт порт 3.ru", "клод.ai", "клод-бот", "клод@x.ru", "@клод", "порт\n3"] {
            XCTAssertEqual(vocabulary.apply(text), text)
        }
        XCTAssertEqual(vocabulary.apply("порт 3."), "worktree.")
        XCTAssertEqual(vocabulary.apply("(порт 3)"), "(worktree)")
        XCTAssertEqual(vocabulary.apply("«порт 3»"), "«worktree»")
        XCTAssertEqual(vocabulary.apply("версия 2.0. Порт 3 открыт"), "версия 2.0. Worktree открыт")
        XCTAssertEqual(vocabulary.apply("холом  2-бит"), "HLTB")
        XCTAssertEqual(vocabulary.apply("ПОРТ 3"), "Worktree")
        XCTAssertEqual(vocabulary.apply("Done. Гит is ready. ГИТ"), "Done. Git is ready. Git")
        XCTAssertEqual(vocabulary.apply(vocabulary.apply("Done. Гит is ready. ГИТ")), "Done. Git is ready. Git")
    }

    func testEmptyVocabularyIsIdentity() {
        let text = "Строка с\nпереводом   и эмодзи 🎙️ и «порт 3»"
        XCTAssertEqual(DictationVocabulary(entries: []).apply(text), text)
    }
}
