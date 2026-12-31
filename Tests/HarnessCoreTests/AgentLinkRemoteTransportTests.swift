import XCTest
@testable import HarnessCore

final class AgentLinkRemoteTransportTests: XCTestCase {
    private var gateway: FakeRemoteGateway!

    override func setUpWithError() throws {
        gateway = try FakeRemoteGateway()
    }

    override func tearDown() {
        gateway?.stop()
        gateway = nil
    }

    func testWaitUntilReadyProbesHealthOverTCP() throws {
        let key = Harness.randomKey()
        let gw = try XCTUnwrap(gateway)
        let link = try makeLink(key: key)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        XCTAssertTrue(link.isReady)
        XCTAssertEqual(gw.requests.map(\.path), ["/health"])
        XCTAssertEqual(gw.requests.first?.method, "GET")
        XCTAssertEqual(gw.requests.first?.header("Authorization"), "Bearer \(key)")
    }

    func testStreamedTurnSurfacesDeltasAndProgressThroughTheTCPTransport() throws {
        let gw = try XCTUnwrap(gateway)
        let link = try makeLink(key: Harness.randomKey())
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        var deltas: [String] = []
        var progress: [[String: Any]] = []
        let reply = try link.message(chat: "42", text: "hi", onDelta: { deltas.append($0) }, onProgress: { progress.append($0) })
        // HistoryMarkerStream holds trailing whitespace until the next visible text.
        XCTAssertEqual(deltas, ["echo", ":", " hi"])
        XCTAssertEqual(reply.text, "echo: hi")
        XCTAssertTrue(reply.sessionId?.hasPrefix("dictator-") == true, "Dictator names the Hermes session itself")
        XCTAssertTrue(progress.contains {
            ($0["type"] as? String) == "tool" && ($0["tool"] as? String) == "terminal" && ($0["id"] as? String) == "t1" && ($0["status"] as? String) == "running" && ($0["label"] as? String) == "listing files"
        }, "hermes.tool.progress maps into a tool event")
        XCTAssertTrue(progress.contains {
            ($0["type"] as? String) == "status" && ($0["kind"] as? String) == "working" && ($0["text"] as? String) == "thinking"
        }, "hermes.status maps into a status event")
        let chat = try XCTUnwrap(gw.requests.first { $0.path == "/v1/chat/completions" })
        XCTAssertEqual(((try? JSONSerialization.jsonObject(with: chat.body)) as? [String: Any])?["model"] as? String, "hermes-agent")
        XCTAssertTrue(chat.header("Authorization")?.hasPrefix("Bearer ") == true)
    }

    func testEveryRequestCarriesThePerBootKey() throws {
        let key = Harness.randomKey()
        let gw = try XCTUnwrap(gateway)
        let link = try makeLink(key: key)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        gw.hang = true
        let finished = expectation(description: "finished")
        DispatchQueue.global().async {
            _ = try? link.message(chat: "42", text: "a long task", onDelta: { _ in })
            finished.fulfill()
        }
        XCTAssertTrue(waitFor { link.isRunning(chat: "42") && gw.requests.contains { $0.path == "/v1/chat/completions" } })
        XCTAssertTrue(link.cancel(chat: "42"))
        XCTAssertTrue(waitFor(2) { !link.isRunning(chat: "42") })
        wait(for: [finished], timeout: 5)
        gw.hang = false
        _ = try link.message(chat: "42", text: "again", onDelta: { _ in })
        link.sweepSessions(where: { $0 == "42" })
        XCTAssertTrue(waitFor { gw.requests.contains { $0.method == "DELETE" && $0.path.hasPrefix("/api/sessions/") } })
        XCTAssertTrue(gw.requests.contains { $0.method == "POST" && $0.path.hasPrefix("/v1/runs/") && $0.path.hasSuffix("/stop") })
        XCTAssertTrue(gw.requests.count >= 5, "expected a health probe, a turn, a stop, a turn and a delete, got \(gw.requests.count)")
        XCTAssertTrue(gw.requests.allSatisfy { $0.header("Authorization") == "Bearer \(key)" }, "every request, including health probes, stops and deletes, carries the per-boot key")
    }

    func testSessionHeadersAreSentAndTheGatewayEchoIsReRegistered() throws {
        let gw = try XCTUnwrap(gateway)
        let link = try makeLink(key: Harness.randomKey())
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let first = try link.message(chat: "42", text: "hi")
        let minted = try XCTUnwrap(first.sessionId)
        XCTAssertTrue(minted.hasPrefix("dictator-"))
        var chats = gw.requests.filter { $0.path == "/v1/chat/completions" }
        XCTAssertEqual(chats.count, 1)
        XCTAssertEqual(chats[0].header("X-Hermes-Session-Key"), "telegram-chat-42")
        XCTAssertEqual(chats[0].header("X-Hermes-Session-Id"), minted, "the first turn already carries the id")
        gw.sessionEchoOverride = "hermes-canonical-session"
        let second = try link.message(chat: "42", text: "again")
        XCTAssertEqual(second.sessionId, "hermes-canonical-session", "the gateway's replacement id wins over the minted one")
        _ = try link.message(chat: "42", text: "next")
        chats = gw.requests.filter { $0.path == "/v1/chat/completions" }
        XCTAssertEqual(chats.count, 3)
        XCTAssertEqual(chats[2].header("X-Hermes-Session-Id"), "hermes-canonical-session", "the echoed id is re-registered and carried on the next turn")
        XCTAssertEqual(chats[2].header("X-Hermes-Session-Key"), "telegram-chat-42")
    }

    func testRunIdFromTheChatcmplChunkDrivesTheStopRequest() throws {
        let gw = try XCTUnwrap(gateway)
        let link = try makeLink(key: Harness.randomKey())
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        gw.hang = true
        let finished = expectation(description: "finished")
        DispatchQueue.global().async {
            _ = try? link.message(chat: "42", text: "a long task", onDelta: { _ in })
            finished.fulfill()
        }
        XCTAssertTrue(waitFor { link.isRunning(chat: "42") && gw.requests.contains { $0.path == "/v1/chat/completions" } && !gw.runIds.isEmpty })
        let run = try XCTUnwrap(gw.runIds.first, "the gateway names the run in its first chunk")
        XCTAssertTrue(link.cancel(chat: "42"))
        XCTAssertTrue(waitFor(2) { !link.isRunning(chat: "42") })
        wait(for: [finished], timeout: 5)
        XCTAssertTrue(gw.requests.contains { $0.method == "POST" && $0.path == "/v1/runs/\(run)/stop" }, "the stop names the run id taken from the chatcmpl chunk")
    }

    func testResetStartsANewSessionAndTheSweepDeletesTheOldOneOnTheGateway() throws {
        let gw = try XCTUnwrap(gateway)
        let link = try makeLink(key: Harness.randomKey())
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let reply = try link.message(chat: "42", text: "hi", onDelta: { _ in })
        let id = try XCTUnwrap(reply.sessionId)
        link.reset(chat: "42")
        XCTAssertFalse(gw.requests.contains { $0.method == "DELETE" }, "reset itself deletes nothing on the gateway")
        let fresh = try link.message(chat: "42", text: "fresh", onDelta: { _ in })
        XCTAssertNotEqual(try XCTUnwrap(fresh.sessionId), id, "reset mints a new session")
        link.sweepSessions(where: { $0 == "42" })
        XCTAssertTrue(waitFor { gw.requests.contains { $0.method == "DELETE" && $0.path == "/api/sessions/\(id)" } }, "the sweep reaches the remote gateway as a session delete")
    }

    func testAnSSEDropMidStreamSurfacesAsAFailureAndTheNextTurnReconnects() throws {
        let gw = try XCTUnwrap(gateway)
        let link = try makeLink(key: Harness.randomKey())
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        link.addNote("queued update", for: "42")
        var lost: [String] = []
        link.memoryLost = { lost.append($0) }
        gw.breaksOff = true
        XCTAssertThrowsError(try link.message(chat: "42", text: "hi", onDelta: { _ in })) { error in
            guard case AgentLinkError.transport? = error as? AgentLinkError else {
                return XCTFail("expected a transport failure, got \(error)")
            }
        }
        XCTAssertFalse(link.isRunning(chat: "42"))
        XCTAssertTrue(lost.contains("42"), "an interrupted turn forgets the context it sent so the retry is not a blind replay")
        gw.breaksOff = false
        _ = try link.message(chat: "42", text: "next", onDelta: { _ in })
        let retry = String(decoding: gw.requests.last { $0.path == "/v1/chat/completions" }?.body ?? Data(), as: UTF8.self)
        XCTAssertTrue(retry.contains("queued update"), "the note the dropped turn took is replayed with the retry")
    }

    func testHealthLossSurfacesNotReadySemantics() throws {
        let gw = try XCTUnwrap(gateway)
        let link = try makeLink(key: Harness.randomKey())
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        gw.healthStatus = 503
        XCTAssertFalse(link.probe(timeout: 2))
        XCTAssertFalse(link.isReady)
        XCTAssertThrowsError(try link.message(chat: "42", text: "hi")) { error in
            XCTAssertEqual((error as? AgentLinkError)?.description, AgentLinkError.agentNotReady.description)
        }
        gw.healthStatus = 200
        XCTAssertTrue(link.waitUntilReady(timeout: 5), "the probe interval keeps checking /health and picks recovery up")
        XCTAssertTrue(link.isReady)
    }

    func testWaitUntilReadyFailsWhileTheGatewayCannotAnswerHealth() throws {
        let gw = try XCTUnwrap(gateway)
        let link = try makeLink(key: Harness.randomKey())
        gw.healthStatus = 500
        XCTAssertFalse(link.waitUntilReady(timeout: 3))
        XCTAssertFalse(link.isReady)
        gw.healthStatus = 200
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        XCTAssertTrue(link.isReady)
    }

    func testTheStopRouteRefusesRunsItNeverNamed() throws {
        let gw = try XCTUnwrap(gateway)
        let result = try rawExchange(gw, "POST /v1/runs/chatcmpl-never/stop HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 2\r\n\r\n{}")
        XCTAssertEqual(result.status, 409)
        let error = try XCTUnwrap((try? JSONSerialization.jsonObject(with: Data(result.body.utf8))) as? [String: Any])
        XCTAssertEqual((error["error"] as? [String: Any])?["message"] as? String, "run_not_active")
    }

    func testTheStopRouteStopsARunItNamed() throws {
        let gw = try XCTUnwrap(gateway)
        let link = try makeLink(key: Harness.randomKey())
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        _ = try link.message(chat: "42", text: "hi", onDelta: { _ in })
        let run = try XCTUnwrap(gw.runIds.first)
        let result = try rawExchange(gw, "POST /v1/runs/\(run)/stop HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 2\r\n\r\n{}")
        XCTAssertEqual(result.status, 200)
    }

    private func makeLink(key: String) throws -> AgentLink {
        let gw = try XCTUnwrap(gateway)
        return AgentLink(apiKey: key, sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: gw.connect)
    }

    private func rawExchange(_ gw: FakeRemoteGateway, _ raw: String) throws -> (status: Int, body: String) {
        let fd = try gw.connect()
        defer { close(fd) }
        SocketWriter(fd: fd).write(Data(raw.utf8))
        let response = try HTTPRequestReader(source: FileDescriptorSource(fd: fd)).readResponse()
        return (response.status, String(decoding: response.body, as: UTF8.self))
    }

    private func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return condition()
    }
}
