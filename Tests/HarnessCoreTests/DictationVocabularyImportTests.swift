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

    private func own(_ written: String, heard: [String] = []) -> DictationTerm {
        DictationTerm(written: written, heard: heard, source: DictationTerm.manual, added: nil)
    }

    private func found(_ words: [String]) -> [DictationImportCandidate] {
        words.map { DictationImportCandidate(term: own($0), origin: "Handy", checked: true) }
    }

    func testHandyChecks() throws {
        let json = """
        {"settings": {"custom_words": ["Делаю заметки, термины пишу латиницей.", "Lanivor", "Claude Code", "a@b.c", "один два три четыре пять шесть", "a->b"]}}
        """
        let all = DictationVocabularyImport.candidates(try XCTUnwrap(DictationVocabularyImport.handy(Data(json.utf8), now: now)), existing: [])
        let shown = DictationVocabularyImport.visible(all)
        XCTAssertEqual(shown.map(\.term.written), ["Lanivor", "Claude Code", "Делаю заметки, термины пишу латиницей.", "a@b.c"])
        XCTAssertEqual(shown.map(\.checked), [true, true, false, false])
        XCTAssertEqual(shown.map(\.reason), [nil, nil, DictationVocabularyImport.notTerm, DictationVocabularyImport.notTerm])
        let summary = DictationVocabularyImport.summary(all)
        XCTAssertEqual(summary.unfit, 2)
        XCTAssertEqual(summary.existing, 0)
        XCTAssertEqual(summary.total, 4)
        XCTAssertEqual(summary.adding, 2)
        let punctuation = DictationVocabularyImport.candidates(found(["http://x.y", "ok!", "what?", "a, b", "U.S.A", "3.5"]), existing: [])
        XCTAssertEqual(punctuation.map(\.checked), [true, true, false, false, false, false])
        XCTAssertEqual(punctuation.map(\.term.written), ["U.S.A", "3.5", "http://x.y", "ok!", "what?", "a, b"])
    }

    func testArrowsAndLineBreaksDoNotFit() throws {
        let arrow = DictationVocabularyImport.candidates([pair("a", "b->c")] + found(["x\ny", "d → e"]), existing: [])
        XCTAssertEqual(arrow.map(\.reason), [DictationVocabularyImport.unfit, DictationVocabularyImport.unfit, DictationVocabularyImport.unfit])
        XCTAssertEqual(arrow.map(\.checked), [false, false, false])
        XCTAssertEqual(DictationVocabularyImport.visible(arrow), [])
    }

    func testDuplicateKeepsTheCheckedRow() throws {
        let unchecked = DictationImportCandidate(term: own("Lanivor"), origin: "Handy", checked: false)
        let checked = DictationImportCandidate(term: own("lanivor"), origin: "Handy", checked: true)
        for order in [[unchecked, checked], [checked, unchecked]] {
            let shown = DictationVocabularyImport.visible(DictationVocabularyImport.candidates(order, existing: []))
            XCTAssertEqual(shown.map(\.checked), [true])
            XCTAssertEqual(shown.map(\.reason), [nil])
        }
        let present = DictationVocabularyImport.candidates([unchecked, checked], existing: [own("Lanivor")])
        XCTAssertEqual(DictationVocabularyImport.summary(present).existing, 1)
    }

    private func pair(_ heard: String, _ written: String, origin: String = "Handy") -> DictationImportCandidate {
        DictationImportCandidate(term: DictationTerm(written: written, heard: [heard], source: DictationTerm.imported, added: now), origin: origin, checked: true)
    }

    func testConflictWithExistingEntriesUnchecksTheCandidate() throws {
        let cases: [(existing: [DictationTerm], candidate: DictationImportCandidate)] = [
            ([own("VS Code Insiders")], pair("vs code", "VS Code")),
            ([own("Kubernetes", heard: ["k8s"])], pair("кубер", "k8s")),
            ([own("Claude Code", heard: ["клод"])], pair("клод", "Claude"))
        ]
        for (existing, candidate) in cases {
            let before = DictationVocabulary(entries: existing).rejected
            let shown = DictationVocabularyImport.candidates([candidate, found(["Fresh"])[0]], existing: existing)
            XCTAssertEqual(shown.map(\.checked), [true, false], candidate.term.written)
            XCTAssertEqual(shown.map(\.reason), [nil, DictationVocabularyImport.conflict], candidate.term.written)
            XCTAssertEqual(DictationVocabularyImport.visible(shown).count, 2)
            let result = DictationVocabulary(entries: DictationVocabularyImport.adding(shown, to: existing))
            XCTAssertEqual(result.rejected, before, candidate.term.written)
        }
    }

    func testConflictIgnoresWhatWasAlreadyRejected() throws {
        let tooLong = own(String(repeating: "x", count: 101))
        let shown = DictationVocabularyImport.candidates(found(["Fresh"]), existing: [tooLong])
        XCTAssertEqual(shown.map(\.checked), [true])
        XCTAssertEqual(shown.map(\.reason), [nil])
    }

    func testCheckedWordsAreNotLostBehindUncheckedOnes() throws {
        let unchecked = (0 ..< 300).map { number in
            DictationImportCandidate(term: own("unchecked\(number)"), origin: "Handy", checked: false)
        }
        let wanted = DictationImportCandidate(term: own("MyWord"), origin: "Handy", checked: true)
        let shown = DictationVocabularyImport.visible(DictationVocabularyImport.candidates(unchecked + [wanted], existing: []))
        XCTAssertEqual(shown.count, 301)
        XCTAssertEqual(shown.first?.term.written, "MyWord")
        XCTAssertEqual(shown.map(\.checked).filter { $0 }.count, 1)
        XCTAssertEqual(DictationVocabularyImport.summary(DictationVocabularyImport.candidates(unchecked + [wanted], existing: [])).adding, 1)
    }

    func testRejectionPreviewKeepsTextAndOrderForMixedInvalidEntries() {
        let tooLong = String(repeating: "x", count: 101)
        let entries = [
            own("plain term"),
            own(tooLong),
            own("accepted", heard: ["spoken"]),
            own("second spelling", heard: ["SPOKEN"]),
            own(" "),
            own("one two three four five six")
        ]
        XCTAssertEqual(
            DictationVocabulary.rejectedLines(in: entries),
            [tooLong, " ", "one two three four five six", "SPOKEN"]
        )
    }

    func testCheckingHintsKeepsEarlierWarningsButRejectsNewOnes() throws {
        let terms = [own("Ticket #1", heard: ["ticket one"])]
        let invalid = terms + [own(" ")]
        for existing in [terms, invalid] {
            let added = try XCTUnwrap(DictationVocabularyImport.validatedAddition(found(["Fresh"]), to: existing))
            XCTAssertEqual(added.last?.written, "Fresh")
            XCTAssertEqual(DictationVocabulary.rejectedLines(in: added), DictationVocabulary.rejectedLines(in: existing))
            XCTAssertNil(DictationVocabularyImport.validatedAddition(found(["open ticket one"]), to: existing))
        }
    }

    func testAddingNeverExceedsWhatFits() throws {
        let existing = (0 ..< 299).map { own("existing\($0)") }
        let shown = DictationVocabularyImport.candidates(found(["Alpha", "Beta", "Gamma"]), existing: existing)
        XCTAssertEqual(shown.map(\.checked), [true, false, false])
        XCTAssertEqual(shown.map(\.reason), [nil, DictationVocabularyImport.full, DictationVocabularyImport.full])
        XCTAssertFalse(DictationVocabularyImport.canCheck(1, in: shown, existing: existing))
        var swapped = shown
        swapped[0].checked = false
        XCTAssertTrue(DictationVocabularyImport.canCheck(1, in: swapped, existing: existing))
        XCTAssertEqual(DictationVocabulary(entries: DictationVocabularyImport.adding(shown, to: existing)).rejected, [])
    }

    func testHintPreviewChecksHeardAndWrittenPhrasesAtBothValidationStages() {
        let terms = [own("target beta", heard: ["foo alpha"]), own("beta destination", heard: ["bar charlie"])]
        XCTAssertEqual(DictationVocabulary.rejectedLines(in: terms), ["bar charlie"])
        let rows = DictationVocabularyImport.candidates(found(["new bar charlie", "new target beta", "bar charlie", "other"]), existing: terms)
        XCTAssertEqual(rows.map(\.term.written), ["bar charlie", "other", "new bar charlie", "new target beta"])
        XCTAssertEqual(rows.map(\.checked), [true, true, false, false])
        XCTAssertEqual(rows.map(\.reason), [nil, nil, DictationVocabularyImport.conflict, DictationVocabularyImport.conflict])
    }

    func testHintPreviewCountsEverySpokenVariantAndKeepsConflictsAfterFilling() {
        let terms = (0 ..< DictationVocabulary.maximumLines - 3).map { own("item\($0)") } + [own("brand", heard: ["spoken", "other"])]
        let rows = DictationVocabularyImport.candidates(found(["First", "Second", "new spoken"]), existing: terms)
        XCTAssertEqual(rows.map(\.checked), [true, false, false])
        XCTAssertEqual(rows.map(\.reason), [nil, DictationVocabularyImport.full, DictationVocabularyImport.conflict])
    }

    func testHintOnlyPreviewCountsRejectedLinesAndKeepsCapacityReasons() {
        let terms = (0 ..< DictationVocabulary.maximumLines - 2).map { own("item\($0)") } + [own(" ")]
        let result = DictationVocabularyImport.candidates(found(["First", "Second", "item0", "a->b"]), existing: terms)
        XCTAssertEqual(result.map(\.checked), [true, false, false, false])
        XCTAssertEqual(result.map(\.reason), [nil, DictationVocabularyImport.full, DictationVocabularyImport.existing, DictationVocabularyImport.unfit])

        let full = terms + [own("Last")]
        let blocked = DictationVocabularyImport.candidates(found(["Other"]), existing: full)
        XCTAssertEqual(blocked.first?.reason, DictationVocabularyImport.conflict)
        XCTAssertEqual(blocked.first?.checked, false)
    }

    func testCandidatesThatConflictWithEachOtherAreNotBothChecked() throws {
        let shown = DictationVocabularyImport.candidates([pair("k8s", "Kubernetes"), pair("кубер", "k8s")], existing: [])
        XCTAssertEqual(shown.map(\.checked), [true, false])
        XCTAssertEqual(DictationVocabulary(entries: DictationVocabularyImport.adding(shown, to: [])).rejected, [])
        XCTAssertFalse(DictationVocabularyImport.canCheck(1, in: shown, existing: []))
        let withConflict = DictationVocabularyImport.candidates([pair("vs code", "VS Code")], existing: [own("VS Code Insiders")])
        XCTAssertFalse(DictationVocabularyImport.canCheck(0, in: withConflict, existing: [own("VS Code Insiders")]))
    }

    func testAddingSkipsWhatAppearedSincePreview() throws {
        let chosen = found(["GitHub", "Fresh"]) + [pair("гит", "git")]
        let typed = [own("github"), own("git", heard: ["ГИТ"])]
        let added = DictationVocabularyImport.adding(chosen, to: typed)
        XCTAssertEqual(added.map(\.written), ["github", "git", "Fresh"])
        let twice = DictationVocabularyImport.adding(found(["Same", "same"]), to: [])
        XCTAssertEqual(twice.map(\.written), ["Same"])
    }

    func testPreviewCandidatesAndAdding() throws {
        let all = DictationVocabularyImport.candidates(found(["lanivor", "Fresh", "FRESH", "Other"]), existing: [own("Lanivor")])
        XCTAssertEqual(DictationVocabularyImport.visible(all).map(\.term.written), ["Fresh", "Other"])
        XCTAssertEqual(DictationVocabularyImport.summary(all).existing, 1)

        let mixed = DictationVocabularyImport.candidates([pair("гит", "git"), found(["git"])[0]], existing: [own("git", heard: ["гит"])])
        XCTAssertEqual(DictationVocabularyImport.visible(mixed).map(\.term.heard), [[]])

        let full = (0 ..< 299).map { own("existing\($0)") }
        let nearly = DictationVocabularyImport.candidates(found(["One", "Two", "Three"]), existing: full)
        let summary = DictationVocabularyImport.summary(nearly)
        XCTAssertEqual(summary.adding, 1)
        XCTAssertEqual(summary.total, 3)

        let many = DictationVocabularyImport.candidates(found((0 ..< 400).map { "word\($0)" }), existing: [])
        XCTAssertEqual(DictationVocabularyImport.visible(many).count, 400)
        XCTAssertEqual(DictationVocabularyImport.summary(many).adding, 300)
        XCTAssertEqual(DictationVocabularyImport.summary(many).total, 400)

        let base = [own("First"), own("Second")]
        var chosen = found(["Alpha", "Beta", "Gamma"])
        chosen[1].checked = false
        let added = DictationVocabularyImport.adding(chosen, to: base)
        XCTAssertEqual(added.map(\.written), ["First", "Second", "Alpha", "Gamma"])
        XCTAssertEqual(added.suffix(2).map(\.source), [DictationTerm.imported, DictationTerm.imported])
        XCTAssertEqual(added.first?.source, DictationTerm.manual)
        XCTAssertEqual(DictationVocabularyImport.adding([], to: base), base)
        XCTAssertEqual(DictationVocabularyImport.adding(chosen.map { var copy = $0; copy.checked = false; return copy }, to: base), base)
    }
}
