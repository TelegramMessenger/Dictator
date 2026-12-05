import XCTest
@testable import HarnessCore

final class SSHTransportTests: XCTestCase {
    private static func closedPort() -> Int {
        return TestTCP.freePort()
    }

    private var root: URL!
    private var sshDirectory: URL!
    private var journalURL: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/tmp").appendingPathComponent("hssh-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sshDirectory = root.appendingPathComponent(".ssh", isDirectory: true)
        try FileManager.default.createDirectory(at: sshDirectory, withIntermediateDirectories: true)
        journalURL = root.appendingPathComponent("journal.log")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        root = nil
        sshDirectory = nil
        journalURL = nil
    }

    func testAStaleTunnelFromACrashIsKilledButOtherProcessesAreLeftAlone() throws {
        let pidFile = root.appendingPathComponent("remote-tunnel.pid")
        let stale = Process()
        stale.executableURL = URL(fileURLWithPath: SSHPath.openSSH)
        stale.arguments = ["-N", "-F", "/dev/null", "-o", "ProxyCommand=/bin/sleep 30", "--", "stale-host"]
        stale.standardError = FileHandle.nullDevice
        try stale.run()
        defer { stale.terminate() }
        try Data("\(stale.processIdentifier) 1".utf8).write(to: pidFile)
        XCTAssertNil(SSHTunnelSupervisor.killStale(pidFile: pidFile), "a reused pid with another start time is never killed")
        XCTAssertTrue(stale.isRunning)
        try Data(SSHTunnelSupervisor.pidRecord(stale.processIdentifier).utf8).write(to: pidFile)
        XCTAssertEqual(SSHTunnelSupervisor.killStale(pidFile: pidFile), stale.processIdentifier)
        XCTAssertTrue(waitFor(3) { !stale.isRunning }, "the leftover ssh is gone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: pidFile.path))
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/bin/sleep")
        other.arguments = ["30"]
        try other.run()
        defer { other.terminate() }
        try Data(SSHTunnelSupervisor.pidRecord(other.processIdentifier).utf8).write(to: pidFile)
        XCTAssertNil(SSHTunnelSupervisor.killStale(pidFile: pidFile), "a reused pid that isn't ssh is never killed")
        XCTAssertTrue(other.isRunning)
        XCTAssertNil(SSHTunnelSupervisor.killStale(pidFile: pidFile), "no pid file, nothing to do")
    }

    func testNestedIncludeDiscovery() throws {
        try write("Host alpha\n  HostName 10.0.0.1\n\nInclude nested.d/*\n", to: sshDirectory.appendingPathComponent("config"))
        try FileManager.default.createDirectory(at: sshDirectory.appendingPathComponent("nested.d"), withIntermediateDirectories: true)
        try write("Host beta\nHost alpha\n\nInclude deeper.conf\n", to: sshDirectory.appendingPathComponent("nested.d/inner"))
        try write("Include sub/last.conf\nHost gamma\n", to: sshDirectory.appendingPathComponent("deeper.conf"))
        try FileManager.default.createDirectory(at: sshDirectory.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try write("Host delta\n", to: sshDirectory.appendingPathComponent("sub/last.conf"))

        let aliases = SSHProfileDiscovery.aliases(configFile: sshDirectory.appendingPathComponent("config").path, home: root.path)
        XCTAssertEqual(Set(aliases), Set(["alpha", "beta", "gamma", "delta"]), "nested (recursively included) files contribute their aliases")
        XCTAssertEqual(aliases.filter { $0 == "alpha" }.count, 1, "discovery dedupes")
    }

    func testWildcardHostsAreExcludedButManualEntryResolves() throws {
        let config = try write("""
        Host *
          Compression no

        Host web-*
          User www

        Host "alpha two"
          HostName 10.9.9.9

        Host prod
          HostName 10.1.0.1
        """, to: sshDirectory.appendingPathComponent("config"))

        let aliases = SSHProfileDiscovery.aliases(configFile: config.path, home: root.path)
        XCTAssertEqual(Set(aliases), Set(["prod", "alpha two"]), "wildcard patterns are never presented as concrete profiles; quoted aliases tokenize")

        let manual = try SSHProfileResolver.resolve(alias: "web-a", configFile: config.path)
        XCTAssertEqual(manual.user, "www", "an alias not in the discovered list still resolves through ssh -G semantics")
        XCTAssertEqual(manual.hostname, "web-a")
    }

    func testSshGResolvesAnExplicitAlias() throws {
        let config = try write("""
        Host dev
          HostName 10.0.0.5
          User deploy
          Port 2222
          IdentityFile ~/\(root.lastPathComponent)/missing-identity
        """, to: sshDirectory.appendingPathComponent("config"))

        let resolved = try SSHProfileResolver.resolve(alias: "dev", configFile: config.path)
        XCTAssertEqual(resolved.hostname, "10.0.0.5")
        XCTAssertEqual(resolved.user, "deploy")
        XCTAssertEqual(resolved.port, 2222)
        XCTAssertEqual(resolved.identityFiles.count, 1)
    }

    func testProxyDirectivesStayOpaqueAndTheAliasGoesIntoArgv() throws {
        let config = try write("""
        Host jumpy
          HostName 10.2.0.1
          ProxyJump bastion.example.com
          ProxyCommand /usr/bin/nc %h %p
        """, to: sshDirectory.appendingPathComponent("config"))

        let resolved = try SSHProfileResolver.resolve(alias: "jumpy", configFile: config.path)
        XCTAssertEqual(resolved.hostname, "10.2.0.1", "resolution reads the settings we act on and survives executable directives")

        let target = SSHTunnelTarget(mode: .profile(alias: "jumpy", configFile: config.path))
        let arguments = SSHTunnelCommand.argv(for: target, agentSocket: "/tmp/agent.sock", remoteAgentPort: 8642, proxySocket: "/tmp/proxy.sock")
        XCTAssertTrue(arguments.contains("jumpy"), "the ALIAS ITSELF is what the tunnel passes to ssh")
        XCTAssertFalse(arguments.contains { $0.contains("bastion") }, "ProxyJump stays opaque: never expanded into our argv")
        XCTAssertFalse(arguments.contains("/usr/bin/nc"), "ProxyCommand stays opaque")
        XCTAssertTrue(["ControlMaster=no", "ControlPath=none", "ForkAfterAuthentication=no"].allSatisfy(arguments.contains), "the forwards live only in the ssh Dictator supervises, never in a shared master or a forked child")

        let manual = SSHTunnelTarget(mode: .manual(host: "10.0.0.9", user: "", port: 22, identityFile: "", jump: "bastion1,bastion2"))
        let manualArguments = SSHTunnelCommand.argv(for: manual, agentSocket: "/tmp/agent.sock", remoteAgentPort: 8642, proxySocket: "/tmp/proxy.sock")
        let jumpIndex = manualArguments.firstIndex(of: "-J").map { manualArguments.index(after: $0) }
        XCTAssertEqual(jumpIndex.flatMap { manualArguments[safe: $0] }, "bastion1,bastion2", "the jump value is one argument")
    }

    func testMissingIdentityAndClosedPortReportsWithoutCrashing() throws {
        let supervisor = makeSupervisor(target: SSHTunnelTarget(mode: .manual(host: "127.0.0.1", user: "nobody", port: closedPort(), identityFile: root.appendingPathComponent("nonexistent.key").path, jump: "")))
        let events = TunnelEventLog()
        supervisor.onEvent = { events.record($0) }
        try supervisor.start()
        XCTAssertTrue(waitFor(15) { !events.failures.isEmpty }, "the closed loopback port fails the first contact quickly")
        let failure = try XCTUnwrap(events.failures.first)
        XCTAssertTrue([SSHTunnelFailureKind.connect, SSHTunnelFailureKind.auth].contains(failure.kind), "a refused connect is classified auth/connect, got \(failure.kind.rawValue)")
        XCTAssertEqual(failure.exitStatus, 255)
        XCTAssertFalse(failure.detail.isEmpty)
        XCTAssertTrue(waitFor(15) { events.hasReconnect }, "the supervisor keeps reconnecting instead of crashing or stopping")
        supervisor.stop()
        XCTAssertFalse(supervisor.isRunning, "the supervisor stays functional after the failure and stops cleanly")
    }

    func testHostKeyVerificationContractInArgv() throws {
        let config = try write("Host contract\n  HostName 10.3.0.1\n", to: sshDirectory.appendingPathComponent("config"))
        let profile = SSHTunnelTarget(mode: .profile(alias: "contract", configFile: config.path))
        let arguments = SSHTunnelCommand.argv(for: profile, agentSocket: "/tmp/agent.sock", remoteAgentPort: 8642, proxySocket: "/tmp/proxy.sock", hostKeyPolicy: "accept-new")
        let optionPairs = stride(from: 0, to: arguments.count - 1, by: 1).map { (arguments[$0], arguments[$0 + 1]) }
        XCTAssertTrue(optionPairs.contains { $0.0 == "-o" && $0.1 == "StrictHostKeyChecking=accept-new" }, "first contact is trust-on-first-use")
        XCTAssertFalse(arguments.contains("StrictHostKeyChecking=no"), "host key verification is never disabled")
        XCTAssertFalse(arguments.contains { $0.contains("UserKnownHostsFile") }, "the user's own known_hosts pins are never redirected")

        let plain = SSHTunnelCommand.argv(for: profile, agentSocket: "/tmp/agent.sock", remoteAgentPort: 8642, proxySocket: "/tmp/proxy.sock")
        XCTAssertFalse(plain.contains { $0.hasPrefix("StrictHostKeyChecking") }, "without a policy ssh keeps the user's own setting")
    }

    func testStrictHostKeyCheckingFollowsTheResolvedSetting() throws {
        let config = try write("Host pinned\n  HostName 10.3.0.1\n  StrictHostKeyChecking yes\nHost fresh\n  HostName 10.3.0.2\n", to: sshDirectory.appendingPathComponent("config"))
        XCTAssertEqual(try SSHProfileResolver.resolve(alias: "pinned", configFile: config.path).strictHostKeyChecking, "true")
        XCTAssertEqual(try SSHProfileResolver.resolve(alias: "fresh", configFile: config.path).strictHostKeyChecking, "ask")
    }

    func testHostKeyPolicyIsResolvedWithTheTunnelsOwnArguments() throws {
        let config = try write("Match sessiontype none\n  StrictHostKeyChecking yes\nHost tunnels\n  HostName 10.3.0.3\n", to: sshDirectory.appendingPathComponent("config"))
        let target = SSHTunnelTarget(mode: .profile(alias: "tunnels", configFile: config.path))
        let arguments = SSHTunnelCommand.argv(for: target, agentSocket: "/tmp/agent.sock", remoteAgentPort: 8642, proxySocket: "/tmp/proxy.sock")
        XCTAssertEqual(try SSHProfileResolver.resolve(arguments: arguments).strictHostKeyChecking, "true", "a Match sessiontype rule for -N tunnels is never replaced by accept-new")
    }

    func testManualModeResolvesTheHostKeyPolicyWithItsOwnUserAndPort() throws {
        let config = try write("Match user ops\n  StrictHostKeyChecking yes\n", to: sshDirectory.appendingPathComponent("config"))
        let options = SSHTunnelCommand.manualOptions(user: "ops", port: 2222, identityFile: "", jump: "")
        let resolved = try SSHProfileResolver.resolve(alias: "10.3.0.9", configFile: config.path, options: options)
        XCTAssertEqual(resolved.strictHostKeyChecking, "true", "a stricter Match user rule is never replaced by accept-new")
        XCTAssertEqual(resolved.port, 2222)
    }

    func testDestinationIsAfterTheForwardsBehindDoubleDash() throws {
        let manual = SSHTunnelTarget(mode: .manual(host: "10.3.0.2", user: "bob", port: 22, identityFile: "", jump: ""))
        let arguments = SSHTunnelCommand.argv(for: manual, agentSocket: "/tmp/agent.sock", remoteAgentPort: 8642, proxySocket: "/tmp/proxy.sock")
        XCTAssertEqual(Array(arguments.suffix(2)), ["--", "10.3.0.2"])
        XCTAssertLessThan(try XCTUnwrap(arguments.firstIndex(of: "-L")), arguments.count - 2)
        XCTAssertLessThan(try XCTUnwrap(arguments.firstIndex(of: "-R")), arguments.count - 2)
        let profile = SSHTunnelCommand.argv(for: SSHTunnelTarget(mode: .profile(alias: "dev", configFile: "")), agentSocket: "/tmp/agent.sock", remoteAgentPort: 8642, proxySocket: "/tmp/proxy.sock")
        XCTAssertEqual(Array(profile.suffix(2)), ["--", "dev"])
    }

    func testDashLeadingSSHValuesAreRejected() throws {
        var config = HarnessConfig.default
        for key in ["sshHost", "sshProfile", "sshUser", "sshJump"] {
            XCTAssertThrowsError(try config.set(key, "-oProxyCommand=touch /tmp/hssh-marker-dash"), key)
        }
        config.sshMode = .manual
        config.sshHost = "-oProxyCommand=touch /tmp/hssh-marker-dash"
        XCTAssertThrowsError(try SSHTunnelTarget.from(config: config), "a hand-edited config file is refused at target construction")
        XCTAssertNoThrow(try config.set("sshHost", "10.0.0.1"))
    }

    func testSupervisorDoesNotBlockOnStopAndLeavesNoOrphan() throws {
        let supervisor = makeSupervisor(target: SSHTunnelTarget(mode: .manual(host: "192.0.2.1", user: "", port: 22, identityFile: "", jump: "")))
        try supervisor.start()
        let marker = "\(supervisor.agentSocket):"
        XCTAssertTrue(waitFor(5) { sshChildProcesses(matching: marker) == 1 })
        let started = Date()
        supervisor.stop()
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "stop returns without waiting for the process")
        XCTAssertTrue(waitFor(10) { sshChildProcesses(matching: marker) == 0 })
        Thread.sleep(forTimeInterval: 2.5)
        XCTAssertEqual(sshChildProcesses(matching: marker), 0, "a reconnect timer never resurrects a stopped tunnel")
    }

    func testForwardingFailureClassificationAndRedaction() throws {
        let arguments = SSHTunnelCommand.argv(for: SSHTunnelTarget(mode: .manual(host: "127.0.0.1", user: "", port: 22, identityFile: "", jump: "")), agentSocket: "/tmp/agent.sock", remoteAgentPort: 8642, proxySocket: "/tmp/proxy.sock")
        let pairs = stride(from: 0, to: arguments.count - 1, by: 1).map { (arguments[$0], arguments[$0 + 1]) }
        XCTAssertTrue(pairs.contains { $0.0 == "-o" && $0.1 == "ExitOnForwardFailure=yes" }, "a refused bind exits non-zero instead of staying silent")

        XCTAssertEqual(SSHTunnelFailureClassifier.classify(exitStatus: 255, stderrTail: "Warning: remote port forwarding failed for listening port 8080"), .forwarding)
        XCTAssertEqual(SSHTunnelFailureClassifier.classify(exitStatus: 255, stderrTail: "bind: Address already in use"), .forwarding)
        XCTAssertEqual(SSHTunnelFailureClassifier.classify(exitStatus: 255, stderrTail: "Permission denied (publickey)"), .auth)
        XCTAssertEqual(SSHTunnelFailureClassifier.classify(exitStatus: 255, stderrTail: "ssh: connect to host 127.0.0.1 port 22: Connection refused"), .connect)
        XCTAssertEqual(SSHTunnelFailureClassifier.classify(exitStatus: 255, stderrTail: "REMOTE HOST IDENTIFICATION HAS CHANGED"), .hostKey)
        XCTAssertEqual(SSHTunnelFailureClassifier.classify(exitStatus: 255, stderrTail: ""), .unknown)

        let redacted = SSHTunnelLog.redacted("Enter passphrase for key '/tmp/key': hunter2\nconnected", hiding: ["hunter2"])
        XCTAssertFalse(redacted.contains("hunter2"), "prompt lines and registered secrets never reach the journal")
        XCTAssertTrue(redacted.contains(SSHTunnelLog.promptNote))
        XCTAssertTrue(redacted.contains("connected"))
    }

    func testSingleSupervisorAndCleanStop() throws {
        let supervisor = makeSupervisor(target: SSHTunnelTarget(mode: .manual(host: "192.0.2.1", user: "", port: 22, identityFile: "", jump: "")))
        try supervisor.start()
        XCTAssertThrowsError(try supervisor.start(), "a second start is refused: one supervised instance, never spawned twice")
        let marker = "\(supervisor.agentSocket):"
        XCTAssertTrue(waitFor(5) { sshChildProcesses(matching: marker) == 1 }, "exactly one ssh child carries the tunnel's argv")
        supervisor.stop()
        XCTAssertTrue(waitFor(10) { sshChildProcesses(matching: marker) == 0 }, "stop kills the process; no orphan survives")
        XCTAssertFalse(supervisor.isRunning)
    }

    func testModeBValuesStaySingleArguments() throws {
        let hostileHost = "127.0.0.1; rm -rf /tmp/hssh-marker-x10"
        let hostileUser = "u; $(touch /tmp/hssh-marker-x10)"
        let hostileJump = "j; `touch /tmp/hssh-marker-x10`"
        let target = SSHTunnelTarget(mode: .manual(host: hostileHost, user: hostileUser, port: SSHTransportTests.closedPort(), identityFile: "", jump: hostileJump))
        let arguments = SSHTunnelCommand.argv(for: target, agentSocket: "/tmp/agent.sock", remoteAgentPort: 8642, proxySocket: "/tmp/proxy.sock")
        XCTAssertTrue(arguments.contains(hostileHost), "the hostile host value is ONE argv element")
        XCTAssertTrue(arguments.contains(hostileUser), "the hostile user value is ONE argv element")
        XCTAssertTrue(arguments.contains(hostileJump), "the hostile jump value is ONE argv element")
        XCTAssertFalse(arguments.contains { $0 == "-c" || $0.hasPrefix("/bin/") }, "no shell is ever in the argv")
        XCTAssertTrue(arguments.contains("-N"), "still the non-executing ssh invocation")

        let supervisor = makeSupervisor(target: target)
        let events = TunnelEventLog()
        supervisor.onEvent = { events.record($0) }
        try supervisor.start()
        XCTAssertTrue(waitFor(15) { !events.failures.isEmpty })
        supervisor.stop()
        XCTAssertTrue(waitFor(5) { sshChildProcesses(matching: hostileHost) == 0 })
        XCTAssertFalse(FileManager.default.fileExists(atPath: "/tmp/hssh-marker-x10"), "the shell payload never executed")
    }

    func testTcpNoDelayNoiseNeverBecomesTheFailureDetail() {
        XCTAssertEqual(SSHTunnelLog.withoutNoise("setsockopt TCP_NODELAY: Operation not supported on socket\nsetsockopt TCP_NODELAY: Operation not supported on socket\n"), "")
        XCTAssertEqual(SSHTunnelLog.withoutNoise("setsockopt TCP_NODELAY: Operation not supported on socket\nError: remote port forwarding failed for listen port 8080\n"), "Error: remote port forwarding failed for listen port 8080")
    }

    func testCredentialRedaction() throws {
        let marker = "DICTATOR-TEST-PRIVATE-KEY-MARKER"
        try write("-----BEGIN OPENSSH PRIVATE KEY-----\n\(marker)\n-----END OPENSSH PRIVATE KEY-----\n", to: root.appendingPathComponent("dummy.key"))
        let supervisor = makeSupervisor(target: SSHTunnelTarget(mode: .manual(host: "127.0.0.1", user: "", port: closedPort(), identityFile: root.appendingPathComponent("dummy.key").path, jump: "")))
        let events = TunnelEventLog()
        supervisor.onEvent = { events.record($0) }
        try supervisor.start()
        XCTAssertTrue(waitFor(15) { !events.failures.isEmpty })
        supervisor.stop()
        XCTAssertTrue(waitFor(5) { self.journalText().contains("the SSH tunnel process exited") }, "the journal carries the exit report")
        let logged = journalText()
        XCTAssertFalse(logged.contains(marker), "the private key's contents never appear in the journal")
        XCTAssertTrue(logged.contains(root.appendingPathComponent("dummy.key").path), "the identity PATH may appear; the material may not")
        XCTAssertEqual(SSHTunnelLog.redacted("token \(marker) tail", hiding: [marker]), "token <redacted> tail")
    }

    func testRefreshPicksUpChangedConfig() throws {
        let config = try write("Host alpha\n  HostName 10.0.0.1\n", to: sshDirectory.appendingPathComponent("config"))
        XCTAssertEqual(SSHProfileDiscovery.aliases(configFile: config.path, home: root.path), ["alpha"])
        try write("Host alpha\n  HostName 10.0.0.1\nHost beta\n  HostName 10.0.0.2\n", to: config)
        XCTAssertEqual(SSHProfileDiscovery.aliases(configFile: config.path, home: root.path), ["alpha", "beta"], "refresh is a plain re-parse of the same file")
    }

    func testRemoteBootThroughTheTunnelReachesTheGateway() throws {
        let gateway = try FakeRemoteGateway()
        defer { gateway.stop() }
        guard let sshd = try TunnelTestSSHD.spawn(root: root, journal: Journal(url: journalURL)) else {
            throw XCTSkip("no spawnable sshd here (macOS's Remote Login sshd is off limits for tests); the live -L and -R directions are covered on Linux CI where an isolated sshd can be spawned")
        }
        defer { sshd.process.terminate() }
        var config = try sshConfig(port: sshd.port)
        let bridgePort = TestTCP.freePort()
        let bridge = Process()
        bridge.executableURL = URL(fileURLWithPath: SSHPath.openSSH)
        bridge.arguments = ["-F", config.sshConfigFile, "-N", "-o", "ExitOnForwardFailure=yes", "-o", "StrictHostKeyChecking=accept-new", "-L", "127.0.0.1:\(bridgePort):\(gateway.path)", "--", "tunnelgate"]
        bridge.standardOutput = FileHandle.nullDevice
        bridge.standardError = FileHandle.nullDevice
        try bridge.run()
        defer { bridge.terminate() }
        XCTAssertTrue(waitFor(10) { TestTCP.connects(bridgePort) }, "the fake gateway is reachable over TCP on the sshd host")
        config.remoteAgentPort = bridgePort
        let reversePort = SSHTransportTests.closedPort()
        config.remoteProxyPort = reversePort
        try install(config)
        let home = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let paths = HarnessPaths(root: home)
        let harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.ssh-tunnel.\(getpid())"))
        let credentials = RemoteProxyAuthTests.memoryCredentials().credentials
        harness.remoteCredentials = credentials
        let proxyToken = try credentials.load().proxyToken
        let authorizedPing = Data("GET /harness/ping HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer \(proxyToken)\r\nConnection: close\r\n\r\n".utf8)
        defer { harness.stop() }
        var outcome: Result<Void, Error>?
        harness.bootRemote(timeout: 40) { result in
            outcome = result
        }
        XCTAssertTrue(waitFor(45) { harness.phase == .ready && outcome == nil }, "the boot reaches the gateway THROUGH the tunnel, got \(harness.phase)")
        XCTAssertTrue(waitFor(5) { !gateway.requests.isEmpty })
        let health = try XCTUnwrap(gateway.requests.first { $0.path == AgentLink.authenticatedHealthPath && $0.method == "GET" })
        XCTAssertTrue(health.header("Authorization")?.hasPrefix("Bearer ") == true, "the per-boot key still rides on the probes")

        Journal(url: journalURL).log("tunnel-test", "before the hops: tunnel running=\(harness.remoteTunnel?.isRunning ?? false), sshd running=\(sshd.process.isRunning), listener=\(harness.remoteListener != nil)")
        let direct = try UnixSocketClient.connect(path: try XCTUnwrap(harness.remoteListener).path)
        SocketWriter(fd: direct).write(authorizedPing)
        let directResponse = try HTTPRequestReader(source: FileDescriptorSource(fd: direct)).readResponse()
        close(direct)
        XCTAssertEqual(directResponse.status, 404, "hop 1: the token is accepted and non-/llm/ routes stay closed in remote mode")

        var status: Int?
        let pingDeadline = Date().addingTimeInterval(15)
        while status != 404 && Date() < pingDeadline {
            status = TestTCP.status(port: reversePort, path: "/harness/ping", token: proxyToken)
            if status != 404 {
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        XCTAssertEqual(status, 404, "the reverse forward lands on the Mac's proxy socket")
        XCTAssertEqual(TestTCP.status(port: reversePort, path: "/harness/ping", token: nil), 401, "the remote side cannot use the proxy without the token")

        harness.stop()
        XCTAssertTrue(waitFor(10) { harness.remoteTunnel == nil && harness.remoteListener == nil && sshChildProcesses(matching: "\(paths.root.path)/remote-agent-") == 0 }, "stop tears the tunnel down with the session; no ssh orphan")
        if case .success = try XCTUnwrap(outcome) {} else {
            XCTFail("expected the stop to report success through the completion")
        }
    }

    func testHostKeyMismatchIsRefused() throws {
        guard let sshd = try TunnelTestSSHD.spawn(root: root, journal: Journal(url: journalURL)) else {
            throw XCTSkip("no spawnable sshd here (macOS's Remote Login sshd is off limits for tests); the live refusal is covered on Linux CI where an isolated sshd can be spawned")
        }
        defer { sshd.process.terminate() }
        let config = try sshConfig(port: sshd.port)
        try install(config)
        try runKeygen(into: sshDirectory.appendingPathComponent("wrong-host-key").path)
        let wrongKey = try String(contentsOf: sshDirectory.appendingPathComponent("wrong-host-key.pub"), encoding: .utf8)
        try write("[127.0.0.1]:\(sshd.port) \(wrongKey)", to: sshDirectory.appendingPathComponent("known_hosts"))
        let home = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let paths = HarnessPaths(root: home)
        let harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.ssh-mismatch.\(getpid())"))
        harness.remoteCredentials = RemoteProxyAuthTests.memoryCredentials().credentials
        var outcome: Result<Void, Error>?
        harness.bootRemote(timeout: 20) { result in
            outcome = result
        }
        XCTAssertTrue(waitFor(25) { harness.phase == .failed && outcome != nil }, "the mismatched host key fails the boot, got \(harness.phase)")
        if case let .failure(error) = try XCTUnwrap(outcome) {
            XCTAssertTrue((error as? HarnessFailure)?.message.lowercased().contains("host key") == true, "the refusal surfaces the host-key message, got \(error)")
        } else {
            XCTFail("expected the boot completion to fail")
        }
        XCTAssertNil(harness.machine)
        XCTAssertTrue(waitFor(5) { sshChildProcesses(matching: "-F \(config.sshConfigFile)") == 0 }, "no ssh child survives the failed boot")
    }

    private func runKeygen(into path: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        process.arguments = ["-q", "-t", "ed25519", "-N", "", "-f", path, "-C", "mismatch-fixture"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw XCTSkip("ssh-keygen unavailable for the mismatch fixture")
        }
    }

    private func waitFor(_ timeout: TimeInterval, _ condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    private func closedPort() -> Int {
        return TestTCP.freePort()
    }

    private func write(_ text: String, to url: URL) throws -> URL {
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @discardableResult
    private func install(_ config: HarnessConfig) throws -> HarnessConfig {
        let home = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try config.save(to: HarnessPaths(root: home).config)
        return config
    }

    private func sshConfig(port: Int) throws -> HarnessConfig {
        var config = remoteConfig()
        config.sshMode = .profile
        config.sshProfile = "tunnelgate"
        config.sshConfigFile = sshDirectory.appendingPathComponent("config").path
        let fixture = """
        Host tunnelgate
          HostName 127.0.0.1
          User \(NSUserName())
          Port \(port)
          IdentityFile \(root.appendingPathComponent("ssh", isDirectory: true).appendingPathComponent("client").path)
          IdentitiesOnly yes
          UserKnownHostsFile \(sshDirectory.appendingPathComponent("known_hosts").path)
        """
        try fixture.write(to: URL(fileURLWithPath: config.sshConfigFile), atomically: true, encoding: .utf8)
        return config
    }

    private func remoteConfig() -> HarnessConfig {
        var config = HarnessConfig.default
        config.backend = .remote
        config.remoteAgentPort = 8642
        config.provider = "ollama"
        config.llmBaseURL = "http://127.0.0.1:11434/v1"
        config.model = "llama3"
        return config
    }

    private func makeSupervisor(target: SSHTunnelTarget) -> SSHTunnelSupervisor {
        return SSHTunnelSupervisor(target: target, remoteAgentPort: 8642, agentSocket: root.appendingPathComponent("agent-\(UUID().uuidString.prefix(4)).sock").path, proxySocket: root.appendingPathComponent("proxy.sock").path, journal: Journal(url: journalURL))
    }

    private func journalText() -> String {
        return (try? String(contentsOf: journalURL, encoding: .utf8)) ?? ""
    }
}

private func sshChildProcesses(matching marker: String) -> Int {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/ps")
    process.arguments = ["-axww", "-o", "command="]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else {
        return 0
    }
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    return text.split(separator: "\n").filter { $0.hasPrefix(SSHPath.openSSH + " ") && $0.contains(marker) }.count
}

private final class TunnelEventLog {
    private let lock = NSLock()
    private var items: [SSHTunnelSupervisor.Event] = []

    func record(_ event: SSHTunnelSupervisor.Event) {
        lock.lock()
        items.append(event)
        lock.unlock()
    }

    var failures: [SSHTunnelReport] {
        return items.compactMap { event in
            if case let .failed(report) = event {
                return report
            }
            return nil
        }
    }

    var hasReconnect: Bool {
        return items.contains { event in
            if case .reconnecting = event {
                return true
            }
            return false
        }
    }
}

private enum TunnelTestSSHD {
    struct Instance {
        let process: Process
        let port: Int
    }

    static func spawn(root: URL, journal: Journal) throws -> Instance? {
        guard let binary = ["/usr/sbin/sshd"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }
        let sshDirectory = root.appendingPathComponent("ssh", isDirectory: true)
        try FileManager.default.createDirectory(at: sshDirectory, withIntermediateDirectories: true)
        let hostKey = sshDirectory.appendingPathComponent("sshd_host").path
        let clientKey = sshDirectory.appendingPathComponent("client").path
        guard run(binary: "/usr/bin/ssh-keygen", arguments: ["-q", "-t", "ed25519", "-N", "", "-f", hostKey, "-C", "tunnel-test"], journal: journal),
              run(binary: "/usr/bin/ssh-keygen", arguments: ["-q", "-t", "ed25519", "-N", "", "-f", clientKey, "-C", "tunnel-test-client"], journal: journal),
              let publicKey = try? String(contentsOfFile: clientKey + ".pub", encoding: .utf8) else {
            return nil
        }
        try publicKey.write(to: sshDirectory.appendingPathComponent("authorized_keys"), atomically: true, encoding: .utf8)
        for path in [hostKey, clientKey] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
        var lines = [
            "ListenAddress 127.0.0.1",
            "HostKey \(hostKey)",
            "AuthorizedKeysFile \(sshDirectory.appendingPathComponent("authorized_keys").path)",
            "PidFile \(root.appendingPathComponent("sshd.pid").path)",
            "PasswordAuthentication no",
            "PubkeyAuthentication yes",
            "StrictModes no",
            "LogLevel ERROR",
        ]
        #if os(Linux)
        lines.append("UsePAM no")
        #endif
        for _ in 0..<3 {
            let port = TestTCP.freePort()
            var attempt = lines
            attempt.insert("Port \(port)", at: 0)
            let configURL = sshDirectory.appendingPathComponent("sshd_config")
            try attempt.joined(separator: "\n").write(to: configURL, atomically: true, encoding: .utf8)
            let spawned = Process()
            spawned.executableURL = URL(fileURLWithPath: binary)
            spawned.arguments = ["-D", "-e", "-f", configURL.path]
            spawned.standardOutput = FileHandle.nullDevice
            let sshdErrors = Pipe()
            spawned.standardError = sshdErrors.fileHandleForWriting
            do {
                try spawned.run()
            } catch {
                journal.log("tunnel-test", "sshd could not spawn: \(error)")
                return nil
            }
            sshdErrors.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                journal.log("tunnel-test", "sshd stderr: \(String(decoding: data, as: UTF8.self).prefix(200))")
            }
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline {
                guard spawned.isRunning else {
                    break
                }
                if connects(port) {
                    return Instance(process: spawned, port: port)
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
            if spawned.isRunning {
                spawned.terminate()
            }
        }
        journal.log("tunnel-test", "no isolated sshd could be started on this machine")
        return nil
    }

    private static func run(binary: String, arguments: [String], journal: Journal) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: binary) else {
            return false
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            journal.log("tunnel-test", "key generation failed: \(text)")
        }
        return process.terminationStatus == 0
    }

    static func connects(_ port: Int) -> Bool {
        return TestTCP.connects(port)
    }
}

extension Array {
    subscript(safe index: Index) -> Element? {
        return indices.contains(index) ? self[index] : nil
    }
}
