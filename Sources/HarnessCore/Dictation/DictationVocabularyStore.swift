import Foundation

public final class DictationVocabularyStore: @unchecked Sendable {
    private let lock = NSLock()
    private let url: URL?
    private let journal: Journal?
    private var top: [String: DictationJSON] = [:]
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
        lock.lock()
        defer { lock.unlock() }
        guard !changedOutside else {
            load()
            return false
        }
        let updated = change(stored)
        guard updated != stored else {
            return true
        }
        stored = updated
        top["terms"] = .array(updated.map(\.json))
        write()
        built = DictationVocabulary(entries: updated)
        builds += 1
        return true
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
        let loaded = StateFile.load([String: DictationJSON].self, from: url, journal: journal)
        if loaded == nil {
            stamp = Harness.fileStamp(url)
        }
        top = loaded ?? [:]
        stored = top["terms"]?.array?.map(DictationTerm.init(json:)) ?? []
        built = DictationVocabulary(entries: stored)
        builds += 1
    }

    private func write() {
        guard let url else {
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(top).write(to: url, options: .atomic)
            chmod(url.path, 0o600)
            stamp = Harness.fileStamp(url)
        } catch {
            journal?.log("state", "\(url.lastPathComponent) couldn't be saved: \(error.localizedDescription)")
        }
    }
}
