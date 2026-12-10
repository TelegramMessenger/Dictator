import XCTest
@testable import HarnessCore

final class GuestClockTests: XCTestCase {
    private func askClock(privileged: Bool) -> (head: String, json: [String: Any]) {
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        let reply = exchange("GET \(GuestGuardian.clockRoute) HTTP/1.1\r\n\r\n", serve: { proxy.serve(fd: $0, privileged: privileged) })
        return (reply.head, (try? JSONSerialization.jsonObject(with: Data(reply.body.utf8))) as? [String: Any] ?? [:])
    }

    private func runGuardian(_ probe: String) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-c", "__name__ = 'test'\n" + GuestGuardian.serviceScript + "\n" + probe]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, output)
        return output
    }

    func testTheGuardianReadsTheMacsTimeFromAReservedPortOnly() {
        let before = Date().timeIntervalSince1970
        let answer = askClock(privileged: true)
        XCTAssertTrue(answer.head.contains("200"), answer.head)
        let now = answer.json["now"] as? Double ?? 0
        XCTAssertGreaterThanOrEqual(now, before)
        XCTAssertLessThanOrEqual(now, Date().timeIntervalSince1970)
        XCTAssertTrue(askClock(privileged: false).head.contains("403"))
    }

    func testTheGuardianStepsTheVMClockToTheMacsTimeOnlyWhenItDrifts() throws {
        let output = try runGuardian(#"""
import json
import time

answers = []
steps = []
logged = []
log = logged.append
set_clock = steps.append
privileged = lambda method, path, body=None, timeout=40: answers.pop(0)
mac_now = lambda offset: (200, json.dumps({"now": time.time() + offset}).encode())

answers.append(mac_now(13 * 3600))
assert sync_clock() > 13 * 3600 - 1
assert len(steps) == 1 and abs(steps[0] - time.time() - 13 * 3600) < 1
assert "46800 s behind" in logged[0], logged

answers.append(mac_now(-120))
assert sync_clock() < -119
assert len(steps) == 2 and "120 s ahead" in logged[1], logged

answers.append(mac_now(0.2))
sync_clock()
answers.append((403, b'{"error": "only root"}'))
assert sync_clock() == 0.0
answers.append((200, b'{"now": "soon"}'))
assert sync_clock() == 0.0
assert len(steps) == 2 and len(logged) == 2
print("clock follows the Mac")
"""#)
        XCTAssertTrue(output.contains("clock follows the Mac"), output)
    }

    func testTheGuardianKeepsTheClockAndTheBootScriptTurnsOffTheUnreachableNTPClient() {
        XCTAssertTrue(GuestGuardian.serviceScript.contains("threading.Thread(target=clock_keeper, daemon=True).start()"))
        XCTAssertTrue(GuestGuardian.serviceScript.contains("CLOCK_ROUTE = \"\(GuestGuardian.clockRoute)\""))
        for internet in [true, false] {
            XCTAssertTrue(GuestGuardian.bootScript(internet: internet).contains("systemctl mask --now systemd-timesyncd.service"))
        }
    }
}
