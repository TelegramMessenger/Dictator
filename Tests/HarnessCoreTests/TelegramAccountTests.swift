import XCTest
@testable import HarnessCore

final class TelegramAccountTests: XCTestCase {
    func testEveryTurnIdentifiesItsOwnerAndMasksThePhone() throws {
        for key in ["101-other", "101-0", "101-3-", "101-3-4-5"] {
            XCTAssertNil(TelegramAccount.context(chat: key, profile: nil))
        }
        let model = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: model.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        link.accountContext = { chat in
            let id = TelegramAccount.id(chat)!
            return TelegramAccount.context(chat: chat, profile: ["id": id, "username": "user" + id, "phone": "123456789"])
        }
        for chat in ["101-3", "202-3", "101-3"] {
            _ = try link.message(chat: chat, text: "who am I?")
        }
        _ = try link.runDetached(key: "202-4", text: "background work", timeout: 5)
        let content = model.requests.compactMap { request -> String? in
            let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
            return (body?["messages"] as? [[String: Any]])?.last?["content"] as? String
        }
        XCTAssertEqual(content.count, 4)
        for (text, id) in zip(content, ["101", "202", "101", "202"]) {
            XCTAssertTrue(text.contains("user" + id))
            XCTAssertTrue(text.contains("•••89"))
            XCTAssertFalse(text.contains("123456789"))
        }
        XCTAssertFalse(try XCTUnwrap(TelegramAccount.context(chat: "101", profile: ["id": "202", "display_name": "Foreign"])).contains("Foreign"))
    }

    func testLegacyAgentSessionsResolveTheirStoredOwner() {
        let original = "agent-3-1700000000"
        for chat in ["101-4", "202-4", TelegramBotRunner.chat] {
            let key = CustomAgent.scopeLegacySession(original + "-side", to: chat)
            XCTAssertEqual(CustomAgent.originatingChat(key), chat)
            XCTAssertEqual(CustomAgent.scopeLegacySession(key, to: "999"), key)
        }
    }

    func testNamedAgentUsesTheOriginatingAccountsSessionAndFolder() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let agent = try agents.create(name: "Collector", instructions: "Collect contacts").get()
        var calls: [(String, String)] = []
        agents.run = { key, prompt in
            calls.append((key, prompt))
            return .success("done")
        }
        for chat in ["101-4", "202-4"] {
            _ = try agents.ask(agent, message: "write report", from: nil, callerChat: chat).get()
        }
        XCTAssertEqual(calls.map { $0.0 }, [agent.session(in: "101-4"), agent.session(in: "202-4")])
        XCTAssertNotEqual(agent.workFolder(in: "101-4"), agent.workFolder(in: "202-4"))
        XCTAssertTrue(calls[0].1.contains(agent.workFolder(in: "101-4")))
        XCTAssertTrue(calls[1].1.contains(agent.workFolder(in: "202-4")))
    }

    func testForeignTaskCannotBeListedOrChangedEvenWithKnownID() throws {
        let journal = Journal(url: nil)
        let tasks = BackgroundTasks(journal: journal, link: { nil }, isAppConnected: { true }, deliver: { _ in true })
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: journal, tasks: tasks)
        let own = tasks.track(title: "one", prompt: "first", chat: "101-4", source: "test", session: "101-4", stop: {})
        let foreign = tasks.track(title: "two", prompt: "second", chat: "202-4", source: "test", session: "202-4", stop: {})
        let rows = groupsRequest(server, "GET", "/v1/tasks", account: "101").json["tasks"] as? [[String: Any]]
        XCTAssertEqual(rows?.compactMap { $0["id"] as? Int }, [own.id])
        for path in ["detail", "stop", "retry", "remove"] {
            XCTAssertEqual(groupsRequest(server, "POST", "/v1/tasks/" + path, ["id": foreign.id], account: "101").status, 404)
        }
        XCTAssertEqual(tasks.task(id: foreign.id)?.status, .running)
    }

    func testUnattributedClientActsAsTheDefaultAccount() throws {
        let journal = Journal(url: nil)
        let automations = Automations(url: nil, journal: journal, readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        let own = try automations.schedule(title: "Own", prompt: "own", at: nil, inMinutes: 60, everyMinutes: nil, reportTo: "101-4").get()
        let foreign = try automations.schedule(title: "Foreign", prompt: "foreign", at: nil, inMinutes: 60, everyMinutes: nil, reportTo: "202-4").get()
        func listed(_ server: ClientServer, account: String? = nil) -> [Int]? {
            (groupsRequest(server, "GET", "/v1/automations", account: account).json["automations"] as? [[String: Any]])?.compactMap { $0["id"] as? Int }
        }
        let legacy = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: journal, automations: automations)
        XCTAssertEqual(listed(legacy), [own.id, foreign.id])
        let memory = UserMemory(url: nil, journal: journal)
        XCTAssertEqual(memory.bindDefaultAccount("101"), "101")
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: journal, automations: automations, memory: memory)
        XCTAssertEqual(listed(server), [own.id])
        XCTAssertEqual(listed(server, account: "202"), [foreign.id])
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/pause", ["id": foreign.id]).status, 404)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/update", ["id": foreign.id, "title": "Taken"]).status, 404)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/pause", ["id": foreign.id], account: "202").status, 200)
        XCTAssertEqual(automations.all.map(\.paused), [false, true])
    }

    func testTimersCanOnlyBeReadOrCancelledByTheirOriginatingChat() throws {
        let timers = ChatTimers(url: nil, journal: Journal(url: nil), deliver: { _ in true })
        let timer = try timers.set(seconds: 60, message: "first reminder", chat: "101-4").get()
        XCTAssertTrue(timers.list(chat: "202-4").isEmpty)
        XCTAssertFalse(timers.cancel(id: timer.id, chat: "202-4"))
        XCTAssertEqual(timers.list(chat: "101-4"), [timer])
        XCTAssertTrue(timers.cancel(id: timer.id, chat: "101-4"))
    }

    func testConfirmationWithSameIDInTwoAccountsResolvesIndependently() {
        let desk = TelegramBotConfirmDesk { _, _, _ in nil }
        let id = "same-request-123"
        XCTAssertEqual(desk.resolve(["id": id, "account": "101", "approved": true]).0, 200)
        func ask(_ account: String) -> String? {
            desk.confirm(["id": id, "kind": "send_message", "title": "Send?", "account": account], timeout: 0).1["answer"] as? String
        }
        XCTAssertEqual(ask("202"), "none")
        XCTAssertEqual(ask("101"), "mac")
    }

    func testSavedMessagesConfirmationIsReservedOncePerTurn() {
        let turn = TelegramExportTurn()
        var calls = 0
        func perform() -> ToolReply {
            calls += 1
            return .fail("Declined")
        }
        _ = turn.readOnce("read_messages", params: ["chat": "101"], account: "101", perform: perform)
        _ = turn.readOnce("batch", params: ["calls": [["name": "telegram.read_messages", "arguments": ["chat": "me", "limit": "20"]]]], account: "101", perform: perform)
        _ = turn.readOnce("read_messages", params: ["chat": "Saved Messages"], account: "101", perform: perform)
        XCTAssertEqual(calls, 1)
        _ = TelegramExportTurn().readOnce("read_messages", params: ["chat": "me"], account: "101", perform: perform)
        XCTAssertEqual(calls, 2)
    }

    func testPersistentApprovalSurvivesSealingAndOnlyItsOwnerCanRevokeIt() throws {
        var permissions = TelegramPermissions()
        let grant = try XCTUnwrap(TelegramAlwaysRule(action: "saved_messages", chat: nil, title: nil, account: "101"))
        permissions.rememberAlways(grant)
        XCTAssertEqual(permissions.savedMessages, "confirm")
        XCTAssertEqual((permissions.fileJSON["alwaysAllow"] as? [[String: String]])?.count, 0)
        XCTAssertEqual(TelegramPermissions(sealObject: permissions.sealObject), permissions)
        permissions.forgetAlways(action: grant.action, chat: nil, account: "202")
        XCTAssertEqual(permissions.alwaysAllow, [grant])
        permissions.forgetAlways(action: grant.action, chat: nil, account: "101")
        XCTAssertTrue(permissions.alwaysAllow.isEmpty)
    }

    func testApprovalDecodingKeepsTheFirstTitlePerActionAccountAndChat() {
        let rows = [
            ["action": "send_message", "chat": "7", "account": "1", "title": "First"],
            ["action": "send_message", "chat": "7", "account": "1", "title": "Later"],
            ["action": "send_message", "chat": "7", "account": "2"],
            ["action": "send_message", "chat": "7"],
            ["action": "send_message", "chat": "8", "account": "1"],
            ["action": "read_messages", "chat": "7", "account": "1"],
            ["action": "send_message", "account": "1"]
        ]
        XCTAssertEqual(TelegramPermissions.alwaysRules(rows).map(\.json), [rows[0]] + Array(rows.dropFirst(2)))

        let unique = (1 ... TelegramAlwaysRule.limit + 1).map { ["action": "send_message", "chat": String($0)] }
        let decoded = TelegramPermissions.alwaysRules(unique + [unique[0]])
        XCTAssertEqual(decoded.map(\.json), Array(unique.dropFirst()))
    }

    func testLegacyApprovalsMoveToTheDefaultOwnerOnlyOnce() throws {
        var permissions = TelegramPermissions()
        permissions.savedMessages = "allow"
        permissions.rememberAlways(try XCTUnwrap(TelegramAlwaysRule(action: "send_message", chat: "44", title: "Chat")))
        permissions.bindLegacyApprovals(to: "101")
        permissions.bindLegacyApprovals(to: "202")
        XCTAssertEqual(permissions.savedMessages, "confirm")
        XCTAssertEqual(permissions.alwaysAllow.compactMap(\.account), ["101", "101"])
        XCTAssertEqual(TelegramPermissions(sealObject: permissions.sealObject), permissions)
    }

    func testLegacyMemoryKeepsKnownTurnsWithTheirAccountsAcrossRestart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = Journal(url: nil)
        func legacy() -> AccountMemory {
            AccountMemory(memory: UserMemory(url: root.appendingPathComponent("memory.json"), journal: journal), deep: DeepMemory(stateURL: nil, journal: journal) { throw HarnessFailure("offline") }, usage: UsageLog(url: nil, journal: journal))
        }
        let seed = legacy()
        seed.memory.record(chat: "101-3", user: "first", reply: "reply")
        seed.memory.record(chat: "202-4", user: "second", reply: "reply")
        _ = try seed.memory.remember("First account fact", source: "legacy").get()
        for _ in 0..<2 {
            let stores = AccountMemories(root: root, journal: journal, legacy: legacy())
            let first = stores.store(chat: "101-3"), second = stores.store(chat: "202-4")
            XCTAssertEqual(first.memory.turns.map(\.chat), ["101-3"])
            XCTAssertEqual(second.memory.turns.map(\.chat), ["202-4"])
            XCTAssertEqual(stores.owner(of: first.memory), "101")
            XCTAssertEqual(stores.owner(of: second.memory), "202")
            XCTAssertEqual(first.deep.bankName, "telegram-user-101")
            XCTAssertEqual(second.deep.bankName, "telegram-user-202")
            XCTAssertEqual(first.memory.all.count, 1)
            XCTAssertTrue(second.memory.all.isEmpty)
        }
    }
}
