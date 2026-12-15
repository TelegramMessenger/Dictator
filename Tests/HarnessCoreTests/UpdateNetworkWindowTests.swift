import XCTest
@testable import HarnessCore

private final class UnitUpdateDriver: AgentUpdateDriver {
    let guardian: InjectionGuard
    var updateExit: String? = "0"
    var startFails = false
    var unitSupported = true
    private(set) var events: [String] = []
    private(set) var unitCommands: [String] = []
    private(set) var windowOpenWhilePolling: [Bool] = []
    private var updated = false

    init(guardian: InjectionGuard) {
        self.guardian = guardian
    }

    var blocker: String? { nil }
    var isIdle: Bool { true }
    func hasRoom() -> Bool { true }

    func stopVM() -> Result<Void, HarnessFailure> {
        events.append("stop")
        return .success(())
    }

    func startVM() -> Result<Void, HarnessFailure> {
        events.append("start")
        return .success(())
    }

    func makeRestorePoint() -> Result<Void, HarnessFailure> { .success(()) }

    func restoreRestorePoint() -> Result<Void, HarnessFailure> {
        events.append("restore")
        updated = false
        return .success(())
    }

    func finishUpdate() -> Result<Void, HarnessFailure> { .success(()) }

    func run(_ command: String, timeout: Int) -> Result<VMCommandResult, HarnessFailure> {
        if command == HermesInstaller.probeCommand {
            let version = updated ? "v0.22.7" : "v0.22.6"
            return .success(VMCommandResult(code: 0, seconds: 0, output: "tag=\(version)\nline=Hermes Agent \(version)\nservers-begin\nharness\nservers-end\n"))
        }
        if command == AgentUpdater.networkWait {
            events.append("network wait")
        } else if command.contains("setsid bash -c") {
            events.append("legacy launch")
        } else if command == AgentUpdater.prepareCommand {
            events.append("prepare")
        } else if command.contains(AgentUpdatePoll.marker) {
            windowOpenWhilePolling.append(guardian.isUpdateWindowOpen)
            updated = updateExit == "0"
            return .success(VMCommandResult(code: 0, seconds: 0, output: AgentUpdatePoll(code: updateExit ?? "").guestReply))
        }
        return .success(VMCommandResult(code: 0, seconds: 0, output: ""))
    }

    func smokeTurn() -> Result<Void, HarnessFailure> { .success(()) }
    func pause(_ seconds: TimeInterval) {}
    func log(_ text: String) {}

    func startUpdateCommand(_ command: String) -> Result<Bool, HarnessFailure> {
        guard unitSupported else {
            return .success(false)
        }
        events.append("unit")
        unitCommands.append(command)
        return startFails ? .failure(HarnessFailure("systemd-run failed")) : .success(true)
    }

    func updateNetwork(open: Bool) {
        events.append(open ? "window open" : "window closed")
        if open {
            guardian.openUpdateWindow()
        } else {
            guardian.closeUpdateWindow()
        }
    }
}

final class UpdateNetworkWindowTests: XCTestCase {
    private let release = HermesRelease(tag: "v0.22.7", commit: "b200f5bc60e31588ba2cb60e288029c4a54ba5fa", url: "https://github.com/NousResearch/hermes-agent/releases/tag/v0.22.7")
    private let updateHosts = ["github.com", "codeload.github.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com", "raw.githubusercontent.com", "nodejs.org", "registry.npmjs.org", "hermes-assets.nousresearch.com", "pypi.org", "files.pythonhosted.org"]

    private func updateProgram(_ label: String) -> EgressProcess {
        var process = EgressProcess(window: InjectionGuard.ambiguousWindow, known: true, label: label, live: true)
        process.update = true
        return process
    }

    private func taintedGuard(asked: @escaping (GuardApproval) -> Void, lines: @escaping (String) -> Void) -> InjectionGuard {
        let guardian = InjectionGuard()
        guardian.ask = { approval in
            asked(approval)
            return false
        }
        guardian.log = lines
        guardian.noteOutside("chat", privateData: true, because: "telegram/read_messages")
        return guardian
    }

    func testTheAllowlistIsExactlyTheHostsAnUpdateUses() {
        XCTAssertEqual(InjectionGuard.updateHosts, Set(updateHosts))
        XCTAssertFalse(InjectionGuard.updateHosts.contains("api.github.com"), "GitHub's API takes uploads and isn't needed when the release commit is known")
        XCTAssertFalse(InjectionGuard.updateHosts.contains("gist.github.com"))
    }

    func testAUserStartedUpdateReachesItsHostsAndTheirAddressesWithoutAsking() {
        var asked: [String] = []
        var lines: [String] = []
        let guardian = taintedGuard(asked: { asked.append($0.key) }, lines: { lines.append($0) })
        guardian.openUpdateWindow()
        let git = updateProgram("git-remote-https origin")
        let installer = updateProgram("python3 hermes")
        for host in updateHosts {
            XCTAssertTrue(guardian.egress(host: host, port: 53, dns: true, running: [], process: git), "the update's own lookup of \(host) isn't refused")
            XCTAssertTrue(guardian.egress(host: host, port: 443, dns: false, running: [], process: installer), "and it connects to \(host)")
            XCTAssertTrue(guardian.egress(host: host.uppercased() + ".", port: 443, dns: false, running: ["chat"], process: installer), "a tainted chat running elsewhere doesn't hold the update")
        }
        guardian.noteResolved("github.com", addresses: ["140.82.121.3"])
        guardian.noteResolved("raw.githubusercontent.com.", addresses: ["185.199.110.133", "185.199.111.133"])
        XCTAssertTrue(guardian.egress(host: "140.82.121.3", port: 443, dns: false, running: [], process: git), "an address a listed host resolved to needs no question with nothing to decide on")
        XCTAssertTrue(guardian.egress(host: "185.199.111.133", port: 443, dns: false, running: [], process: installer))
        XCTAssertEqual(asked, [], "a whole update sequence gets no prompts")
        for host in updateHosts + ["140.82.121.3", "185.199.111.133"] {
            XCTAssertEqual(lines.filter { $0.contains("update reached \(host) without asking") }.count, 1, "\(host) is journaled once, as the update's: \(lines)")
        }
        XCTAssertFalse(lines.contains { $0.contains("refused") || $0.contains("blocked") }, "\(lines)")
    }

    func testAnUnlistedHostDuringTheUpdateStillGoesThroughTheGuard() {
        var asked: [String] = []
        var lines: [String] = []
        let guardian = taintedGuard(asked: { asked.append($0.key) }, lines: { lines.append($0) })
        guardian.openUpdateWindow()
        let installer = updateProgram("python3 hermes")
        XCTAssertFalse(guardian.egress(host: "example.org", port: 443, dns: false, running: [], process: installer))
        XCTAssertFalse(guardian.egress(host: "api.github.com", port: 443, dns: false, running: [], process: installer))
        XCTAssertFalse(guardian.egress(host: "gist.github.com", port: 443, dns: false, running: [], process: installer), "a listed host's subdomain isn't listed")
        XCTAssertFalse(guardian.egress(host: "203.0.113.7", port: 443, dns: false, running: [], process: installer), "an address no listed host resolved to is asked about")
        guardian.noteResolved("evil.example", addresses: ["203.0.113.8"])
        XCTAssertFalse(guardian.egress(host: "203.0.113.8", port: 443, dns: false, running: [], process: installer), "an unlisted name's addresses aren't the update's")
        XCTAssertEqual(asked, ["example.org", "api.github.com", "gist.github.com", "203.0.113.7", "203.0.113.8"])
        XCTAssertFalse(guardian.egress(host: "192.168.1.10", port: 443, dns: false, running: [], process: installer), "the local network stays closed")

        var cleanAsked: [String] = []
        let clean = InjectionGuard()
        clean.ask = { approval in
            cleanAsked.append(approval.key)
            return false
        }
        clean.openUpdateWindow()
        var windowless = updateProgram("python3 hermes")
        windowless.window = ""
        windowless.outside = true
        windowless.live = false
        XCTAssertTrue(clean.egress(host: "nodejs.org", port: 443, dns: false, running: [], process: windowless))
        XCTAssertFalse(clean.egress(host: "example.org", port: 443, dns: false, running: [], process: windowless), "with no window open the update isn't an outside program that may reach anything")
        XCTAssertEqual(cleanAsked, ["example.org"])
    }

    func testTheAgentsOwnCallsNeverUseTheUpdateAllowance() {
        var asked: [String] = []
        var lines: [String] = []
        let guardian = taintedGuard(asked: { asked.append($0.key) }, lines: { lines.append($0) })
        guardian.openUpdateWindow()
        guardian.noteResolved("github.com", addresses: ["140.82.121.3"])
        let agentTool = EgressProcess(window: InjectionGuard.ambiguousWindow, known: true, label: "curl https://github.com", live: true)
        var unknownProgram = EgressProcess(window: "", known: false, label: "", live: true)
        unknownProgram.update = true
        for process in [agentTool, unknownProgram] {
            XCTAssertFalse(guardian.egress(host: "github.com", port: 443, dns: false, running: [], process: process))
            XCTAssertFalse(guardian.egress(host: "nodejs.org", port: 443, dns: false, running: [], process: process))
            XCTAssertFalse(guardian.egress(host: "140.82.121.3", port: 443, dns: false, running: [], process: process))
            XCTAssertFalse(guardian.egress(host: "hermes-assets.nousresearch.com", port: 443, dns: false, running: [], process: process), "Hermes's own background requests stay blocked")
        }
        XCTAssertFalse(guardian.egress(host: "nodejs.org", port: 443, dns: false, running: ["chat"], process: nil), "a relay that can't say who called gets the usual guard")
        XCTAssertEqual(Set(asked), ["github.com", "nodejs.org", "140.82.121.3"], "the agent is asked about like before the update started")
        XCTAssertEqual(asked.filter { $0 == "nodejs.org" }.count, 2, "the tainted chat's own request is its own question")
        XCTAssertFalse(lines.contains { $0.contains("update reached") }, "\(lines)")
    }

    func testAnUpdateHostAskedForOutsideTheUpdateSaysAnUpdateIsRunning() {
        var asked: [GuardApproval] = []
        let guardian = taintedGuard(asked: { asked.append($0) }, lines: { _ in })
        let agentTool = EgressProcess(window: InjectionGuard.ambiguousWindow, known: true, label: "npm install", live: true)
        guardian.openUpdateWindow()
        XCTAssertFalse(guardian.egress(host: "registry.npmjs.org", port: 443, dns: false, running: [], process: agentTool))
        XCTAssertFalse(guardian.egress(host: "example.org", port: 443, dns: false, running: [], process: agentTool))
        XCTAssertEqual(asked.map(\.key), ["registry.npmjs.org", "example.org"])
        XCTAssertTrue(asked[0].text.hasPrefix(CoreL10n.tr("injectionGuard.confirm.network.update", CoreL10n.argument("registry.npmjs.org"))), asked[0].text)
        XCTAssertFalse(asked[1].text.contains(CoreL10n.tr("injectionGuard.confirm.network.update", CoreL10n.argument("example.org"))), "only the update's own hosts get the note")
        guardian.closeUpdateWindow()
        asked.removeAll()
        XCTAssertFalse(guardian.egress(host: "nodejs.org", port: 443, dns: false, running: [], process: agentTool))
        XCTAssertFalse(asked.first?.text.contains(CoreL10n.tr("injectionGuard.confirm.network.update", CoreL10n.argument("nodejs.org"))) ?? true, "no note once the update is over")
    }

    func testOutsideAnUpdateNothingChanges() {
        var plainAsked: [String] = []
        var flaggedAsked: [String] = []
        let plain = taintedGuard(asked: { plainAsked.append($0.key) }, lines: { _ in })
        let flagged = taintedGuard(asked: { flaggedAsked.append($0.key) }, lines: { _ in })
        let ordinary = EgressProcess(window: InjectionGuard.ambiguousWindow, known: true, label: "python3 hermes", live: true)
        let leftover = updateProgram("python3 hermes")
        flagged.noteResolved("github.com", addresses: ["140.82.121.3"])
        for host in ["github.com", "nodejs.org", "registry.npmjs.org", "hermes-assets.nousresearch.com", "140.82.121.3", "example.org"] {
            XCTAssertEqual(flagged.egress(host: host, port: 443, dns: false, running: [], process: leftover), plain.egress(host: host, port: 443, dns: false, running: [], process: ordinary), host)
        }
        XCTAssertEqual(flaggedAsked, plainAsked)
        XCTAssertFalse(flaggedAsked.isEmpty)
        flagged.openUpdateWindow()
        XCTAssertFalse(flagged.egress(host: "140.82.121.3", port: 443, dns: false, running: [], process: leftover), "addresses looked up before the update don't count for it")
    }

    func testTheWindowClosesAndForgetsItsAddresses() {
        var asked: [String] = []
        let guardian = taintedGuard(asked: { asked.append($0.key) }, lines: { _ in })
        let installer = updateProgram("python3 hermes")
        guardian.openUpdateWindow()
        guardian.noteResolved("nodejs.org", addresses: ["104.20.22.46"])
        XCTAssertTrue(guardian.egress(host: "nodejs.org", port: 443, dns: false, running: [], process: installer))
        XCTAssertTrue(guardian.egress(host: "104.20.22.46", port: 443, dns: false, running: [], process: installer))
        guardian.closeUpdateWindow()
        XCTAssertFalse(guardian.isUpdateWindowOpen)
        XCTAssertFalse(guardian.egress(host: "nodejs.org", port: 443, dns: false, running: [], process: installer))
        guardian.openUpdateWindow()
        XCTAssertFalse(guardian.egress(host: "104.20.22.46", port: 443, dns: false, running: [], process: installer))
        XCTAssertEqual(asked, ["nodejs.org", "104.20.22.46"])
    }

    func testTheUpdateRunsInItsOwnUnitInsideTheWindowAndTheWindowClosesOnSuccessAndFailure() throws {
        for exit in ["0", "1", "10"] {
            let guardian = InjectionGuard()
            let driver = UnitUpdateDriver(guardian: guardian)
            driver.updateExit = exit
            let outcome = AgentUpdater(driver: driver).run(target: release)
            if exit == "0" {
                XCTAssertEqual(outcome, .updated(from: "v0.22.6", to: "v0.22.7"))
            } else {
                guard case .rolledBack = outcome else {
                    return XCTFail("exit \(exit) rolls back: \(outcome)")
                }
            }
            XCTAssertFalse(guardian.isUpdateWindowOpen, "exit \(exit)")
            XCTAssertEqual(driver.windowOpenWhilePolling, [true], "the window is open while the update command runs")
            let open = try XCTUnwrap(driver.events.firstIndex(of: "window open"))
            let unit = try XCTUnwrap(driver.events.firstIndex(of: "unit"))
            let closed = try XCTUnwrap(driver.events.firstIndex(of: "window closed"))
            XCTAssertLessThan(open, unit)
            XCTAssertLessThan(unit, closed)
            XCTAssertLessThan(driver.events.firstIndex(of: "prepare") ?? .max, unit)
            XCTAssertFalse(driver.events.contains("legacy launch"))
            XCTAssertFalse(driver.events.contains("network wait"), "the wait for DNS runs inside the unit, so it is the update's own lookup")
            if exit != "0" {
                XCTAssertLessThan(closed, try XCTUnwrap(driver.events.firstIndex(of: "restore")), "the window is shut before the rollback")
            }
        }
    }

    func testTheWindowClosesWhenTheUpdateCannotStartOrNeverFinishes() {
        let refused = InjectionGuard()
        let failing = UnitUpdateDriver(guardian: refused)
        failing.startFails = true
        guard case .rolledBack = AgentUpdater(driver: failing).run(target: release) else {
            return XCTFail("an update that couldn't start rolls back")
        }
        XCTAssertFalse(refused.isUpdateWindowOpen)
        XCTAssertFalse(failing.events.contains("legacy launch"), "a unit that failed to start isn't followed by a second update the old way")

        let stuck = InjectionGuard()
        let hanging = UnitUpdateDriver(guardian: stuck)
        hanging.updateExit = nil
        guard case .rolledBack = AgentUpdater(driver: hanging).run(target: release) else {
            return XCTFail("an update that never finishes rolls back")
        }
        XCTAssertFalse(stuck.isUpdateWindowOpen)
        XCTAssertTrue(hanging.windowOpenWhilePolling.allSatisfy { $0 })
    }

    func testAGuestWithoutTheUpdateUnitStillUpdatesTheOldWay() {
        let guardian = InjectionGuard()
        let driver = UnitUpdateDriver(guardian: guardian)
        driver.unitSupported = false
        XCTAssertEqual(AgentUpdater(driver: driver).run(target: release), .updated(from: "v0.22.6", to: "v0.22.7"))
        XCTAssertEqual(driver.events.filter { ["network wait", "legacy launch"].contains($0) }, ["network wait", "legacy launch"])
        XCTAssertFalse(guardian.isUpdateWindowOpen)
    }

    func testTheUnitCommandRunsTheScriptAndRecordsItsExitCode() throws {
        let script = HermesInstaller.updateScript(release, channel: "stable")
        let command = AgentUpdater.unitCommand(script)
        XCTAssertTrue(command.contains(Data(script.utf8).base64EncodedString()))
        XCTAssertTrue(command.hasSuffix("echo $? > \(AgentUpdater.codeFile)"))
        XCTAssertTrue(command.contains("getent hosts github.com"))
        XCTAssertFalse(command.contains("setsid"))

        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("unit-command-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".harness"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let bin = home.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let getent = bin.appendingPathComponent("getent")
        try "#!/bin/bash\nexit 0\n".write(to: getent, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: getent.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", AgentUpdater.unitCommand("echo \"it's $HOME\"; read line && echo read; exit 7")]
        process.environment = ["HOME": home.path, "PATH": bin.path + ":/usr/bin:/bin"]
        try process.run()
        process.waitUntilExit()
        let code = try String(contentsOf: home.appendingPathComponent(".harness/agent-update.code"), encoding: .utf8)
        let log = try String(contentsOf: home.appendingPathComponent(".harness/agent-update.log"), encoding: .utf8)
        XCTAssertEqual(code.trimmingCharacters(in: .whitespacesAndNewlines), "7")
        XCTAssertEqual(log, "it's \(home.path)\n", "the script reads nothing from stdin")
    }

    func testTheGuestMarksOnlyTheUpdateUnitsProgramsAndTheGuardianStartsIt() throws {
        let relay = try runPython("__name__ = 'test'\n" + EgressGuest.relay + "\n" + #"""
groups = {}
socket_inode = lambda kind, address, port: "77"
owner_pid = lambda inode: 42
is_agent = lambda pid: pid == 42
caller_window = lambda pid: ("ambiguous", True)
live_windows = lambda: []
label = lambda pid: "git-remote-https origin"
git_fetch_only = lambda pid: False
process_cgroup = lambda pid: groups["now"]
for group, expected in (("/system.slice/harness-agent-update.service", True),
                        ("/system.slice/harness-widgets.service", False),
                        ("/system.slice/hermes-gateway.service", False),
                        ("/user.slice/user-1000.slice/user@1000.service/app.slice/harness-agent-update.service", False),
                        ("/harness-taint/wabc", False),
                        ("", False)):
    groups["now"] = group
    assert process("tcp", ("127.0.0.1", 5000))["update"] is expected, group
is_agent = lambda pid: False
groups["now"] = "/system.slice/harness-agent-update.service"
assert "update" not in process("udp", ("127.0.0.1", 5000))
print("relay marks the update")
"""#)
        XCTAssertTrue(relay.contains("relay marks the update"), relay)

        let guardian = try runPython("__name__ = 'test'\n" + GuestGuardian.serviceScript + "\n" + #"""
from types import SimpleNamespace
calls = []
answer = {"code": 0, "stderr": b""}
def fake_run(arguments, **options):
    calls.append(arguments)
    return SimpleNamespace(returncode=answer["code"] if arguments[0] == "systemd-run" else 0, stderr=answer["stderr"], stdout=b"")
subprocess.run = fake_run
log = lambda text: None
reply = work({"action": "agent_update", "params": {"command": "bash update.sh"}})
assert reply == {"ok": True, "result": "{}"}, reply
assert calls[0] == ["systemctl", "stop", "harness-agent-update.service"], calls
assert calls[1] == ["systemctl", "reset-failed", "harness-agent-update.service"], calls
start = calls[2]
assert start[:6] == ["systemd-run", "--unit=harness-agent-update.service", "--collect", "--quiet", "--uid=hermes", "--gid=hermes"], start
assert "--property=WorkingDirectory=/home/hermes" in start, start
assert "--setenv=HOME=/home/hermes" in start and "--setenv=TERM=dumb" in start, start
assert any(part.startswith("--setenv=PATH=/home/hermes/.local/bin:") for part in start), start
assert start[-3:] == ["/bin/bash", "-lc", "bash update.sh"], start
for bad in ("", "   ", None, 5, "x" * (UPDATE_COMMAND_LIMIT + 1)):
    calls.clear()
    assert work({"action": "agent_update", "params": {"command": bad}})["ok"] is False
    assert calls == [], calls
answer.update(code=1, stderr=b"Unit harness-agent-update.service was already loaded")
failed = work({"action": "agent_update", "params": {"command": "bash update.sh"}})
assert failed["ok"] is False and "already loaded" in failed["error"], failed
assert work({"action": "agent_upgrade", "params": {}}) == {"ok": False, "error": "unknown action"}
print("guardian starts the unit")
"""#)
        XCTAssertTrue(guardian.contains("guardian starts the unit"), guardian)
        XCTAssertEqual(GuestGuardian.jobParams(mode: GuestGuardian.updateMode, input: Data(#"{"command":"x"}"#.utf8)) as? [String: String], ["command": "x"])
    }

    func testEndingTheUpdateClosesTheWindow() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("update-window-\(UUID().uuidString)/AgentHarness", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let paths = HarnessPaths(root: root)
        let harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.update-window.\(getpid())"))
        harness.handlesSignals = false
        XCTAssertTrue(harness.beginUpdate())
        XCTAssertFalse(harness.injectionGuard.isUpdateWindowOpen, "waiting for the agent to go idle opens nothing")
        let driver = HarnessUpdateDriver(harness: harness, stop: { .success(()) }, start: { .success(()) })
        driver.updateNetwork(open: true)
        XCTAssertTrue(harness.injectionGuard.isUpdateWindowOpen)
        XCTAssertEqual(driver.startUpdateCommand("true"), .success(false), "with no guardian connected the update runs the old way")
        harness.endUpdate()
        XCTAssertFalse(harness.injectionGuard.isUpdateWindowOpen)
    }

    private func runPython(_ script: String) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-c", script]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, output)
        return output
    }
}
