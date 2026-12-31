import Foundation

public struct DesignFailure: Error, Equatable {
    public enum Kind: Equatable {
        case resolve
        case locked
        case read
        case model
        case timeout
        case answer
        case apply
        case compile
        case telegram
        case refused
    }

    public let kind: Kind
    public let message: String

    public init(_ kind: Kind, _ message: String) {
        self.kind = kind
        self.message = message
    }
}

public struct DesignSource {
    public struct Block: Equatable {
        public let open: Int
        public let close: Int
        public let depth: Int
        public let kind: Int
    }

    public let lines: [String]
    public let unit: Int?

    public init(_ text: String) {
        lines = text.components(separatedBy: "\n")
        unit = DesignSource.indentUnit(lines)
    }

    static func indentUnit(_ lines: [String]) -> Int? {
        var counts: [Int] = []
        for line in lines {
            if line.hasPrefix("\t") {
                return nil
            }
            let spaces = line.prefix { $0 == " " }.count
            if spaces > 0, spaces < line.count {
                counts.append(spaces)
            }
        }
        guard !counts.isEmpty else {
            return nil
        }
        for unit in [4, 2] where counts.filter({ $0 % unit == 0 }).count * 10 >= counts.count * 9 {
            return unit
        }
        return nil
    }

    static func indent(_ line: Substring) -> Int {
        return line.prefix { $0 == " " }.count
    }

    public func shown(_ index: Int) -> String {
        let line = lines[index]
        guard let unit else {
            return line
        }
        let spaces = line.prefix { $0 == " " }.count
        return String(repeating: "\t", count: spaces / unit) + String(repeating: " ", count: spaces % unit) + line.dropFirst(spaces)
    }

    public func restore(_ text: String) -> String {
        guard let unit, text.contains("\t") else {
            return text
        }
        return text.components(separatedBy: "\n").map { line in
            let tabs = line.prefix { $0 == "\t" }.count
            return tabs == 0 ? line : String(repeating: " ", count: tabs * unit) + line.dropFirst(tabs)
        }.joined(separator: "\n")
    }

    static let openers: [Character: Character] = ["{": "}", "[": "]", "(": ")"]

    public func blocks() -> [Block] {
        var found: [(open: Int, close: Int, indent: Int)] = []
        var pending: [(open: Int, indent: Int, closer: Character)] = []
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let last = trimmed.last else {
                continue
            }
            let closer = DesignSource.openers[last]
            guard closer != nil || !pending.isEmpty else {
                continue
            }
            let indent = DesignSource.indent(Substring(line))
            while let block = pending.last, block.indent >= indent {
                if block.indent == indent {
                    if trimmed.hasPrefix("//") {
                        break
                    }
                    if trimmed.first == block.closer, index - block.open > 3 {
                        found.append((block.open, index, indent))
                    }
                }
                pending.removeLast()
            }
            if let closer {
                pending.append((index, indent, closer))
            }
        }
        found.sort { $0.open < $1.open }
        return found.map { block in
            let depth = found.filter { $0.open < block.open && $0.close > block.close }.count
            var kind = 3
            if block.indent == 0 {
                let word = lines[block.open].split(separator: " ").first.map(String.init) ?? ""
                switch word {
                case "on": kind = 0
                case "state", "let", "var": kind = 1
                case "func": kind = 2
                default: kind = 3
                }
            }
            return Block(open: block.open, close: block.close, depth: depth, kind: kind)
        }
    }

    static func marker(_ range: ClosedRange<Int>) -> String {
        return "…|\(range.lowerBound + 1)-\(range.upperBound + 1) hidden"
    }

    public func render(budget: Int, keep: [ClosedRange<Int>] = []) -> (text: String, hidden: [ClosedRange<Int>]) {
        let sizes = lines.indices.map { "\($0 + 1)|".utf8.count + shown($0).utf8.count + 1 }
        var forced = [Bool](repeating: false, count: lines.count)
        for range in keep {
            let lower = max(0, range.lowerBound - 1)
            let upper = min(lines.count - 1, range.upperBound - 1)
            if lower <= upper {
                for index in lower ... upper {
                    forced[index] = true
                }
            }
        }
        var hidden = [Bool](repeating: false, count: lines.count)
        func markerSize(_ range: ClosedRange<Int>) -> Int {
            return DesignSource.marker(range).utf8.count + 1
        }
        func size(in range: Range<Int>) -> Int {
            var total = 0
            var index = range.lowerBound
            while index < range.upperBound {
                if hidden[index] {
                    var end = index
                    while end + 1 < range.upperBound, hidden[end + 1] {
                        end += 1
                    }
                    total += markerSize(index ... end)
                    index = end + 1
                } else {
                    total += sizes[index]
                    index += 1
                }
            }
            return total
        }
        var current = sizes.reduce(0, +) - 1 // No newline after the last line.
        if current > budget {
            let candidates = blocks().filter { block in
                !(block.open + 1 ..< block.close).contains { forced[$0] }
            }.sorted { left, right in
                if left.kind != right.kind {
                    return left.kind < right.kind
                }
                let leftTop = left.depth == 0 ? 1 : 0
                let rightTop = right.depth == 0 ? 1 : 0
                if leftTop != rightTop {
                    return leftTop < rightTop
                }
                return (left.close - left.open) > (right.close - right.open)
            }
            for block in candidates where current > budget {
                let inner = block.open + 1 ..< block.close
                guard inner.contains(where: { !hidden[$0] }) else {
                    continue
                }
                var start = inner.lowerBound
                var end = inner.upperBound
                while start > 0, hidden[start - 1] {
                    start -= 1
                }
                while end < lines.count, hidden[end] {
                    end += 1
                }
                let saved = size(in: start ..< end) - markerSize(start ... (end - 1))
                guard saved > 0 else { continue }
                for index in inner {
                    hidden[index] = true
                }
                current -= saved
            }
        }
        // Trim a suffix at a time, stopping at kept lines. Count existing
        // markers as part of the suffix and only fold it if that saves bytes.
        var end = lines.count
        while current > budget, end > 0 {
            if forced[end - 1] {
                end -= 1
                continue
            }
            var start = end
            var removed = 0
            var saved = 0
            repeat {
                start -= 1
                if hidden[start] {
                    let last = start
                    while start > 0, hidden[start - 1] { start -= 1 }
                    removed += markerSize(start ... last)
                } else {
                    removed += sizes[start]
                }
                saved = removed - markerSize(start ... (end - 1))
            } while start > 0 && !forced[start - 1] && current - saved > budget
            if saved > 0 {
                for index in start ..< end {
                    hidden[index] = true
                }
                current -= saved
            }
            end = start
        }
        var output: [String] = []
        var runs: [ClosedRange<Int>] = []
        var index = 0
        while index < lines.count {
            if hidden[index] {
                var end = index
                while end + 1 < lines.count, hidden[end + 1] {
                    end += 1
                }
                output.append(DesignSource.marker(index ... end))
                runs.append((index + 1) ... (end + 1))
                index = end + 1
            } else {
                output.append("\(index + 1)|" + shown(index))
                index += 1
            }
        }
        return (output.joined(separator: "\n"), runs)
    }

    public func numbered(_ range: ClosedRange<Int>) -> String {
        let lower = max(1, range.lowerBound)
        let upper = min(lines.count, range.upperBound)
        guard lower <= upper else {
            return ""
        }
        return (lower ... upper).map { "\($0)|" + shown($0 - 1) }.joined(separator: "\n")
    }
}
