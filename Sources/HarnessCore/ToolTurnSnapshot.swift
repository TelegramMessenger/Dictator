import Foundation

struct ToolTurnSnapshot {
    let user: String
    let messages: [[String: Any]]
    let outputs: [String: String]
    let tools: [[String: Any]]

    init?(_ body: Data) {
        guard let chat = (try? JSONSerialization.jsonObject(with: body)) as? NSDictionary,
              let messages = chat["messages"] as? [NSDictionary],
              let index = messages.lastIndex(where: { $0["role"] as? String == "user" }),
              let replies = Array(messages[(index + 1)...]) as? [[String: Any]] else {
            return nil
        }
        user = ToolIO.text(messages[index]["content"])
        self.messages = replies
        tools = chat["tools"] as? [[String: Any]] ?? []

        var outputs: [String: String] = [:]
        for message in self.messages where message["role"] as? String == "tool" {
            if let id = message["tool_call_id"] as? String {
                outputs[id] = ToolIO.text(message["content"])
            }
        }
        self.outputs = outputs
    }
}
