import Foundation

final class TelegramExportTurn {
    private struct Export: Hashable {
        let chat: String
        let limit: Int
        let format: String

        init?(_ params: [String: Any]) {
            let reference = params["chat"] as? String ?? (params["chat"] as? NSNumber)?.stringValue
            guard let chat = reference?.trimmingCharacters(in: .whitespacesAndNewlines), !chat.isEmpty else { return nil }
            self.chat = chat
            let count = (params["limit"] as? NSNumber)?.intValue ?? (params["limit"] as? String).flatMap(Int.init) ?? 500
            limit = min(5000, max(1, count))
            let format = (params["format"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            self.format = format.isEmpty ? "markdown" : format
        }

        func receipt(_ result: [String: Any]) -> [String: Any]? {
            guard let path = result["file"] as? String, !path.isEmpty else { return nil }
            var receipt = result
            receipt["file_location"] = "mac"
            receipt["format"] = format
            receipt["limit"] = limit
            receipt["read_with"] = ["name": "mcp__macmcp__get_mac_file", "arguments": ["path": path]]
            if let count = result["messages"] as? Int {
                receipt["limit_reached"] = count >= limit
            }
            return receipt
        }
    }

    private let lock = NSLock()
    private var reserved: Set<Export> = []
    private var savedReads: Set<Data> = []

    func readOnce(_ tool: String, params: [String: Any], account: String?, perform: () -> ToolReply) -> ToolReply {
        func key(_ name: String?, _ arguments: [String: Any]) -> Data? {
            guard let name, name == "read_messages" || ToolSchemas.actionPrefixes.contains(where: { name == $0 + "read_messages" }),
                  let chat = arguments["chat"].map({ String(describing: $0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }),
                  ["me", "@me", "saved messages", "избранное"].contains(chat) || chat == account else { return nil }
            var normalized = arguments
            normalized["chat"] = "me"
            normalized["limit"] = arguments["limit"] ?? 20
            for field in ["limit", "before", "topic"] {
                if let text = normalized[field] as? String, let number = Int(text) { normalized[field] = number }
            }
            return try? JSONSerialization.data(withJSONObject: normalized, options: [.sortedKeys])
        }
        let reads: [Data]
        if tool == "batch" {
            reads = (params["calls"] as? [[String: Any]] ?? []).compactMap { key($0["name"] as? String, $0["arguments"] as? [String: Any] ?? [:]) }
        } else {
            reads = key(tool, params).map { [$0] } ?? []
        }
        guard !reads.isEmpty else { return perform() }
        lock.lock()
        guard Set(reads).count == reads.count, savedReads.isDisjoint(with: reads) else {
            lock.unlock()
            return .fail("The same Saved Messages read was already requested this turn. Use its original result or confirmation.")
        }
        savedReads.formUnion(reads)
        lock.unlock()
        return perform()
    }

    func call(_ tool: String, params: [String: Any], perform: () -> ToolReply) -> ToolReply {
        var exports: [Int: Export] = [:]
        if tool == "export_chat" {
            exports[0] = Export(params)
        } else if tool == "batch", let calls = params["calls"] as? [[String: Any]] {
            for (index, call) in calls.prefix(10).enumerated() {
                guard let name = call["name"] as? String,
                      name == "export_chat" || ToolSchemas.actionPrefixes.contains(where: { name == $0 + "export_chat" }) else { continue }
                exports[index] = Export(call["arguments"] as? [String: Any] ?? [:])
            }
        }
        guard !exports.isEmpty else { return perform() }
        let requested = Set(exports.values)
        guard requested.count == exports.count else {
            return .fail("Nothing ran. Include each chat export just once in the batch.")
        }
        lock.lock()
        guard reserved.isDisjoint(with: requested) else {
            lock.unlock()
            return .fail("Nothing ran. The same chat export is pending or already finished this turn. Use its original file receipt. Run any other actions separately.")
        }
        reserved.formUnion(requested)
        lock.unlock()

        var completed: Set<Export> = []
        defer {
            lock.lock()
            reserved.subtract(requested.subtracting(completed))
            lock.unlock()
        }
        var reply = perform()
        guard reply.body["ok"] as? Bool == true, var result = reply.body["result"] as? [String: Any] else { return reply }
        if tool == "export_chat", let export = exports[0], let receipt = export.receipt(result) {
            completed.insert(export)
            reply.body["result"] = receipt
        } else if tool == "batch", var rows = result["results"] as? [[String: Any]] {
            for (index, export) in exports where rows.indices.contains(index) && rows[index]["ok"] as? Bool == true {
                if let file = rows[index]["result"] as? [String: Any], let receipt = export.receipt(file) {
                    rows[index]["result"] = receipt
                    completed.insert(export)
                }
            }
            result["results"] = rows
            reply.body["result"] = result
        }
        return reply
    }
}
