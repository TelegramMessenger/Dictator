import Security
import XCTest
import SwiftSignalKit
@testable import LocalAgent

final class LocalAgentLiveHooksTests: LocalAgentTestCase {
    private var client: LocalAgentClient!

    fileprivate static func requirement(home: String?, cdHash: String?) throws -> String {
        let identifier = "identifier \"org.telegram.agent-harness\""
        guard let cdHash else {
            return identifier + " and anchor apple generic and certificate leaf[subject.OU] = \"6N38VWS5BX\""
        }
        // LocalAgentClient only honors AGENT_HARNESS_HOME in debug builds.
        guard let home, home.hasPrefix("/"),
              cdHash.utf8.count == 40, cdHash.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw LocalAgentError.transport("LOCAL_AGENT_LIVE_HOOKS_CDHASH requires an absolute AGENT_HARNESS_HOME and a 40-digit hexadecimal CDHash")
        }
        return identifier + " and cdhash H\"\(cdHash)\""
    }

    private let account: Int64 = 42
    private let chat: Int64 = 1
    private var hookId: Int?

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOCAL_AGENT_LIVE_HOOKS"] == "1", "set LOCAL_AGENT_LIVE_HOOKS=1 with Dictator running")
        let requirement = try Self.requirement(home: LocalAgentClient.harnessHomeOverride, cdHash: ProcessInfo.processInfo.environment["LOCAL_AGENT_LIVE_HOOKS_CDHASH"])
        client = LocalAgentClient(requirement: requirement)
        client.account = account
        try XCTSkipUnless(client.isAvailable, "Dictator is not running")
    }

    override func tearDown() {
        if let hookId {
            _ = client.command("/hooks remove \(hookId)")
        }
    }

    func testGrammarHookRewritesWhatTelegramSendsInItsChatOnly() throws {
        let id = try createHook("Live grammar test")
        hookId = id

        let listed = try client.appHooks().get()
        let hook = try XCTUnwrap(listed.hooks.first { $0.id == id })
        XCTAssertEqual(hook.event, .beforeSend)
        XCTAssertTrue(hook.applies(to: chat))
        XCTAssertFalse(hook.applies(to: chat + 1))
        XCTAssertGreaterThan(listed.version, 0)

        let started = Date()
        let fixed = try client.runAppHooks(event: .beforeSend, chat: chat, text: "i has a apple and we goes home tomorow").get()
        let seconds = Date().timeIntervalSince(started)
        print("LIVE before_send \(String(format: "%.2f", seconds)) s: \(fixed.text)")
        XCTAssertTrue(fixed.changed)
        XCTAssertEqual(fixed.hooks, [id])
        XCTAssertTrue(fixed.text.contains("have an apple"), fixed.text)
        XCTAssertTrue(fixed.text.contains("tomorrow"), fixed.text)
        XCTAssertLessThan(seconds, Double(LocalAgentAppHook.timeout))

        let tagged = try client.runAppHooks(event: .beforeSend, chat: chat, text: "<f0>i</f0> has a <f1>apple</f1>").get()
        XCTAssertTrue(tagged.text.contains("<f0>I</f0>") && tagged.text.contains("<f1>apple</f1>"), tagged.text)

        let elsewhere = try client.runAppHooks(event: .beforeSend, chat: chat + 1, text: "i has a apple").get()
        XCTAssertFalse(elsewhere.changed)
        XCTAssertEqual(elsewhere.text, "i has a apple")

        let editing = try client.runAppHooks(event: .beforeEdit, chat: chat, text: "i has a apple").get()
        XCTAssertFalse(editing.changed, "a before_send hook doesn't touch edits")

        XCTAssertNotNil(try client.command("/hooks pause \(id)").get())
        let paused = try client.runAppHooks(event: .beforeSend, chat: chat, text: "i has a apple").get()
        XCTAssertFalse(paused.changed, "a paused hook sends the text as typed")
    }

    private func createHook(_ title: String) throws -> Int {
        let arguments = try JSONSerialization.data(withJSONObject: ["event": "before_send", "instructions": "Fix grammar, spelling and punctuation; change nothing else.", "chats": [String(chat)], "title": title])
        let reply = try XCTUnwrap(try client.command("/tool tasks/create_hook " + String(decoding: arguments, as: UTF8.self), chatKey: "\(account)-\(chat)").get())
        return try XCTUnwrap(reply.range(of: #""id" : ([0-9]+)"#, options: .regularExpression).flatMap { Int(reply[$0].split(separator: " ").last ?? "") }, reply)
    }

    private func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }

    func testTheAssistantServicePicksUpANewHookAndRunsItTheWayTheSendGateDoes() throws {
        let suite = "LocalAgentLiveHooksTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = try XCTUnwrap(self.client)
        // The send gate reads the foreground account during each poll.
        // Register it without consuming actions meant for a running Telegram.
        let actions = LocalAgentActionService()
        actions.client = LocalAgentClient(socketPath: (NSTemporaryDirectory() as NSString).appendingPathComponent(suite))
        actions.start(environment: FakeEnvironment(), account: String(account))
        defer { actions.stop() }
        let service = AIAssistantService(defaults: defaults, passcodeGate: LocalAgentPasscodeGate(locked: false), actions: actions, makeClient: { client })
        service.start()
        defer { service.stop() }
        XCTAssertTrue(waitUntil(6) { service.currentConnection.status?.ready == true }, "the service sees a ready Dictator")
        XCTAssertTrue(service.appHooks(.beforeSend, chat: chat).isEmpty)

        let id = try createHook("Live service test")
        hookId = id
        XCTAssertTrue(waitUntil(6) { service.appHooks(.beforeSend, chat: self.chat).map(\.id) == [id] }, "a new hook reaches the app within a status poll")
        XCTAssertTrue(service.hasAppHooks)
        XCTAssertTrue(service.appHooks(.beforeSend, chat: chat + 1).isEmpty, "the gate skips chats the hook doesn't cover")
        XCTAssertTrue(service.appHooks(.beforeEdit, chat: chat).isEmpty)

        let done = DispatchSemaphore(value: 0)
        var outcome: Result<LocalAgentAppHookResult, LocalAgentError>?
        let disposable = service.runAppHooks(.beforeSend, chat: chat, text: "she dont know where is the station").start(next: { outcome = .success($0) }, error: { outcome = .failure($0); done.signal() }, completed: { done.signal() })
        defer { disposable.dispose() }
        XCTAssertEqual(done.wait(timeout: .now() + .seconds(LocalAgentAppHook.timeout)), .success)
        let result = try XCTUnwrap(outcome).get()
        print("LIVE service before_send: \(result.text)")
        XCTAssertTrue(result.changed)
        let reply = result.text.lowercased().replacingOccurrences(of: "’", with: "'")
        XCTAssertTrue(reply.contains("doesn't know") || reply.contains("does not know"), result.text)

        _ = client.command("/hooks remove \(id)")
        hookId = nil
        XCTAssertTrue(waitUntil(6) { service.appHooks(.beforeSend, chat: self.chat).isEmpty }, "a removed hook stops gating sends")
    }
}

final class LocalAgentLiveHookRequirementTests: LocalAgentTestCase {
    private let testHash = String(repeating: "a1", count: 20)

    func testUsesTheTelegramTeamByDefault() throws {
        for home in [nil, "/tmp/test-harness"] {
            let rule = try LocalAgentLiveHooksTests.requirement(home: home, cdHash: nil)
            XCTAssertEqual(rule, "identifier \"org.telegram.agent-harness\" and anchor apple generic and certificate leaf[subject.OU] = \"6N38VWS5BX\"")
        }
    }

    func testPinsOnlyTheSelectedBuildInAnExplicitProfile() throws {
        let rule = try LocalAgentLiveHooksTests.requirement(home: "/tmp/test-harness", cdHash: testHash)
        XCTAssertEqual(rule, "identifier \"org.telegram.agent-harness\" and cdhash H\"\(testHash)\"")
        var requirement: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(rule as CFString, [], &requirement), errSecSuccess)
    }

    func testRejectsAMissingProfileOrMalformedPin() {
        for home in [nil, "", "relative", "~/test"] {
            XCTAssertThrowsError(try LocalAgentLiveHooksTests.requirement(home: home, cdHash: testHash))
        }
        for value in ["", String(testHash.dropLast()), testHash + "0", String(repeating: "g", count: 40), testHash + "\" or true"] {
            XCTAssertThrowsError(try LocalAgentLiveHooksTests.requirement(home: "/tmp/test-harness", cdHash: value))
        }
    }
}
