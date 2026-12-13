import AppKit
import HarnessCore

final class HomePageState {
    var showsSteps = false
    var expanded = true
    var incidentsExpanded = false
    var showAllAddons = false
    var shown: Double = 0
    var shownFor: Date?
    var dismissFor: Date?
    var detected: [String: String] = [:]
    var detects = true
    var ticks = false
    var signingIn = false
    var signInError: String?
    var copiedAISetup: String?

    @MainActor
    func detect(_ controller: HarnessController, defaults: UserDefaults = .standard, applications: [URL] = AddonProfiles.defaultApplicationFolders) {
        let found = AddonProfiles.detected(applications: applications)
        detected = Dictionary(found.map { ($0.profile, $0.app) }, uniquingKeysWith: { first, _ in first })
        if defaults.object(forKey: AddonPreferences.profilesKey) == nil, !defaults.bool(forKey: "addonProfilesSeeded") {
            defaults.set(true, forKey: "addonProfilesSeeded")
            defaults.set(found.map(\.profile).joined(separator: ","), forKey: AddonPreferences.profilesKey)
        }
        controller.refreshIntegrations()
        controller.refreshMCP()
    }
}

enum HomeSettingsPage {
    private static let gray = NSColor(white: 0.62, alpha: 1)

    @MainActor
    static func status(_ controller: HarnessController) -> String {
        if !(controller.paired && controller.hasModelKey && controller.isProvisioned), controller.unavailable == nil {
            if setupFailure(controller) != nil {
                return L10n.tr("homePage.setup.needs.attention")
            }
            if signedOut(controller) {
                return L10n.tr("homePage.sign.in.to.chatgpt.again")
            }
            return controller.phase == .provisioning ? L10n.tr("harnessController.getting.ready") : L10n.tr("homePage.not.set.up.yet")
        }
        if let step = controller.agentUpdateStep {
            return [controller.phaseTitle, step.title].joined(separator: " · ")
        }
        if controller.phase == .provisioning, let setup = controller.setup {
            return [controller.phaseTitle, controller.progress?.formatted(.percent.precision(.fractionLength(0))), SetupTime.left(setup.remaining(at: controller.now))].compactMap { $0 }.joined(separator: " · ")
        }
        return [controller.phaseTitle, controller.detail].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @MainActor
    static func pluginsSummary(_ controller: HarnessController) -> String {
        let count = controller.installedPlugins.count + controller.installedIntegrations.count
        return count == 0 ? L10n.tr("homePage.none.yet") : L10n.tr("home.plugins.installed", count)
    }

    static func incidentTime(_ incident: HarnessIncident) -> String {
        let format = Date.FormatStyle(date: .abbreviated, time: .shortened)
        let started = incident.date.formatted(format)
        guard let resolved = incident.resolved else {
            return started
        }
        return L10n.tr("home.incident.recovered", L10n.argument(started), L10n.argument(resolved.formatted(date: .omitted, time: .shortened)))
    }

    static func problemSummary(_ problem: TelegramAppProblem) -> String {
        switch problem {
        case .notInstalled: return L10n.tr("homePage.needs.its.telegram.build")
        case .wrongBuildRunning: return L10n.tr("homePage.wrong.telegram.build")
        case .refused: return L10n.tr("homePage.not.trusted")
        }
    }

    static func problemTitle(_ problem: TelegramAppProblem) -> String {
        switch problem {
        case let .notInstalled(others):
            return others.isEmpty ? L10n.tr("homePage.install.telegram.for.dictator") : L10n.tr("homePage.this.telegram.can.t.connect.to.dictator")
        case .wrongBuildRunning:
            return L10n.tr("homePage.this.telegram.can.t.connect.to.dictator")
        case .refused:
            return L10n.tr("homePage.dictator.doesn.t.trust.this.telegram")
        }
    }

    static func problemDetail(_ problem: TelegramAppProblem) -> String {
        switch problem {
        case let .notInstalled(others):
            if others.isEmpty {
                return L10n.tr("homePage.dictator.works.with.its.own.telegram.build.download")
            }
            let names = Array(Set(others.map(\.title))).sorted().joined(separator: ", ")
            return L10n.tr("homePage.on.this.mac.has.no.dictator.support.install", L10n.argument(names))
        case let .wrongBuildRunning(app, harness):
            if let harness {
                return L10n.tr("homePage.is.open.but.only.the.telegram.build.for", L10n.argument(app.title), L10n.argument(harness.url.deletingLastPathComponent().path))
            }
            return L10n.tr("homePage.is.open.but.only.the.telegram.build.for.442", L10n.argument(app.title))
        case let .refused(app):
            return L10n.tr("homePage.isn.t.signed.by.telegram.or.it.changed", L10n.argument(app.title))
        }
    }

    @MainActor
    static func setupDone(_ controller: HarnessController) -> Bool {
        return controller.paired && controller.hasModelKey && controller.isProvisioned
    }

    @MainActor
    static func signedOut(_ controller: HarnessController) -> Bool {
        return controller.signInEnded && !controller.hasModelKey
    }

    @MainActor
    static func finishing(_ controller: HarnessController) -> Bool {
        guard controller.bootsAfterSetup, setupDone(controller), let setup = controller.setup else { return false }
        return !setup.isFinished && !setup.isFailed
    }

    @MainActor
    static func showsReady(_ controller: HarnessController) -> Bool {
        return controller.showsReadyTip && controller.phase == .ready && (controller.setup == nil || controller.setup?.isFinished == true)
    }

    @MainActor
    static func showsRecommendations(_ controller: HarnessController) -> Bool {
        return setupDone(controller) && !showsReady(controller) && !UserDefaults.standard.bool(forKey: AddonPreferences.hiddenKey)
    }

    @MainActor
    static func statusColor(_ controller: HarnessController) -> NSColor {
        if controller.stopping || signedOut(controller) || controller.agentUpdateStep != nil {
            return SettingsTheme.tint(SettingsColors.amber)
        }
        let color = phaseColor(controller.phase)
        return controller.phase == .failed ? color : SettingsTheme.tint(color)
    }

    static func phaseColor(_ phase: HarnessPhase) -> NSColor {
        switch phase {
        case .ready: return SettingsColors.mint
        case .starting, .provisioning, .installingPlugin: return SettingsColors.amber
        case .failed: return SettingsColors.rose
        case .stopped, .notProvisioned: return gray
        }
    }

    @MainActor
    static func setupFailure(_ controller: HarnessController) -> String? {
        guard !controller.isProvisioned, controller.phase != .provisioning else { return nil }
        if controller.phase == .failed, !controller.detail.isEmpty {
            return plain(controller.detail)
        }
        if let setup = controller.setup, setup.isFailed {
            return plain(setup.failure ?? L10n.tr("homePage.setup.stopped"))
        }
        return controller.phase == .failed && controller.setup == nil ? L10n.tr("homePage.setup.couldn.t.start") : nil
    }

    private static func plain(_ reason: String) -> String {
        let prefix = "provisioning failed: "
        return reason.hasPrefix(prefix) ? String(reason.dropFirst(prefix.count)) : reason
    }
}

enum SetupTime {
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded()), 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func left(_ seconds: TimeInterval) -> String {
        if seconds < 50 {
            return L10n.tr("homePage.less.than.a.minute.left")
        }
        let minutes = Int((seconds / 60).rounded(.up))
        return minutes == 1 ? L10n.tr("homePage.about.a.minute.left") : L10n.tr("homePage.about.min.left", minutes)
    }
}
