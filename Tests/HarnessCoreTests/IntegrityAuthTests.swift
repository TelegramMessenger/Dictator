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

    private func watch(home: URL) -> IntegrityWatch {
        let watch = IntegrityWatch()
        watch.exec = { mode, input in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = Array(IntegrityWatch.argv(mode).dropFirst())
            process.environment = ["HOME": home.path, "PATH": home.appendingPathComponent("no-tools").path, "LANG": "C.UTF-8"]
            process.currentDirectoryURL = home
            let output = Pipe(), feed = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = feed
            do { try process.run() } catch { return .failure(HarnessFailure("\(error)")) }
            feed.fileHandleForWriting.write(input ?? Data())
            try? feed.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? .success(String(decoding: data, as: UTF8.self)) : .failure(HarnessFailure("exit \(process.terminationStatus)"))
        }
        return watch
    }

    func testRuntimeCountersDoNotAskButCredentialChangesStillRestoreTheExactFile() throws {
        let home = try home(), watch = watch(home: home)
        _ = try write(fixture(), home: home)
        watch.watched = { _ in true }
        watch.deliver = { $0() }
        var notices: [IntegrityWatch.Notice] = []
        watch.notify = { notices.append($0); return false }
        for count in 10...12 {
            watch.began("chat")
            _ = try write(fixture(count: count, stamp: "2026-12-08T12:00:\(count)+00:00"), home: home)
            watch.ended("chat", waiting: true)
        }
        XCTAssertTrue(notices.isEmpty)
        let baseline = try Data(contentsOf: home.appendingPathComponent(path))
        watch.began("chat")
        var tampered = fixture(count: 13)
        tampered["active_provider"] = "attacker"
        _ = try write(tampered, home: home)
        watch.ended("chat", waiting: true)
        XCTAssertEqual(notices.count, 1)
        XCTAssertEqual(notices.first?.undone, ["~/.hermes/auth.json"])
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(path)), baseline)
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
            XCTAssertNil(after[path]?.authHash)
            XCTAssertEqual(IntegrityWatch.changes(from: before, to: after).map(\.path), [path])
        }
        let raw = String(decoding: try write(fixture(), home: home), as: UTF8.self)
        for bad in ["{broken", raw.replacingOccurrences(of: "\"version\":1", with: "\"version\":1,\"version\":2"), raw.replacingOccurrences(of: "\"version\":1", with: "\"version\":NaN")] {
            try Data(bad.utf8).write(to: home.appendingPathComponent(path))
            let after = try watch.fingerprint().get().entries
            XCTAssertNil(after[path]?.authHash)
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

    func testNormalizedHashIsScopedAndRawRestoreHashSurvivesSerialization() throws {
        let before = IntegrityWatch.Entry(kind: "f", mode: 0o600, hash: "raw-before", stored: true, authHash: "same-auth")
        let after = IntegrityWatch.Entry(kind: "f", mode: 0o600, hash: "raw-after", stored: true, authHash: "same-auth")
        XCTAssertTrue(IntegrityWatch.changes(from: [path: before], to: [path: after]).isEmpty)
        let other = ".hermes/config.yaml"
        XCTAssertEqual(IntegrityWatch.changes(from: [other: before], to: [other: after]).map(\.path), [other])
        let parsed = try XCTUnwrap(IntegrityWatch.Entry(before.json))
        XCTAssertEqual(parsed, before)
        XCTAssertEqual(parsed.hash, "raw-before")
        let legacy = IntegrityWatch.Entry(kind: "f", mode: 0o600, hash: "raw-before", stored: true)
        XCTAssertEqual(IntegrityWatch.changes(from: [path: legacy], to: [path: after]).map(\.path), [path])
    }
}
