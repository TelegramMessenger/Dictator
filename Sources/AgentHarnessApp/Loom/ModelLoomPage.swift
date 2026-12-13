import AppKit
import HarnessCore
import LoomCore

@MainActor
final class ModelLoomPage: DictatorLoomPage {
    let screenID = "model"

    static let apiChoices: [CustomLLMEndpoint.API] = [.auto, .chat, .responses]

    private let controller: HarnessController
    private let invalidate: () -> Void
    private let state: ModelPageState
    private var pendingFormSync = false
    private var pendingClearFormKey = false

    var openURL: (URL) -> Void
    var confirmRemoveAccount: (LLMProvider, @escaping () -> Void) -> Void
    var showModelPicker: (String, [PickerLoomPanel.Option], String, PickerLoomPanel.Copy, @escaping (String) -> Void) -> Void
    var presentDailyLimitMenu: ([Int], Int, @escaping (Int) -> Void) -> Void

    var useAccount: (LLMProvider, @escaping (String?) -> Void) -> Void
    var removeAccount: (String) -> Void
    var refreshAccounts: () -> Void
    var saveCredentials: (LLMProvider, String, String, @escaping (String?) -> Void) -> Void
    var saveCustom: (String, String, String, String, String, String, CustomLLMEndpoint.API, Bool, @escaping (String?) -> Void) -> Void
    var loadModels: () -> Void
    var useModelAddress: (String) -> Void
    var chooseModel: (String) -> Void
    var setAutoSpeed: (Bool) -> Void
    var setFastModel: (String) -> Void
    var setPriority: (Bool) -> Void
    var setInternet: (Bool) -> Void
    var setAutoApprove: (Bool) -> Void
    var setReviewReports: (Bool) -> Void
    var setDailyLimit: (Int) -> Void

    init(
        controller: HarnessController,
        state: ModelPageState = ModelPageState(),
        invalidate: @escaping () -> Void
    ) {
        self.controller = controller
        self.state = state
        self.invalidate = invalidate

        self.openURL = { NSWorkspace.shared.open($0) }
        self.confirmRemoveAccount = { provider, accept in
            SettingsAlert.confirm(
                L10n.tr("modelPage.remove.652", L10n.argument(provider.title)),
                L10n.tr("modelPage.the.agent.can.t.use.this.account.until"),
                ok: L10n.tr("modelPage.remove"),
                destructive: true
            ) {
                accept()
            }
        }
        self.showModelPicker = { title, options, selected, copy, choose in
            _ = PickerLoomPanel.present(
                title: title,
                options: options,
                selectedID: selected,
                copy: copy,
                in: SettingsWindow.present(),
                choose: choose
            )
        }
        self.presentDailyLimitMenu = { limits, selected, choose in
            let items = limits.map { limit in
                DictatorLoomMenuItem(Self.dailyLimitTitle(limit), selected: limit == selected) {
                    choose(limit)
                }
            }
            DictatorLoomMenu.present(items: items)
        }

        self.useAccount = { [weak controller] provider, completion in
            controller?.useAccount(provider, completion: completion)
        }
        self.removeAccount = { [weak controller] id in
            controller?.removeAccount(id)
        }
        self.refreshAccounts = { [weak controller] in
            controller?.refreshAccounts()
        }
        self.saveCredentials = { [weak controller] provider, key, baseURL, completion in
            controller?.saveCredentials(provider: provider, key: key, baseURL: baseURL, completion: completion)
        }
        self.saveCustom = { [weak controller] id, name, baseURL, model, context, key, api, sendsEffort, completion in
            controller?.saveCustom(id: id, name: name, baseURL: baseURL, model: model, context: context, key: key, api: api, sendsEffort: sendsEffort, completion: completion)
        }
        self.loadModels = { [weak controller] in
            controller?.loadModels()
        }
        self.useModelAddress = { [weak controller] address in
            controller?.useModelAddress(address)
        }
        self.chooseModel = { [weak controller] model in
            controller?.chooseModel(model)
        }
        self.setAutoSpeed = { [weak controller] enabled in
            controller?.setSpeed(auto: enabled)
        }
        self.setFastModel = { [weak controller] model in
            controller?.setSpeed(fastModel: model)
        }
        self.setPriority = { [weak controller] enabled in
            controller?.setPriority(enabled)
        }
        self.setInternet = { [weak controller] enabled in
            controller?.setInternet(enabled)
        }
        self.setAutoApprove = { [weak controller] enabled in
            controller?.setAutoApprove(enabled)
        }
        self.setReviewReports = { [weak controller] enabled in
            controller?.setReviewReports(enabled)
        }
        self.setDailyLimit = { [weak controller] limit in
            controller?.setDailyLimit(limit)
        }
    }

    func makeState() -> [String: Value] {
        let orderedAccounts = ModelSettingsPage.ordered(controller.accounts)
        let recommends = !controller.accounts.contains { $0.connected || $0.active }

        var accountRecords: [Value] = []
        var hidden: [String] = []

        for account in orderedAccounts {
            let provider = account.provider
            let isExpanded = state.expanded == provider.id
            let isWorking = state.working.contains(provider.id)
            let pinned = account.active || account.connected || isExpanded || isWorking || state.errors[provider.id] != nil
            if !recommends, !state.showsAll, !pinned {
                hidden.append(provider.title)
                continue
            }

            let recommended = recommends && provider.signIn
            let title = recommended
                ? L10n.tr("modelPage.recommended", L10n.argument(provider.title))
                : provider.title
            let subtitle = recommended
                ? L10n.tr("modelPage.the.easiest.start.use.your.chatgpt.plus.or")
                : Self.accountSubtitle(account)
            let (accessoryKind, actionTitle) = Self.accessory(account, open: isExpanded, working: isWorking)

            let form = isExpanded ? Self.accountForm(account) : nil

            let initialName = account.connected && provider.isCustom
                ? provider.title
                : (provider.id == LLMProviders.omniRouteId ? LLMProviders.omniRouteName : "")
            let initialModel = provider.isCustom ? (account.model ?? provider.defaultModel) : ""
            let initialContext = account.endpoint?.contextLength.map(String.init) ?? ""

            accountRecords.append(.record([
                "id": .string(provider.id),
                "icon": .string(Self.iconToken(for: provider)),
                "title": .string(title),
                "subtitle": .string(subtitle),
                "accessoryKind": .string(accessoryKind),
                "actionTitle": .string(actionTitle),
                "isCustom": .bool(provider.isCustom),
                "isLocal": .bool(provider.isLocal),
                "connected": .bool(account.connected),
                "expanded": .bool(isExpanded),
                "working": .bool(isWorking),
                "hasKeyPage": .bool(form?.hasKeyPage ?? false),
                "keyPageTitle": .string(form?.keyPageTitle ?? ""),
                "keyPlaceholder": .string(form?.keyPlaceholder ?? ""),
                "contextModeTitles": .list(form?.contextModeTitles ?? []),
                "initialName": .string(initialName),
                "initialAddress": .string(provider.baseURL),
                "initialModel": .string(initialModel),
                "initialContext": .string(initialContext)
            ]))
        }

        let showsMoreAccounts = !recommends && (state.showsAll || !hidden.isEmpty)
        let errorRecords: [Value] = state.errors
            .sorted { $0.key < $1.key }
            .map { id, message in
                .record([
                    "id": .string(id),
                    "message": .string(message)
                ])
            }

        let apiTitles: [Value] = [
            .string(L10n.tr("modelPage.api.auto")),
            .string(L10n.tr("modelPage.api.chat")),
            .string(L10n.tr("modelPage.api.responses"))
        ]
        let apiIndex = Self.apiChoices.firstIndex(of: state.api) ?? 0

        let hasModels = !controller.models.isEmpty
        let modelSubtitle = controller.modelAddressSuggestion?.message
            ?? controller.modelsError
            ?? L10n.tr("modelPage.loading")
        let selectedModelTitle = controller.model.isEmpty
            ? L10n.tr("modelPage.choose.a.model")
            : controller.model
        let fastModelTitle = controller.fastModel.isEmpty
            ? L10n.tr("modelPage.same.as.main.model")
            : controller.fastModel

        let dailyLimitOver = controller.dailyLimit != UsageCounter.unlimited
            && controller.requestsToday >= controller.dailyLimit
        let dailyLimitSubtitle = L10n.tr(
            "modelPage.used.today.resets.at.midnight",
            L10n.argument(controller.requestsToday)
        )
        let dailyLimitTitle = Self.dailyLimitTitle(controller.dailyLimit)

        var values: [String: Value] = [
            "accounts": .list(accountRecords),
            "showsMoreAccounts": .bool(showsMoreAccounts),
            "showsAllAccounts": .bool(state.showsAll),
            "hiddenAccountsSubtitle": .string(hidden.joined(separator: ", ")),
            "accountErrors": .list(errorRecords),
            "formApiIndex": .int(apiIndex),
            "formApiTitles": .list(apiTitles),
            "formSendsEffort": .bool(state.sendsEffort),
            "formAutomaticContext": .bool(state.automaticContext),
            "hasModelKey": .bool(controller.hasModelKey),
            "hasModels": .bool(hasModels),
            "modelSubtitle": .string(modelSubtitle),
            "hasModelAddressSuggestion": .bool(controller.modelAddressSuggestion != nil),
            "selectedModelTitle": .string(selectedModelTitle),
            "autoSpeed": .bool(controller.autoSpeed),
            "isChatGPTProvider": .bool(controller.provider == "chatgpt"),
            "priority": .bool(controller.priority),
            "fastModelTitle": .string(fastModelTitle),
            "internet": .bool(controller.internet),
            "autoApprove": .bool(controller.autoApprove),
            "reviewReports": .bool(controller.reviewReports),
            "dailyLimitOver": .bool(dailyLimitOver),
            "dailyLimitSubtitle": .string(dailyLimitSubtitle),
            "dailyLimitTitle": .string(dailyLimitTitle)
        ]

        if pendingFormSync {
            values["formName"] = .string(state.name)
            values["formAddress"] = .string(state.address)
            values["formModel"] = .string(state.model)
            values["formContext"] = .string(state.context)
            values["formKey"] = .string(state.key)
            pendingFormSync = false
            pendingClearFormKey = false
        } else if pendingClearFormKey {
            values["formKey"] = .string("")
            pendingClearFormKey = false
        }

        return values
    }

    func handle(event: String, args: [Value]) {
        switch event {
        case "toggleAccount":
            guard let id = args.first?.asString,
                  let account = controller.accounts.first(where: { $0.provider.id == id }) else {
                return
            }
            toggle(account)

        case "toggleShowAllAccounts":
            state.showsAll.toggle()
            invalidate()

        case "useAccount":
            guard let id = args.first?.asString,
                  let account = controller.accounts.first(where: { $0.provider.id == id }),
                  !state.working.contains(id) else {
                return
            }
            let provider = account.provider
            run(id) { [weak self] done in
                self?.useAccount(provider, done)
            }

        case "removeAccount":
            guard let id = args.first?.asString,
                  let account = controller.accounts.first(where: { $0.provider.id == id }) else {
                return
            }
            let provider = account.provider
            confirmRemoveAccount(provider) { [weak self] in
                self?.removeAccount(provider.id)
                self?.invalidate()
            }

        case "openKeyPage":
            guard let id = args.first?.asString,
                  let account = controller.accounts.first(where: { $0.provider.id == id }),
                  let url = URL(string: account.provider.keyPage) else {
                return
            }
            openURL(url)

        case "setFormApi":
            guard let index = Self.intArg(args.first),
                  Self.apiChoices.indices.contains(index) else {
                return
            }
            state.api = Self.apiChoices[index]
            invalidate()

        case "setFormSendsEffort":
            guard case let .bool(enabled)? = args.first else { return }
            state.sendsEffort = enabled
            invalidate()

        case "setFormAutomaticContext":
            guard case let .bool(automatic)? = args.first else { return }
            state.automaticContext = automatic
            invalidate()

        case "saveCustomAccount":
            guard let id = args.first?.asString,
                  let account = controller.accounts.first(where: { $0.provider.id == id }),
                  account.provider.isCustom else {
                return
            }
            let name = args.count > 1 ? (args[1].asString ?? state.name) : state.name
            let address = args.count > 2 ? (args[2].asString ?? state.address) : state.address
            let model = args.count > 3 ? (args[3].asString ?? state.model) : state.model
            let context = args.count > 4 ? (args[4].asString ?? state.context) : state.context
            let key = args.count > 5 ? (args[5].asString ?? state.key) : state.key

            guard !state.working.contains(id),
                  !address.trimmingCharacters(in: .whitespaces).isEmpty else {
                return
            }

            state.name = name
            state.address = address
            state.model = model
            state.context = context
            state.key = key

            run(id) { [weak self] done in
                guard let self else { return }
                let effectiveContext = self.state.automaticContext ? "" : context
                if !self.state.automaticContext && effectiveContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    done(CoreL10n.tr("modelConnection.invalidContext"))
                    return
                }
                self.saveCustom(id, name, address, model, effectiveContext, key, self.state.api, self.state.sendsEffort) { [weak self] message in
                    if message == nil, let self {
                        self.state.key = ""
                        self.state.expanded = nil
                        self.pendingClearFormKey = true
                        let displayName = name.isEmpty
                            ? (URL(string: address)?.host ?? L10n.tr("model.endpoint.fallback"))
                            : name
                        self.controller.message = L10n.tr("modelPage.now.using", L10n.argument(displayName))
                        self.loadModels()
                    }
                    done(message)
                }
            }

        case "saveLocalAccount":
            guard let id = args.first?.asString,
                  let account = controller.accounts.first(where: { $0.provider.id == id }),
                  account.provider.isLocal else {
                return
            }
            let rawAddress = args.count > 1 ? (args[1].asString ?? state.address) : state.address
            let address = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !state.working.contains(id), !address.isEmpty else { return }
            state.address = address
            let provider = account.provider
            run(id) { [weak self] done in
                guard let self else { return }
                self.saveCredentials(provider, "", address) { [weak self] message in
                    if message == nil, let self {
                        self.state.key = ""
                        self.state.expanded = nil
                        self.pendingClearFormKey = true
                        self.controller.message = L10n.tr("harnessController.now.using", L10n.argument(provider.title))
                        self.loadModels()
                    }
                    done(message)
                }
            }

        case "saveKeyAccount":
            guard let id = args.first?.asString,
                  let account = controller.accounts.first(where: { $0.provider.id == id }),
                  !account.provider.isLocal,
                  !account.provider.isCustom else {
                return
            }
            let key = args.count > 1 ? (args[1].asString ?? state.key) : state.key
            guard !state.working.contains(id), !key.isEmpty else { return }
            state.key = key
            let provider = account.provider
            run(id) { [weak self] done in
                guard let self else { return }
                self.saveCredentials(provider, key, "") { [weak self] message in
                    if message == nil, let self {
                        self.state.key = ""
                        self.state.expanded = nil
                        self.pendingClearFormKey = true
                        self.controller.message = L10n.tr("harnessController.now.using", L10n.argument(provider.title))
                        self.loadModels()
                    }
                    done(message)
                }
            }

        case "reloadModels":
            loadModels()
            invalidate()

        case "useModelAddress":
            guard let suggestion = controller.modelAddressSuggestion else { return }
            useModelAddress(suggestion.address)
            invalidate()

        case "pickModel":
            presentPicker(
                title: L10n.tr("homePage.model"),
                selected: controller.model,
                fallbackTitle: nil
            ) { [weak self] model in
                self?.chooseModel(model)
                self?.invalidate()
            }

        case "pickFastModel":
            presentPicker(
                title: L10n.tr("modelPage.fast.model"),
                selected: controller.fastModel,
                fallbackTitle: L10n.tr("modelPage.same.as.main.model")
            ) { [weak self] model in
                self?.setFastModel(model)
                self?.invalidate()
            }

        case "setAutoSpeed":
            guard case let .bool(enabled)? = args.first else { return }
            setAutoSpeed(enabled)
            invalidate()

        case "setPriority":
            guard case let .bool(enabled)? = args.first else { return }
            setPriority(enabled)
            invalidate()

        case "setInternet":
            guard case let .bool(enabled)? = args.first else { return }
            setInternet(enabled)
            invalidate()

        case "setAutoApprove":
            guard case let .bool(enabled)? = args.first else { return }
            setAutoApprove(enabled)
            invalidate()

        case "setReviewReports":
            guard case let .bool(enabled)? = args.first else { return }
            setReviewReports(enabled)
            invalidate()

        case "openDailyLimitMenu":
            let limits = Self.dailyLimits(current: controller.dailyLimit)
            presentDailyLimitMenu(limits, controller.dailyLimit) { [weak self] limit in
                self?.setDailyLimit(limit)
                self?.invalidate()
            }

        case "setDailyLimit":
            guard let limit = Self.intArg(args.first) else { return }
            let limits = Self.dailyLimits(current: controller.dailyLimit)
            guard limits.contains(limit) else { return }
            setDailyLimit(limit)
            invalidate()

        default:
            break
        }
    }

    func reveal(_ focus: String) {
        let target = focus.hasPrefix("model.") ? String(focus.dropFirst("model.".count)) : focus
        if controller.accounts.contains(where: { $0.provider.id == target }) {
            state.showsAll = true
        }
    }

    private func toggle(_ account: Harness.ModelAccount) {
        let provider = account.provider
        let opening = state.expanded != provider.id
        state.expanded = opening ? provider.id : nil
        state.address = provider.baseURL
        state.api = provider.api
        state.sendsEffort = provider.sendsEffort
        state.automaticContext = account.endpoint?.automaticContext ?? true
        state.context = account.endpoint?.contextLength.map(String.init) ?? ""
        state.name = account.connected && provider.isCustom
            ? provider.title
            : (provider.id == LLMProviders.omniRouteId ? LLMProviders.omniRouteName : "")
        state.model = provider.isCustom ? (account.model ?? provider.defaultModel) : ""
        state.key = ""
        state.errors[provider.id] = nil
        pendingFormSync = opening
        pendingClearFormKey = !opening
        invalidate()
    }

    private func run(_ id: String, _ action: (@escaping (String?) -> Void) -> Void) {
        state.working.insert(id)
        state.errors[id] = nil
        invalidate()
        action { [weak self] message in
            guard let self else { return }
            self.state.working.remove(id)
            self.state.errors[id] = message
            self.refreshAccounts()
            self.invalidate()
        }
    }

    private func presentPicker(
        title: String,
        selected: String,
        fallbackTitle: String?,
        choose: @escaping (String) -> Void
    ) {
        let provider = controller.provider
        let models = controller.models
        let options = ([selected] + models)
            .filter { !$0.isEmpty }
            .map { PickerLoomPanel.Option(id: $0, title: $0) }
        let fallback = fallbackTitle.map { [PickerLoomPanel.Option(id: "", title: $0)] } ?? []
        let copy = PickerLoomPanel.Copy(
            searchPlaceholder: L10n.tr("modelPage.search.models"),
            emptyTitle: L10n.tr("modelPage.no.models.found"),
            emptySubtitle: L10n.tr("modelPage.try.a.shorter.model.name.or.search.by")
        )
        showModelPicker(title, fallback + options, selected, copy) { [weak self] model in
            guard let self, self.controller.provider == provider else { return }
            choose(model)
        }
    }

    static func dailyLimits(current: Int) -> [Int] {
        Array(Set([UsageCounter.unlimited, 200, 500, 1000, 2000, 5000, current])).sorted()
    }

    private static func dailyLimitTitle(_ value: Int) -> String {
        value == UsageCounter.unlimited ? L10n.tr("modelPage.unlimited") : value.formatted()
    }

    private static func accountForm(_ account: Harness.ModelAccount) -> (hasKeyPage: Bool, keyPageTitle: String, keyPlaceholder: String, contextModeTitles: [Value]) {
        let provider = account.provider
        let hasKeyPage = !provider.keyPage.isEmpty && URL(string: provider.keyPage) != nil
        let keyPageTitle: String
        if provider.isLocal {
            keyPageTitle = L10n.tr("modelPage.get", L10n.argument(provider.title.replacingOccurrences(of: " (local)", with: "")))
        } else if provider.isCustom {
            keyPageTitle = L10n.tr("modelPage.get", L10n.argument(LLMProviders.omniRouteName))
        } else {
            keyPageTitle = L10n.tr("modelPage.get.a.key")
        }

        let keyPlaceholder: String
        if provider.isCustom {
            keyPlaceholder = account.connected
                ? L10n.tr("modelPage.api.key.empty.keeps.the.saved.one")
                : L10n.tr("modelPage.apiKey.optional")
        } else {
            keyPlaceholder = L10n.tr("modelPage.paste.your.api.key", L10n.argument(provider.title))
        }

        let detectedContext = account.endpoint.flatMap { $0.automaticContext ? $0.contextLength : nil }
        let autoContextTitle = detectedContext.map { L10n.tr("modelPage.context.detected", L10n.argument($0)) }
            ?? L10n.tr("modelPage.api.auto")
        let contextModeTitles: [Value] = [
            .string(autoContextTitle),
            .string(L10n.tr("modelPage.context.manual"))
        ]
        return (hasKeyPage, keyPageTitle, keyPlaceholder, contextModeTitles)
    }

    private static func accessory(_ account: Harness.ModelAccount, open: Bool, working: Bool) -> (kind: String, actionTitle: String) {
        let provider = account.provider
        if working {
            return ("working", "")
        }
        if account.active, account.connected || provider.isCustom || provider.isLocal {
            if provider.isCustom {
                return ("toggle", open ? L10n.tr("hUDLabView.cancel") : L10n.tr("modelPage.edit"))
            }
            return ("mark", "")
        }
        if account.connected && !provider.isLocal {
            return ("connected", open ? L10n.tr("hUDLabView.cancel") : L10n.tr("modelPage.edit"))
        }
        if provider.signIn {
            return ("signIn", L10n.tr("homePage.sign.in"))
        }
        let title = open
            ? L10n.tr("hUDLabView.cancel")
            : (provider.isLocal
                ? (account.connected ? L10n.tr("modelPage.use") : L10n.tr("dictationPage.set.up"))
                : provider.isCustom
                    ? L10n.tr("memoryPage.add")
                    : L10n.tr("modelPage.add.key"))
        return ("toggle", title)
    }

    private static func accountSubtitle(_ account: Harness.ModelAccount) -> String {
        let provider = account.provider
        if account.active, !account.connected {
            if provider.signIn {
                return account.detail.map {
                    L10n.tr("modelPage.signed.out.sign.in.again.to.bring.the", L10n.argument($0))
                } ?? L10n.tr("modelPage.chosen.but.not.signed.in.yet.sign.in")
            }
            return L10n.tr("modelPage.chosen.but.its.api.key.is.missing.add")
        }
        if account.active {
            return [L10n.tr("modelPage.in.use"), account.model, account.detail]
                .compactMap { $0 }
                .joined(separator: " · ")
        }
        if account.connected {
            return [L10n.tr("homePage.connected"), account.detail ?? account.model]
                .compactMap { $0 }
                .joined(separator: " · ")
        }
        if provider.signIn {
            return L10n.tr("modelPage.use.your.plus.or.pro.plan.no.api")
        }
        if provider.isLocal {
            return L10n.tr("modelPage.a.model.running.on.this.mac.nothing.leaves")
        }
        if provider.id == LLMProviders.omniRouteId {
            return L10n.tr("modelPage.one.gateway.to.many.ai.providers.running.on")
        }
        if provider.isCustom {
            return L10n.tr("modelPage.any.openai.compatible.api.vllm.litellm.groq.together")
        }
        return L10n.tr("modelPage.pay.as.you.go.with.an.api.key")
    }

    private static func iconToken(for provider: LLMProvider) -> String {
        switch provider.id {
        case "chatgpt": return "icon:bubble.left.and.text.bubble.right.fill:mint"
        case "openrouter": return "icon:arrow.triangle.branch:violet"
        case "anthropic": return "icon:sparkle:dictation"
        case "openai": return "icon:circle.hexagongrid.fill:gray"
        case "xai": return "icon:xmark:gray"
        case "ollama-cloud": return "icon:cloud.fill:telegram"
        case "aimlapi": return "icon:square.stack.3d.up.fill:violet"
        case "ollama": return "icon:desktopcomputer:telegram"
        case "lmstudio": return "icon:laptopcomputer:violet"
        case LLMProviders.omniRouteId: return "icon:point.3.connected.trianglepath.dotted:dictation"
        case _ where provider.isCustom: return "icon:server.rack:computer"
        default: return "icon:sparkles:accent"
        }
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
