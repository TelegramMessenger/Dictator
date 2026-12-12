import XCTest
@testable import AgentHarnessApp

final class AppPresencePolicyTests: XCTestCase {
    func testMenuBarOnlyDoesNotRequireAgentSetup() {
        let policy = AppPresencePolicy(menuBarOnly: true)
        XCTAssertEqual(policy.activationPolicy, .accessory)
        for done in [false, true] {
            XCTAssertFalse(policy.opensWindowAtLaunch(launchedAtLogin: false, setupDone: done))
            XCTAssertFalse(policy.opensWindowAtLaunch(launchedAtLogin: true, setupDone: done))
        }
    }

    func testDefaultOnlySkipsWindowAtLoginAfterSetup() {
        let policy = AppPresencePolicy(menuBarOnly: false)
        XCTAssertEqual(policy.activationPolicy, .regular)
        XCTAssertTrue(policy.opensWindowAtLaunch(launchedAtLogin: false, setupDone: false))
        XCTAssertTrue(policy.opensWindowAtLaunch(launchedAtLogin: false, setupDone: true))
        XCTAssertTrue(policy.opensWindowAtLaunch(launchedAtLogin: true, setupDone: false))
        XCTAssertFalse(policy.opensWindowAtLaunch(launchedAtLogin: true, setupDone: true))
    }
}
