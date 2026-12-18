import XCTest
@testable import HarnessCore

final class MacToolGatewayTests: XCTestCase {
    private let servers = MacMCPServers(url: nil, journal: Journal(url: nil))
    private let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
    private var session = "chat-1"

    override func setUpWithError() throws {
        _ = try servers.save(MacMCPServer(id: "echo", name: "Echo", command: "python3", args: ["-c", MacMCPServerProcessTests.server], rules: ["echo": "allow", "broken": "deny"])).get()
        proxy.macMCP = servers
        proxy.tools.guardian = InjectionGuard()
        proxy.tools.attribute = { [unowned self] _ in ActiveCaller(session: session, chat: session, exact: true) }
    }

    override func tearDown() {
        servers.stopAll()
    }

    private func call(_ name: String, _ extra: [String: Any] = [:]) throws -> [String: Any] {
        var arguments = extra
        arguments["server"] = "echo"
        arguments["tool"] = name
        let body = try JSONSerialization.data(withJSONObject: arguments)
        return try XCTUnwrap(proxy.tools.call(service: "macmcp", tool: "call_mac_tool", body: body)).body
    }

    func testInventoryIncludesInstalledAndDisabledPluginsAndToolRules() throws {
        _ = try servers.save(MacMCPServer(id: "offline", name: "Offline", command: "unused", args: [], enabled: false)).get()
        let described = exchange("GET /harness/tools/macmcp HTTP/1.1\r\n\r\n", serve: proxy.serve).body
        let description = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(described.utf8)) as? [String: Any])
        let tools = try XCTUnwrap(description["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String }, ToolCatalog.macMCP.names)
        let listTool = try XCTUnwrap(tools.first { $0["name"] as? String == "list_mac_tools" })
        XCTAssertTrue((listTool["description"] as? String)?.contains("echo, offline") == true)
        let listing = try XCTUnwrap(proxy.tools.call(service: "macmcp", tool: "list_mac_tools", body: Data())?.body["result"] as? [String: Any])
        XCTAssertEqual(listing["installed_plugin_ids"] as? [String], ["echo", "offline"])
        let catalog = try XCTUnwrap(listing["servers"] as? [[String: Any]])
        XCTAssertEqual(catalog.first?["disabled_tools"] as? [String], ["broken"])
        let entries = try XCTUnwrap(catalog.first?["tools"] as? [[String: Any]])
        XCTAssertEqual(entries.compactMap { $0["rule"] as? String }, ["allow", "confirm"])
    }

    func testApprovalCanBeCollectedByItsCallerWithoutAskingOrCallingAgain() throws {
        let answer = DispatchSemaphore(value: 0)
        let prompt = expectation(description: "one Mac confirmation")
        servers.confirm = { confirmation in
            XCTAssertEqual(confirmation.script, "mcp:echo.token")
            prompt.fulfill()
            return answer.wait(timeout: .now() + 10) == .success
        }
        defer { answer.signal() }
        let waiting = try XCTUnwrap(call("token")["result"] as? [String: Any])
        XCTAssertEqual(waiting["awaiting_approval"] as? Bool, true)
        let id = try XCTUnwrap(waiting["request"] as? String)
        wait(for: [prompt], timeout: 1)
        session = "other-chat"
        XCTAssertEqual(try call("token", ["request": id, MacToolRequests.sessionParameter: "chat-1"])["ok"] as? Bool, false)
        session = "chat-1"
        XCTAssertEqual(try call("echo", ["request": id])["ok"] as? Bool, false)
        XCTAssertEqual((try call("token", ["request": id])["result"] as? [String: Any])?["awaiting_approval"] as? Bool, true)
        XCTAssertEqual(proxy.tools.guardian?.hostRunTrust(session: session), .owner)
        answer.signal()
        let result = try call("token", ["request": id])
        XCTAssertEqual(result["result"] as? String, "length 0")
        XCTAssertNotNil(result[InjectionGuard.fenceField])
        XCTAssertEqual(try call("token", ["request": id])["result"] as? String, "length 0")
        XCTAssertEqual(proxy.tools.guardian?.hostRunTrust(session: session), .asked)
    }

    func testLockdownAndChangingToNeverWhileApprovalIsOpen() throws {
        proxy.tools.lockdown = { true }
        servers.confirm = { _ in XCTFail("Lockdown asked for a Mac tool"); return false }
        XCTAssertTrue((try call("echo")["error"] as? String)?.contains("Lockdown") == true)
        proxy.tools.lockdown = { false }
        servers.confirm = { [proxy] _ in
            proxy.tools.lockdown = { true }
            return true
        }
        XCTAssertTrue((try call("token")["error"] as? String)?.contains("Lockdown") == true)
        proxy.tools.lockdown = { false }
        servers.confirm = { [servers] _ in
            var server = servers.all[0]
            server.rules["token"] = "deny"
            _ = servers.save(server)
            return true
        }
        XCTAssertEqual(try call("token")["mac_tool_status"] as? String, "disabled_by_rule")
    }

    func testAnApprovedCallStillRunningCanBeCollectedTwiceWithOneExecution() throws {
        let requests = MacToolRequests()
        let owner = MacToolRequests.Owner(session: "chat", server: "plugin", tool: "write")
        let prompt = MacConfirmation(script: "mcp:plugin.write", title: "Write", text: "{}")
        let finish = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var executions = 0
        let call = MacMCPServers.Call(prompt: prompt, declined: { HarnessFailure("declined") }) { _ in
            lock.withLock { executions += 1 }
            guard finish.wait(timeout: .now() + 10) == .success else { throw HarnessFailure("timed out") }
            return "written"
        }
        defer { finish.signal() }
        let started = requests.start(call, prompt: prompt, owner: owner, confirm: { _ in true }, lockdown: { false })
        let running = try XCTUnwrap(started.body["result"] as? [String: Any])
        XCTAssertEqual(running["awaiting_approval"] as? Bool, false)
        let id = try XCTUnwrap(running["request"] as? String)
        finish.signal()
        XCTAssertEqual(requests.status(id, owner: owner).body["result"] as? String, "written")
        XCTAssertEqual(requests.status(id, owner: owner).body["result"] as? String, "written")
        XCTAssertEqual(lock.withLock { executions }, 1)
    }
}
