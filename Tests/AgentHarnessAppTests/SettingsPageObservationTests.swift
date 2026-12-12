import Observation
import XCTest
@testable import AgentHarnessApp

@MainActor
final class SettingsPageObservationTests: XCTestCase {
    @Observable
    final class Model {
        var first = 0
        var second = 0
    }

    func testReplacingAndClosingReleaseObserversOnUnchangedState() {
        let model = Model()
        let observation = SettingsPageObservation()
        weak var previous: NSObject?
        weak var current: NSObject?
        do {
            let capture = NSObject()
            previous = capture
            _ = observation.track { model.first } onChange: { withExtendedLifetime(capture) {} }
        }
        XCTAssertNotNil(previous)
        do {
            let capture = NSObject()
            current = capture
            _ = observation.track { model.second } onChange: { withExtendedLifetime(capture) {} }
        }
        XCTAssertNil(previous)
        XCTAssertNotNil(current)
        observation.cancel()
        XCTAssertNil(current)
    }

    func testOnlyTheCurrentPageReloadsOnceAndClosingDropsQueuedWork() async {
        let model = Model()
        let observation = SettingsPageObservation()
        var reloads = [Int]()
        _ = observation.track { model.first } onChange: { reloads.append(1) }
        model.first += 1
        let value = observation.track { model.second } onChange: { reloads.append(2) }
        XCTAssertEqual(value, 0)
        model.first += 1
        await drainMainQueue()
        XCTAssertTrue(reloads.isEmpty)
        model.second += 1
        model.second += 1
        XCTAssertTrue(reloads.isEmpty)
        await drainMainQueue()
        XCTAssertEqual(reloads, [2])
        _ = observation.track { model.first } onChange: { reloads.append(3) }
        model.first += 1
        observation.cancel()
        await drainMainQueue()
        XCTAssertEqual(reloads, [2])
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
