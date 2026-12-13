import HarnessCore

final class MemoryPageState {
    var learned = false
    var question = ""
    var showAll = false
    var kind = MemoryItem.Kind.fact
}

enum MemorySettingsPage {
    static func groups(_ memories: [MemoryItem], limit: Int?) -> [(kind: MemoryItem.Kind, total: Int, items: [MemoryItem])] {
        var left = limit ?? memories.count
        var result: [(kind: MemoryItem.Kind, total: Int, items: [MemoryItem])] = []
        for kind in MemoryItem.Kind.allCases {
            guard left > 0 else { break }
            var total = 0
            var items: [MemoryItem] = []
            for item in memories where item.kind == kind {
                total += 1
                if items.count < left {
                    items.append(item)
                }
            }
            guard !items.isEmpty else { continue }
            left -= items.count
            result.append((kind, total, items))
        }
        return result
    }
}
