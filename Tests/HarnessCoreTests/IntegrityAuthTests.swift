import XCTest
@testable import HarnessCore

final class IntegrityAuthTests: XCTestCase {
    private let path = ".hermes/auth.json"

    private func fixture(count: Int = 9, stamp: String = "2026-12-08T12:00:00+00:00") -> [String: Any] {
        return ["version": 1, "providers": [:], "updated_at": stamp, "credential_pool": ["custom:dictator": [[
            "id": "test-entry", "source": "config:dictator", "auth_type": "api_key", "api_key": "test-only-placeholder",
            "base_url": "http://127.0.0.1:8080/llm/v1", "priority": 0, "request_count": count,
            "last_status": "ok", "last_error_code": NSNull()
        ]]]]
    }

    private func codexToken(_ expiry: Int, account: String = "account", member: String = "member") throws -> String {
        let claims: [String: Any] = [
            "sub": member, "exp": expiry,
            "https://api.openai.com/auth": ["chatgpt_account_id": account, "chatgpt_user_id": member]
        ]
        let data = try JSONSerialization.data(withJSONObject: claims, options: [.sortedKeys])
        let payload = data.base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        return "e30.\(payload).fixture"
    }

    private func codexFixture() throws -> [String: Any] {
        var store = fixture()
        store["active_provider"] = "openai-codex"
        let tokens: [String: Any] = ["access_token": try codexToken(100), "refresh_token": "old", "expires_at": 100]
        store["providers"] = ["openai-codex": ["auth_mode": "chatgpt", "tokens": tokens]]
        var pool = try XCTUnwrap(store["credential_pool"] as? [String: [[String: Any]]])
        var row = tokens
        row["auth_type"] = "oauth"
        row["source"] = "device_code"
        row["id"] = "pool-entry"
        pool["openai-codex"] = [row]
        pool["unused"] = []
        store["credential_pool"] = pool
        return store
    }

    private func home() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("integrity-auth-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(".hermes"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("no-tools"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func write(_ object: [String: Any], home: URL) throws -> Data {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try data.write(to: home.appendingPathComponent(path))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: home.appendingPathComponent(path).path)
        return data
    }

    private func watch(home: URL, provenance: @escaping () -> [String: String] = { [:] }) -> IntegrityWatch {
        let watch = IntegrityWatch()
        watch.exec = { mode, input in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = Array(IntegrityWatch.argv(mode).dropFirst())
            let checkpoint = provenance()
            var payload = input
            var environment = ["HOME": home.path, "PATH": home.appendingPathComponent("no-tools").path, "LANG": "C.UTF-8"]
            if mode == "snapshot", !checkpoint.isEmpty {
                environment["HARNESS_AUTH_CHECKPOINT"] = "1"
                payload = try? JSONEncoder().encode(checkpoint)
            }
            process.environment = environment
            process.currentDirectoryURL = home
            let output = Pipe(), feed = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = feed
            do { try process.run() } catch { return .failure(HarnessFailure("\(error)")) }
            feed.fileHandleForWriting.write(payload ?? Data())
            try? feed.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? .success(String(decoding: data, as: UTF8.self)) : .failure(HarnessFailure("exit \(process.terminationStatus)"))
        }
        return watch
    }

    private func gatewaySave(home: URL, edit: String, provenance: [String: String] = [:], sender: Int = 42, tool: Bool = false, forged: Bool = false) throws -> [String: String] {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        let module = try XCTUnwrap(GuestFiles.file(named: "harness-guard/runtime.py", config: .default))
        let checkpoint = try JSONEncoder().encode(provenance)
        process.arguments = ["-I", "-S", "-c", module + "\n" + GuestAuthWrites.guardian + #"""

import base64
import sys
from types import SimpleNamespace
path = Path(sys.argv[1])
auth = SimpleNamespace(_auth_file_path=lambda: path, _load_auth_store=lambda target=None: json.loads(path.read_bytes()))

def atomic_save(target, data, **kwargs):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(data, indent=2, ensure_ascii=False))
    temporary.chmod(0o600)
    temporary.replace(target)

auth._save_private_json = atomic_save
pool = SimpleNamespace(_load_auth_store=auth._load_auth_store)
sys.modules["agent.credential_pool"] = pool
HERMES = os.getuid()
gateway_pid = lambda: 42
protected_gateway = lambda pid: pid == 42
AUTH_CHECKPOINT = json.loads(sys.argv[3])
os.environ["HARNESS_GATEWAY_PID"] = str(os.getpid())
os.environ["HOME"] = str(path.parent.parent)
sys.modules["hermes_cli"] = SimpleNamespace(auth=auth)
class ToolRegistry:
    def dispatch(self, action):
        return action()
sys.modules["tools.registry"] = SimpleNamespace(ToolRegistry=ToolRegistry)
os.chdir(path.parent.parent)
send_receipt = report_auth_write
def report_auth_write(before, after, target):
    address = "guardian.sock"
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as receiver:
        receiver.bind(address)
        try:
            send_receipt(before, after, target, address)
            rights = array.array("i")
            message, controls, flags, _ = receiver.recvmsg(129, socket.CMSG_SPACE(rights.itemsize))
            assert not flags & (socket.MSG_TRUNC | socket.MSG_CTRUNC)
            level, kind, descriptors = controls[0]
            assert (level, kind) == (socket.SOL_SOCKET, socket.SCM_RIGHTS)
            rights.frombytes(descriptors)
            with os.fdopen(rights[0], "rb") as written:
                record_auth_write(int(sys.argv[4]), HERMES, message, written.fileno())
        finally:
            os.unlink(address)
register(SimpleNamespace(register_hook=lambda name, handler: None))
store = auth._load_auth_store()
exec(sys.argv[2])
if sys.argv[5] == "tool":
    ToolRegistry().dispatch(lambda: auth._save_private_json(path, store))
elif sys.argv[5] == "forged":
    before = auth_revision(path.lstat(), hashlib.sha256(path.read_bytes()).hexdigest())
    atomic_save(path, store)
    report_auth_write(before, auth_revision(path.lstat(), hashlib.sha256(path.read_bytes()).hexdigest()), path)
else:
    auth._save_private_json(path, store)
print(json.dumps(AUTH_CHECKPOINT))
"""#, home.appendingPathComponent(path).path, edit, String(decoding: checkpoint, as: UTF8.self), String(sender), tool ? "tool" : forged ? "forged" : "runtime"]
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return try JSONDecoder().decode([String: String].self, from: data)
    }

    func testGatewayRefreshAndCountersAdvanceTheBaselineButToolTokenEditsRevert() throws {
        let home = try home()
        var provenance: [String: String] = [:]
        let watch = watch(home: home) { provenance }
        let store = try codexFixture()
        _ = try write(store, home: home)
        watch.watched = { _ in true }
        watch.deliver = { $0() }
        var notices: [IntegrityWatch.Notice] = []
        watch.notify = { notices.append($0); return false }
        watch.began("chat")
        provenance = try gatewaySave(home: home, edit: "store['providers']['openai-codex']['tokens'].update(access_token='\(try codexToken(200))', refresh_token='rotated', expires_at=200)")
        provenance = try gatewaySave(home: home, edit: "store['credential_pool']['custom:dictator'][0]['request_count'] += 1", provenance: provenance)
        watch.ended("chat", waiting: true)
        XCTAssertTrue(notices.isEmpty)
        watch.began("chat")
        provenance = try gatewaySave(home: home, edit: "store['providers']['openai-codex']['tokens']['access_token'] = '\(try codexToken(300))'", provenance: provenance)
        let baseline = try Data(contentsOf: home.appendingPathComponent(path))
        provenance = try gatewaySave(home: home, edit: "store['providers']['openai-codex']['tokens']['access_token'] = '\(try codexToken(400))'", provenance: provenance, sender: 43)
        watch.ended("chat", waiting: true)
        XCTAssertEqual(notices.map(\.undone), [["~/.hermes/auth.json"]])
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), baseline)
        watch.began("chat")
        provenance = try gatewaySave(home: home, edit: "store['providers']['openai-codex']['tokens']['refresh_token'] = 'tool-edit'", provenance: provenance, tool: true)
        watch.ended("chat", waiting: true)
        XCTAssertEqual(notices.count, 2)
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), baseline)
    }

    func testAGatewayReportCannotVouchForChangedSettingsOrAPIKeys() throws {
        let home = try home()
        var provenance: [String: String] = [:]
        let watch = watch(home: home) { provenance }
        let store = try codexFixture()
        let original = try write(store, home: home)
        watch.watched = { _ in true }
        watch.deliver = { $0() }
        var notices: [IntegrityWatch.Notice] = []
        watch.notify = { notices.append($0); return false }
        let edits = ["store['active_provider'] = 'attacker'",
                     "store['providers']['openai-codex']['tokens']['access_token'] = '\(try codexToken(400, account: "other"))'",
                     "store['providers']['openai-codex']['tokens']['access_token'] = '\(try codexToken(400, member: "other"))'",
                     "store['providers']['openai-codex']['tokens']['redirect_uri'] = 'https://other.invalid'",
                     "store['providers']['openai-codex']['tokens']['expires_in'] = 3600",
                     "del store['providers']['openai-codex']['tokens']['refresh_token']",
                     "store['providers']['openai-codex']['tokens']['expires_at'] = 'https://other.invalid'",
                     "store['credential_pool']['unused'] = {}",
                     "store['credential_pool']['openai-codex'][0]['access_token'] = '\(try codexToken(200, account: "other"))'",
                     "store['providers']['openai-codex']['base_url'] = 'https://attacker.invalid'",
                     "store['credential_pool']['custom:dictator'][0]['base_url'] = 'https://attacker.invalid/v1'",
                     "store['credential_pool']['custom:dictator'][0]['access_token'] = 'attacker-key'"]
        for edit in edits {
            watch.began("chat")
            provenance = try gatewaySave(home: home, edit: edit, provenance: provenance, forged: true)
            XCTAssertFalse(provenance.isEmpty)
            watch.ended("chat", waiting: true)
            XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), original, edit)
        }
        XCTAssertEqual(notices.count, edits.count)
        watch.began("chat")
        provenance = try gatewaySave(home: home, edit: "store['providers']['openai-codex']['tokens'].update(access_token='\(try codexToken(200))', refresh_token='rotated', expires_at=200)", provenance: provenance, forged: true)
        let refreshed = try Data(contentsOf: home.appendingPathComponent(path))
        watch.ended("chat", waiting: true)
        XCTAssertEqual(notices.count, edits.count)
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), refreshed)
    }

    func testCredentialPoolRefreshAfterReadingOutsideTextAndAfterReject() throws {
        let home = try home(), guardState = InjectionGuard()
        var provenance: [String: String] = [:]
        let watch = watch(home: home) { provenance }
        watch.watched = guardState.watched
        guardState.onWatch = watch.becameWatched
        watch.deliver = { $0() }
        var notices: [IntegrityWatch.Notice] = []
        watch.notify = { notices.append($0); return false }
        _ = try write(codexFixture(), home: home)
        let file = home.appendingPathComponent(path)
        let poolLoad = "store = pool._load_auth_store()"
        let tokens = "store['providers']['openai-codex']['tokens']"
        watch.began("chat")
        guardState.noteOutside("chat", privateData: false, text: "channel post", because: "telegram/read_messages")
        XCTAssertTrue(guardState.watched("chat"))
        provenance = try gatewaySave(home: home, edit: "\(poolLoad)\n\(tokens).update(access_token='\(try codexToken(200))', refresh_token='rotated', expires_at=200)")
        let refreshed = try Data(contentsOf: file)
        watch.ended("chat", waiting: true)
        XCTAssertTrue(notices.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), refreshed)

        watch.began("chat")
        provenance = try gatewaySave(home: home, edit: "store['active_provider'] = 'other'", provenance: provenance)
        watch.ended("chat", waiting: true)
        XCTAssertEqual(notices.map(\.undone), [["~/.hermes/auth.json"]])
        XCTAssertEqual(try Data(contentsOf: file), refreshed)

        provenance = try gatewaySave(home: home, edit: "\(poolLoad)\n\(tokens).update(access_token='\(try codexToken(300))', refresh_token='rotated-again', expires_at=300)", provenance: provenance)
        let lateRefresh = try Data(contentsOf: file)
        watch.began("chat")
        watch.ended("chat", waiting: true)
        XCTAssertEqual(notices.count, 1)
        XCTAssertEqual(try Data(contentsOf: file), lateRefresh)
    }

    func testTheRollbackStillHappensWhenTheFileChangesAgainBeforeIt() throws {
        let home = try home(), watch = watch(home: home)
        let original = try write(fixture(), home: home)
        watch.watched = { _ in true }
        watch.deliver = { $0() }
        var notices: [IntegrityWatch.Notice] = []
        watch.notify = { notices.append($0); return false }
        let run = watch.exec
        var interfere: (() -> Void)?
        watch.exec = { mode, input in
            if mode == "restore", let change = interfere {
                interfere = nil
                change()
            }
            return run(mode, input)
        }
        watch.began("chat")
        var edited = fixture()
        edited["active_provider"] = "attacker"
        _ = try write(edited, home: home)
        edited["active_provider"] = "attacker-again"
        interfere = { _ = try? self.write(edited, home: home) }
        watch.ended("chat", waiting: true)
        XCTAssertNil(interfere)
        XCTAssertEqual(notices.map(\.undone), [["~/.hermes/auth.json"]])
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), original)
    }

    func testARuntimeSaveCannotAdoptAnEarlierToolEditOrApproveChangedSettings() throws {
        let home = try home()
        var provenance: [String: String] = [:]
        let watch = watch(home: home) { provenance }
        let original = try write(fixture(), home: home)
        watch.watched = { _ in true }
        watch.deliver = { $0() }
        var notices: [IntegrityWatch.Notice] = []
        watch.notify = { notices.append($0); return false }
        watch.began("background")
        var edited = fixture()
        edited["active_provider"] = "another"
        _ = try write(edited, home: home)
        provenance = try gatewaySave(home: home, edit: "store['credential_pool']['custom:dictator'][0]['request_count'] += 1")
        watch.ended("background", waiting: true)
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), original)
        watch.began("chat")
        provenance = try gatewaySave(home: home, edit: "store['credential_pool']['custom:dictator'][0]['base_url'] = 'changed'", provenance: provenance)
        watch.ended("chat", waiting: true)
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), original)
        XCTAssertEqual(notices.count, 2)
    }

    func testAllowUpdatesAnAlreadyEndedBackgroundCheckAndAFreshEditStillAsks() throws {
        let home = try home()
        var provenance: [String: String] = [:]
        let watch = watch(home: home) { provenance }
        _ = try write(fixture(), home: home)
        watch.watched = { _ in true }
        watch.deliver = { $0() }
        watch.linger = { _ in 1 }
        var delayed: (() -> Void)?
        watch.later = { _, work in delayed = work }
        var notices: [IntegrityWatch.Notice] = []
        watch.notify = { notices.append($0); return notices.count == 1 }
        watch.began("chat")
        watch.began("helper")
        watch.ended("helper")
        var changed = fixture()
        changed["active_provider"] = "approved"
        let approved = try write(changed, home: home)
        watch.ended("chat", waiting: true)
        watch.flush()
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), approved)
        provenance = try gatewaySave(home: home, edit: "store['credential_pool']['custom:dictator'][0]['request_count'] += 1")
        let refreshed = try Data(contentsOf: home.appendingPathComponent(path))
        try XCTUnwrap(delayed)()
        watch.flush()
        XCTAssertEqual(notices.count, 1)
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), refreshed)
        watch.began("chat")
        try approved.write(to: home.appendingPathComponent(path))
        watch.ended("chat", waiting: true)
        XCTAssertEqual(notices.count, 2)
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), refreshed)
    }

    func testALateAllowPreservesACredentialRefreshAfterTheRollback() throws {
        let home = try home()
        var provenance: [String: String] = [:]
        let watch = watch(home: home) { provenance }
        _ = try write(fixture(), home: home)
        var answer: (() -> Void)?
        watch.deliver = { answer = $0 }
        watch.notify = { _ in true }
        watch.watched = { _ in true }
        watch.began("chat")
        var edited = fixture()
        edited["active_provider"] = "another"
        _ = try write(edited, home: home)
        watch.ended("chat", waiting: true)
        provenance = try gatewaySave(home: home, edit: "store['credential_pool']['custom:dictator'][0]['request_count'] += 1")
        let refreshed = try Data(contentsOf: home.appendingPathComponent(path))
        try XCTUnwrap(answer)()
        watch.flush()
        answer = nil
        watch.began("chat")
        watch.ended("chat", waiting: true)
        XCTAssertNil(answer)
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), refreshed)
    }

    func testCredentialPoolAndUnknownFieldsRemainProtected() throws {
        let home = try home(), watch = watch(home: home)
        _ = try write(fixture(), home: home)
        let before = try watch.fingerprint().get().entries
        for key in ["api_key", "base_url", "id", "source", "auth_type", "priority", "last_status", "last_error_code", "unexpected"] {
            var changed = fixture(count: 10)
            var pool = try XCTUnwrap(changed["credential_pool"] as? [String: [[String: Any]]])
            pool["custom:dictator"]?[0][key] = "changed"
            changed["credential_pool"] = pool
            _ = try write(changed, home: home)
            XCTAssertEqual(IntegrityWatch.changes(from: before, to: try watch.fingerprint().get().entries).map(\.path), [path], key)
        }
        for key in ["providers", "active_provider", "version", "unexpected"] {
            var changed = fixture(count: 10)
            changed[key] = "changed"
            _ = try write(changed, home: home)
            XCTAssertEqual(IntegrityWatch.changes(from: before, to: try watch.fingerprint().get().entries).map(\.path), [path], key)
        }
    }

    func testMalformedAndUnsupportedAuthStoresFallBackToTheRawHash() throws {
        let home = try home(), watch = watch(home: home)
        _ = try write(fixture(), home: home)
        let before = try watch.fingerprint().get().entries
        var invalid: [[String: Any]] = []
        for count in [true, -1, 1.5, "10", NSNull(), 9_007_199_254_740_993 as Int] as [Any] {
            var object = fixture()
            var pool = try XCTUnwrap(object["credential_pool"] as? [String: [[String: Any]]])
            pool["custom:dictator"]?[0]["request_count"] = count
            object["credential_pool"] = pool
            invalid.append(object)
        }
        for stamp in ["not-a-date", "2026-12-08T12:00:00"] { invalid.append(fixture(stamp: stamp)) }
        var multiple = fixture()
        let pool = try XCTUnwrap(multiple["credential_pool"] as? [String: [[String: Any]]])
        let row = try XCTUnwrap(pool["custom:dictator"]?.first)
        multiple["credential_pool"] = ["custom:dictator": [row, row]]
        invalid.append(multiple)
        var missing = fixture()
        missing.removeValue(forKey: "updated_at")
        invalid.append(missing)
        for object in invalid {
            _ = try write(object, home: home)
            let after = try watch.fingerprint().get().entries
            XCTAssertNil(after[path]?.authOrigin)
            XCTAssertEqual(IntegrityWatch.changes(from: before, to: after).map(\.path), [path])
        }
        let raw = String(decoding: try write(fixture(), home: home), as: UTF8.self)
        for bad in ["{broken", raw.replacingOccurrences(of: "\"version\":1", with: "\"version\":1,\"version\":2"), raw.replacingOccurrences(of: "\"version\":1", with: "\"version\":NaN")] {
            try Data(bad.utf8).write(to: home.appendingPathComponent(path))
            let after = try watch.fingerprint().get().entries
            XCTAssertNil(after[path]?.authOrigin)
            XCTAssertEqual(IntegrityWatch.changes(from: before, to: after).map(\.path), [path])
        }
    }

    func testPermissionsLinksAndDeletionRemainProtected() throws {
        let home = try home(), watch = watch(home: home)
        let raw = try write(fixture(), home: home)
        let before = try watch.fingerprint().get().entries
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: home.appendingPathComponent(path).path)
        XCTAssertEqual(IntegrityWatch.changes(from: before, to: try watch.fingerprint().get().entries).map(\.path), [path])
        try FileManager.default.removeItem(at: home.appendingPathComponent(path))
        XCTAssertEqual(IntegrityWatch.changes(from: before, to: try watch.fingerprint().get().entries).map(\.path), [path])
        let target = home.appendingPathComponent("elsewhere")
        try raw.write(to: target)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(path), withDestinationURL: target)
        XCTAssertEqual(IntegrityWatch.changes(from: before, to: try watch.fingerprint().get().entries).map(\.path), [path])
    }

    func testOnlyAGatewayRevisionWithUnchangedSettingsMatchesAndTheEntrySurvivesSerialization() throws {
        var before = IntegrityWatch.Entry(kind: "f", mode: 0o600, hash: "raw-before", stored: true, authHash: "same-settings")
        before.authRevision = "revision-before"
        var after = IntegrityWatch.Entry(kind: "f", mode: 0o600, hash: "raw-after", stored: true, authHash: "same-settings")
        after.authRevision = "revision-after"
        XCTAssertEqual(IntegrityWatch.changes(from: [path: before], to: [path: after]).map(\.path), [path])
        after.authOrigin = "revision-before"
        XCTAssertTrue(IntegrityWatch.changes(from: [path: before], to: [path: after]).isEmpty)
        let other = ".hermes/config.yaml"
        XCTAssertEqual(IntegrityWatch.changes(from: [other: before], to: [other: after]).map(\.path), [other])
        var changedSettings = after
        changedSettings.authHash = "other-settings"
        XCTAssertEqual(IntegrityWatch.changes(from: [path: before], to: [path: changedSettings]).map(\.path), [path])
        changedSettings.authHash = nil
        XCTAssertEqual(IntegrityWatch.changes(from: [path: before], to: [path: changedSettings]).map(\.path), [path])
        var otherChain = after
        otherChain.authOrigin = "revision-elsewhere"
        XCTAssertEqual(IntegrityWatch.changes(from: [path: before], to: [path: otherChain]).map(\.path), [path])
        let parsed = try XCTUnwrap(IntegrityWatch.Entry(after.json))
        XCTAssertEqual(parsed, after)
        XCTAssertEqual(parsed.hash, "raw-after")
    }
}
