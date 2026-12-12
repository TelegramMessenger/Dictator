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

    func testAddedDateIsCheapToWrite() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var term = DictationTerm(fields: [:])
        let start = Date()
        for _ in 0 ..< 10_000 {
            term.added = date
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
        XCTAssertEqual(term.added, date)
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
        XCTAssertEqual(DictationVocabulary.render(hiddenEntries + own), "T1\nт два → T2\nT2\nз → Z")
        let reparsed = DictationVocabulary.parse(DictationVocabulary.render(hiddenEntries + own), now: Date()).entries
        XCTAssertFalse(reparsed.contains { $0.written == "a" || $0.written == "x" || $0.written == "y" || $0.written.contains("->") })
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

    func testCombiningMarksAndJoinersBelongToTheWord() {
        let vocabulary = DictationVocabulary(entries: [Self.pair("राम", "Ram"), Self.pair("خواهم", "X"), Self.pair("гит", "git")])
        XCTAssertEqual(vocabulary.apply("राम और"), "Ram और")
        XCTAssertEqual(vocabulary.apply("रामायण"), "रामायण")
        XCTAssertEqual(vocabulary.apply("می\u{200C}خواهم"), "می\u{200C}خواهم")
        XCTAssertEqual(vocabulary.apply("خواهم"), "X")
        XCTAssertEqual(vocabulary.apply("гит\u{301}"), "гит\u{301}")
        XCTAssertEqual(vocabulary.apply("гит"), "git")
    }

    func testEmptyVocabularyIsIdentity() {
        let text = "Строка с\nпереводом   и эмодзи 🎙️ и «порт 3»"
        XCTAssertEqual(DictationVocabulary(entries: []).apply(text), text)
    }
}

private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

extension DictationVocabularyTests {
    static func typed(_ vocabulary: DictationVocabulary, _ final: String) -> (text: String, halted: Bool) {
        var live = DictationLiveTyping(previous: nil)
        var out = ""
        let words = final.split(separator: " ").map(String.init)
        for count in words.indices.map({ $0 + 1 }) {
            if let chunk = live.chunk(committed: vocabulary.apply(vocabulary.holdBack(words.prefix(count).joined(separator: " ")))) {
                out += chunk
            }
        }
        return (out + live.remainder(final: vocabulary.apply(final)), live.halted)
    }

    static func squeeze(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    func testHoldBack() {
        let vocabulary = DictationVocabulary(entries: Self.fixture)
        XCTAssertEqual(vocabulary.holdBack("Блунвор открыл. Порт"), "Блунвор открыл.")
        XCTAssertEqual(vocabulary.holdBack("Порт открыт"), "Порт открыт")
        XCTAssertEqual(DictationVocabulary(entries: [Self.pair("claude", "Claude Code")]).holdBack("claude"), "")
        XCTAssertEqual(DictationVocabulary(entries: []).holdBack("Порт"), "Порт")
    }

    func testHoldBackPhrasesWithPunctuation() {
        let cases: [(DictationTerm, String, String)] = [
            (Self.pair("ну, да", "ага"), "он сказал ну, да конечно", "он сказал ага конечно"),
            (Self.pair("next. js", "Next.js"), "открой next. js сейчас", "открой Next.js сейчас"),
            (Self.pair("т. е.", "то есть"), "это т. е. так", "это то есть так"),
            (Self.pair("си# код", "C# code"), "пиши си# код тут", "пиши C# code тут")
        ]
        for (term, final, expected) in cases {
            let result = Self.typed(DictationVocabulary(entries: [term]), final)
            XCTAssertEqual(Self.squeeze(result.text), expected)
            XCTAssertFalse(result.halted, final)
        }
        let vocabulary = DictationVocabulary(entries: [Self.pair("ну, да", "ага"), Self.pair("порт 3", "worktree")])
        XCTAssertEqual(vocabulary.holdBack("он сказал ну,"), "он сказал")
        XCTAssertEqual(vocabulary.holdBack("открыл. Порт"), "открыл.")
    }

    func testLiveTypingMatchesFinal() {
        let vocabulary = DictationVocabulary(entries: Self.fixture)
        var live = DictationLiveTyping(previous: nil)
        var out = live.chunk(committed: vocabulary.apply(vocabulary.holdBack("Порт"))) ?? ""
        out += live.chunk(committed: vocabulary.apply(vocabulary.holdBack("Порт 3 через"))) ?? ""
        out += live.remainder(final: vocabulary.apply("Порт 3 через Glab"))
        XCTAssertEqual(Self.squeeze(out), "Worktree через glab")
        XCTAssertFalse(live.halted)

        let claude = DictationVocabulary(entries: [Self.pair("claude", "Claude Code")])
        let result = Self.typed(claude, "claude code is here")
        XCTAssertEqual(Self.squeeze(result.text), "Claude Code is here")
        XCTAssertFalse(result.halted)

        let overlap = DictationVocabulary(entries: [Self.pair("клод код", "Claude Code"), Self.pair("код ревью", "code review")])
        let third = Self.typed(overlap, "Открой клод код ревью сейчас")
        XCTAssertEqual(Self.squeeze(third.text), "Открой Claude Code ревью сейчас")
        XCTAssertFalse(third.halted)
    }

    func testIdempotentAndLiveOnSyntheticDictionaries() {
        let tokens = ["a", "b", "c", "d"]
        for mixed in [false, true] {
            var rng = SplitMix(state: 42)
            func phrase(_ count: Int) -> String {
                (0 ..< count).map { _ in tokens.randomElement(using: &rng)! }.joined(separator: " ")
            }
            func cap(_ text: String) -> String {
                guard mixed else { return text }
                return text.split(separator: " ").map { Bool.random(using: &rng) ? $0.uppercased() : String($0) }.joined(separator: " ")
            }
            for index in 0 ..< 2000 {
                let pairs = (0 ..< Int.random(in: 1 ... 3, using: &rng)).map { _ in
                    Self.pair(phrase(Int.random(in: 1 ... 2, using: &rng)), cap(phrase(Int.random(in: 1 ... 2, using: &rng))))
                }
                let terms = (0 ..< Int.random(in: 0 ... 2, using: &rng)).map { _ in Self.word(cap(phrase(Int.random(in: 1 ... 2, using: &rng)))) }
                let vocabulary = DictationVocabulary(entries: terms + pairs)
                var words = (0 ..< Int.random(in: 1 ... 7, using: &rng)).map { _ in tokens.randomElement(using: &rng)! }
                for position in words.indices {
                    if Int.random(in: 0 ..< 5, using: &rng) == 0 { words[position] += "." }
                    if Int.random(in: 0 ..< 4, using: &rng) == 0 { words[position] = words[position].capitalized }
                }
                let text = words.joined(separator: " ")
                let final = vocabulary.apply(text)
                let again = vocabulary.apply(final)
                let label = "#\(index) mixed=\(mixed) terms=\(terms.map { $0.written }) pairs=\(pairs.map { "\($0.heard) -> \($0.written)" }) text=\(text)"
                if mixed {
                    XCTAssertEqual(again.lowercased(), final.lowercased(), label)
                } else {
                    XCTAssertEqual(again, final, label)
                }
                let result = Self.typed(vocabulary, text)
                XCTAssertFalse(result.halted, label)
                XCTAssertEqual(Self.squeeze(result.text), Self.squeeze(final), label)
            }
        }
    }

    func testLiveOnFixtureWithSuffixes() {
        let suffixes = ["а", "ы", "ов", "ка", "ик", "ный", "ство", "ий", "ом", "ах", "ушка"]
        var entries = Self.fixture
        for suffix in suffixes {
            entries += [Self.pair("блунвор\(suffix)", "Lanivor\(suffix)"), Self.pair("порт 3\(suffix)", "worktree\(suffix)"), Self.pair("Glab\(suffix)", "glab\(suffix)"), Self.pair("OlmaBok\(suffix)", "OlmaBek\(suffix)"), Self.pair("холом 2-бит\(suffix)", "HLTB\(suffix)")]
        }
        entries = Array(entries.prefix(58))
        XCTAssertEqual(entries.count, 58)
        let vocabulary = DictationVocabulary(entries: entries)
        let phrases = [
            "Блунвор открыл. Порт 3 через Glab, Secret OlmaBok, время через HLTB.",
            "Портал 3 блунворый",
            "claude code и claude",
            "порт 3 ка и блунворов потом холом 2-бит",
            "Порт 3ка. Порт 3 ом Glabик, OlmaBokный"
        ]
        for phrase in phrases {
            let final = vocabulary.apply(phrase)
            XCTAssertEqual(vocabulary.apply(final), final, phrase)
            let result = Self.typed(vocabulary, phrase)
            XCTAssertFalse(result.halted, phrase)
            XCTAssertEqual(Self.squeeze(result.text), Self.squeeze(final), phrase)
        }
    }
}

extension DictationVocabularyTests {
    func testParseAndRender() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let text = "A → B\nC -> D\n\nE\n -> F\nx -> y -> z\nодин два три четыре пять шесть -> 6"
        let parsed = DictationVocabulary.parse(text, now: now)
        XCTAssertEqual(parsed.rejected, ["-> F", "x -> y -> z"])
        XCTAssertEqual(parsed.entries.map(\.written), ["B", "D", "E", "6"])
        XCTAssertEqual(parsed.entries.map(\.heard), [["A"], ["C"], [], ["один два три четыре пять шесть"]])
        XCTAssertTrue(parsed.entries.allSatisfy { $0.source == "manual" && $0.added == now })
        XCTAssertEqual(DictationVocabulary(entries: parsed.entries).rejected, ["один два три четыре пять шесть"])
        XCTAssertEqual(DictationVocabulary.render(parsed.entries), "A → B\nC → D\nE\nодин два три четыре пять шесть → 6")
        XCTAssertEqual(DictationVocabulary.parse("  x   →   y  \n", now: now).entries.map(\.written), ["y"])
        XCTAssertEqual(DictationVocabulary.parse("a ->", now: now).rejected, ["a ->"])
        let over = DictationVocabulary.render(parsed.entries)
        XCTAssertEqual(DictationVocabulary.render(DictationVocabulary.parse(over, now: now).entries), over)
    }

    func testMergedKeepsProvenanceAndForeignEntries() throws {
        let added = Date(timeIntervalSince1970: 1_700_000_000)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let hltb = DictationTerm(written: "HLTB", heard: ["холом 2-бит"], source: "imported", added: added)
        let old = DictationTerm(written: "Old", heard: [], source: "manual", added: added)
        var future = DictationTerm(written: "Fut", heard: [], source: "future", added: added)
        future.fields["extra"] = .number(1)
        let auto = DictationTerm(written: "Auto", heard: [], source: "learned", added: added)
        let arrow = DictationTerm(fields: ["written": .string("a->b"), "source": .string("manual")])
        let existing = [hltb, old, future, auto, arrow]
        let field = DictationVocabulary.parse("холом 2-бит → HLTB\nNew", now: now).entries
        let merged = DictationVocabulary.merged(field, into: existing)
        XCTAssertEqual(merged.map(\.written), ["HLTB", "New", "Fut", "Auto", "a->b"])
        XCTAssertEqual(merged[0].source, "imported")
        XCTAssertEqual(merged[0].added, added)
        XCTAssertEqual(merged[1].source, "manual")
        XCTAssertEqual(merged[1].added, now)
        XCTAssertEqual(merged[2], future)
        XCTAssertEqual(merged[3], auto)
        XCTAssertEqual(merged[4], arrow)

        var multi = DictationTerm(written: "Z", heard: ["з один", "з два"], source: "harvested", added: added)
        multi.fields["note"] = .string("keep")
        let split = DictationVocabulary.merged(DictationVocabulary.parse(DictationVocabulary.render([multi]), now: now).entries, into: [multi])
        XCTAssertEqual(split.map(\.heard), [["з один"], ["з два"]])
        XCTAssertTrue(split.allSatisfy { $0.source == "harvested" && $0.added == added && $0.fields["note"] == .string("keep") })
    }

    func testMergedKeepsHeardThatIsNotAStringArray() throws {
        let text = try term(#"{"written":"HLTB","heard":"холом 2-бит","source":"manual"}"#)
        let mixed = try term(#"{"written":"K","heard":["икс",5],"source":"manual"}"#)
        let field = DictationVocabulary.parse("HLTB\nикс → K", now: Date(timeIntervalSince1970: 1_800_000_000)).entries
        let merged = DictationVocabulary.merged(field, into: [text, mixed])
        XCTAssertEqual(merged[0].fields["heard"], .string("холом 2-бит"))
        XCTAssertEqual(merged[1].fields["heard"], .array([.string("икс"), .number(5)]))
    }
}

extension DictationVocabularyTests {
    private func temporaryFile() throws -> URL {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("vocabulary-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("vocabulary.json")
    }

    func testStoreRoundTripAndCache() throws {
        let url = try temporaryFile()
        let store = DictationVocabularyStore(url: url)
        XCTAssertEqual(store.entries, [])
        XCTAssertTrue(store.current.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let added = Date(timeIntervalSince1970: 1_800_000_000)
        let term = DictationTerm(written: "HLTB", heard: ["холом 2-бит"], source: "imported", added: added)
        XCTAssertTrue(store.update { $0 + [term, Self.word("Lanivor")] })
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attributes[.posixPermissions] as? NSNumber, 0o600)
        let second = DictationVocabularyStore(url: url)
        XCTAssertEqual(second.entries, store.entries)
        XCTAssertEqual(second.current.apply("холом 2-бит"), "HLTB")
        let builds = store.builds
        XCTAssertTrue(store.update { $0 })
        XCTAssertEqual(store.builds, builds)
        XCTAssertTrue(store.update { $0 + [Self.word("Extra")] })
        XCTAssertEqual(store.builds, builds + 1)
        XCTAssertFalse(store.reload())
        XCTAssertEqual(DictationVocabularyStore(url: nil).current.isEmpty, true)
    }

    func testStoreReloadsExternalEdit() throws {
        let url = try temporaryFile()
        let first = DictationVocabularyStore(url: url)
        let second = DictationVocabularyStore(url: url)
        XCTAssertTrue(second.update { $0 + [Self.pair("гит", "git")] })
        let builds = first.builds
        XCTAssertTrue(first.reload())
        XCTAssertEqual(first.builds, builds + 1)
        XCTAssertEqual(first.entries, second.entries)
        XCTAssertEqual(first.current.apply("гит"), "git")
        XCTAssertFalse(first.reload())
        XCTAssertTrue(second.update { $0 + [Self.word("Second")] })
        XCTAssertFalse(first.update { $0 + [Self.word("Lost")] })
        XCTAssertEqual(first.entries, second.entries)
        XCTAssertEqual(DictationVocabularyStore(url: url).entries, second.entries)
        XCTAssertFalse(first.entries.contains { $0.written == "Lost" })
        XCTAssertTrue(first.update { $0 + [Self.word("Mine")] })
        XCTAssertFalse(first.reload())
    }

    func testUnknownKeysSurviveUpdate() throws {
        let url = try temporaryFile()
        let text = #"{"candidates":[1],"terms":[{"written":"OlmaBek","source":"manual","uses":3,"extra":{"a":true}}]}"#
        try Data(text.utf8).write(to: url)
        let store = DictationVocabularyStore(url: url)
        XCTAssertEqual(store.entries.map(\.written), ["OlmaBek"])
        XCTAssertTrue(store.update { $0 + [Self.word("Other")] })
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(object["candidates"] as? [Int], [1])
        let terms = try XCTUnwrap(object["terms"] as? [[String: Any]])
        XCTAssertEqual(terms.count, 2)
        XCTAssertEqual(terms[0]["uses"] as? Int, 3)
        XCTAssertEqual((terms[0]["extra"] as? [String: Bool]), ["a": true])
        XCTAssertEqual(terms[0]["written"] as? String, "OlmaBek")
    }
}
