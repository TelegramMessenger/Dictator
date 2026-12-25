import XCTest
@testable import HarnessCore

final class BootstrapReuseTests: XCTestCase {
    private var root: URL!

    private var home: URL { root.appendingPathComponent("home", isDirectory: true) }
    private var calls: URL { root.appendingPathComponent("hermes.calls") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("bootstrap-\(UUID().uuidString)", isDirectory: true)
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        for folder in [bin, home.appendingPathComponent(".local/bin"), home.appendingPathComponent(".hermes")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        FileManager.default.createFile(atPath: home.appendingPathComponent(".hermes/config.yaml").path, contents: Data("version: 1\n".utf8))
        let stubs: [(URL, String)] = [
            (bin.appendingPathComponent("curl"), "out=\"\"; while [ $# -gt 0 ]; do [ \"$1\" = -o ] && out=\"$2\"; shift; done; [ -n \"$out\" ] && : > \"$out\"; exit 0"),
            (bin.appendingPathComponent("sha256sum"), "exec shasum -a 256 \"$@\""),
            (bin.appendingPathComponent("python3"), "exit 0"),
            (bin.appendingPathComponent("setsid"), "exit 0"),
            (bin.appendingPathComponent("pkill"), "exit 0"),
            (bin.appendingPathComponent("tar"), "cat >/dev/null; exit 0"),
            (bin.appendingPathComponent("harness-log"), "cat >/dev/null"),
            (home.appendingPathComponent(".local/bin/hermes"), """
            echo "$*" >> "\(calls.path)"
            if [ "$1" = config ] && [ "$2" = set ]; then
              case "$3" in
                [A-Z]*) echo "$3=$4" >> "$HOME/.hermes/.env" ;;
                *) echo "$3: $4" >> "$HOME/.hermes/config.yaml" ;;
              esac
            fi
            exit 0
            """),
        ]
        for (url, body) in stubs {
            try "#!/bin/bash\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func boot(_ config: HarnessConfig = .default) throws -> [String] {
        try? FileManager.default.removeItem(at: calls)
        let script = GuestScripts.bootstrap(config: config, agentAPIKey: "key-\(UUID().uuidString.prefix(8))")
            .replacingOccurrences(of: "/usr/local/bin/harness-log", with: root.appendingPathComponent("bin/harness-log").path)
        let file = root.appendingPathComponent("bootstrap.sh")
        try script.write(to: file, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [file.path]
        process.environment = ["HOME": home.path, "PATH": root.appendingPathComponent("bin").path + ":/usr/bin:/bin"]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        return ((try? String(contentsOf: calls, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func testAnUnchangedRestartSkipsEveryHermesCommandButTheBootKey() throws {
        let first = try boot()
        XCTAssertGreaterThan(first.count, 60, "the first boot configures everything")
        let rewritten = try boot()
        let guardLines = rewritten.filter(BootstrapReuseTests.isGuardSetting)
        XCTAssertEqual(guardLines.count, 2, "the guard plugin's settings are written on every boot: \(rewritten)")
        let second = rewritten.filter { !BootstrapReuseTests.isGuardSetting($0) }
        XCTAssertEqual(second.count, 1, "otherwise only the per-boot API key is written: \(second)")
        XCTAssertTrue(second[0].hasPrefix("config set API_SERVER_KEY "))
    }

    func testAChangedSettingRunsOnlyItsOwnCommands() throws {
        _ = try boot()
        var config = HarnessConfig.default
        config.model = "another-model"
        let changed = try boot(config).filter { !$0.hasPrefix("config set API_SERVER_KEY ") && !BootstrapReuseTests.isGuardSetting($0) }
        XCTAssertFalse(changed.isEmpty)
        XCTAssertLessThan(changed.count, 10, "\(changed)")
        XCTAssertTrue(changed.allSatisfy { $0.contains("another-model") }, "\(changed)")
        XCTAssertEqual(try boot(config).filter { !BootstrapReuseTests.isGuardSetting($0) }.count, 1)
    }

    static func isGuardSetting(_ line: String) -> Bool {
        return line.hasPrefix("config set plugins.hook_callback_timeout ") || line.hasPrefix("config set plugins.enabled ")
    }

    func testAConfigEditedElsewhereIsConfiguredAgain() throws {
        let first = try boot()
        let yaml = home.appendingPathComponent(".hermes/config.yaml")
        let handle = try FileHandle(forWritingTo: yaml)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("migrated: true\n".utf8))
        try handle.close()
        XCTAssertEqual(try boot().count, first.count, "a hermes update or a hand edit re-applies everything")
    }

    func testEachConfigKeyIsSetByOneLine() {
        let script = GuestScripts.bootstrap(config: .default, agentAPIKey: "k")
        var seen: [String: Int] = [:]
        for line in script.split(separator: "\n") where line.hasPrefix("hermes config set ") {
            let key = line.dropFirst("hermes config set ".count).prefix { $0 != " " }
            seen[String(key), default: 0] += 1
        }
        XCTAssertEqual(seen.filter { $0.value > 1 }, [:], "a key set twice would keep a stale value when only one of its lines is reused")
    }

    private var yaml: URL { home.appendingPathComponent(".hermes/config.yaml") }

    private func configure(_ commands: String, status: Int32 = 0, needsYAML: Bool = false) throws -> [String] {
        let python = ProcessInfo.processInfo.environment["BOOTSTRAP_PYTHON"] ?? "/usr/bin/python3"
        let runtime = GuestScripts.bootstrap(config: .default, agentAPIKey: "fixture", runtime: true)
        XCTAssertTrue(runtime.contains(GuestConfigReuse.begin))
        XCTAssertTrue(runtime.contains(GuestConfigReuse.finish))
        let script = """
        set -euo pipefail
        if [ "$CHECK_YAML" = 1 ]; then "$PYTHON" -I -c 'import yaml' 2>/dev/null || exit 77; fi
        applied=\(GuestScripts.configuredStamp)
        \(GuestConfigReuse.begin.replacingOccurrences(of: "/usr/bin/python3", with: "\"$PYTHON\""))
        \(commands)
        \(GuestConfigReuse.finish)
        """
        let stub = #"""
        #!/bin/bash
        echo "$*" >> "$HOME/calls"
        case "$2 $3" in
          'set model.default') echo "$4" > "$HOME/model" ;;
          'set compression.enabled') echo "$4" > "$HOME/enabled" ;;
          'set web.backend') echo "$4" > "$HOME/backend" ;;
          'unset web.backend') rm -f "$HOME/backend" ;;
          'set agent.api_max_retries') exit 1 ;;
        esac
        {
          if [ -f "$HOME/model" ]; then printf 'model:\n  default: %s\n' "$(cat "$HOME/model")"; fi
          if [ -f "$HOME/enabled" ]; then printf 'compression:\n  enabled: %s\n' "$(cat "$HOME/enabled")"; fi
          if [ -f "$HOME/backend" ]; then printf 'web:\n  backend: %s\n' "$(cat "$HOME/backend")"; fi
        } > "$HOME/.hermes/config.yaml"
        """#
        let hermes = home.appendingPathComponent(".local/bin/hermes")
        try stub.write(to: hermes, atomically: false, encoding: .utf8)
        let log = home.appendingPathComponent("calls")
        try "".write(to: log, atomically: false, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script]
        process.environment = ["HOME": home.path, "PATH": root.appendingPathComponent("bin").path + ":/usr/bin:/bin",
                               "PYTHON": python, "CHECK_YAML": needsYAML ? "1" : "0"]
        try process.run()
        process.waitUntilExit()
        try XCTSkipIf(process.terminationStatus == 77, "Set BOOTSTRAP_PYTHON to a Python with PyYAML")
        XCTAssertEqual(process.terminationStatus, status)
        return try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    private let settings = "hermes config set model.default alpha\nhermes config set compression.enabled true"

    func testRuntimeReusesSettingsAfterUnrelatedEditsAndRepairsOnlyChangedKeys() throws {
        XCTAssertEqual(try configure(settings, needsYAML: true).count, 2)
        XCTAssertEqual(try configure(settings), [])
        try "model: {default: alpha}\ncompression: {enabled: true}\nother: 1\n".write(to: yaml, atomically: true, encoding: .utf8)
        XCTAssertEqual(try configure(settings), [])
        try "model: {default: beta}\ncompression: {enabled: true}\n".write(to: yaml, atomically: true, encoding: .utf8)
        XCTAssertEqual(try configure(settings), ["config set model.default alpha"])
        XCTAssertTrue(try String(contentsOf: yaml).contains("default: alpha"))
        XCTAssertEqual(try configure(settings), [])
    }

    func testRuntimeRestoresDeletedKeysAndChecksTypes() throws {
        _ = try configure(settings, needsYAML: true)
        for value in ["{}", "{enabled: 'true'}", "{enabled: 1}"] {
            try "model: {default: alpha}\ncompression: \(value)\n".write(to: yaml, atomically: true, encoding: .utf8)
            XCTAssertEqual(try configure(settings), ["config set compression.enabled true"])
            XCTAssertTrue(try String(contentsOf: yaml).contains("enabled: true"))
        }
    }

    func testRuntimeUnsetsRetiredBackendAndDoesNotResurrectIt() throws {
        var config = HarnessConfig.default
        config.internet = false
        let unset = try XCTUnwrap(GuestWebPlugin.bootstrapLines(config: config, runtime: true).first { $0.hasPrefix("hermes config unset web.backend") })
        _ = try configure(settings + "\nhermes config set web.backend old")
        let offline = settings + "\n" + unset
        XCTAssertEqual(try configure(offline), ["config unset web.backend"])
        XCTAssertFalse(try String(contentsOf: yaml).contains("backend:"))
        XCTAssertEqual(try configure(offline), [])
        _ = try configure(settings + "\nhermes config set web.backend new")
        XCTAssertTrue(try String(contentsOf: yaml).contains("backend: new"))
    }

    func testInterruptedRuntimeDoesNotCommitPartialSettings() throws {
        _ = try configure(settings)
        let stamp = home.appendingPathComponent(".harness/configured")
        let before = try Data(contentsOf: stamp)
        _ = try configure("hermes config set model.default beta\nexit 42", status: 42)
        XCTAssertEqual(try Data(contentsOf: stamp), before)
        XCTAssertTrue(try String(contentsOf: yaml).contains("default: beta"))
        XCTAssertEqual(try configure(settings).count, 2)
        XCTAssertTrue(try String(contentsOf: yaml).contains("default: alpha"))
        XCTAssertEqual(try configure(settings), [])
    }

    func testIgnoredFailuresAreRetried() throws {
        let commands = settings + "\nhermes config set agent.api_max_retries 3 || true"
        _ = try configure(commands)
        XCTAssertEqual(try configure(commands), ["config set agent.api_max_retries 3"])
    }
}
