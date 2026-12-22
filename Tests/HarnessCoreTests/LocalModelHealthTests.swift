import Network
import XCTest
@testable import HarnessCore

private final class SlowModelServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "slow-model-server")
    private let lock = NSLock()
    private var silent = false
    private var received = 0
    let baseURL: String

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
        }
        self.listener = listener
        listener.newConnectionHandler = { $0.cancel() }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, let port = listener.port else {
            throw URLError(.cannotConnectToHost)
        }
        baseURL = "http://127.0.0.1:\(port.rawValue)/v1"
        listener.newConnectionHandler = { [weak self] in self?.serve($0) }
    }

    var isSilent: Bool {
        get { lock.withLock { silent } }
        set { lock.withLock { silent = newValue } }
    }

    var requestCount: Int {
        lock.withLock { received }
    }

    func stop() {
        listener.cancel()
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { connection.cancel() }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [self] _, _, _, _ in
            let silent = lock.withLock {
                received += 1
                return self.silent
            }
            guard !silent else { return }
            let body = #"{"data":[{"id":"qwen3"}]}"#
            let answer = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

private final class FailingProtocol: URLProtocol {
    static var code = URLError.Code.timedOut
    static var requests = 0

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        FailingProtocol.requests += 1
        client?.urlProtocol(self, didFailWithError: URLError(FailingProtocol.code))
    }

    override func stopLoading() {}
}

final class LocalModelHealthTests: XCTestCase {
    private let lmStudio = LLMProviders.provider(id: "lmstudio")!
    private let ollama = LLMProviders.provider(id: "ollama")!

    private func json(_ object: Any) -> Data {
        return try! JSONSerialization.data(withJSONObject: object)
    }

    func testARefusedOrSilentServerIsNotRunning() {
        let health = LocalModelHealth.classify(provider: lmStudio, baseURL: "http://127.0.0.1:1235/v1", model: "qwen3", response: nil)
        XCTAssertEqual(health.kind, .notRunning)
        XCTAssertFalse(health.reachable)
        XCTAssertEqual(health.message, "LM Studio isn't running at http://127.0.0.1:1235/v1. Start it and try again.")
    }

    func testARunningServerWithoutAModelSaysSo() {
        let empty = LocalModelHealth.classify(provider: lmStudio, baseURL: lmStudio.baseURL, model: "", response: (200, json(["object": "list", "data": []])))
        XCTAssertEqual(empty.kind, .noModel)
        XCTAssertEqual(empty.message, "LM Studio has no models loaded. Download one, then try again.")
        let refused = LocalModelHealth.classify(provider: lmStudio, baseURL: lmStudio.baseURL, model: "qwen3", response: (400, json(["error": "No models loaded. Please load a model in the developer page or use the `lms load` command."])))
        XCTAssertEqual(refused.kind, .noModel)
        let pulled = LocalModelHealth.classify(provider: ollama, baseURL: ollama.baseURL, model: "", response: (200, json(["models": []])))
        XCTAssertEqual(pulled.kind, .noModel)
        XCTAssertTrue(pulled.message?.contains("ollama pull") ?? false)
    }

    func testTheChosenModelMustBeThere() {
        let tags = json(["models": [["name": "qwen3:latest", "model": "qwen3:latest"]]])
        XCTAssertEqual(LocalModelHealth.classify(provider: ollama, baseURL: ollama.baseURL, model: "qwen3", response: (200, tags)).kind, .ok, "Ollama's /api/tags names match without the tag")
        let openAI = json(["data": [["id": "qwen/qwen3-8b"], ["id": "openai/gpt-oss-20b"]]])
        XCTAssertEqual(LocalModelHealth.classify(provider: lmStudio, baseURL: lmStudio.baseURL, model: "qwen/qwen3-8b", response: (200, openAI)).kind, .ok)
        let missing = LocalModelHealth.classify(provider: lmStudio, baseURL: lmStudio.baseURL, model: "llama-3.3-70b", response: (200, openAI))
        XCTAssertEqual(missing.kind, .modelMissing)
        XCTAssertEqual(missing.message, "LM Studio doesn't have llama-3.3-70b. Load it in LM Studio, or choose another model in Dictator → Model.")
        XCTAssertEqual(LocalModelHealth.classify(provider: lmStudio, baseURL: lmStudio.baseURL, model: "", response: (500, Data())).kind, .notRunning)
    }

    func testLMStudioIsFoundOnItsOtherPort() {
        XCTAssertEqual(LocalModelHealth.alternates(provider: lmStudio, baseURL: "http://127.0.0.1:1235/v1"), ["http://127.0.0.1:1234/v1"])
        XCTAssertEqual(LocalModelHealth.alternates(provider: lmStudio, baseURL: "http://127.0.0.1:1234/v1"), ["http://127.0.0.1:1235/v1"])
        XCTAssertEqual(LocalModelHealth.alternates(provider: lmStudio, baseURL: "http://127.0.0.1:8080/v1"), [], "a port the user picked isn't second-guessed")
        XCTAssertEqual(LocalModelHealth.alternates(provider: ollama, baseURL: ollama.baseURL), [])

        var asked: [String] = []
        let fetch: LocalModelMonitor.Fetch = { request in
            asked.append(request.url?.absoluteString ?? "")
            return request.url?.port == 1234 ? (200, self.json(["data": [["id": "qwen/qwen3-8b"]]])) : nil
        }
        let monitor = LocalModelMonitor(fetch: fetch) { (self.lmStudio, "http://127.0.0.1:1235/v1", "qwen/qwen3-8b", LLMProvider.localKey) }
        let health = monitor.check()
        XCTAssertEqual(health?.kind, .otherAddress)
        XCTAssertEqual(health?.suggestedBaseURL, "http://127.0.0.1:1234/v1")
        XCTAssertEqual(health?.message, "LM Studio is answering at http://127.0.0.1:1234/v1, not :1235.")
        XCTAssertEqual(asked, ["http://127.0.0.1:1235/v1/models", "http://127.0.0.1:1234/v1/models"])

        let nowhere = LocalModelMonitor(fetch: { _ in nil }) { (self.lmStudio, "http://127.0.0.1:1235/v1", "", LLMProvider.localKey) }
        XCTAssertEqual(nowhere.check()?.kind, .notRunning)
    }

    func testTheMonitorCachesAndSaysWhenTheModelIsBack() {
        var running = false
        var probes = 0
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let monitor = LocalModelMonitor(fetch: { _ in
            probes += 1
            return running ? (200, self.json(["data": [["id": "qwen3"]]])) : nil
        }, now: { clock }) { (self.ollama, self.ollama.baseURL, "qwen3", LLMProvider.localKey) }
        var recovered = 0
        monitor.onRecovered = { recovered += 1 }
        XCTAssertEqual(monitor.check()?.kind, .notRunning)
        XCTAssertEqual(monitor.current()?.kind, .notRunning, "a fresh result is served from the cache")
        XCTAssertEqual(probes, 1)
        running = true
        clock = clock.addingTimeInterval(LocalModelMonitor.maxAge + 1)
        XCTAssertEqual(monitor.check()?.kind, .ok)
        XCTAssertEqual(recovered, 1)
        XCTAssertEqual(monitor.check()?.kind, .ok)
        XCTAssertEqual(recovered, 1, "only the change back to running counts")
    }

    func testOnlyLocalProvidersAreWatchedAndTheStatusFieldIsSmall() {
        XCTAssertTrue(LocalModelMonitor.watches(provider: lmStudio, baseURL: lmStudio.baseURL))
        XCTAssertFalse(LocalModelMonitor.watches(provider: LLMProviders.provider(id: "openrouter"), baseURL: "https://openrouter.ai/api/v1"))
        let custom = LLMProviders.custom(CustomLLMEndpoint(id: "custom-1", name: "vLLM", baseURL: "http://192.168.1.20:8000/v1", model: "m", hasKey: false))
        XCTAssertTrue(LocalModelMonitor.watches(provider: custom, baseURL: custom.baseURL), "a model server on the local network is watched too")
        let health = LocalModelHealth.notRunning(provider: lmStudio, baseURL: lmStudio.baseURL)
        XCTAssertEqual(health.json["reachable"] as? Bool, false)
        XCTAssertEqual(health.json["kind"] as? String, "notRunning")
        XCTAssertEqual(health.json["provider"] as? String, "LM Studio")
        XCTAssertEqual(health.json["problem"] as? String, health.message)
    }

    func testAMessageForAModelThatIsDownWaitsInsteadOfHanging() {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let before = hermes.requests.count
        let pending = PendingRequests(url: nil, journal: Journal(url: nil))
        var hooks = ClientHooks(link: { link })
        hooks.pending = pending
        let health = LocalModelHealth.notRunning(provider: lmStudio, baseURL: "http://127.0.0.1:1235/v1")
        hooks.localModel = { health }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil))

        let streamed = groupsRequest(server, "POST", "/v1/message", ["chat": "42", "text": "summarize my day", "stream": true])
        XCTAssertEqual(streamed.status, 200)
        let reply = streamed.body.replacingOccurrences(of: "\\/", with: "/")
        XCTAssertTrue(reply.contains("The agent couldn't take this message: LM Studio isn't running at http://127.0.0.1:1235/v1"), reply)
        XCTAssertTrue(reply.contains("once LM Studio is ready"), reply)
        XCTAssertEqual(pending.all.map(\.text), ["summarize my day"], "the message is saved and answered when the model is back")
        XCTAssertEqual(hermes.requests.count, before, "the agent isn't asked while the model is down")

        let plain = groupsRequest(server, "POST", "/v1/message", ["chat": "42", "text": "hi"])
        XCTAssertEqual(plain.status, 503)
        XCTAssertEqual(plain.json["error"] as? String, health.message)

        let temporary = groupsRequest(server, "POST", "/v1/message", ["chat": "42-5-1730700000", "text": "secret", "stream": true, "temporary": true])
        XCTAssertTrue(temporary.body.contains("\"error\""), temporary.body)
        XCTAssertEqual(pending.all.count, 1, "a temporary message isn't saved")
    }

    func testFirstLMStudioSetupFindsWhicheverPortAnswers() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lmstudio-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.lmstudio.\(getpid())"))
        harness.handlesSignals = false
        try HarnessConfig.default.save(to: harness.paths.config)
        harness.keyValidator = LLMKeyValidator(fetch: { request in
            request.url?.port == 1235 ? (200, self.json(["data": [["id": "qwen/qwen3-8b"]]])) : nil
        })
        let (status, body) = harness.updateCredentials(["provider": "lmstudio"])
        XCTAssertEqual(status, 200, "\(body)")
        XCTAssertEqual(try harness.loadConfig().llmBaseURL, "http://127.0.0.1:1235/v1")

        let (typed, _) = harness.updateCredentials(["provider": "lmstudio", "baseURL": "http://127.0.0.1:1234/v1"])
        XCTAssertEqual(typed, 502, "an address the user typed is checked as typed")
    }

    private var openWebUI: LLMProvider {
        LLMProviders.custom(CustomLLMEndpoint(id: "custom-1", name: "OpenWebUi", baseURL: "http://192.168.1.20:3000/api", model: "deepseek-v4.1-flash-free", hasKey: true))
    }

    private var openWebUIModels: Data {
        json(["data": [
            ["id": "openrouter.deepseek/deepseek-v4.1-flash:free", "name": "DeepSeek V4.1 Flash (free)", "owned_by": "openai"],
            ["id": "qwen3-coder", "name": "Qwen3 Coder", "info": ["base_model_id": "ollama.qwen3-coder:30b"]],
            ["id": "llama3.2:latest", "name": "llama3.2:latest", "owned_by": "ollama"]
        ]])
    }

    func testGatewayIdsMatchAcrossPrefixesTagsAndNames() {
        for wanted in ["deepseek-v4.1-flash-free", "deepseek-v4.1-flash:free", "DeepSeek/DeepSeek-V4.1-Flash:free", "openrouter.deepseek/deepseek-v4.1-flash:free", "Qwen3 Coder", "qwen3-coder", "llama3.2"] {
            XCTAssertEqual(LocalModelHealth.classify(provider: openWebUI, baseURL: openWebUI.baseURL, model: wanted, response: (200, openWebUIModels)).kind, .ok, wanted)
        }
        XCTAssertEqual(LocalModelHealth.classify(provider: openWebUI, baseURL: openWebUI.baseURL, model: "ollama.qwen3-coder:30b", response: (200, openWebUIModels)).kind, .ok, "a workspace model's base model counts")
        XCTAssertFalse(LocalModelHealth.matches("gpt-4.1", "gpt-4"), "a version dot isn't a connection prefix")
        XCTAssertTrue(LocalModelHealth.classify(provider: openWebUI, baseURL: openWebUI.baseURL, model: "deepseek-v4.1-flash-free", response: (200, openWebUIModels)).gateway)
    }

    func testAGatewaySaysWhatItOffersInsteadOfLoadIt() {
        let missing = LocalModelHealth.classify(provider: openWebUI, baseURL: openWebUI.baseURL, model: "deepseek-v4.2-flash", response: (200, openWebUIModels))
        XCTAssertEqual(missing.kind, .modelMissing)
        XCTAssertTrue(missing.gateway)
        XCTAssertEqual(missing.json["gateway"] as? Bool, true)
        let message = missing.message ?? ""
        XCTAssertFalse(message.contains("Load it"), message)
        XCTAssertTrue(message.contains("doesn\u{2019}t offer deepseek-v4.2-flash to this API key"), message)
        XCTAssertTrue(message.contains("openrouter.deepseek/deepseek-v4.1-flash:free"), "the closest ids are suggested: \(message)")
        let local = LocalModelHealth.classify(provider: lmStudio, baseURL: lmStudio.baseURL, model: "llama-3.3-70b", response: (200, json(["data": [["id": "qwen/qwen3-8b"]]])))
        XCTAssertFalse(local.gateway)
        XCTAssertTrue(local.message?.contains("Load it in LM Studio") ?? false)
        let empty = LocalModelHealth.classify(provider: openWebUI, baseURL: openWebUI.baseURL, model: "m", response: (200, json(["data": []])))
        XCTAssertEqual(empty.kind, .noModel)
        XCTAssertTrue(empty.message?.contains("for this API key") ?? false)
    }

    func testAWebPageInsteadOfTheAPIIsAWrongAddress() {
        let html = Data("<!doctype html><html><head><title>Open WebUI</title></head><body></body></html>".utf8)
        let health = LocalModelHealth.classify(provider: openWebUI, baseURL: "http://192.168.1.20:3000", model: "m", response: (200, html))
        XCTAssertEqual(health.kind, .badAddress)
        XCTAssertEqual(health.suggestedBaseURL, "http://192.168.1.20:3000/api")
        XCTAssertEqual(health.json["kind"] as? String, "badAddress")
        let other = LocalModelHealth.classify(provider: lmStudio, baseURL: lmStudio.baseURL, model: "m", response: (200, Data("not json".utf8)))
        XCTAssertEqual(other.kind, .badAddress)
        XCTAssertNil(other.suggestedBaseURL)
    }

    func testAGatewayModelThatAnswersIsFineEvenIfUnlisted() {
        var completions = 0
        var answer: (status: Int, body: Data)? = (200, Data("{\"choices\":[]}".utf8))
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let provider = openWebUI
        let monitor = LocalModelMonitor(fetch: { request in
            if request.url?.path.hasSuffix("/chat/completions") == true {
                completions += 1
                XCTAssertEqual(request.httpMethod, "POST")
                return answer
            }
            return (200, self.json(["data": [["id": "qwen3-coder"]]]))
        }, now: { clock }) { (provider, provider.baseURL, "deepseek-v4.1-flash-free", "sk-test") }
        XCTAssertEqual(monitor.check()?.kind, .ok, "the gateway serves it even though its list doesn't show it")
        XCTAssertEqual(monitor.check()?.kind, .ok)
        XCTAssertEqual(completions, 1, "the verdict is cached")
        answer = (404, Data("{\"detail\":\"Model not found\"}".utf8))
        clock = clock.addingTimeInterval(LocalModelMonitor.verdictAge + 1)
        let refused = monitor.check()
        XCTAssertEqual(refused?.kind, .modelMissing)
        XCTAssertTrue(refused?.gateway ?? false)
        XCTAssertEqual(completions, 2)
        clock = clock.addingTimeInterval(LocalModelMonitor.verdictAge + 1)
        answer = (503, Data("{\"detail\":\"upstream busy\"}".utf8))
        XCTAssertEqual(monitor.check()?.kind, .ok, "an unrelated failure doesn't block the chat")
        clock = clock.addingTimeInterval(LocalModelMonitor.verdictAge + 1)
        answer = (401, Data())
        XCTAssertEqual(monitor.check()?.kind, .modelMissing)
        XCTAssertTrue(monitor.check()?.message?.contains("refused this API key") ?? false)
    }

    func testLocalServersNeverGetACompletionProbe() {
        var completions = 0
        let monitor = LocalModelMonitor(fetch: { request in
            if request.url?.path.hasSuffix("/chat/completions") == true {
                completions += 1
            }
            return (200, self.json(["data": [["id": "qwen/qwen3-8b"]]]))
        }) { (self.lmStudio, self.lmStudio.baseURL, "llama-3.3-70b", LLMProvider.localKey) }
        XCTAssertEqual(monitor.check()?.kind, .modelMissing)
        XCTAssertEqual(completions, 0)
    }

    private func slowMonitor(_ server: SlowModelServer, now: @escaping () -> Date = Date.init) -> LocalModelMonitor {
        LocalModelMonitor(now: now) { (self.lmStudio, server.baseURL, "qwen3", LLMProvider.localKey) }
    }

    func testOneSlowAnswerKeepsTheLastStateAndTwoInARowReportIt() throws {
        let server = try SlowModelServer()
        defer { server.stop() }
        let monitor = slowMonitor(server)
        var recovered = 0
        monitor.onRecovered = { recovered += 1 }
        XCTAssertEqual(monitor.check()?.kind, .ok)

        server.isSilent = true
        XCTAssertEqual(monitor.check()?.kind, .ok, "one timeout isn't a server that is down")
        server.isSilent = false
        XCTAssertEqual(monitor.check()?.kind, .ok)
        XCTAssertEqual(recovered, 0, "nothing went away, so nothing came back")

        server.isSilent = true
        XCTAssertEqual(monitor.check()?.kind, .ok, "an answer in between starts the count again")
        XCTAssertEqual(monitor.check()?.kind, .notRunning)
        XCTAssertEqual(monitor.check()?.kind, .notRunning)

        server.isSilent = false
        XCTAssertEqual(monitor.check()?.kind, .ok)
        XCTAssertEqual(monitor.check()?.kind, .ok)
        XCTAssertEqual(recovered, 1)
    }

    func testAFirstTimeoutIsUnknownAndWaitsForTheNextScheduledProbe() throws {
        let server = try SlowModelServer()
        defer { server.stop() }
        server.isSilent = true
        let monitor = slowMonitor(server, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        XCTAssertNil(monitor.check())
        XCTAssertNil(monitor.current())
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(server.requestCount, 1, "a status poll doesn't turn one stall into two misses")
    }

    func testProbesThatOverlapInOneStallCountOnce() throws {
        let server = try SlowModelServer()
        defer { server.stop() }
        let monitor = slowMonitor(server)
        XCTAssertEqual(monitor.check()?.kind, .ok)
        server.isSilent = true
        DispatchQueue.concurrentPerform(iterations: 2) { _ in _ = monitor.check() }
        XCTAssertEqual(server.requestCount, 3)
        XCTAssertEqual(monitor.current()?.kind, .ok)
    }

    func testARefusedConnectionIsReportedAtOnce() throws {
        let server = try SlowModelServer()
        let monitor = slowMonitor(server)
        XCTAssertEqual(monitor.check()?.kind, .ok)
        server.stop()
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(monitor.check()?.kind, .notRunning)
    }

    func testOnlyARefusedCompletionMarksTheServerAsNotRunning() {
        UpstreamFetcher.protocolClasses = [FailingProtocol.self]
        FailingProtocol.requests = 0
        defer { UpstreamFetcher.protocolClasses = nil }
        var config = HarnessConfig.default
        config.provider = "lmstudio"
        config.llmBaseURL = lmStudio.baseURL
        config.model = "qwen3"
        let proxy = ProxyServer(config: config, llmKey: LLMProvider.localKey, agentAPIKey: "agent-key-0123456789", journal: Journal(url: nil), usageURL: nil)
        let monitor = LocalModelMonitor(fetch: { _ in (200, self.json(["data": [["id": "qwen3"]]])) }) { (self.lmStudio, self.lmStudio.baseURL, "qwen3", LLMProvider.localKey) }
        proxy.localModel = monitor
        XCTAssertEqual(monitor.check()?.kind, .ok)
        let body = #"{"model":"qwen3","messages":[],"stream":true}"#
        let request = "POST /llm/v1/chat/completions HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"

        for code in [URLError.Code.timedOut, .cancelled] {
            FailingProtocol.code = code
            let failed = exchange(request, serve: proxy.serve)
            XCTAssertTrue(failed.head.hasPrefix("HTTP/1.1 502"), failed.head)
            XCTAssertEqual(monitor.current()?.kind, .ok)
        }
        XCTAssertEqual(FailingProtocol.requests, 2, "the next completion is still tried")

        FailingProtocol.code = .cannotConnectToHost
        let refused = exchange(request, serve: proxy.serve)
        XCTAssertTrue(refused.head.hasPrefix("HTTP/1.1 503"), refused.head)
        XCTAssertEqual(monitor.current()?.kind, .notRunning)
    }
}
