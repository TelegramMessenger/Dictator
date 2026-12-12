import AppKit
import HarnessCore
import Observation

final class TelegramPageState {
    var activity = false
    var showAll = false
    var reviewingRestore = false
}

@MainActor
@Observable
final class TelegramActivityFeed {
    private(set) var snapshot = TelegramActivitySnapshot.empty
    @ObservationIgnored let urls: [URL]
    @ObservationIgnored private var stamp: [AnyHashable]?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var discardReading = false
    @ObservationIgnored private var pending = false
    @ObservationIgnored var visible: () -> Bool = { true }

    @ObservationIgnored private var reader = TelegramActivityLog.Reader()
    @ObservationIgnored private let read: (@Sendable ([URL]) -> TelegramActivitySnapshot)?

    init(urls: [URL], read: (@Sendable ([URL]) -> TelegramActivitySnapshot)? = nil) {
        self.urls = urls
        self.read = read
    }

    convenience init(url: URL) {
        self.init(urls: [url])
    }

    var watching: Bool {
        return timer != nil
    }

    func begin() {
        guard timer == nil else { return }
        reload(force: true)
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.visible() else { return }
                self.reload()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end() {
        timer?.invalidate()
        timer = nil
    }

    func clear() {
        if (try? TelegramActivityLog.clear(urls)) != nil {
            discardReading = reading
            reader = TelegramActivityLog.Reader()
            if snapshot != .empty {
                snapshot = .empty
            }
        }
        reload(force: true)
    }

    func reload(force: Bool = false) {
        guard !reading else {
            pending = pending || force
            return
        }
        let stamp: [AnyHashable] = urls.flatMap { url -> [AnyHashable] in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            return [attributes?[.modificationDate] as? Date ?? .distantPast, attributes?[.size] as? Int ?? -1, (attributes?[.systemFileNumber] as? Int) ?? -1]
        }
        guard force || stamp != self.stamp else { return }
        reading = true
        let urls = self.urls
        let read = self.read
        let reader = self.reader
        Task.detached(priority: .utility) {
            var updated = reader
            let snapshot = read?(urls) ?? updated.read(urls)
            await MainActor.run { [weak self, updated] in
                guard let self else { return }
                self.reading = false
                self.stamp = stamp
                if !self.discardReading {
                    self.reader = updated
                    if self.snapshot != snapshot {
                        self.snapshot = snapshot
                    }
                }
                self.discardReading = false
                if self.pending {
                    self.pending = false
                    self.reload(force: true)
                }
            }
        }
    }
}

enum TelegramActivityPage {
    static let pageSize = 60

    static func icon(_ outcome: TelegramActivityEntry.Outcome) -> (String, NSColor) {
        switch outcome {
        case .done: return ("checkmark", SettingsColors.mint)
        case .declined: return ("hand.raised.fill", .systemGray)
        case .blocked: return ("lock.fill", SettingsColors.amber)
        case .failed: return ("exclamationmark.triangle.fill", SettingsColors.rose)
        }
    }

    static func outcomeText(_ outcome: TelegramActivityEntry.Outcome) -> String? {
        switch outcome {
        case .done: return nil
        case .declined: return L10n.tr("telegramActivityPage.you.declined")
        case .blocked: return L10n.tr("telegramActivityPage.blocked")
        case .failed: return L10n.tr("hUDLabView.failed")
        }
    }

    static func title(_ entry: TelegramActivityEntry, titles: [String: String]) -> String {
        let action = entry.action == TelegramBotSecurityLog.action ? L10n.tr("telegramActivityPage.bot.ignored") : titles[entry.action] ?? entry.action
        return entry.chat.map { "\(action) · \($0)" } ?? action
    }

    static func agentName(_ entry: TelegramActivityEntry, agents: [Int: String]) -> String {
        guard let id = entry.agent else { return L10n.tr("telegramActivityPage.assistant") }
        return agents[id] ?? L10n.tr("telegramActivityPage.deleted.agent")
    }

    static func subtitle(_ entry: TelegramActivityEntry, agents: [Int: String], time: (Date) -> String) -> String {
        let agent = entry.source == "bot" ? L10n.tr("telegramActivityPage.remote.control.bot") : agentName(entry, agents: agents)
        let origin = entry.source == "shortcut" ? L10n.tr("telegramActivityPage.shortcut", L10n.argument(agent)) : agent
        let parts: [String?] = [time(entry.date), origin, outcomeText(entry.outcome), entry.detail.map { "\u{201C}\($0)\u{201D}" }]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    static func dayTitle(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: day)
    }

    @MainActor
    static func agents(_ controller: HarnessController) -> [Int: String] {
        return Dictionary((controller.harness?.agents?.visible ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }
}
