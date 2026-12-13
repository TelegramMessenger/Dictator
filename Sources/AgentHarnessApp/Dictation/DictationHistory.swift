import AppKit
import HarnessCore
import Observation

@MainActor
@Observable
final class DictationHistory {
    static let shared = DictationHistory()
    private(set) var lastText: String?
    private let copy: (String) -> Void

    init(copy: @escaping (String) -> Void = { DictationPaster.shared.copy($0) }) {
        self.copy = copy
    }

    func record(_ text: String, outcome: DictationPasteOutcome, secure: Bool) {
        guard !secure, outcome != .secureField, outcome != .cancelled, !DictationText.clean(text).isEmpty else { return }
        lastText = text
    }

    @objc func copyLast() {
        guard let lastText else { return }
        copy(lastText)
    }

    func dockMenu() -> NSMenu? {
        guard lastText != nil else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: L10n.tr("dictationHistory.copyLast"), action: #selector(copyLast), keyEquivalent: "").target = self
        return menu
    }
}
