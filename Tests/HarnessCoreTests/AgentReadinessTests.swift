import XCTest
@testable import HarnessCore

final class AgentReadinessTests: XCTestCase {
    func testHealthWatchReturnsAndReleasesARemovedLinkBeforeTheFirstTick() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: UUID().uuidString))
        let returned = expectation(description: "watch scheduled")
        let released: XCTestExpectation
        do {
            let link = AgentLink(apiKey: "", sessions: AgentSessions(url: nil), journal: Journal(url: nil)) {
                XCTFail("a removed link should not be probed")
                throw HarnessFailure("Guest stopped")
            }
            released = XCTNSPredicateExpectation(predicate: NSPredicate { [weak link] _, _ in link == nil }, object: nil)
            harness.stateLock.withLock { harness.currentLink = link }
            DispatchQueue.global().async {
                harness.watch(link)
                returned.fulfill()
            }
        }
        wait(for: [returned], timeout: 2)
        harness.stateLock.withLock { harness.currentLink = nil }
        wait(for: [released], timeout: 2)
    }

    func testReadinessWaitStopsProbingWhenItsLinkIsRemoved() {
        var current = true
        var probes = 0
        var uptime: TimeInterval = 0
        let link = AgentLink(apiKey: "", sessions: AgentSessions(url: nil), journal: Journal(url: nil)) {
            probes += 1
            current = false
            throw HarnessFailure("Guest stopped")
        }

        XCTAssertFalse(link.waitUntilReady(timeout: 4, shouldContinue: { current }, uptime: {
            defer { uptime += 1 }
            return uptime
        }))
        XCTAssertEqual(probes, 1)
        XCTAssertFalse(link.isReady)
    }

    func testReadinessWaitIgnoresAHealthyReplyFromAReplacedLink() {
        let guest = FakeHermes()
        var current = true
        let link = AgentLink(apiKey: "", sessions: AgentSessions(url: nil), journal: Journal(url: nil)) {
            current = false
            return try guest.connect()
        }

        XCTAssertFalse(link.waitUntilReady(timeout: 5, shouldContinue: { current }))
        XCTAssertFalse(link.isReady)
        XCTAssertEqual(guest.requests.map(\.path), ["/health"])
    }

    func testReadinessWaitPromotesTheCurrentLinkOnAHealthyReply() {
        let guest = FakeHermes()
        let link = AgentLink(apiKey: "", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: guest.connect)

        XCTAssertTrue(link.waitUntilReady(timeout: 5, shouldContinue: { true }))
        XCTAssertTrue(link.isReady)
        XCTAssertEqual(guest.requests.map(\.path), ["/health"])
    }
}
