import Foundation

public final class DictationVocabularyStore: @unchecked Sendable {
    private struct Stored: Codable {
        var terms: [DictationTerm]
    }

    private let lock = NSLock()
    private let url: URL?
    private let journal: Journal?
    private var stored: [DictationTerm] = []
    private var built = DictationVocabulary(entries: [])
    private var stamp: String?
    internal private(set) var builds = 0

    public init(url: URL?, journal: Journal? = nil) {
        self.url = url
        self.journal = journal
        load()
    }

    public var entries: [DictationTerm] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    public var current: DictationVocabulary {
        lock.lock()
        defer { lock.unlock() }
        return built
    }

    @discardableResult
    public func reload() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard changedOutside else {
            return false
        }
        load()
        return true
    }

    @discardableResult
    public func update(_ change: ([DictationTerm]) -> [DictationTerm]) -> Bool {
        updateResult(change) == .saved
    }

    public enum UpdateResult {
        case saved, reloaded, failed
    }

    public func updateResult(_ change: ([DictationTerm]) -> [DictationTerm]) -> UpdateResult {
        lock.lock()
        defer { lock.unlock() }
        guard !changedOutside else {
            load()
            return .reloaded
        }
        let updated = change(stored)
        guard updated != stored else {
            return .saved
        }
        guard write(updated) else {
            return .failed
        }
        stored = updated
        built = DictationVocabulary(entries: updated)
        builds += 1
        return .saved
    }

    private var changedOutside: Bool {
        guard let url else {
            return false
        }
        return Harness.fileStamp(url) != stamp
    }

    private func load() {
        guard let url else {
            return
        }
        stamp = Harness.fileStamp(url)
        let loaded = StateFile.load(Stored.self, from: url, dates: true, journal: journal)
        if loaded == nil {
            stamp = Harness.fileStamp(url)
        }
        stored = loaded?.terms ?? []
        built = DictationVocabulary(entries: stored)
        builds += 1
    }

    private func write(_ terms: [DictationTerm]) -> Bool {
        guard let url else {
            return true
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(Stored(terms: terms)).write(to: url, options: .atomic)
            chmod(url.path, 0o600)
            stamp = Harness.fileStamp(url)
            return true
        } catch {
            journal?.log("state", "\(url.lastPathComponent) couldn't be saved: \(error.localizedDescription)")
            return false
        }
    }
}
