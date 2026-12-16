import XCTest
@testable import HarnessCore

final class TurnInterruptionTests: XCTestCase {
    private let diagnostic = "custom returned a server error on all 1 attempts. /retry /model fallback --provider test"

    private func send(_ server: ClientServer, _ text: String, chat: String = "42") throws -> [[String: Any]] {
        let body = try JSONSerialization.data(withJSONObject: ["chat": chat, "stream": true, "text": text])
        let response = exchange("POST /v1/message HTTP/1.1\r\nContent-Length: \(body.count)\r\n\r\n" + String(decoding: body, as: UTF8.self), serve: server.serve)
        return try response.body.split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
    }

    func testCompletedWorkSurvivesOneFailureAndOnlyExplicitSameSessionContinuation() throws {
        let hermes = FakeHermes()
        let journal = Journal(url: nil)
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: journal, connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        var hooks = ClientHooks(link: { link })
        let pending = PendingRequests(url: nil, journal: journal)
        hooks.pending = pending
        hooks.replayPending = { _ in XCTFail("the write must not be replayed") }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: journal)
        hermes.events = { [diagnostic] _ in
            """
            event: hermes.tool.progress
            data: {"tool":"write_file","toolCallId":"t1","status":"started"}

            event: hermes.tool.progress
            data: {"tool":"write_file","toolCallId":"t1","status":"completed"}

            event: hermes.status
            data: {"kind":"error","text":"\(diagnostic)"}

            data: {"choices":[{"delta":{"content":"⚠️ custom returned a server "}}]}

            data: {"choices":[{"delta":{"content":"error on all 1 attempts. /retry /model fallback --provider test"}}]}

            data: {"error":{"message":"The ChatGPT connection broke: Socket is not connected"}}

            """ + "\n"
        }
        hermes.answer = { _, _ in "" }
        let lines = try send(server, "write this file once")
        XCTAssertTrue(pending.all.isEmpty)
        XCTAssertEqual(lines.compactMap { $0["progress"] }.count, 2)
        XCTAssertTrue(lines.compactMap { $0["delta"] }.isEmpty)
        let errors = lines.compactMap { $0["error"] as? String }
        XCTAssertEqual(errors.count, 1)
        XCTAssertTrue(errors.first?.contains("/continue") == true)
        XCTAssertFalse(errors.first?.contains("/retry") == true)
        let card = try XCTUnwrap(lines.last?["failure"] as? [String: Any])
        XCTAssertEqual(card["completed"] as? Int, 1)
        XCTAssertEqual(card["action"] as? String, "continue")
        XCTAssertTrue((card["details"] as? String)?.contains(diagnostic) == true)
        XCTAssertTrue((card["details"] as? String)?.contains("Socket is not connected") == true)
        hermes.events = nil
        hermes.answer = { _, _ in "done" }
        _ = try send(server, "/continue", chat: "7")
        XCTAssertEqual(try send(server, "/continue").last?["reply"] as? String, "done")
        _ = try send(server, "/continue")
        let requests = hermes.requests.filter { $0.path == "/v1/chat/completions" }
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.first?.header("X-Hermes-Session-Id"), requests.last?.header("X-Hermes-Session-Id"))
        let body = String(decoding: try XCTUnwrap(requests.last).body, as: UTF8.self)
        XCTAssertTrue(body.contains("write_file"))
        XCTAssertFalse(body.contains("write this file once"))
        XCTAssertFalse(body.contains("/retry"))
    }

    func testReplayedTurnLeavesDiskWhenAToolRunsAndGetsOnlyAContinuation() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let journal = Journal(url: nil)
        let pending = PendingRequests(url: url, journal: journal)
        _ = pending.add(chat: "42", key: "42", text: "write once", remember: true)
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: journal, connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        hermes.events = { _ in
            """
            event: hermes.tool.progress
            data: {"tool":"write_file","toolCallId":"t1","status":"completed"}

            event: error
            data: {"message":"Socket is not connected"}

            """ + "\n"
        }
        let delivered = expectation(description: "one interruption")
        pending.replay(link: link) { _, text in
            XCTAssertTrue(text.contains("/continue"))
            XCTAssertTrue(PendingRequests(url: url, journal: journal).all.isEmpty)
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 5)
        XCTAssertFalse(pending.hasWaiting)
        XCTAssertEqual(hermes.requests.filter { $0.path == "/v1/chat/completions" }.count, 1)
    }

    func testProviderTextAloneBecomesOneRetryCard() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), link: link, model: "m", journal: Journal(url: nil))
        hermes.answer = { [diagnostic] _, _ in diagnostic }
        let lines = try send(server, "hello")
        XCTAssertEqual(lines.count, 2)
        let card = try XCTUnwrap(lines.last?["failure"] as? [String: Any])
        XCTAssertEqual(card["action"] as? String, "retry")
        XCTAssertTrue((card["details"] as? String)?.contains(diagnostic) == true)
        XCTAssertFalse(lines.last?["error"] as? String == diagnostic)
        hermes.answer = { _, _ in "Use /model or /retry to choose." }
        XCTAssertEqual(try send(server, "explain").last?["reply"] as? String, "Use /model or /retry to choose.")
    }

    func testQuietViewKeepsWarningsAndConfirmations() throws {
        let view = ChatProgressView()
        var input = try XCTUnwrap(CommandInput("/quiet on"))
        input.chat = "42"
        _ = view.command(input)
        let routine = ["type": "tool", "status": "completed"]
        XCTAssertFalse(view.shows(routine, chat: "42"))
        XCTAssertTrue(view.shows(routine, chat: "7"))
        let warning = try XCTUnwrap(SSEReply.progress(event: "hermes.tool.progress", ["toolCallId": "t", "status": "running", "kind": "security"]))
        XCTAssertTrue(view.shows(warning, chat: "42"))
        for event in [["type": "approval.request"], ["type": "confirmation"], ["type": "status", "kind": "security"], ["type": "tool_progress", "kind": "warning"], ["type": "tool", "status": "failed"]] {
            XCTAssertTrue(view.shows(event, chat: "42"))
        }
    }

    func testContinuationBlocksTheSameWriteWithANewIDBeforeAnyArgumentsEscape() throws {
        let user = ["role": "user", "content": "write"]
        let call = ["type": "function_call", "name": "write_file", "call_id": "old", "arguments": #"{"path":"x","text":"a"}"#]
        let result = ["type": "function_call_output", "call_id": "old", "output": "done"]
        let read = ["type": "function_call", "name": "mcp_telegram_read_messages", "call_id": "look", "arguments": #"{"chat":"x"}"#]
        let seen = ["type": "function_call_output", "call_id": "look", "output": "[]"]
        let continuation = ["role": "user", "content": TurnCheckpoint.marker]
        let history = [user, read, seen, call, result, continuation]
        let previous = CompletedCall.beforeContinuation(["input": history])
        XCTAssertEqual(previous.count, 1)
        XCTAssertTrue(CompletedCall.beforeContinuation(["input": history + [user]]).isEmpty)
        for streaming in [false, true] {
            let original = ResponsesStreamTranslator(streaming: streaming, model: "m")
            original.completedCalls = previous
            for duplicate in [true, false] {
                let translator = original.fresh()
                let args = duplicate ? #"{"text": "a", "path":"x"}"# : #"{"text":"b","path":"y"}"#
                let item = ["type": "function_call", "name": "write_file", "call_id": "new", "id": "i", "arguments": args]
                for type in ["response.output_item.added", "response.output_item.done", "response.completed"] {
                    let data = try JSONSerialization.data(withJSONObject: ["type": type, "item": item])
                    XCTAssertTrue(translator.feed(Data("data: ".utf8) + data + Data("\n\n".utf8)).isEmpty)
                }
                let output = translator.finish()
                if duplicate {
                    guard case let .respond(status, body)? = output.first else { return XCTFail("write escaped") }
                    XCTAssertEqual(status, 409)
                    XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("duplicate_tool_call"))
                } else {
                    let body = output.compactMap { emission -> String? in
                        switch emission {
                        case .start: return nil
                        case let .chunk(data), let .respond(_, data): return String(decoding: data, as: UTF8.self)
                        }
                    }.joined()
                    XCTAssertTrue(body.contains("write_file"))
                }
            }
        }
    }
}
