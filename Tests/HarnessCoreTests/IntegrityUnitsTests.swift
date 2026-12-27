import XCTest
@testable import HarnessCore

final class IntegrityUnitsTests: XCTestCase {
    private final class Fixture {
        let watch = IntegrityWatch()
        var units: String? = "original"
        var file = "original"
        var notices: [IntegrityWatch.Notice] = []
        var snapshots = 0
        var attempted = 0
        var restoreUnits = false
        var stopFailed = false

        init() {
            watch.watched = { _ in true }
            watch.deliver = { $0() }
            watch.notify = { [unowned self] in notices.append($0); return nil }
            watch.exec = { [unowned self] mode, input in
                let path = ".config/systemd/user/report.service"
                if mode == "live" { return .success(#"{"live":0}"#) }
                if mode == "snapshot" {
                    snapshots += 1
                    var entries: [String: Any] = [path: ["t": "f", "h": file, "o": true]]
                    if let units {
                        entries["@units"] = ["t": "c", "h": units, "o": true]
                    }
                    return .success(Self.json(["entries": entries]))
                }
                guard mode == "restore", let input,
                      let plan = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
                      let items = plan["items"] as? [[String: Any]] else {
                    return .failure(HarnessFailure("unexpected operation"))
                }
                var done: [String] = []
                var failed: [String: String] = [:]
                for item in items {
                    guard let name = item["p"] as? String else { continue }
                    XCTAssertEqual((item["e"] as? [String: Any])?["h"] as? String, "original")
                    if name == "@units" {
                        attempted += 1
                        if stopFailed {
                            failed[name] = "still active"
                            continue
                        }
                        if restoreUnits { units = "original" }
                    } else if name == path {
                        file = "original"
                    }
                    done.append(name)
                }
                // Older guests can report done even when there was nothing to stop.
                return .success(Self.json(["done": done, "failed": failed]))
            }
        }

        static func json(_ object: [String: Any]) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        }

        func turn() {
            watch.began("topic")
            watch.ended("topic", waiting: true)
        }
    }

    func testPersistentUnitDriftIsCheckedAtBothBoundariesButReportedOnce() {
        let fixture = Fixture()
        fixture.turn()
        fixture.units = "inactive"
        for _ in 0..<21 { fixture.turn() }
        XCTAssertGreaterThanOrEqual(fixture.snapshots, 44)
        XCTAssertEqual(fixture.notices.count, 1)
        XCTAssertTrue(fixture.watch.hasUnresolvedUnits)
        XCTAssertEqual(fixture.notices.first?.undone, [])
        XCTAssertEqual(fixture.notices.first?.failed, ["systemd user services"])
        fixture.units = "different"
        fixture.turn()
        XCTAssertEqual(fixture.notices.count, 2)
        fixture.units = "original"
        fixture.turn()
        XCTAssertFalse(fixture.watch.hasUnresolvedUnits)
        fixture.units = "different"
        fixture.turn()
        XCTAssertEqual(fixture.notices.count, 3)
    }

    func testUnitDriftDoesNotHideFileChangesOrStopFailures() {
        let fixture = Fixture()
        fixture.turn()
        fixture.units = "inactive"
        fixture.turn()
        fixture.file = "edited"
        fixture.turn()
        XCTAssertEqual(fixture.file, "original")
        XCTAssertEqual(fixture.notices.count, 2)
        XCTAssertEqual(fixture.notices.last?.undone, ["~/.config/systemd/user/report.service"])
        fixture.units = "new service"
        fixture.stopFailed = true
        fixture.turn()
        XCTAssertEqual(fixture.notices.count, 4)
        fixture.stopFailed = false
        fixture.restoreUnits = true
        fixture.turn()
        XCTAssertEqual(fixture.units, "original")
        XCTAssertFalse(fixture.watch.hasUnresolvedUnits)
        XCTAssertEqual(fixture.notices.last?.undone, ["systemd user services"])
        fixture.turn()
        XCTAssertEqual(fixture.notices.count, 5)
    }

    func testAnUnavailableUnitListingDoesNotReplaceTheTrustedSnapshot() {
        let fixture = Fixture()
        fixture.turn()
        fixture.units = nil
        fixture.turn()
        XCTAssertEqual(fixture.attempted, 0)
        XCTAssertEqual(fixture.notices.first?.failed, ["systemd user services"])
        fixture.units = "new service"
        fixture.restoreUnits = true
        fixture.turn()
        XCTAssertEqual(fixture.units, "original")
        XCTAssertFalse(fixture.watch.hasUnresolvedUnits)
        XCTAssertEqual(fixture.notices.last?.undone, ["systemd user services"])
    }

    func testOverlappingTurnsDoNotAdoptAnUnresolvedUnitChange() {
        let fixture = Fixture()
        fixture.watch.began("first")
        fixture.units = "inactive"
        fixture.watch.began("second")
        fixture.watch.ended("first", waiting: true)
        fixture.watch.ended("second", waiting: true)
        XCTAssertTrue(fixture.watch.hasUnresolvedUnits)
        XCTAssertEqual(fixture.notices.count, 1)
        fixture.restoreUnits = true
        fixture.turn()
        XCTAssertEqual(fixture.units, "original")
        XCTAssertFalse(fixture.watch.hasUnresolvedUnits)
    }

    func testACleanTurnCanObserveResolutionBeforeTheSameDriftRecurs() {
        let fixture = Fixture()
        fixture.turn()
        fixture.units = "inactive"
        fixture.turn()
        fixture.watch.watched = { $0 != "clean" }
        fixture.watch.began("clean")
        fixture.units = "original"
        fixture.watch.ended("clean", waiting: true)
        XCTAssertFalse(fixture.watch.hasUnresolvedUnits)
        fixture.units = "inactive"
        fixture.turn()
        XCTAssertEqual(fixture.notices.count, 2)
    }

    func testGuestChecksTheObservedUnitStateAndDistinguishesFailedListingsFromEmptyOnes() throws {
        let probe = #"""
import contextlib, io
baseline = b"existing.service loaded active running\n"
extra = b"extra.service loaded active running Extra service\n"
read = lambda digest: baseline
user_command = lambda command: command
commands = []

def run(command, data=None):
    if "list-units" in command:
        return next(listings)
    commands.append(command)
    return 0, b""

def check(*responses):
    global listings
    listings = iter(responses)
    commands.clear()
    sys.stdin = io.TextIOWrapper(io.BytesIO(b'{"items":[{"p":"@units","e":{"h":"original"}}]}'))
    output = io.StringIO()
    with contextlib.redirect_stdout(output):
        restore()
    return json.loads(output.getvalue())

class MemoryStore:
    def keep(self, digest, data):
        return True

for status in (None, 1, 0):
    listings = iter([(status, b"")])
    entries = {}
    pseudo(entries, MemoryStore(), "@units", UNIT_LIST)
    assert ("@units" in entries) == (status == 0), entries

drift = check((0, b"existing.service loaded inactive dead\n"))
assert drift["units_pending"] and not drift["done"] and not commands, drift
assert "@units" in check((1, b""))["failed"]
active = (0, baseline + extra)
fixed = check(active, (0, baseline))
assert fixed["done"] == ["@units"] and not fixed["units_pending"], fixed
assert [cmd[-3:] for cmd in commands] == [["stop", "--", "extra.service"], ["disable", "--", "extra.service"]], commands
assert "@units" in check(active, active)["failed"]
assert "@units" in check(active, (1, b""))["failed"]
"""#
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        task.arguments = ["-I", "-S", "-c", "__name__ = 'test'\n" + IntegrityWatch.script + "\n" + probe]
        let pipe = Pipe()
        task.standardError = pipe
        try task.run()
        let errors = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0, String(decoding: errors, as: UTF8.self))
    }
}
