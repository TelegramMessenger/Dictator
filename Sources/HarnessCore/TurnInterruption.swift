import Foundation

/// The failed turn is terminal. A continuation uses only the existing Hermes
/// session and a new instruction. The original request is never queued again.
struct TurnInterruption: LocalizedError, CustomStringConvertible {
    let details: String
    let completed: Int
    let canContinue: Bool

    var summary: String {
        if canContinue {
            return CoreL10n.tr("turn.continue", CoreL10n.argument(completed))
        }
        return CoreL10n.tr("turn.retry")
    }

    var errorDescription: String? { summary }
    var description: String { "model response interrupted (completed tools: \(completed), continuation: \(canContinue))" }

    var line: [String: Any] {
        let card: [String: Any] = ["details": String(details.prefix(4096)), "completed": completed,
                                   "action": canContinue ? "continue" : "retry"]
        return ["error": summary, "failure": card]
    }

    static let noticePrefix = "custom returned a server error on all "
    private static let decoration = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "⚠️❌*\u{200B}"))

    static func noticeCandidate(_ text: String) -> String {
        String(text.prefix(160)).trimmingCharacters(in: decoration).replacingOccurrences(of: "**", with: "").lowercased()
    }

    static func isNotice(_ text: String) -> Bool {
        noticeCandidate(text).hasPrefix(noticePrefix)
    }

    static func isProviderFailure(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("returned a server error on all ") ||
            lower.contains("the chatgpt connection broke") || lower.contains("socket is not connected")
    }
}

struct TurnCheckpoint {
    var session: String
    private(set) var calls: [String: String] = [:]
    private(set) var completed = Set<String>()

    init(session: String) { self.session = session }

    mutating func note(_ progress: [String: Any]) {
        guard progress["type"] as? String == "tool", let id = progress["id"] as? String else { return }
        calls[id] = progress["tool"] as? String ?? calls[id] ?? "tool"
        if progress["status"] as? String == "completed" { completed.insert(id) }
    }

    static let marker = "[The user explicitly chose to continue the interrupted turn in this session."

    var instruction: String {
        let names = Set(calls.values).sorted().map { String($0.prefix(80).filter { $0.isLetter || $0.isNumber || "._-".contains($0) }) }.joined(separator: ", ")
        return "\(Self.marker) Review its tool results first. \(completed.count) of \(calls.count) calls reported completion (tools: \(names)). Continue only the remaining work. Never repeat completed writes or sends. If any result is missing or uncertain, verify with a read-only check or ask the user before proceeding.]"
    }
}

/// Match completed calls by content. A new generation can give the same
/// operation a different call ID or serialize its arguments in a different order.
struct CompletedCall: Hashable {
    let name: String
    let arguments: String

    init(name: String, arguments: String) {
        self.name = name
        if let object = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)),
           let canonical = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            self.arguments = String(decoding: canonical, as: UTF8.self)
        } else {
            self.arguments = arguments
        }
    }

    static func beforeContinuation(_ request: [String: Any]) -> Set<CompletedCall> {
        guard let input = request["input"] as? [[String: Any]],
              let last = input.lastIndex(where: { $0["role"] as? String == "user" }),
              ResponsesBridge.plainText(input[last]["content"]).contains(TurnCheckpoint.marker) else { return [] }
        var results = Set<String>()
        var calls = Set<CompletedCall>()
        for item in input.reversed() {
            if item["role"] as? String == "user", !ResponsesBridge.plainText(item["content"]).contains(TurnCheckpoint.marker) {
                break
            }
            guard let id = item["call_id"] as? String else { continue }
            if item["type"] as? String == "function_call_output" {
                results.insert(id)
            } else if results.contains(id), let name = item["name"] as? String, let arguments = item["arguments"] as? String,
                      !InjectionGuard.readOnlyBuiltins.contains(name) {
                calls.insert(CompletedCall(name: name, arguments: arguments))
            }
        }
        return calls
    }
}
