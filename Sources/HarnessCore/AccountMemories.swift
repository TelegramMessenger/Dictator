import Foundation

struct AccountMemory {
    let memory: UserMemory
    let deep: DeepMemory
    let usage: UsageLog
}

final class AccountMemories {
    private let root: URL
    private let journal: Journal
    private let legacy: AccountMemory
    private let bindLegacyHooks: (String) -> Void
    private var boundLegacyHooks = false
    private let lock = NSLock()
    private var accounts: [String: AccountMemory] = [:]

    init(root: URL, journal: Journal, legacy: AccountMemory, bindLegacyHooks: @escaping (String) -> Void = { _ in }) {
        self.bindLegacyHooks = bindLegacyHooks
        self.root = root
        self.journal = journal
        let owner = legacy.memory.bindDefaultAccount(nil)
        let accounts = Set(legacy.memory.turns.compactMap { TelegramAccount.id($0.chat) } + [owner].compactMap { $0 })
        if let owner, legacy.memory.hasMixedAccountHistory(accounts) {
            let directory = root.appendingPathComponent("accounts").appendingPathComponent(owner)
            self.legacy = AccountMemory(memory: legacy.memory, deep: legacy.deep.scoped(to: owner, directory: directory), usage: legacy.usage)
        } else {
            self.legacy = legacy
        }
        if let owner {
            bindLegacyHooks(owner)
            boundLegacyHooks = true
        }
        for account in accounts where account != owner {
            legacy.memory.moveTurns(for: account, to: store(chat: account).memory)
        }
    }

    func store(chat: String?) -> AccountMemory {
        guard let account = TelegramAccount.id(chat) else { return legacy }
        lock.lock()
        defer { lock.unlock() }
        let owner = legacy.memory.bindDefaultAccount(account)
        if let owner, !boundLegacyHooks {
            bindLegacyHooks(owner)
            boundLegacyHooks = true
        }
        guard owner != account else { return legacy }
        if let stored = accounts[account] { return stored }
        let directory = root.appendingPathComponent("accounts").appendingPathComponent(account)
        let memory = UserMemory(url: directory.appendingPathComponent("memory.json"), journal: journal)
        memory.index = MemoryIndex(url: directory.appendingPathComponent("memory-vectors.json"), journal: journal)
        memory.index?.embedder = legacy.memory.index?.embedder
        let result = AccountMemory(memory: memory, deep: legacy.deep.scoped(to: account, directory: directory), usage: UsageLog(url: directory.appendingPathComponent("app-usage.json"), journal: journal))
        accounts[account] = result
        return result
    }

    func owner(of memory: UserMemory) -> String? {
        if memory === legacy.memory { return memory.bindDefaultAccount(nil) }
        lock.lock()
        defer { lock.unlock() }
        return accounts.first { $0.value.memory === memory }?.key
    }

    var loaded: [AccountMemory] {
        lock.lock()
        defer { lock.unlock() }
        return [legacy] + accounts.values
    }
}
