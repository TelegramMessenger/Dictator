import XCTest
@testable import LocalAgent

final class LocalAgentMarkdownExportTests: XCTestCase {
    func testMarkdownIndentsContinuationLinesAndKeepsSingleLinesIntact() throws {
        let chat = LocalAgentChat(id: "1", title: "Test", kind: .group, username: nil, unread: nil)
        let messages = [
            LocalAgentMessage(id: 1, date: 0, from: "A", outgoing: false, text: "Café 東京"),
            LocalAgentMessage(id: 2, date: 0, from: "B", outgoing: true, text: "one\n\ntwo\r\nthree\n")
        ]
        let data = try LocalAgentActionDispatcher.export(messages, chat: chat, format: "markdown")
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains(": Café 東京\n**B**"))
        XCTAssertTrue(text.hasSuffix(": one\n    \n    two\r\n    three\n    \n"))
    }
}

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
}
