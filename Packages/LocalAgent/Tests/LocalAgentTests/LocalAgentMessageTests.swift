import XCTest
@testable import LocalAgent

final class LocalAgentMessageTests: XCTestCase {
    func testBatchJSONPreservesDatesOrderAndOptionalFields() throws {
        let messages = [
            LocalAgentMessage(id: 3, date: .max, from: "me", outgoing: true, text: "last",
                              details: LocalAgentMessageDetails(replyTo: 2, views: 4, hasMedia: true)),
            LocalAgentMessage(id: 2, date: 0, from: "member", outgoing: false, text: "middle"),
            LocalAgentMessage(id: 1, date: .min, from: "me", outgoing: true, text: "first")
        ]
        XCTAssertTrue(LocalAgentMessage.jsonArray([]).isEmpty)
        let batch = LocalAgentMessage.jsonArray(messages)
        XCTAssertEqual(batch.compactMap { $0["date"] as? String }, [
            "2038-01-19T03:14:07Z", "1970-01-01T00:00:00Z", "1901-12-13T20:45:52Z"
        ])
        XCTAssertEqual(batch.first?["reply_to"] as? Int, 2)
        XCTAssertEqual(batch.first?["views"] as? Int, 4)
        XCTAssertEqual(batch.first?["has_media"] as? Bool, true)
        let middle = try XCTUnwrap(batch.dropFirst().first)
        XCTAssertNil(middle["reply_to"])
        XCTAssertNil(middle["views"])
        XCTAssertNil(middle["has_media"])
        let chat = LocalAgentChat(id: "1", title: "Test", kind: .group, username: nil, unread: nil)
        let expected = try JSONSerialization.data(withJSONObject: ["chat": chat.json, "messages": messages.map { $0.json }],
                                                  options: LocalAgentCompatibility.jsonWritingOptions.union(.prettyPrinted))
        XCTAssertEqual(try LocalAgentActionDispatcher.export(messages, chat: chat, format: "json"), expected)
    }

    func testReadCommentsReturnsTheSameRowsAsIndividualMessages() throws {
        let environment = EngineEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let page = try environment.comments(on: 12, in: environment.channel, limit: 30, before: nil).get()
        let result = try dispatcher.perform(action: "read_comments", params: ["chat": environment.channel.id, "message_id": 12]).get()
        let object = try XCTUnwrap(result as? [String: Any])
        let rows = try XCTUnwrap(object["comments"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        let expected = try JSONSerialization.data(withJSONObject: page.messages.map { $0.json }, options: .sortedKeys)
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: rows, options: .sortedKeys), expected)
    }
}
