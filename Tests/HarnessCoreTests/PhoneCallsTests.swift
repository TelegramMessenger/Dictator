import XCTest
@testable import HarnessCore

final class FakePhoneProvider: PhoneCallProvider {
    let id: String
    let title = "Fake Calls"
    let keyPage = "https://example.com/key"
    let numbersPage = "https://example.com/numbers"
    let priceNote = "free"
    var started: [PhoneCallRequest] = []
    var states: [String: [PhoneCallState]] = [:]
    var stopped: [String] = []
    var validKey = "good"

    init(id: String = "fake") {
        self.id = id
    }

    func validate(key: String) -> Result<String, HarnessFailure> {
        return key == validKey ? .success("ok") : .failure(HarnessFailure("rejected"))
    }

    func start(_ request: PhoneCallRequest, key: String) -> Result<String, HarnessFailure> {
        started.append(request)
        return .success("call-\(started.count)")
    }

    func state(id: String, key: String) -> Result<PhoneCallState, HarnessFailure> {
        if var queue = states[id], !queue.isEmpty {
            let next = queue.removeFirst()
            states[id] = queue.isEmpty ? [next] : queue
            return .success(next)
        }
        return .success(PhoneCallState(id: id, status: "completed", completed: true, minutes: 1.5, transcript: "AI: hello", price: 0.21))
    }

    func stop(id: String, key: String) -> Result<Void, HarnessFailure> {
        stopped.append(id)
        return .success(())
    }
}

final class PhoneCallsTests: XCTestCase {
    private func make(_ provider: FakePhoneProvider = FakePhoneProvider(), key: String? = "good", url: URL? = nil) -> (PhoneCalls, FakePhoneProvider) {
        var stored = key
        let calls = PhoneCalls(provider: provider, readKey: { stored }, writeKey: { stored = $0 }, url: url, journal: nil)
        return (calls, provider)
    }

    private func place(_ calls: PhoneCalls, to: String = "+14155550123", confirm: @escaping (MacConfirmation) -> Bool = { _ in true }) -> Result<PhoneCallRecord, HarnessFailure> {
        return calls.place(to: to, goal: "Book a table for two at 8 pm", caller: "Anna", firstSentence: nil, language: nil, voice: nil, maxMinutes: nil, confirm: confirm)
    }

    func testNumbersAreNormalizedToE164() {
        XCTAssertEqual(try PhoneNumbers.normalize("+1 (415) 555-0123").get(), "+14155550123")
        XCTAssertEqual(try PhoneNumbers.normalize("0044 20 7946 0958").get(), "+442079460958")
        XCTAssertEqual(try PhoneNumbers.normalize(" +7 912 345-67-89 ").get(), "+79123456789")
        XCTAssertEqual(PhoneNumbers.normalize("4155550123"), .failure(.notInternational), "a national number needs its country code")
        XCTAssertEqual(PhoneNumbers.normalize("call me"), .failure(.invalid))
        XCTAssertEqual(PhoneNumbers.normalize("+0123456789"), .failure(.invalid))
        XCTAssertEqual(PhoneNumbers.normalize("+1234567890123456"), .failure(.invalid))
    }

    func testEmergencyShortServiceAndPremiumNumbersAreRefused() {
        for number in ["911", "112", "999", "000", "110", "119", "101", "+112", " 1 1 2 ", "15", "18"] {
            XCTAssertEqual(PhoneNumbers.normalize(number), .failure(.emergency), number)
        }
        for number in ["+1 911", "+44 999", "+49 112", "+7 112", "+33 15", "+1 5550"] {
            XCTAssertEqual(PhoneNumbers.normalize(number), .failure(.tooShort), number)
        }
        XCTAssertEqual(PhoneNumbers.normalize("+1 911 555 1234"), .failure(.serviceNumber))
        XCTAssertEqual(PhoneNumbers.normalize("+1 411 555 1234"), .failure(.serviceNumber))
        for number in ["+1 900 555 1234", "+44 909 879 0000", "+49 900 1234567", "+881 2345 6789", "+61 1900 123 456"] {
            XCTAssertEqual(PhoneNumbers.normalize(number), .failure(.premium), number)
        }
        XCTAssertEqual(PhoneNumbers.masked("+14155550123"), "+1415…0123")
    }

    func testEveryCallNeedsTheUsersYes() {
        let (calls, provider) = make()
        var asked: MacConfirmation?
        guard case let .failure(error) = place(calls, confirm: { asked = $0; return false }) else {
            return XCTFail("a refused call must not be placed")
        }
        XCTAssertTrue(provider.started.isEmpty, "nothing is dialled without the user's yes")
        XCTAssertTrue(error.message.contains("didn't allow"))
        XCTAssertEqual(asked?.script, "phone-call")
        XCTAssertTrue(asked?.text.contains("+14155550123") ?? false)
        XCTAssertTrue(asked?.text.contains("Book a table") ?? false)
        XCTAssertTrue(asked?.text.contains("AI assistant calling on behalf of Anna") ?? false, "the user sees the opening line")
        XCTAssertNoThrow(try place(calls).get())
        XCTAssertEqual(provider.started.count, 1)
    }

    func testTheVoiceAlwaysSaysItIsAnAI() {
        XCTAssertEqual(PhoneCalls.firstSentence(custom: nil, caller: "Anna"), "Hi, this is an AI assistant calling on behalf of Anna.")
        XCTAssertEqual(PhoneCalls.firstSentence(custom: "Hello, I'd like to book a table.", caller: "Anna"), "Hi, this is an AI assistant calling on behalf of Anna. Hello, I'd like to book a table.")
        XCTAssertEqual(PhoneCalls.firstSentence(custom: "Hi, I'm Anna's AI assistant.", caller: "Anna"), "Hi, I'm Anna's AI assistant.")
        XCTAssertFalse(PhoneCalls.mentionsAI("I said hi to Aida"), "a word containing ai isn't a disclosure")
        let task = PhoneCalls.task(goal: "Ask about opening hours", caller: "Anna")
        XCTAssertTrue(task.contains("AI assistant calling on behalf of Anna"))
        XCTAssertTrue(task.contains("Ask about opening hours"))
        XCTAssertTrue(task.contains("claim to be human"))
        let (calls, provider) = make()
        _ = calls.place(to: "+14155550123", goal: "Ask about opening hours", caller: nil, firstSentence: "Good morning!", language: "en", voice: nil, maxMinutes: 99, confirm: { _ in true })
        XCTAssertEqual(provider.started.first?.firstSentence, "Hi, this is an AI assistant calling on behalf of the person I assist. Good morning!")
        XCTAssertEqual(provider.started.first?.maxMinutes, PhoneCalls.maximumMinutes, "the duration is capped")
    }

    func testRefusedNumbersNeverReachTheConfirmationOrTheProvider() {
        let (calls, provider) = make()
        var asked = 0
        guard case .failure = place(calls, to: "911", confirm: { _ in asked += 1; return true }) else {
            return XCTFail("emergency numbers are refused")
        }
        XCTAssertEqual(asked, 0)
        XCTAssertTrue(provider.started.isEmpty)
    }

    func testAtMostTwoCallsRunAtOnce() {
        let provider = FakePhoneProvider()
        provider.states["call-1"] = [PhoneCallState(id: "call-1", status: "in-progress", completed: false)]
        let (calls, _) = make(provider)
        XCTAssertNoThrow(try place(calls).get())
        XCTAssertNoThrow(try place(calls).get())
        var asked = 0
        guard case let .failure(error) = place(calls, confirm: { _ in asked += 1; return true }) else {
            return XCTFail("a third call at once is refused")
        }
        XCTAssertTrue(error.message.contains("in progress"))
        XCTAssertEqual(asked, 0, "the user isn't asked about a call that can't run")
        _ = calls.state(id: "call-2")
        XCTAssertNoThrow(try place(calls).get(), "a call that ended frees its slot")
        _ = calls.state(id: "call-1")
        guard case .failure = place(calls) else {
            return XCTFail("call-1 is still in progress")
        }
    }

    func testACallWaitingForTheUsersOKHoldsItsSlot() {
        for limit in ["concurrent", "daily"] {
            let provider = FakePhoneProvider()
            provider.states["call-1"] = [PhoneCallState(id: "call-1", status: "in-progress", completed: false)]
            let (calls, _) = make(provider)
            calls.setOptions(dailyLimit: limit == "daily" ? 1 : 10, concurrentLimit: 1)
            let asking = DispatchSemaphore(value: 0)
            let answer = DispatchSemaphore(value: 0)
            let first = DispatchSemaphore(value: 0)
            var firstResult: Result<PhoneCallRecord, HarnessFailure>?
            Thread {
                firstResult = self.place(calls, confirm: { _ in
                    asking.signal()
                    answer.wait()
                    return true
                })
                first.signal()
            }.start()
            XCTAssertEqual(asking.wait(timeout: .now() + 5), .success)
            guard case .failure = place(calls, to: "+14155550124") else {
                answer.signal()
                first.wait()
                return XCTFail("\(limit): a second call is refused while the first waits for the user's OK")
            }
            answer.signal()
            XCTAssertEqual(first.wait(timeout: .now() + 5), .success)
            XCTAssertNoThrow(try firstResult?.get(), limit)
            XCTAssertEqual(provider.started.count, 1, limit)
        }
    }

    func testARefusedCallGivesItsSlotBack() {
        let (calls, provider) = make()
        calls.setOptions(dailyLimit: 1, concurrentLimit: 1)
        guard case .failure = place(calls, confirm: { _ in false }) else {
            return XCTFail("the user said no")
        }
        XCTAssertNoThrow(try place(calls).get(), "a call the user refused takes no slot")
        XCTAssertEqual(provider.started.count, 1)
    }

    func testTheDailyLimitHolds() {
        let (calls, provider) = make()
        for _ in 0 ..< PhoneCalls.defaultDailyLimit {
            let record = try? place(calls).get()
            XCTAssertNotNil(record)
            _ = record.map { calls.state(id: $0.id) }
        }
        guard case let .failure(error) = place(calls) else {
            return XCTFail("the eleventh call today is refused")
        }
        XCTAssertTrue(error.message.contains("daily limit"))
        XCTAssertEqual(provider.started.count, PhoneCalls.defaultDailyLimit)
    }

    func testTheUserCanLetCallsGoWithoutAskingButNotPastTheBlocklist() {
        let (calls, provider) = make()
        XCTAssertTrue(calls.askFirst)
        calls.setOptions(askFirst: false)
        var asked = 0
        XCTAssertNoThrow(try place(calls, confirm: { _ in asked += 1; return false }).get())
        XCTAssertEqual(asked, 0, "with asking off the call goes without the Mac dialog")
        XCTAssertEqual(provider.started.count, 1)
        XCTAssertTrue(provider.started.first?.firstSentence.contains("AI assistant") ?? false, "the voice still says it's an AI")
        guard case .failure = place(calls, to: "911") else {
            return XCTFail("emergency numbers stay blocked with asking off")
        }
        XCTAssertEqual(provider.started.count, 1)
    }

    func testTheLimitsAreTheUsersToSet() {
        let provider = FakePhoneProvider()
        provider.states["call-1"] = [PhoneCallState(id: "call-1", status: "in-progress", completed: false)]
        provider.states["call-2"] = [PhoneCallState(id: "call-2", status: "in-progress", completed: false)]
        let (calls, _) = make(provider)
        calls.setOptions(concurrentLimit: 1)
        XCTAssertEqual(calls.concurrentLimit, 1)
        XCTAssertNoThrow(try place(calls).get())
        guard case .failure = place(calls) else {
            return XCTFail("one call at a time when the user sets 1")
        }
        calls.setOptions(concurrentLimit: 99)
        XCTAssertEqual(calls.concurrentLimit, PhoneCalls.maximumConcurrent)
        calls.setOptions(dailyLimit: 0)
        XCTAssertEqual(calls.dailyLimit, 0)
        provider.states.removeAll()
        _ = calls.state(id: "call-1")
        for _ in 0 ..< PhoneCalls.defaultDailyLimit + 2 {
            let record = try? place(calls).get()
            XCTAssertNotNil(record, "no daily limit lets more than the default through")
            _ = record.map { calls.state(id: $0.id) }
        }
        calls.setOptions(dailyLimit: 500)
        XCTAssertEqual(calls.dailyLimit, PhoneCalls.maximumDaily)
    }

    func testFailedPhoneEditsKeepConfirmationAndSavedSettings() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("settings.json")
        let saved = root.appendingPathComponent("saved.json")
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let first = FakePhoneProvider(id: "first")
        let second = FakePhoneProvider(id: "second")
        func open() -> PhoneCalls {
            PhoneCalls(providers: [first, second], readKey: { _ in first.validKey }, writeKey: { _, _ in }, url: url, journal: nil)
        }
        let initial = PhoneCallSettings(from: "fixture", dailyLimit: 2, concurrentLimit: 1, askFirst: true)
        try JSONEncoder().encode(initial).write(to: url)
        let calls = open()
        try files.moveItem(at: url, to: saved)
        try files.createDirectory(at: url, withIntermediateDirectories: false)
        calls.setOptions(askFirst: false, dailyLimit: 0, concurrentLimit: 4)
        let warning = CoreL10n.tr("phone.settingsSaveFailed")
        XCTAssertThrowsError(try calls.setFrom(nil).get()) { XCTAssertEqual($0.localizedDescription, warning) }
        XCTAssertThrowsError(try calls.choose(provider: second.id).get()) { XCTAssertEqual($0.localizedDescription, warning) }
        XCTAssertEqual(calls.provider.id, first.id)
        XCTAssertEqual(calls.from, initial.from)
        XCTAssertTrue(calls.askFirst)
        XCTAssertEqual(calls.dailyLimit, 2)
        XCTAssertEqual(calls.concurrentLimit, 1)
        var confirmations = 0
        XCTAssertThrowsError(try place(calls, confirm: { _ in
            confirmations += 1
            return false
        }).get())
        XCTAssertEqual(confirmations, 1)
        XCTAssertTrue(first.started.isEmpty && second.started.isEmpty)

        try files.removeItem(at: url)
        try files.moveItem(at: saved, to: url)
        XCTAssertTrue(open().askFirst)
        calls.setOptions(askFirst: false, dailyLimit: 3, concurrentLimit: 2)
        _ = try calls.setFrom(nil).get()
        _ = try calls.choose(provider: second.id).get()
        let reopened = open()
        XCTAssertEqual(reopened.provider.id, second.id)
        XCTAssertFalse(reopened.askFirst)
        XCTAssertEqual(reopened.dailyLimit, 3)
        XCTAssertEqual(reopened.concurrentLimit, 2)
        _ = try reopened.choose(provider: first.id).get()
        XCTAssertNil(reopened.from)
    }

    func testPhoneSettingsSurviveARestart() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("phone-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let (calls, _) = make(url: url)
        calls.setOptions(askFirst: false, dailyLimit: 3, concurrentLimit: 4)
        let (reloaded, _) = make(url: url)
        XCTAssertFalse(reloaded.askFirst)
        XCTAssertEqual(reloaded.dailyLimit, 3)
        XCTAssertEqual(reloaded.concurrentLimit, 4)
    }

    func testCallsAreRecordedWithDurationAndCostAndSurviveARestart() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("phone-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let (calls, _) = make(url: url)
        let record = try place(calls).get()
        XCTAssertEqual(calls.history.first?.status, "queued")
        _ = try calls.wait(id: record.id, timeout: 10, sleep: { _ in }).get()
        let (reloaded, _) = make(url: url)
        let stored = try XCTUnwrap(reloaded.history.first)
        XCTAssertEqual(stored.to, "+14155550123")
        XCTAssertEqual(stored.goal, "Book a table for two at 8 pm")
        XCTAssertEqual(stored.status, "completed")
        XCTAssertEqual(stored.minutes, 1.5)
        XCTAssertEqual(stored.price, 0.21)
        XCTAssertNotNil(stored.ended)
    }

    func testWaitingFollowsTheCallUntilItEnds() throws {
        let provider = FakePhoneProvider()
        provider.states["call-1"] = [
            PhoneCallState(id: "call-1", status: "queued", completed: false),
            PhoneCallState(id: "call-1", status: "in-progress", completed: false),
            PhoneCallState(id: "call-1", status: "completed", completed: true, minutes: 2, transcript: "AI: Hi\nThem: Hello", summary: "Booked for 8 pm")
        ]
        let (calls, _) = make(provider)
        let record = try place(calls).get()
        var naps = 0
        let state = try calls.wait(id: record.id, timeout: 60, sleep: { _ in naps += 1 }).get()
        XCTAssertEqual(state.summary, "Booked for 8 pm")
        XCTAssertEqual(naps, 2)
        XCTAssertNoThrow(try calls.hangUp(id: record.id).get())
        XCTAssertEqual(provider.stopped, ["call-1"])
        guard case .failure = calls.hangUp(id: "someone-elses-call") else {
            return XCTFail("only calls placed from Dictator can be controlled")
        }
    }

    func testDisconnectDuringConfirmationPreventsTheCallAfterReconnect() throws {
        let (calls, provider) = make()
        let cancelled = place(calls) { _ in
            if case .failure = calls.disconnect() {
                XCTFail("Expected disconnect to succeed")
            }
            XCTAssertFalse(calls.isConnected)
            if case .failure = calls.connect(key: provider.validKey) {
                XCTFail("Expected reconnect to succeed")
            }
            return true
        }
        XCTAssertThrowsError(try cancelled.get()) { error in
            XCTAssertEqual((error as? HarnessFailure)?.message, CoreL10n.message("phone.connectionChanged").english)
        }
        XCTAssertEqual(provider.started.count, 0)
        XCTAssertTrue(calls.history.isEmpty)

        calls.setOptions(concurrentLimit: 1)
        _ = try place(calls).get()
        XCTAssertEqual(provider.started.count, 1)
    }

    func testFailedKeyRemovalReturnsAnError() {
        let provider = FakePhoneProvider()
        let calls = PhoneCalls(provider: provider, readKey: { provider.validKey }, writeKey: { _ in
            throw HarnessFailure("The fixture key store is unavailable")
        }, url: nil, journal: nil)

        XCTAssertThrowsError(try calls.disconnect().get())
        XCTAssertTrue(calls.isConnected)
    }

    func testTheKeyIsValidatedBeforeItIsSaved() {
        let (calls, _) = make(key: nil)
        XCTAssertFalse(calls.isConnected)
        guard case .failure = calls.connect(key: "bad") else {
            return XCTFail("a rejected key isn't saved")
        }
        XCTAssertFalse(calls.isConnected)
        XCTAssertNoThrow(try calls.connect(key: "  good \n").get())
        XCTAssertTrue(calls.isConnected)
        calls.disconnect()
        XCTAssertFalse(calls.isConnected)
        guard case let .failure(error) = place(calls) else {
            return XCTFail("no calls without a key")
        }
        XCTAssertTrue(error.message.contains("aren't set up"))
    }

    func testTheCallerIdMustBeARealNumber() {
        let (calls, _) = make()
        XCTAssertEqual(try calls.setFrom("+1 415 555 0199").get(), "+14155550199")
        XCTAssertEqual(calls.from, "+14155550199")
        guard case .failure = calls.setFrom("911") else {
            return XCTFail("an emergency number can't be the caller id")
        }
        XCTAssertEqual(try calls.setFrom("").get(), nil)
        XCTAssertNil(calls.from)
    }

    func testTheUserChoosesTheProviderAndEachKeepsItsKey() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("phone-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = FakePhoneProvider()
        let second = FakePhoneProvider(id: "other")
        var keys: [String: String] = ["fake": "good"]
        let make = { PhoneCalls(providers: [first, second], readKey: { keys[$0] }, writeKey: { keys[$0] = $1 }, url: url, journal: nil) }
        let calls = make()
        XCTAssertEqual(calls.provider.id, "fake", "the first provider is the default")
        let placed = try place(calls).get()
        XCTAssertEqual(placed.provider, "fake")

        XCTAssertEqual(try calls.choose(provider: "other").get().id, "other")
        XCTAssertFalse(calls.isConnected, "each provider has its own key")
        XCTAssertNoThrow(try calls.connect(key: "good").get())
        XCTAssertEqual(keys["other"], "good")
        XCTAssertEqual(keys["fake"], "good", "the first provider keeps its key")
        XCTAssertNoThrow(try calls.hangUp(id: placed.id).get())
        XCTAssertEqual(first.stopped, [placed.id], "a call is controlled through the provider that placed it")
        XCTAssertTrue(second.stopped.isEmpty)
        XCTAssertEqual(try place(calls).get().provider, "other")
        XCTAssertEqual(second.started.count, 1)
        XCTAssertEqual(make().provider.id, "other", "the choice survives a restart")
        XCTAssertNoThrow(try calls.choose(provider: "fake").get())
        XCTAssertEqual(try calls.setFrom("+14155550199").get(), "+14155550199")
        XCTAssertNoThrow(try calls.choose(provider: "other").get())
        XCTAssertNil(calls.from, "a caller number belongs to one provider's account")
        XCTAssertEqual(try calls.setFrom("+14155550188").get(), "+14155550188")
        XCTAssertNoThrow(try calls.choose(provider: "fake").get())
        XCTAssertEqual(make().from, "+14155550199", "each provider keeps its own caller number")
        XCTAssertNoThrow(try calls.choose(provider: "other").get())
        XCTAssertEqual(calls.from, "+14155550188")
        guard case .failure = calls.choose(provider: "nobody") else {
            return XCTFail("an unknown provider can't be chosen")
        }

        let switched = place(calls) { _ in
            _ = calls.choose(provider: "fake")
            return true
        }
        XCTAssertThrowsError(try switched.get(), "a call waiting for the user's OK doesn't go out through a provider the user just left")
        XCTAssertEqual(first.started.count, 1)
        calls.disconnect()
        XCTAssertNil(keys["fake"])
        XCTAssertEqual(keys["other"], "good", "disconnecting one provider leaves the other's key")
    }

    func testSpekoWaitsForTheReportAfterTheCallEnds() throws {
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        var answer: (status: Int, body: Data)? = (200, Data("{\"id\":\"6f1c2b\",\"status\":\"ended\",\"ended_at\":\"2027-01-15T08:00:00.000Z\",\"duration_seconds\":90,\"report\":null,\"transcript\":{\"entries\":[]}}".utf8))
        var sent: [URLRequest] = []
        let speko = SpekoProvider(fetch: { request in
            sent.append(request)
            return answer
        }, now: { clock })
        let pending = try speko.state(id: "6f1c2b", key: "sk_live_secret").get()
        XCTAssertFalse(pending.isFinal, "the summary and the cost come with the report a few seconds later")
        XCTAssertEqual(pending.status, "in-progress")
        clock = clock.addingTimeInterval(SpekoProvider.reportWait)
        XCTAssertTrue(try speko.state(id: "6f1c2b", key: "sk_live_secret").get().isFinal, "a report that never comes doesn't hold the call open")
        clock = Date(timeIntervalSince1970: 1_800_000_000)
        answer = (200, Data("{\"id\":\"6f1c2b\",\"status\":\"ended\",\"ended_at\":\"2027-01-15T08:00:00.000Z\",\"report\":{\"summary\":\"Done\",\"contact\":\"connected\",\"cost_micro_usd\":\"1000\"},\"transcript\":{\"entries\":[]}}".utf8))
        XCTAssertTrue(try speko.state(id: "6f1c2b", key: "sk_live_secret").get().isFinal)

        sent = []
        answer = nil
        let request = PhoneCallRequest(to: "+14155550123", task: "task", firstSentence: "Hi, this is an AI assistant.", maxMinutes: 5)
        guard case .failure = speko.start(request, key: "sk_live_secret") else {
            return XCTFail("no answer from Speko is a failure")
        }
        XCTAssertEqual(sent.count, 2, "a lost answer is asked for once more")
        let key = try XCTUnwrap(sent.first?.value(forHTTPHeaderField: "Idempotency-Key"))
        XCTAssertFalse(key.isEmpty)
        XCTAssertEqual(sent.last?.value(forHTTPHeaderField: "Idempotency-Key"), key, "the same key, so the call is placed once")
    }

    func testBlandRequestsAndAnswers() throws {
        var sent: [URLRequest] = []
        var answer: (status: Int, body: Data) = (200, Data("{\"status\":\"success\",\"call_id\":\"abc-123\"}".utf8))
        let bland = BlandProvider { request in
            sent.append(request)
            return answer
        }
        let request = PhoneCallRequest(to: "+14155550123", task: "task", firstSentence: "Hi, this is an AI assistant.", language: "en", voice: "", maxMinutes: 5, from: "+14155550199")
        XCTAssertEqual(try bland.start(request, key: "secret-key").get(), "abc-123")
        let start = try XCTUnwrap(sent.last)
        XCTAssertEqual(start.httpMethod, "POST")
        XCTAssertEqual(start.url?.absoluteString, "https://api.bland.ai/v1/calls")
        XCTAssertEqual(start.value(forHTTPHeaderField: "authorization"), "secret-key")
        let body = try XCTUnwrap(start.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        XCTAssertEqual(body["phone_number"] as? String, "+14155550123")
        XCTAssertEqual(body["first_sentence"] as? String, "Hi, this is an AI assistant.")
        XCTAssertEqual(body["max_duration"] as? Int, 5)
        XCTAssertEqual(body["from"] as? String, "+14155550199")
        XCTAssertEqual(body["record"] as? Bool, false)
        XCTAssertNil(body["voice"], "an empty voice uses the provider's default")

        answer = (200, Data("""
        {"call_id":"abc-123","status":"completed","completed":true,"call_length":2.4,"answered_by":"human","summary":"Table booked","price":0.34,"error_message":null,
         "concatenated_transcript":"","transcripts":[{"id":1,"user":"assistant","text":"Hi, this is an AI assistant."},{"id":2,"user":"user","text":"Hello!"},{"id":3,"user":"agent-action","text":"Ended call"}]}
        """.utf8))
        let state = try bland.state(id: "abc-123", key: "secret-key").get()
        XCTAssertEqual(sent.last?.url?.absoluteString, "https://api.bland.ai/v1/calls/abc-123")
        XCTAssertEqual(sent.last?.httpMethod, "GET")
        XCTAssertTrue(state.isFinal)
        XCTAssertEqual(state.minutes, 2.4)
        XCTAssertEqual(state.summary, "Table booked")
        XCTAssertEqual(state.price, 0.34)
        XCTAssertEqual(state.answeredBy, "human")
        XCTAssertNil(state.error)
        XCTAssertEqual(state.lines.count, 2, "actions aren't part of the conversation")
        XCTAssertEqual(state.transcript, "AI: Hi, this is an AI assistant.\nThem: Hello!")

        answer = (200, Data("{\"status\":\"success\",\"message\":\"Call ended successfully.\"}".utf8))
        XCTAssertNoThrow(try bland.stop(id: "abc-123", key: "secret-key").get())
        XCTAssertEqual(sent.last?.url?.absoluteString, "https://api.bland.ai/v1/calls/abc-123/stop")
        XCTAssertEqual(sent.last?.httpMethod, "POST")

        answer = (200, Data("{\"status\":\"active\",\"billing\":{\"current_balance\":12.5}}".utf8))
        XCTAssertEqual(try bland.validate(key: "secret-key").get(), "Bland account active, balance 12.50")
        XCTAssertEqual(sent.last?.url?.absoluteString, "https://api.bland.ai/v1/me")

        answer = (401, Data("{\"message\":\"Invalid API key\"}".utf8))
        guard case let .failure(error) = bland.validate(key: "wrong") else {
            return XCTFail("a rejected key is an error")
        }
        XCTAssertTrue(error.message.contains("rejected the API key"))
        XCTAssertFalse(error.message.contains("wrong"), "the key never appears in messages")

        answer = (200, Data("{\"status\":\"error\",\"message\":\"Invalid phone number\"}".utf8))
        guard case let .failure(startError) = bland.start(request, key: "secret-key") else {
            return XCTFail("a refused call is an error")
        }
        XCTAssertTrue(startError.message.contains("Invalid phone number"))
    }

    func testSpekoRequestsAndAnswers() throws {
        var sent: [URLRequest] = []
        var answer: (status: Int, body: Data) = (200, Data("{\"sessionId\":\"6f1c2b\",\"callControlId\":\"sip-1\",\"roomName\":\"room\",\"status\":\"dialing\",\"to\":\"+14155550123\",\"from\":\"+14155550199\"}".utf8))
        let speko = SpekoProvider { request in
            sent.append(request)
            return answer
        }
        let request = PhoneCallRequest(to: "+14155550123", task: "task", firstSentence: "Hi, this is an AI assistant.", language: "pt_br", voice: "", maxMinutes: 5, from: "+14155550199")
        XCTAssertEqual(try speko.start(request, key: "sk_live_secret").get(), "6f1c2b")
        let start = try XCTUnwrap(sent.last)
        XCTAssertEqual(start.httpMethod, "POST")
        XCTAssertEqual(start.url?.absoluteString, "https://api.speko.dev/v1/sessions/phone")
        XCTAssertEqual(start.value(forHTTPHeaderField: "Authorization"), "Bearer sk_live_secret")
        let body = try XCTUnwrap(start.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        XCTAssertEqual(body["to"] as? String, "+14155550123")
        XCTAssertEqual(body["systemPrompt"] as? String, "task")
        XCTAssertEqual(body["firstMessage"] as? String, "Hi, this is an AI assistant.", "Dictator's own disclosure opens the call")
        XCTAssertEqual((body["intent"] as? [String: Any])?["language"] as? String, "pt-BR")
        XCTAssertEqual(body["maxDurationSeconds"] as? Int, 6 * 60, "five minutes of talk and one of ringing")
        XCTAssertEqual(body["from"] as? String, "+14155550199")
        XCTAssertNil(body["voice"], "an empty voice uses the provider's default")
        XCTAssertEqual(SpekoProvider.language(nil), "en")
        XCTAssertEqual(SpekoProvider.language("RU"), "ru")

        answer = (200, Data("""
        {"id":"6f1c2b","call_id":"6f1c2b","status":"ended","end_reason":"remote_hangup","duration_seconds":144,
         "report":{"summary":"Table booked","contact":"connected","cost_micro_usd":"342100","voicemail":{"detected":false,"amd_verdict":"human","delivery":null}},
         "transcript":{"entries":[{"id":"t1","index":0,"source":"agent","text":"Hi, this is an AI assistant."},{"id":"t2","index":1,"source":"user","text":"Hello!"},{"id":"t3","index":2,"source":"system","text":"call ended"}]}}
        """.utf8))
        let state = try speko.state(id: "6f1c2b", key: "sk_live_secret").get()
        XCTAssertEqual(sent.last?.url?.absoluteString, "https://api.speko.dev/v1/calls/6f1c2b")
        XCTAssertEqual(sent.last?.httpMethod, "GET")
        XCTAssertTrue(state.isFinal)
        XCTAssertEqual(state.status, "completed")
        XCTAssertEqual(state.minutes, 2.4)
        XCTAssertEqual(state.summary, "Table booked")
        XCTAssertEqual(state.price ?? 0, 0.3421, accuracy: 0.000001)
        XCTAssertEqual(state.answeredBy, "human")
        XCTAssertNil(state.error)
        XCTAssertEqual(state.lines.count, 2, "system lines aren't part of the conversation")
        XCTAssertEqual(state.transcript, "AI: Hi, this is an AI assistant.\nThem: Hello!")

        answer = (200, Data("{\"id\":\"6f1c2b\",\"status\":\"connecting\",\"report\":null,\"transcript\":{\"entries\":[]}}".utf8))
        let ringing = try speko.state(id: "6f1c2b", key: "sk_live_secret").get()
        XCTAssertEqual(ringing.status, "ringing")
        XCTAssertFalse(ringing.isFinal)
        answer = (200, Data("{\"id\":\"6f1c2b\",\"status\":\"ended\",\"duration_seconds\":0,\"report\":{\"contact\":\"no_answer\",\"cost_micro_usd\":\"0\"},\"transcript\":{\"entries\":[]}}".utf8))
        XCTAssertEqual(try speko.state(id: "6f1c2b", key: "sk_live_secret").get().status, "no-answer")
        answer = (200, Data("{\"id\":\"6f1c2b\",\"status\":\"failed\",\"end_reason\":\"sip_invalid_number\",\"transcript\":{\"entries\":[]}}".utf8))
        let failed = try speko.state(id: "6f1c2b", key: "sk_live_secret").get()
        XCTAssertTrue(failed.isFinal)
        XCTAssertEqual(failed.error, "sip_invalid_number")
        answer = (200, Data("{\"id\":\"6f1c2b\",\"status\":\"failed\",\"end_reason\":\"sip_busy\",\"report\":{\"contact\":\"not_connected\",\"sip_code\":486},\"transcript\":{\"entries\":[]}}".utf8))
        let busy = try speko.state(id: "6f1c2b", key: "sk_live_secret").get()
        XCTAssertEqual(busy.status, "busy", "a busy line closes as failed on Speko")
        XCTAssertNil(busy.error)
        XCTAssertEqual(SpekoProvider.status("failed", reason: "sip_declined", report: ["sip_code": 603]), "failed")
        XCTAssertEqual(SpekoProvider.status("ended", reason: "sip_no_answer", report: nil), "no-answer", "known before the report is written")
        XCTAssertEqual(SpekoProvider.status("ended", reason: nil, report: ["contact": "no_response"]), "no-answer")

        answer = (202, Data("{\"ok\":true,\"status\":\"ending\"}".utf8))
        XCTAssertNoThrow(try speko.stop(id: "6f1c2b", key: "sk_live_secret").get())
        XCTAssertEqual(sent.last?.url?.absoluteString, "https://api.speko.dev/v1/calls/6f1c2b/end")
        XCTAssertEqual(sent.last?.httpMethod, "POST")

        answer = (200, Data("{\"balanceUsd\":12.5,\"currency\":\"USD\",\"updatedAt\":\"2026-12-05T10:00:00.000Z\"}".utf8))
        XCTAssertEqual(try speko.validate(key: "sk_live_secret").get(), "Speko account active, balance 12.50")
        XCTAssertEqual(sent.last?.url?.absoluteString, "https://api.speko.dev/v1/credits/balance")

        answer = (401, Data("{\"error\":\"Invalid API key\",\"code\":\"UNAUTHORIZED\"}".utf8))
        guard case let .failure(error) = speko.validate(key: "sk_live_wrong") else {
            return XCTFail("a rejected key is an error")
        }
        XCTAssertTrue(error.message.contains("rejected the API key"))
        XCTAssertFalse(error.message.contains("sk_live_wrong"), "the key never appears in messages")

        answer = (402, Data("{\"error\":\"This call needs one top-up.\",\"code\":\"DESTINATION_REQUIRES_CARD\",\"topUpUrl\":\"https://pay.example/top-up\"}".utf8))
        guard case let .failure(startError) = speko.start(request, key: "sk_live_secret") else {
            return XCTFail("a refused call is an error")
        }
        XCTAssertTrue(startError.message.contains("DESTINATION_REQUIRES_CARD"))
        XCTAssertTrue(startError.message.contains("https://pay.example/top-up"), "the model can hand the user the top-up link")
    }

    func testTheToolsRefuseWithoutSetupAndReturnTheCallResult() throws {
        let (unset, _) = make(key: nil)
        let disabled = PhoneToolHandler(calls: unset, sleep: { _ in }) { _ in true }
        XCTAssertEqual(disabled.call("call", body: Data("{\"to\":\"+14155550123\",\"goal\":\"x\"}".utf8)).body["error"] as? String, ToolCatalog.phone.unavailable)

        let (calls, _) = make()
        let refused = PhoneToolHandler(calls: calls, sleep: { _ in }) { _ in false }
        XCTAssertEqual(refused.call("call", body: Data("{\"to\":\"+14155550123\",\"goal\":\"x\"}".utf8)).body["ok"] as? Bool, false)

        let handler = PhoneToolHandler(calls: calls, sleep: { _ in }) { _ in true }
        let waited = handler.call("call", body: Data("{\"to\":\"+14155550123\",\"goal\":\"Ask the hours\"}".utf8)).body
        XCTAssertEqual(waited["ok"] as? Bool, true)
        let result = try XCTUnwrap(waited["result"] as? [String: Any])
        XCTAssertEqual(result["status"] as? String, "completed")
        XCTAssertEqual(result["transcript"] as? String, "AI: hello")
        XCTAssertEqual(result["cost_usd"] as? Double, 0.21)
        let later = handler.call("call", body: Data("{\"to\":\"+14155550123\",\"goal\":\"Ask the hours\",\"wait\":false}".utf8)).body
        let id = try XCTUnwrap((later["result"] as? [String: Any])?["call_id"] as? String)
        let status = handler.call("status", body: Data("{\"call_id\":\"\(id)\"}".utf8)).body
        XCTAssertEqual((status["result"] as? [String: Any])?["ended"] as? Bool, true)
        XCTAssertEqual(PhoneToolHandler.trimmed(String(repeating: "a", count: PhoneToolHandler.transcriptLimit + 10)).count, PhoneToolHandler.transcriptLimit + 1)
        XCTAssertTrue(ToolCatalog.services.contains { $0.id == "phone" })
        XCTAssertEqual(ToolCatalog.phone.names, ["call", "status", "transcript", "hang_up"])
    }
}
