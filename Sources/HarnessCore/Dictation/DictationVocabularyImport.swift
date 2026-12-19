import Foundation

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

public enum DictationVocabularyImport {
    public static let notTerm = "notTerm"
    public static let existing = "existing"
    public static let unfit = "unfit"
    public static let conflict = "conflict"
    public static let full = "full"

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

    public static func candidates(_ found: [DictationImportCandidate], existing terms: [DictationTerm]) -> [DictationImportCandidate] {
        let present = Set(terms.flatMap(keys))
        let hints = found.allSatisfy { $0.term.heard.isEmpty } ? DictationVocabulary.hintRules(in: terms) : nil
        lazy var rejected = DictationVocabulary.rejectedLines(in: terms)
        var available = hints?.availableLines ?? 0
        var accepted = terms
        var result: [DictationImportCandidate] = []
        for var candidate in unique(found) {
            let term = candidate.term
            if Self.keys(term).contains(where: present.contains) {
                candidate.checked = false
                candidate.reason = existing
            } else if !fits(term) {
                candidate.checked = false
                candidate.reason = unfit
            } else if candidate.checked, let hints {
                if hints.availableLines <= 0 || hints.blocks(term.written) {
                    candidate.checked = false
                    candidate.reason = conflict
                } else if available == 0 {
                    candidate.checked = false
                    candidate.reason = full
                } else {
                    available -= 1
                }
            } else if candidate.checked {
                if DictationVocabulary.rejectedLines(in: accepted + [term]) == rejected {
                    accepted.append(term)
                } else {
                    candidate.checked = false
                    candidate.reason = DictationVocabulary.rejectedLines(in: terms + [term]) == rejected ? full : conflict
                }
            }
            result.append(candidate)
        }
        return result.filter(\.checked) + result.filter { !$0.checked }
    }

    public static func canCheck(_ index: Int, in candidates: [DictationImportCandidate], existing terms: [DictationTerm]) -> Bool {
        guard candidates.indices.contains(index) else { return false }
        var chosen = candidates
        chosen[index].checked = true
        return validatedAddition(chosen, to: terms) != nil
    }

    public static func validatedAddition(_ chosen: [DictationImportCandidate], to terms: [DictationTerm]) -> [DictationTerm]? {
        let updated = adding(chosen, to: terms)
        let rejected = DictationVocabulary.rejectedLines(in: updated)
        if rejected.isEmpty, updated.dropFirst(terms.count).allSatisfy({ $0.heard.isEmpty }) {
            return updated
        }
        return rejected == DictationVocabulary.rejectedLines(in: terms) ? updated : nil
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

    public static func adding(_ chosen: [DictationImportCandidate], to existing: [DictationTerm]) -> [DictationTerm] {
        var present = Set(existing.flatMap(keys))
        return existing + chosen.filter(\.checked).compactMap { candidate in
            let candidateKeys = keys(candidate.term)
            guard !candidateKeys.contains(where: present.contains) else { return nil }
            present.formUnion(candidateKeys)
            var term = candidate.term
            term.source = DictationTerm.imported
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
        term.isPlain && DictationVocabulary.rejectedLines(in: [term]).isEmpty
    }

    private static func looksLikeSentence(_ term: DictationTerm) -> Bool {
        ([term.written] + term.heard).contains { line in
            notTermPattern.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
        }
    }

    public static func handyUnreadable() -> HarnessFailure {
        HarnessFailure("Handy's dictionary can't be read.")
    }
}
