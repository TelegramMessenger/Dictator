import XCTest
@testable import HarnessCore

final class QuickAskTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var harness: Harness!
    private var proxy: ProxyServer!

    override func setUpWithError() throws {
        harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: UUID().uuidString))
        proxy = ProxyServer(config: .default, llmKey: "test-key", agentAPIKey: "test-agent-key", journal: harness.journal, usageURL: nil)
        harness.currentProxy = proxy
        harness.lockdownValue = false
        StubProtocol.bodies = []
        StubProtocol.requests = []
        StubProtocol.respond = { _ in
            let stream = """
            data: {"choices":[{"delta":{"content":"Привет"}}]}

            data: {"choices":[{"delta":{"content":" мир!"}}]}

            data: [DONE]


            """
            return (200, ["Content-Type": "text/event-stream"], Data(stream.utf8))
        }
        UpstreamFetcher.protocolClasses = [StubProtocol.self]
    }

    override func tearDownWithError() throws {
        UpstreamFetcher.protocolClasses = nil
        StubProtocol.requests = []
        StubProtocol.bodies = []
        StubProtocol.respond = { _ in (200, [:], Data()) }
        harness = nil
        proxy = nil
        try? FileManager.default.removeItem(at: root)
    }

    func testQuestionStreamsTextWithoutToolsOrLearning() throws {
        let text = String(repeating: "Проверка длинного вопроса. ", count: 600) + "Последняя строка?"
        var chunks: [String] = []
        proxy.onCompletionRequest = { _ in XCTFail("Voice questions are private") }
        let answer = try harness.quickAsk(text, onDelta: { chunks.append($0) }).get()
        XCTAssertEqual(answer, "Привет мир!")
        XCTAssertEqual(chunks, ["Привет", " мир!"])
        let body = try XCTUnwrap(StubProtocol.bodies.first)
        let chat = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(chat["stream"] as? Bool, true)
        XCTAssertEqual(chat["model"] as? String, HarnessConfig.default.model)
        XCTAssertNil(chat["tools"])
        let messages = try XCTUnwrap(chat["messages"] as? [[String: String]])
        XCTAssertEqual(messages.compactMap { $0["role"] }, ["system", "user"])
        XCTAssertEqual(messages.last?["content"], text)
    }

    func testOnlyExplicitFollowUpCarriesThePreviousTurn() throws {
        let last = QuickAskTurn(question: "First question?", answer: "First answer.")
        _ = try harness.quickAsk("Shorter?", previous: last, onDelta: { _ in }).get()
        _ = try harness.quickAsk("Fresh question?", onDelta: { _ in }).get()
        let chats = try StubProtocol.bodies.map { try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? [String: Any]) }
        XCTAssertEqual(chats.count, 2)
        let messages = try XCTUnwrap(chats.first?["messages"] as? [[String: String]])
        XCTAssertEqual(messages.compactMap { $0["role"] }, ["system", "user", "assistant", "user"])
        XCTAssertEqual(messages.dropFirst().compactMap { $0["content"] }, [last.question, last.answer, "Shorter?"])
        let fresh = try XCTUnwrap(chats.last?["messages"] as? [[String: String]])
        XCTAssertEqual(fresh.dropFirst().compactMap { $0["content"] }, ["Fresh question?"])
    }

    func testRefusesUnavailableOrInvalidQuestionsBeforeSending() {
        let unexpected: (String) -> Void = { _ in XCTFail("Unexpected reply") }
        XCTAssertThrowsError(try harness.quickAsk(" \n", onDelta: unexpected).get())
        XCTAssertThrowsError(try harness.quickAsk(String(repeating: "a", count: 131073), onDelta: unexpected).get())
        XCTAssertThrowsError(try harness.quickAsk("Cancelled", onDelta: unexpected, isCancelled: { true }).get())
        harness.lockdownValue = true
        XCTAssertThrowsError(try harness.quickAsk("Locked", onDelta: unexpected).get())
        harness.currentProxy = nil
        harness.lockdownValue = false
        XCTAssertThrowsError(try harness.quickAsk("Stopped", onDelta: unexpected).get())
        XCTAssertTrue(StubProtocol.requests.isEmpty)
    }

    func testCancellationDropsTheRemainingDeltasAndFinalResult() {
        let lock = NSLock()
        var chunks: [String] = []
        let answer = harness.quickAsk("Question?", onDelta: { delta in
            lock.withLock { chunks.append(delta) }
        }, isCancelled: { lock.withLock { !chunks.isEmpty } })
        XCTAssertThrowsError(try answer.get())
        XCTAssertEqual(chunks, ["Привет"])
    }

    func testCancelWhileWaitingForTheFirstByte() {
        let lock = NSLock()
        var cancelled = false
        let release = DispatchSemaphore(value: 0)
        let released = expectation(description: "provider released")
        StubProtocol.respond = { _ in
            lock.withLock { cancelled = true }
            let wait = release.wait(timeout: .now() + 4)
            XCTAssertEqual(wait, .success)
            released.fulfill()
            return (200, [:], Data())
        }
        let answer = harness.quickAsk("Question?", onDelta: { _ in XCTFail("Unexpected reply") }, isCancelled: { lock.withLock { cancelled } })
        release.signal()
        wait(for: [released], timeout: 2)
        XCTAssertThrowsError(try answer.get())
    }

    func testProviderErrorsCannotEchoDictationIntoJournalOrFailure() throws {
        let marker = "private-" + UUID().uuidString
        StubProtocol.respond = { _ in
            (400, ["Content-Type": "application/json"], Data("{\"error\":{\"message\":\"\(marker)\"}}".utf8))
        }
        let answer = harness.quickAsk(marker, onDelta: { _ in XCTFail("Unexpected reply") })
        guard case let .failure(error) = answer else { return XCTFail("Expected error") }
        XCTAssertFalse(error.message.contains(marker))
        harness.journal.flush()
        let log = try String(contentsOf: harness.paths.journal, encoding: .utf8)
        XCTAssertFalse(log.contains(marker))
    }

    func testExistingCompletionStillPublishesItsRequest() throws {
        let hook = expectation(description: "standard completion hook")
        proxy.onCompletionRequest = { _ in hook.fulfill() }
        XCTAssertEqual(try proxy.quickCompletion(system: "s", user: "u", onDelta: { _ in }).get(), "Привет мир!")
        wait(for: [hook], timeout: 1)
    }
}
