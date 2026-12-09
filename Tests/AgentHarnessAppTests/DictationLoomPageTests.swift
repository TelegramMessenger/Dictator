import AppKit
@testable import HarnessCore
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp

@MainActor
final class DictationLoomPageTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictation-loom-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        try super.tearDownWithError()
    }

    private func makeStore() -> DictationSettingsStore {
        let url = tempDirectory.appendingPathComponent("dictation-\(UUID().uuidString).json")
        return DictationSettingsStore(url: url)
    }

    private func previewState(named name: String) throws -> HarnessController.PreviewState {
        try XCTUnwrap(SettingsPagesTests.states.first { $0.0 == name }?.1, "Missing preview state \(name)")
    }

    private func recordField(_ field: String, in record: Value) -> Value? {
        guard case let .record(fields) = record else { return nil }
        return fields[field]
    }

    func testDictationDocumentCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "dictation")
        XCTAssertFalse(document.nodes.isEmpty)

        let slotNames = Set(document.state.map(\.name))
        let expected: Set<String> = [
            "enabled",
            "showsSetup",
            "showsReopen",
            "permissions",
            "shortcutSubtitle",
            "shortcutCapsText",
            "shortcutButtonTitle",
            "shortcutButtonEnabled",
            "shortcutRecording",
            "showsShortcutSide",
            "shortcutSideSubtitle",
            "shortcutSideTitles",
            "shortcutSideIndex",
            "shortcutModeSubtitle",
            "shortcutModeTitle",
            "showsCancelShortcut",
            "cancelSubtitle",
            "cancelCapsText",
            "cancelButtonTitle",
            "cancelButtonEnabled",
            "cancelRecording",
            "showsCancelDefault",
            "engineSubtitle",
            "engineTitle",
            "languageTitle",
            "whisperSubtitle",
            "whisperMode",
            "whisperButtonTitle",
            "whisperButtonEnabled",
            "tinySubtitle",
            "tinyMode",
            "tinyButtonTitle",
            "tinyButtonEnabled",
            "installs",
            "showsLog",
            "cleanUp",
            "cleanUpSubtitle",
            "moreOptions",
            "microphoneTitle",
            "avoidBluetoothMicrophone",
            "releaseMicrophoneWhileIdle",
            "sounds",
            "soundVolume",
            "muteOtherAudio",
            "hudPositionTitle",
            "showsHudPlacement",
            "hudPlacementTitle",
            "processingLookTitle",
            "typeAsYouSpeak",
            "restoreClipboard",
            "copyOnly",
            "vocabulary",
            "vocabularySubtitle",
            "showsImport",
            "importRows",
            "importSubtitle",
            "showsHarvest",
            "harvestRows",
            "harvestUnrecognized",
            "harvestCanCollect",
            "harvestStartEnabled",
            "harvestAddEnabled",
            "harvestBusy",
            "harvestNote",
            "refineShown",
            "refineOn",
            "refineEnabled",
            "refineNote"
        ]
        XCTAssertTrue(expected.isSubset(of: slotNames))
    }

    func testVocabularyFieldSavesAfterPauseAndShowsRejected() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let file = store.url.deletingLastPathComponent().appendingPathComponent("vocabulary.json")
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        page.handle(event: "setVocabulary", args: [.string("A -> B\n-> ")])
        let first = try XCTUnwrap(page.state.vocabularyPending)
        page.handle(event: "setVocabulary", args: [.string("A -> B\n-> F")])
        XCTAssertTrue(first.isCancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let pending = try XCTUnwrap(page.state.vocabularyPending)
        XCTAssertFalse(pending.isCancelled)
        page.flushVocabulary()
        XCTAssertTrue(pending.isCancelled)
        XCTAssertNil(page.state.vocabularyPending)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let terms = try XCTUnwrap(object["terms"] as? [[String: Any]])
        XCTAssertEqual(terms.count, 1)
        XCTAssertEqual(terms.first?["written"] as? String, "B")
        XCTAssertEqual(terms.first?["heard"] as? [String], ["A"])
        let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        XCTAssertFalse(text.contains("-> F"))
        guard case let .string(subtitle)? = page.makeState()["vocabularySubtitle"] else {
            return XCTFail("Expected vocabularySubtitle")
        }
        XCTAssertTrue(subtitle.contains("-> F"), subtitle)
    }

    func testVocabularyCardHasTitleAndExplanationAboveTheField() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let page = DictationLoomPage(controller: controller, store: makeStore(), invalidate: {})
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        var order: [String] = []
        func walk(_ element: Element) {
            if !element.style.id.isEmpty {
                order.append(element.style.id)
            }
            element.children.forEach(walk)
        }
        walk(view.loomView.runtime.root)
        let header = try XCTUnwrap(order.firstIndex(of: "vocabulary-header"), "\(order)")
        let field = try XCTUnwrap(order.firstIndex(of: "dictation-vocabulary"), "\(order)")
        XCTAssertLessThan(header, field)

        var texts: [String] = []
        func collect(_ element: Element) {
            if !element.style.text.isEmpty {
                texts.append(element.style.text)
            }
            element.children.forEach(collect)
        }
        collect(try XCTUnwrap(view.loomView.element(id: "vocabulary-header")))
        let title = L10n.tr("dictationPage.vocabulary.title")
        let about = L10n.tr("dictationPage.vocabulary.about")
        XCTAssertNotEqual(about, "dictationPage.vocabulary.about")
        XCTAssertEqual(texts, [title, about])
    }

    func testVocabularyWriteSurvivesLeavingThePage() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let state = DictationPageState()
        let file = store.url.deletingLastPathComponent().appendingPathComponent("vocabulary.json")
        weak var released: DictationLoomPage?
        autoreleasepool {
            let page = DictationLoomPage(controller: controller, state: state, store: store, invalidate: {})
            released = page
            page.handle(event: "setVocabulary", args: [.string("клод -> Claude")])
        }
        XCTAssertNil(released)
        let deadline = Date().addingTimeInterval(3)
        while !FileManager.default.fileExists(atPath: file.path), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let terms = try XCTUnwrap(object["terms"] as? [[String: Any]])
        XCTAssertEqual(terms.first?["written"] as? String, "Claude")
        XCTAssertNil(state.vocabularyPending)
    }

    func testFlushFromANewPageWritesWhatTheOldPageLeft() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let state = DictationPageState()
        let file = store.url.deletingLastPathComponent().appendingPathComponent("vocabulary.json")
        var first: DictationLoomPage? = DictationLoomPage(controller: controller, state: state, store: store, invalidate: {})
        first?.handle(event: "setVocabulary", args: [.string("гит -> git")])
        first = nil
        let second = DictationLoomPage(controller: controller, state: state, store: store, invalidate: {})
        second.flushVocabulary()
        XCTAssertNil(state.vocabularyPending)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let terms = try XCTUnwrap(object["terms"] as? [[String: Any]])
        XCTAssertEqual(terms.first?["written"] as? String, "git")
    }

    func testImportPreviewAddsCheckedRows() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let file = store.url.deletingLastPathComponent().appendingPathComponent("vocabulary.json")
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        func candidate(_ written: String, heard: [String] = [], origin: String, checked: Bool = true, reason: String? = nil) -> DictationImportCandidate {
            DictationImportCandidate(
                term: DictationTerm(written: written, heard: heard, source: DictationTerm.imported, added: nil),
                origin: origin,
                checked: checked,
                reason: reason
            )
        }
        let found = [
            candidate("Lanivor", origin: "Handy"),
            candidate("git", heard: ["гит"], origin: "Wispr Flow", checked: false, reason: DictationVocabularyImport.learned),
            candidate("Two words, here.", origin: "Handy"),
            candidate("a->b", origin: "Handy")
        ]
        var reads = 0
        page.readImport = { done in
            reads += 1
            done(found, nil)
        }
        func slots() -> (shows: Bool, rows: [Value], subtitle: String) {
            let state = page.makeState()
            guard case let .bool(shows)? = state["showsImport"], case let .list(rows)? = state["importRows"], case let .string(subtitle)? = state["importSubtitle"] else {
                XCTFail("Expected the import slots")
                return (false, [], "")
            }
            return (shows, rows, subtitle)
        }
        XCTAssertFalse(slots().shows)
        page.handle(event: "startImport", args: [])
        XCTAssertEqual(reads, 1)
        let preview = slots()
        XCTAssertTrue(preview.shows)
        XCTAssertEqual(preview.rows.count, 3)
        XCTAssertEqual(preview.rows.compactMap { recordField("text", in: $0) }, [.string("Lanivor"), .string("гит → git"), .string("Two words, here.")])
        XCTAssertEqual(preview.rows.compactMap { recordField("checked", in: $0) }, [.bool(true), .bool(false), .bool(false)])
        XCTAssertEqual(recordField("reason", in: preview.rows[0]), .string(""))
        XCTAssertNotEqual(recordField("reason", in: preview.rows[1]), .string(""))
        XCTAssertTrue(preview.subtitle.hasPrefix(L10n.tr("dictationPage.vocabulary.import.summary", 1, 3)), preview.subtitle)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        guard case let .string(id)? = recordField("id", in: preview.rows[1]) else { return XCTFail("Expected a row id") }
        page.handle(event: "setImportRow", args: [.string(id), .bool(true)])
        XCTAssertEqual(slots().rows.compactMap { recordField("checked", in: $0) }, [.bool(true), .bool(true), .bool(false)])

        page.handle(event: "setVocabulary", args: [.string("typed -> Typed")])
        let pending = try XCTUnwrap(page.state.vocabularyPending)
        XCTAssertFalse(pending.isCancelled)
        page.handle(event: "addImport", args: [])
        XCTAssertTrue(pending.isCancelled)
        XCTAssertNil(page.state.vocabularyPending)
        XCTAssertFalse(slots().shows)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let terms = try XCTUnwrap(object["terms"] as? [[String: Any]])
        XCTAssertEqual(terms.compactMap { $0["written"] as? String }, ["Typed", "Lanivor", "git"])
        XCTAssertEqual(terms.compactMap { $0["source"] as? String }, ["manual", "imported", "imported"])
        guard case let .string(text)? = page.makeState()["vocabulary"] else { return XCTFail("Expected vocabulary") }
        XCTAssertEqual(text, "typed → Typed\nLanivor\nгит → git")

        page.handle(event: "startImport", args: [])
        XCTAssertTrue(slots().shows)
        XCTAssertEqual(slots().rows.count, 1)
        page.handle(event: "cancelImport", args: [])
        XCTAssertFalse(slots().shows)
        XCTAssertEqual(slots().rows.count, 0)
        XCTAssertEqual(store.vocabulary.entries.count, 3)
    }

    func testRejectedLineSurvivesImportAndKeepsItsReason() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        page.readImport = { done in
            done([DictationImportCandidate(term: DictationTerm(written: "Lanivor", heard: [], source: DictationTerm.imported, added: nil), origin: "Handy", checked: true)], nil)
        }
        let chain = "клод → Claude → Claude Code"
        page.handle(event: "setVocabulary", args: [.string("гит -> git\n\(chain)\nодин два три четыре пять шесть -> six")])
        page.flushVocabulary()
        page.handle(event: "startImport", args: [])
        page.handle(event: "addImport", args: [])
        let state = page.makeState()
        guard case let .string(text)? = state["vocabulary"], case let .string(subtitle)? = state["vocabularySubtitle"] else {
            return XCTFail("Expected the vocabulary slots")
        }
        XCTAssertTrue(text.contains(chain), text)
        XCTAssertTrue(text.contains("Lanivor"), text)
        XCTAssertFalse(store.vocabulary.entries.contains { $0.written.contains("Claude Code") })
        XCTAssertTrue(subtitle.contains("\(chain) – \(L10n.tr("dictationPage.vocabulary.reason.arrows"))"), subtitle)
        XCTAssertTrue(subtitle.contains(L10n.tr("dictationPage.vocabulary.reason.words")), subtitle)
    }

    func testAddCheckedIsDisabledUntilSomethingIsChecked() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        page.readImport = { done in
            done([DictationImportCandidate(term: DictationTerm(written: "Lanivor", heard: [], source: DictationTerm.imported, added: nil), origin: "Handy", checked: false)], nil)
        }
        page.handle(event: "startImport", args: [])
        XCTAssertEqual(page.makeState()["importCanAdd"], .bool(false))
        page.handle(event: "addImport", args: [])
        XCTAssertEqual(page.makeState()["showsImport"], .bool(true))
        guard case let .list(rows)? = page.makeState()["importRows"], case let .string(id)? = recordField("id", in: rows[0]) else { return XCTFail("Expected a row") }
        page.handle(event: "setImportRow", args: [.string(id), .bool(true)])
        XCTAssertEqual(page.makeState()["importCanAdd"], .bool(true))
    }

    func testImportPreviewExplainsAConflict() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        XCTAssertTrue(store.vocabulary.update { _ in [DictationTerm(written: "VS Code Insiders", heard: [], source: DictationTerm.manual, added: nil)] })
        page.readImport = { done in
            done([DictationImportCandidate(term: DictationTerm(written: "VS Code", heard: ["vs code"], source: DictationTerm.imported, added: nil), origin: "Wispr Flow", checked: true)], nil)
        }
        page.handle(event: "startImport", args: [])
        guard case let .list(rows)? = page.makeState()["importRows"] else { return XCTFail("Expected the import rows") }
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(recordField("checked", in: rows[0]), .bool(false))
        guard case let .string(subtitle)? = recordField("reason", in: rows[0]) else { return XCTFail("Expected a reason") }
        XCTAssertEqual(subtitle, L10n.tr("dictationPage.vocabulary.import.conflict"))
        XCTAssertNotEqual(subtitle, "")
    }

    func testImportPreviewDoesNotCheckMoreThanFits() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        XCTAssertTrue(store.vocabulary.update { _ in (0 ..< 299).map { DictationTerm(written: "existing\($0)", heard: [], source: DictationTerm.manual, added: nil) } })
        page.readImport = { done in
            done(["Alpha", "Beta", "Gamma"].map { DictationImportCandidate(term: DictationTerm(written: $0, heard: [], source: DictationTerm.imported, added: nil), origin: "Handy", checked: true) }, nil)
        }
        func checked() -> [Value?] {
            guard case let .list(rows)? = page.makeState()["importRows"] else { return [] }
            return rows.map { recordField("checked", in: $0) }
        }
        func subtitle() -> String {
            guard case let .string(text)? = page.makeState()["importSubtitle"] else { return "" }
            return text
        }
        page.handle(event: "startImport", args: [])
        XCTAssertEqual(checked(), [.bool(true), .bool(false), .bool(false)])
        XCTAssertTrue(subtitle().hasPrefix(L10n.tr("dictationPage.vocabulary.import.summary", 1, 3)), subtitle())
        page.handle(event: "setImportRow", args: [.string("1"), .bool(true)])
        XCTAssertEqual(checked(), [.bool(true), .bool(false), .bool(false)])
        XCTAssertTrue(subtitle().hasPrefix(L10n.tr("dictationPage.vocabulary.import.summary", 1, 3)), subtitle())
        page.handle(event: "setImportRow", args: [.string("0"), .bool(false)])
        page.handle(event: "setImportRow", args: [.string("1"), .bool(true)])
        XCTAssertEqual(checked(), [.bool(false), .bool(true), .bool(false)])
        page.handle(event: "setImportRow", args: [.string("1"), .bool(true)])
        XCTAssertEqual(checked(), [.bool(false), .bool(true), .bool(false)])
        page.handle(event: "addImport", args: [])
        XCTAssertEqual(store.vocabulary.entries.count, 300)
        XCTAssertEqual(store.vocabulary.current.rejected, [])
    }

    func testImportPreviewSeesWhatIsStillBeingTyped() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        page.readImport = { done in
            done([DictationImportCandidate(term: DictationTerm(written: "GitHub", heard: [], source: DictationTerm.imported, added: nil), origin: "Handy", checked: true)], nil)
        }
        page.handle(event: "setVocabulary", args: [.string("GitHub")])
        XCTAssertNotNil(page.state.vocabularyPending)
        page.handle(event: "startImport", args: [])
        XCTAssertNil(page.state.vocabularyPending)
        XCTAssertEqual(page.state.importCandidates?.map(\.reason), [DictationVocabularyImport.existing])
        page.handle(event: "addImport", args: [])
        XCTAssertEqual(store.vocabulary.entries.map(\.written), ["GitHub"])
    }

    func testImportStartsOnceWhileReading() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let state = DictationPageState()
        var page: DictationLoomPage? = DictationLoomPage(controller: controller, state: state, store: store, invalidate: {})
        var reads = 0
        var finish: [@MainActor @Sendable ([DictationImportCandidate], String?) -> Void] = []
        page?.readImport = { done in
            reads += 1
            finish.append(done)
        }
        page?.handle(event: "startImport", args: [])
        page?.handle(event: "startImport", args: [])
        XCTAssertEqual(reads, 1)
        let other = DictationLoomPage(controller: controller, state: state, store: store, invalidate: {})
        other.readImport = { _ in reads += 1 }
        other.handle(event: "startImport", args: [])
        XCTAssertEqual(reads, 1)
        page = nil
        finish[0]([], nil)
        XCTAssertNil(state.importCandidates)
        other.readImport = { done in
            reads += 1
            done([], nil)
        }
        other.handle(event: "startImport", args: [])
        XCTAssertEqual(reads, 2)
        XCTAssertNotNil(state.importCandidates)
    }

    func testImportSourcesAreReadIndependently() throws {
        let folder = tempDirectory.appendingPathComponent("import-sources-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let missing = folder.appendingPathComponent("missing")
        let none = DictationLoomPage.readImportSources(handy: missing, wispr: missing)
        XCTAssertEqual(none.found, [])
        XCTAssertNil(none.error)

        let handy = folder.appendingPathComponent("settings_store.json")
        try Data("{\"settings\": {\"custom_words\": [\"Lanivor\"]}}".utf8).write(to: handy)
        let wispr = folder.appendingPathComponent("flow.sqlite")
        try Data("not a database".utf8).write(to: wispr)
        let mixed = DictationLoomPage.readImportSources(handy: handy, wispr: wispr)
        XCTAssertEqual(mixed.found.map(\.term.written), ["Lanivor"])
        XCTAssertEqual(mixed.error, HarnessMessage.text(HarnessFailure("Wispr Flow's dictionary can't be read.")))

        try Data("{broken".utf8).write(to: handy)
        let broken = DictationLoomPage.readImportSources(handy: handy, wispr: missing)
        XCTAssertEqual(broken.found, [])
        XCTAssertEqual(broken.error, HarnessMessage.text(DictationVocabularyImport.handyUnreadable()))
        let both = DictationLoomPage.readImportSources(handy: handy, wispr: wispr)
        XCTAssertEqual(both.error?.components(separatedBy: "\n").count, 2)
    }

    func testHarvestFindsEachFileOnce() throws {
        let home = tempDirectory.appendingPathComponent("home-\(UUID().uuidString)", isDirectory: true)
        let claude = home.appendingPathComponent(".claude", isDirectory: true)
        let other = home.appendingPathComponent(".claude-x", isDirectory: true)
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let history = claude.appendingPathComponent("history.jsonl")
        try Data("{}\n".utf8).write(to: history)
        try FileManager.default.createSymbolicLink(at: other.appendingPathComponent("history.jsonl"), withDestinationURL: history)
        let found = DictationLoomPage.harvestFiles(home: home)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.resolvingSymlinksInPath().path, history.resolvingSymlinksInPath().path)
        XCTAssertEqual(DictationLoomPage.harvestFiles(home: home.appendingPathComponent("missing")), [])
    }

    private func sourcePage() throws -> DictationLoomPage {
        let page = DictationLoomPage(controller: HarnessController.preview(try previewState(named: "ready")), store: makeStore(), invalidate: {})
        page.findHarvestFiles = { [] }
        page.inspectHarvest = { files, done in done(files.map { DictationHarvestFileInfo(format: DictationHarvest.format(of: $0)) }) }
        return page
    }

    private func sourceRows(_ page: DictationLoomPage) -> [Value] {
        guard case let .list(rows)? = page.makeState()["harvestRows"] else { return [] }
        return rows
    }

    func testHarvestFindsGeminiLogs() throws {
        let home = tempDirectory.appendingPathComponent("home-\(UUID().uuidString)", isDirectory: true)
        let gemini = home.appendingPathComponent(".gemini", isDirectory: true)
        let entry = "[{\"sessionId\":\"s\",\"messageId\":0,\"timestamp\":\"t\",\"type\":\"user\",\"message\":\"глянь OlmaBek\"}]"
        var logs: [URL] = []
        for name in ["b", "a"] {
            let folder = gemini.appendingPathComponent("tmp/\(name)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(entry.utf8).write(to: folder.appendingPathComponent("logs.json"))
            logs.insert(folder.appendingPathComponent("logs.json"), at: 0)
        }
        let chats = gemini.appendingPathComponent("tmp/a/chats", isDirectory: true)
        try FileManager.default.createDirectory(at: chats, withIntermediateDirectories: true)
        try Data("{\"type\":\"user\",\"content\":\"x\"}\n".utf8).write(to: chats.appendingPathComponent("session-x.jsonl"))
        try Data(entry.utf8).write(to: gemini.appendingPathComponent("oauth_creds.json"))
        try Data(entry.utf8).write(to: gemini.appendingPathComponent("projects.json"))

        let found = DictationLoomPage.harvestFiles(home: home)
        XCTAssertEqual(found.map { $0.resolvingSymlinksInPath().path }, logs.map { $0.resolvingSymlinksInPath().path })
        for url in found {
            XCTAssertEqual(DictationHarvest.format(of: url), .geminiCLI)
            XCTAssertEqual(DictationHarvest.format(of: url)?.title, "Gemini CLI")
        }

        let page = try sourcePage()
        page.findHarvestFiles = { DictationLoomPage.harvestFiles(home: home) }
        page.handle(event: "startHarvest", args: [])
        XCTAssertEqual(sourceRows(page).compactMap { recordField("title", in: $0) }, [.string("Gemini CLI"), .string("Gemini CLI")])
        XCTAssertEqual(sourceRows(page).compactMap { recordField("checked", in: $0) }, [.bool(false), .bool(false)])
    }

    func testHarvestExportHint() throws {
        let loom = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AgentHarnessApp/LoomScreens/dictation.loom")
        let lines = try String(contentsOf: loom, encoding: .utf8).components(separatedBy: "\n")
        let hint = try XCTUnwrap(lines.firstIndex { $0.contains(".id(\"harvest-export-hint\")") })
        XCTAssertTrue(lines[hint].contains("l10n(\"dictationPage.vocabulary.harvest.export.hint\")"), lines[hint])
        let opening = try XCTUnwrap(lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == "if showsHarvest {" })
        let indent = lines[opening].prefix { $0 == " " }.count
        let closing = try XCTUnwrap(lines[(opening + 1)...].firstIndex { line in
            line.prefix { $0 == " " }.count == indent && line.trimmingCharacters(in: .whitespaces).hasPrefix("}")
        })
        XCTAssertTrue((opening + 1 ..< closing).contains(hint), "\(opening) \(hint) \(closing)")
        let add = try XCTUnwrap(lines.firstIndex { $0.contains(".id(\"harvest-add-file\")") })
        XCTAssertGreaterThan(hint, add)
        XCTAssertNotEqual(L10n.tr("dictationPage.vocabulary.harvest.export.hint"), "dictationPage.vocabulary.harvest.export.hint")

        let folder = tempDirectory.appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let history = folder.appendingPathComponent("history.jsonl")
        let claude = ["сейчас", "завтра", "потом"].map { "{\"display\":\"глянь OlmaBek \($0)\",\"pastedContents\":{},\"timestamp\":1,\"project\":\"/p\",\"sessionId\":\"s\"}" }
        try Data(claude.joined(separator: "\n").utf8).write(to: history)
        let zip = folder.appendingPathComponent("export.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", history.path, zip.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let page = try sourcePage()
        page.chooseHarvestFiles = { done in done([zip, history]) }
        var read: [[DictationHarvestSource]] = []
        page.readHarvest = { sources, _, _, done in
            read.append(sources)
            done(nil)
        }
        page.handle(event: "startHarvest", args: [])
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(page.makeState()["harvestUnrecognized"], .string(L10n.tr("dictationPage.vocabulary.harvest.unrecognized", 1)))
        XCTAssertEqual(page.makeState()["harvestCanCollect"], .bool(true))
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(read.map { $0.map(\.url) }, [[history]])

        let conversation = "{\"current_node\":\"u\",\"mapping\":{\"u\":{\"parent\":null,\"message\":{\"author\":{\"role\":\"user\"},\"content\":{\"content_type\":\"text\",\"parts\":[\"глянь OlmaBek %@\"]}}}}}"
        let export = folder.appendingPathComponent("conversations.json")
        try Data(("[" + ["сейчас", "завтра", "потом"].map { String(format: conversation, $0) }.joined(separator: ",") + "]").utf8).write(to: export)
        let chatGPT = try sourcePage()
        chatGPT.chooseHarvestFiles = { done in done([export]) }
        chatGPT.readHarvest = { sources, existing, cancel, done in
            done(DictationHarvest.collect(sources, existing: existing, cancelled: { cancel.isCancelled }))
        }
        chatGPT.handle(event: "startHarvest", args: [])
        chatGPT.handle(event: "addHarvestFile", args: [])
        chatGPT.handle(event: "collectHarvest", args: [])
        guard case let .list(rows)? = chatGPT.makeState()["importRows"] else { return XCTFail("Expected the import rows") }
        XCTAssertEqual(rows.compactMap { recordField("origin", in: $0) }, [.string("ChatGPT · 3")])
    }

    func testHarvestSourcesFoldUnrecognized() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        let folder = tempDirectory.appendingPathComponent("harvest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = ["one.jsonl", "two.jsonl", "three.jsonl", "found.jsonl", "chosen.jsonl"]
        let urls = try names.map { name -> URL in
            let url = folder.appendingPathComponent(name)
            try Data("{}\n".utf8).write(to: url)
            return url
        }
        let formats: [String: DictationHarvestFormat] = ["found.jsonl": .codex, "chosen.jsonl": .claudeCode]
        var pending: [() -> Void] = []
        page.findHarvestFiles = { Array(urls.prefix(4)) }
        page.inspectHarvest = { files, done in
            pending.append { done(files.map { DictationHarvestFileInfo(format: formats[$0.lastPathComponent]) }) }
        }
        var chooseCalls = 0
        var panelResult = [urls[4]]
        page.chooseHarvestFiles = { done in
            chooseCalls += 1
            done(panelResult)
        }
        func slot(_ name: String) -> Value? { page.makeState()[name] }
        func rows() -> [Value] {
            guard case let .list(rows)? = slot("harvestRows") else { return [] }
            return rows
        }

        XCTAssertEqual(slot("showsHarvest"), .bool(false))
        XCTAssertEqual(slot("harvestStartEnabled"), .bool(true))
        page.handle(event: "startHarvest", args: [])
        XCTAssertEqual(slot("showsHarvest"), .bool(true))
        XCTAssertEqual(rows().count, 4)
        XCTAssertEqual(rows().compactMap { recordField("ready", in: $0) }, Array(repeating: .bool(false), count: 4))
        XCTAssertEqual(slot("harvestCanCollect"), .bool(false))

        pending.removeFirst()()
        XCTAssertEqual(rows().count, 1)
        XCTAssertEqual(recordField("title", in: rows()[0]), .string("Codex"))
        XCTAssertEqual(recordField("checked", in: rows()[0]), .bool(false))
        XCTAssertEqual(recordField("ready", in: rows()[0]), .bool(true))
        guard case let .string(subtitle)? = recordField("subtitle", in: rows()[0]) else { return XCTFail("Expected a subtitle") }
        XCTAssertTrue(subtitle.contains("found.jsonl"), subtitle)
        XCTAssertEqual(slot("harvestUnrecognized"), .string(L10n.tr("dictationPage.vocabulary.harvest.unrecognized", 3)))
        XCTAssertEqual(slot("harvestCanCollect"), .bool(false))

        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(chooseCalls, 1)
        XCTAssertEqual(rows().count, 2)
        pending.removeFirst()()
        XCTAssertEqual(rows().count, 2)
        XCTAssertEqual(recordField("title", in: rows()[1]), .string("Claude Code"))
        XCTAssertEqual(recordField("checked", in: rows()[1]), .bool(true))
        XCTAssertEqual(slot("harvestCanCollect"), .bool(true))

        panelResult = [urls[3], urls[4]]
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(rows().count, 2)
        XCTAssertTrue(pending.isEmpty)

        guard case let .string(id)? = recordField("id", in: rows()[0]) else { return XCTFail("Expected a row id") }
        page.handle(event: "setHarvestSource", args: [.string(id), .bool(true)])
        XCTAssertEqual(rows().compactMap { recordField("checked", in: $0) }, [.bool(true), .bool(true)])

        page.handle(event: "cancelHarvest", args: [])
        XCTAssertEqual(slot("showsHarvest"), .bool(false))
        XCTAssertEqual(rows().count, 0)
        XCTAssertEqual(slot("harvestUnrecognized"), .string(""))
    }

    private func harvestPage(_ store: DictationSettingsStore, lines: [String] = ["{}"]) throws -> (page: DictationLoomPage, url: URL) {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        let url = tempDirectory.appendingPathComponent("history-\(UUID().uuidString).jsonl")
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        page.findHarvestFiles = { [] }
        page.chooseHarvestFiles = { done in done([url]) }
        page.inspectHarvest = { files, done in done(files.map { _ in DictationHarvestFileInfo(format: .claudeCode) }) }
        page.handle(event: "startHarvest", args: [])
        page.handle(event: "addHarvestFile", args: [])
        return (page, url)
    }

    func testHarvestSkipsForbiddenNamesWithoutOpeningThem() throws {
        let store = makeStore()
        let (page, _) = try harvestPage(store)
        let secret = tempDirectory.appendingPathComponent("oauth_creds.json")
        try Data("{}".utf8).write(to: secret)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: secret.path)
        var inspected: [URL] = []
        page.inspectHarvest = { files, done in
            inspected += files
            done(files.map { _ in DictationHarvestFileInfo(format: .claudeCode) })
        }
        page.chooseHarvestFiles = { done in done([secret]) }
        let before = harvestRows(page).count
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(inspected, [])
        XCTAssertEqual(harvestRows(page).count, before)
        XCTAssertEqual(harvestSlot(page, "harvestUnrecognized"), .string(""))
    }

    func testHarvestSilentlyDropsEmptyFilesButCountsOtherUnrecognized() throws {
        let store = makeStore()
        let (page, _) = try harvestPage(store)
        let blank = tempDirectory.appendingPathComponent("logs.json")
        let junk = tempDirectory.appendingPathComponent("junk.json")
        try Data("[]".utf8).write(to: blank)
        try Data("junk".utf8).write(to: junk)
        var inspected: [URL] = []
        page.inspectHarvest = { files, done in
            inspected += files
            done(files.map { DictationHarvestFileInfo(format: nil, empty: $0 == blank) })
        }
        let before = harvestRows(page).count
        page.chooseHarvestFiles = { done in done([blank]) }
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(inspected, [blank])
        XCTAssertEqual(harvestRows(page).count, before)
        XCTAssertEqual(harvestSlot(page, "harvestUnrecognized"), .string(""))
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(inspected, [blank])
        page.chooseHarvestFiles = { done in done([junk]) }
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(inspected, [blank, junk])
        XCTAssertEqual(harvestRows(page).count, before)
        XCTAssertEqual(harvestSlot(page, "harvestUnrecognized"), .string(L10n.tr("dictationPage.vocabulary.harvest.unrecognized", 1)))
    }

    func testHarvestBusyWhileInspectingOrReading() throws {
        let store = makeStore()
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        let url = tempDirectory.appendingPathComponent("history-\(UUID().uuidString).jsonl")
        try Data("{}".utf8).write(to: url)
        page.findHarvestFiles = { [] }
        page.chooseHarvestFiles = { done in done([url]) }
        var answer: (@MainActor @Sendable ([DictationHarvestFileInfo]) -> Void)?
        page.inspectHarvest = { _, done in answer = done }
        XCTAssertEqual(harvestSlot(page, "harvestBusy"), .bool(false))
        page.handle(event: "startHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "harvestBusy"), .bool(false))
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(harvestSlot(page, "harvestBusy"), .bool(true))
        answer?([DictationHarvestFileInfo(format: .claudeCode)])
        XCTAssertEqual(harvestSlot(page, "harvestBusy"), .bool(false))

        var finish: (@MainActor @Sendable (DictationHarvestResult?) -> Void)?
        page.readHarvest = { _, _, _, done in finish = done }
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "harvestBusy"), .bool(true))
        finish?(nil)
        XCTAssertEqual(harvestSlot(page, "harvestBusy"), .bool(false))

        page.handle(event: "startHarvest", args: [])
        page.handle(event: "addHarvestFile", args: [])
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "harvestBusy"), .bool(true))
        page.handle(event: "cancelHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "harvestBusy"), .bool(false))
    }

    private func harvestSlot(_ page: DictationLoomPage, _ name: String) -> Value? {
        page.makeState()[name]
    }

    func testHarvestCancelDropsLateResult() throws {
        let store = makeStore()
        let (page, _) = try harvestPage(store)
        var reads = 0
        var finish: [@MainActor @Sendable (DictationHarvestResult?) -> Void] = []
        var cancels: [DictationHarvestCancel] = []
        page.readHarvest = { _, _, cancel, done in
            reads += 1
            cancels.append(cancel)
            finish.append(done)
        }
        XCTAssertEqual(harvestSlot(page, "harvestCanCollect"), .bool(true))
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(harvestSlot(page, "harvestStartEnabled"), .bool(false))
        XCTAssertEqual(harvestSlot(page, "harvestCanCollect"), .bool(false))
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(reads, 1)
        page.handle(event: "cancelHarvest", args: [])
        XCTAssertTrue(cancels[0].isCancelled)
        XCTAssertEqual(harvestSlot(page, "showsHarvest"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "harvestStartEnabled"), .bool(false))
        page.handle(event: "startHarvest", args: [])
        XCTAssertEqual(harvestRows(page).count, 1)
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(reads, 1)
        let late = DictationHarvestResult(
            candidates: [DictationImportCandidate(term: DictationTerm(written: "OlmaBek", heard: [], source: DictationTerm.imported, added: nil), origin: "Claude Code · 3", checked: false)],
            total: 1,
            secrets: 0,
            common: 0,
            unreadable: [:]
        )
        finish[0](late)
        XCTAssertNil(page.state.importCandidates)
        XCTAssertNil(page.state.harvestResult)
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(false))
        XCTAssertEqual(harvestSlot(page, "harvestStartEnabled"), .bool(true))
    }

    func testHarvestFlushesFieldBeforeCopy() throws {
        let store = makeStore()
        let (page, url) = try harvestPage(store)
        var seen: [DictationTerm] = []
        var sources: [DictationHarvestSource] = []
        page.readHarvest = { chosen, existing, _, _ in
            sources = chosen
            seen = existing
        }
        page.handle(event: "setVocabulary", args: [.string("OlmaBek")])
        XCTAssertNotNil(page.state.vocabularyPending)
        page.handle(event: "collectHarvest", args: [])
        XCTAssertNil(page.state.vocabularyPending)
        XCTAssertEqual(seen.map(\.written), ["OlmaBek"])
        XCTAssertEqual(sources, [DictationHarvestSource(url: url, format: .claudeCode)])
    }

    func testHarvestAddsHarvested() throws {
        let store = makeStore()
        let file = store.url.deletingLastPathComponent().appendingPathComponent("vocabulary.json")
        let lines = ["сейчас", "завтра", "потом"].enumerated().map { index, tail in
            "{\"display\":\"глянь OlmaBek \(tail)\",\"pastedContents\":{},\"timestamp\":\(index),\"project\":\"/p\",\"sessionId\":\"s\"}"
        }
        let (page, _) = try harvestPage(store, lines: lines)
        page.readHarvest = { sources, existing, cancel, done in
            done(DictationHarvest.collect(sources, existing: existing, cancelled: { cancel.isCancelled }))
        }
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "showsHarvest"), .bool(false))
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(true))
        guard case let .list(rows)? = harvestSlot(page, "importRows") else { return XCTFail("Expected the import rows") }
        XCTAssertEqual(rows.compactMap { recordField("text", in: $0) }, [.string("OlmaBek")])
        XCTAssertEqual(rows.compactMap { recordField("checked", in: $0) }, [.bool(false)])
        XCTAssertEqual(rows.compactMap { recordField("reason", in: $0) }, [.string("")])
        guard case let .string(subtitle)? = harvestSlot(page, "importSubtitle") else { return XCTFail("Expected the import subtitle") }
        XCTAssertTrue(subtitle.contains(L10n.tr("dictationPage.vocabulary.harvest.summary", 1, 1, 0, 0)), subtitle)
        guard case let .string(id)? = recordField("id", in: rows[0]) else { return XCTFail("Expected a row id") }
        page.handle(event: "setImportRow", args: [.string(id), .bool(true)])
        page.handle(event: "addImport", args: [])
        XCTAssertNil(page.state.harvestResult)
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(false))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let terms = try XCTUnwrap(object["terms"] as? [[String: Any]])
        XCTAssertEqual(terms.compactMap { $0["written"] as? String }, ["OlmaBek"])
        XCTAssertEqual(terms.compactMap { $0["source"] as? String }, ["harvested"])
    }

    private final class RefineCalls {
        var terms: [[String]] = []
        var phrases: [[String: String]] = []
        var done: [@MainActor @Sendable (Result<[String: DictationHarvestVerdict], HarnessFailure>) -> Void] = []
    }

    private let refineWords = ["OlmaBek", "GitLab", "HLTB", "Lanivor", "worktree"]

    private func refineResult() -> DictationHarvestResult {
        DictationHarvestResult(
            candidates: refineWords.map { DictationImportCandidate(term: DictationTerm(written: $0, heard: [], source: DictationTerm.harvested, added: nil), origin: "Claude Code · 3", checked: false) },
            total: refineWords.count,
            secrets: 0,
            common: 0,
            unreadable: [:],
            phrases: Dictionary(uniqueKeysWithValues: refineWords.map { ($0.lowercased(), "глянь \($0) звони +#####") })
        )
    }

    private func refinePage(_ store: DictationSettingsStore) throws -> (page: DictationLoomPage, calls: RefineCalls) {
        let (page, _) = try harvestPage(store)
        let calls = RefineCalls()
        page.refineHarvest = { terms, phrases, done in
            calls.terms.append(terms)
            calls.phrases.append(phrases)
            calls.done.append(done)
        }
        let result = refineResult()
        page.readHarvest = { _, _, _, done in done(result) }
        page.handle(event: "collectHarvest", args: [])
        return (page, calls)
    }

    private func importRows(_ page: DictationLoomPage) -> [Value] {
        guard case let .list(rows)? = harvestSlot(page, "importRows") else { return [] }
        return rows
    }

    private func check(_ page: DictationLoomPage, _ index: Int, _ value: Bool = true) {
        page.handle(event: "setImportRow", args: [.string(String(index)), .bool(value)])
    }

    func testRefineIsOffAtEveryPreview() throws {
        let (page, calls) = try refinePage(makeStore())
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "refineShown"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "refineOn"), .bool(false))
        XCTAssertEqual(harvestSlot(page, "refineEnabled"), .bool(false))
        XCTAssertEqual(harvestSlot(page, "refineNote"), .string(""))
        check(page, 0)
        page.handle(event: "refineChecked", args: [])
        XCTAssertTrue(calls.terms.isEmpty)
        check(page, 0, false)
        page.handle(event: "setRefine", args: [.bool(true)])
        XCTAssertEqual(harvestSlot(page, "refineOn"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "refineEnabled"), .bool(false))
        page.handle(event: "refineChecked", args: [])
        XCTAssertTrue(calls.terms.isEmpty)
        check(page, 0)
        XCTAssertEqual(harvestSlot(page, "refineEnabled"), .bool(true))

        page.handle(event: "cancelImport", args: [])
        XCTAssertEqual(harvestSlot(page, "refineShown"), .bool(false))
        page.handle(event: "startHarvest", args: [])
        page.handle(event: "addHarvestFile", args: [])
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "refineShown"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "refineOn"), .bool(false))
        XCTAssertEqual(harvestSlot(page, "refineEnabled"), .bool(false))
        XCTAssertTrue(calls.terms.isEmpty)

        let controller = HarnessController.preview(try previewState(named: "ready"))
        let imported = DictationLoomPage(controller: controller, store: makeStore(), invalidate: {})
        imported.refineHarvest = { _, _, _ in XCTFail("the import preview must not refine") }
        imported.readImport = { done in
            done([DictationImportCandidate(term: DictationTerm(written: "OlmaBek", heard: [], source: DictationTerm.imported, added: nil), origin: "Handy", checked: true)], nil)
        }
        imported.handle(event: "startImport", args: [])
        XCTAssertEqual(imported.makeState()["showsImport"], .bool(true))
        XCTAssertEqual(imported.makeState()["refineShown"], .bool(false))
        imported.handle(event: "setRefine", args: [.bool(true)])
        imported.handle(event: "refineChecked", args: [])
    }

    func testRefineSendsOnlyChecked() throws {
        let (page, calls) = try refinePage(makeStore())
        check(page, 1)
        check(page, 3)
        page.handle(event: "setRefine", args: [.bool(true)])
        XCTAssertEqual(harvestSlot(page, "refineEnabled"), .bool(true))
        page.handle(event: "refineChecked", args: [])
        XCTAssertEqual(calls.terms, [["GitLab", "Lanivor"]])
        XCTAssertEqual(calls.phrases, [["gitlab": "глянь GitLab звони +#####", "lanivor": "глянь Lanivor звони +#####"]])
        XCTAssertEqual(harvestSlot(page, "refineEnabled"), .bool(false))
        page.handle(event: "refineChecked", args: [])
        XCTAssertEqual(calls.terms.count, 1)

        calls.done[0](.success(["GitLab": .term, "Lanivor": .common]))
        let rows = importRows(page)
        let origins = rows.compactMap { recordField("origin", in: $0) }
        XCTAssertEqual(origins, [
            .string("Claude Code · 3"),
            .string("Claude Code · 3 · " + L10n.tr("dictationPage.vocabulary.refine.term")),
            .string("Claude Code · 3"),
            .string("Claude Code · 3 · " + L10n.tr("dictationPage.vocabulary.refine.common")),
            .string("Claude Code · 3")
        ])
        XCTAssertEqual(rows.compactMap { recordField("checked", in: $0) }, [false, true, false, true, false].map(Value.bool))
        XCTAssertEqual(page.state.importCandidates?.map(\.origin), Array(repeating: "Claude Code · 3", count: 5))
        XCTAssertEqual(harvestSlot(page, "refineNote"), .string(""))
        XCTAssertEqual(harvestSlot(page, "refineEnabled"), .bool(true))

        check(page, 1, false)
        page.handle(event: "refineChecked", args: [])
        XCTAssertEqual(calls.terms.last, ["Lanivor"])
        XCTAssertEqual(calls.phrases.last, ["lanivor": "глянь Lanivor звони +#####"])
    }

    func testRefineReplacesVerdictsOfSentWords() throws {
        let (page, calls) = try refinePage(makeStore())
        check(page, 1)
        check(page, 3)
        page.handle(event: "setRefine", args: [.bool(true)])
        page.handle(event: "refineChecked", args: [])
        calls.done[0](.success(["GitLab": .term, "Lanivor": .common]))
        page.handle(event: "refineChecked", args: [])
        XCTAssertEqual(calls.terms.last, ["GitLab", "Lanivor"])
        calls.done[1](.success(["Lanivor": .term]))
        XCTAssertEqual(page.state.refineVerdicts, ["Lanivor": .term])
        let origins = importRows(page).compactMap { recordField("origin", in: $0) }
        XCTAssertEqual(origins[1], .string("Claude Code · 3"))
        XCTAssertEqual(origins[3], .string("Claude Code · 3 · " + L10n.tr("dictationPage.vocabulary.refine.term")))
    }

    func testRefineFailureClearsVerdictsOfSentWords() throws {
        let (page, calls) = try refinePage(makeStore())
        check(page, 1)
        page.handle(event: "setRefine", args: [.bool(true)])
        page.handle(event: "refineChecked", args: [])
        calls.done[0](.success(["GitLab": .term]))
        XCTAssertEqual(page.state.refineVerdicts, ["GitLab": .term])
        page.handle(event: "refineChecked", args: [])
        let failure = HarnessFailure("The agent isn't running. Start it in Dictator.")
        calls.done[1](.failure(failure))
        XCTAssertTrue(page.state.refineVerdicts.isEmpty)
        XCTAssertEqual(page.state.refineNote, HarnessMessage.text(failure))
        let origins = importRows(page).compactMap { recordField("origin", in: $0) }
        XCTAssertEqual(origins[1], .string("Claude Code · 3"))
    }

    func testRefineAnswerAfterSwitchOffIsDropped() throws {
        let (page, calls) = try refinePage(makeStore())
        check(page, 0)
        page.handle(event: "setRefine", args: [.bool(true)])
        page.handle(event: "refineChecked", args: [])
        page.handle(event: "refineChecked", args: [])
        page.handle(event: "setRefine", args: [.bool(true)])
        page.handle(event: "setRefine", args: [.bool(false)])
        XCTAssertFalse(page.state.refining)
        calls.done[0](.success(["OlmaBek": .term]))
        XCTAssertTrue(page.state.refineVerdicts.isEmpty)
        XCTAssertNil(page.state.refineNote)
        page.handle(event: "setRefine", args: [.bool(true)])
        page.handle(event: "refineChecked", args: [])
        XCTAssertEqual(calls.terms.count, 2)
        calls.done[0](.success([:]))
        XCTAssertNil(page.state.refineNote)
        XCTAssertTrue(page.state.refining)
    }

    func testRefineErrors() throws {
        let (page, calls) = try refinePage(makeStore())
        check(page, 0)
        page.handle(event: "setRefine", args: [.bool(true)])
        let before = importRows(page)
        page.handle(event: "refineChecked", args: [])
        calls.done[0](.failure(DictationHarvest.agentNotRunning))
        XCTAssertEqual(harvestSlot(page, "refineNote"), .string(HarnessMessage.text(DictationHarvest.agentNotRunning)))
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(true))
        XCTAssertEqual(importRows(page), before)
        XCTAssertNil(page.state.importError)

        page.handle(event: "refineChecked", args: [])
        XCTAssertEqual(calls.terms.count, 2)
        calls.done[1](.success([:]))
        XCTAssertEqual(harvestSlot(page, "refineNote"), .string(L10n.tr("dictationPage.vocabulary.refine.unclear")))
        XCTAssertEqual(importRows(page), before)

        page.handle(event: "setRefine", args: [.bool(false)])
        XCTAssertEqual(harvestSlot(page, "refineNote"), .string(""))
    }

    func testRefineLateAnswerIsDropped() throws {
        let (page, calls) = try refinePage(makeStore())
        check(page, 0)
        page.handle(event: "setRefine", args: [.bool(true)])
        page.handle(event: "refineChecked", args: [])
        page.handle(event: "cancelImport", args: [])
        calls.done[0](.success(["OlmaBek": .term]))
        XCTAssertTrue(page.state.refineVerdicts.isEmpty)
        XCTAssertNil(page.state.refineNote)
        XCTAssertFalse(page.state.refineOn)
        XCTAssertFalse(page.state.refining)
        XCTAssertNil(page.state.harvestResult)
        XCTAssertNil(page.state.importCandidates)
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(false))
    }

    private func phrases(_ page: DictationLoomPage) -> [Value] {
        importRows(page).compactMap { recordField("phrase", in: $0) }
    }

    func testRefinePhraseLines() throws {
        let (page, calls) = try refinePage(makeStore())
        let empty = Array(repeating: Value.string(""), count: 5)
        check(page, 1)
        check(page, 3)
        XCTAssertEqual(phrases(page), empty)
        page.handle(event: "setRefine", args: [.bool(true)])
        page.handle(event: "refineChecked", args: [])
        let sent = try XCTUnwrap(calls.phrases.first)
        XCTAssertEqual(phrases(page), [.string(""), .string(try XCTUnwrap(sent["gitlab"])), .string(""), .string(try XCTUnwrap(sent["lanivor"])), .string("")])
        XCTAssertEqual(sent["gitlab"], "глянь GitLab звони +#####")
        check(page, 1, false)
        XCTAssertEqual(phrases(page), [.string(""), .string(""), .string(""), .string(try XCTUnwrap(sent["lanivor"])), .string("")])
        page.handle(event: "setRefine", args: [.bool(false)])
        XCTAssertEqual(phrases(page), empty)
    }

    func testRefinePhraseIsNeverStored() throws {
        let store = makeStore()
        let file = store.url.deletingLastPathComponent().appendingPathComponent("vocabulary.json")
        let lines = ["сейчас", "завтра", "потом"].enumerated().map { index, tail in
            "{\"display\":\"глянь OlmaBek звони +7 912 345-67-89 \(tail)\",\"pastedContents\":{},\"timestamp\":\(index),\"project\":\"/p\",\"sessionId\":\"s\"}"
        }
        let (page, _) = try harvestPage(store, lines: lines)
        let calls = RefineCalls()
        page.refineHarvest = { terms, phrases, done in
            calls.terms.append(terms)
            calls.phrases.append(phrases)
            calls.done.append(done)
        }
        page.readHarvest = { sources, existing, cancel, done in
            done(DictationHarvest.collect(sources, existing: existing, cancelled: { cancel.isCancelled }))
        }
        var journals: [String] = []
        page.journal = { journals.append($0) }
        func collect() {
            page.handle(event: "collectHarvest", args: [])
            XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(true))
            check(page, 0)
            page.handle(event: "setRefine", args: [.bool(true)])
        }
        func assertNothingLeft() {
            XCTAssertNil(page.state.harvestResult)
            XCTAssertTrue(page.state.refineVerdicts.isEmpty)
            XCTAssertTrue(phrases(page).allSatisfy { $0 == .string("") })
            XCTAssertEqual(harvestSlot(page, "refineShown"), .bool(false))
        }

        collect()
        let result = try XCTUnwrap(page.state.harvestResult)
        let phrase = try XCTUnwrap(result.phrases["olmabek"])
        XCTAssertEqual(phrase, "глянь OlmaBek звони +##### сейчас")
        XCTAssertEqual(phrases(page), [.string(phrase)])
        page.handle(event: "refineChecked", args: [])
        XCTAssertEqual(calls.terms, [["OlmaBek"]])
        XCTAssertEqual(calls.phrases, [["olmabek": phrase]])
        calls.done[0](.success(["OlmaBek": .term]))

        XCTAssertEqual(journals, [
            "harvest: candidates 1, total 1, secrets 0, common 0, unreadable 0",
            "harvest refine: sent 1, with phrase 1, term 1, common 0"
        ])
        for line in journals {
            for secret in ["OlmaBek", "olmabek", "звони", "#####", "глянь"] {
                XCTAssertFalse(line.contains(secret), line)
            }
        }
        for row in importRows(page) {
            for field in ["text", "origin", "reason"] {
                guard case let .string(value)? = recordField(field, in: row) else { return XCTFail("Expected \(field)") }
                XCTAssertFalse(value.contains("звони"), value)
                XCTAssertFalse(value.contains("#####"), value)
            }
        }
        guard case let .string(subtitle)? = harvestSlot(page, "importSubtitle") else { return XCTFail("Expected the import subtitle") }
        XCTAssertFalse(subtitle.contains("звони"), subtitle)
        XCTAssertFalse(subtitle.contains("#####"), subtitle)

        page.handle(event: "cancelImport", args: [])
        assertNothingLeft()

        page.handle(event: "startHarvest", args: [])
        page.handle(event: "addHarvestFile", args: [])
        collect()
        XCTAssertEqual(phrases(page), [.string(phrase)])
        page.handle(event: "addImport", args: [])
        assertNothingLeft()
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(saved.contains("OlmaBek"))
        for secret in ["звони", "#####", "глянь", "912"] {
            XCTAssertFalse(saved.contains(secret), saved)
        }
    }

    func testHarvestNothingFoundAndUnreadable() throws {
        let store = makeStore()
        let (page, url) = try harvestPage(store)
        let failure = HarnessFailure("The file can't be read.")
        page.readHarvest = { _, _, _, done in
            done(DictationHarvestResult(candidates: [], total: 0, secrets: 0, common: 0, unreadable: [url: failure]))
        }
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(true))
        guard case let .string(note)? = harvestSlot(page, "harvestNote") else { return XCTFail("Expected the harvest note") }
        XCTAssertTrue(note.contains(L10n.tr("dictationPage.vocabulary.harvest.nothing")), note)
        XCTAssertTrue(note.contains("\(url.lastPathComponent): \(HarnessMessage.text(failure))"), note)
        page.handle(event: "cancelImport", args: [])
        XCTAssertNil(page.state.harvestResult)
        XCTAssertEqual(harvestSlot(page, "harvestNote"), .string(""))
    }

    func testHarvestAndImportDoNotOverlap() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        page.findHarvestFiles = { [] }
        var imports = 0
        var finish: [@MainActor @Sendable ([DictationImportCandidate], String?) -> Void] = []
        page.readImport = { done in
            imports += 1
            finish.append(done)
        }
        page.handle(event: "startImport", args: [])
        XCTAssertEqual(imports, 1)
        page.handle(event: "startHarvest", args: [])
        XCTAssertEqual(page.makeState()["showsHarvest"], .bool(false))
        finish[0]([], nil)
        page.handle(event: "cancelImport", args: [])
        page.handle(event: "startHarvest", args: [])
        XCTAssertEqual(page.makeState()["showsHarvest"], .bool(true))
        page.handle(event: "startImport", args: [])
        XCTAssertEqual(imports, 1)
        XCTAssertNil(page.state.importCandidates)
    }

    func testHarvestCountsAnUnrecognizedFileOnce() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let page = DictationLoomPage(controller: controller, store: makeStore(), invalidate: {})
        let url = tempDirectory.appendingPathComponent("unknown-\(UUID().uuidString).jsonl")
        try Data("{}\n".utf8).write(to: url)
        var inspected = 0
        page.findHarvestFiles = { [] }
        page.chooseHarvestFiles = { done in done([url]) }
        page.inspectHarvest = { files, done in
            inspected += files.count
            done(files.map { _ in DictationHarvestFileInfo(format: nil) })
        }
        page.handle(event: "startHarvest", args: [])
        page.handle(event: "addHarvestFile", args: [])
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(inspected, 1)
        XCTAssertEqual(page.makeState()["harvestUnrecognized"], .string(L10n.tr("dictationPage.vocabulary.harvest.unrecognized", 1)))
        page.handle(event: "cancelHarvest", args: [])
        page.handle(event: "startHarvest", args: [])
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(inspected, 2)
        XCTAssertEqual(page.makeState()["harvestUnrecognized"], .string(L10n.tr("dictationPage.vocabulary.harvest.unrecognized", 1)))
    }

    private func telegramPage(_ infos: [DictationHarvestFileInfo]) throws -> (page: DictationLoomPage, urls: [URL]) {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let page = DictationLoomPage(controller: controller, store: makeStore(), invalidate: {})
        let urls = try infos.indices.map { index -> URL in
            let url = tempDirectory.appendingPathComponent("result-\(index)-\(UUID().uuidString).json")
            try Data("{}".utf8).write(to: url)
            return url
        }
        page.findHarvestFiles = { [] }
        page.chooseHarvestFiles = { done in done(urls) }
        page.inspectHarvest = { files, done in done(files.compactMap { urls.firstIndex(of: $0).map { infos[$0] } }) }
        page.handle(event: "startHarvest", args: [])
        page.handle(event: "addHarvestFile", args: [])
        return (page, urls)
    }

    private func harvestRows(_ page: DictationLoomPage) -> [Value] {
        guard case let .list(rows)? = page.makeState()["harvestRows"] else { return [] }
        return rows
    }

    private func harvestRow(_ page: DictationLoomPage, _ id: String) -> Value? {
        harvestRows(page).first { recordField("id", in: $0) == .string(id) }
    }

    func testHarvestTelegramChatAuthorRows() throws {
        let authors = [
            DictationHarvestAuthor(id: "user8", name: "Боб", messages: 4),
            DictationHarvestAuthor(id: "user7", name: "Аня", messages: 3)
        ]
        let (page, urls) = try telegramPage([DictationHarvestFileInfo(format: .telegramChat, authors: authors)])
        var sources: [[DictationHarvestSource]] = []
        page.readHarvest = { chosen, _, _, _ in sources.append(chosen) }
        XCTAssertEqual(harvestRows(page).compactMap { recordField("id", in: $0) }, [.string("0"), .string("0-user8"), .string("0-user7")])
        XCTAssertEqual(recordField("title", in: try XCTUnwrap(harvestRow(page, "0-user8"))), .string(L10n.tr("dictationPage.vocabulary.harvest.author", "Боб", 4)))
        XCTAssertEqual(recordField("title", in: try XCTUnwrap(harvestRow(page, "0-user7"))), .string(L10n.tr("dictationPage.vocabulary.harvest.author", "Аня", 3)))
        let file = try XCTUnwrap(harvestRow(page, "0"))
        XCTAssertEqual(recordField("ready", in: file), .bool(false))
        guard case let .string(subtitle)? = recordField("subtitle", in: file) else { return XCTFail("Expected a subtitle") }
        XCTAssertTrue(subtitle.contains(L10n.tr("dictationPage.vocabulary.harvest.choose.self")), subtitle)
        XCTAssertEqual(page.makeState()["harvestCanCollect"], .bool(false))
        page.handle(event: "setHarvestSource", args: [.string("0"), .bool(true)])
        XCTAssertEqual(page.makeState()["harvestCanCollect"], .bool(false))
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(sources.count, 0)

        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user8"), .bool(true)])
        XCTAssertEqual(Array(harvestRows(page).compactMap { recordField("checked", in: $0) }.dropFirst()), [.bool(true), .bool(false)])
        guard case let .string(chosen)? = recordField("subtitle", in: try XCTUnwrap(harvestRow(page, "0"))) else { return XCTFail("Expected a subtitle") }
        XCTAssertFalse(chosen.contains(L10n.tr("dictationPage.vocabulary.harvest.choose.self")), chosen)
        XCTAssertEqual(page.makeState()["harvestCanCollect"], .bool(true))
        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user7"), .bool(true)])
        XCTAssertEqual(Array(harvestRows(page).compactMap { recordField("checked", in: $0) }.dropFirst()), [.bool(false), .bool(true)])
        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user7"), .bool(false)])
        XCTAssertEqual(Array(harvestRows(page).compactMap { recordField("checked", in: $0) }.dropFirst()), [.bool(false), .bool(false)])
        XCTAssertEqual(page.makeState()["harvestCanCollect"], .bool(false))
        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user9"), .bool(true)])
        XCTAssertEqual(page.makeState()["harvestCanCollect"], .bool(false))

        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user8"), .bool(true)])
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(sources, [[DictationHarvestSource(url: urls[0], format: .telegramChat, author: "user8")]])
    }

    func testHarvestPreviewAddNeedsACheckedRow() throws {
        let store = makeStore()
        let (page, _) = try harvestPage(store)
        let candidate = DictationImportCandidate(term: DictationTerm(written: "OlmaBek", heard: [], source: DictationTerm.imported, added: nil), origin: "Claude Code · 3", checked: false)
        page.readHarvest = { _, _, _, done in
            done(DictationHarvestResult(candidates: [candidate], total: 1, secrets: 0, common: 0, unreadable: [:]))
        }
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "importCanAdd"), .bool(false))
        page.handle(event: "addImport", args: [])
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(true))
        XCTAssertNotNil(page.state.harvestResult)
        XCTAssertEqual(store.vocabulary.entries.map(\.written), [])
        page.handle(event: "setImportRow", args: [.string("0"), .bool(true)])
        XCTAssertEqual(harvestSlot(page, "importCanAdd"), .bool(true))
        page.handle(event: "addImport", args: [])
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(false))
        XCTAssertEqual(harvestSlot(page, "showsHarvest"), .bool(false))
        XCTAssertNil(page.state.harvestFiles)
        XCTAssertEqual(store.vocabulary.entries.map(\.written), ["OlmaBek"])
    }

    func testHarvestCancelWhileReadingKeepsFilesAndAuthor() throws {
        let authors = [DictationHarvestAuthor(id: "user7", name: "Аня", messages: 3)]
        let (page, urls) = try telegramPage([DictationHarvestFileInfo(format: .telegramChat, authors: authors)])
        var finish: [@MainActor @Sendable (DictationHarvestResult?) -> Void] = []
        var cancels: [DictationHarvestCancel] = []
        page.readHarvest = { _, _, cancel, done in
            cancels.append(cancel)
            finish.append(done)
        }
        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user7"), .bool(true)])
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "harvestBusy"), .bool(true))
        page.handle(event: "cancelHarvest", args: [])
        XCTAssertTrue(cancels[0].isCancelled)
        XCTAssertEqual(harvestSlot(page, "showsHarvest"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "harvestBusy"), .bool(false))
        XCTAssertEqual(page.state.harvestFiles?.map(\.url), [urls[0]])
        XCTAssertEqual(page.state.harvestFiles?.first?.author, "user7")
        page.handle(event: "cancelHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "showsHarvest"), .bool(true))
        finish[0](DictationHarvestResult(candidates: [], total: 0, secrets: 0, common: 0, unreadable: [:]))
        XCTAssertNil(page.state.harvestResult)
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(false))
        XCTAssertEqual(harvestSlot(page, "harvestCanCollect"), .bool(true))
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(finish.count, 2)
        finish[1](nil)
        page.handle(event: "cancelHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "showsHarvest"), .bool(false))
        XCTAssertNil(page.state.harvestFiles)
        XCTAssertEqual(harvestSlot(page, "harvestStartEnabled"), .bool(true))
    }

    func testHarvestPreviewCancelReturnsToTheChosenFiles() throws {
        let authors = [DictationHarvestAuthor(id: "user7", name: "Аня", messages: 3)]
        let (page, urls) = try telegramPage([
            DictationHarvestFileInfo(format: .telegramChat, authors: authors),
            DictationHarvestFileInfo(format: .claudeCode)
        ])
        var sources: [[DictationHarvestSource]] = []
        page.readHarvest = { chosen, _, _, done in
            sources.append(chosen)
            done(DictationHarvestResult(candidates: [], total: 0, secrets: 0, common: 0, unreadable: [:]))
        }
        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user7"), .bool(true)])
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "showsHarvest"), .bool(false))
        page.handle(event: "collectHarvest", args: [])
        page.handle(event: "setHarvestSource", args: [.string("1"), .bool(false)])
        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user7"), .bool(false)])
        XCTAssertEqual(sources.count, 1)

        page.handle(event: "cancelImport", args: [])
        XCTAssertEqual(harvestSlot(page, "showsImport"), .bool(false))
        XCTAssertEqual(harvestSlot(page, "showsHarvest"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "harvestNote"), .string(""))
        XCTAssertEqual(harvestRows(page).compactMap { recordField("checked", in: $0) }, [.bool(true), .bool(true), .bool(true)])
        XCTAssertEqual(harvestSlot(page, "harvestCanCollect"), .bool(true))
        page.handle(event: "collectHarvest", args: [])
        let expected = [DictationHarvestSource(url: urls[0], format: .telegramChat, author: "user7"), DictationHarvestSource(url: urls[1], format: .claudeCode)]
        XCTAssertEqual(sources, [expected, expected])
    }

    func testHarvestSaysWhenATelegramChatIsSkipped() throws {
        let authors = [DictationHarvestAuthor(id: "user7", name: "Аня", messages: 3)]
        let (page, urls) = try telegramPage([
            DictationHarvestFileInfo(format: .telegramChat, authors: authors),
            DictationHarvestFileInfo(format: .claudeCode)
        ])
        var sources: [[DictationHarvestSource]] = []
        page.readHarvest = { chosen, _, _, done in
            sources.append(chosen)
            done(DictationHarvestResult(candidates: [], total: 0, secrets: 0, common: 0, unreadable: [:]))
        }
        page.handle(event: "setHarvestSource", args: [.string("1"), .bool(false)])
        XCTAssertEqual(harvestSlot(page, "harvestCanCollect"), .bool(false))
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(sources.count, 0)

        page.handle(event: "setHarvestSource", args: [.string("1"), .bool(true)])
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(sources, [[DictationHarvestSource(url: urls[1], format: .claudeCode)]])
        guard case let .string(note)? = harvestSlot(page, "harvestNote") else { return XCTFail("Expected the harvest note") }
        XCTAssertTrue(note.contains(L10n.tr("dictationPage.vocabulary.harvest.skipped.self", urls[0].lastPathComponent)), note)
        XCTAssertNotEqual(L10n.tr("dictationPage.vocabulary.harvest.skipped.self", "x"), "dictationPage.vocabulary.harvest.skipped.self")

        page.handle(event: "cancelImport", args: [])
        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user7"), .bool(true)])
        page.handle(event: "collectHarvest", args: [])
        guard case let .string(clean)? = harvestSlot(page, "harvestNote") else { return XCTFail("Expected the harvest note") }
        XCTAssertFalse(clean.contains(urls[0].lastPathComponent), clean)
    }

    func testHarvestTelegramAuthorSurvivesASecondFile() throws {
        let authors = [DictationHarvestAuthor(id: "user7", name: "Аня", messages: 3)]
        let (page, urls) = try telegramPage([DictationHarvestFileInfo(format: .telegramChat, authors: authors)])
        let second = tempDirectory.appendingPathComponent("history-\(UUID().uuidString).jsonl")
        try Data("{}".utf8).write(to: second)
        var sources: [[DictationHarvestSource]] = []
        page.readHarvest = { chosen, _, _, _ in sources.append(chosen) }
        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user7"), .bool(true)])
        page.chooseHarvestFiles = { done in done([second]) }
        page.inspectHarvest = { files, done in done(files.map { _ in DictationHarvestFileInfo(format: .claudeCode) }) }
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(harvestRows(page).count, 3)
        XCTAssertEqual(page.state.harvestFiles?.first?.author, "user7")
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(sources, [[
            DictationHarvestSource(url: urls[0], format: .telegramChat, author: "user7"),
            DictationHarvestSource(url: second, format: .claudeCode)
        ]])
    }

    func testHarvestActionsTitle() throws {
        let loom = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AgentHarnessApp/LoomScreens/dictation.loom")
        let lines = try String(contentsOf: loom, encoding: .utf8).components(separatedBy: "\n")
        let spinner = try XCTUnwrap(lines.firstIndex { $0.contains(".id(\"harvest-spinner\")") })
        let row = try XCTUnwrap(lines[..<spinner].lastIndex { $0.contains("SettingsRow(") })
        XCTAssertTrue(lines[row].contains("SettingsRow(title: harvestTitle)"), lines[row])

        let authors = [DictationHarvestAuthor(id: "user7", name: "Аня", messages: 3)]
        let empty = L10n.tr("dictationPage.vocabulary.harvest.title.empty")
        let reading = L10n.tr("dictationPage.vocabulary.harvest.title.reading")
        let one = L10n.tr("dictationPage.vocabulary.harvest.title.checked", 1)
        let two = L10n.tr("dictationPage.vocabulary.harvest.title.checked", 2)
        XCTAssertEqual(Set([empty, one, two, reading]).count, 4)
        XCTAssertFalse([empty, one, two, reading].contains { $0.hasPrefix("dictationPage.") || $0.contains("%") })
        XCTAssertTrue(one.contains("1") && two.contains("2"), "\(one) \(two)")

        let (single, _) = try telegramPage([DictationHarvestFileInfo(format: .telegramChat, authors: authors)])
        XCTAssertEqual(harvestSlot(single, "harvestTitle"), .string(empty))
        XCTAssertEqual(harvestSlot(single, "harvestCanCollect"), .bool(false))
        single.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user7"), .bool(true)])
        XCTAssertEqual(harvestSlot(single, "harvestTitle"), .string(one))

        let (page, _) = try telegramPage([
            DictationHarvestFileInfo(format: .telegramChat, authors: authors),
            DictationHarvestFileInfo(format: .claudeCode)
        ])
        var finish: [@MainActor @Sendable (DictationHarvestResult?) -> Void] = []
        var sources: [[DictationHarvestSource]] = []
        page.readHarvest = { chosen, _, _, done in
            sources.append(chosen)
            finish.append(done)
        }
        XCTAssertEqual(harvestSlot(page, "harvestTitle"), .string(one), "a chat without “This is me” is not counted")
        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user7"), .bool(true)])
        XCTAssertEqual(harvestSlot(page, "harvestTitle"), .string(two))
        page.handle(event: "setHarvestSource", args: [.string("1"), .bool(false)])
        XCTAssertEqual(harvestSlot(page, "harvestTitle"), .string(one))
        page.handle(event: "setHarvestSource", args: [.string("1"), .bool(true)])
        XCTAssertEqual(harvestSlot(page, "harvestTitle"), .string(two))
        XCTAssertEqual(harvestSlot(page, "harvestCanCollect"), .bool(true))
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(sources.map(\.count), [2])
        XCTAssertEqual(harvestSlot(page, "harvestTitle"), .string(reading))
        XCTAssertEqual(harvestSlot(page, "harvestBusy"), .bool(true))
        finish[0](nil)
        XCTAssertEqual(harvestSlot(page, "harvestTitle"), .string(two))
    }

    func testHarvestTelegramWithoutAccountHint() throws {
        let failure = HarnessFailure("The file is too big: export individual chats.")
        let (page, urls) = try telegramPage([
            DictationHarvestFileInfo(format: .telegram),
            DictationHarvestFileInfo(format: .telegram, failure: failure),
            DictationHarvestFileInfo(format: .telegram, own: "user7")
        ])
        var sources: [[DictationHarvestSource]] = []
        page.readHarvest = { chosen, _, _, _ in sources.append(chosen) }
        XCTAssertEqual(harvestRows(page).count, 3)
        XCTAssertEqual(harvestRows(page).compactMap { recordField("ready", in: $0) }, [.bool(false), .bool(false), .bool(true)])
        XCTAssertEqual(harvestRows(page).compactMap { recordField("checked", in: $0) }, [.bool(false), .bool(false), .bool(true)])
        guard case let .string(hint)? = recordField("subtitle", in: try XCTUnwrap(harvestRow(page, "0"))) else { return XCTFail("Expected a subtitle") }
        XCTAssertTrue(hint.contains(L10n.tr("dictationPage.vocabulary.harvest.no.account")), hint)
        guard case let .string(reason)? = recordField("subtitle", in: try XCTUnwrap(harvestRow(page, "1"))) else { return XCTFail("Expected a subtitle") }
        XCTAssertTrue(reason.contains(HarnessMessage.text(failure)), reason)
        page.handle(event: "setHarvestSource", args: [.string("0"), .bool(true)])
        page.handle(event: "setHarvestSource", args: [.string("1"), .bool(true)])
        XCTAssertEqual(harvestRows(page).compactMap { recordField("checked", in: $0) }, [.bool(false), .bool(false), .bool(true)])
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(sources, [[DictationHarvestSource(url: urls[2], format: .telegram)]])
    }

    func testHarvestWaitsForInspectionAndReading() throws {
        let store = makeStore()
        let (page, _) = try harvestPage(store)
        let second = tempDirectory.appendingPathComponent("second-\(UUID().uuidString).jsonl")
        try Data("{}".utf8).write(to: second)
        var pending: [() -> Void] = []
        page.inspectHarvest = { files, done in
            pending.append { done(files.map { _ in DictationHarvestFileInfo(format: .claudeCode) }) }
        }
        var chooseCalls = 0
        page.chooseHarvestFiles = { done in
            chooseCalls += 1
            done([second])
        }
        var reads = 0
        var finish: [@MainActor @Sendable (DictationHarvestResult?) -> Void] = []
        page.readHarvest = { _, _, _, done in
            reads += 1
            finish.append(done)
        }
        XCTAssertEqual(harvestSlot(page, "harvestCanCollect"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "harvestAddEnabled"), .bool(true))
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(chooseCalls, 1)
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(harvestSlot(page, "harvestCanCollect"), .bool(false))
        XCTAssertEqual(harvestSlot(page, "harvestAddEnabled"), .bool(false))
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(reads, 0)
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(chooseCalls, 1)

        pending.removeFirst()()
        XCTAssertEqual(harvestSlot(page, "harvestCanCollect"), .bool(true))
        XCTAssertEqual(harvestSlot(page, "harvestAddEnabled"), .bool(true))
        page.handle(event: "collectHarvest", args: [])
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(harvestSlot(page, "harvestAddEnabled"), .bool(false))
        page.handle(event: "addHarvestFile", args: [])
        XCTAssertEqual(chooseCalls, 1)
    }

    func testHarvestTelegramChatFileRowShowsChoice() throws {
        let authors = [DictationHarvestAuthor(id: "user7", name: "Аня", messages: 3)]
        let (page, _) = try telegramPage([DictationHarvestFileInfo(format: .telegramChat, authors: authors)])
        XCTAssertEqual(recordField("checked", in: try XCTUnwrap(harvestRow(page, "0"))), .bool(false))
        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user7"), .bool(true)])
        XCTAssertEqual(recordField("checked", in: try XCTUnwrap(harvestRow(page, "0"))), .bool(true))
        page.handle(event: "setHarvestAuthor", args: [.string("0"), .string("user7"), .bool(false)])
        XCTAssertEqual(recordField("checked", in: try XCTUnwrap(harvestRow(page, "0"))), .bool(false))
    }

    func testImportStartDimsWhileHarvestReads() throws {
        let loom = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AgentHarnessApp/LoomScreens/dictation.loom")
        let text = try String(contentsOf: loom, encoding: .utf8)
        let line = try XCTUnwrap(text.components(separatedBy: "\n").first { $0.contains(".id(\"import-start\")") })
        XCTAssertTrue(line.contains(".opacity(harvestStartEnabled ? 1 : 0.45).disabled(!harvestStartEnabled)"), line)
    }

    func testAddImportRetriesAfterAnExternalEdit() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let file = store.url.deletingLastPathComponent().appendingPathComponent("vocabulary.json")
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        page.readImport = { done in
            done([DictationImportCandidate(term: DictationTerm(written: "Lanivor", heard: [], source: DictationTerm.imported, added: nil), origin: "Handy", checked: true)], nil)
        }
        page.handle(event: "startImport", args: [])
        let other = DictationVocabularyStore(url: file)
        other.update { $0 + [DictationTerm(written: "Fresh", heard: ["fresh"], source: "manual", added: nil)] }
        page.handle(event: "addImport", args: [])
        XCTAssertNil(page.state.importCandidates)
        XCTAssertEqual(DictationVocabularyStore(url: file).entries.map(\.written), ["Fresh", "Lanivor"])
    }

    func testVocabularyFieldPicksUpExternalEdit() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let file = store.url.deletingLastPathComponent().appendingPathComponent("vocabulary.json")
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        page.handle(event: "setVocabulary", args: [.string("old -> Old")])
        let pending = try XCTUnwrap(page.state.vocabularyPending)
        let other = DictationVocabularyStore(url: file)
        other.update { $0 + [DictationTerm(written: "Fresh", heard: ["fresh"], source: "manual", added: nil)] }
        guard case let .string(text)? = page.makeState()["vocabulary"] else {
            return XCTFail("Expected vocabulary")
        }
        XCTAssertEqual(text, DictationVocabulary.render(other.entries))
        XCTAssertEqual(text, "fresh → Fresh")
        XCTAssertTrue(pending.isCancelled)
        XCTAssertNil(page.state.vocabularyPending)
        XCTAssertNil(page.state.vocabularyDraft)
    }

    func testRendersAndSyncsAcrossPreviewStates() throws {
        for (name, preview) in SettingsPagesTests.states {
            let controller = HarnessController.preview(preview)
            let store = makeStore()
            let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
            let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))

            view.layoutSubtreeIfNeeded()
            view.loomView.updateNow()
            view.syncState()
            view.updateTheme()

            XCTAssertEqual(view.page.screenID, "dictation", name)
            XCTAssertEqual(view.loomView.runtime.value(of: "enabled"), .bool(store.settings.enabled), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "showsSetup"), .bool(!store.settings.onboarding.complete), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "moreOptions"), .bool(false), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "cleanUp"), .bool(store.settings.cleanUp), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "sounds"), .bool(store.settings.sounds), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "soundVolume"), .double(store.settings.soundVolume), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "typeAsYouSpeak"), .bool(store.settings.typesAsYouSpeak), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "restoreClipboard"), .bool(store.settings.restoreClipboard), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "copyOnly"), .bool(store.settings.copyOnly), name)
        }
    }

    func testTopCardAndPermissionRowsAndActions() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        var invalidations = 0
        var enabledCalls: [Bool] = []
        var onboardingCalls = 0
        var reopenCalls = 0
        var allowedKinds: [DictationPermissionKind] = []
        var listenerFailed = true
        var permissionStatus = DictationPermissionStatus(
            microphone: .needsRequest,
            accessibility: .needsSettings,
            speechRecognition: .needsRestart
        )

        let page = DictationLoomPage(controller: controller, store: store, invalidate: { invalidations += 1 })
        page.isListenerFailed = { listenerFailed }
        page.readPermissions = { permissionStatus }
        page.setEnabled = { enabledCalls.append($0) }
        page.showOnboarding = { onboardingCalls += 1 }
        page.reopenDictation = { reopenCalls += 1 }
        page.allowPermission = { allowedKinds.append($0) }

        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "showsSetup"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "showsReopen"), .bool(true))

        guard case let .list(items)? = view.loomView.runtime.value(of: "permissions") else {
            return XCTFail("Expected permissions list")
        }
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(recordField("id", in: items[0]), .string("microphone"))
        XCTAssertEqual(recordField("buttonTitle", in: items[0]), .string(L10n.tr("dictationOnboardingView.allow")))
        XCTAssertEqual(recordField("id", in: items[1]), .string("accessibility"))
        XCTAssertEqual(recordField("buttonTitle", in: items[1]), .string(L10n.tr("dictationOnboardingView.allow")))
        XCTAssertEqual(recordField("id", in: items[2]), .string("speechRecognition"))
        XCTAssertEqual(recordField("buttonTitle", in: items[2]), .string(""))
        if case let .string(speechSubtitle)? = recordField("subtitle", in: items[2]) {
            XCTAssertTrue(speechSubtitle.hasSuffix(L10n.tr("dictationPage.needs.a.restart")))
        } else {
            XCTFail("Expected speech subtitle")
        }

        store.accessibilityStale = true
        view.syncState()
        if case let .list(staleItems)? = view.loomView.runtime.value(of: "permissions") {
            XCTAssertEqual(recordField("buttonTitle", in: staleItems[1]), .string(L10n.tr("dictationOnboardingView.still.grey.fix.it")))
            XCTAssertEqual(recordField("subtitle", in: staleItems[1]), .string(L10n.tr("dictationPage.an.older.entry.for.this.app.can.keep")))
        } else {
            XCTFail("Expected permissions list after stale update")
        }

        page.handle(event: "setEnabled", args: [.bool(true)])
        page.handle(event: "showOnboarding", args: [])
        page.handle(event: "reopen", args: [])
        page.handle(event: "allowPermission", args: [.string("microphone")])
        page.handle(event: "allowPermission", args: [.string("accessibility")])
        page.handle(event: "allowPermission", args: [.string("speechRecognition")])

        XCTAssertEqual(enabledCalls, [true])
        XCTAssertEqual(onboardingCalls, 1)
        XCTAssertEqual(reopenCalls, 1)
        XCTAssertEqual(allowedKinds, [.microphone, .accessibility, .speechRecognition])
        XCTAssertGreaterThanOrEqual(invalidations, 4)

        listenerFailed = false
        store.update { $0.onboarding.complete = true }
        permissionStatus = DictationPermissionStatus(microphone: .ready, accessibility: .ready, speechRecognition: .ready)
        view.syncState()

        XCTAssertEqual(view.loomView.runtime.value(of: "showsSetup"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "showsReopen"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "permissions"), .list([]))
    }

    func testShortcutRecorderSideModeAndCancelFlows() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let pageState = DictationPageState()
        defer {
            pageState.shortcut.stop()
            pageState.cancel.stop()
        }

        var invalidations = 0
        var presentedMenu: [DictatorLoomMenuItem] = []

        let page = DictationLoomPage(controller: controller, state: pageState, store: store, invalidate: { invalidations += 1 })
        page.presentMenu = { presentedMenu = $0 }

        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        // Default shortcut is Option (standalone modifier), so side selector is shown.
        XCTAssertEqual(view.loomView.runtime.value(of: "showsShortcutSide"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "showsCancelShortcut"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "shortcutRecording"), .bool(false))

        // Start and stop main shortcut recorder.
        page.handle(event: "toggleShortcutRecorder", args: [])
        view.syncState()
        XCTAssertEqual(pageState.shortcut.phase, .recording)
        XCTAssertEqual(view.loomView.runtime.value(of: "shortcutRecording"), .bool(true))
        XCTAssertEqual(
            view.loomView.runtime.value(of: "shortcutButtonTitle"),
            .string(L10n.tr("shortcutRecorder.press.shortcut"))
        )

        page.handle(event: "toggleShortcutRecorder", args: [])
        view.syncState()
        XCTAssertEqual(pageState.shortcut.phase, .idle)
        XCTAssertEqual(view.loomView.runtime.value(of: "shortcutRecording"), .bool(false))

        // Change standalone modifier side via Segments event.
        page.handle(event: "setShortcutSide", args: [.int(0)])
        view.syncState()
        XCTAssertEqual(store.settings.shortcut.standaloneSide, .left)
        XCTAssertEqual(view.loomView.runtime.value(of: "shortcutSideIndex"), .int(0))

        page.handle(event: "setShortcutSide", args: [.int(2)])
        view.syncState()
        XCTAssertEqual(store.settings.shortcut.standaloneSide, .right)
        XCTAssertEqual(view.loomView.runtime.value(of: "shortcutSideIndex"), .int(2))

        // Open shortcut mode menu and pick .tap so cancel shortcut appears.
        page.handle(event: "openShortcutModeMenu", args: [])
        XCTAssertEqual(presentedMenu.count, DictationShortcutMode.allCases.count)
        let tapIndex = try XCTUnwrap(DictationShortcutMode.allCases.firstIndex(of: .tap))
        presentedMenu[tapIndex].action()
        view.syncState()

        XCTAssertEqual(store.settings.mode, .tap)
        XCTAssertEqual(view.loomView.runtime.value(of: "showsCancelShortcut"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "showsCancelDefault"), .bool(false))

        // Toggle cancel recorder on and off.
        page.handle(event: "toggleCancelRecorder", args: [])
        view.syncState()
        XCTAssertEqual(pageState.cancel.phase, .recording)
        XCTAssertEqual(view.loomView.runtime.value(of: "cancelRecording"), .bool(true))

        page.handle(event: "toggleCancelRecorder", args: [])
        view.syncState()
        XCTAssertEqual(pageState.cancel.phase, .idle)

        // Custom cancel binding shows Restore Default and clicking restores it.
        store.update { $0.cancel = .option }
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "showsCancelDefault"), .bool(true))

        page.handle(event: "restoreCancelDefault", args: [])
        view.syncState()
        XCTAssertEqual(store.settings.cancel, .cancelDefault)
        XCTAssertEqual(view.loomView.runtime.value(of: "showsCancelDefault"), .bool(false))

        // Double-tap mode on a modifier-only shortcut shows its unavailable reason.
        let doubleTapIndex = try XCTUnwrap(DictationShortcutMode.allCases.firstIndex(of: .doubleTap))
        page.handle(event: "selectShortcutMode", args: [.int(doubleTapIndex)])
        view.syncState()
        XCTAssertEqual(
            view.loomView.runtime.value(of: "shortcutModeSubtitle"),
            .string(DictationShortcutMode.doubleTap.unavailableReason(for: store.settings.shortcut) ?? "")
        )
        XCTAssertGreaterThan(invalidations, 0)
    }

    func testSpeechEngineLanguageWhisperTinyasrAndInstallProgress() throws {
        var preview = try previewState(named: "ready")
        preview.provisioned = true
        let controller = HarnessController.preview(preview)
        let store = makeStore()
        let pageState = DictationPageState()

        var engineStatus: DictationPageEngineStatus = .ready
        var whisperStatus: DictationWhisperStatus = .notInstalled
        var tinyStatus: DictationTinyStatus = .notInstalled
        var installWhisperCalls = 0
        var installTinyCalls: [Bool] = []
        var retryTinyCalls = 0
        var startAgentCalls = 0
        var cancelInstallCalls = 0
        var activeProgress: [String: PluginInstallProgress] = [:]
        var presentedMenu: [DictatorLoomMenuItem] = []
        var pickedLanguageArgs: (String, [PickerLoomPanel.Option], String, (String) -> Void)?

        var providers = DictationPageProviders()
        providers.engine = { engineStatus }
        providers.whisper = { whisperStatus }
        providers.tiny = { tinyStatus }
        providers.languages = {
            [
                DictationChoice(id: "en-US", title: "English (United States)"),
                DictationChoice(id: "ru-RU", title: "Russian (Russia)")
            ]
        }
        providers.engineLanguages = { "English, Russian" }
        providers.installWhisper = { installWhisperCalls += 1 }
        providers.installTiny = { installTinyCalls.append($0) }
        providers.retryTiny = { retryTinyCalls += 1 }
        providers.startAgent = { startAgentCalls += 1 }
        store.providers = providers

        let page = DictationLoomPage(controller: controller, state: pageState, store: store, invalidate: {})
        page.readInstallProgress = { activeProgress[$0] }
        page.cancelInstall = { cancelInstallCalls += 1 }
        page.presentMenu = { presentedMenu = $0 }
        page.presentLanguagePicker = { title, options, selected, _, choose in
            pickedLanguageArgs = (title, options, selected, choose)
        }

        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "engineSubtitle"), .string("English, Russian"))
        XCTAssertEqual(view.loomView.runtime.value(of: "whisperMode"), .string("button"))
        XCTAssertEqual(view.loomView.runtime.value(of: "whisperButtonEnabled"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "tinyMode"), .string("button"))
        XCTAssertEqual(view.loomView.runtime.value(of: "tinyButtonEnabled"), .bool(true))

        // Engine menu selection.
        page.handle(event: "openEngineMenu", args: [])
        XCTAssertEqual(presentedMenu.count, 4)
        presentedMenu[2].action()
        view.syncState()
        XCTAssertEqual(store.settings.engine, .whisper)
        XCTAssertEqual(
            view.loomView.runtime.value(of: "engineTitle"),
            .string(L10n.tr("dictationOnboardingView.whisper.in.the.agent.s.vm"))
        )

        // Language picker selection and invalid-id guard.
        page.handle(event: "pickLanguage", args: [])
        let pickerArgs = try XCTUnwrap(pickedLanguageArgs)
        XCTAssertEqual(pickerArgs.1.map(\.id), ["", "en-US", "ru-RU"])
        pickerArgs.3("ru-RU")
        view.syncState()
        XCTAssertEqual(store.settings.locale, "ru-RU")
        XCTAssertEqual(view.loomView.runtime.value(of: "languageTitle"), .string("Russian (Russia)"))

        page.handle(event: "selectLanguage", args: [.string("xx-UNKNOWN")])
        XCTAssertEqual(store.settings.locale, "ru-RU")

        page.handle(event: "selectLanguage", args: [.string("")])
        view.syncState()
        XCTAssertNil(store.settings.locale)
        XCTAssertEqual(view.loomView.runtime.value(of: "languageTitle"), .string(L10n.tr("dictationOnboardingView.automatic")))

        // Whisper & tinyasr actions across statuses.
        page.handle(event: "whisperAction", args: [])
        page.handle(event: "tinyAction", args: [])
        XCTAssertEqual(installWhisperCalls, 1)
        XCTAssertEqual(installTinyCalls, [false])

        whisperStatus = .agentStopped
        tinyStatus = .ready("abcdef123456")
        engineStatus = .downloading(0.42)
        store.refreshStatus()
        view.syncState()

        XCTAssertEqual(view.loomView.runtime.value(of: "engineSubtitle"), .string(L10n.tr("dictationPage.downloading", L10n.argument(42))))
        XCTAssertEqual(view.loomView.runtime.value(of: "tinyButtonTitle"), .string(L10n.tr("dictationPage.update.to.latest")))

        page.handle(event: "whisperAction", args: [])
        page.handle(event: "tinyAction", args: [])
        XCTAssertEqual(startAgentCalls, 1)
        XCTAssertEqual(installTinyCalls, [false, true])

        // Active install progress enables ticking and shows progress bar + cancel action.
        var whisperProgress = PluginInstallProgress(plugin: "whisper", name: "Whisper", stage: .model)
        whisperProgress.apply(.guest("\(PluginInstallProgress.marker) stage=model bytes=50000000 total=100000000"))
        activeProgress["whisper"] = whisperProgress
        view.syncState()

        XCTAssertTrue(pageState.ticks)
        XCTAssertEqual(view.loomView.runtime.value(of: "whisperMode"), .string("spinner"))
        if case let .list(installs)? = view.loomView.runtime.value(of: "installs"), let first = installs.first {
            XCTAssertEqual(recordField("id", in: first), .string("whisper"))
            XCTAssertEqual(recordField("mode", in: first), .string("active"))
            XCTAssertEqual(recordField("hasFraction", in: first), .bool(true))
        } else {
            XCTFail("Expected active whisper install record")
        }

        page.handle(event: "cancelInstall", args: [])
        XCTAssertEqual(cancelInstallCalls, 1)

        // Failed tinyasr install while tiny is already ready shows kept-working note and log toggle.
        activeProgress.removeAll()
        var tinyProgress = PluginInstallProgress(plugin: HarnessPlugins.tinyasrId, name: "tinyasr", stage: .installing)
        tinyProgress.apply(.guest("compiler error on line 42"))
        tinyProgress.apply(.failed("build failed"))
        activeProgress[HarnessPlugins.tinyasrId] = tinyProgress
        view.syncState()

        XCTAssertFalse(pageState.ticks)
        if case let .list(installs)? = view.loomView.runtime.value(of: "installs"), let first = installs.first {
            XCTAssertEqual(recordField("mode", in: first), .string("failed"))
            XCTAssertEqual(
                recordField("failureNote", in: first),
                .string(L10n.tr("dictationPage.the.version.you.have.keeps.working"))
            )
            XCTAssertEqual(recordField("hasLog", in: first), .bool(true))
            XCTAssertEqual(recordField("logText", in: first), .string(""))
        } else {
            XCTFail("Expected failed tinyasr install record")
        }

        page.handle(event: "toggleInstallLog", args: [])
        view.syncState()
        XCTAssertTrue(pageState.showsLog)
        XCTAssertEqual(view.loomView.runtime.value(of: "showsLog"), .bool(true))
        if case let .list(installs)? = view.loomView.runtime.value(of: "installs"), let first = installs.first {
            XCTAssertEqual(recordField("logText", in: first), .string("compiler error on line 42"))
        }

        page.handle(event: "retryInstall", args: [.string(HarnessPlugins.tinyasrId)])
        page.handle(event: "retryInstall", args: [.string("whisper")])
        XCTAssertEqual(retryTinyCalls, 1)
        XCTAssertEqual(installWhisperCalls, 2)
    }

    func testCleanUpMoreOptionsRevealMicrophoneFeedbackAndPasting() throws {
        var preview = try previewState(named: "ready")
        preview.model = "gpt-5"
        let controller = HarnessController.preview(preview)
        let store = makeStore()
        let pageState = DictationPageState()

        var providers = DictationPageProviders()
        providers.microphones = {
            [
                DictationChoice(id: "mic-1", title: "Studio Mic"),
                DictationChoice(id: "mic-2", title: "USB Headset")
            ]
        }
        store.providers = providers

        var presentedMenu: [DictatorLoomMenuItem] = []
        var aiStatus = "available"
        let page = DictationLoomPage(controller: controller, state: pageState, store: store, invalidate: {})
        page.presentMenu = { presentedMenu = $0 }
        page.onDeviceAIStatus = { aiStatus }

        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        // Clean up toggle and on-device vs cloud route text.
        if case let .string(subtitle)? = view.loomView.runtime.value(of: "cleanUpSubtitle") {
            XCTAssertTrue(subtitle.contains(L10n.tr("dictationPage.it.tries.this.mac.first.when.apple.intelligence", L10n.argument("gpt-5"))))
        } else {
            XCTFail("Expected cleanUpSubtitle")
        }

        aiStatus = "unavailable"
        page.handle(event: "setCleanUp", args: [.bool(true)])
        view.syncState()
        XCTAssertTrue(store.settings.cleanUp)
        XCTAssertEqual(view.loomView.runtime.value(of: "cleanUp"), .bool(true))
        if case let .string(subtitle)? = view.loomView.runtime.value(of: "cleanUpSubtitle") {
            XCTAssertTrue(subtitle.contains(L10n.tr("dictationPage.the.text.goes.to.so.the.agent.has", L10n.argument("gpt-5"))))
        }

        // Reveal expands moreOptions on "dictation.microphone".
        XCTAssertEqual(view.loomView.runtime.value(of: "moreOptions"), .bool(false))
        view.reveal("dictation.microphone")
        XCTAssertTrue(pageState.moreOptions)
        XCTAssertEqual(view.loomView.runtime.value(of: "moreOptions"), .bool(true))

        // Toggle moreOptions collapses and re-expands.
        page.handle(event: "toggleMoreOptions", args: [])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "moreOptions"), .bool(false))
        page.handle(event: "toggleMoreOptions", args: [])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "moreOptions"), .bool(true))

        // Microphone device menu, Bluetooth toggle, and microphone-use menu.
        page.handle(event: "openMicrophoneMenu", args: [])
        XCTAssertEqual(presentedMenu.count, 3)
        presentedMenu[1].action()
        view.syncState()
        XCTAssertEqual(store.settings.microphone, "mic-1")
        XCTAssertEqual(view.loomView.runtime.value(of: "microphoneTitle"), .string("Studio Mic"))

        page.handle(event: "setAvoidBluetoothMicrophone", args: [.bool(false)])
        view.syncState()
        XCTAssertFalse(store.settings.avoidBluetoothMicrophone)

        page.handle(event: "openMicrophoneUseMenu", args: [])
        XCTAssertEqual(presentedMenu.count, 2)
        presentedMenu[1].action()
        view.syncState()
        XCTAssertFalse(store.settings.releaseMicrophoneWhileIdle)
        XCTAssertEqual(view.loomView.runtime.value(of: "releaseMicrophoneWhileIdle"), .bool(false))

        // Feedback: sounds guard, volume clamping while enabled, mute other audio, HUD position/placement, processing look.
        page.handle(event: "setSounds", args: [.bool(false)])
        let volumeBeforeDisabled = store.settings.soundVolume
        page.handle(event: "setSoundVolume", args: [.double(1.5)])
        page.handle(event: "setMuteOtherAudio", args: [.bool(true)])
        view.syncState()
        XCTAssertFalse(store.settings.sounds)
        XCTAssertEqual(store.settings.soundVolume, volumeBeforeDisabled)
        XCTAssertTrue(store.settings.muteOtherAudio)

        page.handle(event: "setSounds", args: [.bool(true)])
        page.handle(event: "setSoundVolume", args: [.double(1.5)])
        XCTAssertEqual(store.settings.soundVolume, 1.0)
        page.handle(event: "setSoundVolume", args: [.double(-0.2)])
        XCTAssertEqual(store.settings.soundVolume, 0.0)

        page.handle(event: "openHudPositionMenu", args: [])
        XCTAssertEqual(presentedMenu.count, 3)
        presentedMenu[1].action() // .bottom
        view.syncState()
        XCTAssertEqual(store.settings.hudPosition, .bottom)
        XCTAssertEqual(view.loomView.runtime.value(of: "showsHudPlacement"), .bool(false))

        page.handle(event: "selectHudPosition", args: [.int(0)]) // .top
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "showsHudPlacement"), .bool(true))

        page.handle(event: "openHudPlacementMenu", args: [])
        XCTAssertGreaterThanOrEqual(presentedMenu.count, 2)
        presentedMenu[1].action() // .menuBar
        view.syncState()
        XCTAssertEqual(store.settings.hudPlacement, .menuBar)

        page.handle(event: "openProcessingLookMenu", args: [])
        XCTAssertEqual(presentedMenu.count, 3)
        presentedMenu[2].action() // .sweep
        view.syncState()
        XCTAssertEqual(store.settings.processingLook, .sweep)

        // Pasting toggles.
        page.handle(event: "setTypeAsYouSpeak", args: [.bool(false)])
        page.handle(event: "setRestoreClipboard", args: [.bool(false)])
        page.handle(event: "setCopyOnly", args: [.bool(true)])
        view.syncState()
        XCTAssertFalse(store.settings.typesAsYouSpeak)
        XCTAssertFalse(store.settings.restoreClipboard)
        XCTAssertTrue(store.settings.copyOnly)
    }
}
