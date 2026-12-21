import Foundation

public enum DictationLiveEditStep: Equatable, Sendable {
    case append(String)
    case replace(location: Int, length: Int, text: String)
}

public struct DictationLiveEdit: Equatable, Sendable {
    public private(set) var region = ""
    public private(set) var heard = ""
    public var previous: String?
    public var started = false

    public init(previous: String? = nil) {
        self.previous = previous
    }

    public func text(for hypothesis: String) -> String {
        let clean = DictationText.clean(hypothesis)
        guard !clean.isEmpty else {
            return ""
        }
        return DictationPasteRules.text(clean, continuing: previous)
    }

    public mutating func plan(_ hypothesis: String) -> [DictationLiveEditStep] {
        let target = text(for: hypothesis)
        heard = DictationText.clean(hypothesis)
        guard target != region else {
            return []
        }
        if target.hasPrefix(region) {
            let suffix = String(target.dropFirst(region.count))
            region += suffix
            return [.append(suffix)]
        }
        let change = Self.replacement(from: region, to: target)
        region.replaceSubrange(change.range, with: change.text)
        return [.replace(location: change.units.location, length: change.units.length, text: change.text)]
    }

    public static func change(from old: String, to new: String) -> (location: Int, length: Int, text: String) {
        let change = replacement(from: old, to: new)
        return (change.units.location, change.units.length, change.text)
    }

    private static func replacement(from old: String, to new: String) -> (range: Range<String.Index>, units: NSRange, text: String) {
        var oldStart = old.startIndex
        var newStart = new.startIndex
        while oldStart < old.endIndex, newStart < new.endIndex, old[oldStart] == new[newStart] {
            old.formIndex(after: &oldStart)
            new.formIndex(after: &newStart)
        }

        var oldEnd = old.endIndex
        var newEnd = new.endIndex
        while oldEnd > oldStart, newEnd > newStart {
            let oldPrevious = old.index(before: oldEnd)
            let newPrevious = new.index(before: newEnd)
            guard old[oldPrevious] == new[newPrevious] else {
                break
            }
            oldEnd = oldPrevious
            newEnd = newPrevious
        }

        let range = oldStart ..< oldEnd
        return (range, NSRange(range, in: old), String(new[newStart ..< newEnd]))
    }

    public static func applying(_ step: DictationLiveEditStep, to region: String) -> String {
        switch step {
        case let .append(text):
            return region + text
        case let .replace(location, length, text):
            let units = Array(region.utf16)
            guard location >= 0, length >= 0, location + length <= units.count else {
                return region
            }
            let head = String(decoding: units[..<location], as: UTF16.self)
            let tail = String(decoding: units[(location + length)...], as: UTF16.self)
            return head + text + tail
        }
    }
}
