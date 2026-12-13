import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp
@testable import HarnessCore

@MainActor
final class MemoryLoomPageTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
        SettingsDust.reset()
    }

    override func tearDown() {
        SettingsDust.reset()
        super.tearDown()
    }

    private func previewState(named name: String) throws -> HarnessController.PreviewState {
        try XCTUnwrap(SettingsPagesTests.states.first { $0.0 == name }?.1, "Missing preview state \(name)")
    }

    private func makeMemories(count: Int) -> [MemoryItem] {
        let kinds = MemoryItem.Kind.allCases
        let now = Date()
        return (1 ... count).map { index in
            let kind = kinds[(index - 1) % kinds.count]
            let date = now.addingTimeInterval(TimeInterval(-index * 60))
            return MemoryItem(
                id: index,
                text: "Memory item \(index)",
                kind: kind,
                source: index % 2 == 0 ? "Teleharness" : "chat",
                created: date,
                updated: date,
                uses: 0
            )
        }
    }

    private func makeFacts(count: Int) -> [DeepFact] {
        let now = Date()
        return (1 ... count).map { index in
            DeepFact(
                text: "Learned pattern \(index)",
                type: "world",
                date: now.addingTimeInterval(TimeInterval(-index * 3600)),
                entities: ["Dictator", "Swift"],
                score: nil
            )
        }
    }

    func testMemoryDocumentCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "memory")
        XCTAssertFalse(document.nodes.isEmpty)

        let slotNames = Set(document.state.map(\.name))
        let expected: Set<String> = [
            "deepMode",
            "deepSubtitle",
            "deepCanInstall",
            "deepOn",
            "deepEnabled",
            "learnUsage",
            "usageSubtitle",
            "reviewSubtitle",
            "reviewButtonTitle",
            "canReview",
            "tabTitles",
            "learnedTab",
            "savedGroups",
            "moreSavedCount",
            "moreSavedTitle",
            "addCaption",
            "kindTitles",
            "selectedKindIndex",
            "newMemoryText",
            "learnedOffNote",
            "question",
            "askButtonTitle",
            "canAsk",
            "memoryAnswer",
            "patternsCaption",
            "patternsHeaderTitle",
            "canUpdatePatterns",
            "learnedFacts",
            "moreLearnedCount",
            "moreLearnedTitle",
            "allEmpty"
        ]
        XCTAssertTrue(expected.isSubset(of: slotNames))
    }

    func testRendersAcrossPreviewStateVariants() throws {
        for (name, previewState) in SettingsPagesTests.states {
            let controller = HarnessController.preview(previewState)
            let page = MemoryLoomPage(controller: controller, invalidate: {})
            let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))

            view.layoutSubtreeIfNeeded()
            view.loomView.updateNow()
            view.syncState()
            view.updateTheme()

            XCTAssertEqual(view.page.screenID, "memory", name)
            XCTAssertEqual(
                view.loomView.runtime.value(of: "deepMode"),
                .string(controller.deepMemoryInstalled ? "toggle" : "install"),
                name
            )
            XCTAssertEqual(
                view.loomView.runtime.value(of: "canReview"),
                .bool(controller.phase == .ready && !controller.reviewingMemory),
                name
            )
            XCTAssertEqual(view.loomView.runtime.value(of: "learnedTab"), .bool(false), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "allEmpty"), .bool(true), name)
        }
    }

    func testDeepMemoryBackgroundInstallShowsProgressThenRetry() throws {
        var state = try previewState(named: "ready")
        state.installedPlugins.remove(HarnessPlugins.memoryId)
        var install = BackgroundInstall(id: HarnessPlugins.memoryId, name: "Deep Memory", detail: "downloading model")
        state.backgroundInstalls = [install]
        let controller = HarnessController.preview(state)
        var retries = 0
        var installs = 0
        let page = MemoryLoomPage(controller: controller, invalidate: {})
        page.retryBackgroundInstalls = { retries += 1 }
        page.setDeepMemory = { _ in installs += 1 }
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "deepMode"), .string("spinner"))
        XCTAssertEqual(view.loomView.runtime.value(of: "deepSubtitle"), .string(L10n.tr("memoryPage.installing", L10n.argument("downloading model"))))
        page.handle(event: "setDeepMemory", args: [.bool(true)])
        page.handle(event: "retryDeepMemoryInstall", args: [])
        XCTAssertEqual(installs, 0)
        XCTAssertEqual(retries, 0)

        install.failure = "the background install didn't start"
        state.backgroundInstalls = [install]
        controller.apply(state)
        view.syncState()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "deepMode"), .string("retry"))
        let reason = CoreL10n.diagnostic(install.failure!)
        XCTAssertEqual(view.loomView.runtime.value(of: "deepSubtitle"), .string(reason.prefix(1).uppercased() + reason.dropFirst()))
        page.handle(event: "setDeepMemory", args: [.bool(true)])
        XCTAssertEqual(installs, 0)
        page.handle(event: "retryDeepMemoryInstall", args: [])
        XCTAssertEqual(retries, 1)
    }

    func testSavedTabGroupingShowAllKindSelectionAndAddMemory() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        controller.memories = makeMemories(count: 10)
        var invalidations = 0
        var added: [(String, MemoryItem.Kind)] = []
        var nextAddResult = false

        let pageState = MemoryPageState()
        let page = MemoryLoomPage(
            controller: controller,
            state: pageState,
            invalidate: { invalidations += 1 }
        )
        page.addMemory = { text, kind in
            added.append((text, kind))
            return nextAddResult
        }

        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "moreSavedCount"), .int(2))
        XCTAssertEqual(view.loomView.runtime.value(of: "allEmpty"), .bool(false))
        XCTAssertEqual(
            view.loomView.runtime.value(of: "addCaption"),
            .string(L10n.tr("memoryPage.add"))
        )

        guard case let .list(initialGroups)? = view.loomView.runtime.value(of: "savedGroups") else {
            return XCTFail("Expected savedGroups list")
        }
        let expectedLimited = MemorySettingsPage.groups(controller.memories, limit: 8)
        XCTAssertEqual(initialGroups.count, expectedLimited.count)

        let shownCount = initialGroups.reduce(0) { total, group in
            guard case let .record(record) = group,
                  case let .list(items)? = record["items"] else { return total }
            return total + items.count
        }
        XCTAssertEqual(shownCount, 8)

        // Show all reveals the remaining 2 items.
        page.handle(event: "showAll", args: [])
        XCTAssertTrue(pageState.showAll)
        XCTAssertEqual(invalidations, 1)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "moreSavedCount"), .int(0))

        guard case let .list(allGroups)? = view.loomView.runtime.value(of: "savedGroups") else {
            return XCTFail("Expected full savedGroups list")
        }
        let fullShownCount = allGroups.reduce(0) { total, group in
            guard case let .record(record) = group,
                  case let .list(items)? = record["items"] else { return total }
            return total + items.count
        }
        XCTAssertEqual(fullShownCount, 10)

        // Select kind updates state and ignores out-of-range indices.
        page.handle(event: "selectKind", args: [.int(1)])
        XCTAssertEqual(pageState.kind, .preference)
        XCTAssertEqual(invalidations, 2)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "selectedKindIndex"), .int(1))

        page.handle(event: "selectKind", args: [.int(99)])
        XCTAssertEqual(pageState.kind, .preference)
        XCTAssertEqual(invalidations, 2)

        // Blank addMemory is ignored.
        page.handle(event: "addMemory", args: [.string("   ")])
        XCTAssertTrue(added.isEmpty)
        XCTAssertEqual(invalidations, 2)

        // Failing addMemory restores newMemoryText on next sync.
        nextAddResult = false
        page.handle(event: "addMemory", args: [.string("Prefers concise answers")])
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(added[0].0, "Prefers concise answers")
        XCTAssertEqual(added[0].1, .preference)
        XCTAssertEqual(invalidations, 3)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "newMemoryText"), .string("Prefers concise answers"))

        // Succeeding addMemory invokes callback with trimmed text and selected kind.
        nextAddResult = true
        page.handle(event: "addMemory", args: [.string("  Likes dark mode  ")])
        XCTAssertEqual(added.count, 2)
        XCTAssertEqual(added[1].0, "Likes dark mode")
        XCTAssertEqual(added[1].1, .preference)
        XCTAssertEqual(invalidations, 4)
    }

    func testLearnedTabStatesAndActions() throws {
        var ready = try previewState(named: "ready")
        ready.running = true
        let controller = HarnessController.preview(ready)
        controller.deepPaused = true
        controller.memories = makeMemories(count: 2)
        controller.learnedFacts = makeFacts(count: 22)

        var invalidations = 0
        var asked: [String] = []
        var syncCalls = 0

        let pageState = MemoryPageState()
        pageState.showAll = true
        let page = MemoryLoomPage(
            controller: controller,
            state: pageState,
            invalidate: { invalidations += 1 }
        )
        page.askMemory = { asked.append($0) }
        page.syncDeepMemoryNow = { syncCalls += 1 }

        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        XCTAssertEqual(view.loomView.runtime.value(of: "learnedFacts"), .list([]))

        // Switch to Learned tab resets showAll.
        page.handle(event: "selectTab", args: [.int(1)])
        XCTAssertTrue(pageState.learned)
        XCTAssertFalse(pageState.showAll)
        XCTAssertEqual(invalidations, 1)
        view.syncState()

        XCTAssertEqual(view.loomView.runtime.value(of: "learnedTab"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "deepEnabled"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "savedGroups"), .list([]))
        XCTAssertEqual(view.loomView.runtime.value(of: "learnedFacts"), .list([]))
        XCTAssertEqual(
            view.loomView.runtime.value(of: "learnedOffNote"),
            .string(L10n.tr("memoryPage.deep.memory.is.off.turn.it.on.above"))
        )

        // Enable deep memory and attach running status + answer.
        controller.deepPaused = false
        controller.deepStatus = DeepMemoryStatus(
            running: true,
            facts: 22,
            observations: 5,
            documents: 3,
            pendingOperations: 1,
            pendingTurns: 0,
            lastSync: Date().addingTimeInterval(-300),
            lastError: nil
        )
        controller.memoryAnswer = "You usually review PRs in the morning."
        view.syncState()
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "deepEnabled"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "canAsk"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "canUpdatePatterns"), .bool(true))
        XCTAssertEqual(
            view.loomView.runtime.value(of: "memoryAnswer"),
            .string("You usually review PRs in the morning.")
        )
        XCTAssertEqual(view.loomView.runtime.value(of: "moreLearnedCount"), .int(2))

        guard case let .list(initialFacts)? = view.loomView.runtime.value(of: "learnedFacts") else {
            return XCTFail("Expected learnedFacts list")
        }
        XCTAssertEqual(initialFacts.count, 20)

        // Show all learned facts.
        controller.memories = makeMemories(count: 3)
        page.handle(event: "showAll", args: [])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "savedGroups"), .list([]))
        XCTAssertEqual(view.loomView.runtime.value(of: "moreLearnedCount"), .int(0))
        guard case let .list(allFacts)? = view.loomView.runtime.value(of: "learnedFacts") else {
            return XCTFail("Expected full learnedFacts list")
        }
        XCTAssertEqual(allFacts.count, 22)

        // Ask memory & sync deep memory.
        page.handle(event: "askMemory", args: [.string("   ")])
        XCTAssertTrue(asked.isEmpty)

        page.handle(event: "askMemory", args: [.string("  What is my morning routine?  ")])
        XCTAssertEqual(asked, ["What is my morning routine?"])
        XCTAssertEqual(pageState.question, "  What is my morning routine?  ")

        page.handle(event: "syncDeepMemoryNow", args: [])
        XCTAssertEqual(syncCalls, 1)

        // Reveal memory.list returns to Saved tab.
        view.reveal("memory.list")
        XCTAssertFalse(pageState.learned)
        XCTAssertEqual(view.loomView.runtime.value(of: "learnedTab"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "learnedFacts"), .list([]))
        guard case let .list(groups)? = view.loomView.runtime.value(of: "savedGroups") else {
            return XCTFail("Expected saved groups after returning to Saved")
        }
        XCTAssertEqual(groups.count, 3)
    }

    func testLongMemoryTextWrapsAndQuestionDraftSurvivesReopening() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let longText = (1 ... 5).map { "Example notebook entry \($0) for the next weekly review." }.joined(separator: "\n")
        controller.memories = makeMemories(count: 1)
        controller.memories[0].text = longText
        controller.learnedFacts = [DeepFact(text: longText, type: "world", date: nil, entities: [], score: nil)]
        controller.memoryAnswer = longText
        let state = MemoryPageState()
        let page = MemoryLoomPage(controller: controller, state: state, invalidate: {})
        let view = try DictatorLoomPageView(page: page)
        let loom = view.loomView
        loom.updateNow()

        func assertWrappedText(count: Int) {
            let titles = loom.elements(where: { $0.kind == .text && $0.style.text == longText })
            XCTAssertEqual(titles.count, count)
            for title in titles {
                XCTAssertEqual(title.style.lineLimit, 0)
                XCTAssertGreaterThan(loom.absoluteFrame(title).height, 60)
            }
        }

        func assertAlignedInput(_ inputID: String, buttonID: String) throws {
            let input = try XCTUnwrap(loom.element(id: inputID))
            let button = try XCTUnwrap(loom.element(id: buttonID))
            let frame = loom.absoluteFrame(input)
            XCTAssertEqual(frame.height, 18, accuracy: 0.5)
            XCTAssertEqual(frame.midY, loom.absoluteFrame(button).midY, accuracy: 0.5)
        }

        assertWrappedText(count: 1)
        try assertAlignedInput("new-memory-text", buttonID: "new-memory-add")

        page.handle(event: "selectTab", args: [.int(1)])
        view.syncState()
        assertWrappedText(count: 2)
        try assertAlignedInput("memory-question", buttonID: "memory-ask")
        let question = try XCTUnwrap(loom.element(id: "memory-question"))
        let draft = "  What should I review next Monday? "
        loom.runtime.writeBinding(question, .string(draft))
        XCTAssertEqual(state.question, draft)

        let reopenedPage = MemoryLoomPage(controller: controller, state: state, invalidate: {})
        let reopenedView = try DictatorLoomPageView(page: reopenedPage)
        XCTAssertEqual(reopenedView.loomView.runtime.value(of: "question"), .string(draft))
    }

    func testTopCardControlsInvokeExpectedCallbacks() throws {
        var notInstalled = try previewState(named: "ready")
        notInstalled.installedPlugins = []
        let controller = HarnessController.preview(notInstalled)

        var deepChanges: [Bool] = []
        var usageChanges: [Bool] = []
        var reviewCalls = 0
        var invalidations = 0

        let page = MemoryLoomPage(controller: controller, invalidate: { invalidations += 1 })
        page.setDeepMemory = { deepChanges.append($0) }
        page.setLearnUsage = { usageChanges.append($0) }
        page.reviewMemoryNow = { reviewCalls += 1 }

        let view = try DictatorLoomPageView(page: page)
        XCTAssertEqual(view.loomView.runtime.value(of: "deepMode"), .string("install"))
        XCTAssertEqual(view.loomView.runtime.value(of: "deepCanInstall"), .bool(true))

        page.handle(event: "setDeepMemory", args: [.bool(false)])
        XCTAssertTrue(deepChanges.isEmpty)

        page.handle(event: "setDeepMemory", args: [.bool(true)])
        XCTAssertEqual(deepChanges, [true])

        page.handle(event: "setLearnUsage", args: [.bool(true)])
        XCTAssertEqual(usageChanges, [true])

        page.handle(event: "reviewMemoryNow", args: [])
        XCTAssertEqual(reviewCalls, 1)

        controller.reviewingMemory = true
        page.handle(event: "reviewMemoryNow", args: [])
        XCTAssertEqual(reviewCalls, 1)

        var installed = notInstalled
        installed.installedPlugins = [HarnessPlugins.memoryId]
        controller.apply(installed)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "deepMode"), .string("toggle"))

        page.handle(event: "setDeepMemory", args: [.bool(false)])
        XCTAssertEqual(deepChanges, [true, false])
        XCTAssertEqual(invalidations, 4)
    }

    func testForgetMemoryAndForgetEverythingConfirmations() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        controller.memories = makeMemories(count: 2)

        var pendingForgetItem: MemoryItem?
        var pendingForgetAccept: (@MainActor () -> Void)?
        var pendingClearAccept: (@MainActor () -> Void)?
        var forgottenIds: [Int] = []
        var clearCalls = 0
        var invalidations = 0

        let page = MemoryLoomPage(
            controller: controller,
            invalidate: { invalidations += 1 },
            confirmForgetMemory: { item, accept in
                pendingForgetItem = item
                pendingForgetAccept = accept
            },
            confirmForgetEverything: { accept in
                pendingClearAccept = accept
            }
        )
        page.forgetMemory = { forgottenIds.append($0) }
        page.clearMemory = { clearCalls += 1 }

        // Unknown memory id is ignored.
        page.handle(event: "forgetMemory", args: [.int(999)])
        XCTAssertNil(pendingForgetItem)

        // Known memory id requests confirmation; nothing runs until accepted.
        page.handle(event: "forgetMemory", args: [.int(2)])
        XCTAssertEqual(pendingForgetItem?.id, 2)
        XCTAssertTrue(forgottenIds.isEmpty)
        XCTAssertFalse(SettingsDust.claim())

        // Accepting arms SettingsDust and forgets the memory.
        pendingForgetAccept?()
        XCTAssertTrue(SettingsDust.claim())
        XCTAssertEqual(forgottenIds, [2])
        XCTAssertEqual(invalidations, 1)

        // Forget everything requests confirmation when non-empty.
        page.handle(event: "forgetEverything", args: [])
        XCTAssertNotNil(pendingClearAccept)
        XCTAssertEqual(clearCalls, 0)

        pendingClearAccept?()
        XCTAssertEqual(clearCalls, 1)
        XCTAssertEqual(invalidations, 2)

        // When everything is empty, forgetEverything is ignored.
        pendingClearAccept = nil
        controller.memories = []
        controller.learnedFacts = []
        controller.usageEvents = 0
        page.handle(event: "forgetEverything", args: [])
        XCTAssertNil(pendingClearAccept)
        XCTAssertEqual(clearCalls, 1)
    }
}
