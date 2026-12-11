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
