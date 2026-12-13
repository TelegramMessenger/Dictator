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

    func testDigestKeepsGroupRankingAndTheFirstEventMetadata() {
        let start = Date(timeIntervalSince1970: 0)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let log = UsageLog(url: nil, journal: Journal(url: nil), calendar: calendar, now: { start })
        let events = [0, 3, 1, 2, 4].flatMap { minute -> [UsageEvent] in
            let date = start.addingTimeInterval(Double(minute * 60))
            let popular = UsageEvent(kind: .chat, name: "Gamma", type: minute == 0 ? "group" : "channel", date: date)
            if minute == 4 {
                return [popular]
            }
            return [
                popular,
                UsageEvent(kind: .chat, name: "Beta", date: date),
                UsageEvent(kind: .chat, name: "Alpha", date: date),
                UsageEvent(kind: .feature, name: "Gamma", type: "tool", date: date)
            ]
        }

        XCTAssertEqual(log.digest(events, day: "1970-01-01"), [
            "On Thursday 1970-01-01 the user used Telegram between 00:00 and 00:04.",
            "Chats opened: Gamma (group) at 5× between 00:00 and 00:04; Alpha at 00:00, 00:03, 00:01, 00:02; Beta at 00:00, 00:03, 00:01, 00:02.",
            "Features used: Gamma (tool) at 00:00, 00:03, 00:01, 00:02."
        ].joined(separator: "\n"))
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

    func testRepeatFilteringKeepsBatchOrderAndExactWindowBoundaries() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let log = UsageLog(url: nil, journal: Journal(url: nil), now: { now })
        log.setEnabled(true)
        func opened(_ name: String, _ seconds: TimeInterval, kind: UsageEvent.Kind = .chat) -> UsageEvent {
            return UsageEvent(kind: kind, name: name, date: now.addingTimeInterval(seconds))
        }

        XCTAssertEqual(log.record([opened("Alpha", -100), opened("Alpha", -500)]), 2)
        XCTAssertEqual(log.record([opened("Alpha", -501), opened("Alpha", -502), opened("Alpha", -101)]), 2)
        XCTAssertEqual(log.record([opened("Alpha", -101), opened("Beta", -400)]), 1)
        XCTAssertEqual(log.record([opened("Alpha", -220)]), 1)
        XCTAssertEqual(log.record([opened("Alpha", -219)]), 0)
        XCTAssertEqual(log.record([opened("Alpha", -100, kind: .feature)]), 1)
        XCTAssertEqual(log.count, 7)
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
