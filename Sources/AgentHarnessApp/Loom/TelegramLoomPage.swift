import AppKit
import Foundation
import HarnessCore
import LoomCore

@MainActor
final class TelegramLoomPage: DictatorLoomPage {
    let screenID = "telegram"

    private let controller: HarnessController
    let state: TelegramPageState
    let activity: TelegramActivityFeed
    private let invalidate: () -> Void
    private let confirmFullAccess: @MainActor (@MainActor @escaping () -> Void) -> Void
    private let confirmRemoveBotToken: @MainActor (@MainActor @escaping () -> Void) -> Void
    private let confirmUnpairBot: @MainActor (String, @MainActor @escaping () -> Void) -> Void
    private let confirmClearActivity: @MainActor (@MainActor @escaping () -> Void) -> Void

    private var pendingClearBotTokenInput = false

    var setTelegramBotEnabled: @MainActor (Bool) -> Void
    var saveTelegramBotToken: @MainActor (String) -> Bool
    var removeTelegramBotToken: @MainActor () -> Void
    var beginTelegramBotPairing: @MainActor () -> Void
    var cancelTelegramBotPairing: @MainActor () -> Void
    var unpairTelegramBot: @MainActor () -> Void
    var refreshTelegramBotIdentity: @MainActor () -> Void
    var setTelegramBotTopics: @MainActor (TelegramBotTopics) -> Void
    var openTelegramLink: @MainActor (String) -> Void
    var copyToPasteboard: @MainActor (String) -> Void
    var keepTelegramReset: @MainActor () -> Void
    var restoreTelegram: @MainActor (TelegramPermissions) -> Void
    var resetState: @MainActor () -> (reset: StateSealReset, restorable: TelegramPermissions?)?
    var agentsProvider: @MainActor () -> [Int: String]
    var exportActivity: @MainActor (TelegramActivityFeed) -> Void

    init(
        controller: HarnessController,
        state: TelegramPageState = TelegramPageState(),
        activity: TelegramActivityFeed,
        invalidate: @escaping () -> Void,
        confirmFullAccess: @MainActor @escaping (@MainActor @escaping () -> Void) -> Void = TelegramLoomPage.defaultConfirmFullAccess,
        confirmRemoveBotToken: @MainActor @escaping (@MainActor @escaping () -> Void) -> Void = TelegramLoomPage.defaultConfirmRemoveBotToken,
        confirmUnpairBot: @MainActor @escaping (String, @MainActor @escaping () -> Void) -> Void = TelegramLoomPage.defaultConfirmUnpairBot,
        confirmClearActivity: @MainActor @escaping (@MainActor @escaping () -> Void) -> Void = TelegramLoomPage.defaultConfirmClearActivity
    ) {
        self.controller = controller
        self.state = state
        self.activity = activity
        self.invalidate = invalidate
        self.confirmFullAccess = confirmFullAccess
        self.confirmRemoveBotToken = confirmRemoveBotToken
        self.confirmUnpairBot = confirmUnpairBot
        self.confirmClearActivity = confirmClearActivity
        self.setTelegramBotEnabled = { [weak controller] in controller?.setTelegramBotEnabled($0) }
        self.saveTelegramBotToken = { [weak controller] in controller?.saveTelegramBotToken($0) ?? false }
        self.removeTelegramBotToken = { [weak controller] in controller?.removeTelegramBotToken() }
        self.beginTelegramBotPairing = { [weak controller] in controller?.beginTelegramBotPairing() }
        self.cancelTelegramBotPairing = { [weak controller] in controller?.cancelTelegramBotPairing() }
        self.unpairTelegramBot = { [weak controller] in controller?.unpairTelegramBot() }
        self.refreshTelegramBotIdentity = { [weak controller] in controller?.refreshTelegramBotIdentity() }
        self.setTelegramBotTopics = { [weak controller] in controller?.setTelegramBotTopics($0) }
        self.openTelegramLink = { [weak controller] in controller?.openTelegramLink($0) }
        self.copyToPasteboard = { TelegramSettingsPage.copyToPasteboard($0) }
        self.keepTelegramReset = { [weak controller] in controller?.keepTelegramReset() }
        self.restoreTelegram = { [weak controller] in controller?.restoreTelegram($0) }
        self.resetState = { [weak controller] in
            guard let controller, let reset = controller.telegramReset else { return nil }
            return (reset, controller.restorableTelegram)
        }
        self.agentsProvider = { [weak controller] in
            controller.map(TelegramActivityPage.agents) ?? [:]
        }
        self.exportActivity = TelegramLoomPage.defaultExportActivity
    }

    func makeState() -> [String: Value] {
        let telegram = controller.telegram
        let bot = controller.telegramBot

        let tabTitles: [Value] = [
            .string(L10n.tr("section.permissions")),
            .string(L10n.tr("settingsTips.activity.log"))
        ]

        // StateSeal Reset Notice & Restore Review
        let currentReset = resetState()
        if currentReset == nil {
            state.reviewingRestore = false
        }
        let hasReset = currentReset != nil
        let resetSubtitle: String
        let hasRestorable: Bool
        let reviewingRestore: Bool
        let restoreCaption: String
        let restoreGrants: [Value]
        if let currentReset {
            let date = currentReset.reset.at.formatted(date: .abbreviated, time: .shortened)
            resetSubtitle = currentReset.reset.reason == .sealLost
                ? L10n.tr("settingsWindow.reset.seal.lost", L10n.argument(date))
                : L10n.tr("settingsWindow.reset.changed.outside", L10n.argument(date))
            hasRestorable = currentReset.restorable != nil
            if state.reviewingRestore, let restored = currentReset.restorable {
                reviewingRestore = true
                restoreCaption = L10n.tr("settingsWindow.reset.review.caption", L10n.argument(currentReset.reset.rejected ?? ""))
                restoreGrants = telegram.grants(to: restored).map { grant in
                    let row = TelegramSettingsPage.grantRow(grant)
                    return .record([
                        "id": .string(grant.key),
                        "title": .string(row.title),
                        "subtitle": .string(row.subtitle)
                    ])
                }
            } else {
                reviewingRestore = false
                restoreCaption = ""
                restoreGrants = []
            }
        } else {
            resetSubtitle = ""
            hasRestorable = false
            reviewingRestore = false
            restoreCaption = ""
            restoreGrants = []
        }

        // Remote Control Bot
        let botName = bot.bot.map { "@\($0)" } ?? L10n.tr("settingsWindow.the.bot")
        let botTokenPrefix = bot.bot.map { "@\($0) · " } ?? ""
        let botTokenSubtitle = L10n.tr("settingsWindow.stored.in.your.keychain", L10n.argument(botTokenPrefix))

        let botOwnerMode: String
        let botOwnerTitle: String
        let botOwnerSubtitle: String
        let botCanPair: Bool
        if let owner = bot.owner {
            botOwnerMode = "paired"
            botOwnerTitle = L10n.tr("settingsWindow.paired.with", L10n.argument(owner.title))
            botOwnerSubtitle = ""
            botCanPair = false
        } else if let code = bot.pairing {
            let until = code.expires.formatted(date: .omitted, time: .shortened)
            let wrong = code.failures > 0 ? L10n.tr("bot.pairing.wrongCodes", code.failures) : ""
            botOwnerMode = "pairing"
            botOwnerTitle = L10n.tr("settingsWindow.send.pair.to", L10n.argument(code.display), L10n.argument(botName))
            botOwnerSubtitle = L10n.tr("settingsWindow.works.once.until.copy.link.opens.the.bot", L10n.argument(until), L10n.argument(wrong))
            botCanPair = false
        } else {
            let ready = bot.enabled && bot.state == .polling
            let hint = ready
                ? L10n.tr("settingsWindow.pair.the.telegram.account.that.may.use.the")
                : L10n.tr("settingsWindow.turn.the.bot.on.to.pair.your.account")
            botOwnerMode = "unpaired"
            botOwnerTitle = ""
            botOwnerSubtitle = bot.pairingBurned ? L10n.tr("settingsWindow.pairing.burned") : hint
            botCanPair = ready
        }

        // Remote Control Bot — Topics
        let topics = bot.topics ?? TelegramBotTopics(enabled: false)
        let botTopicsReady = Self.isBotTopicsReady(bot)
        let botTopicsSubtitle = topics.enabled
            ? L10n.tr("telegramBotSetup.topics.on", L10n.argument(botName))
            : L10n.tr("telegramBotSetup.topics.off", L10n.argument(botName))

        // Remote Control Bot — Setup Checklist
        let botGuest = bot.guest == true
        let botGuestSubtitle = botGuest
            ? L10n.tr("telegramBotSetup.guest.on", L10n.argument(botName))
            : L10n.tr("telegramBotSetup.guest.off", L10n.argument(botName))
        let botInline = bot.inline == true
        let botInlineSubtitle = botInline
            ? L10n.tr("telegramBotSetup.inline.on", L10n.argument(botName))
            : L10n.tr("telegramBotSetup.inline.off", L10n.argument(botName))
        let botInlineFeedback = bot.inlineFeedback
        let botInlineFeedbackSubtitle = botInlineFeedback
            ? L10n.tr("telegramBotSetup.feedback.on")
            : L10n.tr("telegramBotSetup.feedback.off", L10n.argument(botName))
        let botGroupsSubtitle = L10n.tr("telegramBotSetup.groups.subtitle", L10n.argument(botName))

        // Agent in Telegram & Permissions
        let actionRecords: [Value] = telegram.fullAccess ? [] : TelegramCatalog.tools.map { tool in
            let rule = telegram.actions[tool.name] ?? "deny"
            let selected = TelegramSettingsPage.rules.firstIndex(of: rule) ?? 2
            return .record([
                "id": .string(tool.name),
                "title": .string(tool.localizedTitle),
                "subtitle": .string(tool.localizedSubtitle),
                "selected": .int(selected)
            ])
        }

        let savedMessagesIndex = TelegramSettingsPage.rules.firstIndex(of: telegram.savedMessages) ?? 1

        let blockedRecords: [Value] = telegram.blockedChats.map { chat in
            .record([
                "id": .string(chat),
                "chat": .string(chat)
            ])
        }

        let alwaysRecords: [Value] = telegram.alwaysAllow.map { rule in
            let place = rule.chat.map { rule.title ?? $0 } ?? L10n.tr("settingsWindow.always.allowed.everywhere")
            let title = TelegramSettingsPage.titles[rule.action]?.0 ?? rule.action
            return .record([
                "id": .string("\(rule.account ?? "").\(rule.action).\(rule.chat ?? "")"),
                "account": .string(rule.account ?? ""),
                "action": .string(rule.action),
                "chat": .string(rule.chat ?? ""),
                "title": .string(title),
                "subtitle": .string([rule.account, place].compactMap { $0 }.joined(separator: " · "))
            ])
        }

        // Activity Log
        let snapshot = activity.snapshot
        let total = snapshot.total
        let activitySummary = total == 0
            ? L10n.tr("telegramActivityPage.nothing.recorded.yet")
            : total == 1
                ? L10n.tr("telegramActivityPage.1.action.recorded")
                : L10n.tr("telegramActivityPage.actions.recorded", total)

        let activityDays = state.activity ? makeActivityDays(snapshot.entries, total: total) : []

        let hidden = state.showAll ? 0 : max(0, snapshot.entries.count - TelegramActivityPage.pageSize)
        let activityMoreTitle = hidden > 0 ? L10n.tr("telegramActivityPage.earlier", hidden) : ""
        let activityOlderNote = (hidden == 0 && total > snapshot.entries.count)
            ? L10n.tr("telegramActivityPage.the.latest.are.shown.export.the.log.to", L10n.argument(snapshot.entries.count), L10n.argument(total))
            : ""

        var values: [String: Value] = [
            "tabTitles": .list(tabTitles),
            "activityTab": .bool(state.activity),

            "hasReset": .bool(hasReset),
            "resetSubtitle": .string(resetSubtitle),
            "hasRestorable": .bool(hasRestorable),
            "reviewingRestore": .bool(reviewingRestore),
            "restoreCaption": .string(restoreCaption),
            "restoreGrants": .list(restoreGrants),

            "botHasToken": .bool(bot.hasToken),
            "botEnabled": .bool(bot.enabled),
            "botStatus": .string(TelegramSettingsPage.botStatus(bot)),
            "botTokenSubtitle": .string(botTokenSubtitle),
            "botHasUsername": .bool(bot.bot != nil),
            "botOwnerMode": .string(botOwnerMode),
            "botOwnerTitle": .string(botOwnerTitle),
            "botOwnerSubtitle": .string(botOwnerSubtitle),
            "botCanPair": .bool(botCanPair),

            "botTopicsEnabled": .bool(topics.enabled),
            "botTopicsReady": .bool(botTopicsReady),
            "botTopicsSubtitle": .string(botTopicsSubtitle),
            "botTopicsUsersCreate": .bool(topics.usersCreate),
            "botTopicsSidebar": .bool(topics.sidebar),

            "botGuest": .bool(botGuest),
            "botGuestSubtitle": .string(botGuestSubtitle),
            "botInline": .bool(botInline),
            "botInlineSubtitle": .string(botInlineSubtitle),
            "botInlineFeedback": .bool(botInlineFeedback),
            "botInlineFeedbackSubtitle": .string(botInlineFeedbackSubtitle),
            "botGroupsSubtitle": .string(botGroupsSubtitle),

            "telegramEnabled": .bool(telegram.enabled),
            "fullAccess": .bool(telegram.fullAccess),
            "ruleTitles": .list(TelegramSettingsPage.ruleTitles.map(Value.string)),
            "actions": .list(actionRecords),
            "maxMessages": .int(telegram.maxMessages),
            "maxMessagesText": .string(L10n.argument(telegram.maxMessages)),
            "maxMessagesSubtitle": .string(L10n.tr("settingsWindow.at.most", L10n.argument(telegram.maxMessages))),
            "savedMessagesIndex": .int(savedMessagesIndex),
            "blockedChats": .list(blockedRecords),
            "alwaysAllowed": .list(alwaysRecords),

            "activityTotal": .int(total),
            "activitySummary": .string(activitySummary),
            "activityDays": .list(activityDays),
            "activityMoreCount": .int(hidden),
            "activityMoreTitle": .string(activityMoreTitle),
            "activityOlderNote": .string(activityOlderNote)
        ]

        if pendingClearBotTokenInput {
            values["botTokenInput"] = .string("")
            pendingClearBotTokenInput = false
        }

        return values
    }

    private func makeActivityDays(_ entries: [TelegramActivityEntry], total: Int) -> [Value] {
        let shown = state.showAll ? entries : Array(entries.prefix(TelegramActivityPage.pageSize))
        guard !shown.isEmpty else { return [] }
        let agents = agentsProvider()
        let titles = TelegramSettingsPage.titles.mapValues(\.0)
        let timeFormatter = DateFormatter()
        timeFormatter.dateStyle = .none
        timeFormatter.timeStyle = .short
        let dayFormatter = DateFormatter()
        dayFormatter.dateStyle = .medium
        dayFormatter.timeStyle = .none
        dayFormatter.doesRelativeDateFormatting = true
        var ordinal = total
        return TelegramActivityLog.days(shown).map { day, items in
            let entryRecords: [Value] = items.map { entry in
                ordinal -= 1
                return .record([
                    "id": .string("entry.\(ordinal)"),
                    "icon": .string(Self.outcomeIcon(entry.outcome)),
                    "title": .string(TelegramActivityPage.title(entry, titles: titles)),
                    "subtitle": .string(TelegramActivityPage.subtitle(entry, agents: agents, time: timeFormatter.string(from:)))
                ])
            }
            return .record([
                "id": .string("day.\(Int(day.timeIntervalSince1970))"),
                "title": .string(dayFormatter.string(from: day)),
                "items": .list(entryRecords)
            ])
        }
    }

    func handle(event: String, args: [Value]) {
        switch event {
        case "selectTab":
            guard let index = Self.intArg(args.first), index == 0 || index == 1 else { return }
            state.activity = index == 1
            state.showAll = false
            invalidate()

        // StateSeal Reset Notice & Restore Review
        case "reviewRestore":
            guard resetState()?.restorable != nil else { return }
            state.reviewingRestore = true
            invalidate()

        case "keepReset":
            guard resetState() != nil else { return }
            state.reviewingRestore = false
            keepTelegramReset()
            invalidate()

        case "cancelRestore":
            state.reviewingRestore = false
            invalidate()

        case "applyRestore":
            guard let restored = resetState()?.restorable else { return }
            state.reviewingRestore = false
            restoreTelegram(restored)
            invalidate()

        // Remote Control Bot
        case "setBotEnabled":
            guard controller.telegramBot.hasToken, let enabled = Self.boolArg(args.first) else { return }
            setTelegramBotEnabled(enabled)
            invalidate()

        case "saveBotToken":
            guard let token = args.first?.asString, !token.isEmpty else { return }
            if saveTelegramBotToken(token) {
                pendingClearBotTokenInput = true
            }
            invalidate()

        case "removeBotToken":
            guard controller.telegramBot.hasToken else { return }
            confirmRemoveBotToken { [weak self] in
                self?.removeTelegramBotToken()
                self?.invalidate()
            }

        case "beginBotPairing":
            let bot = controller.telegramBot
            guard bot.hasToken, bot.owner == nil, bot.pairing == nil, bot.enabled, bot.state == .polling else { return }
            beginTelegramBotPairing()
            invalidate()

        case "copyPairingCommand":
            guard let code = controller.telegramBot.pairing else { return }
            copyToPasteboard("/pair \(code.display)")

        case "copyPairingLink":
            guard let code = controller.telegramBot.pairing, let username = controller.telegramBot.bot else { return }
            copyToPasteboard("https://t.me/\(username)?start=\(code.value)")

        case "cancelBotPairing":
            guard controller.telegramBot.pairing != nil else { return }
            cancelTelegramBotPairing()
            invalidate()

        case "unpairBot":
            guard let owner = controller.telegramBot.owner else { return }
            confirmUnpairBot(owner.name) { [weak self] in
                self?.unpairTelegramBot()
                self?.invalidate()
            }

        case "setBotTopicsEnabled":
            let bot = controller.telegramBot
            guard Self.isBotTopicsReady(bot), let enabled = Self.boolArg(args.first) else { return }
            var changed = bot.topics ?? TelegramBotTopics(enabled: false)
            changed.enabled = enabled
            setTelegramBotTopics(changed)
            invalidate()

        case "setBotTopicsUsersCreate":
            let bot = controller.telegramBot
            guard Self.isBotTopicsReady(bot), let enabled = Self.boolArg(args.first) else { return }
            var changed = bot.topics ?? TelegramBotTopics(enabled: false)
            guard changed.enabled else { return }
            changed.usersCreate = enabled
            setTelegramBotTopics(changed)
            invalidate()

        case "setBotTopicsSidebar":
            let bot = controller.telegramBot
            guard Self.isBotTopicsReady(bot), let enabled = Self.boolArg(args.first) else { return }
            var changed = bot.topics ?? TelegramBotTopics(enabled: false)
            guard changed.enabled else { return }
            changed.sidebar = enabled
            setTelegramBotTopics(changed)
            invalidate()

        case "refreshBotIdentity":
            refreshTelegramBotIdentity()
            invalidate()

        case "openBotFather":
            openTelegramLink("https://t.me/BotFather")

        case "openBotFatherApp":
            openTelegramLink("https://t.me/BotFather?startapp")

        case "addBotToGroup":
            guard let username = controller.telegramBot.bot else { return }
            openTelegramLink("https://t.me/\(username)?startgroup=true")

        // Agent in Telegram & Permissions
        case "setTelegramEnabled":
            guard let enabled = Self.boolArg(args.first) else { return }
            updateTelegram { $0.enabled = enabled }

        case "setFullAccess":
            guard controller.telegram.enabled, let enabled = Self.boolArg(args.first) else { return }
            if !enabled {
                updateTelegram { $0.fullAccess = false }
            } else {
                confirmFullAccess { [weak self] in
                    self?.updateTelegram { $0.fullAccess = true }
                }
            }

        case "setActionRule":
            guard args.count >= 2,
                  let action = args[0].asString,
                  TelegramSettingsPage.titles[action] != nil,
                  let choice = Self.intArg(args[1]),
                  TelegramSettingsPage.rules.indices.contains(choice) else {
                return
            }
            let rule = TelegramSettingsPage.rules[choice]
            updateTelegram { $0.actions[action] = rule }

        case "stepMaxMessages":
            guard let delta = Self.stepDelta(args.first) else { return }
            let current = controller.telegram.maxMessages
            let next = min(100, max(5, current + delta))
            guard next != current else { return }
            updateTelegram { $0.maxMessages = next }

        case "setSavedMessages":
            guard let choice = Self.intArg(args.first),
                  TelegramSettingsPage.rules.indices.contains(choice) else {
                return
            }
            let rule = TelegramSettingsPage.rules[choice]
            updateTelegram { $0.savedMessages = rule }

        case "blockChat":
            guard let rawChat = args.first?.asString else { return }
            let chat = rawChat.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !chat.isEmpty else { return }
            updateTelegram { try? $0.apply(["block", chat]) }

        case "unblockChat":
            guard let chat = args.first?.asString, !chat.isEmpty else { return }
            SettingsDust.arm()
            updateTelegram { try? $0.apply(["unblock", chat]) }

        case "forgetAlways":
            guard let action = args.first?.asString, !action.isEmpty else { return }
            let rawChat = args.dropFirst().first?.asString ?? ""
            let chat = rawChat.isEmpty ? nil : rawChat
            let owner = args.dropFirst(2).first?.asString
            updateTelegram { $0.forgetAlways(action: action, chat: chat, account: owner.flatMap { $0.isEmpty ? nil : $0 }) }

        // Activity Log
        case "exportActivity":
            guard activity.snapshot.total > 0 else { return }
            exportActivity(activity)

        case "clearActivity":
            guard activity.snapshot.total > 0 else { return }
            confirmClearActivity { [weak self] in
                self?.activity.clear()
                self?.invalidate()
            }

        case "showAllActivity":
            state.showAll = true
            invalidate()

        default:
            break
        }
    }

    func reveal(_ focus: String) {
        state.activity = focus == "telegram.activityLog"
        state.showAll = false
    }

    private func updateTelegram(_ body: (inout TelegramPermissions) -> Void) {
        if controller.paths != nil {
            controller.changeTelegram(body)
        } else {
            body(&controller.telegram)
        }
        invalidate()
    }

    static func defaultConfirmFullAccess(accept: @MainActor @escaping () -> Void) {
        SettingsAlert.confirm(
            L10n.tr("settingsWindow.give.the.agent.full.access.to.telegram"),
            L10n.tr("settingsWindow.it.will.send.messages.and.files.forward.react"),
            ok: L10n.tr("settingsWindow.give.full.access")
        ) {
            MainActor.assumeIsolated { accept() }
        }
    }

    static func defaultConfirmRemoveBotToken(accept: @MainActor @escaping () -> Void) {
        SettingsAlert.confirm(
            L10n.tr("settingsWindow.remove.the.bot.token"),
            L10n.tr("settingsWindow.the.bot.stops.and.forgets.who.it.is"),
            ok: L10n.tr("modelPage.remove"),
            destructive: true
        ) {
            MainActor.assumeIsolated { accept() }
        }
    }

    static func defaultConfirmUnpairBot(_ ownerName: String, accept: @MainActor @escaping () -> Void) {
        SettingsAlert.confirm(
            L10n.tr("settingsWindow.unpair.1132", L10n.argument(ownerName)),
            L10n.tr("settingsWindow.the.bot.stops.answering.this.account.until.you"),
            ok: L10n.tr("settingsWindow.unpair"),
            destructive: true
        ) {
            MainActor.assumeIsolated { accept() }
        }
    }

    static func defaultConfirmClearActivity(accept: @MainActor @escaping () -> Void) {
        SettingsAlert.confirm(
            L10n.tr("telegramActivityPage.clear.the.activity.log"),
            L10n.tr("telegramActivityPage.the.record.of.everything.agents.changed.in.telegram"),
            ok: L10n.tr("computerPage.clear"),
            destructive: true
        ) {
            MainActor.assumeIsolated { accept() }
        }
    }

    static func defaultExportActivity(_ feed: TelegramActivityFeed) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Agent Activity.jsonl" //TODOLANG
        panel.canCreateDirectories = true
        let handleResponse: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destination = panel.url else { return }
            do {
                try TelegramActivityLog.export(feed.urls, to: destination)
            } catch {
                SettingsAlert.confirm(
                    L10n.tr("telegramActivityPage.the.log.couldn.t.be.exported"),
                    error.localizedDescription,
                    ok: L10n.tr("pluginsPage.ok"),
                    cancel: L10n.tr("settingsAbout.close")
                ) {}
            }
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated { handleResponse(response) }
            }
        } else {
            handleResponse(panel.runModal())
        }
    }

    static func outcomeIcon(_ outcome: TelegramActivityEntry.Outcome) -> String {
        switch outcome {
        case .done: return "icon:checkmark:mint"
        case .declined: return "icon:hand.raised.fill:gray"
        case .blocked: return "icon:lock.fill:amber"
        case .failed: return "icon:exclamationmark.triangle.fill:rose"
        }
    }

    private static func isBotTopicsReady(_ bot: TelegramBotStatus) -> Bool {
        bot.hasToken && bot.enabled && bot.state == .polling && bot.bot != nil && !bot.topicsBusy
    }

    private static func boolArg(_ value: Value?) -> Bool? {
        if case let .bool(flag) = value {
            return flag
        }
        return nil
    }

    private static func intArg(_ value: Value?) -> Int? {
        switch value {
        case let .int(index):
            return index
        case let .double(number):
            return Int(number)
        default:
            return nil
        }
    }

    private static func stepDelta(_ value: Value?) -> Int? {
        switch value {
        case let .string(direction):
            if direction == "dec" { return -5 }
            if direction == "inc" { return 5 }
            return nil
        case let .int(direction):
            guard direction != 0 else { return nil }
            return direction < 0 ? -5 : 5
        case let .double(direction):
            guard direction != 0 else { return nil }
            return direction < 0 ? -5 : 5
        default:
            return nil
        }
    }
}
