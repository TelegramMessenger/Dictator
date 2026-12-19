import Foundation

public struct DictationTerm: Codable, Equatable, Sendable {
    public static let manual = "manual"
    public static let imported = "imported"

    public var written: String
    public var heard: [String]
    public var source: String
    public var added: Date?

    public init(written: String, heard: [String], source: String, added: Date?) {
        self.written = written
        self.heard = heard
        self.source = source
        self.added = added
    }

    private enum CodingKeys: String, CodingKey {
        case written, heard, source, added
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        written = try container.decode(String.self, forKey: .written)
        heard = try container.decodeIfPresent([String].self, forKey: .heard) ?? []
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? Self.manual
        added = try container.decodeIfPresent(Date.self, forKey: .added)
    }

    var isPlain: Bool {
        !Self.hasArrowOrBreak(written) && !heard.contains(where: Self.hasArrowOrBreak)
    }

    private static func hasArrowOrBreak(_ text: String) -> Bool {
        text.contains("->") || text.contains("→") || text.rangeOfCharacter(from: .newlines) != nil
    }
}

public struct DictationVocabulary: Equatable, Sendable {
    public static let maximumLines = 300
    public static let maximumLength = 100
    public static let maximumWords = 5

    public enum Rejection: String, Sendable, CaseIterable {
        case lines, length, words, empty, duplicate, chain, nested, overlap, conflict, arrows
    }
    static let maximumHints = 100

    struct Pair: Equatable, Sendable {
        var heard: String
        var written: String
    }

    private struct Row {
        let pair: Pair
        let heardKey: String
        let writtenKey: String
        let heard: [String]
        let written: [String]

        init(_ pair: Pair) {
            self.pair = pair
            heardKey = DictationVocabulary.key(pair.heard)
            writtenKey = DictationVocabulary.key(pair.written)
            heard = DictationVocabulary.words(pair.heard)
            written = DictationVocabulary.words(pair.written)
        }

        var alternatives: [[String]] {
            heardKey == writtenKey ? [heard] : [heard, written]
        }
    }

    fileprivate struct TokenIndex {
        var items: [(owner: Int, words: [String])] = []
        var buckets: [String: [Int]] = [:]

        mutating func add(_ words: [String], owner: Int) {
            let id = items.count
            items.append((owner, words))
            for word in Set(words) {
                buckets[word, default: []].append(id)
            }
        }

        func blocks(_ words: [String]) -> Bool {
            matches(words) { DictationVocabulary.overlaps(words, $0.words) }
        }

        func matches(_ words: [String], where predicate: ((owner: Int, words: [String])) -> Bool) -> Bool {
            var visited = [Bool](repeating: false, count: items.count)
            for word in words {
                for id in buckets[word] ?? [] where !visited[id] {
                    if predicate(items[id]) { return true }
                    visited[id] = true
                }
            }
            return false
        }
    }

    struct HintRules {
        let availableLines: Int
        fileprivate let heards: TokenIndex
        fileprivate let alternatives: TokenIndex

        func blocks(_ hint: String) -> Bool {
            let words = DictationVocabulary.words(hint)
            return heards.blocks(words) || alternatives.blocks(words)
        }
    }

    public let terms: [String]
    public let rejected: [String]
    public let rejectedReasons: [Rejection]
    public let hints: [String]
    let pairs: [Pair]
    private let table: [String: String?]
    private let phrasesByFirstWord: [String: [[String]]]
    private let regex: NSRegularExpression?

    private static let sentenceStart = try! NSRegularExpression(pattern: "(?:^|[.!?…]\\h+|\\n\\h*)$")

    public var isEmpty: Bool {
        terms.isEmpty && pairs.isEmpty
    }

    private static func validate(_ entries: [DictationTerm]) -> (terms: [String], kept: [Row], rejected: [String], reasons: [Rejection], hintRules: HintRules) {
        var rejected: [String] = []
        var reasons: [Rejection] = []
        func reject(_ text: String, _ reason: Rejection) {
            rejected.append(text)
            reasons.append(reason)
        }
        var lines: [(heard: String?, written: String)] = []
        for entry in entries {
            let variants = entry.heard
            if variants.isEmpty {
                lines.append((heard: nil, written: entry.written))
            } else {
                lines.append(contentsOf: variants.map { (heard: Optional($0), written: entry.written) })
            }
        }
        var terms: [String] = []
        var heardPairs: [Pair] = []
        for (number, line) in lines.enumerated() {
            let label = line.heard ?? line.written
            let fits = number < Self.maximumLines
                && label.count <= Self.maximumLength
                && line.written.count <= Self.maximumLength
                && !Self.key(label).isEmpty
                && !Self.key(line.written).isEmpty
            guard fits else {
                let reason: Rejection = number >= Self.maximumLines ? .lines : (label.count > Self.maximumLength || line.written.count > Self.maximumLength ? .length : .empty)
                reject(label, reason)
                continue
            }
            if let heard = line.heard {
                heardPairs.append(Pair(heard: heard, written: line.written))
            } else {
                terms.append(line.written)
            }
        }
        terms = terms.filter { term in
            guard Self.words(term).count > Self.maximumWords else { return true }
            reject(term, .words)
            return false
        }
        var rows: [Row] = []
        var seen = Set<String>()
        for pair in heardPairs {
            let row = Row(pair)
            let long = row.heard.count > Self.maximumWords || row.written.count > Self.maximumWords
            if long || !seen.insert(row.heardKey).inserted {
                reject(pair.heard, long ? .words : .duplicate)
                continue
            }
            rows.append(row)
        }

        var byWritten: [String: [Int]] = [:]
        for (index, row) in rows.enumerated() {
            byWritten[row.writtenKey, default: []].append(index)
        }
        rows = rows.enumerated().filter { index, row in
            let chained = (byWritten[row.heardKey] ?? []).contains { $0 != index && rows[$0].writtenKey != row.writtenKey }
            if chained { reject(row.pair.heard, .chain) }
            return !chained
        }.map(\.element)

        var written = TokenIndex()
        for (index, row) in rows.enumerated() where row.writtenKey != row.heardKey {
            written.add(row.written, owner: index)
        }
        rows = rows.enumerated().filter { index, row in
            let nested = written.matches(row.heard + row.written) { candidate in
                let other = candidate.words
                if candidate.owner != index, other.count >= row.heard.count, Self.contains(other, row.heard) {
                    return true
                }
                if Self.edge(row.heard, other, top: candidate.owner == index ? row.heard.count - 1 : row.heard.count) {
                    return true
                }
                if candidate.owner != index, row.written.count > row.heard.count, Self.contains(row.written, row.heard) {
                    return Self.edge(row.written, other, top: min(row.written.count, other.count))
                }
                return false
            }
            if nested { reject(row.pair.heard, .nested) }
            return !nested
        }.map(\.element)

        var accepted = TokenIndex()
        var kept: [Row] = []
        for row in rows {
            let overlaps = Self.selfOverlap(row.heard) || accepted.matches(row.heard) { Self.edge(row.heard, $0.words, top: min(row.heard.count, $0.words.count) - 1) }
            if overlaps {
                reject(row.pair.heard, .overlap)
            } else {
                accepted.add(row.heard, owner: kept.count)
                kept.append(row)
            }
        }
        rows = kept

        terms = terms.filter { term in
            let words = Self.words(term)
            let blocked = accepted.blocks(words)
            if blocked { reject(term, .overlap) }
            return !blocked
        }

        var alternatives = TokenIndex()
        var spellings: [String: Set<String>] = [:]
        kept = []
        for row in rows {
            let mine = row.alternatives
            var blocked = mine.contains(where: Self.selfOverlap)
            blocked = blocked || (spellings[row.writtenKey] ?? []).contains { $0 != row.pair.written }
            blocked = blocked || mine.contains { words in
                alternatives.matches(words) { Self.edge(words, $0.words, top: min(words.count, $0.words.count) - 1) }
            }
            if blocked {
                reject(row.pair.heard, .conflict)
                continue
            }
            for words in mine {
                alternatives.add(words, owner: kept.count)
            }
            spellings[row.writtenKey, default: []].insert(row.pair.written)
            kept.append(row)
        }
        terms = terms.filter { term in
            let words = Self.words(term)
            let blocked = alternatives.blocks(words)
            if blocked { reject(term, .conflict) }
            return !blocked
        }

        let rules = HintRules(availableLines: maximumLines - lines.count, heards: accepted, alternatives: alternatives)
        return (terms, kept, rejected, reasons, rules)
    }

    static func hintRules(in entries: [DictationTerm]) -> HintRules {
        validate(entries).hintRules
    }

    static func rejectedLines(in entries: [DictationTerm]) -> [String] {
        validate(entries).rejected
    }

    public init(entries: [DictationTerm]) {
        let (terms, kept, rejected, reasons, _) = Self.validate(entries)
        self.terms = terms
        self.pairs = kept.map(\.pair)
        self.rejected = rejected
        self.rejectedReasons = reasons
        var hinted = Set<String>()
        hints = Array((terms + kept.map(\.pair.written)).filter { hinted.insert(Self.key($0)).inserted }.prefix(Self.maximumHints))
        var table: [String: String?] = [:]
        for term in terms {
            table[Self.key(term)] = .some(nil)
        }
        for row in kept {
            table[row.writtenKey] = .some(row.pair.written)
        }
        for row in kept {
            table[row.heardKey] = .some(row.pair.written)
        }
        self.table = table
        let phrases = table.keys.map { $0.split(separator: " ").map(String.init) }.filter { $0.count > 1 }
        phrasesByFirstWord = Dictionary(grouping: phrases) { Self.strip($0[0]) }
        regex = kept.isEmpty ? nil : Self.wholeWords(Set(table.keys))
    }

    static func wholeWords(_ phrases: Set<String>) -> NSRegularExpression? {
        let keys = phrases.filter { !$0.isEmpty }
        guard !keys.isEmpty else { return nil }
        let body = keys
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
            .map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: "\\h+") }
            .joined(separator: "|")
        let letter = "\\p{L}\\p{N}\\p{M}\\u200C\\u200D"
        let before = "(?<![\(letter)_@])(?<![\(letter)][.,\\-/:'’])"
        let after = "(?![\(letter)_@])(?![.,\\-/:'’][\(letter)])"
        return try? NSRegularExpression(pattern: before + "(?:" + body + ")" + after, options: [.caseInsensitive])
    }

    public func apply(_ text: String) -> String {
        guard let regex else { return text }
        let source = text as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let found = source.substring(with: match.range)
            guard let entry = table[Self.key(found)], var replacement = entry else {
                continue
            }
            if let first = found.first, first.isUppercase, replacement == replacement.lowercased(), let letter = replacement.first, letter.isLetter,
               Self.sentenceStart.firstMatch(in: text, range: NSRange(location: 0, length: match.range.location)) != nil {
                replacement = letter.uppercased() + replacement.dropFirst()
            }
            result += source.substring(with: NSRange(location: last, length: match.range.location - last))
            result += replacement
            last = match.range.location + match.range.length
        }
        return last == 0 ? text : result + source.substring(from: last)
    }

    static func key(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func words(_ text: String) -> [String] {
        key(text).split(separator: " ").map(String.init)
    }

    private static func matches(_ words: [String], at start: Int, prefixOf other: [String], length: Int) -> Bool {
        for index in 0 ..< length where words[start + index] != other[index] {
            return false
        }
        return true
    }

    private static func contains(_ big: [String], _ small: [String]) -> Bool {
        guard !small.isEmpty, small.count <= big.count else { return false }
        return (0 ... big.count - small.count).contains { matches(big, at: $0, prefixOf: small, length: small.count) }
    }

    private static func edge(_ first: [String], _ second: [String], top: Int) -> Bool {
        let limit = min(top, first.count, second.count)
        guard limit >= 1 else { return false }
        return (1 ... limit).contains { length in
            matches(first, at: first.count - length, prefixOf: second, length: length)
                || matches(second, at: second.count - length, prefixOf: first, length: length)
        }
    }

    private static func selfOverlap(_ words: [String]) -> Bool {
        words.count > 1 && edge(words, words, top: words.count - 1)
    }

    private static func overlaps(_ term: [String], _ heard: [String]) -> Bool {
        edge(term, heard, top: min(term.count, heard.count) - 1) || (term != heard && heard.count < term.count && contains(term, heard))
    }

    public func holdBack(_ stable: String) -> String {
        guard !phrasesByFirstWord.isEmpty else { return stable }
        var remaining = stable[...]
        var reversedWords: [String] = []
        while reversedWords.count < Self.maximumWords - 1 {
            while remaining.last?.isWhitespace == true { remaining.removeLast() }
            guard !remaining.isEmpty else { break }
            let start = remaining.lastIndex(where: \.isWhitespace).map { remaining.index(after: $0) } ?? remaining.startIndex
            reversedWords.append(String(remaining[start...]).lowercased())
            remaining = remaining[..<start]
        }
        for count in stride(from: reversedWords.count, through: 1, by: -1) {
            let tail = Array(reversedWords.prefix(count).reversed())
            if let candidates = phrasesByFirstWord[Self.strip(tail[0])],
               candidates.contains(where: { $0.count > count && Self.holdsAfterMatchingFirstWord(tail, $0) }) {
                return stable.split(whereSeparator: \.isWhitespace).dropLast(count).map(String.init).joined(separator: " ")
            }
        }
        return stable
    }

    private static func holdsAfterMatchingFirstWord(_ tail: [String], _ phrase: [String]) -> Bool {
        tail.indices.allSatisfy { index in
            let heard = tail[index]
            let word = phrase[index]
            if index > 0, strip(heard) != strip(word) { return false }
            return index == tail.count - 1 || heard == word || !(heard.last.map { ".,!?;:".contains($0) } ?? false)
        }
    }

    private static func strip(_ word: String) -> String {
        word.trimmingCharacters(in: .punctuationCharacters)
    }

    public static func parse(_ text: String, now: Date) -> (entries: [DictationTerm], rejected: [String]) {
        let result = parseDetailed(text, now: now)
        return (result.entries, result.rejected.map(\.line))
    }

    public static func parseDetailed(_ text: String, now: Date) -> (entries: [DictationTerm], rejected: [(line: String, reason: Rejection)]) {
        var entries: [DictationTerm] = []
        var rejected: [(line: String, reason: Rejection)] = []
        let blanks = CharacterSet.whitespaces
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: blanks)
            guard !line.isEmpty else { continue }
            guard let arrow = firstArrow(in: line) else {
                entries.append(DictationTerm(written: line, heard: [], source: DictationTerm.manual, added: now))
                continue
            }
            let heard = line[..<arrow.lowerBound].trimmingCharacters(in: blanks)
            let written = line[arrow.upperBound...].trimmingCharacters(in: blanks)
            guard !heard.isEmpty, !written.isEmpty, firstArrow(in: line[arrow.upperBound...]) == nil else {
                rejected.append((line, heard.isEmpty || written.isEmpty ? .empty : .arrows))
                continue
            }
            entries.append(DictationTerm(written: written, heard: [heard], source: DictationTerm.manual, added: now))
        }
        return (entries, rejected)
    }

    public static func render(_ entries: [DictationTerm]) -> String {
        entries.flatMap { entry -> [String] in
            let variants = entry.heard.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            return variants.isEmpty ? [entry.written] : variants.map { "\($0) → \(entry.written)" }
        }.joined(separator: "\n")
    }

    public static func merged(_ field: [DictationTerm], into existing: [DictationTerm]) -> [DictationTerm] {
        var known: [String: DictationTerm] = [:]
        for entry in existing {
            let variants = entry.heard.isEmpty ? [""] : entry.heard
            for heard in variants {
                let key = mergeKey(heard: heard, written: entry.written)
                if known[key] == nil { known[key] = entry }
            }
        }
        return field.map { entry -> DictationTerm in
            let heard = entry.heard.first ?? ""
            guard let old = known[mergeKey(heard: heard, written: entry.written)] else { return entry }
            var copy = old
            copy.written = entry.written
            copy.heard = entry.heard
            return copy
        }
    }

    private static func mergeKey(heard: String, written: String) -> String {
        heard.trimmingCharacters(in: .whitespaces) + "\u{0}" + written.trimmingCharacters(in: .whitespaces)
    }

    private static func firstArrow<S: StringProtocol>(in text: S) -> Range<S.Index>? {
        [text.range(of: "→"), text.range(of: "->")].compactMap { $0 }.min { $0.lowerBound < $1.lowerBound }
    }
}
