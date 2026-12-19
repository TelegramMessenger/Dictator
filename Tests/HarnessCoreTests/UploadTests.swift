import XCTest
@testable import HarnessCore

final class UploadTests: XCTestCase {
    func testStoreKeepsUploadsUntilTheyExpire() {
        let store = UploadStore(lifetime: 60)
        let start = Date()
        let upload = store.add(name: "../../etc/report.pdf", mimeType: "application/pdf", data: Data([1, 2, 3]), now: start)
        XCTAssertEqual(upload.name, "report.pdf")
        XCTAssertTrue(upload.id.hasPrefix("up_"))
        XCTAssertEqual(store.upload(id: upload.id, now: start)?.data, Data([1, 2, 3]))
        XCTAssertNotNil(store.upload(id: upload.id, now: start.addingTimeInterval(60)))
        XCTAssertNil(store.upload(id: upload.id, now: start.addingTimeInterval(61)))
    }

    func testIdleStoreDropsExpiredUploadsWithoutANewAdd() {
        let store = UploadStore(lifetime: 0.5)
        let start = Date()
        let later = store.add(name: "later", mimeType: "", data: Data([1]), now: start.addingTimeInterval(60)).id
        let first = store.add(name: "first", mimeType: "", data: Data([2]), now: start).id

        let removed = NSPredicate { _, _ in store.upload(id: first, now: start) == nil }
        expectation(for: removed, evaluatedWith: store)
        waitForExpectations(timeout: 3)
        XCTAssertNotNil(store.upload(id: later, now: start.addingTimeInterval(60)))
    }

    func testPendingExpiryDoesNotKeepTheStoreAlive() {
        weak var owner: UploadStore?
        autoreleasepool {
            let store = UploadStore()
            owner = store
            store.add(name: "sample", mimeType: "", data: Data([1]))
        }
        XCTAssertNil(owner)
    }

    func testStoreDropsOldestOverCapacity() {
        let store = UploadStore(capacity: 10)
        let first = store.add(name: "a", mimeType: "", data: Data(count: 8))
        let second = store.add(name: "b", mimeType: "", data: Data(count: 8))
        XCTAssertNil(store.upload(id: first.id))
        XCTAssertEqual(store.upload(id: second.id)?.mimeType, "application/octet-stream")
    }

    func testHiddenNamesAreRenamed() {
        XCTAssertEqual(UploadStore.fileName(".bashrc"), "file.bashrc")
        XCTAssertEqual(UploadStore.fileName(""), "file")
    }

    func testAttachmentNamesDropBidirectionalControls() {
        let controls = "\u{061C}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"
        let store = UploadStore()
        for control in controls.unicodeScalars {
            let upload = store.add(name: "notes\(control).txt", mimeType: "text/plain", data: Data())
            XCTAssertEqual(upload.name, "notes.txt")
        }
        XCTAssertEqual(UploadStore.fileName(controls), "file")
        XCTAssertEqual(UploadStore.fileName("\u{2067} .notes"), "file.notes")
    }

    func testAttachmentNamesPreserveMultilingualTextAndEmoji() {
        for name in ["ملخص.txt", "סיכום.txt", "cafe\u{301}.txt", "👩\u{200D}💻.txt"] {
            XCTAssertEqual(Array(UploadStore.fileName(name).utf8), Array(name.utf8))
        }
    }

    func testParseValidatesFiles() {
        XCTAssertEqual(try UploadStore.parse(nil).get().count, 0)
        let files = try? UploadStore.parse([["name": "a.txt", "mime_type": "text/plain", "data": Data("hi".utf8).base64EncodedString()]]).get()
        XCTAssertEqual(files?.first?.data, Data("hi".utf8))
        XCTAssertNotNil(UploadStore.parse([["name": "a", "data": "%%%"]]).failureMessage)
        XCTAssertNotNil(UploadStore.parse("nope").failureMessage)
    }

    func testErrorsIdentifyTheFileAndReasonInTheClientLanguage() throws {
        let first = ["name": "small.png", "data": "AA=="]
        let invalid = ["name": "/tmp/снимок.jpg", "data": "%%%"]
        let result = UploadStore.parse([first, invalid], language: "ru")
        guard case let .failure(error) = result else { return XCTFail("Expected invalid base64") }
        XCTAssertEqual(error.localizedMessage, "«снимок.jpg» — " + CoreL10n.string("diagnostic.fileTransfer.expected.base64", language: "ru"))
        XCTAssertFalse(error.retryable)

        let missing = UploadStore.parse([first, [:]], language: "es")
        guard case let .failure(error) = missing else { return XCTFail("Expected missing data") }
        XCTAssertEqual(error.localizedMessage, "«#2» — el adjunto no contiene datos")
        XCTAssertFalse(error.retryable)
    }

    func testNoteListsIdsAndTool() {
        let upload = UploadStore().add(name: "photo.jpg", mimeType: "image/jpeg", data: Data(count: 2048))
        let note = UploadStore.note([upload])
        XCTAssertTrue(note.contains(upload.id))
        XCTAssertTrue(note.contains("open_attachment"))
        XCTAssertTrue(note.contains("leave region out"), "an empty region makes vision_analyze fail")
    }

    func testNoteLetsMacVisionAnswerOnlyWhenItSawSomething() {
        let upload = UploadStore().add(name: "card.png", mimeType: "image/png", data: Data(count: 2048))
        let plain = UploadStore.note([upload])
        XCTAssertFalse(plain.contains("without opening the file"))
        XCTAssertTrue(plain.contains("mcp__media__analyze_image"))
        let seen = UploadStore.note([upload], briefs: [upload.id: "text: \"HARNESS 4217\""])
        XCTAssertTrue(seen.contains("answer from it without opening the file"))
        XCTAssertTrue(seen.contains("Mac Vision: text: \"HARNESS 4217\""))
        XCTAssertTrue(seen.contains(MediaAnalyzer.cutMark.trimmingCharacters(in: .whitespaces)), "the note names the mark a cut-short text ends with")
    }

    func testAgentGuidanceDoesNotContradictItself() {
        let soul = GuestFiles.soul(config: .default)
        XCTAssertTrue(soul.contains("mcp__tasks__set_timer"))
        XCTAssertTrue(soul.contains("never needs a skill"))
        XCTAssertEqual(soul.components(separatedBy: "Memory can be out of date").count, 2)
        XCTAssertFalse(soul.contains("Before answering anything personal or about the past, recall."))
        XCTAssertFalse(GuestSkills.followUps.contains("Use for \"what did I miss\""))
        XCTAssertFalse(GuestSkills.telegramScreen.contains("Say in one line what you are about to do"))
    }

    func testNoteTellsHowToHearAudio() {
        let upload = UploadStore().add(name: "Niko B - Why's this dealer.mp3", mimeType: "audio/mpeg", data: Data(count: 4096))
        let note = UploadStore.note([upload])
        XCTAssertTrue(note.contains(upload.id))
        XCTAssertTrue(note.contains("transcribe_audio"))
        XCTAssertTrue(note.contains("audio/mpeg"))
        XCTAssertFalse(UploadStore.note([UploadStore().add(name: "a.txt", mimeType: "text/plain", data: Data("x".utf8))]).contains("transcribe_audio"))
    }

    func testGuestKeepsBothAttachmentsWhenNamesCollide() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let module = directory.appendingPathComponent("harness_mcp.py")
        try GuestFiles.harnessMCP.write(to: module, atomically: true, encoding: .utf8)
        let script = #"""
        import base64, io, json, os, runpy, sys
        from pathlib import Path
        from unittest.mock import patch

        root = Path(sys.argv[1]).parent
        os.environ["HOME"] = str(root)
        guest = runpy.run_path(sys.argv[1])
        original = open

        def competing_writer(path, mode):
            if Path(path).name == "report.pdf":
                Path(path).write_bytes(b"first")
            return original(path, mode)

        def attachment(name):
            result = {"name": name, "bytes": 6, "mime_type": "application/pdf", "data": base64.b64encode(b"second").decode()}
            with patch("urllib.request.urlopen", return_value=io.BytesIO(json.dumps({"result": result}).encode())):
                ok, text = guest["open_attachment"]({"id": "up_sample"})
            info = json.loads(text)
            assert ok and info["name"] == name and info["bytes"] == 6 and "data" not in info
            return Path(info["path"])

        with patch("builtins.open", side_effect=competing_writer):
            saved = attachment("report.pdf")
        assert saved == root / "uploads" / "report-1.pdf"
        assert saved.read_bytes() == b"second"
        assert (saved.parent / "report.pdf").read_bytes() == b"first"

        limit = os.pathconf(root, "PC_NAME_MAX")
        for name in ("a" * (limit - 4) + ".pdf", "資料" * 50 + ".pdf"):
            first = attachment(name)
            other = attachment(name)
            assert first != other and other.name.endswith("-1.pdf")
            assert first.read_bytes() == other.read_bytes() == b"second"
            assert max(len(first.name.encode()), len(other.name.encode())) <= limit
        """#
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-c", script, module.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testBridgeListsAttachmentTool() {
        XCTAssertTrue(ToolCatalog.telegram.tools.contains { $0["name"] as? String == "open_attachment" })
        XCTAssertTrue(GuestFiles.harnessMCP.contains("def open_attachment"))
    }
}

private extension Result {
    var failureMessage: Failure? {
        if case let .failure(error) = self { return error }
        return nil
    }
}
