import XCTest
@testable import HarnessCore

extension AgentUpdatePoll {
    var guestReply: String {
        let header = ["code=\(code)", "size=\(size)", "received=\(received)", "cpu=\(cpu)", "end=\(end)"].map { AgentUpdatePoll.prefix + $0 }
        return (header + [AgentUpdatePoll.marker]).joined(separator: "\n") + "\n" + output
    }
}

private final class ScriptedUpdateDriver: AgentUpdateDriver {
    var poll: (TimeInterval, Int) -> AgentUpdatePoll? = { _, _ in AgentUpdatePoll(code: "0") }
    var tail = "error: RPC failed; curl 92 HTTP/2 stream 5 was not closed cleanly\n"
    var pollCost: TimeInterval = 0
    var health: [Bool]?
    private(set) var clock: TimeInterval = 10_000
    private(set) var unitStarted: TimeInterval?
    private(set) var polls = 0
    private(set) var offsets: [Int] = []
    private(set) var healthPauses: [TimeInterval] = []
    private(set) var events: [String] = []
    private(set) var logs: [String] = []
    private var updated = false
    private var checkingHealth = false

    var blocker: String? { nil }
    var isIdle: Bool { true }
    var uptime: TimeInterval { clock }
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
        if command.contains(AgentUpdatePoll.marker) {
            clock += pollCost
            polls += 1
            let offset = command.range(of: #"tail -c \+(\d+)"#, options: .regularExpression).flatMap { Int(command[$0].split(separator: "+").last ?? "") }.map { $0 - 1 } ?? 0
            offsets.append(offset)
            guard let answer = poll(clock - (unitStarted ?? clock), offset) else {
                return .failure(HarnessFailure("the VM didn't answer in time"))
            }
            if answer.code == "0" {
                updated = true
            }
            return .success(VMCommandResult(code: 0, seconds: 0, output: answer.guestReply))
        }
        if command == AgentUpdater.tailCommand {
            events.append("tail")
            return .success(VMCommandResult(code: 0, seconds: 0, output: tail))
        }
        if command == AgentUpdater.gatewayStateCommand {
            events.append("gateway state")
            return .success(VMCommandResult(code: 0, seconds: 0, output: "ActiveState=activating SubState=auto-restart NRestarts=4 "))
        }
        return .success(VMCommandResult(code: 0, seconds: 0, output: ""))
    }

    func smokeTurn() -> Result<Void, HarnessFailure> {
        events.append("smoke")
        return .success(())
    }

    func pause(_ seconds: TimeInterval) {
        if checkingHealth {
            healthPauses.append(seconds)
        }
        clock += seconds
    }

    func log(_ text: String) {
        logs.append(text)
    }

    func startUpdateCommand(_ command: String) -> Result<Bool, HarnessFailure> {
        events.append("unit")
        unitStarted = clock
        return .success(true)
    }

    func agentAnswersHealth() -> Bool? {
        guard var answers = health, !answers.isEmpty else {
            return nil
        }
        checkingHealth = true
        let answer = answers.count > 1 ? answers.removeFirst() : answers[0]
        health = answers
        if answer {
            checkingHealth = false
        }
        return answer
    }

    var updateMinutes: TimeInterval {
        return (clock - (unitStarted ?? clock)) / 60
    }
}

final class AgentUpdateWatchdogTests: XCTestCase {
    private let release = HermesRelease(tag: "v0.22.7", commit: "b200f5bc60e31588ba2cb60e288029c4a54ba5fa", url: "https://github.com/NousResearch/hermes-agent/releases/tag/v0.22.7")

    private func growing(until minutes: TimeInterval, bytesPerSecond: Int = 40, received: Int64 = 0, cpu: Int64 = 0) -> (TimeInterval, Int) -> AgentUpdatePoll? {
        return { elapsed, offset in
            let size = Int(elapsed) * bytesPerSecond
            let end = min(size, offset + AgentUpdateOutput.readLimit)
            return AgentUpdatePoll(code: elapsed >= minutes * 60 ? "0" : "", size: size, received: received * Int64(elapsed), cpu: cpu * Int64(elapsed), end: end, output: String(repeating: "x", count: max(0, end - offset)))
        }
    }

    func testAnUpdateThatKeepsMakingProgressRunsPastTheOldTwentyMinuteLimit() {
        let driver = ScriptedUpdateDriver()
        driver.poll = growing(until: 35)
        XCTAssertEqual(AgentUpdater(driver: driver).run(target: release), .updated(from: "v0.22.6", to: "v0.22.7"))
        XCTAssertGreaterThanOrEqual(driver.updateMinutes, 35)
        XCTAssertFalse(driver.events.contains("restore"))
        XCTAssertTrue(driver.logs.contains { $0.hasPrefix("the update command finished in 35 min") })
    }

    func testASilentStuckUpdateRollsBackAfterTenMinutesAndLogsWhatItPrinted() {
        let driver = ScriptedUpdateDriver()
        driver.poll = { elapsed, _ in
            AgentUpdatePoll(size: 900, received: 50_000 + Int64(elapsed) * 100, cpu: 2_000_000 + Int64(elapsed) * 1000, end: 900)
        }
        let outcome = AgentUpdater(driver: driver).run(target: release)
        XCTAssertEqual(outcome, .rolledBack(failed: "v0.22.7", check: "the update command, which made no progress for 10 minutes", kept: "v0.22.6", blamesRelease: false))
        XCTAssertEqual(driver.updateMinutes, 10, accuracy: 0.2, "a stall is caught after ten quiet minutes, not at a fixed wall clock")
        let tail = try? XCTUnwrap(driver.events.firstIndex(of: "tail"))
        XCTAssertLessThan(tail ?? .max, driver.events.firstIndex(of: "restore") ?? -1, "the output is read before the VM goes back")
        XCTAssertTrue(driver.logs.contains { $0.contains("showed no progress") && $0.contains("curl 92 HTTP/2 stream 5") }, "the journal says what the updater printed last")
    }

    func testMissingReleaseRollbackExplainsTheDownloadFailureWithoutBlamingTheRelease() {
        for code in ["10", "11"] {
            let driver = ScriptedUpdateDriver()
            driver.poll = { _, _ in AgentUpdatePoll(code: code) }
            driver.tail = "curl: (22) HTTP 404\ndictator: release unavailable: GitHub returned 404 for v0.22.7\n"
            let report = AgentUpdater(driver: driver).runReport(target: release)
            guard case let .rolledBack(_, reason, _, blamesRelease) = report.outcome else {
                return XCTFail(report.message)
            }
            XCTAssertFalse(blamesRelease)
            XCTAssertTrue(reason.contains("GitHub"))
            XCTAssertTrue(report.message.contains("v0.22.7"))
            XCTAssertTrue(driver.logs.contains { $0.contains("exit " + code) && $0.contains("404") })
        }
    }

    func testDownloadsOrWorkWithoutOutputCountAsProgress() {
        let downloading = ScriptedUpdateDriver()
        downloading.poll = growing(until: 25, bytesPerSecond: 0, received: 40_000)
        XCTAssertEqual(AgentUpdater(driver: downloading).run(target: release), .updated(from: "v0.22.6", to: "v0.22.7"), "a silent download of 40 KB/s is progress")

        let building = ScriptedUpdateDriver()
        building.poll = growing(until: 25, bytesPerSecond: 0, cpu: 900_000)
        XCTAssertEqual(AgentUpdater(driver: building).run(target: release), .updated(from: "v0.22.6", to: "v0.22.7"), "a silent build that keeps a core busy is progress")

        var watchdog = AgentUpdateWatchdog()
        XCTAssertEqual(watchdog.note(AgentUpdatePoll(size: 10, received: 5_000_000, cpu: 9_000_000), at: 0), .running)
        XCTAssertEqual(watchdog.note(AgentUpdatePoll(size: 10, received: 5_100_000, cpu: 9_500_000), at: AgentUpdateWatchdog.stallLimit - 1), .running)
        XCTAssertEqual(watchdog.note(AgentUpdatePoll(size: 10, received: 5_200_000, cpu: 9_900_000), at: AgentUpdateWatchdog.stallLimit), .stalled, "background chatter below the thresholds isn't progress")
        XCTAssertEqual(watchdog.note(nil, at: AgentUpdateWatchdog.stallLimit + 5), .stalled, "an unanswered poll isn't progress")
        XCTAssertEqual(watchdog.note(AgentUpdatePoll(size: 4, received: 5_200_000, cpu: 9_900_000), at: AgentUpdateWatchdog.stallLimit + 10), .running, "a log that started over is a change")
    }

    func testAnUpdateThatNeverFinishesStopsAtTheOverallCap() {
        let driver = ScriptedUpdateDriver()
        driver.poll = growing(until: .infinity)
        let outcome = AgentUpdater(driver: driver).run(target: release)
        XCTAssertEqual(outcome, .rolledBack(failed: "v0.22.7", check: "the update command, which didn't finish in 90 minutes", kept: "v0.22.6", blamesRelease: false))
        XCTAssertEqual(driver.updateMinutes, 90, accuracy: 0.2)
        XCTAssertTrue(driver.events.contains("tail"))
    }

    func testSlowPollsCountTheRealTimeTheyTake() {
        let driver = ScriptedUpdateDriver()
        driver.pollCost = 55
        driver.poll = { _, _ in AgentUpdatePoll(size: 1, end: 1) }
        guard case let .rolledBack(_, check, _, _) = AgentUpdater(driver: driver).run(target: release) else {
            return XCTFail("a stuck update rolls back")
        }
        XCTAssertTrue(check.contains("no progress"))
        XCTAssertLessThanOrEqual(driver.polls, 11, "ten minutes of minute-long polls, not 120 polls")
    }

    func testTheUpdatersOutputStreamsIntoTheJournalAndTheUpdatesPage() {
        let log = "dictator: fetching v0.22.7 without its history (the checkout is shallow)\nReceiving objects:  10% (1/10)\rReceiving objects: 100% (10/10), 386.17 KiB, done.\ndictator: installer stage: venv\n\u{1B}[2K> Creating Python environment\nResolving: 40%\r"
        let bytes = Array(log.utf8)
        let driver = ScriptedUpdateDriver()
        driver.poll = { elapsed, offset in
            let size = min(bytes.count, Int(elapsed / AgentUpdater.updatePoll) * 70)
            let end = min(size, offset + AgentUpdateOutput.readLimit)
            let chunk = String(decoding: bytes[min(offset, end) ..< end], as: UTF8.self)
            return AgentUpdatePoll(code: size == bytes.count && elapsed > 60 ? "0" : "", size: size, end: end, output: chunk)
        }
        var details: [String] = []
        let outcome = AgentUpdater(driver: driver).run(target: release, detail: { details.append($0) })
        XCTAssertEqual(outcome, .updated(from: "v0.22.6", to: "v0.22.7"))
        let streamed = driver.logs.filter { $0.hasPrefix("update output:\n") }.map { $0.dropFirst("update output:\n".count) }.joined(separator: "\n")
        XCTAssertEqual(streamed, "dictator: fetching v0.22.7 without its history (the checkout is shallow)\nReceiving objects: 100% (10/10), 386.17 KiB, done.\ndictator: installer stage: venv\n[2K> Creating Python environment")
        XCTAssertGreaterThan(driver.logs.filter { $0.hasPrefix("update output:\n") }.count, 1, "the journal gets the output while the update runs, not only at the end")
        XCTAssertEqual(details.last, "Resolving: 40%", "the page shows the line the installer is redrawing")
        XCTAssertTrue(details.contains { $0.hasPrefix("Receiving objects: 100%") }, "a line git redraws shows its newest state")
        XCTAssertEqual(Array(driver.offsets.prefix(3)), [0, 70, 140], "each poll asks only for what it hasn't read")
    }

    func testTheJournalGetsABoundedReadableCopy() {
        var output = AgentUpdateOutput()
        let noisy = (1 ... 450).map { "line \($0)" }.joined(separator: "\n") + "\n" + String(repeating: "y", count: 600) + "\n"
        let lines = output.take(AgentUpdatePoll(size: noisy.utf8.count, end: noisy.utf8.count, output: noisy))
        XCTAssertEqual(lines.count, AgentUpdateOutput.journalLines + 1)
        XCTAssertEqual(lines.last, "… more output is in \(AgentUpdater.logFile) in the VM")
        XCTAssertEqual(output.latest?.count, AgentUpdateOutput.lineLength + 1, "long lines are cut")
        XCTAssertEqual(output.take(AgentUpdatePoll(size: noisy.utf8.count + 6, end: noisy.utf8.count + 6, output: "more\n\n")), [], "past the budget nothing more is journaled")
        XCTAssertEqual(output.latest, "more", "but the page still follows the output")

        var restarted = AgentUpdateOutput()
        _ = restarted.take(AgentUpdatePoll(size: 100, end: 100, output: String(repeating: "a", count: 99) + "\n"))
        XCTAssertEqual(restarted.take(AgentUpdatePoll(size: 10, end: 100)), [])
        XCTAssertEqual(restarted.offset, 0, "a log that was started over is read again from the top")
    }

    func testThePollReplyIsReadPastLoginNoise() {
        let reply = "Welcome to the VM\n" + AgentUpdatePoll(code: "0\n", size: 12, received: 77, cpu: 5, end: 12, output: "dictator-update-output:\nok\n").guestReply
        let poll = AgentUpdatePoll.parse(reply)
        XCTAssertEqual(poll?.code.trimmingCharacters(in: .whitespacesAndNewlines), "0")
        XCTAssertEqual(poll?.received, 77)
        XCTAssertEqual(poll?.output, "dictator-update-output:\nok\n", "output that looks like the marker stays output")
        XCTAssertNil(AgentUpdatePoll.parse("bash: stat: command not found\n"))
        let command = AgentUpdatePoll.command(offset: 300, limit: 100)
        XCTAssertTrue(command.contains("tail -c +301"))
        XCTAssertTrue(command.contains("size < 400 ? size : 400"))
        XCTAssertTrue(command.contains("/sys/fs/cgroup/system.slice/harness-agent-update.service/cpu.stat"))
        XCTAssertTrue(command.hasSuffix("} 2>/dev/null"), "nothing on stderr can land after the output")
    }

    func testTheChecksWaitForAGatewayThatIsStillComingBack() {
        let driver = ScriptedUpdateDriver()
        driver.health = [false, false, false, false, true]
        XCTAssertEqual(AgentUpdater(driver: driver).run(target: release), .updated(from: "v0.22.6", to: "v0.22.7"))
        XCTAssertEqual(driver.healthPauses, [2, 4, 8, 16], "the wait backs off")
        XCTAssertTrue(driver.logs.contains("the agent answers /health again after 30 s"))
        XCTAssertEqual(driver.events.suffix(1), ["smoke"])
    }

    func testAGatewayThatStaysDownRollsBackAfterFiveMinutesAndSaysWhy() {
        let driver = ScriptedUpdateDriver()
        driver.health = [false]
        let outcome = AgentUpdater(driver: driver).run(target: release)
        XCTAssertEqual(outcome, .rolledBack(failed: "v0.22.7", check: "a test reply (the agent isn't answering /health)", kept: "v0.22.6", blamesRelease: true))
        XCTAssertEqual(driver.healthPauses.reduce(0, +), AgentUpdater.healthWait, accuracy: 0.01)
        XCTAssertEqual(driver.healthPauses.max(), AgentUpdater.healthLongestDelay)
        XCTAssertTrue(driver.events.contains("gateway state"))
        XCTAssertTrue(driver.logs.contains { $0.contains("didn't answer /health") && $0.contains("NRestarts=4") })
        XCTAssertFalse(driver.events.prefix { $0 != "restore" }.contains("smoke"), "no test reply is tried while the gateway is down")
    }
}

final class AgentUpdateScriptTests: XCTestCase {
    private let pin = "b200f5bc60e31588ba2cb60e288029c4a54ba5fa"
    private let changed = "1111111111111111111111111111111111111111"
    private let added = "2222222222222222222222222222222222222222"

    private struct Run {
        let code: Int32
        let git: [String]
        let sleeps: [String]
        let wanted: String
        let installer: [String]
        let output: String
    }

    private func write(_ text: String, to url: URL, executable: Bool = false) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        if executable {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
    }

    private func run(release: HermesRelease, channel: String = "stable", tagCommit: String, fetchFailures: Int = 0, flakyStage: String = "none", missing: String = "") throws -> Run {
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("agent-update-script-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let checkout = home.appendingPathComponent(".hermes/hermes-agent/scripts", isDirectory: true)
        let bin = home.appendingPathComponent("bin", isDirectory: true)
        let temporary = home.appendingPathComponent("tmp", isDirectory: true)
        for folder in [checkout, bin, temporary] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try write("""
        #!/bin/bash
        echo "$*" >> "$HOME/git.log"
        while [ "$1" = -c ]; do shift 2; done
        case "$1" in
          rev-parse)
            [ "$2" = --is-shallow-repository ] && { echo true; exit 0; }
            echo "$FAKE_TAG_COMMIT" ;;
          fetch)
            case " $* " in
              *refs/tags/*) [ "$FAKE_MISSING" != tag ] || { echo "fatal: couldn't find remote ref" >&2; exit 128; } ;;
              *" --stdin "*) [ "$FAKE_MISSING" != files ] || { echo "error: RPC failed; HTTP 404 curl 22" >&2; exit 128; } ;;
            esac
            case " $* " in *" --stdin "*) cat > "$HOME/wanted"; exit 0 ;; esac
            failed=$(cat "$HOME/failed" 2>/dev/null || echo 0)
            if [ "$failed" -lt "$FAKE_FETCH_FAILURES" ]; then
              echo $((failed + 1)) > "$HOME/failed"
              echo "error: RPC failed; curl 92 HTTP/2 stream 5 was not closed cleanly" >&2
              exit 128
            fi ;;
          diff-tree)
            printf ':100644 100644 aaaa %s M\\tREADME.md\\n' "$FAKE_CHANGED"
            printf ':000000 100755 0000 %s A\\tbin/tool\\n' "$FAKE_ADDED"
            printf ':100644 100644 aaaa %s M\\tdocs/copy.md\\n' "$FAKE_CHANGED"
            printf ':100644 000000 bbbb 0000000000000000000000000000000000000000 D\\told.txt\\n'
            printf ':160000 160000 cccc 3333333333333333333333333333333333333333 M\\tvendor/module\\n' ;;
        esac
        exit 0
        """, to: bin.appendingPathComponent("git"), executable: true)
        try write("#!/bin/bash\necho \"$1\" >> \"$HOME/sleeps\"\n", to: bin.appendingPathComponent("sleep"), executable: true)
        try write("#!/bin/bash\necho curl >> \"$HOME/git.log\"\necho 404\nexit 22\n", to: bin.appendingPathComponent("curl"), executable: true)
        try write("""
        #!/bin/bash
        if [ "$1" = --manifest ]; then
          echo '{"protocol_version":1,"stages":[{"name":"prerequisites","title":"System prerequisites","category":"runtime","needs_user_input":false},{"name":"repository","title":"Download Hermes Agent","category":"runtime","needs_user_input":false},{"name":"venv","title":"Create Python environment","category":"runtime","needs_user_input":false},{"name":"complete","title":"Finish install","category":"runtime","needs_user_input":false}]}'
          exit 0
        fi
        echo "$*" >> "$HOME/installer.log"
        for argument; do stage=$argument; done
        if [ "$stage" = "$FAKE_FLAKY_STAGE" ] && [ ! -e "$HOME/flaked" ]; then touch "$HOME/flaked"; exit 1; fi
        exit 0
        """, to: checkout.appendingPathComponent("install.sh"))
        if missing == "installer" {
            try FileManager.default.removeItem(at: checkout.appendingPathComponent("install.sh"))
        }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", HermesInstaller.updateScript(release, channel: channel)]
        process.environment = ["HOME": home.path, "PATH": bin.path + ":/usr/bin:/bin", "TMPDIR": temporary.path, "FAKE_MISSING": missing, "FAKE_TAG_COMMIT": tagCommit, "FAKE_FETCH_FAILURES": String(fetchFailures), "FAKE_FLAKY_STAGE": flakyStage, "FAKE_CHANGED": changed, "FAKE_ADDED": added]
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        func lines(_ name: String) -> [String] {
            ((try? String(contentsOf: home.appendingPathComponent(name), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }
        return Run(code: process.terminationStatus, git: lines("git.log"), sleeps: lines("sleeps"), wanted: (try? String(contentsOf: home.appendingPathComponent("wanted"), encoding: .utf8)) ?? "", installer: lines("installer.log"), output: output)
    }

    func testTheUpdateFetchesOnlyTheReleaseRetriesTransferErrorsAndSkipsTheInstallersOwnFetch() throws {
        let release = HermesRelease(tag: "v0.22.7", commit: pin, url: "")
        let run = try run(release: release, tagCommit: pin, fetchFailures: 2, flakyStage: "venv")
        XCTAssertEqual(run.code, 0, run.output)
        let fetches = run.git.filter { $0.contains("fetch --progress --no-tags --force") }
        XCTAssertEqual(fetches, [
            "fetch --progress --no-tags --force --depth=1 origin +refs/tags/v0.22.7:refs/tags/v0.22.7",
            "-c http.version=HTTP/1.1 fetch --progress --no-tags --force --depth=1 origin +refs/tags/v0.22.7:refs/tags/v0.22.7",
            "-c http.version=HTTP/1.1 fetch --progress --no-tags --force --depth=1 origin +refs/tags/v0.22.7:refs/tags/v0.22.7"
        ], "a shallow checkout fetches the release alone, and a transfer error is tried again over HTTP/1.1")
        XCTAssertEqual(run.sleeps, ["15", "30", "10"])
        XCTAssertFalse(run.git.contains { $0.contains("--tags ") || $0.contains("refs/heads/main") }, "no tag list and no main history")
        XCTAssertTrue(run.git.contains("-c fetch.negotiationAlgorithm=noop fetch --progress --no-tags --no-write-fetch-head --recurse-submodules=no --filter=blob:none --stdin origin"), "the changed files come in one fetch that shows progress and can be retried")
        XCTAssertEqual(run.wanted, "\(changed)\n\(added)\n", "only files the release adds or changes, once each")
        XCTAssertTrue(run.git.contains("-c advice.detachedHead=false checkout --force --detach \(pin)"))
        XCTAssertFalse(run.git.contains("curl"), "the installer comes from the checked-out release")
        let arguments = "--non-interactive --skip-browser --skip-computer-use --channel stable --commit \(pin)"
        XCTAssertEqual(run.installer, ["prerequisites", "venv", "venv", "complete"].map { "\(arguments) --stage \($0)" }, "every stage but the installer's own git fetch runs, and a failed stage runs once more")
        XCTAssertTrue(run.output.contains("dictator: fetching v0.22.7 failed (try 1 of 4)"))
        XCTAssertTrue(run.output.contains("curl 92 HTTP/2 stream 5"), "git's own error reaches the log")
    }

    func testMissingReleaseUsesOnlyAPinnedCommitAndMissingFilesExplain404() throws {
        let release = HermesRelease(tag: "v1.0.4", commit: pin, url: "")
        let pinned = try run(release: release, tagCommit: pin, missing: "tag")
        XCTAssertEqual(pinned.code, 0, pinned.output)
        XCTAssertTrue(pinned.git.contains("fetch --progress --no-tags --depth=1 origin \(pin)"))
        let unpinned = try run(release: HermesRelease(tag: release.tag, commit: nil, url: ""), tagCommit: pin, missing: "tag")
        XCTAssertEqual(unpinned.code, 10)
        XCTAssertTrue(unpinned.output.contains("release unavailable: fetching v1.0.4"))
        let files = try run(release: release, tagCommit: pin, missing: "files")
        XCTAssertEqual(files.code, 10)
        XCTAssertTrue(files.output.contains("release unavailable: downloading the changed files"))
        XCTAssertEqual(files.sleeps, ["15", "30", "45"])
        let installer = try run(release: release, tagCommit: pin, missing: "installer")
        XCTAssertEqual(installer.code, 11)
        XCTAssertTrue(installer.output.contains("404 for v1.0.4 at https://raw.githubusercontent.com/NousResearch/hermes-agent/\(pin)/scripts/install.sh"), installer.output)
        XCTAssertTrue(installer.installer.isEmpty)
    }

    func testAReleaseThatCantBeFetchedStopsWithTheDownloadExit() throws {
        let run = try run(release: HermesRelease(tag: "v0.22.7", commit: pin, url: ""), tagCommit: pin, fetchFailures: 9)
        XCTAssertEqual(run.code, 10)
        XCTAssertTrue(AgentUpdater.setupExits.contains("10"), "a download that failed isn't blamed on the release")
        XCTAssertEqual(run.git.filter { $0.contains("refs/tags/v0.22.7") }.count, HermesInstaller.gitTries)
        XCTAssertEqual(run.sleeps, ["15", "30", "45"])
        XCTAssertTrue(run.installer.isEmpty)
        XCTAssertFalse(run.git.contains { $0.contains("checkout") }, "the files stay as they were")
        XCTAssertTrue(run.output.contains("fetching v0.22.7 failed 4 times"))
    }

    func testTheReleaseCommitWinsOverAMovedTagAndAnUnpinnedReleaseUsesItsTag() throws {
        let moved = "4444444444444444444444444444444444444444"
        let pinned = try run(release: HermesRelease(tag: "v0.22.7", commit: pin, url: ""), tagCommit: moved)
        XCTAssertEqual(pinned.code, 0, pinned.output)
        XCTAssertTrue(pinned.git.contains("fetch --progress --no-tags --depth=1 origin \(pin)"))
        XCTAssertTrue(pinned.git.contains("-c advice.detachedHead=false checkout --force --detach \(pin)"))

        let unpinned = try run(release: HermesRelease(tag: "v0.22.8", commit: nil, url: ""), tagCommit: moved)
        XCTAssertEqual(unpinned.code, 0, unpinned.output)
        XCTAssertTrue(unpinned.git.contains("-c advice.detachedHead=false checkout --force --detach \(moved)"))
        XCTAssertFalse(unpinned.git.contains { $0.contains("hermes") && $0.contains("update") })
        XCTAssertEqual(unpinned.installer.last, "--non-interactive --skip-browser --skip-computer-use --channel stable --stage complete")
    }
}
