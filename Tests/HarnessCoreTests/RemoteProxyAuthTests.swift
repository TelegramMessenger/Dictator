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
        for (method, path) in [("GET", "/harness/bootstrap.sh"), ("GET", "/harness/ping"), ("POST", "/harness/log"), ("GET", "/harness/maintenance.sh"), ("POST", "/harness/tools/secrets/list")] {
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

    func testCredentialReadFailurePropagates() {
        let broken = RemoteCredentials(read: { _ in throw HarnessError.keychain(errSecInteractionNotAllowed) }, write: { _, _ in XCTFail("nothing is generated over an unreadable store") })
        XCTAssertThrowsError(try broken.load())
    }

    func testSetupLinesCreateAnIsolatedProfile() {
        let lines = RemoteCredentials.setupLines(agentKey: "AGENT", proxyToken: "TOKEN", agentPort: 8643)
        XCTAssertEqual(lines.first, "hermes profile create dictator")
        XCTAssertTrue(lines.contains("hermes -p dictator config set API_SERVER_KEY AGENT"))
        XCTAssertTrue(lines.contains("hermes -p dictator config set API_SERVER_HOST 127.0.0.1"))
        XCTAssertTrue(lines.contains("hermes -p dictator config set API_SERVER_PORT 8643"))
        XCTAssertTrue(lines.contains("hermes -p dictator config set gateway.standalone true"))
        XCTAssertTrue(lines.contains("hermes -p dictator config set model.api_key TOKEN"))
        XCTAssertTrue(lines.contains("hermes -p dictator config set model.base_url http://127.0.0.1:8080/llm/v1"))
        XCTAssertFalse(lines.contains { $0.hasPrefix("hermes config set") }, "the owner's main profile is never touched")
    }
}
