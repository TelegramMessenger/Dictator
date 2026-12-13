import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp
@testable import HarnessCore

@MainActor
final class TelegramLoomPageTests: XCTestCase {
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

    private func emptyFeed() -> TelegramActivityFeed {
        TelegramActivityFeed(url: URL(fileURLWithPath: "/nonexistent/telegram-actions-\(UUID().uuidString).log"))
    }

    private func feed(count: Int) throws -> TelegramActivityFeed {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-loom-activity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = TelegramActivityLog.url(root: folder)
        let outcomes = ["done", "declined", "blocked", "failed"]
        let formatter = ISO8601DateFormatter()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let lines = try (0 ..< count).map { index in
            let outcome = outcomes[index % outcomes.count]
            let daysAgo = (count - 1 - index) / 2
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: -daysAgo, to: today))
            return #"{"action":"send_message","chat":"Chat \#(index)","date":"\#(formatter.string(from: day))","agent":3,"outcome":"\#(outcome)","source":"agent"}"#
        }
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        let feed = TelegramActivityFeed(url: url)
        feed.reload(force: true)
        let deadline = Date().addingTimeInterval(5)
        while feed.snapshot.total != count, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(feed.snapshot.total, count)
        return feed
    }

    func testTelegramDocumentCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "telegram")
        XCTAssertFalse(document.nodes.isEmpty)

        let slotNames = Set(document.state.map(\.name))
        let expected: Set<String> = [
            "tabTitles",
            "activityTab",
            "hasReset",
            "resetSubtitle",
            "hasRestorable",
            "reviewingRestore",
            "restoreCaption",
            "restoreGrants",
            "botHasToken",
            "botEnabled",
            "botStatus",
            "botTokenSubtitle",
            "botTokenInput",
            "botHasUsername",
            "botOwnerMode",
            "botOwnerTitle",
            "botOwnerSubtitle",
            "botCanPair",
            "botTopicsEnabled",
            "botTopicsReady",
            "botTopicsSubtitle",
            "botTopicsUsersCreate",
            "botTopicsSidebar",
            "botGuest",
            "botGuestSubtitle",
            "botInline",
            "botInlineSubtitle",
            "botInlineFeedback",
            "botInlineFeedbackSubtitle",
            "botGroupsSubtitle",
            "telegramEnabled",
            "fullAccess",
            "ruleTitles",
            "actions",
            "maxMessages",
            "maxMessagesText",
            "maxMessagesSubtitle",
            "savedMessagesIndex",
            "blockedChats",
            "blockChatInput",
            "alwaysAllowed",
            "activityTotal",
            "activitySummary",
            "activityDays",
            "activityMoreCount",
            "activityMoreTitle",
            "activityOlderNote"
        ]
        XCTAssertTrue(expected.isSubset(of: slotNames))
    }

    func testRendersAcrossPreviewStateVariantsOnBothTabs() throws {
        let feed = emptyFeed()
        for (name, previewState) in SettingsPagesTests.states {
            let controller = HarnessController.preview(previewState)
            let pageState = TelegramPageState()
            let page = TelegramLoomPage(controller: controller, state: pageState, activity: feed, invalidate: {})
            let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))

            view.layoutSubtreeIfNeeded()
            view.loomView.updateNow()
            view.syncState()
            view.updateTheme()

            XCTAssertEqual(view.page.screenID, "telegram", name)
            XCTAssertEqual(view.loomView.runtime.value(of: "activityTab"), .bool(false), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "telegramEnabled"), .bool(controller.telegram.enabled), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "fullAccess"), .bool(controller.telegram.fullAccess), name)

            page.handle(event: "selectTab", args: [.int(1)])
            view.syncState()
            view.layoutSubtreeIfNeeded()
            view.loomView.updateNow()
            XCTAssertEqual(view.loomView.runtime.value(of: "activityTab"), .bool(true), name)
        }
    }

    func testTabSwitchAndRevealFocus() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let pageState = TelegramPageState()
        pageState.showAll = true
        var invalidations = 0
        let page = TelegramLoomPage(
            controller: controller,
            state: pageState,
            activity: emptyFeed(),
            invalidate: { invalidations += 1 }
        )
        let view = try DictatorLoomPageView(page: page)

        page.handle(event: "selectTab", args: [.int(1)])
        XCTAssertTrue(pageState.activity)
        XCTAssertFalse(pageState.showAll)
        XCTAssertEqual(invalidations, 1)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "activityTab"), .bool(true))

        // Out-of-range tab index is ignored.
        page.handle(event: "selectTab", args: [.int(2)])
        XCTAssertTrue(pageState.activity)
        XCTAssertEqual(invalidations, 1)

        // Reveal permissions focus switches back to Permissions tab.
        pageState.showAll = true
        view.reveal("telegram.access")
        XCTAssertFalse(pageState.activity)
        XCTAssertFalse(pageState.showAll)
        XCTAssertEqual(view.loomView.runtime.value(of: "activityTab"), .bool(false))

        // Reveal activityLog focus switches to Activity Log tab.
        view.reveal("telegram.activityLog")
        XCTAssertTrue(pageState.activity)
        XCTAssertEqual(view.loomView.runtime.value(of: "activityTab"), .bool(true))
    }

    func testFullAccessConfirmationActionRulesAndSavedMessages() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        controller.telegram.enabled = true
        controller.telegram.fullAccess = false

        var pendingFullAccessAccept: (@MainActor () -> Void)?
        var invalidations = 0
        let page = TelegramLoomPage(
            controller: controller,
            activity: emptyFeed(),
            invalidate: { invalidations += 1 },
            confirmFullAccess: { accept in
                pendingFullAccessAccept = accept
            }
        )
        let view = try DictatorLoomPageView(page: page)

        guard case let .list(initialActions)? = view.loomView.runtime.value(of: "actions") else {
            return XCTFail("Expected actions list")
        }
        XCTAssertEqual(initialActions.count, TelegramCatalog.tools.count)

        // Enabling fullAccess requests confirmation and does not mutate until accepted.
        page.handle(event: "setFullAccess", args: [.bool(true)])
        XCTAssertNotNil(pendingFullAccessAccept)
        XCTAssertFalse(controller.telegram.fullAccess)

        pendingFullAccessAccept?()
        XCTAssertTrue(controller.telegram.fullAccess)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "fullAccess"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "actions"), .list([]))

        // Disabling fullAccess happens immediately without confirmation.
        pendingFullAccessAccept = nil
        page.handle(event: "setFullAccess", args: [.bool(false)])
        XCTAssertNil(pendingFullAccessAccept)
        XCTAssertFalse(controller.telegram.fullAccess)
        view.syncState()
        guard case let .list(restoredActions)? = view.loomView.runtime.value(of: "actions") else {
            return XCTFail("Expected actions list after turning fullAccess off")
        }
        XCTAssertEqual(restoredActions.count, TelegramCatalog.tools.count)

        // Action rule change updates valid action and ignores unknown action / invalid rule index.
        let sampleAction = try XCTUnwrap(TelegramCatalog.tools.first?.name)
        page.handle(event: "setActionRule", args: [.string(sampleAction), .int(0)])
        XCTAssertEqual(controller.telegram.actions[sampleAction], "allow")
        page.handle(event: "setActionRule", args: [.string(sampleAction), .int(2)])
        XCTAssertEqual(controller.telegram.actions[sampleAction], "deny")
        page.handle(event: "setActionRule", args: [.string("unknown_tool"), .int(0)])
        XCTAssertNil(controller.telegram.actions["unknown_tool"])
        page.handle(event: "setActionRule", args: [.string(sampleAction), .int(9)])
        XCTAssertEqual(controller.telegram.actions[sampleAction], "deny")

        // Saved messages choice updates controller and state slot.
        page.handle(event: "setSavedMessages", args: [.int(0)])
        XCTAssertEqual(controller.telegram.savedMessages, "allow")
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "savedMessagesIndex"), .int(0))

        // When telegramEnabled is false, fullAccess toggle is ignored.
        page.handle(event: "setTelegramEnabled", args: [.bool(false)])
        XCTAssertFalse(controller.telegram.enabled)
        pendingFullAccessAccept = nil
        page.handle(event: "setFullAccess", args: [.bool(true)])
        XCTAssertNil(pendingFullAccessAccept)
        XCTAssertFalse(controller.telegram.fullAccess)
        XCTAssertGreaterThan(invalidations, 0)
    }

    func testMaxMessagesStepperBounds() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        controller.telegram.maxMessages = 30
        var invalidations = 0
        let page = TelegramLoomPage(
            controller: controller,
            activity: emptyFeed(),
            invalidate: { invalidations += 1 }
        )
        let view = try DictatorLoomPageView(page: page)

        let loom = view.loomView
        loom.updateNow()
        let value = try XCTUnwrap(loom.element(id: "max-messages-value"))
        let increase = try XCTUnwrap(loom.element(id: "max-messages-inc"))
        XCTAssertEqual(value.style.contentTransition, "pushNumeric")
        loom.runtime.perform(action: try XCTUnwrap(increase.style.onTap), on: increase)
        XCTAssertEqual(controller.telegram.maxMessages, 35)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "maxMessages"), .int(35))

        page.handle(event: "stepMaxMessages", args: [.string("dec")])
        XCTAssertEqual(controller.telegram.maxMessages, 30)

        // Clamp upper bound at 100.
        controller.telegram.maxMessages = 98
        page.handle(event: "stepMaxMessages", args: [.string("inc")])
        XCTAssertEqual(controller.telegram.maxMessages, 100)
        let beforeUpperNoOp = invalidations
        page.handle(event: "stepMaxMessages", args: [.string("inc")])
        XCTAssertEqual(controller.telegram.maxMessages, 100)
        XCTAssertEqual(invalidations, beforeUpperNoOp)

        // Clamp lower bound at 5.
        controller.telegram.maxMessages = 7
        page.handle(event: "stepMaxMessages", args: [.int(-1)])
        XCTAssertEqual(controller.telegram.maxMessages, 5)
        let beforeLowerNoOp = invalidations
        page.handle(event: "stepMaxMessages", args: [.string("dec")])
        XCTAssertEqual(controller.telegram.maxMessages, 5)
        XCTAssertEqual(invalidations, beforeLowerNoOp)
    }

    func testBlockUnblockAndAlwaysAllowed() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let ruleWithChat = try XCTUnwrap(TelegramAlwaysRule(action: "send_message", chat: "12345", title: "Family"))
        let ruleEverywhere = try XCTUnwrap(TelegramAlwaysRule(action: "send_message", chat: nil, title: nil))
        controller.telegram.alwaysAllow = [ruleWithChat, ruleEverywhere]

        let page = TelegramLoomPage(controller: controller, activity: emptyFeed(), invalidate: {})
        let view = try DictatorLoomPageView(page: page)

        let loom = view.loomView
        loom.updateNow()
        for (fieldID, buttonID) in [("bot-token-input", "bot-token-save"), ("block-chat-input", "block-chat-submit")] {
            let field = try XCTUnwrap(loom.element(id: fieldID))
            let button = try XCTUnwrap(loom.element(id: buttonID))
            let frame = loom.absoluteFrame(field)
            XCTAssertEqual(frame.height, 18, accuracy: 0.5)
            XCTAssertEqual(frame.midY, loom.absoluteFrame(button).midY, accuracy: 0.5)
        }

        // Blank block is ignored; non-empty adds lowercased chat.
        page.handle(event: "blockChat", args: [.string("   ")])
        XCTAssertTrue(controller.telegram.blockedChats.isEmpty)

        page.handle(event: "blockChat", args: [.string("  @SpamBot  ")])
        XCTAssertEqual(controller.telegram.blockedChats, ["@spambot"])
        view.syncState()
        guard case let .list(blocked)? = view.loomView.runtime.value(of: "blockedChats") else {
            return XCTFail("Expected blockedChats list")
        }
        XCTAssertEqual(blocked.count, 1)

        // Unblock arms SettingsDust and removes chat.
        XCTAssertFalse(SettingsDust.claim())
        page.handle(event: "unblockChat", args: [.string("@spambot")])
        XCTAssertTrue(SettingsDust.claim())
        XCTAssertTrue(controller.telegram.blockedChats.isEmpty)

        // Always allowed rules render and can be forgotten individually.
        guard case let .list(always)? = view.loomView.runtime.value(of: "alwaysAllowed") else {
            return XCTFail("Expected alwaysAllowed list")
        }
        XCTAssertEqual(always.count, 2)

        page.handle(event: "forgetAlways", args: [.string("send_message"), .string("12345")])
        XCTAssertEqual(controller.telegram.alwaysAllow, [ruleEverywhere])

        page.handle(event: "forgetAlways", args: [.string("send_message"), .string("")])
        XCTAssertTrue(controller.telegram.alwaysAllow.isEmpty)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "alwaysAllowed"), .list([]))
    }

    func testRemoteBotTokenPairingTopicsAndSetup() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        var status = TelegramBotStatus()
        controller.telegramBot = status

        var savedTokens: [String] = []
        var nextSaveSucceeds = false
        var enabledChanges: [Bool] = []
        var removedTokenCalls = 0
        var pairingBegun = 0
        var pairingCancelled = 0
        var unpairedCalls = 0
        var refreshedIdentity = 0
        var updatedTopics: [TelegramBotTopics] = []
        var openedLinks: [String] = []
        var copiedStrings: [String] = []
        var pendingRemoveAccept: (@MainActor () -> Void)?
        var pendingUnpairOwner: String?
        var pendingUnpairAccept: (@MainActor () -> Void)?

        let page = TelegramLoomPage(
            controller: controller,
            activity: emptyFeed(),
            invalidate: {},
            confirmRemoveBotToken: { accept in pendingRemoveAccept = accept },
            confirmUnpairBot: { name, accept in
                pendingUnpairOwner = name
                pendingUnpairAccept = accept
            }
        )
        page.saveTelegramBotToken = { token in
            savedTokens.append(token)
            return nextSaveSucceeds
        }
        page.setTelegramBotEnabled = { enabledChanges.append($0) }
        page.removeTelegramBotToken = { removedTokenCalls += 1 }
        page.beginTelegramBotPairing = { pairingBegun += 1 }
        page.cancelTelegramBotPairing = { pairingCancelled += 1 }
        page.unpairTelegramBot = { unpairedCalls += 1 }
        page.refreshTelegramBotIdentity = { refreshedIdentity += 1 }
        page.setTelegramBotTopics = { updatedTopics.append($0) }
        page.openTelegramLink = { openedLinks.append($0) }
        page.copyToPasteboard = { copiedStrings.append($0) }

        let view = try DictatorLoomPageView(page: page)

        // Without token: toggle is ignored, failed save keeps token draft intact even on repeated invalid submissions.
        XCTAssertEqual(view.loomView.runtime.value(of: "botHasToken"), .bool(false))
        page.handle(event: "setBotEnabled", args: [.bool(true)])
        XCTAssertTrue(enabledChanges.isEmpty)

        view.loomView.runtime.set("botTokenInput", .string("bad-token"))
        page.handle(event: "saveBotToken", args: [.string("bad-token")])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "botTokenInput"), .string("bad-token"))
        page.handle(event: "saveBotToken", args: [.string("bad-token")])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "botTokenInput"), .string("bad-token"))

        nextSaveSucceeds = true
        view.loomView.runtime.set("botTokenInput", .string("123:good-token"))
        page.handle(event: "saveBotToken", args: [.string("123:good-token")])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "botTokenInput"), .string(""))
        XCTAssertEqual(savedTokens, ["bad-token", "bad-token", "123:good-token"])

        // With token & polling: pairing, topics, and setup checklist all work.
        status.hasToken = true
        status.enabled = true
        status.state = .polling
        status.bot = "dictator_test_bot"
        status.topics = TelegramBotTopics(enabled: false, usersCreate: true, sidebar: false)
        controller.telegramBot = status
        view.syncState()
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "botHasToken"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "botOwnerMode"), .string("unpaired"))
        XCTAssertEqual(view.loomView.runtime.value(of: "botCanPair"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "botTopicsEnabled"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "botTopicsReady"), .bool(true))

        // While topics are off, sub-option changes are ignored; turning topics on succeeds.
        page.handle(event: "setBotTopicsUsersCreate", args: [.bool(false)])
        XCTAssertTrue(updatedTopics.isEmpty)

        page.handle(event: "setBotTopicsEnabled", args: [.bool(true)])
        XCTAssertEqual(updatedTopics.last?.enabled, true)

        // Once topics are enabled, usersCreate and sidebar toggles mutate topics.
        status.topics = TelegramBotTopics(enabled: true, usersCreate: true, sidebar: false)
        controller.telegramBot = status
        view.syncState()
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        XCTAssertEqual(view.loomView.runtime.value(of: "botTopicsEnabled"), .bool(true))

        page.handle(event: "setBotTopicsUsersCreate", args: [.bool(false)])
        XCTAssertEqual(updatedTopics.last, TelegramBotTopics(enabled: true, usersCreate: false, sidebar: false))
        page.handle(event: "setBotTopicsSidebar", args: [.bool(true)])
        XCTAssertEqual(updatedTopics.last, TelegramBotTopics(enabled: true, usersCreate: true, sidebar: true))

        // Begin pairing, copy command & link, cancel pairing.
        page.handle(event: "beginBotPairing", args: [])
        XCTAssertEqual(pairingBegun, 1)

        var pairing = TelegramBotPairing()
        let code = pairing.begin(now: Date())
        status.pairing = code
        controller.telegramBot = status
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "botOwnerMode"), .string("pairing"))

        page.handle(event: "copyPairingCommand", args: [])
        page.handle(event: "copyPairingLink", args: [])
        XCTAssertEqual(copiedStrings, [
            "/pair \(code.display)",
            "https://t.me/dictator_test_bot?start=\(code.value)"
        ])

        page.handle(event: "cancelBotPairing", args: [])
        XCTAssertEqual(pairingCancelled, 1)

        // Paired owner unpair requires confirmation.
        status.pairing = nil
        status.owner = TelegramBotOwner(userId: 42, chatId: 42, name: "Alex", username: "alex", paired: Date())
        controller.telegramBot = status
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "botOwnerMode"), .string("paired"))

        page.handle(event: "unpairBot", args: [])
        XCTAssertEqual(pendingUnpairOwner, "Alex")
        XCTAssertEqual(unpairedCalls, 0)
        pendingUnpairAccept?()
        XCTAssertEqual(unpairedCalls, 1)

        // Remove token requires confirmation.
        page.handle(event: "removeBotToken", args: [])
        XCTAssertNotNil(pendingRemoveAccept)
        XCTAssertEqual(removedTokenCalls, 0)
        pendingRemoveAccept?()
        XCTAssertEqual(removedTokenCalls, 1)

        // Setup checklist buttons open exact BotFather & group URLs.
        page.handle(event: "refreshBotIdentity", args: [])
        page.handle(event: "openBotFatherApp", args: [])
        page.handle(event: "openBotFather", args: [])
        page.handle(event: "addBotToGroup", args: [])
        XCTAssertEqual(refreshedIdentity, 1)
        XCTAssertEqual(openedLinks, [
            "https://t.me/BotFather?startapp",
            "https://t.me/BotFather",
            "https://t.me/dictator_test_bot?startgroup=true"
        ])
    }

    func testResetNoticeAndRestoreReview() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        var restoredPermissions = TelegramPermissions()
        restoredPermissions.maxMessages = 50
        restoredPermissions.savedMessages = "allow"
        let reset = StateSealReset(at: Date(), reason: .changedOutside, rejected: "telegram.rejected.json")

        var keptCalls = 0
        var restoredPayloads: [TelegramPermissions] = []
        let pageState = TelegramPageState()
        let page = TelegramLoomPage(controller: controller, state: pageState, activity: emptyFeed(), invalidate: {})
        page.resetState = { (reset, restoredPermissions) }
        page.keepTelegramReset = { keptCalls += 1 }
        page.restoreTelegram = { restoredPayloads.append($0) }

        let view = try DictatorLoomPageView(page: page)
        XCTAssertEqual(view.loomView.runtime.value(of: "hasReset"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "hasRestorable"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "reviewingRestore"), .bool(false))

        page.handle(event: "reviewRestore", args: [])
        view.syncState()
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        XCTAssertEqual(view.loomView.runtime.value(of: "reviewingRestore"), .bool(true))
        guard case let .list(grants)? = view.loomView.runtime.value(of: "restoreGrants") else {
            return XCTFail("Expected restoreGrants list")
        }
        XCTAssertFalse(grants.isEmpty)

        page.handle(event: "cancelRestore", args: [])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "reviewingRestore"), .bool(false))

        page.handle(event: "reviewRestore", args: [])
        page.handle(event: "applyRestore", args: [])
        XCTAssertEqual(restoredPayloads, [restoredPermissions])
        XCTAssertFalse(pageState.reviewingRestore)

        page.handle(event: "keepReset", args: [])
        XCTAssertEqual(keptCalls, 1)
    }

    func testActivityLogRenderingPaginationExportAndClear() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let activityFeed = try feed(count: 75)
        let pageState = TelegramPageState()
        pageState.activity = true

        var exported = 0
        var pendingClearAccept: (@MainActor () -> Void)?
        let page = TelegramLoomPage(
            controller: controller,
            state: pageState,
            activity: activityFeed,
            invalidate: {},
            confirmClearActivity: { accept in pendingClearAccept = accept }
        )
        page.agentsProvider = { [3: "Planner"] }
        page.exportActivity = { _ in exported += 1 }

        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "activityTab"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "activityTotal"), .int(75))
        XCTAssertEqual(view.loomView.runtime.value(of: "activityMoreCount"), .int(15))
        let tabs = try XCTUnwrap(view.loomView.element(id: "page-tabs"))
        let activityHeader = try XCTUnwrap(view.loomView.element(id: "activity-log"))
        XCTAssertEqual(view.loomView.absoluteFrame(activityHeader).minY, view.loomView.absoluteFrame(tabs).maxY, accuracy: 0.5)

        guard case let .list(days)? = view.loomView.runtime.value(of: "activityDays") else {
            return XCTFail("Expected activityDays list")
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        let expected = TelegramActivityLog.days(Array(activityFeed.snapshot.entries.prefix(TelegramActivityPage.pageSize)))
        XCTAssertEqual(days.count, 30)
        for (day, group) in zip(days, expected) {
            guard case let .record(record) = day else { return XCTFail("Expected day record") }
            XCTAssertEqual(record["title"], .string(formatter.string(from: group.day)))
        }
        let shownEntries = days.flatMap { day -> [Value] in
            guard case let .record(record) = day,
                  case let .list(items)? = record["items"] else { return [] }
            return items
        }
        XCTAssertEqual(shownEntries.count, TelegramActivityPage.pageSize)
        if case let .record(firstEntry)? = shownEntries.first {
            XCTAssertEqual(firstEntry["id"], .string("entry.74"))
            let title = try XCTUnwrap(firstEntry["title"]?.asString)
            let titleElement = try XCTUnwrap(view.loomView.elements(where: { $0.kind == .text && $0.style.text == title }, limit: 1).first)
            XCTAssertEqual(titleElement.style.lineLimit, 1)
            if case let .string(subtitle)? = firstEntry["subtitle"] {
                XCTAssertTrue(subtitle.contains("Planner"))
            } else {
                XCTFail("Expected subtitle string")
            }
        } else {
            XCTFail("Expected first entry record")
        }

        // Show all reveals remaining 15 entries.
        page.handle(event: "showAllActivity", args: [])
        view.syncState()
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        XCTAssertEqual(view.loomView.runtime.value(of: "activityMoreCount"), .int(0))
        guard case let .list(allDays)? = view.loomView.runtime.value(of: "activityDays") else {
            return XCTFail("Expected full activityDays list")
        }
        let allShown = allDays.flatMap { day -> [Value] in
            guard case let .record(record) = day,
                  case let .list(items)? = record["items"] else { return [] }
            return items
        }
        XCTAssertEqual(allShown.count, 75)

        // Export calls export hook.
        page.handle(event: "exportActivity", args: [])
        XCTAssertEqual(exported, 1)

        // Clear requests confirmation; accepting clears the feed.
        page.handle(event: "clearActivity", args: [])
        XCTAssertNotNil(pendingClearAccept)
        XCTAssertEqual(activityFeed.snapshot.total, 75)
        pendingClearAccept?()
        XCTAssertEqual(activityFeed.snapshot.total, 0)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "activityTotal"), .int(0))
        XCTAssertEqual(view.loomView.runtime.value(of: "activityDays"), .list([]))
    }
}
