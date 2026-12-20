import XCTest
@testable import HarnessCore

final class CustomAgentsTests: XCTestCase {
    func testCreateFindUpdateRemoveAndPersist() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let agents = CustomAgents(url: url, journal: Journal(url: nil))
        let translator = try agents.create(name: " Translator\n", instructions: "Translate everything into German.").get()
        XCTAssertEqual(translator.name, "Translator")
        XCTAssertEqual(translator.id, 1)
        XCTAssertThrowsError(try agents.create(name: "translator", instructions: "dup").get())
        XCTAssertThrowsError(try agents.create(name: "Empty", instructions: " ").get())
        let reviewer = try agents.create(name: "Code reviewer", instructions: "Review diffs.").get()

        XCTAssertEqual(agents.find("translator")?.id, translator.id)
        XCTAssertEqual(agents.find("#2")?.id, reviewer.id)
        XCTAssertEqual(agents.find(NSNumber(value: 2))?.id, reviewer.id)
        XCTAssertEqual(agents.find("review")?.id, reviewer.id)
        XCTAssertNil(agents.find("nobody"))

        XCTAssertThrowsError(try agents.update(id: 2, name: "Translator", instructions: nil).get())
        XCTAssertEqual(try agents.update(id: 2, name: nil, instructions: "Review Swift diffs.").get().instructions, "Review Swift diffs.")

        let reloaded = CustomAgents(url: url, journal: Journal(url: nil))
        XCTAssertEqual(reloaded.all.map(\.name), ["Translator", "Code reviewer"])
        XCTAssertTrue(reloaded.remove(id: 1))
        XCTAssertFalse(reloaded.remove(id: 1))
        XCTAssertEqual(CustomAgents(url: url, journal: Journal(url: nil)).all.map(\.id), [2])
    }

    func testFailedAgentSavesLeaveNoPendingEditsForALaterWrite() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let url = root.appendingPathComponent("agents.json")
        let journal = Journal(url: nil)
        let agents = CustomAgents(url: url, journal: journal)
        let original = try agents.create(name: "Planner", instructions: "Plan trips.").get()
        let saved = root.appendingPathComponent("saved.json")
        try files.moveItem(at: url, to: saved)
        try files.createDirectory(at: url, withIntermediateDirectories: false)
        var changes = 0
        agents.onChange = { changes += 1 }

        XCTAssertThrowsError(try agents.create(name: "Editor", instructions: "Edit.").get())
        XCTAssertThrowsError(try agents.update(id: original.id, name: "Other", instructions: "Translate.").get())
        agents.noteConversation("42", for: original.id)
        XCTAssertEqual(agents.all, [original])
        XCTAssertEqual(changes, 0)
        let scratch = try agents.create(name: "Trial", instructions: "Test.", scratchFor: "42").get()
        XCTAssertTrue(agents.remove(id: scratch.id))

        try files.removeItem(at: url)
        try files.moveItem(at: saved, to: url)
        _ = try agents.create(name: "Editor", instructions: "Edit.").get()
        let reloaded = CustomAgents(url: url, journal: journal)
        XCTAssertEqual(reloaded.all.map(\.name), ["Planner", "Editor"])
        XCTAssertEqual(reloaded.all.first?.instructions, original.instructions)
        XCTAssertNil(reloaded.all.first?.conversation)
    }

    func testRenameKeepsTheWorkFolderAcrossRestartsAndNameReuse() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("agents.json")
        let agents = CustomAgents(url: url, journal: Journal(url: nil))
        let original = try agents.create(name: "Quick Helper", instructions: "Summarize").get()
        let renamed = try agents.update(id: original.id, name: "Editor", instructions: nil).get()
        XCTAssertEqual(renamed.workFolder, original.workFolder)
        XCTAssertEqual(renamed.json["folder"] as? String, original.workFolder)
        let scoped = original.workFolder(in: "101-4")
        XCTAssertTrue(renamed.prompt("Check", chat: "101-4").contains(scoped))
        XCTAssertTrue(renamed.groupPrompt("Check", members: [], named: true, chat: "101-4").contains(scoped))

        let reopened = CustomAgents(url: url, journal: Journal(url: nil))
        XCTAssertEqual(reopened.find("Editor")?.workFolder, original.workFolder)
        let replacement = try reopened.create(name: original.name, instructions: "Draft").get()
        XCTAssertNotEqual(replacement.workFolder, original.workFolder)
        let similar = try reopened.create(name: "Quick-Helper", instructions: "Review").get()
        let folders = [original.workFolder, replacement.workFolder, similar.workFolder]
        XCTAssertEqual(Set(folders).count, 3)
        XCTAssertEqual(CustomAgents(url: url, journal: Journal(url: nil)).all.map(\.workFolder), folders)
    }

    func testRoleKeepsTheFirstNonblankLineAndClipsWholeCharacters() {
        XCTAssertEqual(CustomAgent.role("\u{2003}\r\n\t\u{2028}...Plan the agenda. Support the group.\nMore instructions"), "Plan the agenda")
        XCTAssertEqual(CustomAgent.role(" ...Plan the agenda."), "")
        XCTAssertEqual(CustomAgent.role("...\nFurther instructions"), "...")
        XCTAssertEqual(CustomAgent.role("e.\u{301}x. Another sentence."), "e.\u{301}x")
        let grapheme = "e\u{301}"
        XCTAssertEqual(CustomAgent.role(String(repeating: grapheme, count: 90)), String(repeating: grapheme, count: 90))
        XCTAssertEqual(CustomAgent.role(String(repeating: grapheme, count: 91)), String(repeating: grapheme, count: 89) + "…")
    }

    func testAskUsesTheAgentsOwnSessionAndRole() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let agent = try agents.create(name: "Poet", instructions: "Answer in a haiku.").get()
        XCTAssertThrowsError(try agents.ask(agent, message: "hi", from: nil).get())
        var calls: [(String, String)] = []
        agents.run = { key, prompt in
            calls.append((key, prompt))
            return .success("an old silent pond")
        }
        XCTAssertEqual(try agents.ask(agent, message: "Describe autumn", from: "The user's main assistant").get(), "an old silent pond")
        XCTAssertEqual(calls.first?.0, agent.sessionKey)
        XCTAssertTrue(agent.sessionKey.hasPrefix("custom-agent-\(agent.id)-"))
        XCTAssertTrue(calls.first?.1.contains("Answer in a haiku.") == true)
        XCTAssertTrue(calls.first?.1.contains("The user's main assistant asks you") == true)
        XCTAssertTrue(calls.first?.1.hasSuffix("Describe autumn") == true)
        XCTAssertThrowsError(try agents.ask(agent, message: "  ", from: nil).get())
        var chats: [String] = []
        agents.converse = { chat, _, _, _ in
            chats.append(chat)
            return .success("shared")
        }
        XCTAssertEqual(try agents.ask(agent, message: "What did the user tell you?", from: nil).get(), "shared")
        XCTAssertEqual(chats, [agent.chatKey])
        XCTAssertEqual(calls.count, 1)
    }

    func testAutomationRunsAsItsAgent() throws {
        var prompts: [(String, String)] = []
        let automations = Automations(url: nil, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { key, prompt in
            prompts.append((key, prompt))
            return .success("Good morning")
        }, deliver: { _ in true })
        automations.dispatch = { $0() }
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let agent = try agents.create(name: "Butler", instructions: "Be formal.").get()
        automations.agents = agents
        let job = try automations.schedule(title: "Greeting", prompt: "Greet the user", at: nil, inMinutes: 0, everyMinutes: nil, reportTo: "42", agent: agent.id).get()
        XCTAssertEqual(job.json["agent"] as? Int, agent.id)
        automations.tick()
        XCTAssertEqual(prompts.count, 1)
        XCTAssertTrue(prompts[0].0.hasPrefix("\(agent.sessionKey)-automation-"))
        XCTAssertTrue(prompts[0].1.contains("Be formal."))

        agents.remove(id: agent.id)
        _ = try automations.schedule(title: "Again", prompt: "Greet", at: nil, inMinutes: 0, everyMinutes: nil, reportTo: "42", agent: agent.id).get()
        automations.tick()
        XCTAssertEqual(prompts.count, 1, "a removed agent's job fails instead of running as the main agent")
    }
}

final class ChatHistorySeedTests: XCTestCase {
    func testSeedKeepsTheNewestTurnsWithinTheLimit() throws {
        XCTAssertNil(AgentLink.seed([]))
        XCTAssertNil(AgentLink.seed([ChatTurn(role: "user", text: "  ")]))
        let seed = try XCTUnwrap(AgentLink.seed([ChatTurn(role: "user", text: "Weather in London?"), ChatTurn(role: "assistant", text: "[widget: weather] 10°"), ChatTurn(role: "user", text: "And Moscow?")]))
        XCTAssertTrue(seed.contains("User: Weather in London?\nYou: [widget: weather] 10°\nUser: And Moscow?"), seed)
        let long = (0 ..< 40).map { ChatTurn(role: $0 % 2 == 0 ? "user" : "assistant", text: "turn \($0) " + String(repeating: "x", count: 1500)) }
        let trimmed = try XCTUnwrap(AgentLink.seed(long))
        XCTAssertLessThan(trimmed.count, AgentLink.historyLimit + 400)
        XCTAssertTrue(trimmed.contains("turn 39"))
        XCTAssertFalse(trimmed.contains("turn 0 "))
        XCTAssertEqual(ChatTurn.list([["role": "user", "text": "a"], ["role": "bot", "text": "b"], ["text": "c"], ["role": "summary", "text": "s"]]), [ChatTurn(role: "user", text: "a"), ChatTurn(role: "assistant", text: "b"), ChatTurn(role: "summary", text: "s")])
    }

    func testSeedClipsAtCharacterBoundariesAndHashesTheKeptSummary() throws {
        let summary = String(repeating: "e\u{301}", count: AgentLink.summaryLimit)
        let message = String(repeating: "x", count: 1999) + "👩\u{200D}💻"
        for extra in ["", "tail"] {
            let seed = try XCTUnwrap(AgentLink.seed([
                ChatTurn(role: "summary", text: summary + extra),
                ChatTurn(role: "user", text: message + extra)
            ]))
            let suffix = extra.isEmpty ? "" : "…"
            let earlier = "Summary of the earlier conversation:\n\(summary)\(suffix)"
            let ref = InjectionGuard.fingerprint(Data(earlier.utf8)).prefix(20)
            let expected = "[Dictator earlier turns \(earlier.unicodeScalars.count) \(ref)]\n\(earlier)\nUser: \(message)\(suffix)\n]"
            XCTAssertTrue(seed.utf8.suffix(expected.utf8.count).elementsEqual(expected.utf8))
        }
    }

    func testSummaryLeadsTheSeedAndSurvivesTrimming() throws {
        let long = [ChatTurn(role: "summary", text: "Goal: ship the weather bot.")] + (0 ..< 40).map { ChatTurn(role: $0 % 2 == 0 ? "user" : "assistant", text: "turn \($0) " + String(repeating: "x", count: 1500)) }
        let seed = try XCTUnwrap(AgentLink.seed(long))
        XCTAssertTrue(seed.contains("Summary of the earlier conversation:\nGoal: ship the weather bot.\nUser: turn") || seed.contains("Summary of the earlier conversation:\nGoal: ship the weather bot.\nYou: turn"), String(seed.prefix(300)))
        XCTAssertTrue(seed.contains("turn 39"))
        XCTAssertNotNil(AgentLink.seed([ChatTurn(role: "summary", text: "only")]))
    }
}
