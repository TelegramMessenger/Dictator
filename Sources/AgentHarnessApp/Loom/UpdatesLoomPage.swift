import AppKit
import HarnessCore
import LoomCore

@MainActor
final class UpdatesLoomPage: DictatorLoomPage {
    let screenID = "updates"

    private let controller: HarnessController
    private let invalidate: () -> Void

    var openURL: (URL) -> Void
    var setAutoUpdateAgent: (Bool) -> Void
    var updateAgent: () -> Void
    var installAppUpdate: () -> Void
    var checkForAppUpdates: () -> Void
    var setAppAutoInstall: (Bool) -> Void

    init(controller: HarnessController, invalidate: @escaping () -> Void) {
        self.controller = controller
        self.invalidate = invalidate
        self.openURL = { NSWorkspace.shared.open($0) }
        self.setAutoUpdateAgent = { [weak controller] in controller?.setAutoUpdateAgent($0) }
        self.updateAgent = { [weak controller] in controller?.updateAgent() }
        self.installAppUpdate = { [weak controller] in controller?.installAppUpdate() }
        self.checkForAppUpdates = { [weak controller] in controller?.checkForAppUpdates() }
        self.setAppAutoInstall = { [weak controller] in controller?.setAppAutoInstall($0) }
    }

    func makeState() -> [String: Value] {
        let agentCard = UpdatesSettingsPage.agentCard(controller)
        let agentOpen = SettingsSections.isOpen(agentCard, default: controller.agentUpdateAvailable != nil)
        let installerLine = controller.agentUpdateStep == .updating ? controller.agentUpdateDetail.map { "\n\($0)" } ?? "" : ""
        let agentSubtitle = agentDetail() + (controller.agentUpdateStep.map { "\n\($0.title)…" } ?? "") + installerLine
        let hasReleaseNotes = agentReleaseURL() != nil
        let agentUpdateAvailable = controller.agentUpdateAvailable != nil
        let canUpdateAgent = controller.agentUpdateStep == nil && !controller.isBusy

        let appCard = UpdatesSettingsPage.appCard(controller)
        let appOpen = SettingsSections.isOpen(appCard, default: controller.appUpdateReady != nil)
        let notes = controller.appUpdate.item.map(\.notes).flatMap { $0.isEmpty ? nil : $0 }
        let appDetail = [controller.appUpdateDetail, notes].compactMap { $0 }.joined(separator: "\n")

        return [
            "agentOpen": .bool(agentOpen),
            "agentDetail": .string(agentSubtitle),
            "hasAgentReleaseNotes": .bool(hasReleaseNotes),
            "agentUpdateAvailable": .bool(agentUpdateAvailable),
            "canUpdateAgent": .bool(canUpdateAgent),
            "autoUpdateAgent": .bool(controller.autoUpdateAgent),
            "appOpen": .bool(appOpen),
            "appVersionTitle": .string(controller.appVersionTitle),
            "appSummary": .string(controller.appUpdateDetail),
            "appDetail": .string(appDetail),
            "appUpdateReady": .bool(controller.appUpdateReady != nil),
            "canUpdateApp": .bool(controller.canUpdateApp),
            "canCheckAppUpdates": .bool(controller.canUpdateApp && !controller.appUpdateChecking),
            "appAutoInstall": .bool(controller.appAutoInstall)
        ]
    }

    func handle(event: String, args: [Value]) {
        switch event {
        case "toggleAgentCard":
            let card = UpdatesSettingsPage.agentCard(controller)
            let open = SettingsSections.isOpen(card, default: controller.agentUpdateAvailable != nil)
            SettingsSections.set(card, !open)
            invalidate()

        case "toggleAppCard":
            let card = UpdatesSettingsPage.appCard(controller)
            let open = SettingsSections.isOpen(card, default: controller.appUpdateReady != nil)
            SettingsSections.set(card, !open)
            invalidate()

        case "openReleaseNotes":
            if let url = agentReleaseURL() {
                openURL(url)
            }

        case "updateAgent":
            updateAgent()

        case "setAutoUpdateAgent":
            let enabled = boolArg(args.first) ?? !controller.autoUpdateAgent
            setAutoUpdateAgent(enabled)
            invalidate()

        case "installAppUpdate":
            installAppUpdate()

        case "checkForAppUpdates":
            checkForAppUpdates()
            invalidate()

        case "setAppAutoInstall":
            let enabled = boolArg(args.first) ?? !controller.appAutoInstall
            setAppAutoInstall(enabled)
            invalidate()

        default:
            break
        }
    }

    func reveal(_ focus: String) {
        switch focus {
        case "updates.agentAuto":
            SettingsSections.set(UpdatesSettingsPage.agentCard(controller), true)
        case "updates.appAuto":
            SettingsSections.set(UpdatesSettingsPage.appCard(controller), true)
        default:
            break
        }
    }

    private func boolArg(_ value: Value?) -> Bool? {
        if case let .bool(flag) = value {
            return flag
        }
        return nil
    }

    private func agentReleaseURL() -> URL? {
        guard let release = controller.agentUpdateAvailable ?? controller.latestAgent else {
            return nil
        }
        return URL(string: release.url)
    }

    private func agentDetail() -> String {
        guard let install = controller.agentInstall else {
            return controller.isRunning ? L10n.tr("updatesPage.hermes.reading.the.version") : L10n.tr("updatesPage.hermes.start.the.agent.to.see.its.version")
        }
        var text = "Hermes \(install.label)"
        if let latest = controller.agentUpdateAvailable, let version = latest.version {
            text += L10n.tr("updates.version.available", L10n.argument(version)) + (HermesCompatibility.isTested(version) ? "" : L10n.tr("updatesPage.not.tested.with.dictator.yet"))
        } else if controller.latestAgent != nil {
            text += L10n.tr("updatesPage.up.to.date")
        }
        return text
    }
}
