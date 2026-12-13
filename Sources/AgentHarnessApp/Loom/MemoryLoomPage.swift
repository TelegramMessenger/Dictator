import AppKit
import Foundation
import HarnessCore
import LoomCore

@MainActor
final class MemoryLoomPage: DictatorLoomPage {
    let screenID = "memory"

    private static let shownSaved = 8
    private static let shownLearned = 20

    private let controller: HarnessController
    let state: MemoryPageState
    private let invalidate: () -> Void
    private let confirmForgetMemory: @MainActor (MemoryItem, @MainActor @escaping () -> Void) -> Void
    private let confirmForgetEverything: @MainActor (@MainActor @escaping () -> Void) -> Void

    private var initialQuestion: String?
    private var restoredNewMemoryText: String?

    var setDeepMemory: @MainActor (Bool) -> Void
    var setLearnUsage: @MainActor (Bool) -> Void
    var reviewMemoryNow: @MainActor () -> Void
    var addMemory: @MainActor (String, MemoryItem.Kind) -> Bool
    var forgetMemory: @MainActor (Int) -> Void
    var askMemory: @MainActor (String) -> Void
    var syncDeepMemoryNow: @MainActor () -> Void
    var retryBackgroundInstalls: @MainActor () -> Void
    var clearMemory: @MainActor () -> Void
    var presentKindMenu: @MainActor ([String], Int, @escaping @MainActor (Int) -> Void) -> Void

    init(
        controller: HarnessController,
        state: MemoryPageState = MemoryPageState(),
        invalidate: @escaping () -> Void,
        confirmForgetMemory: @MainActor @escaping (MemoryItem, @MainActor @escaping () -> Void) -> Void = MemoryLoomPage.defaultConfirmForgetMemory,
        confirmForgetEverything: @MainActor @escaping (@MainActor @escaping () -> Void) -> Void = MemoryLoomPage.defaultConfirmForgetEverything
    ) {
        self.controller = controller
        self.state = state
        self.invalidate = invalidate
        self.confirmForgetMemory = confirmForgetMemory
        self.confirmForgetEverything = confirmForgetEverything
        self.initialQuestion = state.question.isEmpty ? nil : state.question
        self.setDeepMemory = { [weak controller] in controller?.setDeepMemory($0) }
        self.setLearnUsage = { [weak controller] in controller?.setLearnUsage($0) }
        self.reviewMemoryNow = { [weak controller] in controller?.reviewMemoryNow() }
        self.addMemory = { [weak controller] text, kind in controller?.addMemory(text, kind: kind) ?? false }
        self.forgetMemory = { [weak controller] in controller?.forgetMemory($0) }
        self.askMemory = { [weak controller] in controller?.askMemory($0) }
        self.syncDeepMemoryNow = { [weak controller] in controller?.syncDeepMemoryNow() }
        self.retryBackgroundInstalls = { [weak controller] in controller?.retryBackgroundInstalls() }
        self.clearMemory = { [weak controller] in controller?.clearMemory() }
        self.presentKindMenu = { titles, selected, choose in
            let items = titles.enumerated().map { index, title in
                DictatorLoomMenuItem(title, selected: index == selected) {
                    choose(index)
                }
            }
            DictatorLoomMenu.present(items: items)
        }
    }

    func makeState() -> [String: Value] {
        let deepMode = Self.deepMode(controller)
        let deepCanInstall = controller.installingPlugin == nil && controller.isProvisioned
        let deepOn = !controller.deepPaused
        let deepEnabled = controller.deepMemoryInstalled && !controller.deepPaused

        let reviewButtonTitle = controller.reviewingMemory
            ? L10n.tr("memoryPage.reviewing")
            : L10n.tr("memoryPage.review.now")
        let canReview = !controller.reviewingMemory && controller.phase == .ready

        let tabTitles: [Value] = [
            .string(L10n.tr("memoryPage.saved", L10n.argument(controller.memories.count))),
            .string(L10n.tr("memoryPage.learned", L10n.argument(controller.learnedFacts.count)))
        ]

        let limitedSaved = state.showAll ? nil : Self.shownSaved
        let groups = state.learned ? [] : MemorySettingsPage.groups(controller.memories, limit: limitedSaved)
        let savedGroups: [Value] = groups.map { group in
            let items: [Value] = group.items.map { item in
                let detail = "\(item.shownSource) · \(item.updated.formatted(.relative(presentation: .named)))"
                return .record([
                    "id": .int(item.id),
                    "text": .string(item.text),
                    "detail": .string(detail)
                ])
            }
            return .record([
                "id": .string(group.kind.rawValue),
                "caption": .string("\(Self.kindTitle(group.kind)) · \(group.total)"),
                "items": .list(items)
            ])
        }
        let moreSavedCount = (limitedSaved != nil && controller.memories.count > Self.shownSaved)
            ? (controller.memories.count - Self.shownSaved)
            : 0
        let moreSavedTitle = moreSavedCount > 0 ? L10n.tr("memoryPage.more", moreSavedCount) : ""

        let addCaption = controller.memories.isEmpty
            ? L10n.tr("memoryPage.nothing.saved.yet")
            : L10n.tr("memoryPage.add")
        let kindTitles: [Value] = MemoryItem.Kind.allCases.map { .string(Self.kindTitle($0)) }
        let selectedKindIndex = MemoryItem.Kind.allCases.firstIndex(of: state.kind) ?? 0

        let learnedOffNote = controller.deepMemoryInstalled
            ? L10n.tr("memoryPage.deep.memory.is.off.turn.it.on.above")
            : L10n.tr("memoryPage.install.deep.memory.above.it.turns.conversations.into")
        let canAsk = canAskMemory()
        let askButtonTitle = controller.askingMemory
            ? L10n.tr("memoryPage.thinking")
            : L10n.tr("memoryPage.ask")

        let allFacts = controller.learnedFacts
        let limitedFacts = allFacts.prefix(state.showAll ? allFacts.count : Self.shownLearned)
        let running = controller.deepStatus?.running == true
        let moreLearnedCount = allFacts.count - limitedFacts.count
        let moreLearnedTitle = moreLearnedCount > 0 ? L10n.tr("memoryPage.more", moreLearnedCount) : ""
        let patternsCaption = L10n.tr("memoryPage.patterns", L10n.argument(allFacts.count))
        let patternsHeaderTitle: String
        if allFacts.isEmpty {
            patternsHeaderTitle = controller.learnedError
                ?? (running
                    ? L10n.tr("memoryPage.nothing.learned.yet.patterns.appear.after.a.few")
                    : L10n.tr("memoryPage.shows.up.once.the.agent.is.running"))
        } else {
            patternsHeaderTitle = L10n.tr("memoryPage.patterns.the.agent.learned")
        }
        let visibleFacts = state.learned && deepEnabled ? limitedFacts : []
        let learnedFacts: [Value] = visibleFacts.enumerated().map { index, fact in
            let detail = ([fact.date.map { $0.formatted(date: .abbreviated, time: .omitted) }]
                + [fact.entities.isEmpty ? nil : fact.entities.prefix(4).joined(separator: ", ")])
                .compactMap { $0 }
                .joined(separator: " · ")
            return .record([
                "id": .string("fact.\(index)"),
                "text": .string(fact.text),
                "detail": .string(detail)
            ])
        }

        var values: [String: Value] = [
            "deepMode": .string(deepMode),
            "deepSubtitle": .string(Self.deepSubtitle(controller)),
            "deepCanInstall": .bool(deepCanInstall),
            "deepOn": .bool(deepOn),
            "deepEnabled": .bool(deepEnabled),
            "learnUsage": .bool(controller.learnUsage),
            "usageSubtitle": .string(Self.usageSubtitle(controller)),
            "reviewSubtitle": .string(Self.reviewSubtitle(controller)),
            "reviewButtonTitle": .string(reviewButtonTitle),
            "canReview": .bool(canReview),
            "tabTitles": .list(tabTitles),
            "learnedTab": .bool(state.learned),
            "savedGroups": .list(savedGroups),
            "moreSavedCount": .int(moreSavedCount),
            "moreSavedTitle": .string(moreSavedTitle),
            "addCaption": .string(addCaption),
            "kindTitles": .list(kindTitles),
            "selectedKindIndex": .int(selectedKindIndex),
            "selectedKindTitle": .string(Self.kindTitle(state.kind)),
            "learnedOffNote": .string(learnedOffNote),
            "askButtonTitle": .string(askButtonTitle),
            "canAsk": .bool(canAsk),
            "memoryAnswer": .string(controller.memoryAnswer ?? ""),
            "patternsCaption": .string(patternsCaption),
            "patternsHeaderTitle": .string(patternsHeaderTitle),
            "canUpdatePatterns": .bool(running),
            "learnedFacts": .list(learnedFacts),
            "moreLearnedCount": .int(moreLearnedCount),
            "moreLearnedTitle": .string(moreLearnedTitle),
            "allEmpty": .bool(isAllEmpty())
        ]

        if let initialQuestion {
            values["question"] = .string(initialQuestion)
            self.initialQuestion = nil
        }
        if let restoredNewMemoryText {
            values["newMemoryText"] = .string(restoredNewMemoryText)
            self.restoredNewMemoryText = nil
        }

        return values
    }

    func handle(event: String, args: [Value]) {
        switch event {
        case "setDeepMemory":
            guard let enabled = Self.boolArg(args.first) else { return }
            let mode = Self.deepMode(controller)
            if mode == "spinner" || mode == "retry" { return }
            if mode == "install" {
                guard enabled, controller.installingPlugin == nil, controller.isProvisioned else { return }
            }
            setDeepMemory(enabled)
            invalidate()

        case "retryDeepMemoryInstall":
            guard Self.deepMode(controller) == "retry" else { return }
            retryBackgroundInstalls()
            invalidate()

        case "setLearnUsage":
            guard let enabled = Self.boolArg(args.first) else { return }
            setLearnUsage(enabled)
            invalidate()

        case "reviewMemoryNow":
            guard !controller.reviewingMemory, controller.phase == .ready else { return }
            reviewMemoryNow()
            invalidate()

        case "selectTab":
            guard let index = Self.intArg(args.first), index == 0 || index == 1 else { return }
            state.learned = index == 1
            state.showAll = false
            invalidate()

        case "showAll":
            state.showAll = true
            invalidate()

        case "openKindMenu":
            let titles = MemoryItem.Kind.allCases.map { Self.kindTitle($0) }
            let selected = MemoryItem.Kind.allCases.firstIndex(of: state.kind) ?? 0
            presentKindMenu(titles, selected) { [weak self] index in
                guard let self, MemoryItem.Kind.allCases.indices.contains(index) else { return }
                self.state.kind = MemoryItem.Kind.allCases[index]
                self.invalidate()
            }

        case "selectKind":
            guard let index = Self.intArg(args.first),
                  MemoryItem.Kind.allCases.indices.contains(index) else { return }
            state.kind = MemoryItem.Kind.allCases[index]
            invalidate()

        case "addMemory":
            guard let rawText = args.first?.asString else { return }
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            if !addMemory(trimmed, state.kind) {
                restoredNewMemoryText = rawText
            }
            invalidate()

        case "forgetMemory":
            guard let id = Self.intArg(args.first),
                  let item = controller.memories.first(where: { $0.id == id }) else { return }
            confirmForgetMemory(item) { [weak self] in
                SettingsDust.arm()
                self?.forgetMemory(item.id)
                self?.invalidate()
            }

        case "editQuestion":
            guard let text = args.first?.asString else { return }
            state.question = text

        case "askMemory":
            guard canAskMemory(),
                  let rawQuestion = args.first?.asString else { return }
            let trimmed = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            state.question = rawQuestion
            askMemory(trimmed)
            invalidate()

        case "syncDeepMemoryNow":
            guard controller.deepStatus?.running == true else { return }
            syncDeepMemoryNow()
            invalidate()

        case "forgetEverything":
            guard !isAllEmpty() else { return }
            confirmForgetEverything { [weak self] in
                self?.clearMemory()
                self?.invalidate()
            }

        default:
            break
        }
    }

    func reveal(_ focus: String) {
        if focus == "memory.list" {
            state.learned = false
            state.showAll = false
        }
    }

    static func defaultConfirmForgetMemory(_ item: MemoryItem, accept: @MainActor @escaping () -> Void) {
        let preview = item.text.count > 160 ? String(item.text.prefix(160)) + "…" : item.text
        SettingsAlert.confirm(
            L10n.tr("memoryPage.forget.this.memory"),
            preview,
            ok: L10n.tr("memoryPage.forget"),
            destructive: true
        ) {
            MainActor.assumeIsolated { accept() }
        }
    }

    static func defaultConfirmForgetEverything(accept: @MainActor @escaping () -> Void) {
        SettingsAlert.confirm(
            L10n.tr("memoryPage.forget.everything.the.agent.knows.about.you"),
            L10n.tr("memoryPage.saved.memories.everything.deep.memory.learned.and.the"),
            ok: L10n.tr("memoryPage.forget.everything.565"),
            destructive: true
        ) {
            MainActor.assumeIsolated { accept() }
        }
    }

    private func isAllEmpty() -> Bool {
        controller.memories.isEmpty && controller.learnedFacts.isEmpty && controller.usageEvents == 0
    }

    private func canAskMemory() -> Bool {
        !controller.askingMemory && !controller.clearingMemory && controller.deepStatus?.running == true
    }

    private static func deepBackgroundInstall(_ controller: HarnessController) -> BackgroundInstall? {
        guard !controller.deepMemoryInstalled else { return nil }
        return controller.backgroundInstalls.first { $0.id == HarnessPlugins.memoryId }
    }

    private static func deepMode(_ controller: HarnessController) -> String {
        if controller.installingPlugin == HarnessPlugins.memoryId || controller.waitingToInstall == HarnessPlugins.memoryId || deepBackgroundInstall(controller)?.isActive == true {
            return "spinner"
        }
        if deepBackgroundInstall(controller)?.failure != nil {
            return "retry"
        }
        if !controller.deepMemoryInstalled {
            return "install"
        }
        return "toggle"
    }

    private static func kindTitle(_ kind: MemoryItem.Kind) -> String {
        switch kind {
        case .profile: return L10n.tr("memory.kind.profile")
        case .preference: return L10n.tr("memory.kind.preference")
        case .person: return L10n.tr("memory.kind.person")
        case .project: return L10n.tr("memory.kind.project")
        case .routine: return L10n.tr("memory.kind.routine")
        case .fact: return L10n.tr("memory.kind.fact")
        }
    }

    private static func deepSubtitle(_ controller: HarnessController) -> String {
        if controller.installingPlugin == HarnessPlugins.memoryId {
            return L10n.tr("memoryPage.installing", L10n.argument(controller.detail))
        }
        if controller.waitingToInstall == HarnessPlugins.memoryId {
            return L10n.tr("memoryPage.installs.as.soon.as.the.agent.finishes.what")
        }
        if let install = deepBackgroundInstall(controller) {
            if let failure = install.failure {
                let reason = CoreL10n.diagnostic(failure)
                return reason.prefix(1).uppercased() + reason.dropFirst()
            }
            return L10n.tr("memoryPage.installing", L10n.argument(install.detail))
        }
        guard controller.deepMemoryInstalled else {
            return L10n.tr("memoryPage.not.installed.a.memory.engine.hindsight.in.the")
        }
        if controller.deepPaused {
            return L10n.tr("memoryPage.off.new.conversations.aren.t.sent.to.it")
        }
        guard controller.isRunning else {
            return L10n.tr("memoryPage.starts.with.the.agent")
        }
        guard let status = controller.deepStatus else {
            return L10n.tr("dictationOnboardingView.checking")
        }
        guard status.running else {
            return L10n.tr("memoryPage.starting.or.not.responding.it.restarts.on.its")
                + (status.lastError.map { L10n.tr("memoryPage.last.error", L10n.argument($0)) } ?? "")
        }
        var parts = [
            L10n.tr("memory.facts.count", status.facts),
            L10n.tr("memory.patterns.count", status.observations)
        ]
        if status.pendingTurns + status.pendingOperations > 0 {
            parts.append(L10n.tr("memoryPage.waiting", L10n.argument(status.pendingTurns + status.pendingOperations)))
        }
        if let date = status.lastSync {
            parts.append(L10n.tr("memory.updated", L10n.argument(date.formatted(.relative(presentation: .named)))))
        }
        return L10n.tr("memoryPage.learning.from.your.conversations")
            + parts.joined(separator: " · ")
            + (status.lastError.map { L10n.tr("memoryPage.last.error.600", L10n.argument($0)) } ?? "")
    }

    private static func usageSubtitle(_ controller: HarnessController) -> String {
        let base = L10n.tr("memoryPage.which.chats.and.features.you.open.and.when")
        return controller.learnUsage
            ? base + L10n.tr("memoryPage.events.in.the.last.30.days", controller.usageEvents)
            : base
    }

    private static func reviewSubtitle(_ controller: HarnessController) -> String {
        let base = L10n.tr("memoryPage.once.a.day.the.agent.rereads.recent.conversations")
        return controller.lastMemoryReview.map {
            base + L10n.tr("memoryPage.last", L10n.argument($0.formatted(.relative(presentation: .named))))
        } ?? base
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
}
