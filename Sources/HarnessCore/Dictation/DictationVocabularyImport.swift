import Foundation
import SQLite3

public struct DictationImportCandidate: Equatable, Sendable {
    public var term: DictationTerm
    public var origin: String
    public var checked: Bool
    public var reason: String?

    public init(term: DictationTerm, origin: String, checked: Bool, reason: String? = nil) {
        self.term = term
        self.origin = origin
        self.checked = checked
        self.reason = reason
    }
}

public struct DictationWisprRow: Equatable, Sendable {
    public var phrase: String
    public var replacement: String?
    public var snippet: Bool
    public var deleted: Bool
    public var manual: Bool
    public var team: Bool

    public init(phrase: String, replacement: String?, snippet: Bool, deleted: Bool, manual: Bool, team: Bool) {
        self.phrase = phrase
        self.replacement = replacement
        self.snippet = snippet
        self.deleted = deleted
        self.manual = manual
        self.team = team
    }
}

public enum DictationVocabularyImport {
    public static let maximumPreview = 300

    public static func handy(_ data: Data, now: Date) -> [DictationImportCandidate]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let settings = root["settings"] as? [String: Any],
              let words = settings["custom_words"] as? [Any] else {
            return nil
        }
        return words.compactMap { $0 as? String }.compactMap { word in
            let text = word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return DictationImportCandidate(
                term: DictationTerm(written: text, heard: [], source: DictationTerm.imported, added: now),
                origin: "Handy",
                checked: true
            )
        }
    }

    public static func handyUnreadable() -> HarnessFailure {
        HarnessFailure("Handy's dictionary can't be read.")
    }

    public static func wisprRows(_ url: URL, temporary: URL = FileManager.default.temporaryDirectory) -> Result<[DictationWisprRow], HarnessFailure> {
        let manager = FileManager.default
        let folder = temporary.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return .failure(wisprUnreadable())
        }
        defer { try? manager.removeItem(at: folder) }
        let copy = folder.appendingPathComponent("flow.sqlite")
        do {
            try manager.copyItem(at: url, to: copy)
            for suffix in ["-wal", "-shm"] {
                let side = URL(fileURLWithPath: url.path + suffix)
                if manager.fileExists(atPath: side.path) {
                    try manager.copyItem(at: side, to: URL(fileURLWithPath: copy.path + suffix))
                }
            }
        } catch {
            return .failure(wisprUnreadable())
        }
        var database: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            sqlite3_close(database)
            return .failure(wisprUnreadable())
        }
        defer { sqlite3_close(database) }
        guard intact(database) else {
            return .failure(HarnessFailure("Quit Wispr Flow and try again."))
        }
        var statement: OpaquePointer?
        let query = "SELECT phrase, replacement, isSnippet, isDeleted, manualEntry, teamDictionaryId FROM Dictionary ORDER BY rowid"
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            sqlite3_finalize(statement)
            return .failure(wisprUnreadable())
        }
        defer { sqlite3_finalize(statement) }
        var rows: [DictationWisprRow] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                let team = text(statement, 5) ?? ""
                rows.append(DictationWisprRow(
                    phrase: text(statement, 0) ?? "",
                    replacement: text(statement, 1),
                    snippet: sqlite3_column_int(statement, 2) != 0,
                    deleted: sqlite3_column_int(statement, 3) != 0,
                    manual: sqlite3_column_int(statement, 4) != 0,
                    team: !team.isEmpty && team != "00000000-0000-0000-0000-000000000000"
                ))
            case SQLITE_DONE:
                return .success(rows)
            default:
                return .failure(wisprUnreadable())
            }
        }
    }

    private static func wisprUnreadable() -> HarnessFailure {
        HarnessFailure("Wispr Flow's dictionary can't be read.")
    }

    private static func intact(_ database: OpaquePointer?) -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "PRAGMA quick_check", -1, &statement, nil) == SQLITE_OK else {
            sqlite3_finalize(statement)
            return false
        }
        defer { sqlite3_finalize(statement) }
        var lines: [String] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: lines.append(text(statement, 0) ?? "")
            case SQLITE_DONE: return lines == ["ok"]
            default: return false
            }
        }
    }

    private static func text(_ statement: OpaquePointer?, _ column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }
}
