import XCTest
@testable import HarnessCore

final class TelegramExportTests: XCTestCase {
    private let receipt: [String: Any] = ["file": "/Downloads/Team.json", "messages": 10, "incomplete": "older history unavailable"]

    func testReceiptAndDuplicateAcrossDirectAndBatchedActions() throws {
        let turn = TelegramExportTurn()
        let first: [String: Any] = ["chat": "-123", "format": "json"]
        let entry: [String: Any] = ["name": "mcp__telegram__export_chat", "arguments": first]
        let nested: [String: Any] = ["name": "mcp__telegram__export_chat", "ok": true, "result": receipt]
        let result = turn.call("batch", params: ["calls": [entry]]) {
            .ok(["ran": 1, "results": [nested]])
        }
        let batch = try XCTUnwrap(result.body["result"] as? [String: Any])
        let rows = try XCTUnwrap(batch["results"] as? [[String: Any]])
        let file = try XCTUnwrap(rows.first?["result"] as? [String: Any])
        XCTAssertEqual(file["incomplete"] as? String, receipt["incomplete"] as? String)
        XCTAssertEqual(file["limit"] as? Int, 500)
        XCTAssertEqual(file["file_location"] as? String, "mac")
        XCTAssertEqual(file["limit_reached"] as? Bool, false)
        let next = try XCTUnwrap(file["read_with"] as? [String: Any])
        XCTAssertEqual(next["name"] as? String, "mcp__macmcp__get_mac_file")
        XCTAssertEqual((next["arguments"] as? [String: String])?["path"], file["file"] as? String)

        let same: [String: Any] = ["chat": -123, "format": "JSON", "limit": 500]
        let duplicate = turn.call("export_chat", params: same) {
            XCTFail("export ran twice")
            return .ok(self.receipt)
        }
        XCTAssertEqual(duplicate.body["ok"] as? Bool, false)
        XCTAssertNil(duplicate.body["result"])
        let other = turn.call("export_chat", params: ["chat": "-123", "format": "markdown"]) { .ok(self.receipt) }
        XCTAssertEqual(other.body["ok"] as? Bool, true)
        let mixed: [[String: Any]] = [["name": "send_message"], entry]
        XCTAssertEqual(turn.call("batch", params: ["calls": mixed]) {
            XCTFail("part of a refused batch ran")
            return .ok("")
        }.body["ok"] as? Bool, false)
    }

    func testInFlightDuplicatesAndFailures() {
        let turn = TelegramExportTurn()
        let args = ["chat": "team"]
        let entry: [String: Any] = ["name": "export_chat", "arguments": args]
        let duplicate = turn.call("batch", params: ["calls": [entry, entry]]) {
            XCTFail("duplicated within batch")
            return .ok("")
        }
        XCTAssertEqual(duplicate.body["ok"] as? Bool, false)
        let failure = turn.call("export_chat", params: args) {
            let concurrent = turn.call("batch", params: ["calls": [entry]]) {
                XCTFail("export already in flight")
                return .ok("")
            }
            XCTAssertEqual(concurrent.body["ok"] as? Bool, false)
            return .fail("declined")
        }
        XCTAssertEqual(failure.body["error"] as? String, "declined")
        let stopped = turn.call("batch", params: ["calls": [["name": "chat_info"], entry], "stop_on_error": true]) {
            .ok(["results": [["name": "chat_info", "ok": false]]])
        }
        XCTAssertEqual(stopped.body["ok"] as? Bool, true)
        let partial = turn.call("batch", params: ["calls": [entry]]) {
            .ok(["results": [["name": "export_chat", "ok": false]]])
        }
        XCTAssertEqual(partial.body["ok"] as? Bool, true)
        XCTAssertEqual(turn.call("export_chat", params: args) { .ok(self.receipt) }.body["ok"] as? Bool, true)
    }

    func testRouterScopesReceiptsToAnActiveTurnAndStillAppliesTheGuard() throws {
        final class Telegram: ToolHandler {
            var calls = 0
            func call(_ tool: String, body: Data) -> ToolReply {
                calls += 1
                return .ok(["file": "/Downloads/Team.md", "messages": 2])
            }
        }
        let router = ToolRouter()
        let telegram = Telegram()
        router.register("telegram", telegram)
        let guardPolicy = InjectionGuard()
        router.guardian = guardPolicy
        var caller = "one"
        router.attribute = { _ in ActiveCaller(session: caller, chat: caller, exact: true) }
        router.running = { ["one", "two"] }
        let params = Data(#"{"chat":"team"}"#.utf8)
        func export() throws -> ToolReply {
            try XCTUnwrap(router.call(service: "telegram", tool: "export_chat", body: params))
        }
        router.beginTelegramTurn("one", session: "one")
        router.beginTelegramTurn("background-run", session: "two")
        XCTAssertEqual(try export().body["ok"] as? Bool, true)
        XCTAssertEqual(try export().body["ok"] as? Bool, false)
        caller = "two"
        XCTAssertEqual(try export().body["ok"] as? Bool, true)
        XCTAssertEqual(try export().body["ok"] as? Bool, false)
        XCTAssertEqual(telegram.calls, 2)
        caller = "one"
        router.endTelegramTurn(caller)
        router.beginTelegramTurn(caller, session: caller)
        XCTAssertEqual(try export().body["ok"] as? Bool, true)
        guardPolicy.restrict(caller)
        let blocked = try export()
        XCTAssertEqual(blocked.body["ok"] as? Bool, false)
        XCTAssertFalse((blocked.body["error"] as? String ?? "").contains("same chat export"))
        XCTAssertNil(blocked.body["result"])
        XCTAssertEqual(telegram.calls, 3)
    }
}
