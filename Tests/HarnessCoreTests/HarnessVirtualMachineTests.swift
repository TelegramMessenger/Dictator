import XCTest
@testable import HarnessCore

final class HarnessVirtualMachineTests: XCTestCase {
    func testCancellingTheStopTimeoutReleasesTheMachine() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let paths = HarnessPaths(root: root)
        let journal = Journal(url: nil)
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "", journal: journal, usageURL: nil)
        for mode in [HarnessVirtualMachine.Mode.provision, .maintenance] {
            weak var stopped: HarnessVirtualMachine?
            autoreleasepool {
                let machine = HarnessVirtualMachine(paths: paths, config: .default, mode: mode, proxy: proxy, journal: journal)
                stopped = machine
                let timeout = machine.scheduleStop(after: 3600, channel: "test")
                machine.onStop = { _ in timeout.cancel() }
                machine.onStop?(nil)
                XCTAssertTrue(timeout.isCancelled)
            }
            XCTAssertNil(stopped)
        }
    }
}
