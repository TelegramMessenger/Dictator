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
        guard case .failure = DictationVocabularyImport.wisprRows(text, temporary: textTemporary) else {
            return XCTFail("Expected a failure for a file that is not SQLite")
        }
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
}
