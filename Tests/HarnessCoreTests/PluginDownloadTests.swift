import XCTest
@testable import HarnessCore

final class PluginDownloadTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("plugin-download-\(UUID().uuidString)")
        for path in ["bin", "etc/apt/sources.list.d", "etc/systemd/system", "run", "opt"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        try """
        Types: deb
        URIs: http://deb.debian.org/debian https://other.example/debian
        Suites: trixie
        Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
        """.write(to: root.appendingPathComponent("etc/apt/sources.list.d/debian.sources"), atomically: true, encoding: .utf8)
        try stub("sleep", #"echo "$1" >> "$TEST_ROOT/waits""#)
        try stub("flock", "exit 0")
        try stub("dpkg-query", #"[ -f "$TEST_ROOT/installed" ] && printf installed"#)
        try stub("apt-get", #"""
        protocol=https
        operation=""
        for arg in "$@"; do
          case "$arg" in
            Dir::Etc::sourceparts=*) source="${arg#*=}/debian.sources" ;;
            install|update) operation=$arg ;;
          esac
        done
        grep -q 'URIs: http://deb.debian.org/debian' "$source" && protocol=http
        grep -q "URIs: $protocol://deb.debian.org/debian https://other.example/debian" "$source" || exit 90
        grep -q 'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' "$source" || exit 91
        echo "$operation $protocol" >> "$TEST_ROOT/apt"
        case "$SCENARIO/$operation/$protocol" in
          index/update/https|package/install/https|failed/*)
            echo "Err:3 $protocol://deb.debian.org/debian trixie InRelease"
            echo '  Could not wait for server fd - select (11: Resource temporarily unavailable) [IP: 151.101.2.132 443]'
            exit 100 ;;
          signature/update/*)
            echo "E: The repository '$protocol://deb.debian.org/debian trixie InRelease' is not signed."
            exit 100 ;;
        esac
        if [ "$operation" = install ]; then
          if [ "$SCENARIO" = index ] && [ ! -e "$TEST_ROOT/tried-package" ]; then
            touch "$TEST_ROOT/tried-package"
            echo 'E: Failed to fetch http://deb.debian.org/debian/pool/python3-venv.deb  Connection timed out'
            exit 100
          fi
          touch "$TEST_ROOT/installed"
        fi
        """#)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func stub(_ name: String, _ shell: String) throws {
        let file = root.appendingPathComponent("bin/\(name)")
        try ("#!/bin/bash\n" + shell).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    private func run(_ command: String, scenario: String = "", using file: String = "/bin/bash") throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: file)
        process.arguments = ["-c", command]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = root.appendingPathComponent("bin").path + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        env["SCENARIO"] = scenario
        env["TEST_ROOT"] = root.path
        process.environment = env
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func install(_ body: String, scenario: String = "") throws -> (Int32, String) {
        var script = GuestPluginInstall.script + "\n" + body
        for folder in ["/run/", "/etc/", "/opt/"] {
            script = script.replacingOccurrences(of: folder, with: root.path + folder)
        }
        return try run("""
        set -uo pipefail
        LOG="$TEST_ROOT/install.log"
        report() { echo "$*"; }
        fail() { echo "PROVISION_FAILED whisper: $*"; exit 1; }
        """ + "\n" + script, scenario: scenario)
    }

    private func lines(_ file: String) throws -> [String] {
        try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init)
    }

    func testEveryPackageBackedPluginUsesTheSharedInstaller() {
        let pythonPlugins = ["toolbox", "memory", "whisper", "speech", "office", "devkit", "browser", "search"]
        for plugin in HarnessPlugins.all {
            XCTAssertTrue(plugin.installScript.contains("plugin_apt "), plugin.id)
            XCTAssertEqual(plugin.installScript.contains("plugin_pip "), pythonPlugins.contains(plugin.id), plugin.id)
        }
    }

    func testDebianIndexStallsFallBackAfterTwoHTTPSAttemptsAndRetryThePackage() throws {
        let command = #"plugin_apt "$TEST_ROOT/markers/apt" python3-venv || plugin_fail apt"#
        let (status, output) = try install(command, scenario: "index")
        XCTAssertEqual(status, 0, output)
        XCTAssertEqual(try lines("apt"), ["update https", "update https", "update http", "install http", "install http"])
        XCTAssertEqual(try lines("waits"), ["2", "4", "2"])
        XCTAssertTrue(output.contains("HTTPS stalled at deb.debian.org"))
        XCTAssertTrue(try lines("install.log").contains { $0.contains("Resource temporarily unavailable") })
        XCTAssertTrue(try lines("etc/apt/sources.list.d/debian.sources").contains("URIs: http://deb.debian.org/debian https://other.example/debian"))
        XCTAssertEqual(try install(command, scenario: "failed").0, 0)
        XCTAssertEqual(try lines("apt").count, 5)
    }

    func testADebianPackageStallRefreshesTheHTTPIndexesBeforeInstalling() throws {
        let (status, output) = try install(#"plugin_apt "$TEST_ROOT/markers/apt" python3-venv || plugin_fail apt"#, scenario: "package")
        XCTAssertEqual(status, 0, output)
        XCTAssertEqual(try lines("apt"), ["update https", "install https", "install https", "update http", "install http"])
    }

    func testUnsignedRepositoriesDoNotTriggerHTTPFallback() throws {
        let (status, output) = try install(#"plugin_apt "$TEST_ROOT/markers/apt" python3-venv || plugin_fail apt"#, scenario: "signature")
        XCTAssertEqual(status, 1)
        XCTAssertTrue(output.contains("https://deb.debian.org/debian trixie InRelease' is not signed."), output)
        XCTAssertEqual(try lines("apt"), Array(repeating: "update https", count: 4))
    }

    func testExhaustedRetriesReportTheFirstAPTError() throws {
        let (status, output) = try install(#"plugin_apt "$TEST_ROOT/markers/apt" python3-venv || plugin_fail apt"#, scenario: "failed")
        XCTAssertEqual(status, 1)
        let line = try XCTUnwrap(output.split(separator: "\n").last)
        let reason = Harness.pluginFailureReason(String(line))
        XCTAssertEqual(reason, "Err:3 https://deb.debian.org/debian trixie InRelease — Could not wait for server fd - select (11: Resource temporarily unavailable) [IP: 151.101.2.132 443]")
    }

    func testWhisperResumesAfterA429AndRepairsStaleMarkers() throws {
        try stub("systemctl", "exit 0")
        try stub("curl", "exit 0")
        try stub("sleep", "exit 1")
        try stub("python3", #"""
        [ "$1 $2" = "-m venv" ] || exit 94
        echo venv >> "$TEST_ROOT/stages"
        mkdir -p "$3/bin"
        touch "$3/pyvenv.cfg"
        cp "$TEST_ROOT/bin/venv-python" "$3/bin/python"
        """#)
        try stub("venv-python", #"""
        case "$1" in
          -c)
            [ "$2" = "${2#import pip,}" ] || exit 0
            [ -f "$TEST_ROOT/model" ];;
          *)
            case "$2" in
              check) [ -f "$TEST_ROOT/pip" ] ;;
              pip) echo pip >> "$TEST_ROOT/stages"; touch "$TEST_ROOT/pip" ;;
              model)
                echo model >> "$TEST_ROOT/stages"
                if [ "$SCENARIO" = 429 ]; then echo 'HTTP 429 from huggingface.co' >&2; exit 1; fi
                touch "$TEST_ROOT/model" ;;
            esac ;;
        esac
        """#)
        let script = HarnessPlugins.whisper.installScript
        let (failure, output) = try install(script, scenario: "429")
        XCTAssertEqual(failure, 1)
        XCTAssertTrue(output.contains("PROVISION_FAILED whisper: HTTP 429 from huggingface.co"), output)
        XCTAssertEqual(try lines("stages"), ["venv", "pip", "model"])
        let (success, retry) = try install(script)
        XCTAssertEqual(success, 0, retry)
        XCTAssertEqual(try lines("stages"), ["venv", "pip", "model", "model"])
        XCTAssertEqual(try install(script).0, 0)
        XCTAssertEqual(try lines("stages"), ["venv", "pip", "model", "model"])

        for stale in ["installed", "opt/harness-whisper/pyvenv.cfg", "pip", "model"] {
            try FileManager.default.removeItem(at: root.appendingPathComponent(stale))
        }
        let (repaired, repair) = try install(script)
        XCTAssertEqual(repaired, 0, repair)
        XCTAssertEqual(try lines("apt"), ["update https", "install https", "update https", "install https"])
        XCTAssertEqual(try lines("stages").suffix(3), ["venv", "pip", "model"])
        for stage in ["apt", "venv", "pip", "model-base"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("opt/harness-whisper/.install/\(stage)").path), stage)
        }
    }

    func testModelAndPipHTTPRetriesHonorRetryAfterAndKeepTheLastStatus() throws {
        let test = #"""
        import types

        assert retry_after({"Retry-After": "17"}) == 17
        assert retry_after({"Retry-After": "Thu, 01 Jan 1970 00:00:00 GMT"}) == 0
        waits = []
        time.sleep = waits.append
        response = types.SimpleNamespace(status_code=429, headers={"Retry-After": "17"},
                                         url="https://huggingface.co/model", close=lambda: None)

        def model():
            error = RuntimeError("model download failed")
            error.response = response
            raise error

        try:
            retry_model(model, sleep=waits.append)
        except RuntimeError:
            assert waits == [17, 17, 17]
        else:
            raise AssertionError("model unexpectedly succeeded")

        class Session:
            def send(self, request, **kwargs):
                return response

        def main(args):
            assert args[-1] == "faster-whisper"
            return Session().send(None).status_code

        sys.modules["pip._internal.cli.main"] = types.SimpleNamespace(main=main)
        sys.modules["pip._internal.network.session"] = types.SimpleNamespace(PipSession=Session)
        waits.clear()
        response.url = "https://pypi.org/simple/faster-whisper"
        assert pip_install(["faster-whisper"]) == 429
        assert waits == [17, 17, 17]
        """#
        let library = GuestPluginInstall.python.replacingOccurrences(of: #"if __name__ == "__main__":"#, with: "if False:")
        let (status, output) = try run(library + "\n" + test, using: "/usr/bin/python3")
        XCTAssertEqual(status, 0, output)
        XCTAssertEqual(output, "HTTP 429 from huggingface.co\nHTTP 429 from pypi.org\n")
    }

    func testCheckpointIsUsableOnlyWithTheSameOriginalDiskAndRecipe() throws {
        let target = root.appendingPathComponent("base.raw")
        let copy = root.appendingPathComponent("maintenance.raw")
        try Data("original".utf8).write(to: target)
        try Data("stages".utf8).write(to: copy)
        let whisper = HarnessPlugins.whisper
        let checkpoint = PluginInstallCheckpoint(target: target, plugins: [whisper])
        try checkpoint.save(copy, keepingPrepared: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(try String(contentsOf: checkpoint.resumeSource(), encoding: .utf8), "stages")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "original")
        let transaction = WhisperInstall()
        try FileManager.default.copyItem(at: checkpoint.resumeSource(), to: copy)
        try transaction.replace(target, with: copy)
        XCTAssertThrowsError(try transaction.finish(.failure(HarnessFailure("the second disk failed"))).get())
        XCTAssertEqual(try String(contentsOf: checkpoint.resumeSource(), encoding: .utf8), "stages")
        XCTAssertEqual(PluginInstallCheckpoint(target: target, plugins: [HarnessPlugins.whisper(model: .small)]).resumeSource(), target)

        try Data("new stages".utf8).write(to: copy)
        try checkpoint.save(copy, keepingPrepared: true)
        try Data("the original was replaced".utf8).write(to: target, options: .atomic)
        XCTAssertEqual(PluginInstallCheckpoint(target: target, plugins: [whisper]).resumeSource(), target)
        XCTAssertFalse(FileManager.default.fileExists(atPath: checkpoint.disk.path))
    }
}
