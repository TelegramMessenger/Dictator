import CryptoKit
import Foundation

public final class SentFiles {
    public struct Entry: Equatable {
        public let target: String?
        public let note: String
        public let at: Date
    }

    public static let window: TimeInterval = 600

    private let lock = NSLock()
    private var entries: [String: [Entry]] = [:]

    public init() {}

    public static func digest(_ data: Data, name: String = "") -> String {
        var hasher = SHA256()
        hasher.update(data: data)
        hasher.update(data: Data([0]))
        hasher.update(data: Data(name.lowercased().utf8))
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public func earlier(chat: String, digest: String, target: String?, now: Date = Date()) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        return entries[SentFiles.key(chat, digest)]?.last { entry in
            now.timeIntervalSince(entry.at) < SentFiles.window && (target == nil || entry.target == target)
        }
    }

    public func note(chat: String, digest: String, target: String?, text: String, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        entries = entries.compactMapValues { list in
            let kept = list.filter { now.timeIntervalSince($0.at) < SentFiles.window }
            return kept.isEmpty ? nil : kept
        }
        entries[SentFiles.key(chat, digest), default: []].append(Entry(target: target, note: text, at: now))
    }

    static func key(_ chat: String, _ digest: String) -> String {
        return chat + "|" + digest
    }

    static let inChat = "This file is already in the user's chat: it was sent there as an attachment a moment ago. Nothing was sent again; don't send it another way, just mention it's in the chat."

    static func telegramNote(_ body: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              object["awaiting_user"] as? Bool != true,
              object["sent"] is String || object["sent"] as? Bool == true else { return nil }
        let title = (object["chat"] as? [String: Any])?["title"] as? String
        let place = title.map { "“\($0)”" } ?? "that chat"
        return "This file was already sent to \(place) a moment ago. Nothing was sent again; don't send it another way."
    }
}
