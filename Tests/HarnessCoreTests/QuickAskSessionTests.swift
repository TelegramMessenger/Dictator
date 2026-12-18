import XCTest
@testable import HarnessCore

final class QuickAskSessionTests: XCTestCase {
    private let ms = DictationClock.millisecond
    private let t0 = 10 * DictationClock.second
    private let plan = DictationEnginePlan(choice: .automatic, primary: .speechTranscriber, locale: "en-US", fallback: .whisper)
    private let loud = DictationClipStats(samples: 16_000, loudestDBFS: -20)

    func testQuestionUsesOnlyTheHoldAndNeverTypesOrPreparesAnInsertion() {
        var machine = DictationSessionMachine(plan: plan)
        let start = machine.handle(.gesture(.startQuickAsk, at: t0))
        XCTAssertEqual(start.prefix(2), [.beginQuestion(session: 1), .beginClip(session: 1, from: t0)])
        XCTAssertFalse(start.contains(.snapshotTarget(session: 1)))
        let promoted = machine.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms))
        XCTAssertFalse(promoted.contains(.beginRecognizer(session: 1, engine: .speechTranscriber)))
        let partial = DictationSessionEvent.transcript(session: 1, update: DictationTranscriptUpdate(committed: "private", volatile: "question"))
        XCTAssertTrue(machine.handle(partial).isEmpty)
        let release = t0 + 900 * ms
        let finish = machine.handle(.gesture(.finish, at: release))
        XCTAssertTrue(finish.contains(.captureTail(session: 1, through: release, deadline: release + 100 * ms)))
        XCTAssertEqual(machine.handle(.captured(session: 1, clip: loud)), [.indicator(.submitted(job: 1)), .finishRecognizer(job: 1)])
        XCTAssertTrue(machine.handle(partial).isEmpty)
        let answer = DictationSessionEvent.recognized(job: 1, engine: .speechTranscriber, result: .success("  Question?  "))
        XCTAssertEqual(machine.handle(answer), [
            .releaseClip(job: 1), .indicator(.jobCompleted(job: 1)), .ask(job: 1, text: "Question?"), .report(job: 1, outcome: .asked)
        ])
        XCTAssertTrue(machine.handle(answer).isEmpty)
        XCTAssertTrue(machine.isIdle)
    }

    func testShortOrCancelledQuestionsNeverSubmitEvenIfCallbacksAreLate() {
        for release in [0, 1, 2] {
            var machine = DictationSessionMachine(plan: plan)
            _ = machine.handle(.gesture(.startQuickAsk, at: t0))
            _ = machine.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms))
            if release == 2 { _ = machine.handle(.gesture(.finish, at: t0 + 800 * ms)) }
            var effects = release == 0 ? machine.handle(.gesture(.finish, at: t0 + 299 * ms)) : machine.handle(.gesture(.cancelShortcut, at: t0 + 810 * ms))
            effects += machine.handle(.captured(session: 1, clip: loud))
            XCTAssertTrue(effects.contains(.discardClip(session: 1)))
            XCTAssertFalse(effects.contains(.finishRecognizer(job: 1)))
            XCTAssertTrue(machine.handle(.recognized(job: 1, engine: .speechTranscriber, result: .success("late"))).isEmpty)
            XCTAssertTrue(machine.isIdle)
        }
    }

    func testDeferredQuestionKeepsItsDestinationWithoutBlockingOrderedDictations() {
        var machine = DictationSessionMachine(plan: plan)
        _ = machine.handle(.gesture(.start, at: t0))
        _ = machine.handle(.gesture(.finish, at: t0 + 900 * ms))
        XCTAssertTrue(machine.handle(.gesture(.startQuickAsk, at: t0 + 950 * ms)).isEmpty)
        let next = machine.handle(.captured(session: 1, clip: loud))
        XCTAssertTrue(next.contains(.beginQuestion(session: 2)))
        XCTAssertFalse(next.contains(.snapshotTarget(session: 2)))
        _ = machine.handle(.gesture(.finish, at: t0 + 1_500 * ms))
        _ = machine.handle(.captured(session: 2, clip: loud))
        _ = machine.handle(.gesture(.start, at: t0 + 1_600 * ms))
        _ = machine.handle(.gesture(.finish, at: t0 + 2_100 * ms))
        _ = machine.handle(.captured(session: 3, clip: loud))
        XCTAssertTrue(machine.handle(.recognized(job: 3, engine: .speechTranscriber, result: .success("third"))).isEmpty)
        XCTAssertEqual(machine.handle(.recognized(job: 2, engine: .speechTranscriber, result: .failure(.timedOut))), [.rerun(job: 2, engine: .whisper)])
        XCTAssertEqual(machine.handle(.recognized(job: 1, engine: .speechTranscriber, result: .success("first"))), [
            .releaseClip(job: 1), .insert(job: 1, text: "first"), .releaseClip(job: 3), .insert(job: 3, text: "third")
        ])
        XCTAssertTrue(machine.handle(.recognized(job: 2, engine: .speechTranscriber, result: .success("stale"))).isEmpty)
        XCTAssertEqual(machine.handle(.recognized(job: 2, engine: .whisper, result: .success("second"))), [
            .releaseClip(job: 2), .indicator(.jobCompleted(job: 2)), .ask(job: 2, text: "second"), .report(job: 2, outcome: .asked)
        ])
    }

    func testPendingQuestionDoesNotPreventTheNextDictationFromCapturingItsOwnTarget() {
        var machine = DictationSessionMachine(plan: plan)
        _ = machine.handle(.gesture(.startQuickAsk, at: t0))
        _ = machine.handle(.gesture(.finish, at: t0 + 500 * ms))
        _ = machine.handle(.gesture(.start, at: t0 + 520 * ms))
        let effects = machine.handle(.captured(session: 1, clip: loud))
        XCTAssertTrue(effects.contains(.snapshotTarget(session: 2)))
        XCTAssertEqual(machine.capture?.isQuickAsk, false)
        XCTAssertEqual(machine.jobs.first?.isQuickAsk, true)
    }

    func testOnlyFinalizedQuestionSamplesReachEitherRecognizerOrTheModel() {
        let start = t0
        let primary = DictationSessionDriverTests.FakeRecognizer(kind: .speechTranscriber, reply: .failure(.timedOut))
        let backup = DictationSessionDriverTests.FakeRecognizer(kind: .whisper, reply: .success("question"))
        let asked = expectation(description: "Question from the fallback recognizer")
        var recognizerIDs: [UInt64] = []
        var dependencies = DictationSessionDependencies(
            now: { start + DictationClock.second },
            locale: { Locale(identifier: "en-US") },
            makeRecognizer: { id, kind in
                recognizerIDs.append(id)
                return kind == .whisper ? backup : primary
            },
            snapshotTarget: { _ in XCTFail("Prepared a paste") },
            insert: { _, _, _ in XCTFail("Typed a question") }
        )
        dependencies.transcript = { _, _ in XCTFail("Typed a partial question") }
        dependencies.captured = { _, _ in XCTFail("Saved question audio in diagnostics") }
        dependencies.ask = { id, question in
            XCTAssertEqual(id, 1)
            XCTAssertEqual(question, "question")
            asked.fulfill()
        }
        let driver = DictationSessionDriver(machine: DictationSessionMachine(plan: plan), dependencies: dependencies)
        let outside = [Float](repeating: 0.9, count: 1_600)
        let speech: [Float] = (0..<16_000).map { $0.isMultiple(of: 2) ? 0.2 : -0.2 }
        driver.ingest(outside, at: start - 200 * ms)
        driver.gesture(.startQuickAsk, at: start)
        driver.queue.sync { driver.handle(.timer(.intentional, session: 1, at: start + 300 * ms)) }
        driver.ingest(outside + Array(speech.prefix(15_040)), at: start - 100 * ms)
        driver.queue.sync { XCTAssertTrue(recognizerIDs.isEmpty) }
        driver.gesture(.finish, at: start + 1_000 * ms)
        driver.ingest(Array(speech.suffix(960)) + outside, at: start + 940 * ms)
        wait(for: [asked], timeout: 5)
        driver.queue.sync {
            XCTAssertEqual(recognizerIDs, [1, 1])
            XCTAssertTrue(driver.machine.isIdle)
        }
        XCTAssertEqual(primary.received, speech)
        XCTAssertEqual(backup.received, speech)
    }

    func testWarmPreRollCannotReplayACompletedOrCancelledQuestion() {
        let end = t0 + DictationClock.second
        let speech: [Float] = (0..<16_000).map { $0.isMultiple(of: 2) ? 0.2 : -0.2 }
        for action in [DictationGestureAction.finish, .cancelShortcut] {
            var clips: [UInt64: [Float]] = [:]
            var dependencies = DictationSessionDependencies(
                now: { end }, locale: { Locale(identifier: "en-US") }, makeRecognizer: { _, _ in nil },
                insert: { _, _, _ in XCTFail("Unexpected insert") }
            )
            dependencies.captured = { clips[$0] = $1 }
            let driver = DictationSessionDriver(machine: DictationSessionMachine(plan: plan), dependencies: dependencies)
            driver.gesture(.startQuickAsk, at: t0)
            driver.ingest(speech, at: t0)
            driver.gesture(action, at: end)
            driver.gesture(.start, at: end + 100 * ms)
            driver.ingest([Float](repeating: 0, count: 16_000), at: end)
            driver.gesture(.finish, at: end + 800 * ms)
            driver.queue.sync {
                XCTAssertEqual(clips.keys.sorted(), [2])
                XCTAssertEqual(clips[2]?.count, 16_000)
                XCTAssertEqual(clips[2]?.allSatisfy { $0 == 0 }, true)
            }
        }
    }
}
