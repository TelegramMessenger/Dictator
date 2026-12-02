import Foundation
import XCTest
@testable import HarnessCore

final class StateSealReadTests: XCTestCase {
    private struct Policy: SealableState, Equatable {
        static let sealName = "fixture-permissions"
        static let sealDefaults = Policy(limit: 30)
        static var restorations = 0

        let limit: Int
        var sealObject: [String: Any] { ["limit": limit] }

        init(limit: Int) {
            self.limit = limit
        }

        init?(sealObject: [String: Any]) {
            Self.restorations += 1
            guard let limit = sealObject["limit"] as? Int else { return nil }
            self.init(limit: limit)
        }

        func meet(_ other: Policy) -> Policy {
            return Policy(limit: min(limit, other.limit))
        }

        func strictest() -> Policy {
            return Policy(limit: 0)
        }
    }

    func testReadsOfUnchangedApprovedPreferencesSkipPolicyReconstruction() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("preferences.json")
        var saved: String?
        var rejectWrites = false
        let seal = StateSeal(directory: directory, journal: nil, load: { _ in
            saved.map { .value($0) } ?? .missing
        }, store: { value in
            guard !rejectWrites else { return false }
            saved = value
            return true
        })
        let initial = Policy(limit: 30)
        seal.register(Policy.self, url: url) { initial }
        seal.migrate()
        seal.didWrite(initial, at: url)
        Policy.restorations = 0

        for _ in 0..<4 {
            let read = seal.resolveVerified(initial, at: url, rewrite: { _ in XCTFail("Unchanged preferences were rewritten") })
            XCTAssertTrue(read.verified)
            XCTAssertEqual(read.state, initial)
        }
        XCTAssertEqual(Policy.restorations, 0)

        rejectWrites = true
        let updated = Policy(limit: 10)
        seal.didWrite(updated, at: url)
        XCTAssertEqual(seal.resolveVerified(updated, at: url, rewrite: nil).state, updated)

        rejectWrites = false
        XCTAssertTrue(seal.resolveVerified(updated, at: url, rewrite: nil).verified)
        let reopened = StateSeal(directory: directory, journal: nil, load: { _ in
            saved.map { .value($0) } ?? .missing
        }, store: { _ in false })
        reopened.register(Policy.self, url: url) { updated }
        let read = reopened.resolveVerified(updated, at: url, rewrite: nil)
        XCTAssertTrue(read.verified)
        XCTAssertEqual(read.state, updated)
        XCTAssertGreaterThan(Policy.restorations, 0)
    }
}
