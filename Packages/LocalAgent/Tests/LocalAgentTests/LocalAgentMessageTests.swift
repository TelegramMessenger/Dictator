import XCTest
@testable import LocalAgent

final class LocalAgentMessageTests: XCTestCase {
    func testBatchJSONUsesUTCAtCalendarBoundaries() {
        let dates: [Int32] = [-1, 0, 1_704_067_199, 1_704_067_200, 1_709_164_800]
        let messages = dates.enumerated().map { index, date in
            LocalAgentMessage(id: Int32(index), date: date, from: "", outgoing: false, text: "")
        }

        XCTAssertEqual(LocalAgentMessage.jsonArray(messages).compactMap { $0["date"] as? String }, [
            "1969-12-31T23:59:59Z",
            "1970-01-01T00:00:00Z",
            "2023-12-31T23:59:59Z",
            "2024-01-01T00:00:00Z",
            "2024-02-29T00:00:00Z"
        ])
    }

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
