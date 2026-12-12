import SQLite3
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

    private static let schema = """
    CREATE TABLE "Dictionary" (`id` VARCHAR(36) NOT NULL PRIMARY KEY, `phrase` VARCHAR(255) NOT NULL, `replacement` VARCHAR(255), `teamDictionaryId` VARCHAR(36) NOT NULL DEFAULT '00000000-0000-0000-0000-000000000000', `lastUsed` DATETIME, `frequencyUsed` INTEGER NOT NULL DEFAULT 0, `remoteFrequencyUsed` INTEGER NOT NULL DEFAULT 0, `manualEntry` TINYINT(1) NOT NULL DEFAULT 0, `createdAt` DATETIME NOT NULL, `modifiedAt` DATETIME NOT NULL, `isDeleted` TINYINT(1) NOT NULL DEFAULT 0, `source` VARCHAR(255), `isSnippet` TINYINT(1) NOT NULL DEFAULT 0, `observedSource` VARCHAR(255), `isStarred` TINYINT(1) NOT NULL DEFAULT 0, CONSTRAINT `uq_dictionary_phrase_team_dictionary_id` UNIQUE (`phrase`, `teamDictionaryId`))
    """

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-import-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    private func folder(_ name: String) throws -> URL {
        let url = directory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func execute(_ database: OpaquePointer?, _ sql: String) {
        XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK, sql)
    }

    private func insert(
        _ database: OpaquePointer?,
        _ phrase: String,
        _ replacement: String? = nil,
        manual: Bool = false,
        snippet: Bool = false,
        deleted: Bool = false,
        team: String = "00000000-0000-0000-0000-000000000000",
        source: String = "user"
    ) {
        let replacementSQL = replacement.map { "'\($0)'" } ?? "NULL"
        execute(database, """
        INSERT INTO "Dictionary" (id, phrase, replacement, teamDictionaryId, manualEntry, createdAt, modifiedAt, isDeleted, source, isSnippet, frequencyUsed)
        VALUES ('\(UUID().uuidString)', '\(phrase)', \(replacementSQL), '\(team)', \(manual ? 1 : 0), '2026-12-01', '2026-12-01', \(deleted ? 1 : 0), '\(source)', \(snippet ? 1 : 0), 7)
        """)
    }

    private func fill(_ database: OpaquePointer?) {
        insert(database, "старое", "удалено", manual: true, deleted: true)
        insert(database, "my signature", "Best regards", manual: true, snippet: true)
        insert(database, "холом 2-бит", "HLTB", manual: true)
        insert(database, "OlmaBek", manual: true)
        insert(database, "гит", "git", manual: false, source: "user_edits")
        insert(database, "Team", team: "11111111-2222-3333-4444-555555555555")
    }

    private func makeDatabase(at url: URL, wal: Bool = true) throws -> OpaquePointer? {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        if wal { execute(database, "PRAGMA journal_mode=WAL") }
        execute(database, Self.schema)
        return database
    }

    private func listing(_ url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    private func assertRows(_ rows: [DictationWisprRow], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rows.map(\.phrase), ["старое", "my signature", "холом 2-бит", "OlmaBek", "гит", "Team"], file: file, line: line)
        XCTAssertEqual(rows.map(\.replacement), ["удалено", "Best regards", "HLTB", nil, "git", nil], file: file, line: line)
        XCTAssertEqual(rows.map(\.deleted), [true, false, false, false, false, false], file: file, line: line)
        XCTAssertEqual(rows.map(\.snippet), [false, true, false, false, false, false], file: file, line: line)
        XCTAssertEqual(rows.map(\.manual), [true, true, true, true, false, false], file: file, line: line)
        XCTAssertEqual(rows.map(\.team), [false, false, false, false, false, true], file: file, line: line)
    }

    func testWisprReadsACopyWithAndWithoutWal() throws {
        let plain = try folder("plain")
        let plainFile = plain.appendingPathComponent("flow.sqlite")
        let first = try makeDatabase(at: plainFile)
        fill(first)
        execute(first, "PRAGMA wal_checkpoint(TRUNCATE)")
        sqlite3_close(first)
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: plainFile.path + suffix)
        }
        let plainBytes = try Data(contentsOf: plainFile)
        let plainBefore = try listing(plain)
        XCTAssertEqual(plainBefore, ["flow.sqlite"])
        let plainTemporary = try folder("plain-temporary")
        switch DictationVocabularyImport.wisprRows(plainFile, temporary: plainTemporary) {
        case let .success(rows): assertRows(rows)
        case let .failure(error): XCTFail(error.message)
        }
        XCTAssertEqual(try Data(contentsOf: plainFile), plainBytes)
        XCTAssertEqual(try listing(plain), plainBefore)
        XCTAssertEqual(try listing(plainTemporary), [])

        let live = try folder("live")
        let liveFile = live.appendingPathComponent("flow.sqlite")
        let second = try makeDatabase(at: liveFile)
        defer { sqlite3_close(second) }
        execute(second, "PRAGMA wal_autocheckpoint=0")
        fill(second)
        let mainBytes = try Data(contentsOf: liveFile)
        insert(second, "OnlyInWal", manual: true)
        XCTAssertEqual(try Data(contentsOf: liveFile), mainBytes)
        let liveBefore = try listing(live)
        XCTAssertEqual(liveBefore, ["flow.sqlite", "flow.sqlite-shm", "flow.sqlite-wal"])
        let walBytes = try Data(contentsOf: live.appendingPathComponent("flow.sqlite-wal"))
        let liveTemporary = try folder("live-temporary")
        switch DictationVocabularyImport.wisprRows(liveFile, temporary: liveTemporary) {
        case let .success(rows):
            XCTAssertEqual(rows.count, 7)
            XCTAssertEqual(rows.last?.phrase, "OnlyInWal")
        case let .failure(error): XCTFail(error.message)
        }
        XCTAssertEqual(try Data(contentsOf: liveFile), mainBytes)
        XCTAssertEqual(try Data(contentsOf: live.appendingPathComponent("flow.sqlite-wal")), walBytes)
        XCTAssertEqual(try listing(live), liveBefore)
        XCTAssertEqual(try listing(liveTemporary), [])
    }

    func testWisprThroughASymlinkLeavesTheOriginalAlone() throws {
        let live = try folder("symlink-live")
        let liveFile = live.appendingPathComponent("flow.sqlite")
        let database = try makeDatabase(at: liveFile)
        execute(database, "PRAGMA wal_autocheckpoint=0")
        fill(database)
        insert(database, "OnlyInWal", manual: true)
        let real = try folder("symlink-real")
        let realFile = real.appendingPathComponent("flow.sqlite")
        try FileManager.default.copyItem(at: liveFile, to: realFile)
        try FileManager.default.copyItem(at: live.appendingPathComponent("flow.sqlite-wal"), to: real.appendingPathComponent("flow.sqlite-wal"))
        sqlite3_close(database)
        let link = try folder("symlink-link")
        let linkFile = link.appendingPathComponent("flow.sqlite")
        try FileManager.default.createSymbolicLink(at: linkFile, withDestinationURL: realFile)
        func stamp(_ name: String) throws -> [AnyHashable] {
            let attributes = try FileManager.default.attributesOfItem(atPath: real.appendingPathComponent(name).path)
            return [attributes[.size] as? Int, attributes[.modificationDate] as? Date]
        }
        let before = (try stamp("flow.sqlite"), try stamp("flow.sqlite-wal"))
        let bytes = try Data(contentsOf: realFile)
        XCTAssertGreaterThan(before.1.first as? Int ?? 0, 0)
        let temporary = try folder("symlink-temporary")
        switch DictationVocabularyImport.wisprRows(linkFile, temporary: temporary) {
        case let .success(rows):
            XCTAssertEqual(rows.count, 7)
            XCTAssertEqual(rows.last?.phrase, "OnlyInWal")
        case let .failure(error): XCTFail(error.message)
        }
        XCTAssertEqual(try stamp("flow.sqlite"), before.0)
        XCTAssertEqual(try stamp("flow.sqlite-wal"), before.1)
        XCTAssertEqual(try Data(contentsOf: realFile), bytes)
        XCTAssertEqual(try listing(real), ["flow.sqlite", "flow.sqlite-wal"])
        XCTAssertEqual(try listing(temporary), [])
    }

    func testWisprRetriesWhenTheOriginalChangesDuringTheCopy() throws {
        let place = try folder("changing")
        let file = place.appendingPathComponent("flow.sqlite")
        let database = try makeDatabase(at: file)
        fill(database)
        execute(database, "PRAGMA wal_checkpoint(TRUNCATE)")
        sqlite3_close(database)
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: file.path + suffix)
        }
        func touch() {
            let date = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? Date()
            try? FileManager.default.setAttributes([.modificationDate: date.addingTimeInterval(10)], ofItemAtPath: file.path)
        }
        var copies = 0
        let once = try folder("changing-once")
        switch DictationVocabularyImport.wisprRows(file, temporary: once, afterCopy: {
            copies += 1
            if copies == 1 { touch() }
        }) {
        case let .success(rows): assertRows(rows)
        case let .failure(error): XCTFail(error.message)
        }
        XCTAssertEqual(copies, 2)
        XCTAssertEqual(try listing(once), [])

        copies = 0
        let always = try folder("changing-always")
        guard case let .failure(error) = DictationVocabularyImport.wisprRows(file, temporary: always, afterCopy: {
            copies += 1
            touch()
        }) else {
            return XCTFail("Expected a failure while the original keeps changing")
        }
        XCTAssertEqual(error.message, "Quit Wispr Flow and try again.")
        XCTAssertEqual(copies, 2)
        XCTAssertEqual(try listing(always), [])
    }

    func testWisprRemovesCopiesLeftByAnEarlierExit() throws {
        let temporary = try folder("leftovers")
        let stale = temporary.appendingPathComponent(DictationVocabularyImport.temporaryPrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        try Data("old copy".utf8).write(to: stale.appendingPathComponent("flow.sqlite"))
        let foreign = temporary.appendingPathComponent("somebody-else", isDirectory: true)
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        _ = DictationVocabularyImport.wisprRows(directory.appendingPathComponent("none.sqlite"), temporary: temporary)
        XCTAssertEqual(try listing(temporary), ["somebody-else"])
    }

    func testWisprFailures() throws {
        let unreadable = "Wispr Flow's dictionary can't be read."
        let missing = try folder("missing-temporary")
        guard case let .failure(absent) = DictationVocabularyImport.wisprRows(directory.appendingPathComponent("none.sqlite"), temporary: missing) else {
            return XCTFail("Expected a failure for a missing file")
        }
        XCTAssertEqual(absent.message, unreadable)
        XCTAssertEqual(try listing(missing), [])

        let text = directory.appendingPathComponent("text.sqlite")
        try Data("this is not a database, just text".utf8).write(to: text)
        let textTemporary = try folder("text-temporary")
        guard case let .failure(notDatabase) = DictationVocabularyImport.wisprRows(text, temporary: textTemporary) else {
            return XCTFail("Expected a failure for a file that is not SQLite")
        }
        XCTAssertEqual(notDatabase.message, unreadable)
        XCTAssertEqual(try listing(textTemporary), [])

        let bare = directory.appendingPathComponent("bare.sqlite")
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(bare.path, &database), SQLITE_OK)
        execute(database, "CREATE TABLE Other (id INTEGER)")
        sqlite3_close(database)
        let bareTemporary = try folder("bare-temporary")
        guard case let .failure(noTable) = DictationVocabularyImport.wisprRows(bare, temporary: bareTemporary) else {
            return XCTFail("Expected a failure for a database without Dictionary")
        }
        XCTAssertEqual(noTable.message, unreadable)
        XCTAssertEqual(try listing(bareTemporary), [])
    }

    func testWisprTornCopyAsksToQuit() throws {
        let place = try folder("torn")
        let file = place.appendingPathComponent("flow.sqlite")
        let database = try makeDatabase(at: file, wal: false)
        for number in 0 ..< 200 {
            insert(database, "term number \(number) with some padding to fill pages", "written \(number)", manual: true)
        }
        sqlite3_close(database)
        var bytes = try Data(contentsOf: file)
        XCTAssertGreaterThan(bytes.count, 3 * 4096)
        bytes.replaceSubrange(4096 ..< 8192, with: Data(repeating: 0xFF, count: 4096))
        try bytes.write(to: file)
        let temporary = try folder("torn-temporary")
        guard case let .failure(error) = DictationVocabularyImport.wisprRows(file, temporary: temporary) else {
            return XCTFail("Expected a failure for a torn copy")
        }
        XCTAssertEqual(error.message, "Quit Wispr Flow and try again.")
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try listing(temporary), [])
    }

    private func row(
        _ phrase: String,
        _ replacement: String? = nil,
        snippet: Bool = false,
        deleted: Bool = false,
        manual: Bool = true,
        team: Bool = false
    ) -> DictationWisprRow {
        DictationWisprRow(phrase: phrase, replacement: replacement, snippet: snippet, deleted: deleted, manual: manual, team: team)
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

    func testWisprMapping() throws {
        let rows = [
            row("старое", "удалено", deleted: true),
            row("my signature", "Best regards", snippet: true),
            row("холом 2-бит", "HLTB"),
            row("OlmaBek"),
            row("гит", "git", manual: false),
            row("Team", team: true),
            row("Spaced", "  ")
        ]
        let found = DictationVocabularyImport.wispr(rows, now: now)
        XCTAssertEqual(found.count, 5)
        XCTAssertEqual(found[0].term.heard, ["холом 2-бит"])
        XCTAssertEqual(found[0].term.written, "HLTB")
        XCTAssertEqual(found[1].term.heard, [])
        XCTAssertEqual(found[1].term.written, "OlmaBek")
        XCTAssertEqual(found[2].term.heard, ["гит"])
        XCTAssertEqual(found[2].term.written, "git")
        XCTAssertEqual(found.map(\.checked), [true, true, false, false, true])
        XCTAssertEqual(found.map(\.reason), [nil, nil, DictationVocabularyImport.learned, DictationVocabularyImport.team, nil])
        XCTAssertTrue(found.allSatisfy { $0.origin == "Wispr Flow" && $0.term.source == DictationTerm.imported && $0.term.added == now })
        XCTAssertEqual(found[0].term.fields.keys.sorted(), ["added", "heard", "source", "written"])
        let arrow = DictationVocabularyImport.candidates(DictationVocabularyImport.wispr([row("a", "b->c"), row("x\ny")], now: now), existing: [])
        XCTAssertEqual(arrow.map(\.reason), [DictationVocabularyImport.unfit, DictationVocabularyImport.unfit])
        XCTAssertEqual(arrow.map(\.checked), [false, false])
        XCTAssertEqual(DictationVocabularyImport.visible(arrow), [])
    }

    func testDuplicateKeepsTheCheckedRow() throws {
        let team = DictationImportCandidate(term: own("Lanivor"), origin: "Wispr Flow", checked: false, reason: DictationVocabularyImport.team)
        let personal = DictationImportCandidate(term: own("lanivor"), origin: "Wispr Flow", checked: true)
        let handy = DictationImportCandidate(term: own("Lanivor"), origin: "Handy", checked: true)
        for order in [[team, personal], [personal, team]] {
            let shown = DictationVocabularyImport.visible(DictationVocabularyImport.candidates(order, existing: []))
            XCTAssertEqual(shown.map(\.checked), [true])
            XCTAssertEqual(shown.map(\.reason), [nil])
        }
        let both = DictationVocabularyImport.candidates([handy, personal], existing: [])
        XCTAssertEqual(DictationVocabularyImport.visible(both).map(\.origin), ["Handy"])
        let hidden = DictationVocabularyImport.candidates([team, personal], existing: [own("Lanivor")])
        XCTAssertEqual(DictationVocabularyImport.summary(hidden).existing, 1)
    }

    private func pair(_ heard: String, _ written: String, origin: String = "Wispr Flow") -> DictationImportCandidate {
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

    func testManualWordsAreNotLostBehindLearnedOnes() throws {
        let learned = (0 ..< 300).map { number in
            DictationImportCandidate(term: own("learned\(number)"), origin: "Wispr Flow", checked: false, reason: DictationVocabularyImport.learned)
        }
        let manual = DictationImportCandidate(term: own("MyManualWord"), origin: "Wispr Flow", checked: true)
        let shown = DictationVocabularyImport.visible(DictationVocabularyImport.candidates(learned + [manual], existing: []))
        XCTAssertEqual(shown.count, 301)
        XCTAssertEqual(shown.first?.term.written, "MyManualWord")
        XCTAssertEqual(shown.map(\.checked).filter { $0 }.count, 1)
        XCTAssertEqual(DictationVocabularyImport.summary(DictationVocabularyImport.candidates(learned + [manual], existing: [])).adding, 1)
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
        let lanivor = own("Lanivor")
        let hidden = DictationTerm(fields: ["written": .string("Learned"), "source": .string("learned")])
        let all = DictationVocabularyImport.candidates(found(["lanivor", "Fresh", "FRESH", "Learned"]), existing: [lanivor, hidden])
        XCTAssertEqual(DictationVocabularyImport.visible(all).map(\.term.written), ["Fresh", "Learned"])
        XCTAssertEqual(DictationVocabularyImport.summary(all).existing, 1)

        let pair = DictationImportCandidate(term: DictationTerm(written: "git", heard: ["гит"], source: DictationTerm.imported, added: now), origin: "Wispr Flow", checked: true)
        let sameWritten = DictationImportCandidate(term: own("git"), origin: "Handy", checked: true)
        let mixed = DictationVocabularyImport.candidates([pair, sameWritten], existing: [own("git", heard: ["гит"])])
        XCTAssertEqual(DictationVocabularyImport.visible(mixed).map(\.origin), ["Handy"])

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
