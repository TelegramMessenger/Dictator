import Foundation
import XCTest
@testable import HarnessCore

final class TelegramBotIsolatedReplyTests: XCTestCase {
    private func turn(dialog: String, detail: String, count: Int = 50) -> TelegramBotIsolatedReply {
        TelegramBotIsolatedReply(request: "54c0dde0566fa6a8", dialog: dialog, agent: 4, instructions: "Answer plainly.", opening: "How can I help?", messages: (1...count).map {
            .init(role: .customer, text: $0 == 1 ? detail : "Message \($0)")
        })
    }

    func testEachTurnSendsOnlyItsOwnFiftyMessagesAndUsesItsOwnProviderKey() throws {
        let first = turn(dialog: "ac58b0e1899c3221", detail: "First client's project is Redwood")
        let second = turn(dialog: "4b3f3bbeb75432a1", detail: "Second client's project is Harbor")
        let firstKey = first.isolationKey(owner: 91)
        XCTAssertNotEqual(firstKey, second.isolationKey(owner: 91))
        XCTAssertNotEqual(firstKey, first.isolationKey(owner: 92))
        for (request, own, other) in [(first, "Redwood", "Harbor"), (second, "Harbor", "Redwood"), (first, "Redwood", "Harbor")] {
            let decision = request.answer(owner: 91, agentName: "Sales assistant", agentInstructions: "Existing role") { system, text, key in
                XCTAssertTrue(system.contains("Existing role"))
                XCTAssertEqual(key, request.isolationKey(owner: 91))
                XCTAssertTrue(text.contains(own))
                XCTAssertFalse(text.contains(other))
                struct Context: Decodable {
                    let opening: String?
                    let messages: [TelegramBotIsolatedReply.Message]
                }
                let context = try? JSONDecoder().decode(Context.self, from: Data(text.utf8))
                let messages = context?.messages
                XCTAssertEqual(context?.opening, "How can I help?")
                XCTAssertEqual(messages?.count, 50)
                XCTAssertEqual(messages?.last?.text, "Message 50")
                return #"{"action":"reply","reply":"I can help with that."}"#
            }
            XCTAssertEqual(decision?.action, .reply)
        }
    }

    func testRejectsMismatchedRequestsExtraMessagesAndMalformedResults() throws {
        let first = turn(dialog: "ac58b0e1899c3221", detail: "Original context")
        let data = try JSONEncoder().encode(first)
        XCTAssertEqual(TelegramBotIsolatedReply.requestID(in: "/isolated_reply \(first.request)"), first.request)
        XCTAssertNil(TelegramBotIsolatedReply.requestID(in: "/isolated_reply ../other"))
        XCTAssertNotNil(TelegramBotIsolatedReply.decode(data, requestID: first.request))
        XCTAssertNil(TelegramBotIsolatedReply.decode(data, requestID: "0000000000000000"))
        let oversized = try JSONEncoder().encode(turn(dialog: first.dialog, detail: "Original context", count: 51))
        XCTAssertNil(TelegramBotIsolatedReply.decode(oversized, requestID: first.request))
        XCTAssertNil(first.answer(owner: 91, agentName: "Sales assistant", agentInstructions: "Existing role") { _, _, _ in
            #"{"action":"handoff","summary":"Ready for a handoff.","reply":"Conflicting reply."}"#
        })
    }
}
