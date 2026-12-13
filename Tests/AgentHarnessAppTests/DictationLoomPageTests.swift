import AppKit
import HarnessCore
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

    private var vocabularyFile: URL {
        tempDirectory.appendingPathComponent("vocabulary.json")
    }

    private func makeStore() -> DictationSettingsStore {
        let url = tempDirectory.appendingPathComponent("dictation-\(UUID().uuidString).json")
        return DictationSettingsStore(url: url, vocabularyURL: vocabularyFile)
    }

    private func previewState(named name: String) throws -> HarnessController.PreviewState {
        try XCTUnwrap(SettingsPagesTests.states.first { $0.0 == name }?.1, "Missing preview state \(name)")
    }

    private func recordField(_ field: String, in record: Value) -> Value? {
        guard case let .record(fields) = record else { return nil }
        return fields[field]
    }

    func testFeedbackVolumeUsesTheSmallNativeSliderAndWritesThroughLoom() throws {
        let store = makeStore()
        store.update {
            $0.sounds = true
            $0.soundVolume = 0.35
        }
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let state = DictationPageState()
        state.moreOptions = true
        let page = DictationLoomPage(controller: controller, state: state, store: store, invalidate: {})
        let view = try DictatorLoomPageView(page: page)
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        view.layoutSubtreeIfNeeded()
        let loom = view.loomView
        loom.updateNow()
        let element = try XCTUnwrap(loom.element(id: "feedback-volume"))
        let offset = loom.absoluteFrame(element).minY - 200
        XCTAssertTrue(loom.scroll(id: "page-scroll", toOffset: offset, animated: false))
        loom.updateNow()
        let slider = try XCTUnwrap(loom.nativeView(for: element) as? NSSlider)
        XCTAssertEqual(slider.controlSize, .small)
        XCTAssertEqual(slider.bounds.size, NSSize(width: 200, height: 22))
        XCTAssertTrue(slider.isContinuous)
        XCTAssertEqual(slider.doubleValue, 0.35, accuracy: 0.001)
        XCTAssertEqual(slider.accessibilityLabel(), L10n.tr("dictationPage.volume"))

        slider.doubleValue = 0.68
        XCTAssertTrue(slider.sendAction(slider.action, to: slider.target))
        view.syncState()
        XCTAssertEqual(store.settings.soundVolume, 0.68, accuracy: 0.001)

        page.handle(event: "setSounds", args: [.bool(false)])
        view.syncState()
        XCTAssertFalse(slider.isEnabled)
        slider.doubleValue = 0.12
        _ = slider.sendAction(slider.action, to: slider.target)
        XCTAssertEqual(store.settings.soundVolume, 0.68, accuracy: 0.001)
    }

    func testLocalHistoryActionsAndPersistence() throws {
        let store = makeStore()
        let controller = HarnessController.preview(try previewState(named: "ready"))
        var copied = ""
        let history = DictationHistory { copied = $0 }
        let page = DictationLoomPage(controller: controller, store: store, history: history, invalidate: {})
        var options: [DictatorLoomMenuItem] = []
        page.presentMenu = { options = $0 }
        page.handle(event: "openHistoryMenu", args: [])
        XCTAssertEqual(options.map(\.selected), [false, true, false, false])
        try XCTUnwrap(options.last).action()
        XCTAssertEqual(store.settings.historyLimit, .ten)
        XCTAssertEqual(DictationSettings.load(from: store.url).historyLimit, .ten)
        history.record("hello", outcome: .typed, secure: false)
        history.record("second", outcome: .pasted, secure: false)
        XCTAssertEqual(page.makeState()["historyRows"], .list([]))
        page.handle(event: "toggleHistory", args: [])
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        let id = try XCTUnwrap(history.entries.first?.id)
        page.handle(event: "expandEntry", args: [.string(id)])
        guard case let .list(rows) = page.makeState()["historyRows"] else { return XCTFail() }
        view.syncState()
        view.loomView.updateNow()
        XCTAssertEqual(view.loomView.runtime.value(of: "historyRows"), .list(rows))
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(recordField("expanded", in: rows[0]), .bool(true))
        page.handle(event: "copyEntry", args: [.string(id)])
        XCTAssertEqual(copied, "second")
        let settingsData = try Data(contentsOf: store.url)
        XCTAssertFalse(String(decoding: settingsData, as: UTF8.self).contains("second"))
        page.handle(event: "removeEntry", args: [.string(id)])
        XCTAssertEqual(history.lastText, "hello")
        page.handle(event: "clearHistory", args: [])
        XCTAssertEqual(page.makeState()["hasHistory"], .bool(false))
        XCTAssertEqual(page.makeState()["historyRows"], .list([]))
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
            "quickAskSubtitle",
            "quickAskCapsText",
            "quickAskButtonTitle",
            "quickAskButtonEnabled",
            "quickAskRecording",
            "showsClearQuickAsk",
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
            "importSubtitle"
        ]
        XCTAssertTrue(expected.isSubset(of: slotNames))
    }

    func testVocabularyFieldSavesAfterPauseAndShowsRejected() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let file = vocabularyFile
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

    func testVocabularySubtitleShowsDraftRejectionsFirstAndCountsRemainingStoredRows() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let lines = [
            "first saved fixture spans six words",
            "second saved fixture spans six words",
            "third saved fixture spans six words",
        ]
        XCTAssertTrue(store.vocabulary.update { _ in
            lines.map { DictationTerm(written: $0, heard: [], source: DictationTerm.manual, added: nil) }
        })
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        let draft = "draft -> first -> second"
        page.state.vocabularyRejected = [(draft, .arrows)]

        guard case let .string(subtitle)? = page.makeState()["vocabularySubtitle"] else {
            return XCTFail("Expected vocabularySubtitle")
        }
        let arrows = L10n.tr("dictationPage.vocabulary.reason.arrows")
        let words = L10n.tr("dictationPage.vocabulary.reason.words")
        let shown = "\(draft) – \(arrows); \(lines[0]) – \(words); \(lines[1]) – \(words) +1"
        let format = L10n.tr("dictationPage.vocabulary.format")
        XCTAssertEqual(subtitle, format + "\n" + L10n.tr("dictationPage.vocabulary.rejected", shown))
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
        let file = vocabularyFile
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
        let file = vocabularyFile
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
        let file = vocabularyFile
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
            candidate("git", heard: ["гит"], origin: "Handy", checked: false, reason: DictationVocabularyImport.notTerm),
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
            done([DictationImportCandidate(term: DictationTerm(written: "VS Code", heard: ["vs code"], source: DictationTerm.imported, added: nil), origin: "Handy", checked: true)], nil)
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

    func testImportSourceReadsHandy() throws {
        let folder = tempDirectory.appendingPathComponent("import-sources-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let none = DictationLoomPage.readImportSource(handy: folder.appendingPathComponent("missing"))
        XCTAssertEqual(none.found, [])
        XCTAssertNil(none.error)

        let handy = folder.appendingPathComponent("settings_store.json")
        try Data("{\"settings\": {\"custom_words\": [\"Lanivor\"]}}".utf8).write(to: handy)
        let read = DictationLoomPage.readImportSource(handy: handy)
        XCTAssertEqual(read.found.map(\.term.written), ["Lanivor"])
        XCTAssertNil(read.error)

        try Data("{broken".utf8).write(to: handy)
        let broken = DictationLoomPage.readImportSource(handy: handy)
        XCTAssertEqual(broken.found, [])
        XCTAssertEqual(broken.error, HarnessMessage.text(DictationVocabularyImport.handyUnreadable()))
    }

    func testUnreadableVocabularyIsMovedAsideAndLogged() throws {
        try Data("{broken".utf8).write(to: vocabularyFile)
        let journalFile = tempDirectory.appendingPathComponent("journal.log")
        let journal = Journal(url: journalFile)
        let store = DictationSettingsStore(url: tempDirectory.appendingPathComponent("dictation.json"), vocabularyURL: vocabularyFile, journal: journal)
        XCTAssertEqual(store.vocabulary.entries, [])
        journal.flush()
        let log = try String(contentsOf: journalFile, encoding: .utf8)
        XCTAssertTrue(log.contains("vocabulary.json couldn't be read"), log)
        XCTAssertFalse(FileManager.default.fileExists(atPath: vocabularyFile.path))
        let aside = try FileManager.default.contentsOfDirectory(atPath: tempDirectory.path).filter { $0.hasPrefix("vocabulary.unreadable-") }
        XCTAssertEqual(aside.count, 1)
    }

    func testAddImportRefreshesConflictsWithPendingVocabularyEdits() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        let data = Data(#"{"settings":{"custom_words":["Blue Crane","Lanivor"]}}"#.utf8)
        let found = try XCTUnwrap(DictationVocabularyImport.handy(data, now: Date()))
        page.readImport = { done in done(found, nil) }
        page.handle(event: "startImport", args: [])
        XCTAssertEqual(page.state.importCandidates?.map(\.checked), [true, true])

        page.handle(event: "setVocabulary", args: [.string("Crane Lake -> Aurora")])
        page.handle(event: "addImport", args: [])
        let saved = DictationVocabularyStore(url: vocabularyFile)
        XCTAssertEqual(saved.entries.map(\.written), ["Aurora"])
        XCTAssertTrue(saved.current.rejected.isEmpty)
        let rows = try XCTUnwrap(page.state.importCandidates)
        XCTAssertEqual(rows.map(\.term.written), ["Lanivor", "Blue Crane"])
        XCTAssertEqual(rows.map(\.checked), [true, false])
        XCTAssertEqual(rows.last?.reason, DictationVocabularyImport.conflict)

        page.handle(event: "addImport", args: [])
        XCTAssertNil(page.state.importCandidates)
        XCTAssertEqual(DictationVocabularyStore(url: vocabularyFile).entries.map(\.written), ["Aurora", "Lanivor"])
        XCTAssertEqual(store.vocabulary.current.terms, ["Lanivor"])
    }

    func testAddImportRechecksCapacityAfterAnExternalEdit() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        let word = DictationTerm(written: "Lanivor", heard: [], source: DictationTerm.imported, added: nil)
        page.readImport = { done in
            done([DictationImportCandidate(term: word, origin: "Handy", checked: true)], nil)
        }
        page.handle(event: "startImport", args: [])
        let other = DictationVocabularyStore(url: vocabularyFile)
        let entries = (0 ..< DictationVocabulary.maximumLines).map {
            DictationTerm(written: "existing\($0)", heard: [], source: DictationTerm.manual, added: nil)
        }
        XCTAssertTrue(other.update { _ in entries })
        page.handle(event: "addImport", args: [])
        XCTAssertEqual(DictationVocabularyStore(url: vocabularyFile).entries.count, entries.count)
        XCTAssertTrue(store.vocabulary.current.rejected.isEmpty)
        XCTAssertEqual(page.makeState()["showsImport"], .bool(true))
        XCTAssertEqual(page.makeState()["importCanAdd"], .bool(false))
    }

    func testAddImportRetriesAfterAnExternalEdit() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let file = vocabularyFile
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
        let file = vocabularyFile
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

    func testQuickAskAndWhisperLanguageUpdatesAreAtomic() {
        let store = makeStore()
        let ask = ShortcutBinding(modifiers: ShortcutModifiers(control: .either, shift: .either), keyCode: ShortcutKeys.space, keyLabel: "Space")
        XCTAssertTrue(store.update {
            $0.quickAskShortcut = ask
            $0.locale = "ru-RU"
            $0.whisperLanguages = ["ru", "uk", "en"]
        })
        XCTAssertEqual(store.settings.whisperLanguages, ["uk", "en"])
        XCTAssertFalse(store.update {
            $0.shortcut = ask
            $0.locale = nil
        })
        XCTAssertEqual(store.settings.locale, "ru-RU")
        XCTAssertEqual(DictationSettings.load(from: store.url).whisperLanguages, ["uk", "en"])
        XCTAssertTrue(store.update { $0.locale = nil })
        let saved = DictationSettings.load(from: store.url)
        XCTAssertTrue(saved.whisperLanguages.isEmpty)
        XCTAssertEqual(saved.quickAskShortcut, ask)
    }

    func testQuickAskRecorderAndRemovingTheShortcut() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let store = makeStore()
        let state = DictationPageState()
        let page = DictationLoomPage(controller: controller, state: state, store: store, invalidate: {})
        let view = try DictatorLoomPageView(page: page)
        defer {
            state.quickAsk.stop()
            state.shortcut.stop()
        }
        XCTAssertTrue(SettingsSearch.results(for: L10n.tr("quickAsk.settings.title"), setupDone: true).contains { $0.focus == "dictation.quickAsk" })
        XCTAssertEqual(page.makeState()["quickAskCapsText"], .string(""))
        XCTAssertEqual(page.makeState()["showsClearQuickAsk"], .bool(false))
        page.handle(event: "toggleQuickAskRecorder", args: [])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "quickAskRecording"), .bool(true))
        page.handle(event: "toggleShortcutRecorder", args: [])
        XCTAssertEqual(state.quickAsk.phase, .idle)
        state.shortcut.stop()
        let ask = ShortcutBinding(modifiers: ShortcutModifiers(control: .either, shift: .either), keyCode: ShortcutKeys.space, keyLabel: "Space")
        XCTAssertTrue(store.update { $0.quickAskShortcut = ask })
        XCTAssertFalse(store.update { $0.shortcut = ask })
        XCTAssertEqual(store.settings.shortcut, .option)
        XCTAssertEqual(DictationSettings.load(from: store.url).quickAskShortcut, ask)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "quickAskCapsText"), .string(Keycaps.caps(ask).joined(separator: " ")))
        XCTAssertEqual(view.loomView.runtime.value(of: "showsClearQuickAsk"), .bool(true))
        page.handle(event: "clearQuickAsk", args: [])
        XCTAssertNil(DictationSettings.load(from: store.url).quickAskShortcut)
        XCTAssertEqual(page.makeState()["showsClearQuickAsk"], .bool(false))
    }

    func testTapModeRequiresDistinctStartAndCancelShortcuts() throws {
        let store = makeStore()
        let binding = ShortcutBinding(modifiers: ShortcutModifiers(shift: .either), keyCode: 49, keyLabel: "Space")
        store.update {
            $0.mode = .hold
            $0.cancel = binding
            $0.shortcut = binding
        }
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        var menu: [DictatorLoomMenuItem] = []
        page.presentMenu = { menu = $0 }
        let tap = try XCTUnwrap(DictationShortcutMode.allCases.firstIndex(of: .tap))
        page.handle(event: "openShortcutModeMenu", args: [])
        XCTAssertFalse(menu[tap].enabled)
        XCTAssertTrue(menu[tap].title.contains(binding.display))
        page.handle(event: "selectShortcutMode", args: [.int(tap)])
        let saved = DictationSettings.load(from: store.url)
        XCTAssertEqual(saved.mode, .hold)
        XCTAssertEqual(saved.shortcut, binding)
        XCTAssertEqual(saved.cancel, binding)

        store.update { $0.shortcut = .option }
        page.handle(event: "openShortcutModeMenu", args: [])
        XCTAssertTrue(menu[tap].enabled)
        menu[tap].action()
        let restored = DictationSettings.load(from: store.url)
        XCTAssertEqual(restored.mode, .tap)
        XCTAssertEqual(restored.cancel, binding)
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

    func testWhisperModelSwitchRequiresExplicitInstallAndKeepsSelectionForRetry() throws {
        var preview = try previewState(named: "ready")
        preview.provisioned = true
        let controller = HarnessController.preview(preview)
        let store = makeStore()
        var installs: [WhisperModel] = []
        var busy = false
        var providers = DictationPageProviders()
        providers.whisper = { .installed }
        providers.installWhisper = { installs.append($0) }
        providers.isDictating = { busy }
        store.providers = providers
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        var menu: [DictatorLoomMenuItem] = []
        page.presentMenu = { menu = $0 }
        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        page.handle(event: "openWhisperModelMenu", args: [])
        XCTAssertEqual(menu.count, WhisperModel.allCases.count)
        XCTAssertEqual(menu.filter(\.selected).map(\.title).first?.hasPrefix("base"), true)
        let tiny = try XCTUnwrap(menu.first { $0.title.hasPrefix("tiny") })
        tiny.action()
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "whisperModelTitle"), .string("tiny"))
        XCTAssertEqual(view.loomView.runtime.value(of: "whisperMode"), .string("button"))
        XCTAssertTrue(installs.isEmpty)
        busy = true
        page.handle(event: "whisperAction", args: [])
        XCTAssertTrue(installs.isEmpty)
        busy = false
        page.handle(event: "whisperAction", args: [])
        page.handle(event: "retryInstall", args: [.string("whisper")])
        XCTAssertEqual(installs, [.tiny, .tiny])
        page.readInstallProgress = { _ in PluginInstallProgress(plugin: "whisper", name: "Whisper", stage: .model) }
        page.handle(event: "whisperAction", args: [])
        menu = []
        page.handle(event: "openWhisperModelMenu", args: [])
        XCTAssertTrue(menu.isEmpty)
        XCTAssertEqual(installs.count, 2)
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
        providers.installWhisper = { _ in installWhisperCalls += 1 }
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

    func testReturnKeepsSavedLanguageUntilChoicesLoad() throws {
        let saved = makeStore()
        XCTAssertTrue(saved.update {
            $0.engine = .whisper
            $0.locale = "ru-RU"
            $0.whisperLanguages = ["uk", "en"]
        })
        let store = DictationSettingsStore(url: saved.url, vocabularyURL: vocabularyFile)
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        var picker: PickerLoomPanel?
        var choices: [String] = []
        page.presentLanguagePicker = { title, options, selected, copy, choose in
            choices = options.map(\.id)
            picker = PickerLoomPanel(title: title, options: options, selectedID: selected, copy: copy, choose: choose)
        }

        XCTAssertTrue(store.status.languages.isEmpty)
        XCTAssertEqual(page.makeState()["languageTitle"], .string(Locale.current.localizedString(forIdentifier: "ru-RU") ?? "ru-RU"))
        page.handle(event: "pickLanguage", args: [])
        XCTAssertTrue(try XCTUnwrap(picker).returnKeyAction())
        XCTAssertEqual(store.settings.locale, "ru-RU")
        let reloaded = DictationSettings.load(from: saved.url)
        XCTAssertEqual(reloaded.locale, "ru-RU")
        XCTAssertEqual(reloaded.whisperLanguages, ["uk", "en"])

        store.providers.languages = { [DictationChoice(id: "ru-RU", title: "Russian")] }
        page.handle(event: "pickLanguage", args: [])
        XCTAssertEqual(choices, ["", "ru-RU"])
        XCTAssertEqual(page.makeState()["languageTitle"], .string("Russian"))
        try XCTUnwrap(picker).select(id: "")
        XCTAssertNil(store.settings.locale)
        XCTAssertTrue(DictationSettings.load(from: saved.url).whisperLanguages.isEmpty)
    }

    func testWhisperLanguageShortlistAndAutomaticReset() throws {
        let store = makeStore()
        var providers = DictationPageProviders()
        providers.languages = {
            [DictationChoice(id: "ru-RU", title: "Russian"), DictationChoice(id: "uk-UA", title: "Ukrainian"),
             DictationChoice(id: "en-US", title: "English (US)"), DictationChoice(id: "en-GB", title: "English (UK)")]
        }
        store.providers = providers
        store.update { $0.engine = .whisper }
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        var choices: [String] = []
        var select: ((String) -> Void)?
        page.presentLanguagePicker = { _, options, _, _, choose in
            choices = options.map(\.id)
            select = choose
        }
        let view = try DictatorLoomPageView(page: page)
        XCTAssertEqual(page.makeState()["showWhisperLanguages"], .bool(false))
        page.handle(event: "selectLanguage", args: [.string("ru-RU")])
        XCTAssertEqual(page.makeState()["showWhisperLanguages"], .bool(true))
        page.handle(event: "addWhisperLanguage", args: [])
        XCTAssertEqual(choices, ["uk", "en"])
        select?("ru")
        select?("xx")
        XCTAssertTrue(store.settings.whisperLanguages.isEmpty)
        select?("uk")
        select?("uk")
        page.handle(event: "addWhisperLanguage", args: [])
        XCTAssertEqual(choices, ["en"])
        select?("en")
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "canAddWhisperLanguage"), .bool(false))
        XCTAssertEqual(DictationSettings.load(from: store.url).whisperLanguages, ["uk", "en"])
        page.handle(event: "removeWhisperLanguage", args: [.string("en")])
        XCTAssertEqual(store.settings.whisperLanguages, ["uk"])
        store.update { $0.engine = .tinyasr }
        XCTAssertEqual(page.makeState()["showWhisperLanguages"], .bool(false))
        select?("en")
        XCTAssertEqual(store.settings.whisperLanguages, ["uk"])
        store.update { $0.engine = .whisper }
        page.handle(event: "selectLanguage", args: [.string("uk-UA")])
        XCTAssertTrue(store.settings.whisperLanguages.isEmpty)
        page.handle(event: "addWhisperLanguage", args: [])
        select?("ru")
        XCTAssertEqual(store.settings.whisperLanguages, ["ru"])
        page.handle(event: "selectLanguage", args: [.string("")])
        XCTAssertNil(store.settings.locale)
        XCTAssertTrue(store.settings.whisperLanguages.isEmpty)
        XCTAssertEqual(page.makeState()["whisperLanguages"], .list([]))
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
