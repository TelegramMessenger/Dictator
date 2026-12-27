import Foundation

public enum AgentLinkError: Error, CustomStringConvertible, LocalizedError {
    case notConnected
    case agentNotReady
    case transport(String)
    case agent(status: Int, message: String)
    case cancelled

    public var description: String {
        switch self {
        case .notConnected: return "the VM is not running"
        case .agentNotReady: return "the agent is still starting"
        case let .transport(message): return "connection to the agent failed: \(message)"
        case let .agent(status, message): return "the agent returned \(status): \(message)"
        case .cancelled: return "stopped"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .notConnected: return CoreL10n.tr("agentLink.notConnected")
        case .agentNotReady: return CoreL10n.tr("agentLink.notReady")
        case let .transport(message): return CoreL10n.tr("agentLink.transport", CoreL10n.diagnostic(message))
        case let .agent(status, message): return CoreL10n.tr("agentLink.error", CoreL10n.argument(status), CoreL10n.diagnostic(message))
        case .cancelled: return CoreL10n.tr("agentLink.stopped")
        }
    }

}

public struct ActiveCaller: Equatable {
    public var session: String?
    public var chat: String?
    public var ambiguous: Bool
    public var exact: Bool

    public init(session: String? = nil, chat: String? = nil, ambiguous: Bool = false, exact: Bool = false) {
        self.session = session
        self.chat = chat
        self.ambiguous = ambiguous
        self.exact = exact
    }

    func ownsBotRequest(running: [String]) -> Bool {
        guard !ambiguous, let chat, TelegramBotRunner.isOwnerSession(chat), session == chat else { return false }
        return exact || Set(running) == [chat]
    }
}

public struct AgentReply: Equatable {
    public let text: String
    public let sessionId: String?
}

private struct MediaLineFilter {
    private enum State {
        case indent, quoted, marker, value, path, text
    }

    private var state = State.indent
    private var marker = "MEDIA:"[...]
    private var pending = ""
    private var separator = ""
    private(set) var paths: [String] = []
    private let collectPaths: Bool

    init(collectPaths: Bool) {
        self.collectPaths = collectPaths
    }

    mutating func feed(_ chunk: String) -> String {
        if state == .text, !chunk.utf8.contains(10) { return chunk }
        var output = ""
        for character in chunk {
            if character == "\n" || character == "\r\n" {
                output += endLine(separator: String(character))
                continue
            }
            switch state {
            case .text:
                output.append(character)
                continue
            case .path:
                if collectPaths { pending.append(character) }
                continue
            case .indent where character.isWhitespace && !character.isNewline,
                 .value where character.isWhitespace && !character.isNewline:
                pending.append(character)
                continue
            case .indent, .quoted:
                if character == "`" {
                    state = .quoted
                    pending.append(character)
                    continue
                }
                fallthrough
            case .marker:
                if character == marker.first {
                    pending.append(character)
                    marker.removeFirst()
                    state = marker.isEmpty ? .value : .marker
                    continue
                }
            case .value:
                if character == "/" || character == "~" {
                    state = .path
                    pending = String(character)
                    continue
                }
            }
            output += separator + pending
            output.append(character)
            separator = ""
            pending = ""
            state = .text
        }
        return output
    }

    mutating func endLine(separator next: String = "") -> String {
        defer {
            pending = ""
            marker = "MEDIA:"[...]
            state = .indent
        }
        if state == .path {
            guard collectPaths else { return "" }
            let unquoted = pending.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "`"))
            paths.append(unquoted.trimmingCharacters(in: .whitespaces))
            return ""
        }
        defer { separator = next }
        return separator + pending
    }
}

final class SilentReplyFilter {
    static let token = "NO_REPLY"

    private let forward: (String) -> Void
    private var held = ""
    private var passing = false

    init(forward: @escaping (String) -> Void) {
        self.forward = forward
    }

    func feed(_ delta: String) {
        if passing {
            forward(delta)
            return
        }
        held += delta
        let trimmed = SilentReplyFilter.normalized(held)
        if trimmed.isEmpty || SilentReplyFilter.token.hasPrefix(trimmed) {
            return
        }
        passing = true
        forward(held)
        held = ""
    }

    static func normalized(_ text: String) -> String {
        return text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".`*"))
    }

    static func isSilent(_ text: String) -> Bool {
        let trimmed = normalized(text)
        return trimmed.isEmpty || trimmed == token
    }
}

public struct ChatTurn: Equatable, Codable {
    public let role: String
    public let text: String
    public var name: String? = nil

    public init(role: String, text: String, name: String? = nil) {
        self.role = role
        self.text = text
        self.name = name
    }

    public static func list(_ value: Any?) -> [ChatTurn] {
        return (value as? [[String: Any]] ?? []).compactMap { item in
            guard let role = item["role"] as? String, let text = item["text"] as? String else { return nil }
            return ChatTurn(role: role == "user" || role == "summary" ? role : "assistant", text: text)
        }
    }
}

public final class AgentLink {
    private let apiKey: String
    static let authenticatedHealthPath = "/v1/models"
    var healthPath = "/health"
    private let connect: () throws -> Int32
    private let sessions: AgentSessions
    private let journal: Journal
    private let lock = NSLock()
    private var ready = false
    private var suspendedForRestart = false
    private var probeWanted = false
    private let chatLocks = ChatLocks()
    private var notes: [String: [String]] = [:]
    private var notesInFlight = Set<String>()
    private var lastChatValue: String?
    private var lanesRejectedAt: Date?
    static let laneCooldown: TimeInterval = 10 * 60
    private var running: [String: Int32] = [:]
    public var toolStarted: ((_ key: String?, _ tool: String, _ id: String) -> Void)?
    public var toolEnded: ((_ key: String?, _ tool: String, _ id: String) -> Void)?
    public var approvalRequested: ((_ key: String?, _ approval: AgentApproval) -> String)?
    private var approvalsAsked: [String] = []
    static let approvalAnswerTimeout = 10
    public static var workingChanged: (() -> Void)?
    private static let workLock = NSLock()
    private static var workCount = 0
    public static var working: Bool {
        workLock.lock()
        defer { workLock.unlock() }
        return workCount > 0
    }
    private static func track(_ delta: Int) {
        workLock.lock()
        let before = workCount > 0
        workCount += delta
        let after = workCount > 0
        workLock.unlock()
        if before != after {
            workingChanged?()
        }
    }
    private var runs: [String: String] = [:]
    private var pendingStops: [String: (fd: Int32, token: Int)] = [:]
    private var stopTokens = 0
    private var toolStarts: [String: [ToolStart]] = [:]
    private var awaitedClaims: [String: [AwaitedClaim]] = [:]
    private var abruptEnds: [String: TimeInterval] = [:]
    static let abruptEndMemory: TimeInterval = 30
    static var abruptEndGrace: TimeInterval = 2
    let toolIO = ToolIORouter()
    private var stopped: Set<String> = []
    private var stopEpochs: [String: Int] = [:]
    public let identity = UUID().uuidString
    private var activeTurns: Set<String> = []
    private var checkpoints: [String: TurnCheckpoint] = [:]
    private var asking: Set<String> = []
    private var lastUse = ProcessInfo.processInfo.systemUptime

    public init(apiKey: String, sessions: AgentSessions, journal: Journal, connect: @escaping () throws -> Int32) {
        self.apiKey = apiKey
        self.sessions = sessions
        self.journal = journal
        self.connect = connect
    }

    public var isReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return ready && !suspendedForRestart
    }

    public func suspendForRestart() {
        lock.lock()
        suspendedForRestart = true
        ready = false
        lock.unlock()
    }

    public func waitUntilReady(timeout: TimeInterval, uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> Bool {
        return waitUntilReady(timeout: timeout, shouldContinue: { true }, uptime: uptime)
    }

    func waitUntilReady(timeout: TimeInterval, shouldContinue: () -> Bool, uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> Bool {
        let deadline = uptime() + timeout
        while uptime() < deadline, shouldContinue() {
            let healthy = (try? send(method: "GET", path: healthPath, headers: [], body: nil, timeout: 10))?.status == 200
            guard shouldContinue() else { return false }
            if healthy {
                lock.lock()
                ready = !suspendedForRestart
                lock.unlock()
                return isReady
            }
            Thread.sleep(forTimeInterval: 2)
        }
        return false
    }

    @discardableResult
    public func cancel(chat: String, dropQueued: Bool = false, upcoming: Bool = false, because reason: String = "by the user") -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let fd = running[chat] else {
            guard activeTurns.contains(chat) || upcoming else {
                return false
            }
            stopped.insert(chat)
            if dropQueued {
                stopEpochs[chat, default: 0] += 1
            }
            journal.log("agent", "chat \(chat): stopped \(reason) before the message reached the agent")
            return true
        }
        stopped.insert(chat)
        if dropQueued {
            stopEpochs[chat, default: 0] += 1
        }
        if let run = runs.removeValue(forKey: chat) {
            let held = dup(fd)
            lock.unlock()
            let status = stopRun(run)
            if held >= 0 {
                shutdown(held, SHUT_RDWR)
                close(held)
            }
            lock.lock()
            journal.log("agent", "chat \(chat): asked Hermes to stop the run (\(status.map(String.init) ?? "no answer"))")
        } else if pendingStops[chat] == nil {
            stopTokens += 1
            let token = stopTokens
            pendingStops[chat] = (fd, token)
            DispatchQueue.global().asyncAfter(deadline: .now() + AgentLink.runIdWait) { [weak self] in
                self?.hangUpUnnamedRun(chat: chat, token: token)
            }
        }
        journal.log("agent", "chat \(chat): stopped \(reason)")
        return true
    }

    static var runIdWait: TimeInterval = 1

    private func hangUpUnnamedRun(chat: String, token: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard let pending = pendingStops[chat], pending.token == token else {
            return
        }
        pendingStops.removeValue(forKey: chat)
        if running[chat] == pending.fd {
            shutdown(pending.fd, SHUT_RDWR)
            journal.log("agent", "chat \(chat): Hermes didn't name the stopped run; hung up")
        }
    }

    func noteRun(_ id: String, key: String) {
        lock.lock()
        guard let fd = running[key] else {
            lock.unlock()
            return
        }
        guard let pending = pendingStops[key], pending.fd == fd else {
            if runs[key] == nil {
                runs[key] = id
            }
            lock.unlock()
            return
        }
        pendingStops.removeValue(forKey: key)
        let held = dup(fd)
        lock.unlock()
        let status = stopRun(id)
        if held >= 0 {
            shutdown(held, SHUT_RDWR)
            close(held)
        }
        journal.log("agent", "chat \(key): asked Hermes to stop the run as soon as it was named (\(status.map(String.init) ?? "no answer"))")
    }

    func ask(_ approval: AgentApproval, key: String?) {
        lock.lock()
        let asked = approval.runId + "/" + approval.requestId
        guard !approvalsAsked.contains(asked) else {
            lock.unlock()
            return
        }
        approvalsAsked = Array((approvalsAsked + [asked]).suffix(64))
        let handler = approvalRequested
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let choice = handler?(key, approval) ?? "deny"
            guard let self else { return }
            let status = try? self.send(method: "POST", path: "/v1/runs/\(approval.runId)/approval", headers: [], body: approval.answerBody(choice: choice), timeout: AgentLink.approvalAnswerTimeout).status
            self.journal.log("agent", "chat \(key ?? "?"): answered Hermes' approval request with \(choice) (\(status.map(String.init) ?? "no answer"))")
        }
    }

    private func stopRun(_ id: String) -> Int? {
        return (try? send(method: "POST", path: "/v1/runs/\(id)/stop", headers: [], body: Data("{}".utf8), timeout: AgentLink.stopTimeout))?.status
    }

    static let stopTimeout = 3

    public var runningKeys: [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(running.keys)
    }

    public func isQuiet(for seconds: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running.isEmpty && activeTurns.isEmpty && ProcessInfo.processInfo.systemUptime - lastUse >= seconds
    }

    public var busyKeys: [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(activeTurns.union(running.keys))
    }

    public var onlyStoppedRuns: [String] {
        lock.lock()
        defer { lock.unlock() }
        guard !running.isEmpty, running.keys.allSatisfy(stopped.contains) else {
            return []
        }
        return Array(running.keys)
    }

    public var runningCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return running.count
    }

    public func activeChat(tool: String? = nil, wait: TimeInterval = 1, origin: (String) -> String? = { _ in nil }, deliver: (String) -> String = { $0 }, kin: ((String) -> String)? = nil, resolve: (String) -> String?) -> String? {
        return activeCaller(tool: tool, wait: wait, resolve: resolve, deliver: deliver, origin: origin, kin: kin).session
    }

    public func activeCaller(tool: String? = nil, wait: TimeInterval = 1, resolve: (String) -> String?, deliver: (String) -> String = { $0 }, origin: (String) -> String? = { _ in nil }, kin: ((String) -> String)? = nil) -> ActiveCaller {
        func session(_ key: String) -> String? {
            return resolve(key) ?? (key.hasPrefix("background-task-") ? nil : key)
        }
        func named(_ key: String) -> ActiveCandidate? {
            return session(key).map { ActiveCandidate(key: key, session: $0, chat: deliver($0)) }
        }
        func candidate(_ key: String, _ halted: Set<String>) -> ActiveCandidate? {
            return halted.contains(key) ? nil : named(key)
        }
        func kindred(_ session: String) -> String {
            return kin.map { $0(session) } ?? deliver(session)
        }
        func family(_ key: String) -> String? {
            return (origin(key) ?? session(key)).map(kindred)
        }
        func strangers(_ others: [String?], _ candidates: [ActiveCandidate], _ last: String?) -> Bool {
            guard !others.isEmpty else {
                return false
            }
            let own = candidates.isEmpty ? Set([last].compactMap { $0 }.map(kindred)) : Set(candidates.map { family($0.key) ?? $0.chat })
            return others.contains { $0.map { !own.contains($0) } ?? true }
        }
        func unattributed(_ candidates: [ActiveCandidate], _ last: String?, sameCaller: Bool = false, orphaned: Bool = false) -> ActiveCaller {
            if orphaned {
                return ActiveCaller(ambiguous: true)
            }
            let sessions = Set(candidates.map(\.session))
            if sameCaller, sessions.count == 1 {
                return ActiveCaller(session: sessions.first, chat: candidates.first?.chat)
            }
            let chats = Set(candidates.map(\.chat))
            if chats.count == 1 {
                return ActiveCaller(session: nil, chat: chats.first)
            }
            if Set(chats.map(Automations.account)).count > 1 {
                return ActiveCaller(ambiguous: true)
            }
            if let hook = candidates.first(where: { InjectionGuard.triggeredByOthers($0.session) }) {
                return ActiveCaller(session: hook.session, chat: hook.chat)
            }
            if candidates.contains(where: { CustomAgents.groupChat(forSession: $0.session) != nil }) {
                return ActiveCaller(ambiguous: true)
            }
            if let last, chats.contains(deliver(last)) {
                return ActiveCaller(session: last, chat: deliver(last))
            }
            return ActiveCaller(ambiguous: true)
        }
        let scope = ToolCallScope.current
        if let pinned = scope?.pinnedCaller(deliver: deliver) {
            return pinned
        }
        if let chosen = scope?.key(identity) {
            guard let found = named(chosen) else {
                return ActiveCaller()
            }
            return ActiveCaller(session: found.session, chat: found.chat, exact: scope?.isExact(identity) == true)
        }
        if let settled = scope?.settled(identity) {
            lock.lock()
            let halted = stopped
            lock.unlock()
            let candidates = settled.keys.compactMap { candidate($0, halted) }
            let answering = Set(candidates.map(\.key))
            let ended = settled.keys.filter { !answering.contains($0) }.map(family)
            return unattributed(candidates, settled.last, sameCaller: candidates.count == settled.keys.count, orphaned: settled.orphaned || strangers(ended, candidates, settled.last))
        }
        let since = ProcessInfo.processInfo.systemUptime - AgentLink.abruptEndGrace
        let deadline = Date().addingTimeInterval(wait)
        var polls = 0
        func waitForToolStart() -> Bool {
            guard tool != nil, Date() < deadline else {
                return false
            }
            polls += 1
            Thread.sleep(forTimeInterval: polls <= 10 ? 0.01 : 0.05)
            return true
        }
        var families: [String: String?] = [:]
        while true {
            lock.lock()
            let keys = Array(running.keys)
            let last = lastChatValue
            let abrupt = abruptEnds.filter { $0.value >= since }
            let halted = stopped
            lock.unlock()
            let candidates = keys.compactMap { candidate($0, halted) }
            let answering = Set(candidates.map(\.key))
            let ended = keys.filter { !answering.contains($0) }
            let others = Set(ended).union(abrupt.keys)
            for key in others where families.index(forKey: key) == nil {
                families.updateValue(family(key), forKey: key)
            }
            let orphaned = strangers(others.map { families[$0] ?? nil }, candidates, last)
            if let tool, !ended.isEmpty {
                lock.lock()
                let theirs = AgentLink.rank(ended.map { ActiveCandidate(key: $0, session: $0, chat: $0) }, starts: toolStarts, tool: tool, scope: scope?.id)
                let stale = theirs.map { $0.rank >= AgentLink.claimedFromRank } ?? false
                let contested = stale && (AgentLink.rank(candidates, starts: toolStarts, tool: tool, scope: scope?.id).map { $0.rank >= AgentLink.claimedFromRank } ?? false)
                if stale, !contested, let theirs, let scope, let index = toolStarts[theirs.candidate.key]?.firstIndex(where: { $0.id == theirs.start }) {
                    toolStarts[theirs.candidate.key]?[index].claim = scope.id
                }
                lock.unlock()
                if stale {
                    scope?.settle(keys: candidates.map(\.key), last: last, orphaned: true, identity)
                    return ActiveCaller(ambiguous: true)
                }
            }
            guard !candidates.isEmpty else {
                if tool != nil {
                    scope?.settle(keys: keys, last: last, orphaned: orphaned, identity)
                }
                return orphaned || (scope != nil && tool != nil) || outsideRecently?() == true ? ActiveCaller(ambiguous: true) : ActiveCaller(session: last, chat: last.map(deliver))
            }
            let sessions = Set(candidates.map(\.session))
            if sessions.count == 1, !orphaned {
                var exact = false
                if let scope {
                    lock.lock()
                    let only = candidates.count == 1 ? candidates[0].key : tool.flatMap { AgentLink.rank(candidates, starts: toolStarts, tool: $0, scope: scope.id)?.candidate.key }
                    if let only, let tool {
                        let matched = claimLocked(only, tool: tool, scope: scope)
                        exact = scope.legacyBridge && matched
                    }
                    lock.unlock()
                    if scope.legacyBridge, !exact, waitForToolStart() {
                        continue
                    }
                    if let only {
                        scope.choose(only, identity, exact: exact)
                    }
                }
                return ActiveCaller(session: sessions.first, chat: candidates.first?.chat, exact: exact)
            }
            let accounts = Set(candidates.map { Automations.account($0.chat) })
            let multipleAccounts = accounts.count > 1
            if let scope, accounts.filter({ TelegramAccount.id($0) != nil || TelegramBotRunner.isBotChat($0) }).count > 1 {
                scope.settle(keys: keys, last: last, orphaned: true, identity)
                return ActiveCaller(ambiguous: true)
            }
            if let tool {
                lock.lock()
                let best = AgentLink.rank(candidates, starts: toolStarts, tool: tool, scope: scope?.id)
                let exact = best.map { !orphaned && AgentLink.isSoleMatch($0, among: candidates, starts: toolStarts, tool: tool, scope: scope?.id) } ?? false
                if let best, let scope, (!multipleAccounts || exact), best.rank >= AgentLink.claimedFromRank, let index = toolStarts[best.candidate.key]?.firstIndex(where: { $0.id == best.start }) {
                    toolStarts[best.candidate.key]?[index].claim = scope.id
                }
                lock.unlock()
                if let best, (!multipleAccounts || exact), !orphaned || best.rank >= AgentLink.claimedFromRank {
                    scope?.choose(best.candidate.key, identity, exact: exact)
                    return ActiveCaller(session: best.candidate.session, chat: best.candidate.chat, exact: exact)
                }
            }
            if !waitForToolStart() {
                if tool != nil {
                    scope?.settle(keys: candidates.map(\.key), last: last, orphaned: orphaned, identity)
                }
                return unattributed(candidates, last, orphaned: orphaned)
            }
        }
    }

    private func claimLocked(_ key: String, tool: String, scope: ToolCallScope) -> Bool {
        let now = Date()
        let own = ActiveCandidate(key: key, session: key, chat: key)
        if let found = AgentLink.rank([own], starts: toolStarts, tool: tool, scope: scope.id, now: now), found.rank >= AgentLink.claimedFromRank {
            if let index = toolStarts[key]?.firstIndex(where: { $0.id == found.start }) {
                toolStarts[key]?[index].claim = scope.id
            }
            return true
        }
        guard running[key] != nil else {
            return false
        }
        for (other, claims) in awaitedClaims {
            let alive = claims.filter { now.timeIntervalSince($0.at) < AgentLink.awaitedClaimLifetime }
            awaitedClaims[other] = alive.isEmpty ? nil : alive
        }
        var claims = awaitedClaims[key] ?? []
        guard !claims.contains(where: { $0.scope == scope.id && $0.tool == tool }) else {
            return false
        }
        claims.append(AwaitedClaim(tool: tool, scope: scope.id, at: now))
        if claims.count > AgentLink.maximumToolStarts {
            claims.removeFirst(claims.count - AgentLink.maximumToolStarts)
        }
        awaitedClaims[key] = claims
        let id = scope.id
        scope.onEnd { [weak self] in
            self?.forgetAwaitedClaims(scope: id)
        }
        return false
    }

    private func forgetAwaitedClaims(scope: Int) {
        lock.lock()
        defer { lock.unlock() }
        for (key, claims) in awaitedClaims {
            let kept = claims.filter { $0.scope != scope }
            awaitedClaims[key] = kept.isEmpty ? nil : kept
        }
    }

    func awaitedClaimCount(_ key: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return awaitedClaims[key]?.count ?? 0
    }

    struct AwaitedClaim {
        let tool: String
        let scope: Int
        let at: Date
    }

    struct ActiveCandidate {
        let key: String
        let session: String
        let chat: String
    }

    struct ToolStart {
        let id: String
        var tool: String
        var label: String
        let at: Date
        var claim: Int?
    }

    static let toolStartLifetime: TimeInterval = 900
    static let toolBatchWindow: TimeInterval = 2
    static let maximumToolStarts = 24
    static let toolCallInFlight: TimeInterval = 5
    static let awaitedClaimLifetime: TimeInterval = 10
    static let claimedFromRank = 1
    static let endedToolStatuses: Set<String> = ["completed", "failed", "error", "cancelled", "canceled"]

    static func matchRank(_ start: ToolStart, tool: String) -> Int? {
        if start.tool == tool || start.tool.hasSuffix("_" + tool) {
            return 2
        }
        if AgentLink.genericToolCalls.contains(start.tool) {
            return start.label.contains(tool) ? 1 : 0
        }
        return nil
    }

    static func isSoleMatch(_ best: (candidate: ActiveCandidate, start: String, rank: Int), among candidates: [ActiveCandidate], starts: [String: [ToolStart]], tool: String, scope: Int?, now: Date = Date()) -> Bool {
        guard best.rank >= AgentLink.claimedFromRank else {
            return false
        }
        let others = candidates.filter { $0.session != best.candidate.session }
        return AgentLink.rank(others, starts: starts, tool: tool, scope: scope, now: now) == nil
    }

    static func rank(_ candidates: [ActiveCandidate], starts: [String: [ToolStart]], tool: String, scope: Int? = nil, now: Date = Date()) -> (candidate: ActiveCandidate, start: String, rank: Int)? {
        var best: (candidate: ActiveCandidate, start: String, rank: Int, waiting: Int, order: TimeInterval)?
        for candidate in candidates {
            let open = starts[candidate.key] ?? []
            guard let latest = open.map(\.at).max() else {
                continue
            }
            for start in open where now.timeIntervalSince(start.at) < toolStartLifetime && latest.timeIntervalSince(start.at) <= toolBatchWindow {
                if let scope, let claim = start.claim, claim != scope {
                    continue
                }
                guard let rank = matchRank(start, tool: tool) else {
                    continue
                }
                let age = now.timeIntervalSince(start.at)
                let waiting = start.claim == nil && age <= toolCallInFlight
                let order = waiting ? age : -age
                if let current = best, (current.rank, current.waiting, current.order) >= (rank, waiting ? 1 : 0, order) {
                    continue
                }
                best = (candidate, start.id, rank, waiting ? 1 : 0, order)
            }
        }
        return best.map { ($0.candidate, $0.start, $0.rank) }
    }

    @discardableResult
    public func reportToolProgress(_ tools: Set<String>, _ update: ToolProgressUpdate) -> Bool {
        return toolIO.progress(tools, update)
    }

    @discardableResult
    public func deliverToolIO(_ items: [ToolIO]) -> Int {
        return items.isEmpty ? 0 : toolIO.deliver(items)
    }

    func noteProgress(_ progress: [String: Any], key: String) {
        guard progress["type"] as? String == "tool" else {
            return
        }
        let id = progress["id"] as? String ?? ""
        let ended = (progress["status"] as? String).map(AgentLink.endedToolStatuses.contains) ?? false
        lock.lock()
        defer { lock.unlock() }
        var starts = toolStarts[key] ?? []
        if ended {
            guard !id.isEmpty else {
                return
            }
            starts.removeAll { $0.id == id }
        } else {
            guard let tool = progress["tool"] as? String else {
                return
            }
            let label = progress["label"] as? String ?? ""
            if let index = starts.firstIndex(where: { $0.id == id }), !id.isEmpty {
                starts[index].tool = tool
                starts[index].label = label
            } else {
                starts.removeAll { $0.id == id }
                var start = ToolStart(id: id, tool: tool, label: label, at: Date(), claim: nil)
                if var claims = awaitedClaims[key] {
                    if let index = claims.firstIndex(where: { start.at.timeIntervalSince($0.at) < AgentLink.awaitedClaimLifetime && (AgentLink.matchRank(start, tool: $0.tool) ?? 0) >= AgentLink.claimedFromRank }) {
                        start.claim = claims[index].scope
                        claims.remove(at: index)
                    }
                    awaitedClaims[key] = claims.isEmpty ? nil : claims
                }
                starts.append(start)
                if starts.count > AgentLink.maximumToolStarts {
                    starts.removeFirst(starts.count - AgentLink.maximumToolStarts)
                }
            }
        }
        toolStarts[key] = starts.isEmpty ? nil : starts
    }

    func openToolStarts(_ key: String) -> [ToolStart] {
        lock.lock()
        defer { lock.unlock() }
        return toolStarts[key] ?? []
    }

    static let genericToolCalls: Set<String> = ["tool_call", "call_tool"]

    public func isRunning(chat: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running[chat] != nil
    }

    public func isBusy(chat: String) -> Bool {
        lock.lock()
        let busy = activeTurns.contains(chat)
        lock.unlock()
        return busy || chatLocks.isWaiting(chat)
    }

    public func askedTheUser(chat: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return asking.contains(chat)
    }

    static func asksQuestion(_ reply: String) -> Bool {
        let lastLine = String(reply.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last ?? "")
        return lastLine.range(of: #"[?？](?=[\s)*_~]|$)"#, options: .regularExpression) != nil
    }

    private func wasStopped(_ chat: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped.remove(chat) != nil
    }

    public var lastChat: String? {
        lock.lock()
        defer { lock.unlock() }
        return lastChatValue
    }

    public static let maximumNotes = 20
    public static let maximumNoteCharacters = 24_000

    public func addNote(_ note: String, for chat: String) {
        lock.withLock { addNoteLocked(note, for: chat) }
    }

    private func addNoteLocked(_ note: String, for chat: String) {
        var list = notes[chat] ?? []
        list.append(note.count > AgentLink.maximumNoteCharacters ? String(note.prefix(AgentLink.maximumNoteCharacters)) + "…" : note)
        while list.count > AgentLink.maximumNotes || (list.count > 1 && list.reduce(0, { $0 + $1.count }) > AgentLink.maximumNoteCharacters) {
            list.removeFirst()
        }
        notes[chat] = list
    }

    func pendingNotes(for chat: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return notes[chat] ?? []
    }

    func dropNotes(_ dropped: [String], for chat: String) {
        guard !dropped.isEmpty else {
            return
        }
        lock.lock()
        var remaining = notes[chat] ?? []
        for note in dropped {
            if let index = remaining.firstIndex(of: note) {
                remaining.remove(at: index)
            }
        }
        notes[chat] = remaining.isEmpty ? nil : remaining
        lock.unlock()
    }

    private func takeNotes(for chat: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        guard let pending = notes.removeValue(forKey: chat) else { return [] }
        notesInFlight.insert(chat)
        return pending
    }

    private func restoreNotes(_ pending: [String], for chat: String) {
        lock.withLock {
            guard notesInFlight.remove(chat) != nil else { return }
            for note in pending {
                addNoteLocked(note, for: chat)
            }
        }
    }

    public static let historyLimit = 24_000
    var restrictedHistory: (String) -> Bool = { _ in false }
    public var memoryCard: (() -> String?)?
    public var pluginsCard: (() -> [(id: String, name: String, summary: String)])?
    var accountContext: ((String) -> String?)?
    var accountMemoryCard: ((String) -> String?)?
    public var memoryContext: ((_ chat: String, _ text: String, _ newSession: Bool, _ quick: Bool) -> String?)?
    public var memoryLost: ((_ chat: String) -> Void)?
    public var onTurn: ((String, String, String) -> Void)?
    public var recipeHint: ((String, String) -> String?)?
    public var plainChatNames: (() -> Bool)?
    public var onAnswered: ((String, String) -> Void)?
    public var onUserText: ((String, String) -> Void)?
    public var onReset: ((String) -> Void)?
    public var onTurnBegan: ((String) -> Void)?
    public var onTurnEnded: ((String) -> Void)?
    public var outsideRecently: (() -> Bool)?

    static func pluginsBlock(_ plugins: [(id: String, name: String, summary: String)]?) -> String? {
        guard let plugins, !plugins.isEmpty else {
            return nil
        }
        let lines = plugins.map { "- \($0.name) (\($0.id))" + ($0.summary.isEmpty ? "" : ": \($0.summary)") }.joined(separator: "\n")
        return "[Plugins installed in your VM. When a request matches one, read ~/.harness/plugins/<id>/GUIDE.md first and follow it:\n\(lines)\n]"
    }

    static func memoryBlock(_ card: String?) -> String? {
        guard let card, !card.isEmpty else {
            return nil
        }
        return "[What you remember about the user, from the memory on their Mac shared by all chats and agents. Use it naturally and don't recite it. Check changing facts with Telegram and past tool failures with the tool itself. Save new durable details with mcp__memory__remember:\n\(card)\n]"
    }

    public static let summaryLimit = 12_000

    public static func seed(_ history: [ChatTurn]) -> String? {
        func clipped(_ text: String, to limit: Int) -> String {
            guard text.utf8.count > limit,
                  let end = text.index(text.startIndex, offsetBy: limit, limitedBy: text.endIndex),
                  end < text.endIndex else { return text }
            return String(text[..<end]) + "…"
        }

        var summary: String?
        var lines: [String] = []
        var total = 0
        if let turn = history.last(where: { $0.role == "summary" }), let clean = HistoryMarker.cleaned(turn.text) {
            let text = clean.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                summary = "Summary of the earlier conversation:\n\(clipped(text, to: summaryLimit))"
                total = summary?.count ?? 0
            }
        }
        for turn in history.reversed() where turn.role != "summary" {
            let raw = turn.role == "assistant" ? HistoryMarker.cleaned(turn.text) : turn.text
            guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
            let line = "\(turn.name ?? (turn.role == "user" ? "User" : "You")): \(clipped(text, to: 2000))"
            let length = line.count
            guard total + length <= historyLimit + (summary == nil ? 0 : summaryLimit) else { break }
            total += length
            lines.append(line)
        }
        let entries = [summary].compactMap { $0 } + lines.reversed()
        var body = entries.joined(separator: "\n")
        let earlier = entries.dropLast(min(3, lines.count)).joined(separator: "\n")
        if earlier.utf8.count > 8192 {
            let ref = InjectionGuard.fingerprint(Data(earlier.utf8)).prefix(20)
            body = "[Dictator earlier turns \(earlier.unicodeScalars.count) \(ref)]\n" + body
        }
        guard !body.isEmpty else {
            return nil
        }
        return "[This Telegram chat so far, as the user sees it. Your session memory was reset (an update, a restart or a compaction), so continue from here as if you remembered it:\n\(body)\n]"
    }

    public static let compactPrompt = """
    [Agent Harness: compact this conversation] Write a summary of our whole conversation so far for your future self, who will continue it without the transcript. Keep the user's goals and preferences, facts and decisions, names, ids, links, file paths, chats, agents, plugins and automations involved, what you did and the results, and open questions and next steps. If an earlier summary is part of the conversation, fold it in so nothing from it is lost. Short sections with bullets, in the language of the conversation. Before answering, save lasting facts about the user (who they are, preferences, people, ongoing projects) with mcp__memory__remember if they are not there yet. Then reply with the summary only, no preamble.
    """

    public func compact(chat: String, history: [ChatTurn]) throws -> String {
        let reply = try message(chat: chat, text: AgentLink.compactPrompt, remember: false, history: history)
        let summary = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else {
            throw AgentLinkError.agent(status: 502, message: "the agent returned an empty summary")
        }
        sessions.set(nil, for: chat)
        journal.log("agent", "chat \(chat): compacted into \(summary.count) chars")
        return summary
    }

    static let slowPreparation: TimeInterval = 0.2

    public var onHandOff: ((_ parent: String, _ child: String) -> Void)?

    public func noteUserWords(chat: String, _ words: String) {
        onUserText?(chat, words)
    }

    public func handOff(from parent: String, to child: String) {
        onHandOff?(parent, child)
    }

    public func message(chat: String, text: String, memoryText: String? = nil, userWords: String? = nil, remember: Bool = true, record: Bool = true, history: [ChatTurn] = [], lane: AgentLane? = nil, temporary: Bool = false, continuing: Bool = false, onDelta: ((String) -> Void)? = nil, onProgress: (([String: Any]) -> Void)? = nil, onQueued: ((Int) -> Void)? = nil, onStarted: (() -> Void)? = nil, begins: (() -> Bool)? = nil) throws -> AgentReply {
        TurnClock.note(chat)
        lock.lock()
        let lane = AgentLink.lanesAllowed(rejectedAt: lanesRejectedAt) ? lane : nil
        lock.unlock()
        let remember = remember && !temporary
        let record = record && !temporary
        var retriedHistory = false
        do {
            return try deliver(chat: chat, text: text, memoryText: memoryText, userWords: userWords, remember: remember, record: record, history: history, lane: lane, temporary: temporary, continuing: continuing, onQueued: onQueued, onStarted: onStarted, onDelta: onDelta, onProgress: onProgress, begins: begins, onHistoryRetry: { retriedHistory = true })
        } catch let AgentLinkError.agent(status, message) where !retriedHistory && lane != nil && AgentLink.rejectsLanes(status: status, message: message) {
            lock.lock()
            lanesRejectedAt = Date()
            lock.unlock()
            journal.log("agent", "chat \(chat): the agent refused the \(lane?.rawValue ?? "") lane (\(message)); sending on the default route, lanes stay off for \(Int(AgentLink.laneCooldown / 60)) minutes")
            return try deliver(chat: chat, text: text, memoryText: memoryText, remember: remember, record: record, history: history, lane: nil, temporary: temporary, continuing: continuing, onQueued: onQueued, onStarted: onStarted, onDelta: onDelta, onProgress: onProgress, begins: begins)
        }
    }

    static let fullHistoryNote = "[Dictator restricted tools for this turn. Use the full conversation provided.]"

    static let temporaryNote = "[This is a temporary chat: the user asked that it isn't kept. Don't save anything from it to memory, notes, skills, recipes, automations or files for later, and don't bring up what you remember about them unless they ask. It is deleted when they leave.]"

    static let plainChatNamesNote = "[The Telegram app connected now is an older build that can't open links to chats or other tg:// links: in this reply name chats and messages without a link, and write any other tg:// link as plain text.]"

    static func noted(_ content: String, plainChatNames: Bool) -> String {
        return plainChatNames ? plainChatNamesNote + "\n\n" + content : content
    }

    static func lanesAllowed(rejectedAt: Date?, now: Date = Date()) -> Bool {
        return rejectedAt.map { now.timeIntervalSince($0) >= AgentLink.laneCooldown } ?? true
    }

    static func rejectsLanes(status: Int, message: String) -> Bool {
        return (status == 502 || status == 409) && message.contains("permission_denied")
    }

    private func deliver(chat: String, text original: String, memoryText: String? = nil, userWords: String? = nil, remember: Bool, record: Bool, history: [ChatTurn], lane: AgentLane?, temporary: Bool, continuing: Bool, onQueued: ((Int) -> Void)?, onStarted: (() -> Void)?, onDelta: ((String) -> Void)?, onProgress: (([String: Any]) -> Void)?, begins: (() -> Bool)? = nil, onHistoryRetry: (() -> Void)? = nil) throws -> AgentReply {
        guard isReady else { throw AgentLinkError.agentNotReady }
        if remember {
            lock.lock()
            lastChatValue = chat
            lock.unlock()
        }
        lock.lock()
        let epoch = stopEpochs[chat, default: 0]
        lock.unlock()
        return try chatLocks.with(chat, queued: onQueued, started: onStarted) {
            lock.lock()
            let stoppedWhileQueued = stopEpochs[chat, default: 0] != epoch
            if !stoppedWhileQueued {
                activeTurns.insert(chat)
            }
            lock.unlock()
            if stoppedWhileQueued {
                journal.log("agent", "chat \(chat): stopped by the user while it waited for the turn before it")
                throw AgentLinkError.cancelled
            }
            defer {
                lock.lock()
                activeTurns.remove(chat)
                notesInFlight.remove(chat)
                stopped.remove(chat)
                lock.unlock()
                onTurnEnded?(chat)
            }
            onTurnBegan?(chat)
            if let begins, !begins() {
                journal.log("agent", "chat \(chat): answered before the agent began; not sent to it")
                throw AgentLinkError.cancelled
            }
            // A queued request must clear the previous turn's approval silence only
            // once it gets the chat lock. A lane retry isn't a new owner message.
            if let userWords {
                noteUserWords(chat: chat, userWords)
            }
            let existing = sessions.session(for: chat)
            let prior = lock.withLock { checkpoints.removeValue(forKey: chat) }
            let sent = existing ?? AgentLink.mintSessionId()
            let prompt: String
            var checkpoint = TurnCheckpoint(session: sent)
            if continuing {
                guard let prior, prior.session == existing else {
                    return AgentReply(text: CoreL10n.tr("turn.expired"), sessionId: existing)
                }
                checkpoint = prior
                prompt = prior.instruction
            } else {
                prompt = original
            }
            register(agentSession: sent, for: chat)
            let headers = [("X-Hermes-Session-Key", TelegramBotRunner.sessionKey(chat)), ("X-Hermes-Session-Id", sent)]
            let userText = memoryText ?? prompt
            var pendingNotes = takeNotes(for: chat)
            let seed = existing == nil ? AgentLink.seed(history) : nil
            if seed != nil, CustomAgents.groupChat(forSession: chat) != nil {
                pendingNotes.removeAll(where: GroupTurn.isGroupNote)
            }
            var content = pendingNotes.isEmpty ? prompt : "[Updates since the user's last message, already shown to them in the chat:\n\(pendingNotes.joined(separator: "\n\n"))]\n\n\(prompt)"
            if let seed {
                content = seed + "\n\n" + content
                journal.log("agent", "chat \(chat): new session seeded with \(history.count) messages from Telegram")
            }
            let preparing = Date()
            if remember, let related = memoryContext?(chat, userText, existing == nil, lane == .fast) {
                content = related + "\n\n" + content
                journal.log("memory", "chat \(chat): added \(related.components(separatedBy: "\n- ").count - 1) related memories")
            }
            let learns = !temporary && (remember || EvalChats.contains(chat))
            if learns, let hint = recipeHint?(chat, userText) {
                content = hint + "\n\n" + content
            }
            if existing == nil, !temporary, let block = AgentLink.memoryBlock(accountMemoryCard.map { $0(chat) } ?? memoryCard?()) {
                content = block + "\n\n" + content
            }
            if existing == nil, temporary {
                content = AgentLink.temporaryNote + "\n\n" + content
            }
            if existing == nil, let block = AgentLink.pluginsBlock(pluginsCard?()) {
                content = block + "\n\n" + content
            }
            content = historyContent(withAccount(content, session: chat), for: chat)
            content = AgentLink.noted(content, plainChatNames: plainChatNames?() == true)
            let prepared = Date().timeIntervalSince(preparing)
            if prepared >= AgentLink.slowPreparation {
                journal.log("agent", "chat \(chat): memory lookup took \(String(format: "%.1f", prepared))s")
            }
            let started = Date()
            let response: HTTPResponse
            let raw: String?
            let streamError: String?
            var activeSession = sent
            func interrupted(_ error: Error, session: String) -> Error {
                let detail = String(describing: error)
                guard !checkpoint.calls.isEmpty || TurnInterruption.isProviderFailure(detail) else { return error }
                if !checkpoint.calls.isEmpty {
                    checkpoint.session = session
                    if sessions.session(for: chat) != session { sessions.set(session, for: chat) }
                    lock.withLock { checkpoints[chat] = checkpoint }
                }
                return TurnInterruption(details: detail, completed: checkpoint.completed.count, canContinue: !checkpoint.calls.isEmpty)
            }
            do {
                let filter = SilentReplyFilter(forward: onDelta ?? { _ in })
                var mediaLines = MediaLineFilter(collectPaths: false)
                if wasStopped(chat) {
                    throw AgentLinkError.cancelled
                }
                (response, raw, streamError) = try chatReply(headers: headers, text: content, onDelta: { delta in
                    guard onDelta != nil else { return }
                    let visible = mediaLines.feed(delta)
                    if !visible.isEmpty { filter.feed(visible) }
                }, onProgress: { progress in
                    if progress["type"] as? String == "tool" { checkpoint.note(progress) }
                    onProgress?(progress)
                }, cancelKey: chat, lane: lane, patient: true, onSession: { activeSession = $0 }, onHistoryRetry: onHistoryRetry)
                if streamError == nil, response.status == 200 {
                    let tail = mediaLines.endLine()
                    if !tail.isEmpty { filter.feed(tail) }
                }
            } catch {
                restoreNotes(pendingNotes, for: chat)
                memoryLost?(chat)
                if wasStopped(chat) {
                    throw AgentLinkError.cancelled
                }
                throw interrupted(error, session: activeSession)
            }
            if wasStopped(chat) {
                throw AgentLinkError.cancelled
            }
            guard response.status == 200 else {
                restoreNotes(pendingNotes, for: chat)
                memoryLost?(chat)
                if existing != nil && (response.status == 404 || response.status == 409) {
                    sessions.set(nil, for: chat)
                    if continuing { return AgentReply(text: CoreL10n.tr("turn.expired"), sessionId: nil) }
                }
                throw interrupted(AgentLinkError.agent(status: response.status, message: AgentLink.errorMessage(response.body)), session: sent)
            }
            let echoed = response.header("X-Hermes-Session-Id").flatMap { $0.isEmpty ? nil : $0 }
            let sessionId: String? = echoed ?? sent
            if let echoed, echoed != sent {
                register(agentSession: echoed, for: chat)
            }
            if let sessionId, sessionId != existing {
                sessions.set(sessionId, for: chat)
                if existing != nil {
                    memoryLost?(chat)
                }
            }
            if let failure = streamError ?? raw.flatMap({ TurnInterruption.isNotice($0) ? $0 : nil }) {
                memoryLost?(chat)
                throw interrupted(AgentLinkError.agent(status: 502, message: failure), session: echoed ?? sent)
            }
            let media = AgentLink.mediaLines(raw ?? CoreL10n.tr("agentLink.historyMarker.repeated"))
            let text = SilentReplyFilter.isSilent(media.text) ? "" : media.text
            journal.log("agent", "chat \(chat): \(text.isEmpty ? "no reply" : "\(text.count) chars") in \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
            if !media.paths.isEmpty {
                sendMedia(media.paths, chat: chat, sessionId: sessionId, lane: lane, onProgress: onProgress)
                if wasStopped(chat) {
                    throw AgentLinkError.cancelled
                }
            }
            lock.lock()
            if AgentLink.asksQuestion(text) {
                asking.insert(chat)
            } else {
                asking.remove(chat)
            }
            lock.unlock()
            if learns, raw != nil, !text.isEmpty {
                onAnswered?(chat, userText)
            }
            if remember, record, raw != nil {
                onTurn?(chat, userText, text)
            }
            return AgentReply(text: text, sessionId: sessionId)
        }
    }

    private static func containsMediaMarker(_ text: String) -> Bool {
        var bytes = text.utf8[...]
        while let start = bytes.firstIndex(of: UInt8(ascii: "M")) {
            if bytes[start...].starts(with: "MEDIA:".utf8) {
                return true
            }
            bytes = bytes[bytes.index(after: start)...]
        }
        return false
    }

    static func mediaLines(_ text: String) -> (text: String, paths: [String]) {
        guard containsMediaMarker(text) else {
            return (text, [])
        }
        var filter = MediaLineFilter(collectPaths: true)
        var kept = filter.feed(text)
        kept += filter.endLine()
        guard !filter.paths.isEmpty else { return (text, []) }
        return (kept.trimmingCharacters(in: .whitespacesAndNewlines), filter.paths)
    }

    static func mediaFollowUp(_ paths: [String]) -> String {
        return "[Your last reply printed MEDIA: lines, which the user only sees as text, so they were removed from it. Send each of these files to this chat now with mcp__widgets__send_file (no caption): \(paths.joined(separator: ", ")). If a file is missing, fetch or make it again first. Then reply with \(SilentReplyFilter.token) and nothing else. Next time call mcp__widgets__send_file directly.]"
    }

    private func sendMedia(_ paths: [String], chat: String, sessionId: String?, lane: AgentLane?, onProgress: (([String: Any]) -> Void)?) {
        var headers = [("X-Hermes-Session-Key", TelegramBotRunner.sessionKey(chat))]
        if let sessionId {
            headers.append(("X-Hermes-Session-Id", sessionId))
        }
        journal.log("agent", "chat \(chat): the reply printed \(paths.count) MEDIA: line\(paths.count == 1 ? "" : "s"); asking the agent to send \(paths.count == 1 ? "it" : "them") as files")
        do {
            let (response, streamed) = try complete(headers: headers, text: AgentLink.mediaFollowUp(paths), onDelta: nil, onProgress: onProgress, timeout: 180, cancelKey: chat, lane: lane)
            if response.status != 200 || streamed?.error != nil {
                journal.log("agent", "chat \(chat): sending the MEDIA: files failed (\(response.status))")
            }
        } catch {
            journal.log("agent", "chat \(chat): sending the MEDIA: files failed: \(error)")
        }
    }

    private func historyContent(_ content: String, for chat: String) -> String {
        return restrictedHistory(chat) ? AgentLink.fullHistoryNote + "\n\n" + content : content
    }

    func withAccount(_ text: String, session: String) -> String {
        guard let context = accountContext?(session) else { return text }
        return context + "\n\n" + text
    }

    public func runDetached(key: String, text: String, timeout: Int, memory: Bool = true, cancelKey: String? = nil, lane: AgentLane? = nil, onText: ((String) -> Void)? = nil, onProgress: (([String: Any]) -> Void)? = nil) throws -> String {
        defer {
            if let cancelKey {
                lock.lock()
                stopped.remove(cancelKey)
                lock.unlock()
            }
        }
        guard isReady else { throw AgentLinkError.agentNotReady }
        onTurnBegan?(key)
        defer { onTurnEnded?(key) }
        let withPlugins = AgentLink.pluginsBlock(pluginsCard?()).map { $0 + "\n\n" + text } ?? text
        let prepared = memory ? AgentLink.noted(AgentLink.memoryBlock(accountMemoryCard.map { $0(key) } ?? memoryCard?()).map { $0 + "\n\n" + withPlugins } ?? withPlugins, plainChatNames: plainChatNames?() == true) : text
        let content = historyContent(withAccount(prepared, session: key), for: key)
        register(agentSession: AgentLink.derivedSessionId(content), for: key)
        let (response, reply, streamError) = try chatReply(headers: [("X-Hermes-Session-Key", key)], text: content, onDelta: onProgress.map { _ in { onText?($0) } }, onProgress: onProgress, timeout: timeout, cancelKey: cancelKey, lane: lane, onSession: { [weak self] id in
            self?.register(agentSession: id, for: key)
        })
        if let cancelKey, wasStopped(cancelKey) {
            throw AgentLinkError.cancelled
        }
        guard response.status == 200 else {
            throw AgentLinkError.agent(status: response.status, message: AgentLink.errorMessage(response.body))
        }
        if let failure = streamError {
            throw AgentLinkError.agent(status: 502, message: failure)
        }
        return reply ?? CoreL10n.tr("agentLink.historyMarker.repeated")
    }

    public static func derivedSessionId(_ content: String) -> String {
        let capped = String(String.UnicodeScalarView(content.unicodeScalars.prefix(AgentLink.hermesTextCap)))
        return "api-" + InjectionGuard.fingerprint(Data(("\n" + capped).utf8)).prefix(16)
    }

    static let hermesTextCap = 65_536

    private func chatReply(headers: [(String, String)], text: String, onDelta: ((String) -> Void)?, onProgress: (([String: Any]) -> Void)?, timeout: Int = 600, cancelKey: String?, lane: AgentLane?, patient: Bool = false, onSession: ((String) -> Void)? = nil, onHistoryRetry: (() -> Void)? = nil) throws -> (HTTPResponse, String?, String?) {
        var headers = headers
        var prompt = text
        var retrySession: String?
        while true {
            let filter = onDelta.map(HistoryMarkerStream.init)
            var (response, stream) = try complete(headers: headers, text: prompt, onDelta: filter.map { $0.feed }, onProgress: onProgress, timeout: timeout, cancelKey: cancelKey, lane: lane, patient: patient, onSession: onSession)
            if let retrySession, response.header("X-Hermes-Session-Id") == nil {
                response.headers.append(("X-Hermes-Session-Id", retrySession))
            }
            let reply = stream.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) } ?? AgentLink.replyText(response.body)
            if let clean = HistoryMarker.cleaned(reply) {
                if response.status == 200 && stream?.error == nil { filter?.finish() }
                return (response, clean, stream?.error)
            }
            guard response.status == 200, stream?.error == nil, retrySession == nil else {
                return (response, nil, stream?.error)
            }
            if let cancelKey, lock.withLock({ stopped.contains(cancelKey) }) { throw AgentLinkError.cancelled }
            onHistoryRetry?()
            onProgress?(["type": "status", "kind": "context", "text": CoreL10n.tr("agentLink.historyMarker.retrying")])
            let session = response.header("X-Hermes-Session-Id").flatMap { $0.isEmpty ? nil : $0 } ?? headers.first { $0.0 == "X-Hermes-Session-Id" }?.1 ?? AgentLink.derivedSessionId(text)
            retrySession = session
            headers.removeAll { $0.0 == "X-Hermes-Session-Id" }
            headers.append(("X-Hermes-Session-Id", session))
            prompt = "[Your last response contained only an internal history marker. Answer the user's pending request using the results already obtained. If you need archived details, use the history tool. Do not repeat completed actions or print the marker.]"
        }
    }

    private func complete(headers: [(String, String)], text: String, onDelta: ((String) -> Void)?, onProgress: (([String: Any]) -> Void)? = nil, timeout: Int = 600, cancelKey: String? = nil, lane: AgentLane? = nil, patient: Bool = false, onSession: ((String) -> Void)? = nil) throws -> (HTTPResponse, SSEReply?) {
        var announced = false
        let payload: [String: Any] = ["model": lane?.route ?? "hermes-agent", "stream": onDelta != nil, "messages": [["role": "user", "content": text]]]
        let body = try JSONSerialization.data(withJSONObject: payload)
        var streamed: SSEReply?
        var raw = Data()
        let route = toolIO.route()
        defer { toolIO.end(route: route) }
        let tracked: (([String: Any]) -> Void)? = onProgress.map { onProgress in { [weak self] progress in
            if let cancelKey {
                self?.noteProgress(progress, key: cancelKey)
            }
            self?.toolIO.track(progress, route: route, sink: onProgress)
            onProgress(progress)
        } }
        let watched: ([String: Any]) -> Void = { [weak self] progress in
            if let approval = AgentApproval(progress: progress) {
                self?.ask(approval, key: cancelKey ?? headers.first { $0.0 == "X-Hermes-Session-Key" }?.1)
                return
            }
            if progress["type"] as? String == "tool", let status = progress["status"] as? String {
                if AgentLink.endedToolStatuses.contains(status) {
                    self?.toolEnded?(cancelKey, progress["tool"] as? String ?? "", progress["id"] as? String ?? "")
                } else if let tool = progress["tool"] as? String {
                    self?.toolStarted?(cancelKey, tool, progress["id"] as? String ?? "")
                }
            }
            tracked?(progress)
        }
        var response = try send(method: "POST", path: "/v1/chat/completions", headers: headers, body: body, timeout: timeout, cancelKey: cancelKey, patient: patient) { head, chunk in
            if !announced, let onSession, let id = head.header("X-Hermes-Session-Id"), !id.isEmpty {
                announced = true
                onSession(id)
            }
            if head.status == 200, let onDelta, head.header("Content-Type")?.lowercased().contains("text/event-stream") == true {
                let reply = streamed ?? SSEReply()
                streamed = reply
                reply.feed(chunk, onDelta: onDelta, onProgress: watched, onId: cancelKey.map { key in { [weak self] id in self?.noteRun(id, key: key) } })
            } else {
                raw.append(chunk)
            }
        }
        if let onDelta { streamed?.flushText(onDelta) }
        response.body = raw
        return (response, streamed)
    }

    public static func mintSessionId() -> String {
        return "dictator-" + UUID().uuidString.lowercased()
    }

    public func register(agentSession id: String, for key: String) {
        sessions.register(id: id, for: key)
    }

    public func alias(agentSession id: String, like known: String) {
        guard let key = chat(forAgentSession: known) else {
            return
        }
        register(agentSession: id, for: key)
    }

    public func chat(forAgentSession id: String) -> String? {
        guard !id.isEmpty else {
            return nil
        }
        return sessions.key(forId: id) ?? sessions.chat(for: id)
    }

    static var discardDelay: TimeInterval = 5
    static var deleteBackoff: TimeInterval = 10
    static let deleteAttempts = 6

    public func discard(chat: String) {
        var targets = sessions.ids(for: chat)
        if let stored = sessions.session(for: chat), !targets.contains(stored) {
            targets.append(stored)
        }
        sessions.set(nil, for: chat)
        guard !targets.isEmpty else {
            return
        }
        sessions.queueDeletes(targets)
        scheduleDeletes(after: AgentLink.discardDelay, attempt: 0)
    }

    public func sweepSessions(where matches: (String) -> Bool) {
        let leftover = sessions.ids(where: matches)
        guard !leftover.isEmpty || !sessions.pendingDeletes.isEmpty else {
            return
        }
        sessions.queueDeletes(leftover)
        scheduleDeletes(after: 0, attempt: 0)
    }

    var sessionsURL: URL? { sessions.url }

    func forgetAllSessions() -> Int {
        lock.withLock {
            notes.removeAll()
            notesInFlight.removeAll()
        }
        let queued = sessions.forgetAll()
        if queued > 0 {
            scheduleDeletes(after: 0, attempt: 0)
        }
        return queued
    }

    private func scheduleDeletes(after delay: TimeInterval, attempt: Int) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.flushDeletes(attempt: attempt)
        }
    }

    private func flushDeletes(attempt: Int) {
        var failed = 0
        for id in sessions.pendingDeletes {
            let escaped = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_"))) ?? id
            let status = try? send(method: "DELETE", path: "/api/sessions/\(escaped)", headers: [], body: nil, timeout: 30).status
            if let status, status < 300 || status == 404 {
                sessions.finishDelete(id)
                journal.log("agent", "Hermes session \(id) deleted (\(status))")
            } else {
                failed += 1
                journal.log("agent", "deleting Hermes session \(id) failed (\(status.map(String.init) ?? "no answer")); trying again later")
            }
        }
        if failed > 0, attempt + 1 < AgentLink.deleteAttempts {
            scheduleDeletes(after: AgentLink.deleteBackoff * pow(2, Double(attempt)), attempt: attempt + 1)
        }
    }

    public func reset(chat: String) {
        onReset?(chat)
        sessions.set(nil, for: chat)
        lock.lock()
        asking.remove(chat)
        notes.removeValue(forKey: chat)
        notesInFlight.remove(chat)
        lock.unlock()
        journal.log("agent", "chat \(chat): conversation reset")
    }

    @discardableResult
    public func resetGroupChat(_ chat: String) -> Int {
        let keys = sessions.remove { CustomAgents.groupChat(forSession: $0) == chat }
        lock.lock()
        for key in notes.keys where CustomAgents.groupChat(forSession: key) == chat {
            notes.removeValue(forKey: key)
        }
        notesInFlight = notesInFlight.filter { CustomAgents.groupChat(forSession: $0) != chat }
        lock.unlock()
        for key in keys {
            journal.log("agent", "chat \(key): conversation reset")
        }
        return keys.count
    }

    static func replyText(_ body: Data) -> String {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            return ""
        }
        if let content = message["content"] as? String {
            return content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let parts = message["content"] as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    static func errorMessage(_ body: Data) -> String {
        if let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
                return message
            }
            if let message = object["error"] as? String {
                return message
            }
        }
        return String(data: body.prefix(300), encoding: .utf8) ?? ""
    }

    public func probe(timeout: Int = 10, updatesReadiness: Bool = true) -> Bool {
        let healthy = (try? send(method: "GET", path: healthPath, headers: [], body: nil, timeout: timeout))?.status == 200
        lock.lock()
        if updatesReadiness {
            ready = healthy && !suspendedForRestart
            probeWanted = false
        } else if !healthy {
            probeWanted = true
        }
        lock.unlock()
        return healthy
    }

    public var wantsProbe: Bool {
        lock.lock()
        defer { lock.unlock() }
        return probeWanted
    }

    private func send(method: String, path: String, headers: [(String, String)], body: Data?, timeout seconds: Int = 600, cancelKey: String? = nil, patient: Bool = false, onBody: ((HTTPResponse, Data) -> Void)? = nil) throws -> HTTPResponse {
        if path != healthPath {
            lock.lock()
            lastUse = ProcessInfo.processInfo.systemUptime
            lock.unlock()
        }
        let fd = try connect()
        defer { close(fd) }
        if let cancelKey {
            lock.lock()
            let added = running.updateValue(fd, forKey: cancelKey) == nil
            lock.unlock()
            if added {
                AgentLink.track(1)
            }
        }
        var answered = false
        var sent = false
        defer {
            if let cancelKey {
                lock.lock()
                var removed = false
                if running[cancelKey] == fd {
                    if sent, !answered || stopped.contains(cancelKey) {
                        let now = ProcessInfo.processInfo.systemUptime
                        abruptEnds = abruptEnds.filter { now - $0.value < AgentLink.abruptEndMemory }
                        abruptEnds[cancelKey] = now
                    }
                    running.removeValue(forKey: cancelKey)
                    runs.removeValue(forKey: cancelKey)
                    if pendingStops[cancelKey]?.fd == fd {
                        pendingStops.removeValue(forKey: cancelKey)
                    }
                    toolStarts.removeValue(forKey: cancelKey)
                    awaitedClaims.removeValue(forKey: cancelKey)
                    removed = true
                }
                lock.unlock()
                if removed {
                    AgentLink.track(-1)
                }
            }
        }
        if let cancelKey {
            lock.lock()
            let stoppedAlready = stopped.contains(cancelKey)
            lock.unlock()
            if stoppedAlready {
                throw AgentLinkError.cancelled
            }
        }
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var head = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(GuestScripts.agentPort)\r\nAuthorization: Bearer \(apiKey)\r\nConnection: close\r\n"
        for (name, value) in headers {
            head += "\(name): \(value)\r\n"
        }
        if let body {
            head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n"
        }
        head += "\r\n"
        let writer = SocketWriter(fd: fd)
        sent = true
        writer.write(Data(head.utf8))
        if let body {
            writer.write(body)
        }
        guard !writer.failed else {
            throw AgentLinkError.transport("write failed")
        }
        let source = FileDescriptorSource(fd: fd)
        var agentAlive = false
        if onBody != nil, patient {
            var extensions = 0
            source.onStall = { [weak self] in
                guard let self, extensions < AgentLink.stallExtensions else {
                    return .stop
                }
                agentAlive = self.probe(timeout: 10)
                guard agentAlive else {
                    return .stop
                }
                extensions += 1
                self.journal.log("agent", "the agent has been quiet for \(seconds * extensions) s but answers /health; still waiting (\(extensions) of \(AgentLink.stallExtensions))")
                return .keepWaiting
            }
        }
        do {
            let reader = HTTPRequestReader(source: source)
            let response: HTTPResponse
            if let onBody {
                var head: HTTPResponse?
                response = try reader.readResponse { chunk in
                    onBody(head!, chunk)
                } head: { value in
                    head = value
                }
            } else {
                response = try reader.readResponse()
            }
            if source.stalled {
                throw HTTPParseError.malformed("the agent stopped sending")
            }
            answered = true
            return response
        } catch {
            throw AgentLink.readFailure(error, stalled: source.stalled, agentAlive: agentAlive, seconds: seconds * (AgentLink.stallExtensions + 1))
        }
    }

    static let stallExtensions = 3

    static func readFailure(_ error: Error, stalled: Bool, agentAlive: Bool, seconds: Int) -> AgentLinkError {
        guard stalled, agentAlive else {
            return .transport("\(error)")
        }
        return .agent(status: 504, message: "the agent sent nothing for \(seconds / 60) minutes, so this reply stopped waiting; ask it how it's going")
    }
}

final class SSEReply {
    private var pending = Data()
    private var event: String?
    private(set) var text = ""
    private(set) var error: String?
    private(set) var finished = false
    private(set) var completionId: String?
    private var collectingNotice = false
    private var possibleNotice = ""

    private func append(_ content: String, onDelta: (String) -> Void) {
        if collectingNotice {
            if let error, error.utf8.count < 4096 { self.error = error + content }
            return
        }
        possibleNotice += content
        let candidate = TurnInterruption.noticeCandidate(possibleNotice)
        if candidate.hasPrefix(TurnInterruption.noticePrefix) {
            collectingNotice = true
            error = possibleNotice
            possibleNotice = ""
        } else if !TurnInterruption.noticePrefix.hasPrefix(candidate) || possibleNotice.utf8.count > 512 {
            flushText(onDelta)
        }
    }

    func flushText(_ onDelta: (String) -> Void) {
        guard error == nil, !possibleNotice.isEmpty else { return }
        text += possibleNotice
        onDelta(possibleNotice)
        possibleNotice = ""
    }

    func feed(_ data: Data, onDelta: (String) -> Void, onProgress: (([String: Any]) -> Void)? = nil, onId: ((String) -> Void)? = nil) {
        pending.append(data)
        while let newline = pending.firstIndex(of: 10) {
            let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            pending.removeSubrange(pending.startIndex...newline)
            if line.isEmpty {
                event = nil
                continue
            }
            if line.hasPrefix("event:") {
                event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" {
                flushText(onDelta)
                finished = true
                continue
            }
            guard let object = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else { continue }
            if completionId == nil, let id = object["id"] as? String, id.hasPrefix("chatcmpl") {
                completionId = id
                onId?(id)
            }
            if let event, event != "error" {
                if event == "hermes.status", let detail = object["text"] as? String, TurnInterruption.isNotice(detail) {
                    error = detail
                    continue
                }
                if let progress = SSEReply.progress(event: event, object), let onProgress {
                    onProgress(progress)
                }
                continue
            }
            if let failure = object["error"] ?? (event == "error" ? object["message"] : nil) {
                let detail = (failure as? [String: Any])?["message"] as? String ?? failure as? String ?? "the agent failed"
                if let prior = error, !detail.contains(prior) {
                    error = prior.contains(detail) ? prior : prior + "\n" + detail
                } else {
                    error = detail
                }
                continue
            }
            guard let choices = object["choices"] as? [[String: Any]], let delta = choices.first?["delta"] as? [String: Any], let content = delta["content"] as? String, !content.isEmpty else { continue }
            append(content, onDelta: onDelta)
        }
    }

    static func progress(event: String, _ object: [String: Any]) -> [String: Any]? {
        switch event {
        case "hermes.tool.progress":
            guard let id = object["toolCallId"] as? String, let status = object["status"] as? String else {
                return nil
            }
            var progress: [String: Any] = ["type": "tool", "id": id, "status": status]
            if let tool = object["tool"] as? String {
                progress["tool"] = tool
            }
            for flag in ["kind", "warning", "security", "confirmation"] where object[flag] != nil {
                progress[flag] = object[flag]
            }
            if let emoji = object["emoji"] as? String, !emoji.isEmpty {
                progress["emoji"] = emoji
            }
            if let label = (object["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                progress["label"] = String(label.prefix(160))
            }
            return progress
        case "hermes.status":
            guard let text = (object["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            return ["type": "status", "kind": object["kind"] as? String ?? "", "text": String(text.prefix(160))]
        case "approval.request":
            return AgentApproval.event(object)
        default:
            return nil
        }
    }
}

public final class AgentSessions {
    static let generationKey = "_generation"
    static let idLimit = 2048

    let url: URL?
    private let idsURL: URL?
    private let lock = NSLock()
    private let persistenceLock = NSLock()
    private var map: [String: String]
    private var ids: [[String]]
    private var idKeys: [String: String]
    public private(set) var wasReset = false

    public init(url: URL?, generation: String? = nil) {
        self.url = url
        idsURL = url.map { $0.deletingPathExtension().appendingPathExtension("ids.json") }
        map = StateFile.load([String: String].self, from: url) ?? [:]
        ids = (StateFile.load([[String]].self, from: idsURL) ?? []).filter { $0.count == 2 }
        var reset = false
        if let generation, map[AgentSessions.generationKey] != generation {
            wasReset = map.keys.contains { $0 != AgentSessions.generationKey }
            map = [AgentSessions.generationKey: generation]
            ids = []
            reset = true
        }
        idKeys = Dictionary(ids.map { ($0[0], $0[1]) }, uniquingKeysWith: { _, last in last })
        if reset {
            save()
            saveIds()
        }
    }

    private func saveIds() {
        guard let idsURL else { return }
        persistenceLock.withLock {
            let snapshot = lock.withLock { ids }
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: idsURL, options: .atomic)
            }
        }
    }

    public func register(id: String, for key: String) {
        guard !id.isEmpty else {
            return
        }
        lock.lock()
        guard idKeys[id] != key else {
            lock.unlock()
            return
        }
        ids.removeAll { $0[0] == id }
        ids.append([id, key])
        if ids.count > AgentSessions.idLimit {
            ids.removeFirst(ids.count - AgentSessions.idLimit)
        }
        idKeys = Dictionary(ids.map { ($0[0], $0[1]) }, uniquingKeysWith: { _, last in last })
        lock.unlock()
        saveIds()
    }

    public func key(forId id: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return idKeys[id]
    }

    public func ids(for key: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return ids.filter { $0[1] == key }.map { $0[0] }
    }

    public func ids(where matches: (String) -> Bool) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return ids.filter { matches($0[1]) }.map { $0[0] }
    }

    private lazy var deletesURL: URL? = url.map { $0.deletingPathExtension().appendingPathExtension("deletes.json") }
    private lazy var deletes: [String: [String]] = StateFile.load([String: [String]].self, from: deletesURL) ?? [:]

    private func saveDeletesLocked() {
        if let deletesURL, let data = try? JSONEncoder().encode(deletes) {
            try? data.write(to: deletesURL, options: .atomic)
        }
    }

    public var pendingDeletes: [String] {
        lock.lock()
        defer { lock.unlock() }
        return deletes["pending"] ?? []
    }

    public func queueDeletes(_ targets: [String]) {
        lock.lock()
        let done = Set(deletes["done"] ?? [])
        var pending = deletes["pending"] ?? []
        for id in targets where !id.isEmpty && !done.contains(id) && !pending.contains(id) {
            pending.append(id)
        }
        deletes["pending"] = pending
        saveDeletesLocked()
        lock.unlock()
    }

    public func finishDelete(_ id: String) {
        lock.lock()
        deletes["pending"]?.removeAll { $0 == id }
        var done = deletes["done"] ?? []
        if !done.contains(id) {
            done.append(id)
        }
        deletes["done"] = Array(done.suffix(AgentSessions.idLimit))
        saveDeletesLocked()
        lock.unlock()
    }

    private func save() {
        guard let url else { return }
        persistenceLock.withLock {
            let snapshot = lock.withLock { map }
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    public func chat(for session: String) -> String? {
        guard !session.isEmpty else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        return map.first { $0.key != AgentSessions.generationKey && $0.value == session }?.key
    }

    public func session(for chat: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return map[chat]
    }

    public func set(_ session: String?, for chat: String) {
        lock.lock()
        map[chat] = session
        lock.unlock()
        save()
    }

    func forgetAll() -> Int {
        lock.lock()
        let targets = ids.map { $0[0] } + map.filter { $0.key != AgentSessions.generationKey }.map(\.value)
        map = map.filter { $0.key == AgentSessions.generationKey }
        ids = []
        idKeys = [:]
        lock.unlock()
        save()
        saveIds()
        queueDeletes(targets)
        return pendingDeletes.count
    }

    func remove(where matches: (String) -> Bool) -> [String] {
        lock.lock()
        let keys = map.keys.filter { $0 != AgentSessions.generationKey && matches($0) }
        for key in keys {
            map.removeValue(forKey: key)
        }
        lock.unlock()
        if !keys.isEmpty {
            save()
        }
        return keys
    }
}

final class ChatLocks {
    private let lock = NSLock()
    private var locks: [String: NSLock] = [:]
    private var waiting: [String: Int] = [:]

    func isWaiting(_ chat: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return waiting[chat] != nil
    }

    func with<T>(_ chat: String, queued: ((Int) -> Void)? = nil, started: (() -> Void)? = nil, _ body: () throws -> T) rethrows -> T {
        lock.lock()
        let chatLock = locks[chat] ?? NSLock()
        locks[chat] = chatLock
        lock.unlock()
        if !chatLock.try() {
            lock.lock()
            let position = waiting[chat, default: 0] + 1
            waiting[chat] = position
            lock.unlock()
            queued?(position)
            chatLock.lock()
            lock.lock()
            let left = (waiting[chat] ?? 1) - 1
            waiting[chat] = left > 0 ? left : nil
            lock.unlock()
            started?()
        }
        defer { chatLock.unlock() }
        return try body()
    }
}
