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
}
