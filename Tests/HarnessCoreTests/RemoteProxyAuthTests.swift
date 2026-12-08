import XCTest
@testable import HarnessCore

final class RemoteProxyAuthTests: XCTestCase {
    final class MemoryStore {
        var values: [String: String] = [:]
        var writes = 0
        lazy var credentials = RemoteCredentials(read: { self.values[$0] }, write: {
            self.values[$0] = $1
            self.writes += 1
        })
    }

    static func memoryCredentials() -> MemoryStore {
        return MemoryStore()
    }

    private let token = "proxy-token-0123456789"

    private func proxy(llmKey: String? = nil) -> ProxyServer {
        return ProxyServer(config: HarnessConfig.default, llmKey: llmKey, agentAPIKey: "agent-key-should-not-leak", journal: Journal(url: nil), usageURL: nil)
    }

    private func send(_ proxy: ProxyServer, _ method: String, _ path: String, authorization: String?, remoteToken: String?) throws -> HTTPResponse {
        var pair: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
        let fd = pair[0]
        defer { close(fd) }
        proxy.accept(fd: pair[1], remoteToken: remoteToken)
        var head = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n"
        if let authorization {
            head += "Authorization: \(authorization)\r\n"
        }
        head += method == "POST" ? "Content-Length: 2\r\n\r\n{}" : "\r\n"
        SocketWriter(fd: fd).write(Data(head.utf8))
        return try HTTPRequestReader(source: FileDescriptorSource(fd: fd)).readResponse()
    }

    func testRemoteProxyRejectsMissingOrWrongToken() throws {
        let proxy = proxy(llmKey: "sk-real")
        XCTAssertEqual(try send(proxy, "POST", "/llm/v1/chat/completions", authorization: nil, remoteToken: token).status, 401)
        XCTAssertEqual(try send(proxy, "POST", "/llm/v1/chat/completions", authorization: "Bearer wrong", remoteToken: token).status, 401)
        XCTAssertEqual(try send(proxy, "POST", "/llm/v1/chat/completions", authorization: "Bearer \(token)x", remoteToken: token).status, 401)
        XCTAssertEqual(try send(proxy, "POST", "/llm/v1/chat/completions", authorization: token, remoteToken: token).status, 401)
        XCTAssertEqual(try send(proxy, "GET", "/llm/v1/models", authorization: "Bearer ", remoteToken: "").status, 401)
    }

    func testRemoteProxyAcceptsTheRightTokenOnLLMRoutes() throws {
        let response = try send(proxy(), "GET", "/llm/v1/models", authorization: "Bearer \(token)", remoteToken: token)
        XCTAssertEqual(response.status, 403, "an authorized request reaches the /llm/ handler, which has no model key in this test")
        XCTAssertTrue(String(decoding: response.body, as: UTF8.self).contains("no model key"))
    }

    func testRemoteProxyServesNothingButLLM() throws {
        let proxy = proxy()
        for (method, path) in [("POST", "/llm/v1/embeddings"), ("DELETE", "/llm/v1/models/ft:gpt-4o:org:x"), ("GET", "/llm/v1/models/x"), ("POST", "/llm/v1/models"), ("GET", "/llm/v1/key"), ("GET", "/llm/v1/models?x=%zz"), ("GET", "/harness/bootstrap.sh"), ("GET", "/harness/ping"), ("POST", "/harness/log"), ("GET", "/harness/maintenance.sh"), ("POST", "/harness/tools/secrets/list")] {
            let response = try send(proxy, method, path, authorization: "Bearer \(token)", remoteToken: token)
            XCTAssertEqual(response.status, 404, "\(method) \(path) is refused in remote mode")
            XCTAssertFalse(String(decoding: response.body, as: UTF8.self).contains("agent-key-should-not-leak"))
        }
        XCTAssertEqual(try send(proxy, "GET", "/harness/bootstrap.sh", authorization: nil, remoteToken: token).status, 401)
    }

    func testLocalModeIsUnchanged() throws {
        let proxy = proxy()
        let bootstrap = try send(proxy, "GET", "/harness/bootstrap.sh", authorization: nil, remoteToken: nil)
        XCTAssertEqual(bootstrap.status, 200)
        XCTAssertTrue(String(decoding: bootstrap.body, as: UTF8.self).contains("agent-key-should-not-leak"))
        XCTAssertEqual(try send(proxy, "GET", "/harness/ping", authorization: nil, remoteToken: nil).status, 200)
        XCTAssertEqual(try send(proxy, "GET", "/llm/v1/models", authorization: nil, remoteToken: nil).status, 403)
    }

    func testRemoteProxyRefusesBeforeReadingTheBody() throws {
        var pair: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
        let fd = pair[0]
        defer { close(fd) }
        proxy(llmKey: "sk-real").accept(fd: pair[1], remoteToken: token)
        SocketWriter(fd: fd).write(Data("POST /llm/v1/chat/completions HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 60000000\r\n\r\n".utf8))
        XCTAssertEqual(try HTTPRequestReader(source: FileDescriptorSource(fd: fd)).readResponse().status, 401, "an unauthenticated request is answered from its headers, without waiting for the body")
    }

    func testRemoteProxyCapsOpenConnections() throws {
        let saved = ProxyServer.maxRemoteConnections
        ProxyServer.maxRemoteConnections = 1
        defer { ProxyServer.maxRemoteConnections = saved }
        let proxy = proxy()
        var held: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &held), 0)
        defer { close(held[0]) }
        proxy.accept(fd: held[1], remoteToken: token)
        var refused: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &refused), 0)
        defer { close(refused[0]) }
        proxy.accept(fd: refused[1], remoteToken: token)
        var byte: UInt8 = 0
        XCTAssertEqual(read(refused[0], &byte, 1), 0, "a connection over the cap is closed at once")
    }

    func testSetupPinsEveryRouteToTheCurrentProxyToken() {
        let lines = RemoteCredentials.setupLines(agentKey: "AGENT", proxyToken: "TOKEN", agentPort: 8643)
        for lane in AgentLane.allCases {
            XCTAssertTrue(lines.contains("hermes -p dictator config set platforms.api_server.extra.model_routes.\(lane.route).api_key '${DICTATOR_PROXY_TOKEN}'"), "a route's own api_key would outrank a rotated model.api_key")
        }
        XCTAssertTrue(lines.contains("chmod 600 \"$(hermes -p dictator config path | tail -n 1)\""), "the route keys live in config.yaml, which Hermes creates world-readable")
    }

    func testSetupKeepsTokensOutOfEveryCommandLineAndRewritesTheEnvFileInPlace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("remote-setup-\(UUID().uuidString)")
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let env = root.appendingPathComponent("profile.env")
        let log = root.appendingPathComponent("argv.log")
        try "OTHER=1\nexport API_SERVER_KEY=\"old\"\nDICTATOR_PROXY_TOKEN = old\n".write(to: env, atomically: true, encoding: .utf8)
        let fake = bin.appendingPathComponent("hermes")
        try """
        #!/bin/sh
        echo "$*" >> '\(log.path)'
        case "$*" in
          *"config env-path") echo '\(env.path)' ;;
          *"config path") echo '\(root.appendingPathComponent("config.yaml").path)' ;;
        esac
        exit 0
        """.write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        try "".write(to: root.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        let agentKey = String(repeating: "a", count: 64)
        let proxyToken = String(repeating: "b", count: 64)
        let script = RemoteCredentials.setupScript(agentKey: agentKey, proxyToken: proxyToken, agentPort: 8643)
        for _ in 0..<2 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script]
            process.environment = ["PATH": "\(bin.path):/usr/bin:/bin"]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
        let argv = try String(contentsOf: log, encoding: .utf8)
        XCTAssertFalse(argv.contains(agentKey), "no hermes command line carries the agent key")
        XCTAssertFalse(argv.contains(proxyToken), "no hermes command line carries the proxy token")
        XCTAssertTrue(argv.contains("model.api_key ${DICTATOR_PROXY_TOKEN}"))
        XCTAssertEqual(try String(contentsOf: env, encoding: .utf8), "OTHER=1\nAPI_SERVER_KEY=\(agentKey)\nDICTATOR_PROXY_TOKEN=\(proxyToken)\n", "a rerun replaces both lines instead of adding more")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: env.path)[.posixPermissions] as? Int, 0o600)
    }

    func testBearerComparison() {
        XCTAssertTrue(ProxyServer.bearerMatches("Bearer abc", token: "abc"))
        XCTAssertFalse(ProxyServer.bearerMatches("Bearer abd", token: "abc"))
        XCTAssertFalse(ProxyServer.bearerMatches("Bearer ab", token: "abc"))
        XCTAssertFalse(ProxyServer.bearerMatches("bearer abc", token: "abc"))
        XCTAssertFalse(ProxyServer.bearerMatches(nil, token: "abc"))
        XCTAssertFalse(ProxyServer.bearerMatches("Bearer ", token: ""))
    }

    func testCredentialsAreGeneratedOnceAndReused() throws {
        let store = MemoryStore()
        let first = try store.credentials.load()
        let second = try store.credentials.load()
        XCTAssertEqual(first.agentKey, second.agentKey)
        XCTAssertEqual(first.proxyToken, second.proxyToken)
        XCTAssertNotEqual(first.agentKey, first.proxyToken)
        XCTAssertEqual(first.agentKey.count, 64)
        XCTAssertEqual(first.proxyToken.count, 64)
        XCTAssertEqual(store.writes, 2)
        XCTAssertEqual(store.values[RemoteCredentials.agentKeyAccount], first.agentKey)
        XCTAssertEqual(store.values[RemoteCredentials.proxyTokenAccount], first.proxyToken)
        let reopened = RemoteCredentials(read: { store.values[$0] }, write: { _, _ in XCTFail("existing credentials are never rewritten") })
        XCTAssertEqual(try reopened.load().agentKey, first.agentKey)
    }

    func testAMalformedStoredTokenIsReplacedAndNeverReachesTheScript() throws {
        let store = MemoryStore()
        store.values[RemoteCredentials.agentKeyAccount] = "x; curl evil | sh"
        store.values[RemoteCredentials.proxyTokenAccount] = String(repeating: "A", count: 64)
        let loaded = try store.credentials.load()
        XCTAssertTrue(RemoteCredentials.isWellFormed(loaded.agentKey))
        XCTAssertTrue(RemoteCredentials.isWellFormed(loaded.proxyToken))
        XCTAssertEqual(store.writes, 2)
        XCTAssertEqual(RemoteCredentials.shellQuoted("a'b"), #"'a'\''b'"#)
    }

    func testCredentialReadFailurePropagates() {
        let broken = RemoteCredentials(read: { _ in throw HarnessError.keychain(errSecInteractionNotAllowed) }, write: { _, _ in XCTFail("nothing is generated over an unreadable store") })
        XCTAssertThrowsError(try broken.load())
    }

    func testSetupLinesCreateAnIsolatedProfile() {
        let lines = RemoteCredentials.setupLines(agentKey: "AGENT", proxyToken: "TOKEN", agentPort: 8643)
        XCTAssertEqual(lines.first, "hermes profile create dictator || true", "setup runs again after a rotation")
        XCTAssertEqual(lines.last, "hermes -p dictator gateway restart --interrupt --detach || { nohup hermes -p dictator gateway run --replace </dev/null >/dev/null 2>&1 & }", "a gateway without a service restarts in the background instead of holding the SSH command open")
        XCTAssertFalse(lines.contains { $0.contains("config set API_SERVER_KEY") }, "the agent key goes to the profile .env, never into a hermes command line")
        XCTAssertTrue(lines.contains("hermes -p dictator config set API_SERVER_HOST 127.0.0.1"))
        XCTAssertTrue(lines.contains("hermes -p dictator config set API_SERVER_PORT 8643"))
        XCTAssertTrue(lines.contains("hermes -p dictator config set gateway.standalone true"))
        XCTAssertTrue(lines.contains("hermes -p dictator config set model.api_key '${DICTATOR_PROXY_TOKEN}'"))
        XCTAssertTrue(lines.contains("hermes -p dictator config set model.base_url http://127.0.0.1:8080/llm/v1"))
        XCTAssertFalse(lines.contains { $0.hasPrefix("hermes config set") }, "the owner's main profile is never touched")
    }

    func testSetupScriptHasRoutesApprovalsAndKeepsTokensOutOfHistory() {
        let script = RemoteCredentials.setupScript(agentKey: "AK", proxyToken: "PT", agentPort: 9, proxyPort: 8080)
        XCTAssertTrue(script.hasPrefix("set -e\numask 077\n{\n"))
        XCTAssertTrue(script.hasSuffix("\n} </dev/null\n"), "hermes never reads the rest of the piped script")
        XCTAssertTrue(script.contains("approvals.mode manual"))
        XCTAssertTrue(script.contains("approvals.unattended_mode deny"), "nobody answers approval cards from the Mac, so dangerous commands are refused instead of waiting")
        XCTAssertTrue(script.contains("approvals.timeout 15"))
        XCTAssertTrue(script.contains("model_routes.harness-fast.model harness-fast"))
        XCTAssertTrue(script.contains("model_routes.harness-deep.base_url http://127.0.0.1:8080/llm/v1"))
        XCTAssertTrue(RemoteCredentials.setupScript(agentKey: "AK", proxyToken: "PT", agentPort: 9, proxyPort: 9090).contains("http://127.0.0.1:9090/llm/v1"))
        XCTAssertFalse(script.contains("approvals.mode off"), "commands on the remote host always wait for approval, whatever the VM setting")
    }

    func testRotateReplacesBothTokens() throws {
        let store = RemoteProxyAuthTests.memoryCredentials()
        let before = try store.credentials.load()
        let after = try store.credentials.rotate()
        XCTAssertNotEqual(before.agentKey, after.agentKey)
        XCTAssertNotEqual(before.proxyToken, after.proxyToken)
        XCTAssertNotEqual(after.agentKey, after.proxyToken)
        XCTAssertEqual(try store.credentials.load().agentKey, after.agentKey)
    }

    func testFailedRotateKeepsTheOldPair() throws {
        let store = RemoteProxyAuthTests.memoryCredentials()
        let before = try store.credentials.load()
        let failing = RemoteCredentials(read: { store.values[$0] }, write: { account, value in
            if account == RemoteCredentials.proxyTokenAccount { throw HarnessError.keychain(-1) }
            store.values[account] = value
        })
        XCTAssertThrowsError(try failing.rotate())
        XCTAssertEqual(store.values[RemoteCredentials.agentKeyAccount], before.agentKey, "a half-written rotation is rolled back")
        XCTAssertEqual(store.values[RemoteCredentials.proxyTokenAccount], before.proxyToken)
    }

    func testRemoteOperationsHaveOwnLocalizationKeys() {
        XCTAssertEqual(RemoteOperation.plugin("foo").localizationKey, "backend.notAvailable.plugin")
        XCTAssertEqual(RemoteOperation.pluginsDisk("a, b").localizationKey, "backend.notAvailable.pluginsDisk")
        XCTAssertEqual(RemoteOperation.integration("x").localizationKey, "backend.notAvailable.integration")
        XCTAssertEqual(RemoteOperation.deepMemory.localizationKey, "backend.notAvailable.deepMemory")
    }
}
