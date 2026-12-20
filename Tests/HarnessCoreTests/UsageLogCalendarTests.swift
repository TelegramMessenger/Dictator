import Foundation
import XCTest
@testable import HarnessCore

final class UsageLogCalendarTests: XCTestCase {
    func testUsageDigestPadsHoursAndMinutesIndependently() {
        let start = Date(timeIntervalSince1970: 0)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let log = UsageLog(url: nil, journal: Journal(url: nil), calendar: calendar, now: { start })
        let events = [
            UsageEvent(kind: .chat, name: "Example", date: start.addingTimeInterval(184)),
            UsageEvent(kind: .chat, name: "Example", date: start.addingTimeInterval(6 * 3_600 + 14 * 60)),
            UsageEvent(kind: .chat, name: "Example", date: start.addingTimeInterval(20 * 3_600 + 9 * 60))
        ]
        XCTAssertEqual(
            log.digest(events, day: "1970-01-01"),
            "On Thursday 1970-01-01 the user used Telegram between 00:03 and 20:09.\nChats opened: Example at 00:03, 06:14, 20:09."
        )
    }

    func testDigestsUseLocalMidnightsAcrossADaylightSavingChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let formatter = ISO8601DateFormatter()
        func date(_ text: String) throws -> Date {
            return try XCTUnwrap(formatter.date(from: text))
        }
        let now = try date("2025-03-11T07:00:00Z")
        let log = UsageLog(url: nil, journal: Journal(url: nil), calendar: calendar, now: { now })
        log.setEnabled(true)
        XCTAssertEqual(log.record([
            UsageEvent(kind: .chat, name: "Sunday start", date: try date("2025-03-09T08:00:00Z")),
            UsageEvent(kind: .chat, name: "Saturday end", date: try date("2025-03-09T07:59:59Z")),
            UsageEvent(kind: .feature, name: "Monday start", date: try date("2025-03-10T07:00:00Z")),
            UsageEvent(kind: .feature, name: "Sunday end", date: try date("2025-03-10T06:59:59Z")),
            UsageEvent(kind: .chat, name: "Today start", date: now)
        ]), 5)

        let digests = log.digests(after: nil)
        XCTAssertEqual(digests.map(\.day), ["2025-03-08", "2025-03-09", "2025-03-10"])
        let saturday = try XCTUnwrap(digests.first { $0.day == "2025-03-08" }?.digest)
        let sunday = try XCTUnwrap(digests.first { $0.day == "2025-03-09" }?.digest)
        let monday = try XCTUnwrap(digests.first { $0.day == "2025-03-10" }?.digest)
        XCTAssertTrue(saturday.contains("Saturday end at 23:59"))
        XCTAssertTrue(sunday.contains("Sunday start at 00:00"))
        XCTAssertTrue(sunday.contains("Sunday end at 23:59"))
        XCTAssertFalse(sunday.contains("Monday start"))
        XCTAssertTrue(monday.contains("Monday start at 00:00"))
        XCTAssertFalse(monday.contains("Today start"))
        XCTAssertEqual(log.recentSummary(days: 1), monday)
        XCTAssertEqual(log.digests(after: "2025-03-09").map(\.day), ["2025-03-10"])
    }

    func testRecentSummaryUsesOnlyTheRequestedCompletedDaysWithEvents() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2025-04-20T12:00:00Z"))
        let log = UsageLog(url: nil, journal: Journal(url: nil), calendar: calendar, now: { now })
        log.setEnabled(true)
        let events = (0 ... 18).filter { $0 != 2 }.map { offset in
            UsageEvent(kind: .feature, name: "Sample \(offset)", date: now.addingTimeInterval(-Double(offset) * 86400))
        }
        XCTAssertEqual(log.record(events), events.count)

        let all = log.digests(after: nil)
        XCTAssertEqual(all.count, UsageLog.digestDays)
        XCTAssertEqual(all.suffix(2).map(\.day), ["2025-04-17", "2025-04-19"])
        XCTAssertEqual(log.recentSummary(days: 2), all.suffix(2).map(\.digest).joined(separator: "\n\n"))
        XCTAssertEqual(log.recentSummary(days: 30), all.map(\.digest).joined(separator: "\n\n"))
        XCTAssertNil(log.recentSummary(days: 0))
        XCTAssertTrue(log.digests(after: "2025-04-19").isEmpty)
    }

    func testDaysAreGregorianWhateverCalendarTheMacUses() throws {
        let formatter = ISO8601DateFormatter()
        let opened = try XCTUnwrap(formatter.date(from: "2026-10-28T18:30:00Z"))
        let now = try XCTUnwrap(formatter.date(from: "2026-10-30T12:00:00Z"))
        for identifier in [Calendar.Identifier.buddhist, .persian, .japanese, .republicOfChina, .islamicUmmAlQura, .hebrew] {
            var calendar = Calendar(identifier: identifier)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Bangkok"))
            let log = UsageLog(url: nil, journal: Journal(url: nil), calendar: calendar, now: { now })
            log.setEnabled(true)
            XCTAssertEqual(log.record([UsageEvent(kind: .chat, name: "Work", date: opened)]), 1)
            let digests = log.digests(after: nil)
            XCTAssertEqual(digests.map(\.day), ["2026-10-29"], "\(identifier): Deep Memory reads the day as a Gregorian date")
            XCTAssertEqual(digests.first?.digest.hasPrefix("On Thursday 2026-10-29 the user used Telegram between 01:30 and 01:30."), true, "\(identifier): the calendar's time zone still sets the day and the time")
            XCTAssertEqual(log.digests(after: "2026-10-28").map(\.day), ["2026-10-29"])
            XCTAssertEqual(log.digests(after: "2026-10-29").map(\.day), [])
            XCTAssertEqual(log.digests(after: "2569-10-28").map(\.day), ["2026-10-29"], "\(identifier): a day an earlier version wrote in the Buddhist calendar doesn't hold back every later day")
        }
    }

    func testDelayedUsageStaysClearedAfterReopening() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("usage.json")
        let journal = Journal(url: nil)
        var now = Date(timeIntervalSince1970: 86400.5)
        let log = UsageLog(url: url, journal: journal, now: { now })
        log.setEnabled(true)
        log.clearEvents()
        now.addTimeInterval(300)
        let reopened = UsageLog(url: url, journal: journal, now: { now })
        let server = ClientServer(socketURL: root.appendingPathComponent("test.sock"), hooks: ClientHooks(link: { nil }), journal: journal, appUsage: reopened)
        let events: [[String: Any]] = [
            ["kind": "chat", "name": "Queued", "at": 86399],
            ["kind": "feature", "name": "Same second", "at": 86400],
            ["kind": "chat", "name": "Kept", "at": 86401]
        ]
        let reply = groupsRequest(server, "POST", "/v1/usage", ["events": events])
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.json["recorded"] as? Int, 1)
        XCTAssertTrue(reopened.isEnabled)
        now.addTimeInterval(2 * 86400)
        let saved = UsageLog(url: url, journal: journal, now: { now })
        XCTAssertEqual(saved.count, 1)
        let summary = try XCTUnwrap(saved.recentSummary())
        XCTAssertTrue(summary.contains("Kept"))
        XCTAssertFalse(summary.contains("Queued"))
        XCTAssertFalse(summary.contains("Same second"))
    }

    func testUsageDoesNotReplayAcrossAnOptOut() {
        var now = Date(timeIntervalSince1970: 86400)
        let log = UsageLog(url: nil, journal: Journal(url: nil), now: { now })
        log.setEnabled(true)
        let before = UsageEvent(kind: .chat, name: "Before", date: now)
        XCTAssertEqual(log.record([before]), 1)
        now.addTimeInterval(30)
        log.setEnabled(false)
        now.addTimeInterval(30)
        let during = UsageEvent(kind: .feature, name: "During", date: now)
        XCTAssertEqual(log.record([during]), 0)
        now.addTimeInterval(30)
        log.setEnabled(true)
        now.addTimeInterval(1)
        let after = UsageEvent(kind: .feature, name: "After", date: now)
        now.addTimeInterval(60)
        log.setEnabled(true)
        XCTAssertEqual(log.record([before, during, after]), 1)
        XCTAssertEqual(log.count, 1)
    }

    func testRepeatFilteringKeepsBatchOrderAndExactWindowBoundaries() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let log = UsageLog(url: nil, journal: Journal(url: nil), now: { now })
        log.setEnabled(true)
        func opened(_ name: String, _ seconds: TimeInterval, kind: UsageEvent.Kind = .chat) -> UsageEvent {
            return UsageEvent(kind: kind, name: name, date: now.addingTimeInterval(seconds))
        }

        XCTAssertEqual(log.record([opened("Alpha", -100), opened("Alpha", -500)]), 2)
        XCTAssertEqual(log.record([opened("Alpha", -501), opened("Alpha", -502), opened("Alpha", -101)]), 0)
        XCTAssertEqual(log.record([opened("Alpha", -101), opened("Beta", -400)]), 1)
        XCTAssertEqual(log.record([opened("Alpha", -220)]), 1)
        XCTAssertEqual(log.record([opened("Alpha", -219)]), 0)
        XCTAssertEqual(log.record([opened("Alpha", -100, kind: .feature)]), 1)
        XCTAssertEqual(log.count, 5)
    }

    func testRetryingAUsageBatchKeepsTheOriginalDigest() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("usage.json")
        let journal = Journal(url: nil)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        func open() -> UsageLog {
            UsageLog(url: url, journal: journal, calendar: calendar, now: { now })
        }
        let events: [[String: Any]] = [0, 120, 240].map { offset in
            ["kind": "chat", "name": "Team", "at": Int(now.timeIntervalSince1970) - 86_400 + offset]
        }
        func send(_ log: UsageLog) -> Int? {
            let server = ClientServer(socketURL: directory.appendingPathComponent("unused.sock"), hooks: ClientHooks(link: { nil }), journal: journal, appUsage: log)
            return groupsRequest(server, "POST", "/v1/usage", ["events": events]).json["recorded"] as? Int
        }
        let log = open()
        log.setEnabled(true)
        XCTAssertEqual(send(log), 3)
        let original = try XCTUnwrap(log.recentSummary())
        XCTAssertEqual(send(log), 0)
        let reopened = open()
        XCTAssertEqual(send(reopened), 0)
        XCTAssertEqual(reopened.count, 3)
        XCTAssertEqual(reopened.recentSummary(), original)
    }

    func testRecordingKeepsCapacityCutoffAndEqualTimeOrder() throws {
        struct Snapshot: Codable {
            let enabled: Bool
            let events: [UsageEvent]
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("usage.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let cutoff = now.addingTimeInterval(-Double(UsageLog.keepDays) * 86_400)
        func event(_ name: String, _ date: Date) -> UsageEvent {
            return UsageEvent(kind: .chat, name: name, date: date)
        }
        let expired = event("Expired", cutoff.addingTimeInterval(1))
        let boundary = event("Boundary", cutoff.addingTimeInterval(2))
        let established = (2 ..< UsageLog.maximumEvents).map { index in
            event("Sample", cutoff.addingTimeInterval(Double(index * 125)))
        }
        try encoder.encode(Snapshot(enabled: true, events: [expired, boundary] + established)).write(to: url)
        let log = UsageLog(url: url, journal: Journal(url: nil), now: { now })
        now.addTimeInterval(2)
        let latest = event("Latest", now.addingTimeInterval(-60))
        XCTAssertEqual(log.record([latest]), 1)
        let chronological = try decoder.decode(Snapshot.self, from: Data(contentsOf: url)).events
        XCTAssertEqual(chronological.count, UsageLog.maximumEvents)
        XCTAssertEqual(chronological.first, boundary)
        XCTAssertEqual(chronological.last, latest)

        let late = event("Late", now.addingTimeInterval(-120))
        let sameTime = event("Same time", latest.date)
        XCTAssertEqual(log.record([sameTime, late]), 2)
        let reordered = try decoder.decode(Snapshot.self, from: Data(contentsOf: url)).events
        XCTAssertEqual(reordered.count, UsageLog.maximumEvents)
        XCTAssertEqual(Array(reordered.suffix(3)), [late, latest, sameTime])
        XCTAssertEqual(reordered.first, established[1])
    }

    func testUnsortedLogExpiresEntriesOnOpenAndWhileIdle() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("usage.json")
        try Data("""
        {"enabled":true,"events":[
          {"kind":"chat","name":"Recent","date":"2025-04-03T08:00:00Z"},
          {"kind":"feature","name":"Expired","date":"2025-03-04T08:00:00Z"},
          {"kind":"chat","name":"Boundary","date":"2025-03-05T00:00:00Z"}
        ]}
        """.utf8).write(to: url)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        var now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2025-04-04T00:00:00Z"))
        let log = UsageLog(url: url, journal: Journal(url: nil), calendar: calendar, now: { now })
        func savedNames() throws -> [String] {
            let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let events = try XCTUnwrap(file["events"] as? [[String: Any]])
            return events.compactMap { $0["name"] as? String }.sorted()
        }
        XCTAssertEqual(try savedNames(), ["Boundary", "Recent"])
        XCTAssertEqual(log.digests(after: nil).map(\.day), ["2025-03-05", "2025-04-03"])
        now.addTimeInterval(1)
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(try savedNames(), ["Recent"])
    }

    func testDigestsGroupPreviouslyStoredEventsInUnsortedDayOrder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("usage.json")
        let formatter = ISO8601DateFormatter()
        let today = try XCTUnwrap(formatter.date(from: "2025-04-04T00:00:00Z"))
        try Data("""
        {"enabled":true,"events":[
          {"kind":"chat","name":"First","date":"2025-04-02T09:00:00Z"},
          {"kind":"chat","name":"Earlier day","date":"2025-04-01T10:00:00Z"},
          {"kind":"feature","name":"Last","date":"2025-04-02T11:00:00Z"}
        ]}
        """.utf8).write(to: url)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let log = UsageLog(url: url, journal: Journal(url: nil), calendar: calendar, now: { today })
        let digests = log.digests(after: nil)
        XCTAssertEqual(digests.map(\.day), ["2025-04-01", "2025-04-02"])
        let later = try XCTUnwrap(digests.last?.digest)
        XCTAssertTrue(later.contains("First at 09:00"))
        XCTAssertTrue(later.contains("Last at 11:00"))
        XCTAssertFalse(later.contains("Earlier day"))
    }
}
