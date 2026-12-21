import XCTest
@testable import HarnessCore

final class AutomationsTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var messages: [[String: Any]] = []
    private var prompts: [String] = []
    private var reply = "NOTHING"
    private var delivered: [[String: Any]] = []
    private var accepting = true
    private var readAccounts: [String] = []
    private var failing: HarnessFailure?
    private var duringRead: (() -> Void)?
    private var during: ((Automations) -> Void)?
    private var current: Automations?

    private func make(url: URL? = nil) -> Automations {
        let automations = makeAsync(url: url)
        automations.dispatch = { $0() }
        return automations
    }

    private func makeAsync(url: URL? = nil) -> Automations {
        return Automations(url: url, journal: Journal(url: nil), now: { [unowned self] in self.clock }, readMessages: { [unowned self] chat, account in
            self.readAccounts.append(account)
            self.duringRead?()
            return .success(("Design Team", self.messages))
        }, run: { [unowned self] _, prompt in
            self.prompts.append(prompt)
            if let current = self.current {
                self.during?(current)
            }
            if let failing = self.failing {
                return .failure(failing)
            }
            return .success(self.reply)
        }, deliver: { [unowned self] params in
            guard self.accepting else { return false }
            self.delivered.append(params)
            return true
        })
    }

    func testSessionLookupMatchesOnlyTheAutomationAndItsAgent() throws {
        let automations = make()
        let agents = CustomAgents(url: nil, journal: Journal(url: nil), now: { self.clock })
        let first = try agents.create(name: "First fixture", instructions: "Check").get()
        let second = try agents.create(name: "Second fixture", instructions: "Check").get()
        automations.agents = agents
        for id in 1...10 {
            _ = try automations.schedule(title: "Check", prompt: "Check", at: nil, inMinutes: 5, everyMinutes: nil, reportTo: "42-\(id)", agent: id == 10 ? second.id : first.id).get()
        }

        XCTAssertEqual(automations.chat(forSession: "automation-1"), "42-1")
        XCTAssertEqual(automations.chat(forSession: "automation-10-2"), "42-10")
        XCTAssertEqual(automations.chat(forSession: "\(first.sessionKey)-automation-1-3"), "42-1")
        XCTAssertEqual(automations.chat(forSession: "\(second.sessionKey)-automation-10"), "42-10")
        XCTAssertNil(automations.chat(forSession: "automation-100"))
        XCTAssertNil(automations.chat(forSession: "automation-1x"))
        XCTAssertNil(automations.chat(forSession: "\(first.sessionKey)-automation-10"))
        XCTAssertNil(automations.chat(forSession: first.sessionKey))
        XCTAssertNil(automations.chat(forSession: "42-1"))
        XCTAssertTrue(agents.remove(id: second.id))
        XCTAssertNil(automations.chat(forSession: "\(second.sessionKey)-automation-10"))
        XCTAssertEqual(automations.chat(forSession: "automation-10"), "42-10")
    }

    func testOverdueMinuteWatchRunsOnceAndKeepsItsOriginalCadence() throws {
        let automations = make()
        let watch = try automations.watch(chat: "fixture", instructions: "Summarize", everyMinutes: 1, reportTo: "1-1").get()
        clock = watch.nextRun.addingTimeInterval(90 * 24 * 3600 + 17)
        automations.tick()
        XCTAssertEqual(readAccounts.count, 1)
        XCTAssertEqual(automations.all.first?.nextRun, clock.addingTimeInterval(43))
        automations.tick()
        XCTAssertEqual(readAccounts.count, 1)
    }

    func testResumedOverdueScheduleRunsOnceAndKeepsItsOriginalCadence() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("automations-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let automations = make(url: url)
        let job = try automations.schedule(title: "Digest", prompt: "Summarize", at: nil, inMinutes: nil, everyMinutes: 60, reportTo: "42").get()
        XCTAssertTrue(automations.setPaused(id: job.id, true))
        clock = job.nextRun.addingTimeInterval(137 * 60)
        automations.tick()
        XCTAssertTrue(prompts.isEmpty)
        XCTAssertTrue(automations.setPaused(id: job.id, false))

        let resumed = make(url: url)
        resumed.tick()
        resumed.tick()
        XCTAssertEqual(prompts.count, 1)
        let next = job.nextRun.addingTimeInterval(3 * 3600)
        XCTAssertEqual(make(url: url).all.first?.nextRun, next)
        clock = next
        resumed.tick()
        XCTAssertEqual(prompts.count, 2)
    }

    func testDailyJobsKeepTheirLocalTimeAcrossClockChanges() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let formatter = ISO8601DateFormatter()
        let summer = try XCTUnwrap(formatter.date(from: "2026-10-24T09:00:00+02:00"))
        XCTAssertEqual(formatter.string(from: Automations.following(summer, everyMinutes: 1440, calendar: berlin)), "2026-10-25T08:00:00Z")
        XCTAssertEqual(formatter.string(from: Automations.following(summer, everyMinutes: 7 * 1440, calendar: berlin)), "2026-10-31T08:00:00Z")
        XCTAssertEqual(Automations.following(summer, everyMinutes: 60, calendar: berlin).timeIntervalSince(summer), 3600)
        XCTAssertEqual(Automations.following(summer, everyMinutes: 1500, calendar: berlin).timeIntervalSince(summer), 90_000)
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let october = try XCTUnwrap(formatter.date(from: "2026-10-31T07:30:00-04:00"))
        XCTAssertEqual(formatter.string(from: Automations.following(october, everyMinutes: 1440, calendar: newYork)), "2026-11-01T12:30:00Z")
    }

    func testDailyScheduleStartsAtTheSameLocalTime() throws {
        let formatter = ISO8601DateFormatter()
        for (start, expected) in [
            ("2026-03-28T09:00:00+01:00", "2026-03-29T09:00:00+02:00"),
            ("2026-10-24T09:00:00+02:00", "2026-10-25T09:00:00+01:00")
        ] {
            clock = try XCTUnwrap(formatter.date(from: start))
            let jobs = make()
            jobs.calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
            let daily = try jobs.schedule(title: "Daily", prompt: "Check", at: nil, inMinutes: nil, everyMinutes: 1440, reportTo: "42").get()
            XCTAssertEqual(daily.nextRun, formatter.date(from: expected))
            let delay = try jobs.schedule(title: "Later", prompt: "Check", at: nil, inMinutes: 1440, everyMinutes: 1440, reportTo: "42").get()
            XCTAssertEqual(delay.nextRun, clock.addingTimeInterval(86400))
        }
    }

    func testMissingLocalHourOnlyMovesOneOccurrence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("jobs.json")
        let formatter = ISO8601DateFormatter()
        clock = try XCTUnwrap(formatter.date(from: "2026-03-28T02:30:00+01:00"))
        let jobs = make(url: url)
        jobs.calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        _ = try jobs.schedule(title: "Daily", prompt: "Check", at: clock, inMinutes: nil, everyMinutes: 1440, reportTo: "42").get()
        jobs.tick()
        clock = try XCTUnwrap(formatter.date(from: "2026-03-29T03:30:00+02:00"))
        XCTAssertEqual(jobs.all.first?.nextRun, clock)
        let reopened = make(url: url)
        reopened.calendar = jobs.calendar
        reopened.tick()
        XCTAssertEqual(prompts.count, 2)
        XCTAssertEqual(reopened.all.first?.nextRun, formatter.date(from: "2026-03-30T02:30:00+02:00"))
    }

    func testDailyScheduleCanCatchUpAndMoveAfterASkippedHour() throws {
        let formatter = ISO8601DateFormatter()
        clock = try XCTUnwrap(formatter.date(from: "2026-03-28T02:30:00+01:00"))
        let jobs = make()
        jobs.calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let late = try jobs.schedule(title: "Late", prompt: "Check", at: clock, inMinutes: nil, everyMinutes: 1440, reportTo: "42").get()
        let moved = try jobs.schedule(title: "Moved", prompt: "Check", at: nil, inMinutes: nil, everyMinutes: 1440, reportTo: "42").get()
        XCTAssertTrue(jobs.setPaused(id: late.id, true))
        let newTime = try XCTUnwrap(formatter.date(from: "2026-03-29T08:00:00+02:00"))
        _ = try jobs.update(id: moved.id, at: newTime).get()
        clock = newTime
        XCTAssertTrue(jobs.setPaused(id: late.id, false))
        jobs.tick()
        jobs.tick()
        XCTAssertEqual(prompts.count, 2)
        XCTAssertEqual(jobs.all.first?.nextRun, formatter.date(from: "2026-03-30T02:30:00+02:00"))
        XCTAssertEqual(jobs.all.last?.nextRun, formatter.date(from: "2026-03-30T08:00:00+02:00"))
    }

    func testDueAutomationsWaitingForTheAgentAreJournaledOnce() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("automations-journal-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: url) }
        let journal = Journal(url: url)
        var ready = false
        let automations = Automations(url: nil, journal: journal, now: { [unowned self] in self.clock }, isReady: { ready }, readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        automations.dispatch = { $0() }
        _ = try automations.watch(chat: "@team", instructions: "", everyMinutes: 1, reportTo: "1-1").get()
        automations.tick()
        automations.tick()
        clock = clock.addingTimeInterval(301)
        automations.tick()
        ready = true
        automations.tick()
        journal.flush()
        let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n").filter { $0.contains("waiting until the agent is ready") }
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(automations.all.first?.lastResult, "Started watching.")
    }

    private func message(_ id: Int, _ text: String, outgoing: Bool = false) -> [String: Any] {
        return ["id": id, "from": outgoing ? "You" : "Anna", "text": text, "outgoing": outgoing]
    }

    func testWatchReportsOnlyImportantNewIncomingMessages() throws {
        let automations = make()
        messages = [message(10, "old news")]
        let watch = try automations.watch(chat: "@design", instructions: "release news", everyMinutes: 2, reportTo: "42-3").get()
        XCTAssertEqual(watch.everyMinutes, 2)

        automations.tick()
        XCTAssertTrue(prompts.isEmpty, "the first check only remembers where the chat is")
        XCTAssertEqual(readAccounts, ["42"])

        clock += 60
        messages.append(message(11, "lunch?"))
        automations.tick()
        XCTAssertTrue(prompts.isEmpty, "not due yet")

        clock += 61
        automations.tick()
        XCTAssertEqual(prompts.count, 1)
        XCTAssertTrue(prompts[0].contains("Anna: lunch?"))
        XCTAssertFalse(prompts[0].contains("old news"))
        XCTAssertTrue(delivered.isEmpty)
        XCTAssertEqual(automations.all.first?.lastResult, "1 new, nothing important.")

        clock += 120
        messages.append(message(12, "my reply", outgoing: true))
        automations.tick()
        XCTAssertEqual(prompts.count, 1, "the user's own messages don't trigger a check")

        clock += 120
        messages.append(message(13, "Release moved to Friday"))
        reply = "Anna says the release moved to Friday."
        automations.tick()
        XCTAssertEqual(prompts.count, 2)
        XCTAssertEqual(delivered.last?["chat"] as? String, "42-3")
        XCTAssertEqual(delivered.last?["text"] as? String, "🔔 **Design Team**\n\nAnna says the release moved to Friday.")
    }

    func testAWatchThatCouldNotCheckLooksAtTheSameMessagesNextTime() throws {
        let automations = make()
        messages = [message(10, "old news")]
        _ = try automations.watch(chat: "@design", instructions: "release news", everyMinutes: 2, reportTo: "42-3").get()
        automations.tick()
        clock += 121
        messages.append(message(11, "Release moved to Friday"))
        failing = HarnessFailure("the agent isn't running", retryable: true)
        automations.tick()
        XCTAssertEqual(prompts.count, 1)
        XCTAssertTrue(automations.all.first?.lastResult?.contains("looks at them again") ?? false)
        clock += 121
        failing = nil
        reply = "The release moved to Friday."
        automations.tick()
        XCTAssertEqual(prompts.count, 2)
        XCTAssertTrue(prompts[1].contains("Release moved to Friday"), "the message from the failed run isn't skipped")
        XCTAssertEqual(delivered.last?["text"] as? String, "🔔 **Design Team**\n\nThe release moved to Friday.")
    }

    func testAOneOffCutOffByARestartRunsAgainInsteadOfDisappearing() throws {
        let automations = make()
        let job = try automations.schedule(title: "Report", prompt: "send the weekly report", at: clock, inMinutes: nil, everyMinutes: 0, reportTo: "42-3").get()
        failing = HarnessFailure("the agent restarted", retryable: true)
        automations.tick()
        let kept = try XCTUnwrap(automations.all.first { $0.id == job.id }, "the one-off is kept")
        XCTAssertEqual(kept.nextRun, clock.addingTimeInterval(Automations.oneOffRetryDelay))
        XCTAssertTrue(delivered.isEmpty, "no failure note for an interruption")
        clock += Automations.oneOffRetryDelay
        failing = nil
        reply = "Sent."
        automations.tick()
        XCTAssertTrue(automations.all.isEmpty, "done after it ran")
        XCTAssertEqual(prompts.count, 2)
    }

    func testARescheduleMadeDuringTheRunIsKept() throws {
        let automations = make()
        current = automations
        let job = try automations.schedule(title: "Check", prompt: "check and run again tomorrow", at: clock, inMinutes: nil, everyMinutes: 0, reportTo: "42-3").get()
        let later = clock.addingTimeInterval(86_400)
        during = { automations in
            _ = automations.update(id: job.id, at: later)
        }
        automations.tick()
        XCTAssertEqual(automations.all.first { $0.id == job.id }?.nextRun, later, "the agent's own reschedule isn't overwritten or deleted")
    }

    func testRescheduledJobDoesNotRunBeforeTheNewTime() throws {
        let automations = makeAsync()
        var queued: [() -> Void] = []
        automations.dispatch = { queued.append($0) }
        let job = try automations.schedule(title: "Digest", prompt: "First draft", at: clock, inMinutes: nil, everyMinutes: nil, reportTo: "42").get()
        automations.tick()
        XCTAssertEqual(queued.count, 1)

        let later = clock + 60
        _ = try automations.update(id: job.id, instructions: "Updated draft", at: later).get()
        queued.removeFirst()()
        XCTAssertTrue(prompts.isEmpty)
        XCTAssertEqual(automations.all.first?.runs, 0)
        XCTAssertEqual(automations.all.first?.nextRun, later)

        clock = later
        automations.tick()
        XCTAssertEqual(queued.count, 1)
        queued.removeFirst()()
        XCTAssertEqual(prompts.count, 1)
        XCTAssertTrue(prompts.last?.contains("Updated draft") == true)
        XCTAssertTrue(automations.all.isEmpty)
    }

    func testPausedAndRemovedWatchesAreSkippedBeforeReading() throws {
        let automations = makeAsync()
        var queued: [() -> Void] = []
        automations.dispatch = { queued.append($0) }
        let paused = try automations.watch(chat: "Team A", instructions: "Summarize updates", everyMinutes: nil, reportTo: "42").get()
        let removed = try automations.watch(chat: "Team B", instructions: "Summarize updates", everyMinutes: nil, reportTo: "42").get()
        automations.tick()
        XCTAssertEqual(queued.count, 2)
        XCTAssertTrue(automations.setPaused(id: paused.id, true))
        XCTAssertTrue(automations.remove(id: removed.id))
        queued.forEach { $0() }
        queued.removeAll()
        XCTAssertTrue(readAccounts.isEmpty)
        XCTAssertEqual(automations.all.first?.runs, 0)

        XCTAssertTrue(automations.setPaused(id: paused.id, false))
        automations.tick()
        XCTAssertEqual(queued.count, 1)
        queued.forEach { $0() }
        XCTAssertEqual(readAccounts, ["42"])
    }

    func testChangingChatDuringReadSkipsOldMessages() throws {
        let automations = make()
        messages = [message(10, "earlier")]
        let watch = try automations.watch(chat: "First", instructions: "Report updates", everyMinutes: 2, reportTo: "42").get()
        automations.tick()
        clock += 121
        messages.append(message(11, "old chat update"))
        reply = "Old report"
        duringRead = {
            _ = try? automations.update(id: watch.id, chat: "Second").get()
        }
        automations.tick()
        duringRead = nil
        XCTAssertTrue(prompts.isEmpty)
        XCTAssertTrue(delivered.isEmpty)
        XCTAssertEqual(automations.all.first?.chat, "Second")
        XCTAssertEqual(automations.all.first?.runs, 1)
        XCTAssertNil(automations.all.first?.lastSeen)

        messages = [message(1, "new chat baseline")]
        automations.tick()
        XCTAssertEqual(automations.all.first?.lastSeen, 1)
        XCTAssertTrue(prompts.isEmpty)
    }

    func testPausingDuringAnalysisKeepsUnreadMessages() throws {
        let automations = make()
        current = automations
        var reports: [String] = []
        automations.post = { _, text in reports.append(text) }
        messages = [message(10, "earlier")]
        let watch = try automations.watch(chat: "Team", instructions: "Report updates", everyMinutes: 2, reportTo: "42").get()
        automations.tick()
        clock += 121
        messages.append(message(11, "update"))
        reply = "First report"
        during = { XCTAssertTrue($0.setPaused(id: watch.id, true)) }
        automations.tick()
        XCTAssertEqual(prompts.count, 1)
        XCTAssertTrue(reports.isEmpty)
        XCTAssertEqual(automations.all.first?.lastSeen, 10)
        XCTAssertEqual(automations.all.first?.runs, 1)

        during = nil
        reply = "New report"
        XCTAssertTrue(automations.setPaused(id: watch.id, false))
        automations.tick()
        XCTAssertEqual(prompts.count, 2)
        XCTAssertEqual(reports.count, 1)
        XCTAssertTrue(reports.first?.contains("New report") == true)
        XCTAssertEqual(automations.all.first?.lastSeen, 11)
    }

    func testALongJobDoesNotHoldUpAWatchThatIsDue() throws {
        let gate = DispatchSemaphore(value: 0)
        let ran = expectation(description: "the watch ran")
        let lock = NSLock()
        var order: [String] = []
        let automations = Automations(url: nil, journal: Journal(url: nil), now: { [unowned self] in self.clock }, readMessages: { _, _ in
            .success(("Team", [["id": 1, "from": "Ann", "text": "hi"]]))
        }, run: { key, _ in
            if key.hasSuffix("-1") {
                lock.lock(); order.append("long started"); lock.unlock()
                gate.wait()
            }
            return .success("NOTHING")
        }, deliver: { _ in true })
        _ = try automations.schedule(title: "Long", prompt: "a long job", at: clock, inMinutes: nil, everyMinutes: 60, reportTo: "42-3").get()
        _ = try automations.watch(chat: "@team", instructions: "news", everyMinutes: 1, reportTo: "42-3").get()
        automations.onChange = {
            lock.lock()
            let watched = automations.all.contains { $0.kind == .watch && $0.lastRun != nil }
            lock.unlock()
            if watched {
                ran.fulfill()
                automations.onChange = nil
            }
        }
        automations.tick()
        wait(for: [ran], timeout: 3)
        gate.signal()
    }

    func testNotificationsGoThroughTheSavedOutboxWhenOneIsGiven() throws {
        let automations = make()
        var posted: [(String, String)] = []
        automations.post = { chat, text in
            posted.append((chat, text))
        }
        accepting = false
        _ = try automations.schedule(title: "Deploy", prompt: "check the deploy", at: clock, inMinutes: nil, everyMinutes: 60, reportTo: "42-3").get()
        reply = "Deploy is green."
        automations.tick()
        XCTAssertEqual(posted.map(\.0), ["42-3"], "the report survives a quit and waits for Telegram there")
        XCTAssertTrue(posted.first?.1.contains("Deploy is green.") ?? false)
        XCTAssertTrue(delivered.isEmpty)
    }

    func testOneOffScheduleRunsOnceAndRepeatsAdvance() throws {
        let automations = make()
        reply = "Time to stretch."
        _ = try automations.schedule(title: "Stretch", prompt: "Remind me to stretch", at: nil, inMinutes: 10, everyMinutes: nil, reportTo: "42").get()
        _ = try automations.schedule(title: "Digest", prompt: "Summarise unread", at: nil, inMinutes: nil, everyMinutes: 60, reportTo: "42").get()
        automations.tick()
        XCTAssertTrue(prompts.isEmpty)
        clock += 11 * 60
        automations.tick()
        XCTAssertEqual(prompts.count, 1)
        XCTAssertEqual(delivered.first?["text"] as? String, "⏰ **Stretch**\n\nTime to stretch.")
        XCTAssertEqual(automations.all.map(\.title), ["Digest"], "one-off jobs are removed after they run")
        clock += 3 * 3600
        reply = "NOTHING."
        automations.tick()
        XCTAssertEqual(prompts.count, 2, "missed repeats run once, not three times")
        XCTAssertTrue(prompts[1].contains("automation #2") && prompts[1].contains("remove_automation (id 2)"), "a waiting job can delete itself once it fires")
        XCTAssertEqual(delivered.count, 1, "NOTHING stays quiet")
        XCTAssertGreaterThan(automations.all[0].nextRun, clock)
    }

    func testValidationPauseRemoveAndPersistence() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("automations-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let automations = make(url: url)
        XCTAssertNotNil(failure(automations.watch(chat: " ", instructions: "", everyMinutes: nil, reportTo: "42")))
        XCTAssertNotNil(failure(automations.watch(chat: "@a", instructions: "", everyMinutes: nil, reportTo: nil)))
        XCTAssertNotNil(failure(automations.schedule(title: "x", prompt: "y", at: nil, inMinutes: nil, everyMinutes: nil, reportTo: "42")))
        XCTAssertNotNil(failure(automations.schedule(title: "x", prompt: "y", at: clock.addingTimeInterval(-3600), inMinutes: nil, everyMinutes: nil, reportTo: "42")))
        let watch = try automations.watch(chat: "@a", instructions: "", everyMinutes: 0, reportTo: "42").get()
        XCTAssertEqual(watch.everyMinutes, 1)
        XCTAssertTrue(automations.setPaused(id: watch.id, true))
        let reloaded = make(url: url)
        XCTAssertEqual(reloaded.all.first?.paused, true)
        XCTAssertEqual(reloaded.all.first?.chat, "@a")
        reloaded.tick()
        XCTAssertTrue(readAccounts.isEmpty, "paused watches don't run")
        XCTAssertTrue(reloaded.remove(id: watch.id))
        XCTAssertFalse(reloaded.remove(id: watch.id))
        XCTAssertTrue(make(url: url).all.isEmpty)
    }

    func testAnAutomationThatCannotBeSavedIsNotCreatedOrRun() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("automations.json")
        let automations = make(url: url)
        var changes = 0
        automations.onChange = { changes += 1 }

        XCTAssertThrowsError(try automations.schedule(title: "Ping", prompt: "Say done", at: clock, inMinutes: nil, everyMinutes: nil, reportTo: "42").get())
        XCTAssertTrue(automations.all.isEmpty)
        XCTAssertEqual(changes, 0)
        automations.tick()
        XCTAssertTrue(prompts.isEmpty)

        try FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let saved = try automations.schedule(title: "Ping", prompt: "Say done", at: clock, inMinutes: nil, everyMinutes: nil, reportTo: "42").get()
        XCTAssertEqual(make(url: url).all.map(\.id), [saved.id])
    }

    func testFailedChangesKeepSavedAutomationsAndCanBeRetried() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let url = root.appendingPathComponent("automations.json")
        let saved = root.appendingPathComponent("saved.json")
        let automations = make(url: url)
        let watch = try automations.watch(chat: "First", instructions: "Updates", everyMinutes: 5, reportTo: "42").get()
        messages = [message(10, "Seen")]
        automations.tick()
        let job = try automations.schedule(title: "Once", prompt: "Check", at: clock, inMinutes: nil, everyMinutes: nil, reportTo: "42").get()
        XCTAssertTrue(automations.setPaused(id: job.id, true))
        clock += 120
        let original = automations.all
        let server = ClientServer(socketURL: root.appendingPathComponent("unused"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), automations: automations)
        let tools = TaskToolHandler(tasks: nil, automations: automations, agents: nil, account: { _ in "42" })
        var changes = 0
        automations.onChange = { changes += 1 }

        try files.moveItem(at: url, to: saved)
        try files.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertThrowsError(try automations.update(id: watch.id, everyMinutes: 7, chat: "Second").get())
        XCTAssertEqual(server.command("/resume \(job.id)", chat: "42"), "couldn't save the automation")
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/pause", ["id": watch.id]).status, 422)
        let body = try JSONSerialization.data(withJSONObject: ["id": watch.id])
        XCTAssertEqual(tools.call("remove_automation", body: body).body["error"] as? String, "couldn't save the automation")
        XCTAssertEqual(automations.all, original)
        XCTAssertEqual(changes, 0)

        try files.removeItem(at: url)
        try files.moveItem(at: saved, to: url)
        XCTAssertEqual(make(url: url).all, original)
        XCTAssertTrue(automations.setPaused(id: job.id, false))
        XCTAssertTrue(automations.remove(id: watch.id))
        XCTAssertEqual(changes, 2)
        let reloaded = make(url: url)
        XCTAssertEqual(reloaded.all.map(\.id), [job.id])
        XCTAssertEqual(reloaded.all.first?.nextRun, clock)
        XCTAssertEqual(reloaded.all.first?.paused, false)
    }

    func testUndeliveredReportsWaitForTelegram() throws {
        let automations = make()
        accepting = false
        reply = "Done"
        _ = try automations.schedule(title: "Ping", prompt: "Say done", at: nil, inMinutes: 0, everyMinutes: nil, reportTo: "42").get()
        automations.tick()
        XCTAssertTrue(delivered.isEmpty)
        accepting = true
        automations.tick()
        XCTAssertEqual(delivered.count, 1)
    }

    func testSilentReplies() {
        XCTAssertTrue(Automations.isSilent("NOTHING"))
        XCTAssertTrue(Automations.isSilent(" nothing. "))
        XCTAssertTrue(Automations.isSilent(""))
        XCTAssertTrue(Automations.isSilent("NO_REPLY"))
        XCTAssertTrue(Automations.isSilent(" `NO_REPLY` "))
        XCTAssertFalse(Automations.isSilent("Nothing urgent, but Anna asked about lunch"))
        XCTAssertEqual(Automations.account("42-3"), "42")
        XCTAssertEqual(Automations.account("42"), "42")
        XCTAssertEqual(Automations.account(TelegramBotRunner.chat), TelegramBotRunner.chat)
        XCTAssertEqual(Automations.account(TelegramBotRunner.inlineChat), TelegramBotRunner.chat)
        XCTAssertEqual(Automations.account(TelegramBotRunner.singleUseChat()), TelegramBotRunner.chat)
    }

    func testToolsAreListed() {
        let names = Set(ToolCatalog.tasks.tools.compactMap { $0["name"] as? String })
        XCTAssertTrue(names.isSuperset(of: ["watch_chat", "schedule_task", "list_automations", "remove_automation", "pause_automation"]))
    }

    func testAutomationListPreservesActiveAndPausedDates() throws {
        let automations = make()
        _ = try automations.schedule(title: "First", prompt: "Check", at: nil, inMinutes: 5, everyMinutes: nil, reportTo: "42-1").get()
        let second = try automations.schedule(title: "Second", prompt: "Check", at: nil, inMinutes: 10, everyMinutes: nil, reportTo: "42-2").get()
        XCTAssertTrue(automations.setPaused(id: second.id, true))
        let handler = TaskToolHandler(tasks: nil, automations: automations, agents: nil, account: { _ in "42-3" })
        let reply = handler.call("list_automations", body: Data("{}".utf8))
        let result = try XCTUnwrap(reply.body["result"] as? [String: Any])
        let rows = try XCTUnwrap(result["automations"] as? [[String: Any]])
        XCTAssertEqual(rows as NSArray, automations.all.map(\.json) as NSArray)
        XCTAssertNotNil(ISO8601DateFormatter().date(from: try XCTUnwrap(result["now"] as? String)))
    }

    func testWatchChatKeepsTheTitleItWasGiven() {
        let automations = make()
        let handler = TaskToolHandler(tasks: nil, automations: automations, agents: nil, account: { _ in "42-3" })
        let call: ([String: Any]) -> Bool = { body in
            handler.call("watch_chat", body: try! JSONSerialization.data(withJSONObject: body)).body["ok"] as? Bool ?? false
        }
        XCTAssertTrue(call(["chat": "me", "title": " TH-watch-test ", "instructions": "x"]))
        XCTAssertEqual(automations.all.last?.title, "TH-watch-test")
        XCTAssertEqual(automations.all.last?.chat, "me")
        XCTAssertTrue(call(["chat": "@design"]))
        XCTAssertEqual(automations.all.last?.title, "@design", "without a title the watch is named after the chat")
        let schema = ToolCatalog.tasks.tools.first { $0["name"] as? String == "watch_chat" }
        let properties = (schema?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
        XCTAssertNotNil(properties?["title"])
    }

    private func failure(_ result: Result<Automation, HarnessFailure>) -> HarnessFailure? {
        if case let .failure(error) = result { return error }
        return nil
    }
}
