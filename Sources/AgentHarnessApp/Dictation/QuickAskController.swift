import AppKit
import HarnessCore

struct QuickAskReply {
    enum Phase {
        case listening, thinking, writing, complete, failed
    }

    var phase = Phase.listening
    var question = ""
    var answer = ""
    var error: String?
    var followUp: String?

    var previous: QuickAskTurn? {
        guard phase == .complete, followUp != nil else { return nil }
        return QuickAskTurn(question: question, answer: answer)
    }

    var text: String {
        if let error {
            return answer.isEmpty ? error : answer + "\n\n" + error
        }
        return answer
    }

    var copyText: String { answer.isEmpty ? question : answer }
}

final class QuickAskRequest: @unchecked Sendable {
    let id: UInt64
    let previous: QuickAskTurn?
    private let lock = NSLock()
    private var cancelled = false
    private var pending = ""

    init(id: UInt64, previous: QuickAskTurn?) {
        self.id = id
        self.previous = previous
    }

    var isCancelled: Bool { lock.withLock { cancelled } }

    func cancel() {
        lock.withLock {
            cancelled = true
            pending = ""
        }
    }

    func enqueue(_ fragment: String) -> Bool {
        lock.withLock {
            guard !cancelled, !fragment.isEmpty else { return false }
            let first = pending.isEmpty
            pending += fragment
            return first
        }
    }

    func drain() -> String {
        lock.withLock {
            defer { pending = "" }
            return pending
        }
    }
}

@MainActor
final class QuickAskController {
    static let shared = QuickAskController()
    private weak var link: DictationLink?
    private var request: QuickAskRequest?
    private var reply = QuickAskReply()
    private var panel: QuickAskPanel?
    private var blocked = false

    private init() {
        NotificationCenter.default.addObserver(self, selector: #selector(lockdownChanged), name: Harness.lockdownChanged, object: nil)
    }

    @objc private nonisolated func lockdownChanged() {
        DispatchQueue.main.async { [weak self] in self?.dismiss() }
    }

    func begin(_ id: UInt64, link: DictationLink, secure: Bool) {
        let previous = reply.previous
        dismiss()
        guard link.workspaceSessionActive, !link.stopped, link.settings.enabled, link.settings.quickAskShortcut != nil else { return }
        self.link = link
        let current = QuickAskRequest(id: id, previous: previous)
        request = current
        blocked = secure || protected(link)
        link.listener?.setQuickAskDismiss { [weak self, weak current] in
            DispatchQueue.main.async {
                guard let self, let current, self.request === current else { return }
                self.dismiss()
            }
        }
    }

    private func protected(_ link: DictationLink) -> Bool {
        link.harness?.isLockdown == true || DictationEventTap.secureEventInputEnabled ||
            !link.trust.isTrusted || DictationPaster.secure(DictationPaster.frontApp())
    }

    func indicate(_ id: UInt64, event: DictationIndicatorEvent) {
        guard id == request?.id else { return }
        switch event {
        case .started:
            if blocked {
                fail(L10n.tr("quickAsk.blocked"))
            } else {
                present()
            }
        case .submitted:
            guard !blocked else { return }
            reply.phase = .thinking
            present()
        default:
            break
        }
    }

    func report(_ id: UInt64, outcome: DictationSessionOutcome) {
        guard id == request?.id else { return }
        switch outcome {
        case .asked:
            break
        case .discarded, .cancelled:
            dismiss()
        case .silent, .empty, .failed:
            if !blocked { fail(L10n.tr("quickAsk.empty")) }
        case .inserted:
            break
        }
    }

    func submit(_ id: UInt64, text: String, secure: Bool) {
        guard let current = request, current.id == id, let link, !link.stopped, link.workspaceSessionActive,
              link.settings.enabled, link.settings.quickAskShortcut != nil else { return }
        guard !secure, !blocked, !protected(link) else {
            fail(L10n.tr("quickAsk.blocked"))
            return
        }
        reply.question = text
        guard link.harness != nil else {
            fail(L10n.tr("quickAsk.failed"))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let harness = link.harness, !current.isCancelled else { return }
            let result = harness.quickAsk(text, previous: current.previous, onDelta: { [weak self] fragment in
                guard current.enqueue(fragment) else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) { [weak self] in
                    self?.flush(current)
                }
            }, isCancelled: { current.isCancelled })
            DispatchQueue.main.async { [weak self] in
                self?.finish(current, result: result)
            }
        }
    }

    private func flush(_ current: QuickAskRequest) {
        guard current === request, !current.isCancelled else { return }
        let delta = current.drain()
        guard !delta.isEmpty else { return }
        reply.answer += delta
        reply.phase = .writing
        present()
    }

    private func finish(_ current: QuickAskRequest, result: Result<String, HarnessFailure>) {
        guard current === request, !current.isCancelled else { return }
        reply.answer += current.drain()
        current.cancel()
        switch result {
        case .success(let answer) where !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            reply.phase = .complete
            reply.answer = answer
            present()
        default:
            fail(reply.answer.isEmpty ? L10n.tr("quickAsk.failed") : L10n.tr("quickAsk.interrupted"))
        }
    }

    private func fail(_ message: String) {
        reply.phase = .failed
        reply.error = message
        present()
    }

    private func present() {
        if panel == nil {
            let window = QuickAskPanel()
            window.onDismiss = { [weak self] in self?.dismiss() }
            window.onFollowUp = { [weak self] in
                guard let self, let shortcut = self.link?.settings.quickAskShortcut, self.reply.phase == .complete else { return }
                self.reply.followUp = self.reply.followUp == nil ? shortcut.display : nil
                self.present()
            }
            panel = window
        }
        panel?.show(reply)
    }

    @objc func dismiss() {
        guard let request else { return }
        request.cancel()
        self.request = nil
        link?.listener?.setQuickAskDismiss(nil)
        panel?.orderOut(nil)
        panel = nil
        link = nil
        reply = QuickAskReply()
    }
}
