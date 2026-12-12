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
    public static let learned = "learned"
    public static let team = "team"
    public static let notTerm = "notTerm"
    public static let existing = "existing"
    public static let unfit = "unfit"
    public static let conflict = "conflict"
    public static let full = "full"

    static let temporaryPrefix = "dictator-wispr-import-"

    private static let notTermPattern = try! NSRegularExpression(pattern: "[.!?,](?:\\s|$)|@|://")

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

    public static func wispr(_ rows: [DictationWisprRow], now: Date) -> [DictationImportCandidate] {
        rows.compactMap { row in
            guard !row.deleted, !row.snippet else { return nil }
            let phrase = row.phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement = (row.replacement ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phrase.isEmpty else { return nil }
            let term = replacement.isEmpty
                ? DictationTerm(written: phrase, heard: [], source: DictationTerm.imported, added: now)
                : DictationTerm(written: replacement, heard: [phrase], source: DictationTerm.imported, added: now)
            let reason = row.team ? team : (row.manual ? nil : learned)
            return DictationImportCandidate(term: term, origin: "Wispr Flow", checked: reason == nil, reason: reason)
        }
    }

    public static func candidates(_ found: [DictationImportCandidate], existing terms: [DictationTerm]) -> [DictationImportCandidate] {
        let own = terms.filter(\.isOwn)
        let present = Set(own.flatMap(keys))
        let rejected = DictationVocabulary(entries: own).rejected
        var accepted = own
        var result: [DictationImportCandidate] = []
        for var candidate in unique(found) {
            let term = candidate.term
            if Self.keys(term).contains(where: present.contains) {
                candidate.checked = false
                candidate.reason = existing
            } else if !fits(term) {
                candidate.checked = false
                candidate.reason = unfit
            } else if candidate.checked {
                if DictationVocabulary(entries: accepted + [term]).rejected == rejected {
                    accepted.append(term)
                } else {
                    candidate.checked = false
                    candidate.reason = DictationVocabulary(entries: own + [term]).rejected == rejected ? full : conflict
                }
            }
            result.append(candidate)
        }
        return result.filter(\.checked) + result.filter { !$0.checked }
    }

    public static func canCheck(_ index: Int, in candidates: [DictationImportCandidate], existing terms: [DictationTerm]) -> Bool {
        guard candidates.indices.contains(index) else { return false }
        let own = terms.filter(\.isOwn)
        var chosen = candidates
        chosen[index].checked = true
        return DictationVocabulary(entries: adding(chosen, to: own)).rejected == DictationVocabulary(entries: own).rejected
    }

    public static func visible(_ candidates: [DictationImportCandidate]) -> [DictationImportCandidate] {
        candidates.filter { $0.reason != existing && $0.reason != unfit }
    }

    public static func summary(_ candidates: [DictationImportCandidate]) -> (adding: Int, total: Int, existing: Int, unfit: Int) {
        let shown = visible(candidates)
        return (
            adding: shown.filter(\.checked).count,
            total: shown.count,
            existing: candidates.filter { $0.reason == Self.existing }.count,
            unfit: candidates.filter { $0.reason == Self.unfit }.count
        )
    }

    public static func adding(_ chosen: [DictationImportCandidate], to existing: [DictationTerm], source: String = DictationTerm.imported) -> [DictationTerm] {
        var present = Set(existing.filter(\.isOwn).flatMap(keys))
        return existing + chosen.filter(\.checked).compactMap { candidate in
            let candidateKeys = keys(candidate.term)
            guard !candidateKeys.contains(where: present.contains) else { return nil }
            present.formUnion(candidateKeys)
            var term = candidate.term
            term.source = source
            return term
        }
    }

    private static func unique(_ found: [DictationImportCandidate]) -> [DictationImportCandidate] {
        var result: [DictationImportCandidate] = []
        var index: [String: Int] = [:]
        for var candidate in found {
            if candidate.reason == nil, looksLikeSentence(candidate.term) {
                candidate.checked = false
                candidate.reason = notTerm
            }
            let keys = Self.keys(candidate.term)
            if let at = keys.compactMap({ index[$0] }).first {
                if candidate.checked, !result[at].checked {
                    result[at] = candidate
                }
                continue
            }
            for key in keys {
                index[key] = result.count
            }
            result.append(candidate)
        }
        return result
    }

    private static func keys(_ term: DictationTerm) -> [String] {
        let written = DictationVocabulary.key(term.written)
        return term.heard.isEmpty ? [written] : term.heard.map { DictationVocabulary.key($0) + "\u{0}" + written }
    }

    private static func fits(_ term: DictationTerm) -> Bool {
        term.isOwn && DictationVocabulary(entries: [term]).rejected.isEmpty
    }

    private static func looksLikeSentence(_ term: DictationTerm) -> Bool {
        ([term.written] + term.heard).contains { line in
            notTermPattern.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
        }
    }

    public static func handyUnreadable() -> HarnessFailure {
        HarnessFailure("Handy's dictionary can't be read.")
    }

    public static func wisprRows(_ url: URL, temporary: URL = FileManager.default.temporaryDirectory) -> Result<[DictationWisprRow], HarnessFailure> {
        wisprRows(url, temporary: temporary, afterCopy: {})
    }

    static func wisprRows(_ url: URL, temporary: URL, afterCopy: () -> Void) -> Result<[DictationWisprRow], HarnessFailure> {
        let manager = FileManager.default
        for name in (try? manager.contentsOfDirectory(atPath: temporary.path)) ?? [] where name.hasPrefix(temporaryPrefix) {
            try? manager.removeItem(at: temporary.appendingPathComponent(name))
        }
        let folder = temporary.appendingPathComponent(temporaryPrefix + UUID().uuidString, isDirectory: true)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return .failure(wisprUnreadable())
        }
        defer { try? manager.removeItem(at: folder) }
        let copy = folder.appendingPathComponent("flow.sqlite")
        let source = url.resolvingSymlinksInPath()
        let sides = ["-wal", "-shm"].map { URL(fileURLWithPath: source.path + $0).resolvingSymlinksInPath() }
        var steady = false
        for _ in 0 ..< 2 where !steady {
            do {
                for name in try manager.contentsOfDirectory(atPath: folder.path) {
                    try manager.removeItem(at: folder.appendingPathComponent(name))
                }
                let before = stamps(source, sides[0])
                try manager.copyItem(at: source, to: copy)
                for (suffix, side) in zip(["-wal", "-shm"], sides) where manager.fileExists(atPath: side.path) {
                    try manager.copyItem(at: side, to: URL(fileURLWithPath: copy.path + suffix))
                }
                for name in try manager.contentsOfDirectory(atPath: folder.path) {
                    guard try folder.appendingPathComponent(name).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                        return .failure(wisprUnreadable())
                    }
                }
                afterCopy()
                steady = stamps(source, sides[0]) == before
            } catch {
                return .failure(wisprUnreadable())
            }
        }
        guard steady else {
            return .failure(HarnessFailure("Quit Wispr Flow and try again."))
        }
        var database: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            sqlite3_close(database)
            return .failure(wisprUnreadable())
        }
        defer { sqlite3_close(database) }
        switch intact(database) {
        case .success(true): break
        case .success(false): return .failure(HarnessFailure("Quit Wispr Flow and try again."))
        case let .failure(error): return .failure(error)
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

    private static func stamps(_ main: URL, _ wal: URL) -> [[AnyHashable]?] {
        [main, wal].map { url in
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
            return [attributes[.size] as? Int, attributes[.modificationDate] as? Date]
        }
    }

    private static func wisprUnreadable() -> HarnessFailure {
        HarnessFailure("Wispr Flow's dictionary can't be read.")
    }

    private static func intact(_ database: OpaquePointer?) -> Result<Bool, HarnessFailure> {
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(database, "PRAGMA quick_check", -1, &statement, nil)
        guard prepared == SQLITE_OK else {
            sqlite3_finalize(statement)
            return prepared == SQLITE_NOTADB ? .failure(wisprUnreadable()) : .success(false)
        }
        defer { sqlite3_finalize(statement) }
        var lines: [String] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: lines.append(text(statement, 0) ?? "")
            case SQLITE_DONE: return .success(lines == ["ok"])
            case SQLITE_NOTADB: return .failure(wisprUnreadable())
            default: return .success(false)
            }
        }
    }

    private static func text(_ statement: OpaquePointer?, _ column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }
}
