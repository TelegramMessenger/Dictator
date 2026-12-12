import AppKit
import HarnessCore
import Observation

@MainActor
@Observable
final class DictationHistory {
    static let shared = DictationHistory()
    struct Entry: Identifiable {
        let id = UUID().uuidString
        let text: String
        let date = Date()

        var time: String { date.formatted(date: .omitted, time: .standard) }
    }

    var limit: DictationHistoryLimit = .last {
        didSet { trim() }
    }
    private(set) var entries: [Entry] = []
    var lastText: String? { entries.first?.text }
    private let copy: (String) -> Void

    init(copy: @escaping (String) -> Void = { DictationPaster.shared.copy($0) }) {
        self.copy = copy
    }

    func record(_ text: String, outcome: DictationPasteOutcome, secure: Bool) {
        guard !secure, outcome != .secureField, outcome != .cancelled, !DictationText.clean(text).isEmpty else { return }
        guard limit != .off else { return }
        entries.insert(Entry(text: text), at: 0)
        trim()
    }

    private func trim() {
        if entries.count > limit.rawValue {
            entries.removeLast(entries.count - limit.rawValue)
        }
    }

    func remove(id: String) {
        entries.removeAll { $0.id == id }
    }

    func clear() {
        entries.removeAll()
    }

    func copyEntry(id: String) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        copy(entry.text)
    }

    @objc private func copyFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        copyEntry(id: id)
    }

    @objc func copyLast() {
        guard let lastText else { return }
        copy(lastText)
    }

    func dockMenu() -> NSMenu? {
        guard lastText != nil else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: L10n.tr("dictationHistory.copyLast"), action: #selector(copyLast), keyEquivalent: "").target = self
        if entries.count > 1 {
            let recent = NSMenu()
            for entry in entries {
                let item = recent.addItem(withTitle: entry.time, action: #selector(copyFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.id
            }
            menu.addItem(withTitle: L10n.tr("dictationHistory.title"), action: nil, keyEquivalent: "").submenu = recent
        }
        return menu
    }
}
