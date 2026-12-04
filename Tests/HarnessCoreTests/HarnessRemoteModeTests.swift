import XCTest
@testable import HarnessCore

final class HarnessRemoteModeTests: XCTestCase {
    private var root: URL!
    private var paths: HarnessPaths!
    private var harness: Harness!
    private var gateway: FakeRemoteGateway!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/tmp").appendingPathComponent("hrem-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        paths = HarnessPaths(root: root)
        gateway = try FakeRemoteGateway()
    }

    override func tearDown() {
        harness?.stop()
        harness = nil
        gateway?.stop()
        gateway = nil
        paths = nil
        try? FileManager.default.removeItem(at: root)
        root = nil
    }

    func testRemoteBootReachesTheGatewayAndReportsReady() throws {
        try install(config: remoteConfig())
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.remote.\(getpid())"))
        harness.remoteAgentSocketOverride = gateway.path
        let stored = RemoteProxyAuthTests.memoryCredentials()
        harness.remoteCredentials = stored.credentials
        var outcome: Result<Void, Error>?
        try harness.run(fresh: false) { result in
            outcome = result
        }
        XCTAssertTrue(waitFor(30) { self.harness.phase == .ready }, "the remote boot reaches /health and reports ready, got \(self.harness.phase) detail \(self.harness.statusJSON()["detail"] as? String ?? "")")
        XCTAssertTrue(harness.currentLink?.isReady == true)
        XCTAssertTrue(waitFor(5) { !self.gateway.requests.isEmpty })
        let health = try XCTUnwrap(gateway.requests.first { $0.path == AgentLink.authenticatedHealthPath && $0.method == "GET" })
        XCTAssertEqual(health.header("Authorization"), "Bearer \(try XCTUnwrap(stored.values[RemoteCredentials.agentKeyAccount]))", "the stable remote agent key rides on the probes")
        XCTAssertEqual(harness.statusJSON()["phase"] as? String, HarnessPhase.ready.rawValue)
        XCTAssertEqual(harness.statusJSON()["voice"] as? Bool, false, "voice degrades to false in remote mode")
        XCTAssertEqual((harness.statusJSON()["plugins"] as? [String])?.isEmpty, true, "plugins live in the VM's disk and are gated off in remote mode")
        XCTAssertNotNil(harness.remoteListener, "the proxy listener is up while the remote session runs")
        XCTAssertNil(harness.machine, "no VM is ever created in remote mode")
        XCTAssertTrue(harness.isRunning, "the app sees a remote session as running, so Start is off and Quit stops it")
        harness.stop()
        XCTAssertTrue(waitFor(5) { self.harness.phase == .stopped && self.harness.remoteListener == nil && self.harness.currentLink == nil }, "stop() tears the link and the listener down without touching a VM")
        XCTAssertFalse(harness.isRunning)
        if case .success = try XCTUnwrap(outcome, "the run() completion fires when the remote session is torn down") {} else {
            XCTFail("expected a successful stop")
        }
    }

    func testAStaleTunnelIsKilledAndEachLaunchListensOnItsOwnSocket() throws {
        try install(config: remoteConfig())
        let stale = Process()
        stale.executableURL = URL(fileURLWithPath: SSHPath.openSSH)
        stale.arguments = ["-N", "-F", "/dev/null", "-o", "ProxyCommand=/bin/sleep 30", "--", "stale-host"]
        stale.standardError = FileHandle.nullDevice
        try stale.run()
        defer { stale.terminate() }
        try Data(SSHTunnelSupervisor.pidRecord(stale.processIdentifier).utf8).write(to: paths.remoteTunnelPID)
        let leftover = paths.remoteProxySocket(launch: "crashed")
        FileManager.default.createFile(atPath: leftover.path, contents: nil)
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.remote-stale.\(getpid())"))
        harness.remoteAgentSocketOverride = gateway.path
        harness.remoteCredentials = RemoteProxyAuthTests.memoryCredentials().credentials
        try harness.run(fresh: false) { _ in }
        XCTAssertTrue(waitFor(10) { self.harness.remoteListener != nil })
        let first = try XCTUnwrap(harness.remoteListener).path
        XCTAssertTrue(waitFor(3) { !stale.isRunning }, "the old tunnel is gone before the new proxy listens")
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path), "sockets from earlier launches are swept")
        XCTAssertNotEqual(first, leftover.path)
        XCTAssertTrue(waitFor(30) { self.harness.phase == .ready })
        harness.stop()
        XCTAssertTrue(waitFor(5) { self.harness.remoteListener == nil })
        XCTAssertFalse(FileManager.default.fileExists(atPath: first))
        try harness.run(fresh: false) { _ in }
        XCTAssertTrue(waitFor(10) { self.harness.remoteListener != nil })
        XCTAssertNotEqual(try XCTUnwrap(harness.remoteListener).path, first, "every launch gets a fresh socket path")
    }

    func testAGatewayThatRejectsTheAgentKeyIsNeverReady() throws {
        try install(config: remoteConfig())
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.remote-key.\(getpid())"))
        harness.remoteAgentSocketOverride = gateway.path
        harness.remoteCredentials = RemoteProxyAuthTests.memoryCredentials().credentials
        gateway.acceptedKey = "key-from-before-a-failed-rotation"
        try harness.run(fresh: false) { _ in }
        XCTAssertTrue(waitFor(5) { self.gateway.requests.contains { $0.path == AgentLink.authenticatedHealthPath } })
        XCTAssertFalse(waitFor(6) { self.harness.phase == .ready }, "an open /health must not make a session Ready that the gateway rejects")
    }

    func testRemoteBootFailsCleanlyWhenTheGatewayIsUnreachable() throws {
        try install(config: remoteConfig())
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.remote-fail.\(getpid())"))
        harness.remoteAgentSocketOverride = root.appendingPathComponent("absent.sock").path
        harness.remoteCredentials = RemoteProxyAuthTests.memoryCredentials().credentials
        var outcome: Result<Void, Error>?
        try harness.bootRemote(timeout: 6) { result in
            outcome = result
        }
        XCTAssertTrue(waitFor(20) { self.harness.phase == .failed && outcome != nil }, "the boot reports failed instead of restarting anything")
        if case .failure = try XCTUnwrap(outcome) {} else {
            XCTFail("expected the run() completion to fail")
        }
        XCTAssertNil(harness.machine)
        XCTAssertNil(harness.remoteListener, "the listener is torn down with the failed boot")
    }

    func testRemoteBootRefusesToRunWithoutAnSSHTunnel() throws {
        try install(config: remoteConfig())
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.remote-plain.\(getpid())"))
        harness.remoteCredentials = RemoteProxyAuthTests.memoryCredentials().credentials
        var outcome: Result<Void, Error>?
        try harness.bootRemote(timeout: 6) { result in
            outcome = result
        }
        XCTAssertTrue(waitFor(5) { outcome != nil })
        guard case .failure(HarnessError.notAvailableRemote)? = outcome else {
            return XCTFail("expected a boot without an SSH tunnel to be refused, got \(String(describing: outcome))")
        }
        XCTAssertNil(harness.remoteListener)
    }

    func testDuplicateRemoteBootRejectsOnlyItselfAndKeepsTheSession() throws {
        try install(config: remoteConfig())
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.remote-dup.\(getpid())"))
        harness.remoteAgentSocketOverride = gateway.path
        var first: [Result<Void, Error>] = []
        try harness.run(fresh: false) { first.append($0) }
        XCTAssertTrue(waitFor(30) { self.harness.phase == .ready })
        let link = try XCTUnwrap(harness.currentLink)
        let listener = try XCTUnwrap(harness.remoteListener)
        var second: [Result<Void, Error>] = []
        harness.bootRemote(timeout: 5) { second.append($0) }
        XCTAssertEqual(second.count, 1, "the rejected boot reports once, to its own completion")
        if case .success = second[0] {
            XCTFail("a duplicate boot must fail with alreadyRunning")
        }
        XCTAssertTrue(first.isEmpty, "the live session's completion has not fired")
        XCTAssertTrue(harness.currentLink === link && harness.remoteListener === listener, "the live session is untouched")
        XCTAssertEqual(harness.phase, .ready)
        harness.stop()
        XCTAssertTrue(waitFor(5) { first.count == 1 })
        XCTAssertEqual(first.count, 1, "the first completion fires exactly once")
    }

    func testStopChildrenEndsTheRemoteSession() throws {
        try install(config: remoteConfig())
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.remote-quit.\(getpid())"))
        harness.remoteAgentSocketOverride = gateway.path
        harness.remoteCredentials = RemoteProxyAuthTests.memoryCredentials().credentials
        try harness.run(fresh: false) { _ in }
        XCTAssertTrue(waitFor(30) { self.harness.phase == .ready })
        harness.stopChildren()
        XCTAssertNil(harness.remoteListener)
        XCTAssertFalse(harness.isRunning)
    }

    func testStopWithNoRemoteSessionLeavesLocalStateAlone() throws {
        try install(config: remoteConfig())
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.remote-stop.\(getpid())"))
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: gateway.connect)
        harness.currentLink = link
        XCTAssertFalse(harness.stopRemoteBackend())
        XCTAssertTrue(harness.currentLink === link, "nothing remote is up, so nothing is cleared")
        harness.currentLink = nil
    }

    func testVMSurfacesRefuseInRemoteMode() throws {
        try install(config: remoteConfig())
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.remote-gate.\(getpid())"))
        let needle = "not available in remote backend mode"
        var provisionError: Error?
        let provisioned = expectation(description: "provision refused")
        harness.provision(force: true) { result in
            if case let .failure(error) = result {
                provisionError = error
            }
            provisioned.fulfill()
        }
        wait(for: [provisioned], timeout: 5)
        XCTAssertTrue("\(try XCTUnwrap(provisionError))".contains(needle))
        var pluginError: Error?
        let installed = expectation(description: "plugin refused")
        harness.installPlugin(id: "whisper") { result in
            if case let .failure(error) = result {
                pluginError = error
            }
            installed.fulfill()
        }
        wait(for: [installed], timeout: 5)
        XCTAssertTrue("\(try XCTUnwrap(pluginError))".contains(needle))
        assertFailure(harness.transcribe(Data("x".utf8)), needle)
        assertFailure(harness.vmStats(), needle)
        assertFailure(harness.vmRun("ls /", timeout: 1), needle)
        assertFailure(harness.vmStop(pid: 1), needle)
        assertFailure(harness.runIntegrity("probe", input: nil), needle)
        assertFailure(harness.installIntegration(id: HarnessPlugins.memoryId), needle)
        assertFailure(harness.deepMemory.recall("test"), needle)
        XCTAssertThrowsError(try harness.connectTinyAsr()) { error in
            XCTAssertTrue("\(error)".contains(needle), "TinyASR refuses in remote mode, got \(error)")
        }
        XCTAssertTrue(harness.updateBlocker?.contains(needle) == true, "agent updates refuse in remote mode")
        XCTAssertNil(harness.displayMachine, "there is no machine to display in remote mode")
    }

    func testHealthLossReportsInsteadOfRestartingAndRecovers() throws {
        try install(config: remoteConfig())
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.remote-health.\(getpid())"))
        harness.remoteAgentSocketOverride = gateway.path
        harness.remoteCredentials = RemoteProxyAuthTests.memoryCredentials().credentials
        try harness.run(fresh: false) { _ in }
        XCTAssertTrue(waitFor(30) { self.harness.phase == .ready })
        let link = try XCTUnwrap(harness.currentLink)
        gateway.healthStatus = 503
        var failures = 0
        var ticks = 0
        var consoleSize: UInt64 = 0
        var lastProbe: TimeInterval = 0
        for _ in 0..<Harness.unhealthyAfter {
            XCTAssertTrue(harness.watchTick(link, remote: true, failures: &failures, ticks: &ticks, consoleSize: &consoleSize, lastProbe: &lastProbe), "the watch keeps probing through the failure streak")
        }
        XCTAssertEqual(failures, Harness.unhealthyAfter)
        XCTAssertEqual(harness.phase, .starting, "the status shows connecting while the gateway is down")
        let tunnel = SSHTunnelSupervisor(target: SSHTunnelTarget(mode: .profile(alias: "box", configFile: "")), remoteAgentPort: 8642, agentSocket: gateway.path, proxySocket: try XCTUnwrap(harness.remoteListener).path, journal: Journal(url: nil))
        harness.remoteTunnel = tunnel
        let staleTunnel = SSHTunnelSupervisor(target: SSHTunnelTarget(mode: .profile(alias: "old", configFile: "")), remoteAgentPort: 8642, agentSocket: gateway.path, proxySocket: try XCTUnwrap(harness.remoteListener).path, journal: Journal(url: nil))
        harness.setPhase(.starting)
        harness.stateLock.lock()
        harness.remoteBooted = false
        harness.stateLock.unlock()
        harness.handleTunnelEvent(.failed(SSHTunnelReport(kind: .connect, displayHost: "old", remoteBindPort: 8080, exitStatus: 255, detail: "Connection refused")), from: staleTunnel)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertNotNil(harness.remoteListener, "a late failure from a previous session's tunnel never stops the current one")
        harness.stateLock.lock()
        harness.remoteBooted = true
        harness.stateLock.unlock()
        harness.handleTunnelEvent(.failed(SSHTunnelReport(kind: .connect, displayHost: "box", remoteBindPort: 8080, exitStatus: 255, detail: "Connection refused")), from: tunnel)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertNotNil(harness.remoteListener, "an SSH failure during a long outage after Ready keeps the session and its reconnects")
        XCTAssertEqual(harness.phase, .starting)
        for _ in 0..<(Harness.restartAfter - Harness.unhealthyAfter + 1) {
            XCTAssertTrue(harness.watchTick(link, remote: true, failures: &failures, ticks: &ticks, consoleSize: &consoleSize, lastProbe: &lastProbe), "past restartAfter the remote watch STILL keeps probing instead of stopping/restarting")
        }
        XCTAssertEqual(harness.phase, .starting)
        XCTAssertNil(harness.machine, "no VM restart is ever attempted")
        XCTAssertNotNil(harness.currentLink, "the link stays put for reconnects and pending replay")
        gateway.healthStatus = 200
        XCTAssertTrue(harness.watchTick(link, remote: true, failures: &failures, ticks: &ticks, consoleSize: &consoleSize, lastProbe: &lastProbe))
        XCTAssertTrue(waitFor(5) { self.harness.phase == .ready }, "recovery on health restore")
        XCTAssertEqual(failures, 0)
    }

    func testTheRemoteListenerAnswersARequestThatArrivesAfterTheAccept() throws {
        let proxy = ProxyServer(config: HarnessConfig.default, llmKey: nil, agentAPIKey: Harness.randomKey(), journal: Journal(url: nil), usageURL: nil)
        let listener = try RemoteProxyListener(proxy: proxy, token: "listener-token", path: root.appendingPathComponent("proxy.sock").path)
        defer { listener.stop() }
        let fd = try UnixSocketClient.connect(path: listener.path)
        defer { close(fd) }
        Thread.sleep(forTimeInterval: 0.3)
        SocketWriter(fd: fd).write(Data("GET /harness/ping HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n".utf8))
        XCTAssertEqual(try HTTPRequestReader(source: FileDescriptorSource(fd: fd)).readResponse().status, 401, "a request delayed by the ssh hop still gets an answer")
    }

    func testTheRemoteListenerSocketIsOwnerOnlyAndChecksTheToken() throws {
        let proxy = ProxyServer(config: HarnessConfig.default, llmKey: nil, agentAPIKey: Harness.randomKey(), journal: Journal(url: nil), usageURL: nil)
        let listener = try RemoteProxyListener(proxy: proxy, token: "listener-token", path: root.appendingPathComponent("proxy.sock").path)
        defer { listener.stop() }
        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: listener.path)[.posixPermissions] as? Int)
        XCTAssertEqual(mode & 0o777, 0o600, "only this user can reach the proxy socket")
        func send(_ head: String) throws -> Int {
            let fd = try UnixSocketClient.connect(path: listener.path)
            defer { close(fd) }
            SocketWriter(fd: fd).write(Data(head.utf8))
            return try HTTPRequestReader(source: FileDescriptorSource(fd: fd)).readResponse().status
        }
        XCTAssertEqual(try send("GET /harness/ping HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n"), 401)
        XCTAssertEqual(try send("GET /llm/v1/models HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer listener-token\r\nConnection: close\r\n\r\n"), 403, "an authorized /llm/ request reaches ProxyServer.handle, which has no model key here")
        listener.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: listener.path), "stop removes the socket")
    }

    func testDefaultConfigStaysOnTheLocalBackend() throws {
        XCTAssertEqual(HarnessConfig.default.backend, .local)
        let legacy = try JSONDecoder().decode(HarnessConfig.self, from: Data("{}".utf8))
        XCTAssertFalse(legacy.isRemoteBackend, "a config without backend keys decodes as local")
        XCTAssertEqual(legacy.remoteAgentPort, 8642)
        var settable = HarnessConfig.default
        try settable.set("backend", "remote")
        XCTAssertTrue(settable.isRemoteBackend)
        try settable.set("remoteAgentPort", "9999")
        XCTAssertEqual(settable.remoteAgentPort, 9999)
        try settable.set("backend", "default")
        XCTAssertFalse(settable.isRemoteBackend)
        XCTAssertThrowsError(try settable.set("backend", "ssh"))
        XCTAssertThrowsError(try settable.set("remoteAgentPort", "0"))
        XCTAssertEqual(legacy.remoteProxyPort, 8080)
        try settable.set("remoteProxyPort", "18080")
        XCTAssertEqual(settable.remoteProxyPort, 18080)
        XCTAssertThrowsError(try settable.set("remoteProxyPort", "65536"))
        XCTAssertTrue(SSHTunnelCommand.argv(for: SSHTunnelTarget(mode: .profile(alias: "box", configFile: "")), agentSocket: "/a.sock", remoteAgentPort: 8642, proxySocket: "/p.sock", remoteBindPort: settable.remoteProxyPort).contains("127.0.0.1:18080:/p.sock"))
        try install(config: .default)
        harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.remote-local.\(getpid())"))
        var refusal: Result<Void, Error>?
        harness.bootRemote(timeout: 1) { refusal = $0 }
        XCTAssertTrue(waitFor(2) { refusal != nil }, "the local-config refusal reports through the completion")
        if case let .failure(error) = try XCTUnwrap(refusal, "expected a refusal") {
            XCTAssertTrue("\(error)".contains("remote backend needs"), "the local boot branch keeps its own boot(); got \(error)")
        } else {
            XCTFail("expected the remote boot branch to refuse a local config")
        }
    }

    private func install(config: HarnessConfig) throws {
        try config.save(to: paths.config)
    }

    private func remoteConfig() -> HarnessConfig {
        var config = HarnessConfig.default
        config.backend = .remote
        config.provider = "ollama"
        config.llmBaseURL = "http://127.0.0.1:11434/v1"
        config.model = "llama3"
        return config
    }

    private func assertFailure<T>(_ result: Result<T, HarnessFailure>, _ needle: String, file: StaticString = #filePath, line: UInt = #line) {
        switch result {
        case let .failure(failure):
            XCTAssertTrue(failure.message.contains(needle), "\(failure.message)", file: file, line: line)
        case .success:
            XCTFail("expected a refusal", file: file, line: line)
        }
    }

    private func waitFor(_ timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }
}

final class RemoteSessionFilesTests: XCTestCase {
    func testForgetAllClearsTheMapAndQueuesEveryDelete() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = HarnessPaths(root: root)
        let first = paths.remoteSessions(gateway: "hermes 8642")
        XCTAssertNotEqual(first, paths.remoteSessions(gateway: "other 8642"), "each gateway keeps its own sessions and delete queue")
        let sessions = AgentSessions(url: first, generation: "g")
        sessions.set("s1", for: "chat")
        sessions.register(id: "s0", for: "chat")
        XCTAssertEqual(sessions.forgetAll(), 2)
        XCTAssertNil(sessions.session(for: "chat"))
        let reopened = AgentSessions(url: first, generation: "g")
        XCTAssertNil(reopened.session(for: "chat"))
        XCTAssertEqual(Set(reopened.pendingDeletes), ["s0", "s1"])
        XCTAssertEqual(paths.allRemoteSessions, [first], "the ids and deletes side files are not listed as gateways")
    }

    func testTheGatewayIdentityFollowsTheResolvedSSHDestinationNotTheAlias() {
        var config = HarnessConfig.default
        config.sshMode = .profile
        config.sshProfile = "hermes"
        config.remoteAgentPort = 8643
        let first = Harness.remoteGateway(config, resolved: SSHResolvedProfile(hostname: "10.0.0.1", user: "me", port: 22))
        let second = Harness.remoteGateway(config, resolved: SSHResolvedProfile(hostname: "10.0.0.2", user: "me", port: 22))
        XCTAssertEqual(first, "me@10.0.0.1:22 8643")
        XCTAssertNotEqual(first, second, "one alias on two hosts keeps two session files")
    }
}
