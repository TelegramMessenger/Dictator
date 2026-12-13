import Foundation
import LoomWidgetKit

public struct TableCard {
    public static let maxRows = 300
    public static let maxColumns = 6
    public static let maxCell = 160
    public static let folded = 12

    public var title: String
    public var note: String
    public var columns: [String]
    public var rows: [[String]]

    public init(title: String = "", note: String = "", columns: [String] = [], rows: [[String]] = []) {
        self.title = title
        self.note = note
        self.columns = Array(columns.prefix(TableCard.maxColumns))
        self.rows = rows
    }

    public static func cells(_ value: Any?) -> [[String]] {
        guard let list = value as? [Any] else {
            return []
        }
        return list.compactMap { row -> [String]? in
            let values: [Any]
            if let array = row as? [Any] {
                values = array
            } else if let object = row as? [String: Any] {
                if object.count > maxColumns, object.keys.allSatisfy({ $0.utf8.allSatisfy { $0 < 128 } }) {
                    var keys = object.keys.prefix(maxColumns).sorted()
                    for key in object.keys.dropFirst(maxColumns) {
                        if let last = keys.last, key < last, let index = keys.firstIndex(where: { key < $0 }) {
                            keys.removeLast()
                            keys.insert(key, at: index)
                        }
                    }
                    values = keys.compactMap { object[$0] }
                } else {
                    values = object.keys.sorted().prefix(maxColumns).compactMap { object[$0] }
                }
            } else {
                values = [row]
            }
            let cells = values.prefix(maxColumns).map(text)
            return cells.allSatisfy({ $0.isEmpty }) ? nil : cells
        }
    }

    static func text(_ value: Any) -> String {
        let raw: String
        switch value {
        case let string as String:
            raw = string
        case let number as NSNumber:
            raw = CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "Yes" : "No") : number.stringValue
        case is NSNull:
            raw = ""
        default:
            raw = "\(value)"
        }
        return raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let linkPattern = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)\s]+)\)"#)

    static func cell(_ text: String) -> String {
        let plain: String
        if text.utf8.contains(UInt8(ascii: "[")) {
            plain = linkPattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1")
        } else {
            plain = text
        }
        guard plain.utf8.count > maxCell else { return plain }
        let visible = plain.prefix(maxCell)
        return visible.endIndex == plain.endIndex ? plain : String(visible.dropLast()) + "…"
    }

    var width: Int {
        return max(columns.count, rows.map(\.count).max() ?? 0, 1)
    }

    func numeric(_ column: Int) -> Bool {
        let values = rows.lazy.compactMap { column < $0.count ? $0[column] : nil }.filter { !$0.isEmpty }
        return !values.isEmpty && values.allSatisfy { value in
            if value.utf8.contains(UInt8(ascii: ",")) || value.utf8.contains(UInt8(ascii: "%")) {
                return Double(value.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "%", with: "")) != nil
            }
            return Double(value) != nil
        }
    }

    private static func fittingRows(_ source: ArraySlice<[String]>, width: Int, budget: Int) -> [[String]] {
        var rows: [[String]] = []
        rows.reserveCapacity(source.count)
        var cellBytes = 0
        for row in source {
            let cells = (0..<width).map { $0 < row.count ? cell(row[$0]) : "" }
            cellBytes += cells.reduce(0) { $0 + $1.utf8.count }
            guard cellBytes <= budget else { break }
            rows.append(cells)
        }
        guard !rows.isEmpty else { return rows }
        if rows.count == source.count, let encoded = try? JSONSerialization.data(withJSONObject: rows), encoded.count <= budget {
            return rows
        }

        var counts = [source.count]
        while let last = counts.last, last > 0 {
            counts.append(last - max(1, last / 10))
        }
        var tooLarge = counts.lastIndex(where: { $0 > rows.count }) ?? 0
        var fits = counts.count - 1
        while fits - tooLarge > 1 {
            let middle = tooLarge + (fits - tooLarge) / 2
            let candidate = Array(rows.prefix(counts[middle]))
            if let encoded = try? JSONSerialization.data(withJSONObject: candidate), encoded.count <= budget {
                fits = middle
            } else {
                tooLarge = middle
            }
        }
        return Array(rows.prefix(counts[fits]))
    }

    public var state: [String: Any] {
        let width = self.width
        let budget = LoomWidget.maxStateBytes - 2_048 - title.utf8.count - note.utf8.count - columns.joined().utf8.count
        let shown = TableCard.fittingRows(rows.prefix(TableCard.maxRows), width: width, budget: budget)
        let header = columns.contains(where: { !$0.isEmpty }) ? (0..<width).map { $0 < columns.count ? TableCard.text(columns[$0]) : "" } : []
        return [
            "title": title.isEmpty ? "\(rows.count) items" : title,
            "note": note,
            "columns": header,
            "numeric": (0..<width).map(numeric),
            "rows": shown,
            "folded": TableCard.folded,
            "hidden": rows.count - shown.count
        ]
    }

    public static let loom = #"""
    title "Table"
    state title = ""
    state note = ""
    state columns = []
    state numeric = []
    state rows = []
    state folded = 12
    state hidden = 0
    state expanded = false

    func visible() = expanded ? rows : slice(rows, 0, folded)

    VStack(spacing: 8, alignment: .leading) {
        Text(title).font(size: 15, weight: .semibold)
        if note != "" { Text(note).font(size: 12).color(.secondary) }
        if count(columns) > 0 {
            HStack(spacing: 8) {
                for c, i in slice(columns, 0, 6) key i {
                    Text(c).font(size: 12, weight: .medium).color(.secondary).grow(1).textAlign(numeric[i] ? .trailing : .leading)
                }
            }.fillWidth()
        }
        for row, r in slice(visible(), 0, 300) key r {
            if r > 0 { Divider() }
            HStack(spacing: 8) {
                for value, i in slice(row, 0, 6) key i {
                    Text(value).font(size: 14).grow(1).textAlign(numeric[i] ? .trailing : .leading)
                }
            }.fillWidth()
        }
        if !expanded && count(rows) > folded {
            Button("Show all \(count(rows))") { withAnimation { expanded = true } }.id("all")
        }
        if hidden > 0 { Text("\(hidden) more not shown").font(size: 12).color(.secondary) }
    }.padding(12).fillWidth().background(.surface).cornerRadius(16)
    """#
}
