import AppKit
import Foundation
import HarnessCore
import LoomCore

@MainActor
final class PluginsLoomPage: DictatorLoomPage {
    let screenID = "plugins"

    private static let shownApps = 6
    private static let dailyCalls = [3, 5, 10, 20, 50, 100]
    private static let claudeModels: [(String, String)] = [
        ("", L10n.tr("pluginsPage.default")),
        ("opus", "Opus"),
        ("sonnet", "Sonnet"),
        ("fable", "Fable")
    ]
    private static var filterTitles: [String] {
        [
            L10n.tr("pluginsPage.all.services"),
            L10n.tr("dictationOnboardingView.installed"),
            L10n.tr("pluginsPage.not.installed")
        ]
    }
    private static var ruleTitles: [String] {
        [
            L10n.tr("dictationOnboardingView.allow"),
            L10n.tr("memoryPage.ask"),
            L10n.tr("pluginsPage.never")
        ]
    }

    private let controller: HarnessController
    let state: PluginsPageState
    private let openSection: @MainActor (Section) -> Void
    private let invalidate: () -> Void

    private var activeSecretKey = ""
    private var pendingSecretDraft: String?
    private var lastSyncedPhoneFrom: String?

    var defaults: UserDefaults = .standard
    var presentMenu: @MainActor ([DictatorLoomMenuItem]) -> Void
    var confirmAction: @MainActor (String, String?, String, Bool, @escaping @MainActor () -> Void) -> Void
    var openURL: @MainActor (URL) -> Void
    var copyToPasteboard: @MainActor (String) -> Void
    var promptAccessibility: @MainActor () -> Void
    var refreshTab: @MainActor (PluginsPageState.Tab) -> Void
    var armDust: @MainActor () -> Void

    var provisionVM: @MainActor (Bool) -> Void
    var connectAppAction: @MainActor (MacMCPServer) -> Bool
    var removeMCPAction: @MainActor (String) -> Void
    var installAddOnAction: @MainActor (HarnessPlugin) -> Void
    var cancelInstallAction: @MainActor () -> Void
    var retryInstallAction: @MainActor (HarnessPlugin) -> Void
    var readInstallProgress: @MainActor (String) -> PluginInstallProgress?
    var installAddonItemAction: @MainActor (AddonItem) -> Void
    var installIntegrationAction: @MainActor (HarnessIntegration) -> Void
    var removeIntegrationAction: @MainActor (String) -> Void
    var browserSignInAction: @MainActor (HarnessIntegration) -> Void
    var disconnectBrowserSignInAction: @MainActor (HarnessIntegration) -> Void
    var signOutGmailAction: @MainActor () -> Void
    var disconnectPhoneAction: @MainActor () -> Void
    var removeSecretAction: @MainActor (String) -> Void

    init(
        controller: HarnessController,
        state: PluginsPageState = PluginsPageState(),
        openSection: @escaping @MainActor (Section) -> Void = { _ in },
        invalidate: @escaping () -> Void
    ) {
        self.controller = controller
        self.state = state
        self.openSection = openSection
        self.invalidate = invalidate

        self.presentMenu = { DictatorLoomMenu.present(items: $0) }
        self.confirmAction = { title, message, ok, destructive, accept in
            SettingsAlert.confirm(title, message, ok: ok, destructive: destructive) {
                MainActor.assumeIsolated {
                    accept()
                }
            }
        }
        self.openURL = { NSWorkspace.shared.open($0) }
        self.copyToPasteboard = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        self.promptAccessibility = { MacAccess.prompt() }
        self.refreshTab = { [weak controller] tab in
            guard let controller else { return }
            PluginsSettingsPage.refresh(controller, tab)
        }
        self.armDust = { SettingsDust.arm() }

        self.provisionVM = { [weak controller] thenStart in
            controller?.provision(thenStart: thenStart)
        }
        self.connectAppAction = { [weak controller] server in
            controller?.connectApp(server) ?? false
        }
        self.removeMCPAction = { [weak controller] id in
            controller?.removeMCP(id)
        }
        self.installAddOnAction = { [weak controller] plugin in
            controller?.install(plugin)
        }
        self.cancelInstallAction = { [weak controller] in
            controller?.cancelInstall()
        }
        self.retryInstallAction = { [weak controller] plugin in
            controller?.retryInstall(plugin)
        }
        self.readInstallProgress = { [weak controller] id in
            controller?.installProgress(for: id)
        }
        self.installAddonItemAction = { [weak controller] item in
            controller?.installAddon(item)
        }
        self.installIntegrationAction = { [weak controller] plugin in
            controller?.installIntegration(plugin)
        }
        self.removeIntegrationAction = { [weak controller] id in
            controller?.removeIntegration(id)
        }
        self.browserSignInAction = { [weak controller] plugin in
            controller?.browserSignIn(plugin)
        }
        self.disconnectBrowserSignInAction = { [weak controller] plugin in
            controller?.disconnectBrowserSignIn(plugin)
        }
        self.signOutGmailAction = { [weak controller] in
            controller?.signOutGmail()
        }
        self.disconnectPhoneAction = { [weak controller] in
            controller?.disconnectPhone()
        }
        self.removeSecretAction = { [weak controller] name in
            guard let controller else { return }
            controller.removeSecret(name)
            controller.message = L10n.tr("permissionPages.removed", L10n.argument(name))
        }
    }

    func makeState() -> [String: Value] {
        state.ticks = false

        let query = state.query.trimmingCharacters(in: .whitespaces)
        let filters = Self.filterTitles
        let filterIndex = filters.indices.contains(state.filter) ? state.filter : 0
        let showsRebuildVM = controller.isProvisioned && (controller.paths.map { $0.imageVersion < GuestScripts.imageVersion } ?? false)
        let canRebuildVM = !controller.isBusy && !controller.isRunning

        var result: [String: Value] = [
            "tabTitles": .list(tabTitles().map(Value.string)),
            "tabIndex": .int(state.tab.rawValue),
            "query": .string(state.query),
            "servicesFilterTitle": .string(filters[filterIndex]),
            "showsRebuildVM": .bool(showsRebuildVM),
            "canRebuildVM": .bool(canRebuildVM),
            "ruleTitles": .list(Self.ruleTitles.map(Value.string)),
            "showsLog": .bool(state.showsLog),
            "emptyText": .string(""),
            "forYouChips": .list([]),
            "forYouProfiles": .list([]),
            "addingCustom": .bool(state.adding),
            "customAddress": .string(state.address),
            "customHintIcon": .string("icon:info:accent"),
            "customHintText": .string(""),
            "customName": .string(state.name),
            "customNamePlaceholder": .string(L10n.tr("pluginsPage.name.e.g.my.crm")),
            "customIsLocal": .bool(false),
            "customSecrets": .string(state.secrets),
            "canConnectCustom": .bool(false),
            "appsMacApps": .list([]),
            "showsClaudeCode": .bool(false),
            "claudeSubtitle": .string(""),
            "claudeMode": .string("spinner"),
            "claudeReady": .bool(false),
            "claudeEnabled": .bool(false),
            "claudeAskEachTask": .bool(true),
            "claudeAllowShell": .bool(false),
            "claudeModelTitle": .string(Self.claudeModels[0].1),
            "claudeFolders": .list([]),
            "claudeJobs": .list([]),
            "connectedApps": .list([]),
            "onlinePresets": .list([]),
            "localPresets": .list([]),
            "showAllAppsTitle": .string(""),
            "serviceCategories": .list([]),
            "activeSecretKey": .string(activeSecretKey),
            "phoneKeyPlaceholder": .string(phoneKeyPlaceholder()),
            "phoneTestNumber": .string(state.testNumber),
            "addOns": .list([])
        ]

        switch state.tab {
        case .forYou:
            let data = makeForYouState(query: query)
            result["forYouChips"] = .list(data.chips)
            result["forYouProfiles"] = .list(data.profiles)

        case .apps:
            populateAppsState(&result, query: query)

        case .services:
            populateServicesState(&result, query: query)

        case .addOns:
            populateAddOnsState(&result, query: query)
        }

        if let pendingSecretDraft {
            result["secretDraft"] = .string(pendingSecretDraft)
            self.pendingSecretDraft = nil
        }

        let currentPhoneFrom = controller.phoneFrom ?? ""
        if lastSyncedPhoneFrom != currentPhoneFrom {
            lastSyncedPhoneFrom = currentPhoneFrom
            result["phoneFromDraft"] = .string(currentPhoneFrom)
        }

        return result
    }

    func handle(event: String, args: [Value]) {
        switch event {
        case "selectTab":
            guard let index = args.first?.asInt,
                  let tab = PluginsPageState.Tab(rawValue: index) else { return }
            state.tab = tab
            refreshTab(tab)
            invalidate()

        case "setQuery":
            state.query = args.first?.asString ?? ""
            invalidate()

        case "openServicesFilterMenu":
            let items = Self.filterTitles.enumerated().map { index, title in
                DictatorLoomMenuItem(title, selected: index == state.filter) { [weak self] in
                    guard let self else { return }
                    self.state.filter = index
                    self.invalidate()
                }
            }
            presentMenu(items)

        case "rebuildVM":
            provisionVM(controller.paired)

        case "toggleProfile":
            guard let profileID = args.first?.asString else { return }
            var selected = AddonPreferences.decode(defaults.string(forKey: AddonPreferences.profilesKey) ?? "")
            if let index = selected.firstIndex(of: profileID) {
                selected.remove(at: index)
            } else {
                selected.append(profileID)
            }
            defaults.set(selected.joined(separator: ","), forKey: AddonPreferences.profilesKey)
            invalidate()

        case "openAddonSetup":
            state.tab = .services
            refreshTab(.services)
            invalidate()

        case "installAddon":
            guard let itemID = args.first?.asString,
                  let item = controller.addonItem(itemID) else { return }
            installAddonItemAction(item)

        case "macAppAction":
            guard let pluginID = args.first?.asString,
                  let action = args.dropFirst().first?.asString else { return }
            handleMacAppAction(pluginID: pluginID, action: action)

        case "toggleAddingCustom":
            state.adding.toggle()
            invalidate()

        case "setCustomAddress":
            state.address = args.first?.asString ?? ""
            invalidate()

        case "setCustomName":
            state.name = args.first?.asString ?? ""
            invalidate()

        case "setCustomSecrets":
            state.secrets = args.first?.asString ?? ""
            invalidate()

        case "connectCustom":
            connectCustom()
            invalidate()

        case "signInClaudeCode":
            controller.signInClaudeCode()

        case "setClaudeEnabled":
            guard let value = args.first?.asBool else { return }
            controller.updateClaudeCode { $0.enabled = value }

        case "setClaudeAskEachTask":
            guard let value = args.first?.asBool else { return }
            controller.updateClaudeCode { $0.askEachTask = value }

        case "setClaudeAllowShell":
            guard let value = args.first?.asBool else { return }
            controller.updateClaudeCode { $0.allowShell = value }

        case "openClaudeModelMenu":
            let current = controller.claudeCodeSettings.model
            let items = Self.claudeModels.map { pair in
                DictatorLoomMenuItem(pair.1, selected: pair.0 == current) { [weak self] in
                    self?.controller.updateClaudeCode { $0.model = pair.0 }
                }
            }
            presentMenu(items)

        case "addClaudeFolder":
            controller.addClaudeCodeFolder()

        case "removeClaudeFolder":
            guard let folder = args.first?.asString else { return }
            armDust()
            controller.updateClaudeCode { $0.folders.removeAll { $0 == folder } }

        case "stopClaudeJob":
            guard let jobID = args.first?.asInt else { return }
            controller.stopClaudeCode(jobID)

        case "toggleAppExpanded":
            guard let serverID = args.first?.asString else { return }
            state.expandedApps.formSymmetricDifference([serverID])
            if state.expandedApps.contains(serverID),
               let server = controller.mcpServers.first(where: { $0.id == serverID }) {
                let tools = controller.mcpTools[serverID]
                let signedIn = controller.mcpSignedIn.contains(serverID)
                let error = server.environmentIssue?.localizedMessage ?? controller.mcpErrors[serverID]
                let needsSignIn = server.isRemote && !server.isInLocalApp && !signedIn && tools == nil && error == nil
                let reconnects = server.isRemote && tools == nil && error != nil && server.enabled
                if server.enabled, !needsSignIn, !reconnects, tools == nil {
                    controller.loadMCPTools(serverID)
                }
            }
            invalidate()

        case "setAppEnabled":
            guard let serverID = args.first?.asString,
                  let value = args.dropFirst().first?.asBool,
                  var updated = controller.mcpServers.first(where: { $0.id == serverID }) else { return }
            updated.enabled = value
            controller.saveMCP(updated, load: value)

        case "connectApp":
            guard let serverID = args.first?.asString else { return }
            if let current = controller.mcpServers.first(where: { $0.id == serverID })
                ?? controller.mcpPresets.first(where: { $0.id == serverID }) {
                _ = connectAppAction(current)
            }

        case "cancelAppSignIn":
            guard let serverID = args.first?.asString else { return }
            controller.cancelSignIn(serverID)

        case "openAccessibilitySettings":
            if !controller.accessibility {
                promptAccessibility()
            }
            openURL(MacAccess.settingsURL)

        case "setAgentCursor":
            guard let serverID = args.first?.asString,
                  let value = args.dropFirst().first?.asBool,
                  let current = controller.mcpServers.first(where: { $0.id == serverID }) else { return }
            controller.setAgentCursor(value, server: current)

        case "openSetAllRulesMenu":
            guard let serverID = args.first?.asString else { return }
            presentMenu([
                DictatorLoomMenuItem(L10n.tr("pluginsPage.allow.everything")) { [weak self] in
                    self?.controller.setAllRules(serverID, rule: "allow")
                },
                DictatorLoomMenuItem(L10n.tr("pluginsPage.allow.reading.ask.before.changes")) { [weak self] in
                    self?.controller.setAllRules(serverID, rule: "readonly")
                },
                DictatorLoomMenuItem(L10n.tr("pluginsPage.ask.every.time")) { [weak self] in
                    self?.controller.setAllRules(serverID, rule: "confirm")
                }
            ])

        case "signOutApp":
            guard let serverID = args.first?.asString else { return }
            controller.signOutApp(serverID)

        case "turnOffApp":
            guard let serverID = args.first?.asString,
                  var updated = controller.mcpServers.first(where: { $0.id == serverID }) else { return }
            updated.enabled = false
            controller.saveMCP(updated)

        case "removeApp":
            guard let serverID = args.first?.asString,
                  let server = controller.mcpServers.first(where: { $0.id == serverID }) else { return }
            confirmAction(
                L10n.tr("pluginsPage.remove", L10n.argument(server.localizedName)),
                L10n.tr("pluginsPage.the.agent.can.no.longer.use.this.app"),
                L10n.tr("modelPage.remove"),
                true
            ) { [weak self] in
                guard let self else { return }
                self.armDust()
                self.removeMCPAction(serverID)
            }

        case "setMCPRule":
            guard let serverID = args.first?.asString,
                  let toolName = args.dropFirst().first?.asString,
                  let ruleIndex = args.dropFirst(2).first?.asInt,
                  MacMCPServers.rules.indices.contains(ruleIndex) else { return }
            controller.setMCPRule(serverID, tool: toolName, rule: MacMCPServers.rules[ruleIndex])

        case "showAllApps":
            state.showAllApps = true
            invalidate()

        case "toggleServiceExpanded":
            guard let pluginID = args.first?.asString else { return }
            state.expandedServices.formSymmetricDifference([pluginID])
            if !state.expandedServices.contains(pluginID), activeSecretKey.hasPrefix("\(pluginID):") {
                activeSecretKey = ""
            }
            invalidate()

        case "installService":
            guard let pluginID = args.first?.asString,
                  let plugin = controller.integrations.first(where: { $0.id == pluginID }) else { return }
            installIntegrationAction(plugin)
            if state.expandedServices.remove(pluginID) != nil {
                invalidate()
            }

        case "browserSignInService":
            guard let pluginID = args.first?.asString,
                  let plugin = controller.integrations.first(where: { $0.id == pluginID }) else { return }
            browserSignInAction(plugin)

        case "cancelBrowserSignIn":
            guard let pluginID = args.first?.asString else { return }
            controller.cancelBrowserSignIn(pluginID)

        case "openBrowserSignInPage":
            guard let pluginID = args.first?.asString else { return }
            controller.openBrowserSignInPage(pluginID)

        case "dismissBrowserSignIn":
            guard let pluginID = args.first?.asString else { return }
            controller.dismissBrowserSignIn(pluginID)

        case "copySignInCode":
            guard let code = args.first?.asString, !code.isEmpty else { return }
            copyToPasteboard(code)
            state.copiedCode = true
            invalidate()

        case "openServiceMoreMenu":
            guard let pluginID = args.first?.asString,
                  let plugin = controller.integrations.first(where: { $0.id == pluginID }) else { return }
            openServiceMoreMenu(plugin)

        case "selectSecretInput":
            guard let key = args.first?.asString else { return }
            activeSecretKey = key
            invalidate()

        case "saveServiceSecret":
            guard let secretName = args.first?.asString, !secretName.isEmpty,
                  let value = args.dropFirst().first?.asString, !value.isEmpty else { return }
            if !controller.saveSecret(name: secretName, value: value) {
                pendingSecretDraft = value
            }
            invalidate()

        case "removeServiceSecret":
            guard let secretName = args.first?.asString, !secretName.isEmpty else { return }
            confirmAction(
                L10n.tr("permissionPages.remove", L10n.argument(secretName)),
                L10n.tr("permissionPages.it.is.deleted.from.your.keychain.and.from"),
                L10n.tr("modelPage.remove"),
                true
            ) { [weak self] in
                guard let self else { return }
                self.armDust()
                self.removeSecretAction(secretName)
            }

        case "useGmailAppPassword":
            guard let value = args.first?.asBool else { return }
            state.gmailAppPassword = value
            invalidate()

        case "signInGmail":
            controller.signInGmail()

        case "cancelGmailSignIn":
            controller.cancelGmailSignIn()

        case "disconnectGmail":
            confirmAction(
                L10n.tr("pluginsPage.disconnect.gmail"),
                L10n.tr("pluginsPage.the.agent.can.no.longer.read.or.send"),
                L10n.tr("homePage.disconnect"),
                true
            ) { [weak self] in
                self?.signOutGmailAction()
            }

        case "connectPhone":
            guard !controller.phoneBusy,
                  let key = args.first?.asString, !key.isEmpty else { return }
            controller.connectPhone(key: key)

        case "openPhoneKeyPage":
            if let page = controller.harness?.phoneCalls.provider.keyPage,
               let url = URL(string: page) {
                openURL(url)
            }

        case "disconnectPhone":
            confirmAction(
                L10n.tr("pluginsPage.disconnect.phone.calls"),
                L10n.tr("pluginsPage.the.agent.can.no.longer.place.calls.until"),
                L10n.tr("homePage.disconnect"),
                true
            ) { [weak self] in
                self?.disconnectPhoneAction()
            }

        case "savePhoneFrom":
            let value = args.first?.asString ?? ""
            controller.setPhoneFrom(value)

        case "openPhoneNumbersPage":
            if let page = controller.harness?.phoneCalls.provider.numbersPage,
               let url = URL(string: page) {
                openURL(url)
            }

        case "setPhoneAskFirst":
            guard let value = args.first?.asBool else { return }
            controller.setPhoneOptions(askFirst: value)

        case "openPhoneProviderMenu":
            guard !controller.phoneBusy, let providers = controller.harness?.phoneCalls.providers else { return }
            let current = controller.phoneProvider
            let items = providers.map { provider in
                DictatorLoomMenuItem(provider.title, selected: provider.id == current) { [weak self] in
                    self?.controller.choosePhoneProvider(provider.id)
                }
            }
            presentMenu(items)

        case "openPhoneDailyLimitMenu":
            let limit = controller.phoneDailyLimit
            let choices = Array(Set(Self.dailyCalls + [limit]).filter { $0 > 0 }).sorted() + [0]
            let items = choices.map { choice in
                let title = choice == 0 ? L10n.tr("pluginsPage.no.limit") : L10n.argument(choice)
                return DictatorLoomMenuItem(title, selected: choice == limit) { [weak self] in
                    self?.controller.setPhoneOptions(dailyLimit: choice)
                }
            }
            presentMenu(items)

        case "stepPhoneConcurrent":
            guard let delta = args.first?.asInt else { return }
            let next = min(PhoneCalls.maximumConcurrent, max(1, controller.phoneConcurrent + delta))
            if next != controller.phoneConcurrent {
                controller.setPhoneOptions(concurrentLimit: next)
            }

        case "setPhoneTestNumber":
            state.testNumber = args.first?.asString ?? ""

        case "testPhoneCall":
            guard !controller.phoneBusy,
                  let number = args.first?.asString, !number.isEmpty else { return }
            state.testNumber = number
            controller.testCall(to: number)

        case "openDesktop":
            controller.computerTab = .desktop
            openSection(.computer)

        case "installAddOn":
            guard let pluginID = args.first?.asString,
                  let plugin = HarnessPlugins.plugin(id: pluginID),
                  !controller.isAddonBusy(.vm(plugin)),
                  !controller.isAddonInstalled(.vm(plugin)) else { return }
            installAddOnAction(plugin)

        case "cancelAddOnInstall":
            cancelInstallAction()

        case "retryAddOnInstall":
            guard let pluginID = args.first?.asString,
                  let plugin = HarnessPlugins.plugin(id: pluginID) else { return }
            retryInstallAction(plugin)

        case "toggleAddOnLog":
            state.showsLog.toggle()
            invalidate()

        default:
            break
        }
    }

    // MARK: - Helpers

    private func tabTitles() -> [String] {
        let services = controller.installedIntegrations.count
            + controller.macAppStatuses.values.filter { $0 == .connected }.count
            + (controller.macCalendarStatus.connected ? 1 : 0)
            + (controller.calendarAccount == nil ? 0 : 1)
        let addOns = HarnessPlugins.all.filter { controller.installedPlugins.contains($0.id) }.count
        return [
            L10n.tr("pluginsPage.for.you"),
            controller.mcpServers.isEmpty ? L10n.tr("permissionPages.apps") : L10n.tr("pluginsPage.apps", L10n.argument(controller.mcpServers.count)),
            services > 0 ? L10n.tr("pluginsPage.services", L10n.argument(services)) : L10n.tr("pluginsPage.services.707"),
            addOns > 0 ? L10n.tr("pluginsPage.vm.add.ons", L10n.argument(addOns)) : L10n.tr("pluginsPage.vm.add.ons.709")
        ]
    }

    private func matches(
        _ query: String,
        _ name: @autoclosure () -> String,
        _ summary: @autoclosure () -> String? = nil,
        _ detail: @autoclosure () -> String? = nil
    ) -> Bool {
        query.isEmpty
            || name().localizedCaseInsensitiveContains(query)
            || summary()?.localizedCaseInsensitiveContains(query) == true
            || detail()?.localizedCaseInsensitiveContains(query) == true
    }

    private func emptyMessage(_ query: String) -> String {
        query.isEmpty
            ? L10n.tr("pluginsPage.nothing.here.yet")
            : L10n.tr("pluginsPage.no.integrations.match", L10n.argument(query))
    }

    // MARK: - Tab 0: For You

    private func makeForYouState(query: String) -> (chips: [Value], profiles: [Value]) {
        let selected = AddonPreferences.decode(defaults.string(forKey: AddonPreferences.profilesKey) ?? "")
        let chips: [Value] = AddonProfiles.all.map { profile in
            .record([
                "id": .string(profile.id),
                "title": .string(profile.title),
                "symbol": .string(profile.symbol),
                "selected": .bool(selected.contains(profile.id))
            ])
        }
        let ordered = AddonProfiles.all.filter { selected.contains($0.id) }
            + AddonProfiles.all.filter { !selected.contains($0.id) }
        var summaries: [String: String] = [:]
        func summary(for item: AddonItem) -> String {
            let id = item.id
            if let cached = summaries[id] { return cached }
            let summary = item.summary
            summaries[id] = summary
            return summary
        }
        var profiles: [Value] = []
        for profile in ordered {
            let items = profile.picks
                .compactMap(controller.addonItem)
                .filter { matches(query, $0.name, summary(for: $0)) }
            guard !items.isEmpty else { continue }
            let records = items.map { makeForYouItemRecord(profileID: profile.id, item: $0, summary: summary(for: $0)) }
            profiles.append(.record([
                "id": .string(profile.id),
                "title": .string(profile.title),
                "items": .list(records)
            ]))
        }
        return (chips, profiles)
    }

    private func makeForYouItemRecord(profileID: String, item: AddonItem, summary: @autoclosure () -> String) -> Value {
        let rowID = "profile.\(profileID).\(item.id)"
        if case let .service(plugin) = item, Self.isMacAppIntegration(plugin.id) {
            return makeMacAppRecord(plugin: plugin, rowID: rowID)
        }
        let installed = controller.isAddonInstalled(item)
        let busy = controller.isAddonBusy(item)
        let needsSetup = controller.addonNeedsSetup(item)
        let blocked = controller.addonBlocked(item)
        var isApp = false
        var subtitle = "\(item.place.title) · \(summary())"
        if case let .app(server) = item {
            isApp = true
            if let error = server.environmentIssue?.localizedMessage ?? controller.mcpErrors[server.id] {
                subtitle = error
            } else if !installed, !server.isRemote {
                subtitle += "\n" + server.launchDescription
            }
        }
        let status: String
        if installed {
            status = "installed"
        } else if busy {
            status = "busy"
        } else if needsSetup {
            status = "needsSetup"
        } else {
            status = "action"
        }
        let icon = Self.addonIconName(item)
        return .record([
            "id": .string(rowID),
            "itemId": .string(item.id),
            "kind": .string("addon"),
            "icon": .string(icon),
            "title": .string(item.name),
            "subtitle": .string(subtitle),
            "status": .string(status),
            "buttonTitle": .string(isApp ? L10n.tr("homePage.connect") : L10n.tr("computerPage.install")),
            "buttonEnabled": .bool(blocked == nil),
            "actionMode": .string(""),
            "pickerTitle": .string(""),
            "privacyTitle": .string("")
        ])
    }

    // MARK: - Tab 1: Apps

    private func populateAppsState(_ result: inout [String: Value], query: String) {
        let custom = evaluateCustomServer()
        result["customHintIcon"] = .string(custom.hintIcon)
        result["customHintText"] = .string(custom.hintText)
        result["customNamePlaceholder"] = .string(custom.namePlaceholder)
        result["customIsLocal"] = .bool(custom.isLocal)
        result["canConnectCustom"] = .bool(custom.canConnect)

        let servers = Dictionary(controller.mcpServers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let isConnected: (String) -> Bool = { [controller] id in
            guard let server = servers[id] else { return false }
            return server.isRemote ? controller.mcpSignedIn.contains(id) || controller.mcpTools[id] != nil : true
        }
        let fits: (MacMCPServer, String) -> Bool = { server, group in
            self.matches(query, server.localizedName, server.localizedSetupHint, group)
        }
        let connected = controller.mcpServers.filter { isConnected($0.id) && fits($0, PluginsSettingsPage.connectedTitle) }
        let online = controller.mcpPresets.filter { $0.isRemote && !$0.isInLocalApp && !isConnected($0.id) && fits($0, PluginsSettingsPage.onlineTitle) }
        let local = controller.mcpPresets.filter { (!$0.isRemote || $0.isInLocalApp) && !isConnected($0.id) && fits($0, PluginsSettingsPage.localTitle) }
        let presetIDs = Set(controller.mcpPresets.map(\.id))
        let pending = controller.mcpServers.filter { !isConnected($0.id) && !presetIDs.contains($0.id) && fits($0, PluginsSettingsPage.connectedTitle) }
        let showsClaudeCode = matches(query, "claude code xcode")

        let macApps = controller.integrations
            .filter { Self.isMacAppIntegration($0.id) && matches(query, $0.localizedName, $0.localizedSummary) }
            .sorted { $0.id > $1.id }
        result["appsMacApps"] = .list(macApps.map { makeMacAppRecord(plugin: $0, rowID: "service.\($0.id)") })

        result["showsClaudeCode"] = .bool(showsClaudeCode)
        if showsClaudeCode {
            populateClaudeCodeState(&result)
        }

        let connectedAll = connected + pending
        result["connectedApps"] = .list(connectedAll.map(makeConnectedAppRecord))

        let limited = !state.showAllApps && query.isEmpty && (online.count > Self.shownApps || local.count > Self.shownApps)
        let shownOnline = limited ? Array(online.prefix(Self.shownApps)) : online
        let shownLocal = limited ? Array(local.prefix(Self.shownApps)) : local
        result["onlinePresets"] = .list(shownOnline.map(makePresetAppRecord))
        result["localPresets"] = .list(shownLocal.map(makePresetAppRecord))
        if limited {
            result["showAllAppsTitle"] = .string(L10n.tr("pluginsPage.show.all.apps", L10n.argument(online.count + local.count)))
        }

        if connected.isEmpty && online.isEmpty && local.isEmpty && pending.isEmpty && !showsClaudeCode && macApps.isEmpty {
            result["emptyText"] = .string(emptyMessage(query))
        }
    }

    private struct CustomServerEvaluation {
        let hintIcon: String
        let hintText: String
        let namePlaceholder: String
        let isLocal: Bool
        let canConnect: Bool
    }

    private func evaluateCustomServer() -> CustomServerEvaluation {
        let trimmed = state.address.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = trimmed.isEmpty ? nil : MacMCPImport.parse(state.address)
        var value: MacMCPImport?
        if case let .success(result)? = parsed {
            value = result
        }
        let preset = value?.presetId.flatMap { id in controller.mcpPresets.first { $0.id == id } }
        let suggested = preset?.localizedName ?? value?.suggestedName ?? ""
        let typed = state.name.trimmingCharacters(in: .whitespaces)
        let name = typed.isEmpty ? suggested : typed
        var canConnect = value.map { $0.presetId == nil || preset != nil } ?? false

        let hintText: String
        let hintIcon: String
        switch parsed {
        case nil:
            hintText = L10n.tr("pluginsPage.paste.a.command.npx.y.some.mcp.server")
            hintIcon = "icon:info:accent"
        case let .failure(error)?:
            hintText = error.localizedMessage
            hintIcon = "icon:exclamationmark.triangle:amber"
        case let .success(result)?:
            if result.presetId != nil {
                if let preset {
                    hintText = L10n.tr("pluginsPage.connects.the.preset", L10n.argument(preset.localizedName), L10n.argument(preset.launchDescription))
                    hintIcon = "icon:puzzlepiece.extension:accent"
                } else {
                    hintText = L10n.tr("pluginsPage.there.s.no.preset.paste.the.command.that", L10n.argument(result.presetId ?? ""))
                    hintIcon = "icon:exclamationmark.triangle:amber"
                }
            } else if result.isRemote {
                hintText = L10n.tr("pluginsPage.online.server.if.it.needs.a.sign.in", L10n.argument(result.commandLine))
                hintIcon = "icon:globe:accent"
            } else {
                let server = result.server(id: "", name: name, secrets: state.secretNames)
                if let issue = server.environmentIssue {
                    canConnect = false
                    hintText = issue.localizedMessage
                    hintIcon = "icon:exclamationmark.triangle:amber"
                } else {
                    hintText = L10n.tr("pluginsPage.runs.on.this.mac.as.you.outside.the", L10n.argument(server.launchDescription))
                    hintIcon = "icon:exclamationmark.shield:amber"
                }
            }
        }

        let placeholder = suggested.isEmpty
            ? L10n.tr("pluginsPage.name.e.g.my.crm")
            : L10n.tr("pluginsPage.name", L10n.argument(suggested))
        let isLocal = value.map { $0.presetId == nil && !$0.isRemote } ?? false
        return CustomServerEvaluation(
            hintIcon: hintIcon,
            hintText: hintText,
            namePlaceholder: placeholder,
            isLocal: isLocal,
            canConnect: canConnect && !name.isEmpty
        )
    }

    private func connectCustom() {
        let trimmed = state.address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case let .success(value)? = trimmed.isEmpty ? nil : MacMCPImport.parse(state.address) else { return }
        let preset = value.presetId.flatMap { id in controller.mcpPresets.first { $0.id == id } }
        guard value.presetId == nil || preset != nil else { return }
        let typed = state.name.trimmingCharacters(in: .whitespaces)
        let name = typed.isEmpty ? (preset?.name ?? value.suggestedName) : typed
        guard !name.isEmpty else { return }
        let server: MacMCPServer
        if let preset {
            server = preset
        } else {
            let id = PluginsSettingsPage.identifier(name, taken: (controller.mcpServers + controller.mcpPresets).map(\.id))
            server = value.server(id: id, name: name, secrets: value.isRemote ? [] : state.secretNames)
        }
        guard connectAppAction(server) else { return }
        state.expandedApps.insert(server.id)
        state.query = ""
        state.adding = false
        state.address = ""
        state.name = ""
        state.secrets = ""
    }

    private func populateClaudeCodeState(_ result: inout [String: Value]) {
        let status = controller.claudeCodeStatus
        let ready = status?.ready == true
        let settings = controller.claudeCodeSettings
        var subtitle = L10n.tr("dictationOnboardingView.checking")
        if let status {
            if status.binary == nil {
                subtitle = L10n.tr("pluginsPage.not.installed.on.this.mac")
            } else if !status.loggedIn {
                subtitle = L10n.tr("pluginsPage.installed.not.signed.in")
            } else {
                var parts = [L10n.tr("pluginsPage.signed.in")]
                if let plan = status.plan, status.usesSubscription {
                    parts.append(L10n.tr("plugins.plan", plan.capitalized))
                } else if !status.usesSubscription {
                    parts.append(L10n.tr("pluginsPage.apiKey.method"))
                }
                if let version = status.version {
                    parts.append("v\(version)")
                }
                subtitle = parts.joined(separator: " · ")
            }
        }
        let mode: String
        if status == nil {
            mode = "spinner"
        } else if status?.binary == nil {
            mode = "get"
        } else if !ready {
            mode = "signIn"
        } else {
            mode = "toggle"
        }

        let modelTitle = Self.claudeModels.first { $0.0 == settings.model }?.1 ?? Self.claudeModels[0].1
        let folders: [Value] = settings.folders.map { folder in
            .record([
                "id": .string(folder),
                "display": .string((folder as NSString).abbreviatingWithTildeInPath)
            ])
        }
        let jobs: [Value] = controller.claudeCodeJobs.map { job in
            .record([
                "id": .int(job.id),
                "title": .string(L10n.tr("pluginsPage.working.in", L10n.argument((job.folder as NSString).lastPathComponent))),
                "subtitle": .string(job.last.map { CoreL10n.diagnostic($0) } ?? L10n.tr("harnessController.starting"))
            ])
        }

        result["claudeSubtitle"] = .string(L10n.tr("pluginsPage.on.this.mac.734") + subtitle)
        result["claudeMode"] = .string(mode)
        result["claudeReady"] = .bool(ready)
        result["claudeEnabled"] = .bool(settings.enabled)
        result["claudeAskEachTask"] = .bool(settings.askEachTask)
        result["claudeAllowShell"] = .bool(settings.allowShell)
        result["claudeModelTitle"] = .string(modelTitle)
        result["claudeFolders"] = .list(folders)
        result["claudeJobs"] = .list(jobs)
    }

    private func makeConnectedAppRecord(_ server: MacMCPServer) -> Value {
        let tools = controller.mcpTools[server.id]
        let signingIn = controller.mcpSigningIn.contains(server.id)
        let busy = controller.mcpLoading.contains(server.id) || signingIn
        let signedIn = controller.mcpSignedIn.contains(server.id)
        let error = server.environmentIssue?.localizedMessage ?? controller.mcpErrors[server.id]
        let needsSignIn = server.isRemote && !server.isInLocalApp && !signedIn && tools == nil && error == nil
        let reconnects = server.isRemote && tools == nil && error != nil && server.enabled
        let isAccessibilityServer = MacMCPServers.accessibilityServers.contains(server.id)
        let pill: String? = !server.enabled
            ? L10n.tr("dictationPage.off")
            : needsSignIn
                ? L10n.tr("pluginsPage.sign.in.needed")
                : isAccessibilityServer && !controller.accessibility
                    ? L10n.tr("pluginsPage.accessibility.off")
                    : nil
        var status = server.isInLocalApp
            ? L10n.tr("pluginsPage.in.the.app.on.this.mac")
            : server.isRemote
                ? L10n.tr("pluginsPage.online.app")
                : L10n.tr("pluginsPage.on.this.mac")
        let expanded = state.expandedApps.contains(server.id)
        var toolRecords: [Value] = []
        if let tools {
            var allowed = 0
            var asks = 0
            if expanded {
                toolRecords.reserveCapacity(tools.count)
            }
            for tool in tools {
                let rule = server.rule(for: tool.name)
                switch rule {
                case "allow": allowed += 1
                case "confirm": asks += 1
                default: break
                }
                if expanded {
                    toolRecords.append(.record([
                        "id": .string(tool.name),
                        "name": .string(tool.name),
                        "description": .string(tool.description.isEmpty ? "" : String(tool.description.prefix(140))),
                        "ruleIndex": .int(MacMCPServers.rules.firstIndex(of: rule) ?? 2)
                    ]))
                }
            }
            status = L10n.tr("pluginsPage.tools.allowed.ask.first", L10n.argument(tools.count), L10n.argument(allowed), L10n.argument(asks))
        }
        let subtitle = [pill, status].compactMap { $0 }.joined(separator: " · ") + (error.map { "\n\($0)" } ?? "")
        let trusted = controller.accessibility
        let accessibilitySubtitle = trusted
            ? L10n.tr("pluginsPage.on.the.agent.can.look.at.and.use")
            : L10n.tr("pluginsPage.off.turn.on.in.privacy.security.accessibility", L10n.argument(AppName.listed()))
        let hint = !server.localizedSetupHint.isEmpty && (!server.isRemote || server.isInLocalApp)
            ? server.localizedSetupHint.split(whereSeparator: \.isNewline).joined(separator: " ")
            : ""

        let noToolsText: String
        let noToolsButtonTitle: String
        if tools != nil {
            noToolsText = ""
            noToolsButtonTitle = ""
        } else if busy || !server.enabled || needsSignIn || reconnects {
            noToolsText = busy
                ? L10n.tr("pluginsPage.loading.its.tools")
                : !server.enabled
                    ? L10n.tr("pluginsPage.turn.it.on.to.see.its.tools")
                    : needsSignIn
                        ? L10n.tr("pluginsPage.sign.in.to.see.its.tools")
                        : L10n.tr("pluginsPage.connect.to.see.its.tools")
            noToolsButtonTitle = ""
        } else {
            noToolsText = error != nil
                ? L10n.tr("pluginsPage.couldn.t.load.its.tools")
                : L10n.tr("pluginsPage.connect.to.see.its.tools")
            noToolsButtonTitle = error != nil
                ? L10n.tr("homePage.try.again")
                : L10n.tr("homePage.connect")
        }

        return .record([
            "id": .string(server.id),
            "icon": .string(Self.appIconName(server.id)),
            "title": .string(server.localizedName),
            "subtitle": .string(subtitle),
            "expanded": .bool(expanded),
            "busy": .bool(busy),
            "signingIn": .bool(signingIn),
            "needsSignIn": .bool(needsSignIn),
            "reconnects": .bool(reconnects),
            "enabled": .bool(server.enabled),
            "errorText": .string(error ?? ""),
            "isAccessibilityServer": .bool(isAccessibilityServer),
            "accessibilityTrusted": .bool(trusted),
            "accessibilitySubtitle": .string(accessibilitySubtitle),
            "cursorEnabled": .bool(MacControl.cursorEnabled(server.env)),
            "commandLine": .string(server.commandLine),
            "commandHint": .string(hint),
            "hasTools": .bool(tools != nil && !(tools?.isEmpty ?? true)),
            "canSignOut": .bool(server.isRemote && !server.isInLocalApp && signedIn),
            "canTurnOff": .bool(server.enabled && (needsSignIn || reconnects)),
            "tools": .list(toolRecords),
            "noToolsText": .string(noToolsText),
            "noToolsButtonTitle": .string(noToolsButtonTitle)
        ])
    }

    private func makePresetAppRecord(_ server: MacMCPServer) -> Value {
        let busy = controller.mcpLoading.contains(server.id)
        let signingIn = controller.mcpSigningIn.contains(server.id)
        let error = server.environmentIssue?.localizedMessage ?? controller.mcpErrors[server.id]
        let place = server.isInLocalApp
            ? L10n.tr("pluginsPage.in.the.app.on.this.mac")
            : server.isRemote
                ? L10n.tr("pluginsPage.sign.in.with.browser")
                : L10n.tr("pluginsPage.runs.on.this.mac")
        var subtitle = [place, server.localizedSetupHint].filter { !$0.isEmpty }.joined(separator: " · ") + (error.map { "\n\($0)" } ?? "")
        if !server.isRemote {
            subtitle += "\n" + server.launchDescription
        }
        let mode = signingIn ? "signingIn" : busy ? "busy" : "connect"
        return .record([
            "id": .string(server.id),
            "icon": .string(Self.appIconName(server.id)),
            "title": .string(server.localizedName),
            "subtitle": .string(subtitle),
            "mode": .string(mode)
        ])
    }

    // MARK: - Tab 2: Services

    private func isServiceInstalled(_ plugin: HarnessIntegration) -> Bool {
        if let app = MacAppPlugin(rawValue: plugin.id) { return controller.macAppStatuses[app] == .connected }
        if plugin.id == "maccalendar" { return controller.macCalendarStatus.connected }
        if plugin.id == "googlecalendar" { return controller.calendarAccount != nil }
        return plugin.id == PhoneService.id ? controller.phoneConnected : controller.installedIntegrations[plugin.id] != nil
    }

    private func populateServicesState(_ result: inout [String: Value], query: String) {
        let visible = (controller.integrations + [PhoneService.integration]).filter { plugin in
            let installed = isServiceInstalled(plugin)
            if !installed, RemoteMCPApp.catalog.contains(where: { $0.id == plugin.id }) {
                return false
            }
            let kept = state.filter == 0 || (state.filter == 1) == installed
            return kept && matches(query, plugin.localizedName, plugin.localizedSummary, ServiceStyle.of(plugin).category.title)
        }
        if visible.isEmpty {
            result["emptyText"] = .string(emptyMessage(query))
        }

        var availableSecretKeys: [String] = []
        var categories: [Value] = []
        for category in ServiceStyle.Category.allCases {
            let items = visible
                .filter { ServiceStyle.of($0).category == category }
                .sorted { lhs, rhs in
                    let left = isServiceInstalled(lhs)
                    let right = isServiceInstalled(rhs)
                    return left != right ? left : lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }
            guard !items.isEmpty else { continue }
            let records = items.map { plugin -> Value in
                if Self.isMacAppIntegration(plugin.id) {
                    return makeMacAppRecord(plugin: plugin, rowID: plugin.id)
                }
                if plugin.id == "gmail" {
                    return makeGmailRecord(plugin: plugin, availableSecretKeys: &availableSecretKeys)
                }
                if plugin.id == PhoneService.id {
                    return makePhoneRecord()
                }
                return makeServiceRecord(plugin: plugin, showsUseGoogleInstead: false, availableSecretKeys: &availableSecretKeys)
            }
            categories.append(.record([
                "id": .string(category.rawValue),
                "title": .string(category.title),
                "items": .list(records)
            ]))
        }

        if !availableSecretKeys.contains(activeSecretKey) {
            activeSecretKey = availableSecretKeys.first ?? ""
        }
        result["activeSecretKey"] = .string(activeSecretKey)
        result["serviceCategories"] = .list(categories)
    }

    private func makeGmailRecord(plugin: HarnessIntegration, availableSecretKeys: inout [String]) -> Value {
        let installed = controller.installedIntegrations[plugin.id] != nil
        if controller.gmailAccount == nil && (state.gmailAppPassword || installed) {
            return makeServiceRecord(plugin: plugin, showsUseGoogleInstead: !installed, availableSecretKeys: &availableSecretKeys)
        }
        let status = PluginsSettingsPage.gmailStatus(
            account: controller.gmailAccount,
            configured: controller.googleConfigured,
            signingIn: controller.gmailSigningIn,
            summary: plugin.localizedSummary
        )
        let gmailMode: String
        if controller.gmailAccount != nil {
            gmailMode = "connected"
        } else if controller.gmailSigningIn {
            gmailMode = "signingIn"
        } else {
            gmailMode = "disconnected"
        }
        return .record([
            "id": .string(plugin.id),
            "itemId": .string(plugin.id),
            "kind": .string("gmail"),
            "icon": .string(Self.serviceIconName(plugin)),
            "title": .string(plugin.localizedName),
            "subtitle": .string(status),
            "gmailMode": .string(gmailMode),
            "googleConfigured": .bool(controller.googleConfigured)
        ])
    }

    private func phoneKeyPlaceholder() -> String {
        let provider = controller.harness?.phoneCalls.provider
        return L10n.tr("pluginsPage.api.key", L10n.argument(provider?.title ?? L10n.tr("common.provider")))
    }

    private func makePhoneRecord() -> Value {
        let provider = controller.harness?.phoneCalls.provider
        let price = provider.map { "\n" + $0.priceNote } ?? ""
        let busy = controller.phoneBusy
        let connected = controller.phoneConnected
        let icon = Self.serviceIconName(PhoneService.integration)
        let providerTitle = provider?.title ?? ""
        let hasProviderChoice = (controller.harness?.phoneCalls.providers.count ?? 0) > 1

        if !connected {
            let keyPageTitle: String
            if let provider, URL(string: provider.keyPage) != nil {
                keyPageTitle = L10n.tr("pluginsPage.get.a.api.key", L10n.argument(provider.title))
            } else {
                keyPageTitle = ""
            }
            return .record([
                "id": .string(PhoneService.id),
                "itemId": .string(PhoneService.id),
                "kind": .string("phone"),
                "icon": .string(icon),
                "title": .string(PhoneService.integration.name),
                "subtitle": .string(PhoneService.integration.summary + price),
                "phoneConnected": .bool(false),
                "phoneBusy": .bool(busy),
                "phoneProviderTitle": .string(providerTitle),
                "phoneHasProviderChoice": .bool(hasProviderChoice),
                "phoneKeyPageTitle": .string(keyPageTitle),
                "phoneHasNumbersPage": .bool(false),
                "phoneAskFirst": .bool(controller.phoneAskFirst),
                "phoneDailyLimitTitle": .string(""),
                "phoneConcurrent": .int(controller.phoneConcurrent),
                "phoneConcurrentText": .string("\(controller.phoneConcurrent)"),
                "phoneConcurrentSubtitle": .string(""),
                "phoneCanDecreaseConcurrent": .bool(false),
                "phoneCanIncreaseConcurrent": .bool(false)
            ])
        }

        let title = provider?.title ?? L10n.tr("pluginsPage.the.provider")
        let caller = controller.phoneFrom.map { L10n.tr("pluginsPage.calls.show", L10n.argument($0)) }
            ?? L10n.tr("pluginsPage.calls.come.from.s.numbers", L10n.argument(title))
        let limit = controller.phoneDailyLimit
        let today = limit == 0
            ? L10n.tr("pluginsPage.calls.today", controller.phoneCallsToday)
            : L10n.tr("pluginsPage.of.calls.today", L10n.argument(controller.phoneCallsToday), L10n.argument(limit))
        let status = L10n.tr("pluginsPage.connected.to", L10n.argument(title), L10n.argument(caller), L10n.argument(today))
            + (controller.phoneAskFirst ? L10n.tr("pluginsPage.each.call.asks.you.first") : L10n.tr("pluginsPage.calls.go.without.asking"))
        let dailyLimitTitle = limit == 0 ? L10n.tr("pluginsPage.no.limit") : L10n.argument(limit)
        let hasNumbersPage = provider.flatMap { URL(string: $0.numbersPage) } != nil

        return .record([
            "id": .string(PhoneService.id),
            "itemId": .string(PhoneService.id),
            "kind": .string("phone"),
            "icon": .string(icon),
            "title": .string(PhoneService.integration.name),
            "subtitle": .string(status + price),
            "phoneConnected": .bool(true),
            "phoneBusy": .bool(busy),
            "phoneProviderTitle": .string(providerTitle),
            "phoneHasProviderChoice": .bool(hasProviderChoice),
            "phoneKeyPageTitle": .string(""),
            "phoneHasNumbersPage": .bool(hasNumbersPage),
            "phoneAskFirst": .bool(controller.phoneAskFirst),
            "phoneDailyLimitTitle": .string(dailyLimitTitle),
            "phoneConcurrent": .int(controller.phoneConcurrent),
            "phoneConcurrentText": .string("\(controller.phoneConcurrent)"),
            "phoneConcurrentSubtitle": .string(L10n.tr("pluginsPage.at.most", L10n.argument(controller.phoneConcurrent))),
            "phoneCanDecreaseConcurrent": .bool(controller.phoneConcurrent > 1),
            "phoneCanIncreaseConcurrent": .bool(controller.phoneConcurrent < PhoneCalls.maximumConcurrent)
        ])
    }

    private func makeServiceRecord(
        plugin: HarnessIntegration,
        showsUseGoogleInstead: Bool,
        availableSecretKeys: inout [String]
    ) -> Value {
        let installed = controller.installedIntegrations[plugin.id]
        let signIn = plugin.custom ? nil : CLISignIn.spec(plugin.id)
        let account = controller.signedInAccounts[plugin.id]
        let missing = signIn != nil && signIn?.secret == nil && account != nil
            ? []
            : plugin.secrets.filter { !controller.secretNames.contains($0.name) }
        let signingIn = controller.signInStates[plugin.id]
        let expanded = state.expandedServices.contains(plugin.id)
        let installing = controller.installingIntegrations.contains(plugin.id)
        let running = controller.isRunning

        var subtitle = plugin.localizedSummary
        if let account, !account.isEmpty, signIn != nil {
            subtitle = L10n.tr("pluginsPage.signed.in.as", L10n.argument(account))
        }
        if installed != nil && !missing.isEmpty {
            subtitle = L10n.tr("pluginsPage.needs.a.key") + subtitle
        }

        let accessoryMode: String
        if installing {
            accessoryMode = "spinner"
        } else if installed != nil {
            accessoryMode = "installed"
        } else if missing.isEmpty {
            accessoryMode = "install"
        } else if signIn != nil {
            accessoryMode = "signIn"
        } else {
            accessoryMode = "setup"
        }

        var signInMode = ""
        var signInMessage = ""
        var signInCode = ""
        var signInHasOpenURL = false
        if let signingIn {
            switch signingIn {
            case .installing:
                signInMode = "progress"
                signInMessage = L10n.tr("pluginsPage.installing.the.sign.in.tools.in.the.vm")
            case .starting:
                signInMode = "progress"
                signInMessage = L10n.tr("pluginsPage.starting.the.sign.in")
            case .finishing:
                signInMode = "progress"
                signInMessage = L10n.tr("pluginsPage.finishing.the.sign.in")
            case let .waiting(url, code):
                signInMode = "waiting"
                signInCode = code ?? ""
                signInHasOpenURL = url != nil
            case let .failed(message):
                signInMode = "failed"
                signInMessage = message
            case .connected, .cancelled:
                break
            }
        }

        var secretRecords: [Value] = []
        if expanded {
            for secret in plugin.secrets {
                let saved = controller.secretNames.contains(secret.name)
                let key = "\(plugin.id):\(secret.name)"
                if !saved {
                    availableSecretKeys.append(key)
                }
                secretRecords.append(.record([
                    "id": .string(key),
                    "name": .string(secret.name),
                    "reason": .string(plugin.localizedReason(for: secret)),
                    "saved": .bool(saved)
                ]))
            }
        }

        return .record([
            "id": .string(plugin.id),
            "itemId": .string(plugin.id),
            "kind": .string("service"),
            "icon": .string(Self.serviceIconName(plugin)),
            "title": .string(plugin.localizedName),
            "subtitle": .string(subtitle),
            "accessoryMode": .string(accessoryMode),
            "expanded": .bool(expanded),
            "canInstall": .bool(running),
            "canBrowserSignIn": .bool(running && signingIn == nil),
            "signInMode": .string(signInMode),
            "signInMessage": .string(signInMessage),
            "signInCode": .string(signInCode),
            "signInCopied": .bool(state.copiedCode),
            "signInHasOpenURL": .bool(signInHasOpenURL),
            "secrets": .list(secretRecords),
            "showsInstallInExpanded": .bool(expanded && installed == nil),
            "showsUseGoogleInstead": .bool(showsUseGoogleInstead)
        ])
    }

    private func openServiceMoreMenu(_ plugin: HarnessIntegration) {
        let signIn = plugin.custom ? nil : CLISignIn.spec(plugin.id)
        let account = controller.signedInAccounts[plugin.id]
        let missing = signIn != nil && signIn?.secret == nil && account != nil
            ? []
            : plugin.secrets.filter { !controller.secretNames.contains($0.name) }
        let signingIn = controller.signInStates[plugin.id]
        let running = controller.isRunning

        var items: [DictatorLoomMenuItem] = []
        if signIn != nil && !missing.isEmpty {
            items.append(DictatorLoomMenuItem(
                L10n.tr("pluginsPage.sign.in.with.browser.771"),
                enabled: running && signingIn == nil
            ) { [weak self] in
                self?.browserSignInAction(plugin)
            })
        }
        if !plugin.secrets.isEmpty {
            items.append(DictatorLoomMenuItem(
                missing.isEmpty ? L10n.tr("pluginsPage.keys") : L10n.tr("pluginsPage.add.key")
            ) { [weak self] in
                guard let self else { return }
                self.state.expandedServices.formSymmetricDifference([plugin.id])
                self.invalidate()
            })
        }
        if signIn != nil && account != nil {
            items.append(DictatorLoomMenuItem(
                L10n.tr("homePage.disconnect"),
                destructive: true
            ) { [weak self] in
                guard let self else { return }
                self.confirmAction(
                    L10n.tr("pluginsPage.disconnect", L10n.argument(plugin.localizedName)),
                    L10n.tr("pluginsPage.the.agent.is.signed.out.of.it.until"),
                    L10n.tr("homePage.disconnect"),
                    true
                ) { [weak self] in
                    self?.disconnectBrowserSignInAction(plugin)
                }
            })
        }
        let removeTitle = plugin.custom ? L10n.tr("pluginsPage.delete") : L10n.tr("pluginsPage.uninstall")
        let confirmTitle = plugin.custom
            ? L10n.tr("pluginsPage.delete.778", L10n.argument(plugin.localizedName))
            : L10n.tr("pluginsPage.uninstall.779", L10n.argument(plugin.localizedName))
        items.append(DictatorLoomMenuItem(
            removeTitle,
            destructive: true,
            separatorBefore: !items.isEmpty
        ) { [weak self] in
            guard let self else { return }
            self.confirmAction(
                confirmTitle,
                L10n.tr("pluginsPage.the.agent.can.no.longer.use.it"),
                removeTitle,
                true
            ) { [weak self] in
                self?.removeIntegrationAction(plugin.id)
            }
        })
        presentMenu(items)
    }

    // MARK: - Mac Apps & Calendars (Shared)

    private static func isMacAppIntegration(_ id: String) -> Bool {
        MacAppPlugin(rawValue: id) != nil || id == "maccalendar" || id == "googlecalendar"
    }

    private func makeMacAppRecord(plugin: HarnessIntegration, rowID: String) -> Value {
        let icon = Self.serviceIconName(plugin)
        var subtitle = plugin.localizedSummary
        var actionMode = "connect"
        var pickerTitle = ""
        var privacyTitle = ""

        if let app = MacAppPlugin(rawValue: plugin.id) {
            let status = controller.macAppStatuses[app] ?? .disconnected
            let pending = controller.pendingMacApps.contains(app)
            subtitle = status == .denied
                ? CoreL10n.tr("macApp.denied", app.name)
                : status == .connected
                    ? CoreL10n.tr("macApp.connected", app.name)
                    : plugin.localizedSummary
            if pending {
                actionMode = "spinner"
            } else if status == .connected {
                actionMode = "disconnect"
            } else if status == .denied {
                actionMode = "privacy"
                privacyTitle = CoreL10n.tr("calendar.mac.privacy")
            } else {
                actionMode = "connect"
            }
        } else if plugin.id == "maccalendar" {
            let status = controller.macCalendarStatus
            subtitle = status.detail
            if controller.macCalendarPending {
                actionMode = "spinner"
            } else if status.connected {
                actionMode = "disconnect"
            } else if status.needsSettings {
                actionMode = "privacy"
                privacyTitle = CoreL10n.tr("calendar.mac.privacy")
            } else {
                actionMode = "connect"
            }
        } else if plugin.id == "googlecalendar" {
            if let account = controller.calendarAccount {
                subtitle = L10n.tr("settingsWindow.connected.as", L10n.argument(account))
                if controller.macCalendarStatus.connected {
                    actionMode = "googleConnectedWithPicker"
                    pickerTitle = controller.preferGoogleCalendar
                        ? CoreL10n.tr("calendar.mac.useGoogle")
                        : CoreL10n.tr("calendar.mac.useMac")
                } else {
                    actionMode = "disconnect"
                }
            } else if controller.calendarSigningIn {
                subtitle = L10n.tr("pluginsPage.finish.signing.in.with.google.in.your.browser")
                actionMode = "googleSigningIn"
            } else {
                subtitle = controller.calendarError ?? plugin.localizedSummary
                actionMode = "connect"
            }
        }

        return .record([
            "id": .string(rowID),
            "itemId": .string(plugin.id),
            "kind": .string("macApp"),
            "icon": .string(icon),
            "title": .string(plugin.localizedName),
            "subtitle": .string(subtitle),
            "actionMode": .string(actionMode),
            "pickerTitle": .string(pickerTitle),
            "privacyTitle": .string(privacyTitle),
            "status": .string(""),
            "buttonTitle": .string(""),
            "buttonEnabled": .bool(true)
        ])
    }

    private func handleMacAppAction(pluginID: String, action: String) {
        if let app = MacAppPlugin(rawValue: pluginID) {
            switch action {
            case "connect": controller.connectMacApp(app)
            case "disconnect": controller.disconnectMacApp(app)
            case "privacy": controller.openMacAppPrivacy(app)
            default: break
            }
            return
        }
        if pluginID == "maccalendar" {
            switch action {
            case "connect": controller.connectMacCalendar()
            case "disconnect": controller.disconnectMacCalendar()
            case "privacy": controller.openCalendarPrivacySettings()
            default: break
            }
            return
        }
        if pluginID == "googlecalendar" {
            switch action {
            case "connect": controller.connectCalendar()
            case "disconnect": controller.disconnectCalendar()
            case "cancel": controller.cancelCalendarSignIn()
            case "openCalendarPicker":
                presentMenu([
                    DictatorLoomMenuItem(CoreL10n.tr("calendar.mac.useMac"), selected: !controller.preferGoogleCalendar) { [weak self] in
                        self?.controller.selectGoogleCalendar(false)
                    },
                    DictatorLoomMenuItem(CoreL10n.tr("calendar.mac.useGoogle"), selected: controller.preferGoogleCalendar) { [weak self] in
                        self?.controller.selectGoogleCalendar(true)
                    }
                ])
            default: break
            }
        }
    }

    // MARK: - Tab 3: VM Add-ons

    private func populateAddOnsState(_ result: inout [String: Value], query: String) {
        let addOns = HarnessPlugins.all.filter {
            matches(query, $0.localizedName, $0.localizedSummary, $0.localizedDetail)
        }
        if addOns.isEmpty {
            result["emptyText"] = .string(emptyMessage(query))
        }
        let oldImage = (controller.paths?.imageVersion ?? 0) < GuestScripts.imageVersion
        let records: [Value] = addOns.map { plugin in
            let installed = controller.installedPlugins.contains(plugin.id)
            let installing = controller.installingPlugin == plugin.id
            let progress = installed ? nil : readInstallProgress(plugin.id)

            let accessoryMode: String
            var busyText = ""
            var installEnabled = false
            if installed {
                accessoryMode = plugin.id == HarnessPlugins.desktopId ? "openDesktop" : "installed"
            } else if progress != nil {
                accessoryMode = "none"
            } else if controller.isAddonBusy(.vm(plugin)) {
                accessoryMode = "busy"
                busyText = installing
                    ? (controller.detail.isEmpty ? L10n.tr("computerPage.installing") : controller.detail)
                    : L10n.tr("pluginsPage.waiting.for.the.agent")
            } else {
                accessoryMode = "install"
                installEnabled = controller.isProvisioned
                    && controller.installingPlugin == nil
                    && controller.waitingToInstall == nil
                    && controller.phase != .provisioning
                    && !oldImage
            }

            var progressMode = ""
            var progressHasFraction = false
            var progressFraction = 0.0
            var progressLabel = ""
            var progressStep = ""
            var progressElapsed = ""
            var progressCanCancel = false
            var progressHasLog = false
            var progressLogText = ""

            if let progress {
                state.ticks = state.ticks || progress.isActive
                if progress.isActive {
                    progressMode = "active"
                    if let fraction = progress.fraction {
                        progressHasFraction = true
                        progressFraction = fraction
                    }
                    progressLabel = progress.label
                    progressStep = progress.step ?? ""
                    progressElapsed = PluginsSettingsPage.elapsed(progress.elapsed())
                    progressCanCancel = progress.canCancel
                } else if progress.stage == .failed {
                    progressMode = "failed"
                    progressLabel = progress.label
                    progressHasLog = !progress.log.isEmpty
                    progressLogText = progress.log.joined(separator: "\n")
                } else if progress.stage == .cancelled {
                    progressMode = "cancelled"
                    progressLabel = progress.label
                }
            }

            let subtitle = L10n.tr(
                "plugins.download.summary",
                L10n.argument(plugin.localizedSummary),
                L10n.argument(plugin.localizedDetail),
                L10n.argument(plugin.downloadMB)
            )
            return .record([
                "id": .string(plugin.id),
                "icon": .string("brand:\(plugin.id):\(plugin.symbol):\(Self.addOnColorName(plugin.id))"),
                "title": .string(plugin.localizedName),
                "subtitle": .string(subtitle),
                "accessoryMode": .string(accessoryMode),
                "busyText": .string(busyText),
                "installEnabled": .bool(installEnabled),
                "progressMode": .string(progressMode),
                "progressHasFraction": .bool(progressHasFraction),
                "progressFraction": .double(progressFraction),
                "progressLabel": .string(progressLabel),
                "progressStep": .string(progressStep),
                "progressElapsed": .string(progressElapsed),
                "progressCanCancel": .bool(progressCanCancel),
                "progressHasLog": .bool(progressHasLog),
                "progressLogText": .string(progressLogText)
            ])
        }
        result["addOns"] = .list(records)
    }

    // MARK: - Icon & Color Mapping

    private static func addOnColorName(_ id: String) -> String {
        switch id {
        case HarnessPlugins.desktopId, HarnessPlugins.officeId: return "accent"
        case "whisper", HarnessPlugins.speechId: return "rose"
        case HarnessPlugins.devkitId: return "gray"
        case HarnessPlugins.browserId: return "amber"
        case HarnessPlugins.searchId: return "mint"
        default: return "violet"
        }
    }

    private static func serviceIconName(_ plugin: HarnessIntegration) -> String {
        let style = ServiceStyle.of(plugin)
        if plugin.custom {
            return "icon:\(style.symbol):mint"
        }
        return "brand:\(plugin.id):\(style.symbol):\(serviceColorName(plugin.id))"
    }

    private static func serviceColorName(_ id: String) -> String {
        switch id {
        case "weather", "calendar", "maccalendar", "googlecalendar", "bluesky", "mastodon":
            return "accent"
        case "phone", "supabase":
            return "mint"
        case "pdf", "gmail", "todoist", "reddit", "youtube":
            return "rose"
        case "macnotes", "maccontacts", "macreminders", "tunnel", "hackernews":
            return "amber"
        case "linear", "slack", "render", "railway", "fly", "discord":
            return "violet"
        case "notion", "github", "vercel", "x":
            return "gray"
        default:
            return "accent"
        }
    }

    private static func appIconName(_ id: String) -> String {
        if id == "xcode" {
            return "brand:xcode:hammer.fill:accent"
        }
        let style = AppStyle.of(id)
        return "brand:\(id):\(style.symbol):\(appColorName(id))"
    }

    private static func appColorName(_ id: String) -> String {
        switch id {
        case "notion", "vercel":
            return "gray"
        case "linear", "stripe", "sentry", "webflow":
            return "violet"
        case "todoist", "monday", "figma":
            return "rose"
        case "airtable", "cloudflare", "huggingface", "blender":
            return "amber"
        case "atlassian", "canva", "intercom", "paypal", "files", "xcode":
            return "accent"
        case "granola", "supabase", "playwright":
            return "mint"
        default:
            return "violet"
        }
    }

    private static func addonIconName(_ item: AddonItem) -> String {
        switch item {
        case let .vm(plugin):
            return "brand:\(plugin.id):\(plugin.symbol):violet"
        case let .service(plugin):
            return serviceIconName(plugin)
        case let .app(server):
            return appIconName(server.id)
        }
    }
}

private extension Value {
    var asBool: Bool? {
        if case let .bool(value) = self { return value }
        return nil
    }
}
