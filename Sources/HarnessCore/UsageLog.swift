import Foundation

public struct UsageEvent: Codable, Equatable {
    public enum Kind: String, Codable {
        case chat
        case feature
    }

    public let kind: Kind
    public let name: String
    public let type: String?
    public let date: Date

    public init(kind: Kind, name: String, type: String? = nil, date: Date) {
        self.kind = kind
        self.name = name
        self.type = type
        self.date = date
    }
}

public final class UsageLog {
    public static let keepDays = 30
    public static let maximumEvents = 20_000
    public static let maximumNameLength = 80
    public static let repeatWindow: TimeInterval = 120
    public static let digestDays = 14

    private struct Stored: Codable {
        var enabled = false
        var events: [UsageEvent] = []
        var acceptEventsFrom: Date?
    }

    private let url: URL?
    private let journal: Journal
    private let now: () -> Date
    private let calendar: Calendar
    private let lock = NSLock()
    private var stored = Stored()
    public var onChange: (() -> Void)?

    public init(url: URL?, journal: Journal, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.url = url
        self.journal = journal
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        self.calendar = gregorian
        self.now = now
        if var value = StateFile.load(Stored.self, from: url, dates: true, journal: journal) {
            value.events.sort { $0.date < $1.date }
            stored = value
            expireEvents(asOf: now())
        }
    }

    public var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stored.enabled
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        expireEvents(asOf: now())
        return stored.events.count
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Result<Void, HarnessFailure> {
        lock.lock()
        let previous = stored
        if !enabled || (!stored.enabled && stored.acceptEventsFrom != nil) {
            clearEventsLocked()
        }
        stored.enabled = enabled
        let saved = saveLocked(notify: false)
        if !saved && enabled {
            stored = previous
        }
        lock.unlock()
        guard saved else {
            if enabled {
                return .failure(HarnessFailure(CoreL10n.message("usageLog.enableFailed")))
            }
            onChange?()
            return .failure(HarnessFailure(CoreL10n.message("usageLog.disableFailed")))
        }
        journal.log("usage", enabled ? "learning from how the user uses Telegram" : "stopped learning from app usage and deleted the usage log")
        onChange?()
        return .success(())
    }

    public func clearEvents() {
        lock.lock()
        clearEventsLocked()
        saveLocked()
        lock.unlock()
    }

    private func clearEventsLocked() {
        stored.events = []
        stored.acceptEventsFrom = Date(timeIntervalSince1970: floor(now().timeIntervalSince1970) + 1)
    }

    @discardableResult
    public func record(_ events: [UsageEvent]) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard stored.enabled else {
            return 0
        }
        let current = now()
        let previousCount = stored.events.count
        var savedStart = previousCount
        var added = 0
        for event in events.sorted(by: { $0.date < $1.date }) {
            if let start = stored.acceptEventsFrom, event.date < start { continue }
            let name = event.name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            guard !name.isEmpty, event.date <= current.addingTimeInterval(60), current.timeIntervalSince(event.date) < Double(UsageLog.keepDays) * 86400 else {
                continue
            }
            let clean = UsageEvent(kind: event.kind, name: String(name.prefix(UsageLog.maximumNameLength)), type: event.type.map { String($0.prefix(16)) }, date: event.date)
            func matches(_ prior: UsageEvent) -> Bool {
                return prior.kind == clean.kind && prior.name == clean.name
            }
            while savedStart > 0, clean.date.timeIntervalSince(stored.events[savedStart - 1].date) < UsageLog.repeatWindow {
                savedStart -= 1
            }
            while savedStart < previousCount, clean.date.timeIntervalSince(stored.events[savedStart].date) >= UsageLog.repeatWindow {
                savedStart += 1
            }
            if stored.events[previousCount...].reversed().lazy
                .prefix(while: { clean.date.timeIntervalSince($0.date) < UsageLog.repeatWindow })
                .contains(where: matches) {
                continue
            }
            if stored.events[savedStart..<previousCount].lazy
                .prefix(while: { $0.date.timeIntervalSince(clean.date) < UsageLog.repeatWindow })
                .contains(where: matches) {
                continue
            }
            stored.events.append(clean)
            added += 1
        }
        guard added > 0 else {
            expireEvents(asOf: current)
            return 0
        }
        let cutoff = current.addingTimeInterval(-Double(UsageLog.keepDays) * 86400)
        if previousCount > 0, stored.events[previousCount - 1].date > stored.events[previousCount].date {
            stored.events.sort { $0.date < $1.date }
        }
        var start = max(0, stored.events.count - UsageLog.maximumEvents)
        while start < stored.events.count, stored.events[start].date < cutoff {
            start += 1
        }
        if start > 0 {
            stored.events.removeFirst(start)
        }
        saveLocked()
        return added
    }

    func dayKey(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func time(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        return "\(hour < 10 ? "0" : "")\(hour):\(minute < 10 ? "0" : "")\(minute)"
    }

    func digest(_ events: [UsageEvent], day: String) -> String? {
        guard !events.isEmpty else {
            return nil
        }
        let weekday = calendar.component(.weekday, from: events[0].date)
        let weekdayName = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][(weekday - 1) % 7]
        var lines = ["On \(weekdayName) \(day) the user used Telegram between \(time(events[0].date)) and \(time(events[events.count - 1].date))."]
        for kind in [UsageEvent.Kind.chat, .feature] {
            var groups: [String: [UsageEvent]] = [:]
            for event in events where event.kind == kind {
                groups[event.name, default: []].append(event)
            }
            guard !groups.isEmpty else {
                continue
            }
            let ranked = groups.sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }.prefix(25)
            let parts = ranked.map { name, opened -> String in
                let label = opened[0].type.map { "\(name) (\($0))" } ?? name
                let times = opened.count <= 4 ? opened.map { time($0.date) }.joined(separator: ", ") : "\(opened.count)× between \(time(opened[0].date)) and \(time(opened[opened.count - 1].date))"
                return "\(label) at \(times)"
            }
            lines.append((kind == .chat ? "Chats opened: " : "Features used: ") + parts.joined(separator: "; ") + ".")
        }
        return lines.joined(separator: "\n")
    }

    public func digests(after day: String?) -> [(day: String, digest: String)] {
        digests(after: day, limit: UsageLog.digestDays)
    }

    private func digests(after day: String?, limit: Int) -> [(day: String, digest: String)] {
        lock.lock()
        let current = now()
        expireEvents(asOf: current)
        let events = stored.events
        lock.unlock()
        let today = dayKey(current)
        let day = day.flatMap { $0 < today ? $0 : nil }
        var byDay: [String: [UsageEvent]] = [:]
        var start = events.startIndex
        while start < events.endIndex {
            let date = events[start].date
            let key = dayKey(date)
            var end = start + 1
            if let interval = calendar.dateInterval(of: .day, for: date) {
                while end < events.endIndex, events[end].date >= interval.start, events[end].date < interval.end {
                    end += 1
                }
            }
            if key < today && (day.map { key > $0 } ?? true) {
                byDay[key, default: []].append(contentsOf: events[start ..< end])
            }
            start = end
        }
        return byDay.keys.sorted().suffix(limit).compactMap { key in
            digest(byDay[key] ?? [], day: key).map { (key, $0) }
        }
    }

    public func recentSummary(days: Int = 7) -> String? {
        let recent = digests(after: nil, limit: min(days, UsageLog.digestDays))
        return recent.isEmpty ? nil : recent.map(\.digest).joined(separator: "\n\n")
    }

    private func expireEvents(asOf date: Date) {
        let cutoff = date.addingTimeInterval(-Double(UsageLog.keepDays) * 86400)
        guard let oldest = stored.events.first, oldest.date < cutoff else { return }
        stored.events.removeAll { $0.date < cutoff }
        saveLocked(notify: false)
    }

    @discardableResult
    private func saveLocked(notify: Bool = true) -> Bool {
        guard let url else {
            return true
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(stored).write(to: url, options: .atomic)
        } catch {
            return false
        }
        if notify { onChange?() }
        return true
    }
}
