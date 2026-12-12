import Foundation
import XCTest
@testable import HarnessCore

final class BackgroundTranscriptTests: XCTestCase {
    private func taskFile() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root.appendingPathComponent("tasks.json")
    }

    private func taskStore(at url: URL, link: AgentLink? = nil) -> BackgroundTasks {
        BackgroundTasks(url: url, journal: Journal(url: nil), link: { link }, isAppConnected: { true }, deliver: { _ in true })
    }

    func testStreamedTextLimitCountsCharactersBeforeAppendingEachChunk() {
        let start = Date(timeIntervalSince1970: 1000)
        for (character, chunk) in [("a", "b"), ("é", "bc")] {
            var entries: [BackgroundTask.Entry] = []
            let prefix = String(repeating: character, count: BackgroundTask.maxEntryText - 1)
            BackgroundTask.record(text: prefix, into: &entries, now: start)
            BackgroundTask.record(text: chunk, into: &entries, now: start.addingTimeInterval(1))
            BackgroundTask.record(text: "d", into: &entries, now: start.addingTimeInterval(2))

            XCTAssertEqual(entries.count, 1)
            XCTAssertEqual(entries.first?.text, prefix + chunk)
            XCTAssertEqual(entries.first?.ended, start.addingTimeInterval(2))
        }
    }

    func testProgressKeepsPreviouslyReturnedSnapshotsAndPersistsTheLatestTranscript() throws {
        let url = taskFile()
        let tasks = taskStore(at: url)
        let task = tasks.track(title: "Build sample", prompt: "Assemble the fixture", chat: "fixture", source: "", session: "fixture", stop: {})
        XCTAssertNil(task.transcript)

        tasks.noteTracked(task.id, step: ["type": "tool", "id": "sample", "tool": "preview", "status": "running", "label": "Compile"])
        let snapshot = try XCTUnwrap(tasks.task(id: task.id)?.transcript)
        tasks.noteTracked(task.id, step: ["type": "tool_io", "id": "sample", "output": "Completed sample"])
        tasks.noteTracked(task.id, step: ["type": "tool", "id": "sample", "status": "completed"])
        let latest = try XCTUnwrap(tasks.task(id: task.id)?.transcript)
        XCTAssertEqual(latest.count, 1)
        XCTAssertEqual(latest.first?.output, "Completed sample")
        XCTAssertNotNil(latest.first?.ended)
        XCTAssertNil(snapshot.first?.output)
        XCTAssertNil(snapshot.first?.ended)

        tasks.finishTracked(task.id, result: "Done", failed: false)
        tasks.noteTracked(task.id, step: ["type": "status", "text": "Late update"])
        let reloaded = taskStore(at: url)
        XCTAssertEqual(reloaded.task(id: task.id)?.transcript, latest)
        XCTAssertEqual(reloaded.task(id: task.id)?.status, .finished)
    }

    func testProgressDoesNotRewriteAnUnchangedTaskFile() throws {
        let url = taskFile()
        let tasks = taskStore(at: url)
        let task = tasks.track(title: "Build", prompt: "Build sample", chat: "fixture", source: "", session: "fixture", stop: {})
        tasks.noteTracked(task.id, step: ["type": "tool", "id": "build", "status": "running"])
        tasks.flushSave()
        let saved = tasks.writes

        tasks.noteTracked(task.id, step: ["type": "tool", "id": "build", "status": "running"])
        tasks.flushSave()
        for index in 1...10 {
            tasks.noteTracked(task.id, step: ["type": "tool_progress", "id": "build", "text": "Step \(index)"])
            tasks.flushSave()
        }
        XCTAssertEqual(tasks.writes, saved)
        tasks.noteTracked(task.id, step: ["type": "tool_io", "id": "build", "output": "Done"])
        tasks.noteTracked(task.id, step: ["type": "tool", "id": "build", "status": "completed"])
        tasks.flushSave()
        XCTAssertEqual(tasks.writes, saved + 1)

        let reloaded = taskStore(at: url)
        let entry = try XCTUnwrap(reloaded.task(id: task.id)?.transcript?.first)
        XCTAssertEqual(entry.output, "Done")
        XCTAssertNotNil(entry.ended)
    }

    func testProgressRetriesAFailedTranscriptSave() throws {
        let url = taskFile()
        let tasks = taskStore(at: url)
        let task = tasks.track(title: "Build", prompt: "Build sample", chat: "fixture", source: "", session: "fixture", stop: {})
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        tasks.noteTracked(task.id, step: ["type": "status", "text": "Building"])
        tasks.flushSave()
        try FileManager.default.removeItem(at: url)

        tasks.noteTracked(task.id, step: ["type": "tool_progress", "text": "Halfway"])
        tasks.flushSave()
        XCTAssertEqual(taskStore(at: url).task(id: task.id)?.transcript?.first?.text, "Building")
    }

    func testProgressAlsoSavesAnotherTasksPendingText() throws {
        let url = taskFile()
        let fixture = FakeHermes()
        let resume = DispatchSemaphore(value: 0)
        fixture.breaksOff = { _ in resume }
        fixture.events = { _ in "data: {\"choices\":[{\"delta\":{\"content\":\"Partial draft\"}}]}\n\n" }
        defer { resume.signal() }
        let link = AgentLink(apiKey: "", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: fixture.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let tasks = taskStore(at: url, link: link)
        let first = tasks.track(title: "Build", prompt: "Build sample", chat: "build", source: "", session: "build", stop: {})
        tasks.noteTracked(first.id, step: ["type": "tool", "id": "build", "status": "running"])
        let second = try tasks.start(title: "Write", prompt: "Write sample", chat: "write").get()
        defer { _ = tasks.stop(id: second.id) }
        let deadline = Date().addingTimeInterval(5)
        while tasks.task(id: second.id)?.transcript?.last?.text != "Partial draft", Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertEqual(tasks.task(id: second.id)?.transcript?.last?.text, "Partial draft")
        func savedText() -> String? {
            taskStore(at: url).task(id: second.id)?.transcript?.last?.text
        }
        XCTAssertNil(savedText())
        tasks.noteTracked(first.id, step: ["type": "tool_progress", "id": "build", "text": "Building"])
        tasks.flushSave()
        XCTAssertEqual(savedText(), "Partial draft")
    }
}
