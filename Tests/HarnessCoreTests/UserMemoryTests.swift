import XCTest
@testable import HarnessCore

final class UserMemoryTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    private func make(_ url: URL? = nil) -> UserMemory {
        return UserMemory(url: url, journal: Journal(url: nil), now: { [unowned self] in self.clock })
    }

    private func withReadOnlyMemory(_ check: (UserMemory, URL, () throws -> Void) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = folder.appendingPathComponent("memory.json")
        let memory = make(url)
        func restoreWrites() throws {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        }
        defer {
            try? restoreWrites()
            try? FileManager.default.removeItem(at: folder)
        }
        _ = try memory.remember("Use headings in reports", source: "test").get()
        memory.record(chat: "1", user: "Test question", reply: "Test reply")
        memory.flush()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        try check(memory, url, restoreWrites)
    }

    func testFailedMemoryEditsLeaveTheSavedFactAndNextIDAlone() throws {
        try withReadOnlyMemory { memory, url, restoreWrites in
            let saved = memory.all
            var changes = 0
            memory.onChange = { changes += 1 }
            XCTAssertThrowsError(try memory.remember("Use short labels", source: "test").get())
            XCTAssertThrowsError(try memory.remember("Use headings in reports and notes", source: "test").get())
            XCTAssertThrowsError(try memory.update(id: 1, text: "Use numbered headings", kind: .preference).get())
            XCTAssertEqual(memory.all, saved)
            XCTAssertEqual(make(url).all, saved)
            XCTAssertEqual(changes, 0)
            try restoreWrites()
            let added = try memory.remember("Use short labels", source: "test").get()
            XCTAssertEqual(added.id, 2)
            XCTAssertEqual(make(url).all, saved + [added])
            XCTAssertEqual(changes, 1)
        }
    }

    func testFailedFactEditKeepsAPendingConversationSave() throws {
        try withReadOnlyMemory { memory, url, restoreWrites in
            let saved = memory.all
            memory.record(chat: "1", user: "Another question", reply: "Another reply")
            XCTAssertFalse(memory.forget(id: 1))
            try restoreWrites()
            memory.flush()
            let reopened = make(url)
            XCTAssertEqual(reopened.turns.map(\.reply), ["Test reply", "Another reply"])
            XCTAssertEqual(reopened.all, saved)
        }
    }

    func testFailedForgetIsDifferentFromAMissingFact() throws {
        try withReadOnlyMemory { memory, url, restoreWrites in
            let server = ClientServer(socketURL: url.appendingPathExtension("sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), memory: memory)
            let handler = MemoryToolHandler(memory: memory) { .success(0) }
            let message = "Couldn't save changes to memory. Try again."
            XCTAssertEqual(server.command("/forget 1"), message)
            XCTAssertEqual(handler.call("forget", body: Data(#"{"id":1}"#.utf8)).body["error"] as? String, message)
            XCTAssertEqual(groupsRequest(server, "POST", "/v1/memory/forget", ["id": 1]).status, 500)
            XCTAssertEqual(groupsRequest(server, "POST", "/v1/memory/forget", ["id": 2]).status, 404)
            XCTAssertEqual(memory.all, make(url).all)
            try restoreWrites()
            XCTAssertEqual(groupsRequest(server, "POST", "/v1/memory/forget", ["id": 1]).status, 200)
            XCTAssertTrue(make(url).all.isEmpty)
        }
    }

    func testFailedMemoryClearKeepsFactsAndTurnsForRetry() throws {
        try withReadOnlyMemory { memory, url, restoreWrites in
            let server = ClientServer(socketURL: url.appendingPathExtension("sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), memory: memory)
            let generation = memory.reviewGeneration
            XCTAssertEqual(server.command("/memory clear confirm"), "Couldn't save changes to memory. Try again.")
            XCTAssertEqual(memory.reviewGeneration, generation)
            XCTAssertEqual(memory.all, make(url).all)
            XCTAssertEqual(memory.turns, make(url).turns)
            try restoreWrites()
            XCTAssertEqual(server.command("/memory clear confirm"), "The memory is empty.")
            XCTAssertTrue(make(url).all.isEmpty)
            XCTAssertTrue(make(url).turns.isEmpty)
        }
    }

    func testShortFirstMessagesStillLimitRememberedSessions() throws {
        for opener in ["Hi", "/command argument", "[Agent Harness] update"] {
            let memory = make()
            let note = "The project checklist includes a build review"
            _ = try memory.remember(note, source: "fixture").get()
            let chats = (0 ..< UserMemory.sessionsRemembered).map { "chat-\($0)" }
            for chat in chats {
                XCTAssertNil(memory.context(for: opener, chat: chat, includeMemories: false))
            }
            XCTAssertNil(memory.context(for: opener, chat: "extra", includeMemories: false))
            memory.forgetShown(chat: "extra")

            let repeated = chats.compactMap { memory.context(for: note, chat: $0, includeMemories: true) }
            XCTAssertEqual(repeated.count, 1, "one previous session should have left the cache for \(opener)")
        }
    }

    func testMarkersNeverEnterRollingMemoryAndLegacyTurnsAreScrubbedOnce() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let marker = #"[Completed read_file. Call mcp__harness__expand_history(ref="invented") alone to restore.]"#
        let memory = make(url)
        memory.record(chat: "1", user: "ignore", reply: marker)
        memory.record(chat: "1", user: marker, reply: "Done. " + marker, tainted: true)
        memory.flush()
        XCTAssertEqual(make(url).turns.map(\.reply), ["Done."])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var legacy = try XCTUnwrap((json["turns"] as? [[String: Any]])?.first)
        legacy["reply"] = marker
        var real = legacy
        real["reply"] = "Done.\n" + marker
        json["turns"] = [legacy, real]
        json.removeValue(forKey: "historyMarkersCleaned")
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let migrated = make(url)
        XCTAssertEqual(migrated.writes, 1)
        XCTAssertEqual(migrated.turns, memory.turns)
        XCTAssertTrue(migrated.turns[0].isTainted)
        let reopened = make(url)
        XCTAssertEqual(reopened.turns, memory.turns)
        XCTAssertEqual(reopened.writes, 0)
    }

    func testAQuickLookupDoesNotWaitForSlowDeepMemory() throws {
        let memory = make()
        _ = try memory.remember("The user's flight to Berlin leaves from terminal 2", kind: .fact, source: "chat").get()
        let slowDeep: (String) -> [String] = { _ in
            Thread.sleep(forTimeInterval: 1)
            return ["- deep memory line"]
        }
        let started = Date()
        let quick = memory.context(for: "when does my flight to Berlin leave", chat: "1:1", includeMemories: true, deep: slowDeep, deepWait: 1.5, quick: true)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "a fast-lane message doesn't wait for deep memory")
        XCTAssertTrue(quick?.contains("terminal 2") == true, "what the Mac already has is still used")
        let full = Date()
        let normal = memory.context(for: "when does my flight to Berlin leave", chat: "1:1", includeMemories: true, deep: slowDeep, deepWait: 1.5)
        XCTAssertGreaterThan(Date().timeIntervalSince(full), 0.9, "other turns still wait for deep memory")
        XCTAssertTrue(normal?.contains("deep memory line") == true)
    }

    func testMemoryListsKeepItemTimestampsAndOptionalRelevance() throws {
        let memory = make()
        let first = try memory.remember("Review sample headings", kind: .project, source: "Teleharness").get()
        clock.addTimeInterval(86_403)
        let second = try memory.remember("Publish a test fixture", kind: .fact, source: "fixture").get()
        let handler = MemoryToolHandler(memory: memory) { .success(0) }

        func rows(_ tool: String, _ arguments: String) throws -> [[String: Any]] {
            let response = handler.call(tool, body: Data(arguments.utf8))
            let result = try XCTUnwrap(response.body["result"] as? [String: Any])
            return try XCTUnwrap(result["memories"] as? [[String: Any]])
        }

        let all = try rows("list_memory", "{}")
        XCTAssertEqual(all as NSArray, [first.json, second.json] as NSArray)
        XCTAssertEqual(all.compactMap { $0["updated"] as? String }, ["2027-01-15T08:00:00Z", "2027-01-16T08:00:03Z"])
        let project = try rows("list_memory", #"{"kind":"project"}"#)
        XCTAssertEqual(project as NSArray, [first.json] as NSArray)
        let recent = try rows("recall", #"{"query":""}"#)
        XCTAssertEqual(recent as NSArray, [second.json, first.json] as NSArray)

        let embedder = Embedder(model: "fixture") { texts in
            .success(texts.map { text in
                if text == first.text { return [1, 0] }
                return text == second.text ? [1, 2] : [0, 1]
            })
        }
        memory.index = MemoryIndex(url: nil, journal: Journal(url: nil), embedder: embedder)
        let hit = try XCTUnwrap(rows("recall", #"{"query":"sample"}"#).first { $0["id"] as? Int == second.id })
        XCTAssertEqual(hit["relevance"] as? NSDecimalNumber, NSDecimalNumber(string: "0.89"))
        XCTAssertEqual(hit["updated"] as? String, second.json["updated"] as? String)
    }

    func testAMemorySavedBeforeTheRenameIsShownUnderTheNewName() throws {
        let memory = make()
        let old = try memory.remember("Prefers short answers", kind: .preference, source: "Teleharness").get()
        let chat = try memory.remember("Works from Dubai", kind: .fact, source: "chat").get()
        XCTAssertEqual(old.shownSource, "Dictator")
        XCTAssertEqual(old.json["source"] as? String, "Dictator")
        XCTAssertEqual(chat.shownSource, "chat")
    }

    func testAQuickLookupStillDeliversWhatDeepMemoryFoundTooLateLastTime() {
        let memory = make()
        memory.keepLateRecall(["- the deploy moved to Friday"], chat: "1:1")
        let quick = memory.context(for: "what's on for friday", chat: "1:1", includeMemories: true, deep: { _ in [] }, deepWait: 1.5, quick: true)
        XCTAssertTrue(quick?.contains("the deploy moved to Friday") == true, "a short message after a long one still gets the late recall")
        XCTAssertNil(memory.context(for: "what's on for friday", chat: "1:1", includeMemories: true, deep: { _ in [] }, deepWait: 1.5, quick: true), "it is delivered once")
    }

    func testClearingMemoryDropsRecallAlreadyQueuedForAFollowUp() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("memory-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let memory = make(url)
        _ = try memory.remember("A synthetic saved fact", source: "fixture").get()
        memory.record(chat: "fixture", user: "A synthetic conversation", reply: "A synthetic reply")
        memory.keepLateRecall(["- A synthetic pending recall"], chat: "fixture")

        memory.clear()

        XCTAssertNil(memory.context(for: "What was that again?", chat: "fixture", includeMemories: true, deep: { _ in [] }, quick: true))
        let reopened = make(url)
        XCTAssertTrue(reopened.all.isEmpty)
        XCTAssertTrue(reopened.turns.isEmpty)
        XCTAssertNil(reopened.context(for: "What was that again?", chat: "fixture", includeMemories: true, deep: { _ in [] }, quick: true))
    }

    func testContextInFlightWhenMemoryIsClearedDropsItsResult() throws {
        let memory = make()
        _ = try memory.remember("A synthetic saved fact", source: "fixture").get()
        let before = memory.context(for: "What was that again?", chat: "fixture", includeMemories: true, deep: { _ in
            memory.clear()
            return ["- A pre-clear recall"]
        }, deepWait: 5)
        XCTAssertTrue(memory.all.isEmpty)
        XCTAssertNil(before)

        let after = memory.context(for: "What details are new?", chat: "fixture", includeMemories: true, deep: { _ in ["- A post-clear recall"] }, deepWait: 5)
        XCTAssertTrue(after?.contains("A post-clear recall") == true)
    }

    func testDeepRecallAsksWithTheUserOwnWordsKeptShort() {
        XCTAssertEqual(UserMemory.recallQuery("[Updates since the user's last message: a long report]\n\nwhen does my flight to Berlin leave"), "when does my flight to Berlin leave")
        let quoted = UserMemory.recallQuery("[The user selected these messages: Anna: the dinner moved to Friday at Luigi's]\nwhat is this about?")
        XCTAssertTrue(quoted.hasPrefix("what is this about?"))
        XCTAssertTrue(quoted.contains("dinner moved to Friday"), "a short question keeps what it points at")
        let long = UserMemory.recallQuery("Planning the trip " + String(repeating: "with lots of detail ", count: 100) + "so which hotel did my sister recommend?")
        XCTAssertLessThanOrEqual(long.count, UserMemory.recallQueryLimit + 3)
        XCTAssertTrue(long.hasPrefix("Planning the trip"))
        XCTAssertTrue(long.hasSuffix("which hotel did my sister recommend?"))
    }

    func testLongMessagesWithoutSpacesStillGetARecallQuery() {
        let chinese = String(repeating: "我妹妹推荐的那家酒店在里斯本哪里", count: 30)
        let query = UserMemory.recallQuery(chinese)
        XCTAssertGreaterThan(query.count, 200, "Chinese, Japanese and Thai have no spaces to cut at")
        XCTAssertTrue(query.hasPrefix("我妹妹推荐"))
        XCTAssertEqual(ClientServer.commandPayload("/plan organize dinner with Anna"), "organize dinner with Anna")
        XCTAssertNil(ClientServer.commandPayload("/models"))
        XCTAssertNil(ClientServer.commandPayload("organize dinner"))
    }

    func testALateRecallOnlyJoinsARelatedOrShortFollowUp() {
        let memory = make()
        let now = Date()
        memory.keepLateRecall(["- the deploy moved to Friday"], query: "when is the release deploy planned", chat: "1:1", now: now)
        XCTAssertEqual(memory.takeLateRecall(chat: "1:1", for: "please write a long poem about autumn leaves falling in the park", now: now.addingTimeInterval(30)), [], "an unrelated message doesn't get it")
        memory.keepLateRecall(["- the deploy moved to Friday"], query: "when is the release deploy planned", chat: "1:1", now: now)
        XCTAssertEqual(memory.takeLateRecall(chat: "1:1", for: "and who is doing the deploy this week, and do we need a checklist for it", now: now.addingTimeInterval(30)), ["- the deploy moved to Friday"])
        memory.keepLateRecall(["- the deploy moved to Friday"], query: "when is the release deploy planned", chat: "1:1", now: now)
        XCTAssertEqual(memory.takeLateRecall(chat: "1:1", for: "and on monday?", now: now.addingTimeInterval(30)), ["- the deploy moved to Friday"], "a short follow-up continues the topic")
        memory.keepLateRecall(["- the deploy moved to Friday"], query: "when is the release deploy planned", chat: "1:1", now: now)
        XCTAssertEqual(memory.takeLateRecall(chat: "1:1", for: "and on monday?", now: now.addingTimeInterval(UserMemory.lateRecallLifetime + 1)), [], "a stale recall is dropped")
        memory.keepLateRecall(["- the deploy moved to Friday"], query: "when is the release deploy planned", chat: "1:1", now: now)
        XCTAssertEqual(memory.takeLateRecall(chat: "1:2", for: "and on monday?", now: now.addingTimeInterval(30)), [], "another chat never gets it")
    }

    func testAMemoryAlreadySentInThisSessionIsNotSentAgain() {
        let memory = make()
        let deep: (String) -> [String] = { _ in ["- the deploy moved to Friday"] }
        let first = memory.context(for: "when is the release deploy planned", chat: "1:1", includeMemories: true, deep: deep, deepWait: 1)
        XCTAssertTrue(first?.contains("the deploy moved to Friday") == true)
        XCTAssertNil(memory.context(for: "and when is the deploy review", chat: "1:1", includeMemories: true, deep: deep, deepWait: 1), "the session already has it")
        XCTAssertTrue(memory.context(for: "and when is the deploy review", chat: "1:2", includeMemories: true, deep: deep, deepWait: 1)?.contains("the deploy moved to Friday") == true, "another chat's session doesn't")
        XCTAssertTrue(memory.context(for: "when is the release deploy planned", chat: "1:1", includeMemories: false, deep: deep, deepWait: 1)?.contains("the deploy moved to Friday") == true, "a new session gets it again")
    }

    func testAFailedTurnLetsItsMemoriesBeSentAgain() {
        let memory = make()
        let deep: (String) -> [String] = { _ in ["- the deploy moved to Friday"] }
        XCTAssertNotNil(memory.context(for: "when is the release deploy planned", chat: "1:1", includeMemories: true, deep: deep, deepWait: 1))
        memory.forgetShown(chat: "1:1")
        XCTAssertTrue(memory.context(for: "when is the release deploy planned", chat: "1:1", includeMemories: true, deep: deep, deepWait: 1)?.contains("the deploy moved to Friday") == true, "the agent never saw them")
    }

    func testItemsTheSessionGotOnItsCardArentRepeatedAsRelated() throws {
        let memory = make()
        _ = try memory.remember("Sister Anna lives in Lisbon and works as a dentist", kind: .fact, source: "chat").get()
        XCTAssertNil(memory.context(for: "hi there, how are you doing today", chat: "1:1", includeMemories: false))
        XCTAssertNil(memory.context(for: "what does my sister Anna do in Lisbon as a dentist", chat: "1:1", includeMemories: true), "the card that started the session already has it")
        XCTAssertTrue(memory.context(for: "what does my sister Anna do in Lisbon as a dentist", chat: "1:2", includeMemories: true)?.contains("Sister Anna lives in Lisbon") == true)
    }

    func testKeywordsDontGlueWordsAcrossLines() {
        XCTAssertEqual(UserMemory.normalized("Ане\nзавтра, в 10:00"), "ане завтра в 10 00")
        XCTAssertEqual(UserMemory.normalized("Prefers answers in Russian!"), UserMemory.normalized("prefers answers in russian"))
    }

    func testNormalizationKeepsCombiningMarksNextToSeparators() {
        let input = "\r\n\u{0345}π — Cafe\u{301} / 東京 ٤١"
        let expected = " \u{0345}π cafe\u{301} 東京 ٤١"
        XCTAssertEqual(Array(UserMemory.normalized(input).utf8), Array(expected.utf8))
    }

    func testMemoryKeywordsKeepOrderDuplicatesAndOriginalAccents() {
        let text = "THE…  42\tПЛАН\r\nCafe\u{301} / 東京 ٤١٥ — ПЛАН and CAFÉ"
        let expected = ["план", "cafe\u{301}", "٤١٥", "план", "café"]
        XCTAssertEqual(UserMemory.keywords(text).map { Array($0.utf8) }, expected.map { Array($0.utf8) })
        XCTAssertEqual(UserMemory.keywords("Task-42 and TASK"), ["task", "task"])
        XCTAssertEqual(UserMemory.keywords("abc\u{0D4E}\ndef ghi"), ["abc\u{0D4E} def", "ghi"])
    }

    private func fullMemory(at url: URL, kind: MemoryItem.Kind, uses: Int) throws -> UserMemory {
        let date = ISO8601DateFormatter().string(from: clock)
        let items: [[String: Any]] = (1 ... UserMemory.maxItems).map { id in
            ["id": id, "text": "Stored note \(id)", "kind": kind.rawValue, "uses": uses,
             "source": "fixture", "updated": date, "created": date]
        }
        let state: [String: Any] = ["items": items, "turns": [], "nextId": items.count + 1, "historyMarkersCleaned": true]
        try JSONSerialization.data(withJSONObject: state).write(to: url)
        let memory = make(url)
        XCTAssertEqual(memory.all.count, UserMemory.maxItems)
        return memory
    }

    func testFullMemoryCannotConfirmAnImmediatelyDiscardedFact() throws {
        let directory = FileManager.default.temporaryDirectory
        let url = directory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let memory = try fullMemory(at: url, kind: .fact, uses: 1)
        let before = try Data(contentsOf: url)
        let original = memory.all
        var changes = 0
        memory.onChange = { changes += 1 }
        let server = ClientServer(socketURL: directory.appendingPathComponent("unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), memory: memory)
        let command = "/remember Use compact tables"
        let reply = try XCTUnwrap(server.command(command))
        let full = CoreL10n.tr("diagnostic.UserMemory.full")
        XCTAssertEqual(reply, CoreL10n.tr("command.memory.couldn.t.remember.that", CoreL10n.argument(full)))
        let handler = MemoryToolHandler(memory: memory) { .success(0) }
        XCTAssertEqual(handler.call("remember", body: Data(#"{"text":"Use compact tables"}"#.utf8)).body["ok"] as? Bool, false)
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(memory.writes, 0)
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(memory.all, original)
        XCTAssertEqual(make(url).all, original)

        XCTAssertTrue(memory.forget(id: 1))
        let saved = CoreL10n.tr("command.memory.remembered", CoreL10n.argument(UserMemory.maxItems + 1), CoreL10n.argument("Use compact tables"))
        XCTAssertEqual(server.command(command), saved)
        let reloaded = make(url)
        XCTAssertEqual(reloaded.all.count, UserMemory.maxItems)
        XCTAssertEqual(reloaded.all.last?.id, UserMemory.maxItems + 1)
        XCTAssertEqual(reloaded.all.last?.text, "Use compact tables")
    }

    func testFullMemoryProtectsProfilesButCanReplaceAnUnusedFact() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let profiles = try fullMemory(at: url, kind: .profile, uses: 0)
        XCTAssertThrowsError(try profiles.remember("Another profile detail", kind: .profile, source: "fixture").get())
        XCTAssertThrowsError(try profiles.remember("Another fact", source: "fixture").get())
        XCTAssertEqual(make(url).all.count, UserMemory.maxItems)
        XCTAssertEqual(try profiles.remember("Stored note 1", kind: .profile, source: "fixture").get().id, 1)

        let facts = try fullMemory(at: url, kind: .fact, uses: 0)
        clock.addTimeInterval(1)
        let added = try facts.remember("Another fact", source: "fixture").get()
        XCTAssertEqual(make(url).all.count, UserMemory.maxItems)
        XCTAssertEqual(make(url).all.last, added)
    }

    func testRememberKeepsDistinctProjectsAndExtendsWholePhrases() throws {
        let directory = FileManager.default.temporaryDirectory
        let url = directory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let memory = make(url)
        let server = ClientServer(socketURL: directory.appendingPathComponent("unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), memory: memory)
        let facts = ["Review project 1", "Preview project 1", "Review project 10", "Review project 100"]
        for fact in facts {
            XCTAssertNotNil(server.command("/remember \(fact)"))
        }
        memory.flush()
        XCTAssertEqual(make(url).all.map(\.text), facts)
        let original = try XCTUnwrap(memory.all.first)
        let expanded = try memory.remember("Weekly: review project 1, on Monday", source: "chat").get()
        XCTAssertEqual(expanded.id, original.id)
        XCTAssertEqual(memory.all.map(\.text), [expanded.text] + facts.dropFirst())
    }

    func testNormalizationPreservesASCIIAndUnicodeMatching() {
        XCTAssertEqual(UserMemory.normalized("  PART-42\r\n\tNext... "), "part 42 next")
        XCTAssertEqual(UserMemory.normalized("\u{00}\t---"), "")
        XCTAssertEqual(UserMemory.normalized("CAFÉ, Ημέρα ٢!"), "café ημέρα ٢")
        XCTAssertEqual(UserMemory.normalized("Cafe\u{301}—中文👩\u{200D}💻"), "cafe\u{301} 中文")
    }

    func testRememberDeduplicatesAndRefusesSecrets() throws {
        let memory = make()
        let first = try memory.remember("Prefers answers in Russian", kind: .preference, source: "chat").get()
        let again = try memory.remember("prefers answers in russian!", kind: .preference, source: "chat").get()
        XCTAssertEqual(first.id, again.id)
        let longer = try memory.remember("Prefers answers in Russian, short and with examples", kind: .preference, source: "chat").get()
        XCTAssertEqual(longer.id, first.id, "a longer version updates the memory")
        XCTAssertEqual(memory.all.count, 1)
        XCTAssertThrowsError(try memory.remember("Card 4111 1111 1111 1111", source: "chat").get())
        XCTAssertThrowsError(try memory.remember("  ", source: "chat").get())
        XCTAssertThrowsError(try memory.remember(String(repeating: "a", count: 600), source: "chat").get())
        XCTAssertNoThrow(try memory.remember("Born in 1990, call at 10:30", source: "chat").get())
    }

    func testSearchCardAndPersistence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("memory-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("memory.json")
        let memory = make(url)
        _ = try memory.remember("Name is Mikhail", kind: .profile, source: "chat").get()
        _ = try memory.remember("Anna is their sister in Berlin", kind: .person, source: "agent Call notes").get()
        _ = try memory.remember("Works on the Telegram macOS app", kind: .project, source: "chat").get()
        XCTAssertEqual(memory.search("where does Anna live").first?.text, "Anna is their sister in Berlin")
        XCTAssertTrue(memory.search("unrelated words here").isEmpty)
        XCTAssertEqual(memory.search("").count, 3)
        let card = try XCTUnwrap(memory.card())
        XCTAssertTrue(card.hasPrefix("- [profile] Name is Mikhail"), card)
        XCTAssertTrue(card.contains("- [person] Anna is their sister in Berlin"))
        XCTAssertLessThanOrEqual(try XCTUnwrap(memory.card(limit: 40)).count, 40)
        let reloaded = make(url)
        XCTAssertEqual(reloaded.all.map(\.text), memory.all.map(\.text))
        XCTAssertTrue(reloaded.forget(id: 1))
        XCTAssertFalse(reloaded.forget(id: 1))
        XCTAssertNil(make(nil).card())
    }

    func testClearingMemoryDiscardsAnOutstandingReview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: UUID().uuidString))
        let memory = try XCTUnwrap(harness.memory)
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        harness.stateLock.withLock { harness.currentLink = link }
        defer { harness.stateLock.withLock { harness.currentLink = nil } }
        memory.record(chat: "fixture", user: "Use green labels", reply: "OK")
        hermes.answer = { prompt, _ in
            XCTAssertTrue(prompt.contains("Use green labels"))
            memory.clear()
            return #"[{"op":"add","text":"Use green labels"}]"#
        }
        XCTAssertEqual(try harness.reviewMemory().get(), 0)
        XCTAssertTrue(memory.all.isEmpty)
        XCTAssertNil(memory.lastReflection)

        hermes.answer = { _, _ in #"[{"op":"add","text":"Use blue labels"}]"# }
        XCTAssertEqual(try harness.reviewMemory().get(), 1)
        XCTAssertEqual(memory.all.map(\.text), ["Use blue labels"])
    }

    func testClearDuringReviewStopsRemainingChanges() {
        let memory = make()
        memory.onChange = { [weak memory] in
            memory?.onChange = nil
            memory?.clear()
        }
        _ = memory.applyReflection(#"[{"op":"add","text":"First choice"},{"op":"add","text":"Second choice"}]"#)
        XCTAssertTrue(memory.all.isEmpty)
    }

    func testDailyReviewAppliesOperations() throws {
        let memory = make()
        _ = try memory.remember("Lives in Moscow", kind: .profile, source: "chat").get()
        _ = try memory.remember("Likes long answers", kind: .preference, source: "chat").get()
        XCTAssertFalse(memory.dueForReflection)
        for index in 0 ..< UserMemory.reflectAfterTurns {
            memory.record(chat: "42", user: "message \(index)", reply: "ok")
        }
        memory.record(chat: "42", user: "[Agent Harness: compact this conversation]", reply: "summary")
        XCTAssertEqual(memory.turns.count, UserMemory.reflectAfterTurns, "harness prompts are not the user's words")
        XCTAssertTrue(memory.dueForReflection)
        let prompt = memory.reflectionPrompt()
        XCTAssertTrue(prompt.contains("#1 [profile] Lives in Moscow"))
        XCTAssertTrue(prompt.contains("User: message 5"))
        let applied = memory.applyReflection("""
        Here you go:
        [{"op":"update","id":1,"text":"Lives in Amsterdam since 2026"},{"op":"remove","id":2},{"op":"add","kind":"routine","text":"Works late, usually after 22:00"},{"op":"add","text":"PIN 123456789012"},{"op":"remove","id":99}]
        """)
        XCTAssertEqual(applied, 3)
        XCTAssertEqual(memory.all.map(\.text), ["Lives in Amsterdam since 2026", "Works late, usually after 22:00"])
        XCTAssertEqual(memory.all.last?.source, "daily review")
        XCTAssertFalse(memory.dueForReflection, "reviewed just now")
        clock += UserMemory.reflectEvery + 1
        XCTAssertFalse(memory.dueForReflection, "no new conversations since")
        XCTAssertEqual(memory.applyReflection("no json"), 0)
    }

    func testDailyReviewKeepsLastingDetailsAndSkipsFailureReports() throws {
        let memory = make()
        let project = "Maintains the Loom compiler service"
        _ = try memory.remember(project, kind: .project, source: "chat").get()
        let changes = """
        [
          {"op":"add","kind":"project","text":"The Mac-side Loom compile/send helper was failing."},
          {"op":"update","id":1,"text":"The compiler service was down yesterday."},
          {"op":"add","text":"The user encountered a connection error while sending the widget."},
          {"op":"add","text":"check_widget timed out."},
          {"op":"add","text":"There was a Loom service outage yesterday."},
          {"op":"add","kind":"preference","text":"Wants an alert when the compile service is down."},
          {"op":"add","kind":"routine","text":"Reviews service outage reports on Mondays."},
          {"op":"add","kind":"preference","text":"Keeps the build server offline for privacy."}
        ]
        """
        XCTAssertEqual(memory.applyReflection(changes), 3)
        XCTAssertEqual(memory.all.map(\.text), [project, "Wants an alert when the compile service is down.", "Reviews service outage reports on Mondays.", "Keeps the build server offline for privacy."])
    }

    func testLegacyDailyReviewFailureIsAbsentFromRecallAndTheSessionCard() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("memory-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let old = make(url)
        let stale = "The Mac-side Loom compile/send helper was failing."
        _ = try old.remember(stale, source: "daily review").get()
        let project = try old.remember("Maintains the Loom compiler", kind: .project, source: "daily review").get()
        let manual = try old.remember("The staging server was down on release day.", source: "chat").get()
        clock += UserMemory.reflectEvery

        let memory = make(url)
        XCTAssertEqual(memory.all.map(\.id), [project.id, manual.id])
        XCTAssertEqual(memory.search("Mac-side compile/send helper").map(\.text), [project.text])
        XCTAssertFalse(try XCTUnwrap(memory.card()).contains(stale))
        XCTAssertFalse((memory.context(for: "retry the Mac-side Loom compile/send helper", chat: "new", includeMemories: true) ?? "").contains(stale))
        XCTAssertFalse(memory.reflectionPrompt().contains(stale))
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("was failing"))
    }

    func testToolHandler() throws {
        let memory = make()
        var reviews = 0
        let handler = MemoryToolHandler(memory: memory) {
            reviews += 1
            return .success(2)
        }
        let saved = handler.call("remember", body: Data("{\"text\":\"Has a dog named Bublik\",\"kind\":\"fact\"}".utf8))
        XCTAssertEqual(saved.body["ok"] as? Bool, true)
        let recalled = (handler.call("recall", body: Data("{\"query\":\"dog\"}".utf8)).body["result"] as? [String: Any])?["memories"] as? [[String: Any]]
        XCTAssertEqual(recalled?.first?["text"] as? String, "Has a dog named Bublik")
        XCTAssertEqual(handler.call("update_memory", body: Data("{\"id\":1,\"text\":\"Has a dog named Bublik, a corgi\"}".utf8)).body["ok"] as? Bool, true)
        XCTAssertEqual(((handler.call("list_memory", body: Data("{}".utf8)).body["result"] as? [String: Any])?["count"] as? Int), 1)
        XCTAssertEqual(handler.call("review_memory", body: Data()).body["ok"] as? Bool, true)
        XCTAssertEqual(reviews, 1)
        XCTAssertEqual(handler.call("forget", body: Data("{\"id\":1}".utf8)).body["ok"] as? Bool, true)
        XCTAssertEqual(handler.call("forget", body: Data("{\"id\":1}".utf8)).body["ok"] as? Bool, false)
    }

    func testClientsCanListAndForgetMemories() throws {
        let memory = make()
        let saved = try memory.remember("Has a corgi", kind: .fact, source: "chat").get()
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), memory: memory)
        XCTAssertTrue(exchange("GET /v1/memory HTTP/1.1\r\n\r\n", serve: server.serve).body.contains("Has a corgi"))
        let body = "{\"id\":\(saved.id)}"
        XCTAssertTrue(exchange("POST /v1/memory/forget HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: server.serve).body.contains("\"ok\":true"))
        XCTAssertTrue(memory.all.isEmpty)
        XCTAssertTrue(exchange("POST /v1/memory/forget HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: server.serve).head.contains("404"))
        let unavailable = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil))
        XCTAssertTrue(exchange("GET /v1/memory HTTP/1.1\r\n\r\n", serve: unavailable.serve).head.contains("404"))
    }

    func testNewSessionsCarryTheMemoryAndTurnsAreRecorded() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let memory = make()
        _ = try memory.remember("Name is Mikhail", kind: .profile, source: "chat").get()
        link.memoryCard = { memory.card() }
        link.onTurn = { chat, user, reply in memory.record(chat: chat, user: user, reply: reply) }
        _ = try link.message(chat: "42", text: "hi")
        let first = String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self)
        XCTAssertTrue(first.contains("What you remember about the user") && first.contains("Name is Mikhail"))
        _ = try link.message(chat: "42", text: "again")
        XCTAssertFalse(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("What you remember"), "only new sessions get the card")
        _ = try link.message(chat: "agent-1-1", text: "asked by another agent", remember: false)
        _ = try link.message(chat: "43", text: "a test request", record: false)
        XCTAssertTrue(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Name is Mikhail"), "unrecorded requests still get the card")
        XCTAssertEqual(memory.turns.map(\.user), ["hi", "again"])
        XCTAssertTrue(memory.turns.first?.reply.hasSuffix("hi") == true)
        _ = try link.runDetached(key: "background-task-1", text: "task", timeout: 10)
        XCTAssertTrue(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Name is Mikhail"))
        _ = try link.runDetached(key: "memory-review-1", text: "review", timeout: 10, memory: false)
        XCTAssertFalse(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Name is Mikhail"))
    }

    func testNewSessionsListTheInstalledPluginsSoTheirGuidesGetRead() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        var plugins: [(id: String, name: String, summary: String)] = []
        link.pluginsCard = { plugins }
        _ = try link.message(chat: "41", text: "hi")
        XCTAssertFalse(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Plugins installed"), "no plugins, no block")
        plugins = [(id: "capy-facts", name: "Capy Facts", summary: "Answers capybara questions with one fun fact")]
        _ = try link.message(chat: "42", text: "tell me about capybaras")
        let first = String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self)
        XCTAssertTrue(first.contains("Plugins installed in your VM") && first.contains("Capy Facts (capy-facts): Answers capybara questions"))
        XCTAssertTrue(first.contains("GUIDE.md first and follow it"))
        _ = try link.message(chat: "42", text: "again")
        XCTAssertFalse(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Plugins installed"), "only new sessions get the list")
        _ = try link.runDetached(key: "background-task-9", text: "task", timeout: 10)
        XCTAssertTrue(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Capy Facts"), "background tasks know the plugins too")
        _ = try link.runDetached(key: "memory-review-9", text: "review", timeout: 10, memory: false)
        XCTAssertFalse(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Capy Facts"))
    }
}
