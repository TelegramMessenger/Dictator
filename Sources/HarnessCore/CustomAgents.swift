import Foundation

public struct CustomAgent: Codable, Equatable {
    public let id: Int
    public var name: String
    public var instructions: String
    public let created: Date
    public var speed: String? = nil
    public var conversation: String? = nil
    public var scratch: Bool? = nil
    public var avatar: AgentAvatar? = nil
    var folderName: String? = nil

    public var isScratch: Bool {
        return scratch == true
    }

    public var lane: AgentLane? {
        return speed.flatMap(AgentLane.init)
    }

    public var json: [String: Any] {
        json(using: ISO8601DateFormatter())
    }

    func json(using formatter: ISO8601DateFormatter) -> [String: Any] {
        return ["id": id, "name": name, "instructions": instructions, "speed": speed ?? "auto", "folder": workFolder, "created": formatter.string(from: created), "avatar": shownAvatar.json, "role": CustomAgent.role(instructions)]
    }

    public var shownAvatar: AgentAvatar {
        return avatar.flatMap { $0.isValid ? $0 : nil } ?? .default(for: id)
    }

    fileprivate var folderComponent: String {
        let slug = String((folderName ?? name).lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? "agent-\(id)" : slug
    }

    public var workFolder: String {
        "~/work/agents/\(folderComponent)"
    }

    func workFolder(in chat: String?) -> String {
        if let account = TelegramAccount.id(chat) { return workFolder + "/accounts/" + account }
        if let chat, TelegramBotRunner.isBotChat(chat) { return workFolder + "/bot" }
        return workFolder
    }

    public static func speed(_ value: String?) -> String?? {
        guard let value = value?.trimmingCharacters(in: .whitespaces).lowercased(), !value.isEmpty else {
            return .none
        }
        if value == "auto" {
            return .some(nil)
        }
        return AgentLane(rawValue: value).map { .some($0.rawValue) }
    }

    public var sessionKey: String {
        return "custom-agent-\(id)-\(Int(created.timeIntervalSince1970))"
    }

    public var chatKey: String {
        return "agent-\(id)-\(Int(created.timeIntervalSince1970))"
    }

    func session(in chat: String) -> String {
        guard TelegramAccount.id(chat) != nil || TelegramBotRunner.isBotChat(chat) else { return chatKey }
        return chatKey + "-account-chat-" + chat
    }

    static func scopeLegacySession(_ key: String, to chat: String) -> String {
        guard TelegramAccount.id(chat) != nil || TelegramBotRunner.isBotChat(chat) else { return key }
        let fields = key.split(separator: "-", maxSplits: 3)
        guard fields.count >= 3, fields[0] == "agent", Int(fields[1]) != nil, Int(fields[2]) != nil else { return key }
        let suffix = fields.count == 4 ? String(fields[3]) : ""
        guard suffix.isEmpty || suffix == "side" || suffix.hasPrefix("ask-") else { return key }
        return fields.prefix(3).joined(separator: "-") + "-account-chat-" + chat + (suffix.isEmpty ? "" : "-" + suffix)
    }

    static func originatingChat(_ key: String) -> String? {
        guard let range = key.range(of: "-account-chat-") else { return nil }
        var origin = key[range.upperBound...]
        for suffix in ["-ask-", "-side"] {
            if let start = origin.range(of: suffix) { origin = origin[..<start.lowerBound] }
        }
        return ClientServer.chatId(String(origin))
    }

    public func memberKey(in chat: String) -> String {
        return chatKey + CustomAgents.memberSeparator + chat
    }

    public func owns(session key: String) -> Bool {
        return key == chatKey || key.hasPrefix(chatKey + "-")
    }

    public func prompt(_ text: String, from caller: String? = nil, team: [CustomAgent] = [], chat: String? = nil) -> String {
        let who = caller.map { "\($0) asks you" } ?? "The user writes to you"
        let others = team.filter { $0.id != id }.prefix(12).map { "\($0.name) (\(CustomAgent.role($0.instructions)))" }
        let teamLine = others.isEmpty ? "" : "\nYour teammates, other agents you can ask with ask_agent (quick questions) or delegate_to_agent (whole jobs): \(others.joined(separator: "; ")). Put your name, \"\(name)\", in from.\n"
        return """
        You are "\(name)", a custom agent the user created in Dictator. Your own work folder in the VM is \(workFolder(in: chat)): create it if needed and keep your files there, apart from other agents. Stay in this role and follow its instructions:
        \(instructions)
        \(teamLine)
        \(who):
        \(text)
        """
    }

    public static let everyoneLine = "The user's message goes to everyone at once, and everyone answers at the same time without seeing the others' answers. Answer only from your own role and keep it short; leave what belongs to another agent to them. If you have nothing useful to add, reply \(SilentReplyFilter.token) and nothing else."
    public static let namedLine = "The user wrote this to you by name, so answer it."

    public func groupPrompt(_ text: String, members: [CustomAgent], named: Bool, chat: String? = nil) -> String {
        let others = members.filter { $0.id != id }.map { "\($0.name) (\(CustomAgent.role($0.instructions)))" }
        return """
        You are "\(name)" in a Telegram group chat with the user and these AI agents: \(others.isEmpty ? "none" : others.joined(separator: "; ")).
        \(named ? CustomAgent.namedLine : CustomAgent.everyoneLine)
        Your work folder is \(workFolder(in: chat)). Your role and instructions:
        \(instructions)
        The user writes to the group:
        \(text)
        """
    }

    static func role(_ instructions: String) -> String {
        let lines = instructions as NSString
        var start = 0
        while start < lines.length {
            let newline = lines.rangeOfCharacter(from: .newlines, range: NSRange(location: start, length: lines.length - start))
            if newline.location == NSNotFound {
                let line = start == 0 ? instructions : lines.substring(from: start)
                return formatRoleLine(line)
            }
            let line = lines.substring(with: NSRange(location: start, length: newline.location - start))
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                return formatRoleLine(line)
            }
            start = NSMaxRange(newline)
        }
        return ""
    }

    private static func formatRoleLine(_ line: String) -> String {
        let sentence = line.split(separator: ".", maxSplits: 1).first ?? line[...]
        let trimmed = sentence.trimmingCharacters(in: .whitespaces)
        let prefix = trimmed.prefix(91)
        return prefix.count > 90 ? String(prefix.prefix(89)) + "…" : trimmed
    }
}

final class AskDeadline {
    enum End: Equatable {
        case answered
        case expired
        case stopped
    }

    private let lock = NSLock()
    private var began = false
    private var finished = false
    private var end = End.answered

    func begin() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard end == .answered, !finished else {
            return false
        }
        began = true
        return true
    }

    enum Closed: Equatable {
        case tooLate
        case waiting
        case running
    }

    private func close(_ how: End) -> Closed {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, end == .answered else {
            return .tooLate
        }
        end = how
        return began ? .running : .waiting
    }

    func expire() -> Closed {
        return close(.expired)
    }

    func stop() -> Closed {
        return close(.stopped)
    }

    func finish() -> End {
        lock.lock()
        defer { lock.unlock() }
        finished = true
        return end
    }

    static func describe(_ limit: TimeInterval) -> String {
        let seconds = max(1, Int(limit.rounded()))
        guard seconds >= 60 else {
            return seconds == 1 ? "1 second" : "\(seconds) seconds"
        }
        let minutes = seconds / 60
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}

public struct AgentExchange: Equatable {
    public enum Stage: Equatable {
        case asked
        case answered(String)
        case failed(String)
    }

    public let agent: CustomAgent
    public let sender: CustomAgent?
    public let callerChat: String?
    public let message: String
    public let stage: Stage

    public init(agent: CustomAgent, sender: CustomAgent?, callerChat: String?, message: String, stage: Stage) {
        self.agent = agent
        self.sender = sender
        self.callerChat = callerChat
        self.message = message
        self.stage = stage
    }
}

public final class CustomAgents {
    public static let maximum = 30
    public static let maximumInstructions = 8000

    private let lock = NSLock()
    private let url: URL?
    private let ids: IdCounter
    private let journal: Journal
    private var items: [CustomAgent] = []
    private let now: () -> Date
    public var onChange: (() -> Void)?
    weak var goals: ChatGoals?
    public var run: ((_ key: String, _ prompt: String) -> Result<String, HarnessFailure>)?
    public var converse: ((_ chat: String, _ prompt: String, _ lane: AgentLane?, _ onProgress: (([String: Any]) -> Void)?) -> Result<String, HarnessFailure>)?
    public var onExchange: ((AgentExchange) -> Void)?
    public var converseTurn: ((_ chat: String, _ prompt: String, _ lane: AgentLane?, _ onProgress: (([String: Any]) -> Void)?, _ begins: @escaping () -> Bool) -> Result<String, HarnessFailure>)?
    public var cancel: ((_ session: String) -> Void)?
    public var onHandOff: ((_ parent: String, _ child: String) -> Void)?
    public var askTimeout: TimeInterval = 300
    static let stopMemory: TimeInterval = 60
    private var asked: [String: [String: AskDeadline]] = [:]
    private var stops: [String: Date] = [:]

    private func track(ask session: String, by caller: String?, state: AskDeadline?) {
        guard let caller else {
            return
        }
        lock.lock()
        if let state {
            asked[caller, default: [:]][session] = state
        } else {
            asked[caller]?[session] = nil
            if asked[caller]?.isEmpty == true {
                asked[caller] = nil
            }
        }
        lock.unlock()
    }

    private func wasStopped(_ caller: String?, since called: Date) -> Bool {
        guard let caller else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        return stops[caller].map { $0 >= called } ?? false
    }

    @discardableResult
    public func stopAsks(by caller: String, now: Date = Date()) -> Int {
        var stopped = 0
        var pending = [caller]
        var seen: Set<String> = [caller]
        while let current = pending.popLast() {
            lock.lock()
            stops = stops.filter { now.timeIntervalSince($0.value) < CustomAgents.stopMemory }
            stops[current] = now
            let sessions = asked[current] ?? [:]
            lock.unlock()
            for session in sessions.keys.sorted() where seen.insert(session).inserted {
                stopped += 1
                if sessions[session]?.stop() == .running {
                    journal.log("agents", "stopping the question in \(session): the chat that asked was stopped")
                    cancel?(session)
                    pending.append(session)
                }
            }
        }
        return stopped
    }
    public var isBusy: ((_ chat: String) -> Bool)?
    public var note: ((_ chat: String, _ text: String) -> Void)?

    public func teammates(of agent: CustomAgent?) -> [CustomAgent] {
        return all.filter { $0.id != agent?.id && $0.isScratch == (agent?.isScratch ?? false) }
    }

    public init(url: URL?, journal: Journal, now: @escaping () -> Date = Date.init) {
        self.url = url
        ids = IdCounter(beside: url)
        self.journal = journal
        self.now = now
        if let stored = StateFile.load([CustomAgent].self, from: url, dates: true, journal: journal) {
            items = stored
        }
    }

    public var all: [CustomAgent] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    public func noteConversation(_ chat: String, for id: Int) {
        lock.lock()
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].conversation != chat else {
            lock.unlock()
            return
        }
        var updated = items
        updated[index].conversation = chat
        _ = saveLocked(updated, for: updated[index])
        lock.unlock()
    }

    public static let memberSeparator = "-in-"

    public static func groupChat(forSession key: String) -> String? {
        guard let range = key.range(of: memberSeparator) else {
            return nil
        }
        return ClientServer.chatId(String(key[range.upperBound...]))
    }

    public func conversation(forSession key: String) -> String? {
        return CustomAgent.originatingChat(key) ?? CustomAgents.groupChat(forSession: key) ?? all.first { $0.owns(session: key) }?.conversation
    }

    public func member(forSession key: String, running: [String]) -> Int? {
        guard let chat = CustomAgents.groupChat(forSession: key), let agent = agent(forSession: key), key == agent.memberKey(in: chat) else {
            return nil
        }
        let others = running.filter { $0 != key && CustomAgents.groupChat(forSession: $0) == chat }
        return others.isEmpty ? agent.id : nil
    }

    public func agent(forSession key: String) -> CustomAgent? {
        return all.first { $0.owns(session: key) }
    }

    public func find(_ reference: Any?) -> CustomAgent? {
        return find(reference, requireUniqueName: false)
    }

    func find(_ reference: Any?, requireUniqueName: Bool) -> CustomAgent? {
        return CustomAgents.resolve(reference, in: all, id: \.id, name: \.name, requireUniqueName: requireUniqueName)
    }

    static func resolve<T>(_ reference: Any?, in items: [T], id: (T) -> Int, name: (T) -> String, requireUniqueName: Bool) -> T? {
        if let number = reference as? NSNumber {
            return items.first { id($0) == number.intValue }
        }
        guard let raw = (reference as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let number = Int(raw.hasPrefix("#") ? String(raw.dropFirst()) : raw) {
            return items.first { id($0) == number }
        }
        if let exact = items.first(where: { name($0).caseInsensitiveCompare(raw) == .orderedSame }) {
            return exact
        }
        var match: T?
        for item in items where name(item).localizedCaseInsensitiveContains(raw) {
            if !requireUniqueName {
                return item
            }
            guard match == nil else {
                return nil
            }
            match = item
        }
        return match
    }

    public static let maximumScratch = 10

    public var visible: [CustomAgent] {
        return all.filter { !$0.isScratch }
    }

    public func create(name rawName: String, instructions rawInstructions: String, speed: String? = nil, avatar: AgentAvatar? = nil, scratchFor chat: String? = nil) -> Result<CustomAgent, HarnessFailure> {
        let name = CustomAgents.clean(rawName)
        let instructions = rawInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return .failure(HarnessFailure("give the agent a name"))
        }
        guard !instructions.isEmpty else {
            return .failure(HarnessFailure("describe what the agent does in instructions"))
        }
        guard instructions.count <= CustomAgents.maximumInstructions else {
            return .failure(HarnessFailure("instructions are limited to \(CustomAgents.maximumInstructions) characters"))
        }
        lock.lock()
        var updated = items
        if chat != nil {
            updated.removeAll { $0.isScratch && $0.name.caseInsensitiveCompare(name) == .orderedSame }
            let scratch = updated.filter(\.isScratch)
            if scratch.count >= CustomAgents.maximumScratch, let oldest = scratch.first {
                updated.removeAll { $0.id == oldest.id }
            }
        }
        guard chat != nil || updated.filter({ !$0.isScratch }).count < CustomAgents.maximum else {
            lock.unlock()
            return .failure(HarnessFailure("there are already \(CustomAgents.maximum) agents; remove one first"))
        }
        guard !updated.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            lock.unlock()
            return .failure(HarnessFailure("an agent named \"\(name)\" already exists"))
        }
        var agent = CustomAgent(id: ids.take(after: items.map(\.id)), name: name, instructions: instructions, created: now(), speed: CustomAgent.speed(speed) ?? nil, conversation: chat, scratch: chat == nil ? nil : true, avatar: avatar)
        let occupied = Set(updated.map(\.folderComponent))
        var suffix = 1
        while occupied.contains(agent.folderComponent) {
            agent.folderName = "agent-\(agent.id)-\(suffix)"
            suffix += 1
        }
        updated.append(agent)
        guard saveLocked(updated, for: agent) else {
            lock.unlock()
            return .failure(Self.saveFailure)
        }
        lock.unlock()
        journal.log("agents", "#\(agent.id) created: \(name)\(chat == nil ? "" : " (evaluation only, not saved)")")
        if chat == nil {
            onChange?()
        }
        return .success(agent)
    }

    public func update(id: Int, name rawName: String?, instructions rawInstructions: String?, speed: String? = nil, avatar: AgentAvatar? = nil) -> Result<CustomAgent, HarnessFailure> {
        let name = rawName.map(CustomAgents.clean)
        let instructions = rawInstructions?.trimmingCharacters(in: .whitespacesAndNewlines)
        if name?.isEmpty == true || instructions?.isEmpty == true {
            return .failure(HarnessFailure("name and instructions can't be empty"))
        }
        if let instructions, instructions.count > CustomAgents.maximumInstructions {
            return .failure(HarnessFailure("instructions are limited to \(CustomAgents.maximumInstructions) characters"))
        }
        lock.lock()
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return .failure(HarnessFailure("no agent #\(id)"))
        }
        if let name, items.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            lock.unlock()
            return .failure(HarnessFailure("an agent named \"\(name)\" already exists"))
        }
        var updated = items
        if let name {
            updated[index].folderName = updated[index].folderComponent
            updated[index].name = name
        }
        if let instructions {
            updated[index].instructions = instructions
        }
        if let speed = CustomAgent.speed(speed) {
            updated[index].speed = speed
        }
        if let avatar {
            updated[index].avatar = avatar
        }
        let agent = updated[index]
        guard saveLocked(updated, for: agent) else {
            lock.unlock()
            return .failure(Self.saveFailure)
        }
        lock.unlock()
        journal.log("agents", "#\(id) updated")
        onChange?()
        return .success(agent)
    }

    @discardableResult
    public func remove(id: Int) -> Bool {
        (try? removeSaved(id: id)) != nil
    }

    func removeSaved(id: Int) throws -> CustomAgent? {
        lock.lock()
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        var updated = items
        let agent = updated.remove(at: index)
        guard saveLocked(updated, for: agent) else {
            lock.unlock()
            throw Self.saveFailure
        }
        lock.unlock()
        journal.log("agents", "#\(id) removed")
        onChange?()
        return agent
    }

    public func sideSession(_ agent: CustomAgent) -> String {
        return agent.chatKey + "-side"
    }

    public func session(for agent: CustomAgent, busy: Bool = false) -> String {
        return busy || isBusy?(agent.chatKey) == true ? sideSession(agent) : agent.chatKey
    }

    public func announce(_ agent: CustomAgent, sender: CustomAgent?, callerChat: String?, message: String, _ stage: AgentExchange.Stage) {
        guard !agent.isScratch, sender?.isScratch != true, sender?.id != agent.id else {
            return
        }
        onExchange?(AgentExchange(agent: agent, sender: sender, callerChat: callerChat, message: message, stage: stage))
    }

    public static let stoppedWithAsker = "stopped: the chat that asked was stopped"

    public func ask(_ agent: CustomAgent, message rawMessage: String, from caller: String?, busy: Bool = false, session explicit: String? = nil, sender: CustomAgent? = nil, callerChat: String? = nil, callerSession: String? = nil, calledAt: Date = Date(), announces: Bool = true, onProgress: (([String: Any]) -> Void)? = nil) -> Result<String, HarnessFailure> {
        let message = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            return .failure(HarnessFailure("message is required"))
        }
        let owner = callerChat ?? callerSession.flatMap(CustomAgent.originatingChat) ?? callerSession.flatMap { TelegramAccount.id($0) == nil ? nil : $0 }
        let main = owner.map(agent.session(in:)) ?? agent.chatKey
        let session = explicit ?? (busy ? main + "-side" : main)
        journal.log("agents", "#\(agent.id) asked (\(message.count) chars)\(session == agent.chatKey ? "" : " in a side session; its chat is busy")")
        let turn: ((String, String, AgentLane?, (([String: Any]) -> Void)?, @escaping () -> Bool) -> Result<String, HarnessFailure>)?
        if let converseTurn {
            turn = converseTurn
        } else if let converse {
            turn = { chat, prompt, lane, progress, begins in
                guard begins() else {
                    return .failure(HarnessFailure(AgentLinkError.cancelled.description))
                }
                return converse(chat, prompt, lane, progress)
            }
        } else {
            turn = nil
        }
        if let turn {
            func announce(_ stage: AgentExchange.Stage) {
                if announces {
                    self.announce(agent, sender: sender, callerChat: callerChat, message: message, stage)
                }
            }
            let watch = AskDeadline()
            track(ask: session, by: callerSession, state: watch)
            guard !wasStopped(callerSession, since: calledAt) else {
                track(ask: session, by: callerSession, state: nil)
                journal.log("agents", "#\(agent.id) not asked: the chat that asked was stopped first")
                return .failure(HarnessFailure(CustomAgents.stoppedWithAsker))
            }
            announce(.asked)
            let limit = askTimeout
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + limit) { [weak self] in
                let closed = watch.expire()
                guard closed != .tooLate else {
                    return
                }
                self?.journal.log("agents", "#\(agent.id) didn't answer in \(Int(limit))s; stopping its turn")
                if closed == .running {
                    self?.cancel?(session)
                    self?.stopAsks(by: session)
                }
            }
            if let parent = callerSession ?? callerChat {
                onHandOff?(parent, session)
            }
            var result = turn(session, agent.prompt(message, from: caller, team: teammates(of: agent), chat: owner ?? CustomAgent.originatingChat(session)), agent.lane, onProgress, { watch.begin() })
            let end = watch.finish()
            track(ask: session, by: callerSession, state: nil)
            if case .failure = result {
                switch end {
                case .expired:
                    result = .failure(HarnessFailure("\(agent.name) didn't answer in \(AskDeadline.describe(limit)) and was stopped. Ask something narrower, or hand it the whole job with delegate_to_agent."))
                case .stopped:
                    result = .failure(HarnessFailure(CustomAgents.stoppedWithAsker))
                case .answered:
                    break
                }
            }
            switch result {
            case let .success(reply):
                if session != main {
                    note?(main, "While you were busy, \(caller ?? "someone") asked you: \(String(message.prefix(500)))\nYou answered: \(String(reply.prefix(1500)))")
                }
                announce(.answered(reply))
            case let .failure(failure):
                announce(.failed(failure.message))
            }
            return result
        }
        guard let run else {
            return .failure(HarnessFailure("the agent isn't running"))
        }
        if let parent = callerSession ?? callerChat {
            onHandOff?(parent, session)
        }
        let key = owner == nil && explicit == nil ? agent.sessionKey : session
        return run(key, agent.prompt(message, from: caller, chat: owner ?? CustomAgent.originatingChat(key)))
    }

    public static func turns(through link: @escaping () -> AgentLink?) -> (String, String, AgentLane?, (([String: Any]) -> Void)?, @escaping () -> Bool) -> Result<String, HarnessFailure> {
        return { chat, prompt, lane, onProgress, begins in
            guard let link = link() else {
                return .failure(HarnessFailure("the agent isn't running"))
            }
            do {
                return .success(try link.message(chat: chat, text: prompt, remember: false, lane: lane, onProgress: onProgress, begins: begins).text)
            } catch {
                return .failure(HarnessFailure((error as? AgentLinkError)?.description ?? "\(error)"))
            }
        }
    }

    static func clean(_ value: String) -> String {
        let line = value.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return String(line.prefix(60))
    }

    static let saveFailure = HarnessFailure("Could not save agent changes. Try again.")

    private func saveLocked(_ updated: [CustomAgent], for agent: CustomAgent) -> Bool {
        if let url, !agent.isScratch {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try encoder.encode(updated.filter { !$0.isScratch }).write(to: url, options: .atomic)
            } catch {
                return false
            }
        }
        items = updated
        return true
    }
}
