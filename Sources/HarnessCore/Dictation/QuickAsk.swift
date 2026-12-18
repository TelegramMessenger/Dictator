import Foundation

public struct QuickAskTurn: Equatable, Sendable {
    public let question: String
    public let answer: String

    public init(question: String, answer: String) {
        self.question = question
        self.answer = answer
    }
}

extension Harness {
    public func quickAsk(_ question: String, previous: QuickAskTurn? = nil, onDelta: @escaping (String) -> Void, isCancelled: @escaping () -> Bool = { false }) -> Result<String, HarnessFailure> {
        let cancelled = HarnessFailure(CoreL10n.message("common.status.cancelled"))
        guard !isCancelled(), !isLockdown else {
            return .failure(cancelled)
        }
        guard let proxy = stateLock.withLock({ currentProxy }) else {
            return .failure(HarnessFailure(CoreL10n.message("dictation.error.agentNotRunning")))
        }
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = 128 * 1024
        guard !text.isEmpty, text.utf8.count <= limit, (previous?.question.utf8.count ?? 0) <= limit, (previous?.answer.utf8.count ?? 0) <= limit else {
            return .failure(HarnessFailure(CoreL10n.message("diagnostic.Plugins.the.voice.message.is.empty.or.too.long")))
        }
        let instructions = "Answer the user's spoken question directly in their language unless they ask for another language. Use plain text, starting with the short answer, then brief paragraphs if helpful. You have no tools or access to their device. Never claim to have performed actions."
        var messages = [["role": "system", "content": instructions]]
        if let previous {
            messages.append(["role": "user", "content": previous.question])
            messages.append(["role": "assistant", "content": previous.answer])
        }
        messages.append(["role": "user", "content": text])
        let stopped = { [weak self, weak proxy] in
            guard let self, let proxy, !isCancelled(), !self.isLockdown else { return true }
            return self.stateLock.withLock { self.currentProxy !== proxy }
        }
        let result = proxy.privateCompletion(messages: messages, maxTokens: 4096, timeout: 90, onDelta: { delta in
            if !stopped() {
                onDelta(delta)
            }
        }, isCancelled: stopped)
        guard !stopped() else {
            return .failure(cancelled)
        }
        return result.mapError { HarnessFailure(CoreL10n.message("diagnostic.ProxyServer.the.model.didn.t.answer"), retryable: $0.retryable) }
    }
}
