import AppKit
import Foundation
import HarnessCore
import LoomCore
import LoomUI
import NeuralActivityViews
import Virtualization

@MainActor
final class HomeLoomPage: DictatorLoomPage {
    let screenID = "home"

    private static let readyExampleTexts: [String] = [
        L10n.tr("homePage.summarize.my.unread.chats"),
        L10n.tr("homePage.remind.me.tomorrow.at.9.to.call.anna"),
        L10n.tr("homePage.find.the.pdf.max.sent.me.last.week")
    ]

    private let controller: HarnessController
    let state: HomePageState
    let embedded: Bool
    private let openSection: @MainActor (Section, String?) -> Void
    private let invalidate: () -> Void
    private let confirmResetAgent: @MainActor (@MainActor @escaping () -> Void) -> Void
    private let confirmDisconnectTelegram: @MainActor (@MainActor @escaping () -> Void) -> Void

    private var activeTip: (tip: SettingsTip, number: Int)?
    private var heroBrainView: HomeHeroBrainView?
    private var desktopPreviewView: HomeDesktopPreviewMediaView?
    private var latestHeroBusy = false
    private var latestHeroReady = false
    private var latestHeroWorking = false

    var presentMenu: @MainActor ([DictatorLoomMenuItem]) -> Void
    var copyToPasteboard: @MainActor (String) -> Void
    var setOpensAtLogin: @MainActor (Bool) -> Void
    var setKeepsMacAwake: @MainActor (Bool) -> Void
    var setMenuBarOnly: @MainActor (Bool) -> Void
    var openDesktopWindow: @MainActor (NSView?) -> Void
    var startAgent: @MainActor () -> Void
    var stopAgent: @MainActor () -> Void
    var connectTelegram: @MainActor () -> Void
    var cancelPairing: @MainActor () -> Void
    var disconnectTelegram: @MainActor () -> Void
    var provisionThenStart: @MainActor () -> Void
    var resetAgent: @MainActor () -> Void
    var startBlockedAgent: @MainActor () -> Void
    var rebuildBlockedAgent: @MainActor () -> Void
    var dismissReadyTip: @MainActor (Bool) -> Void
    var dismissSetup: @MainActor () -> Void
    var retrySetup: @MainActor () -> Void
    var dismissCrashReports: @MainActor () -> Void
    var sendCrashReports: @MainActor () -> Void
    var retryBackgroundInstalls: @MainActor () -> Void
    var dismissIncident: @MainActor (UUID?) -> Void
    var switchToHarnessTelegram: @MainActor (TelegramApp, TelegramApp) -> Void
    var getTelegramForTeleharness: @MainActor () -> Void
    var installAddon: @MainActor (AddonItem) -> Void
    var snippetsProvider: @MainActor () -> AISetupSnippets

    init(
        controller: HarnessController,
        state: HomePageState = HomePageState(),
        embedded: Bool = false,
        openSection: @escaping @MainActor (Section, String?) -> Void = { _, _ in },
        invalidate: @escaping () -> Void,
        confirmResetAgent: @MainActor @escaping (@MainActor @escaping () -> Void) -> Void = HomeLoomPage.defaultConfirmResetAgent,
        confirmDisconnectTelegram: @MainActor @escaping (@MainActor @escaping () -> Void) -> Void = HomeLoomPage.defaultConfirmDisconnectTelegram
    ) {
        self.controller = controller
        self.state = state
        self.embedded = embedded
        self.openSection = openSection
        self.invalidate = invalidate
        self.confirmResetAgent = confirmResetAgent
        self.confirmDisconnectTelegram = confirmDisconnectTelegram

        self.presentMenu = { items in
            DictatorLoomMenu.present(items: items)
        }
        self.copyToPasteboard = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        self.setOpensAtLogin = { [weak controller] value in
            guard let controller else { return }
            AppPresence.setOpensAtLogin(value, controller)
        }
        self.setKeepsMacAwake = { [weak controller] value in
            guard let controller else { return }
            AppPresence.setKeepsMacAwake(value, controller)
        }
        self.setMenuBarOnly = { value in
            AppPresence.setMenuBarOnly(value)
        }
        self.openDesktopWindow = { source in
            DesktopWindowHost.show(from: source)
        }
        self.startAgent = { [weak controller] in
            controller?.start()
        }
        self.stopAgent = { [weak controller] in
            controller?.stop()
        }
        self.connectTelegram = { [weak controller] in
            controller?.connect()
        }
        self.cancelPairing = { [weak controller] in
            controller?.cancelPairing()
        }
        self.disconnectTelegram = { [weak controller] in
            controller?.disconnect()
        }
        self.provisionThenStart = { [weak controller] in
            controller?.provision(thenStart: true)
        }
        self.resetAgent = { [weak controller] in
            controller?.resetAgent()
        }
        self.startBlockedAgent = { [weak controller] in
            controller?.startBlockedAgent()
        }
        self.rebuildBlockedAgent = { [weak controller] in
            controller?.rebuildBlockedAgent()
        }
        self.dismissReadyTip = { [weak controller] openTelegram in
            controller?.dismissReadyTip(openTelegram: openTelegram)
        }
        self.dismissSetup = { [weak controller] in
            controller?.dismissSetup()
        }
        self.retrySetup = { [weak controller] in
            controller?.retrySetup()
        }
        self.dismissCrashReports = { [weak controller] in
            controller?.dismissCrashReports()
        }
        self.sendCrashReports = { [weak controller] in
            controller?.sendCrashReportsFromTelegram()
        }
        self.retryBackgroundInstalls = { [weak controller] in
            controller?.retryBackgroundInstalls()
        }
        self.dismissIncident = { [weak controller] id in
            controller?.dismissIncident(id)
        }
        self.switchToHarnessTelegram = { [weak controller] from, to in
            controller?.switchToHarnessTelegram(from: from, to: to)
        }
        self.getTelegramForTeleharness = { [weak controller] in
            controller?.getTelegramForTeleharness()
        }
        self.installAddon = { [weak controller] item in
            controller?.installAddon(item)
        }
        self.snippetsProvider = { AISetupSnippets.current }
    }

    func celebrateLink(in view: DictatorLoomPageView?) {
        DictatorHeroMotion.paired(in: view) { [weak self] in
            self?.heroBrainView?.spark()
        }
    }

    func celebrateReady(in view: DictatorLoomPageView?) {
        heroBrainView?.rejoice()
        DictatorHeroMotion.ready(in: view)
    }

    func makeMedia(name: String) -> NSView? {
        if name == "home-hero-brain" {
            let view = heroBrainView ?? HomeHeroBrainView(onBurst: { [weak self] in
                MainActor.assumeIsolated {
                    self?.showNextTip()
                }
            })
            heroBrainView = view
            view.update(busy: latestHeroBusy, ready: latestHeroReady, working: latestHeroWorking)
            return view
        }
        if name == "home-desktop-preview" {
            let view = desktopPreviewView ?? HomeDesktopPreviewMediaView()
            desktopPreviewView = view
            let machine = controller.desktopDetached ? nil : controller.displayMachine
            view.update(machine: machine)
            return view
        }
        return nil
    }

    func heroMoreMenuItems() -> [DictatorLoomMenuItem] {
        var items: [DictatorLoomMenuItem] = [
            DictatorLoomMenuItem(
                controller.isProvisioned ? L10n.tr("homePage.rebuild.the.agent.s.computer") : L10n.tr("homePage.set.up.the.agent.s.computer"),
                enabled: !controller.isBusy && !controller.isRunning
            ) { [weak self] in
                self?.provisionThenStart()
            },
            DictatorLoomMenuItem(
                L10n.tr("homePage.reset.agent.memory"),
                destructive: true,
                enabled: !controller.isRunning
            ) { [weak self] in
                guard let self else { return }
                self.confirmResetAgent { [weak self] in
                    self?.resetAgent()
                }
            }
        ]
        if controller.paired {
            items.append(
                DictatorLoomMenuItem(
                    L10n.tr("homePage.disconnect.from.telegram"),
                    destructive: true,
                    separatorBefore: true
                ) { [weak self] in
                    guard let self else { return }
                    self.confirmDisconnectTelegram { [weak self] in
                        self?.disconnectTelegram()
                    }
                }
            )
        }
        return items
    }

    func recommendedMoreMenuItems() -> [DictatorLoomMenuItem] {
        [
            DictatorLoomMenuItem(L10n.tr("homePage.see.all.in.plugins")) { [weak self] in
                guard let self else { return }
                self.controller.pluginsTab = "forYou"
                self.openSection(.plugins, nil)
            },
            DictatorLoomMenuItem(L10n.tr("homePage.hide.recommendations")) { [weak self] in
                UserDefaults.standard.set(true, forKey: AddonPreferences.hiddenKey)
                self?.invalidate()
            }
        ]
    }

    func calendarPreferenceMenuItems() -> [DictatorLoomMenuItem] {
        [
            DictatorLoomMenuItem(CoreL10n.tr("calendar.mac.useMac"), selected: !controller.preferGoogleCalendar) { [weak self] in
                self?.controller.selectGoogleCalendar(false)
                self?.invalidate()
            },
            DictatorLoomMenuItem(CoreL10n.tr("calendar.mac.useGoogle"), selected: controller.preferGoogleCalendar) { [weak self] in
                self?.controller.selectGoogleCalendar(true)
                self?.invalidate()
            }
        ]
    }

    func makeState() -> [String: Value] {
        state.ticks = false

        let finishing = HomeSettingsPage.finishing(controller)
        let done = HomeSettingsPage.setupDone(controller) && !finishing
        let hinted = done && SettingsMotion.enabled
        let isRehearsal = controller.rehearsal != nil

        // Hero
        let heroStatus = finishing ? L10n.tr("harnessController.starting.the.agent") : HomeSettingsPage.status(controller)
        let heroBusy = controller.isBusy || controller.stopping
        let heroReady = controller.phase == .ready && !controller.stopping
        let heroWorking = heroReady && controller.working
        latestHeroBusy = heroBusy
        latestHeroReady = heroReady
        latestHeroWorking = heroWorking
        heroBrainView?.update(busy: heroBusy, ready: heroReady, working: heroWorking)

        let heroStatusColor = Self.statusColorKind(controller)
        let heroAccessibility = L10n.tr("homePage.accessibility.status", heroStatus)
        let heroPrimary = buildHeroPrimary()

        // Tip
        let tipVisible = activeTip != nil
        let tipPosition = activeTip.map { L10n.tr("tips.position", L10n.argument($0.number), L10n.argument(SettingsTips.all.count)) } ?? ""
        let tipTitle = activeTip?.tip.title ?? ""
        let tipText = activeTip?.tip.text ?? ""

        // Telegram App Problem banner
        let hasTelegramProblem = controller.telegramAppProblem != nil
        let telegramProblemTitle = controller.telegramAppProblem.map(HomeSettingsPage.problemTitle) ?? ""
        let telegramProblemDetail = controller.telegramAppProblem.map(HomeSettingsPage.problemDetail) ?? ""
        let telegramProblemActionTitle: String
        if case .wrongBuildRunning(_, _?) = controller.telegramAppProblem {
            telegramProblemActionTitle = L10n.tr("homePage.quit.and.open.the.dictator.build")
        } else if controller.telegramAppProblem != nil {
            telegramProblemActionTitle = L10n.tr("homePage.get.telegram.for.dictator")
        } else {
            telegramProblemActionTitle = ""
        }

        // Lockdown banner
        let lockdown = controller.lockdown
        let lockdownSubtitle = lockdown
            ? ([L10n.tr("computerPage.turned.on.in.telegram.settings.privacy.and.security")] + LockdownPolicy.localizedDisabledSummary(remote: controller.isRemote).map { "–  \($0)" }).joined(separator: "\n")
            : ""

        // Main middle branch: Setup Journey vs Ready vs Progress
        var showJourney = false
        var setupCaption = ""
        var setupNote = ""
        var journeySteps: [Value] = []
        var journeyHasProgress = false
        var journeyProgress = 0.0
        var journeyActivity = ""
        var journeyStepRows: [Value] = []
        var setupHint = ""

        var showReady = false
        var readyExamples: [Value] = []

        var showProgress = false
        var progressIcon = ""
        var progressTitle = ""
        var progressSubtitle = ""
        var progressRunning = false
        var progressFailed = false
        var progressFinished = false
        var progressPercent = ""
        var progressFraction = 0.0
        var progressStepRows: [Value] = []
        var progressHint = ""

        if !done {
            showJourney = true
            let preparing = controller.phase == .provisioning && !finishing
            let returning = HomeSettingsPage.signedOut(controller) && controller.paired && controller.isProvisioned
            setupCaption = returning ? L10n.tr("homePage.bring.your.agent.back") : L10n.tr("homePage.set.up.your.agent")
            setupNote = returning ? L10n.tr("homePage.the.agent.is.paused.until.it.can.reach") : L10n.tr("homePage.dictator.runs.an.ai.agent.that.works.in")

            let hasModel = controller.hasModelKey
            let running = finishing || (preparing && !controller.isProvisioned) ? controller.setup : nil
            let now = controller.now
            let shown = running.map { Self.fraction($0, state, now) }

            let steps = [
                buildTelegramStep(),
                buildModelStep(),
                buildComputerStep(preparing: preparing, shown: shown)
            ]
            journeySteps = steps.enumerated().map { index, step in
                let railFilled = index > 0 && steps[index - 1].state == "done"
                return .record([
                    "id": .string(step.id),
                    "number": .string("\(index + 1)"),
                    "state": .string(step.state),
                    "railFilled": .bool(railFilled),
                    "title": .string(step.title),
                    "detail": .string(step.detail),
                    "accessoryKind": .string(step.accessoryKind),
                    "accessoryTitle": .string(step.accessoryTitle),
                    "accessoryEnabled": .bool(step.accessoryEnabled),
                    "event": .string(step.event)
                ])
            }

            if let setup = running {
                state.ticks = true
                journeyHasProgress = true
                journeyProgress = shown ?? 0
                journeyActivity = finishing ? L10n.tr("homePage.starting.the.agent") : Self.activity(setup)
                if state.showsSteps {
                    journeyStepRows = Self.stepRecords(setup, now) { item in
                        item.step == .start && !hasModel ? L10n.tr("homePage.needs.the.ai.from.step.2") : nil
                    }
                }
            }

            if finishing {
                setupHint = L10n.tr("homePage.almost.there.you.can.close.this.window.the")
            } else if preparing {
                setupHint = controller.paired && hasModel
                    ? L10n.tr("homePage.the.agent.starts.on.its.own.when.its")
                    : L10n.tr("homePage.do.steps.1.and.2.while.the.computer")
            }
        } else if HomeSettingsPage.showsReady(controller) {
            showReady = true
            if controller.setup?.isFinished == true {
                DispatchQueue.main.async { [weak controller] in
                    guard let controller, controller.setup?.isFinished == true else { return }
                    controller.dismissSetup()
                }
            }
            readyExamples = Self.readyExampleTexts.enumerated().map { index, text in
                .record([
                    "id": .string("example.\(index)"),
                    "text": .string("“\(text)”")
                ])
            }
        } else if let setup = controller.setup {
            showProgress = true
            let now = controller.now
            let running = !setup.isFinished && !setup.isFailed
            state.ticks = running
            if setup.isFinished, state.dismissFor != setup.startedAt {
                state.dismissFor = setup.startedAt
                let started = setup.startedAt
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak controller] in
                    guard let controller, controller.setup?.startedAt == started, controller.setup?.isFinished == true else { return }
                    controller.dismissSetup()
                }
            }
            progressRunning = running
            progressFailed = setup.isFailed
            progressFinished = setup.isFinished
            progressIcon = setup.isFailed ? "icon:exclamationmark.triangle.fill:rose" : setup.isFinished ? "icon:checkmark:mint" : "icon:shippingbox.fill:accent"
            progressTitle = setup.isFailed ? L10n.tr("homePage.setup.stopped") : setup.isFinished ? L10n.tr("homePage.the.agent.is.ready") : L10n.tr("homePage.setting.up.the.agent.s.computer")
            let waitsForModel = setup[.start].state == .active && !controller.hasModelKey && controller.phase != .installingPlugin && controller.phase != .starting
            let elapsed = SetupTime.clock(now.timeIntervalSince(setup.startedAt))
            if setup.isFinished, let finished = setup.finishedAt {
                progressSubtitle = L10n.tr("homePage.done.in", L10n.argument(SetupTime.clock(finished.timeIntervalSince(setup.startedAt))))
            } else if setup.isFailed {
                progressSubtitle = "\(elapsed) · \(setup.failure ?? "")"
            } else if waitsForModel {
                progressSubtitle = L10n.tr("homePage.elapsed.starts.as.soon.as.you.choose.a", L10n.argument(elapsed))
            } else {
                progressSubtitle = L10n.tr("homePage.elapsed", L10n.argument(elapsed), L10n.argument(SetupTime.left(setup.remaining(at: now))))
            }
            let shown = Self.fraction(setup, state, now)
            progressFraction = shown
            progressPercent = running ? Self.percent(shown) : ""
            if state.expanded {
                progressStepRows = Self.stepRecords(setup, now) { item in
                    guard item.step == .start else { return nil }
                    if waitsForModel {
                        return L10n.tr("homePage.waits.for.a.model")
                    }
                    return item.state == .pending && !controller.hasModelKey ? L10n.tr("homePage.needs.a.model") : nil
                }
            }
            if running {
                progressHint = controller.paired && controller.hasModelKey
                    ? L10n.tr("homePage.runs.in.the.background.you.can.close.this")
                    : L10n.tr("homePage.runs.in.the.background.connect.telegram.and.choose")
            }
        }

        // Crash reports
        let crashCount = controller.crashReports.count
        let hasCrashReports = crashCount > 0
        let crashTitle = crashCount == 1
            ? L10n.tr("homePage.dictator.quit.unexpectedly")
            : L10n.tr("homePage.dictator.quit.unexpectedly.times", crashCount)

        // Background installs
        let backgroundInstalls: [Value] = done ? controller.backgroundInstalls.map { install in
            if let failure = install.failure {
                let reason = CoreL10n.diagnostic(failure)
                let sentence = (reason.prefix(1).uppercased() + reason.dropFirst()) + ". " + L10n.tr("homePage.background.retries")
                return .record([
                    "id": .string(install.id),
                    "icon": .string("icon:exclamationmark.triangle.fill:amber"),
                    "title": .string(L10n.tr("homePage.background.failed", L10n.argument(install.name))),
                    "subtitle": .string(sentence),
                    "failed": .bool(true)
                ])
            }
            let title: String
            if let bytes = install.bytes, let total = install.total, total > 0 {
                title = L10n.tr("homePage.background.installing.of", L10n.argument(install.name), L10n.argument(Int(bytes / 1_000_000)), L10n.argument(Int(total / 1_000_000)))
            } else {
                title = L10n.tr("homePage.background.installing", L10n.argument(install.name))
            }
            return .record([
                "id": .string(install.id),
                "icon": .string("icon:arrow.down.circle:accent"),
                "title": .string(title),
                "subtitle": .string(install.detail + "\n" + L10n.tr("homePage.the.agent.already.answers.these.finish.in.the.background")),
                "failed": .bool(false)
            ])
        } : []

        // Incidents
        let hasIncidents = !controller.incidents.isEmpty
        let incidentsUnresolved = controller.incidents.contains { $0.resolved == nil }
        let incidentCount = controller.incidents.count
        let incidentsIcon = incidentsUnresolved ? "icon:exclamationmark.triangle.fill:amber" : "icon:checkmark.shield.fill:mint"
        let incidentsTitle = incidentsUnresolved
            ? L10n.tr("homePage.needs.attention")
            : (incidentCount == 1 ? L10n.tr("homePage.recovered.from.a.problem") : L10n.tr("homePage.recovered.from.problems", incidentCount))
        let incidentsSubtitle = incidentsUnresolved
            ? L10n.tr("homePage.something.went.wrong.with.the.agent")
            : L10n.tr("homePage.dictator.fixed.it.on.its.own")
        let incidentsBlockedActions: [Value] = incidentsUnresolved ? Self.blockedActionRecords(controller.blockedAgentActions) : []
        let incidentsRepairTitle = (incidentsUnresolved && controller.blockedAgentActions.isEmpty) ? (controller.agentRepair?.title ?? "") : ""
        let incidentsList: [Value] = (hasIncidents && (incidentsUnresolved || state.incidentsExpanded)) ? controller.incidents.prefix(5).map { incident in
            let title = incident.count > 1 ? "\(incident.title) ×\(incident.count)" : incident.title
            let detail = [incident.detail, HomeSettingsPage.incidentTime(incident)].filter { !$0.isEmpty }.joined(separator: "\n")
            return .record([
                "id": .string(incident.id.uuidString),
                "icon": .string(incident.resolved == nil ? "icon:exclamationmark:rose" : "icon:checkmark:mint"),
                "title": .string(title),
                "subtitle": .string(detail)
            ])
        } : []

        // Done-only Status / Stats
        let showStats = done
        let stats: [Value] = done ? buildStats() : []
        let footerNote = done
            ? L10n.tr("homePage.the.agent.runs.in.its.own.linux.vm", L10n.argument(controller.internet ? "" : L10n.tr("common.withoutNetwork")))
            : ""

        // Desktop preview
        let showDesktopPreview = done && controller.installedPlugins.contains(HarnessPlugins.desktopId) && controller.displayMachine != nil
        let desktopDetached = controller.desktopDetached
        let desktopPreviewTitle = desktopDetached
            ? L10n.tr("desktopPreviewRow.the.agent.s.desktop.is.open")
            : L10n.tr("desktopPreviewRow.the.agent.s.desktop.live")
        let desktopPreviewSubtitle = desktopDetached
            ? L10n.tr("desktopPreviewRow.it.is.showing.in.its.own.window.click")
            : L10n.tr("desktopPreviewRow.watch.what.the.agent.does.on.its.own")
        let desktopPreviewHeight = Int((208.0 * Double(HarnessPlugins.desktopHeight) / Double(HarnessPlugins.desktopWidth)).rounded())
        if showDesktopPreview {
            desktopPreviewView?.update(machine: desktopDetached ? nil : controller.displayMachine)
        } else {
            desktopPreviewView?.update(machine: nil)
        }

        // Preferences (Presence)
        let showPresence = done && !isRehearsal

        // Recommendations
        let showRecommendations = done && !isRehearsal && HomeSettingsPage.showsRecommendations(controller)
        let recommended = showRecommendations ? buildRecommendations() : RecommendedSnapshot.empty

        // AI Setup
        let showAISetup = !isRehearsal
        let aiSetupOpen = showAISetup && SettingsSections.isOpen("aiSetup", default: !done)
        let snippets = showAISetup ? snippetsProvider() : AISetupSnippets(executable: "")

        return [
            "heroStatus": .string(heroStatus),
            "heroBusy": .bool(heroBusy),
            "heroStatusColor": .string(heroStatusColor),
            "heroDone": .bool(done),
            "heroHinted": .bool(hinted),
            "heroAccessibility": .string(heroAccessibility),
            "heroPrimaryKind": .string(heroPrimary.kind),
            "heroPrimaryTitle": .string(heroPrimary.title),
            "heroPrimaryEnabled": .bool(heroPrimary.enabled),
            "heroBlockedActions": .list(heroPrimary.blocked),

            "tipVisible": .bool(tipVisible),
            "tipPosition": .string(tipPosition),
            "tipTitle": .string(tipTitle),
            "tipText": .string(tipText),

            "hasTelegramProblem": .bool(hasTelegramProblem),
            "telegramProblemTitle": .string(telegramProblemTitle),
            "telegramProblemDetail": .string(telegramProblemDetail),
            "telegramProblemActionTitle": .string(telegramProblemActionTitle),

            "lockdown": .bool(lockdown),
            "lockdownSubtitle": .string(lockdownSubtitle),

            "showJourney": .bool(showJourney),
            "setupCaption": .string(setupCaption),
            "setupNote": .string(setupNote),
            "journeySteps": .list(journeySteps),
            "journeyHasProgress": .bool(journeyHasProgress),
            "journeyProgress": .double(journeyProgress),
            "journeyActivity": .string(journeyActivity),
            "journeyShowSteps": .bool(state.showsSteps),
            "journeyStepRows": .list(journeyStepRows),
            "setupHint": .string(setupHint),

            "showReady": .bool(showReady),
            "readyExamples": .list(readyExamples),

            "showProgress": .bool(showProgress),
            "progressIcon": .string(progressIcon),
            "progressTitle": .string(progressTitle),
            "progressSubtitle": .string(progressSubtitle),
            "progressRunning": .bool(progressRunning),
            "progressFailed": .bool(progressFailed),
            "progressFinished": .bool(progressFinished),
            "progressPercent": .string(progressPercent),
            "progressFraction": .double(progressFraction),
            "progressExpanded": .bool(state.expanded),
            "progressStepRows": .list(progressStepRows),
            "progressCanRetry": .bool(!controller.isBusy),
            "progressHint": .string(progressHint),

            "hasCrashReports": .bool(hasCrashReports),
            "crashTitle": .string(crashTitle),

            "backgroundInstalls": .list(backgroundInstalls),

            "hasIncidents": .bool(hasIncidents),
            "incidentsUnresolved": .bool(incidentsUnresolved),
            "incidentsIcon": .string(incidentsIcon),
            "incidentsTitle": .string(incidentsTitle),
            "incidentsSubtitle": .string(incidentsSubtitle),
            "incidentsExpanded": .bool(state.incidentsExpanded),
            "incidentsBlockedActions": .list(incidentsBlockedActions),
            "incidentsRepairTitle": .string(incidentsRepairTitle),
            "incidents": .list(incidentsList),

            "showStats": .bool(showStats),
            "stats": .list(stats),
            "footerNote": .string(footerNote),

            "showDesktopPreview": .bool(showDesktopPreview),
            "desktopPreviewTitle": .string(desktopPreviewTitle),
            "desktopPreviewSubtitle": .string(desktopPreviewSubtitle),
            "desktopPreviewHeight": .int(desktopPreviewHeight),

            "isRehearsal": .bool(isRehearsal),
            "embedded": .bool(embedded),

            "showPresence": .bool(showPresence),
            "opensAtLogin": .bool(controller.opensAtLogin),
            "keepsMacAwake": .bool(controller.keepsMacAwake),
            "menuBarOnly": .bool(AppPresence.menuBarOnly),

            "showRecommendations": .bool(showRecommendations),
            "recommendedOpen": .bool(recommended.open),
            "recommendedHeaderSubtitle": .string(recommended.headerSubtitle),
            "profileChips": .list(recommended.chips),
            "hasSelectedProfiles": .bool(recommended.hasSelected),
            "allAddonsSetTitle": .string(recommended.allSetTitle),
            "visibleAddons": .list(recommended.addons),
            "hasMoreAddons": .bool(recommended.hasMore),
            "showMoreAddonsTitle": .string(recommended.showMoreTitle),
            "installAllTitle": .string(recommended.installAllTitle),

            "showAISetup": .bool(showAISetup),
            "aiSetupOpen": .bool(aiSetupOpen),
            "aiClaudeCode": .string(snippets.claudeCode),
            "aiDoctor": .string(snippets.doctor),
            "aiCopied": .string(state.copiedAISetup ?? "")
        ]
    }

    func handle(event: String, args: [Value]) {
        switch event {
        case "connect":
            connectTelegram()

        case "cancelPairing":
            cancelPairing()

        case "start":
            startAgent()

        case "stop":
            stopAgent()

        case "provisionThenStart":
            provisionThenStart()

        case "startBlockedAgent":
            startBlockedAgent()

        case "rebuildBlockedAgent":
            rebuildBlockedAgent()

        case "openHeroMoreMenu":
            presentMenu(heroMoreMenuItems())

        case "showNextTip":
            showNextTip()

        case "dismissTip":
            activeTip = nil
            invalidate()

        case "resolveTelegramProblem":
            if let problem = controller.telegramAppProblem {
                if case let .wrongBuildRunning(app, harness?) = problem {
                    switchToHarnessTelegram(app, harness)
                } else {
                    getTelegramForTeleharness()
                }
            }

        case "journeyAction":
            guard let action = stringArg(args.first) else { return }
            handleJourneyAction(action)

        case "toggleSetupSteps":
            state.showsSteps.toggle()
            invalidate()

        case "dismissReadyTip":
            let openTelegram = boolArg(args.first) ?? false
            dismissReadyTip(openTelegram)

        case "toggleProgressExpanded":
            state.expanded.toggle()
            invalidate()

        case "dismissSetup":
            SettingsDust.arm()
            dismissSetup()

        case "retrySetup":
            retrySetup()

        case "openActivity":
            openSection(.activity, nil)

        case "dismissCrashReports":
            SettingsDust.arm()
            dismissCrashReports()

        case "sendCrashReports":
            sendCrashReports()

        case "retryBackgroundInstalls":
            retryBackgroundInstalls()

        case "toggleIncidentsExpanded":
            state.incidentsExpanded.toggle()
            invalidate()

        case "dismissIncident":
            SettingsDust.arm()
            let raw = stringArg(args.first) ?? ""
            let id = raw.isEmpty ? nil : UUID(uuidString: raw)
            dismissIncident(id)

        case "runAgentRepair":
            controller.agentRepair?.run()

        case "openSection":
            guard let raw = stringArg(args.first), let section = Section(rawValue: raw) else { return }
            let focusRaw = args.count > 1 ? stringArg(args[1]) : nil
            let focus = (focusRaw?.isEmpty == false) ? focusRaw : nil
            openSection(section, focus)

        case "openDesktopWindow":
            let source = controller.desktopDetached ? nil : desktopPreviewView
            openDesktopWindow(source)

        case "setOpensAtLogin":
            let value = boolArg(args.first) ?? !controller.opensAtLogin
            setOpensAtLogin(value)
            invalidate()

        case "setKeepsMacAwake":
            let value = boolArg(args.first) ?? !controller.keepsMacAwake
            setKeepsMacAwake(value)
            invalidate()

        case "setMenuBarOnly":
            let value = boolArg(args.first) ?? !AppPresence.menuBarOnly
            setMenuBarOnly(value)
            invalidate()

        case "toggleRecommended":
            let defaults = UserDefaults.standard
            let selected = AddonPreferences.decode(defaults.string(forKey: AddonPreferences.profilesKey) ?? "")
            let openDefault = selected.isEmpty && defaults.bool(forKey: "addonProfilesSeeded")
            let open = SettingsSections.isOpen("home.recommended", default: openDefault)
            SettingsSections.set("home.recommended", !open)
            invalidate()

        case "openRecommendedMenu":
            presentMenu(recommendedMoreMenuItems())

        case "toggleProfile":
            guard let id = stringArg(args.first), AddonProfiles.profile(id) != nil else { return }
            let defaults = UserDefaults.standard
            var selected = AddonPreferences.decode(defaults.string(forKey: AddonPreferences.profilesKey) ?? "")
            if let index = selected.firstIndex(of: id) {
                selected.remove(at: index)
            } else {
                selected.append(id)
            }
            defaults.set(selected.joined(separator: ","), forKey: AddonPreferences.profilesKey)
            SettingsSections.set("home.recommended", true)
            invalidate()

        case "addonAction":
            guard let id = stringArg(args.first) else { return }
            let kind = args.count > 1 ? (stringArg(args[1]) ?? "") : ""
            handleAddonAction(id: id, kind: kind)

        case "openCalendarPreferenceMenu":
            presentMenu(calendarPreferenceMenuItems())

        case "toggleShowAllAddons":
            state.showAllAddons.toggle()
            invalidate()

        case "installAllAddons":
            let defaults = UserDefaults.standard
            let selected = AddonPreferences.decode(defaults.string(forKey: AddonPreferences.profilesKey) ?? "")
            let pending = AddonProfiles.picks(for: selected).compactMap(controller.addonItem).filter { !controller.isAddonInstalled($0) }
            let ready = pending.filter { !controller.addonNeedsSetup($0) && controller.addonBlocked($0) == nil && !controller.isAddonBusy($0) }
            ready.forEach(installAddon)
            invalidate()

        case "toggleAISetup":
            let finishing = HomeSettingsPage.finishing(controller)
            let done = HomeSettingsPage.setupDone(controller) && !finishing
            let open = SettingsSections.isOpen("aiSetup", default: !done)
            SettingsSections.set("aiSetup", !open)
            invalidate()

        case "copyAISetup":
            guard let id = stringArg(args.first) else { return }
            let snippets = snippetsProvider()
            let text: String?
            switch id {
            case "claude": text = snippets.claudeCode
            case "mcp": text = snippets.mcpServers
            case "doctor": text = snippets.doctor
            case "guide": text = snippets.guide
            default: text = nil
            }
            guard let text else { return }
            copyToPasteboard(text)
            state.copiedAISetup = id
            invalidate()

        default:
            break
        }
    }

    func reveal(_ focus: String) {
        switch focus {
        case "home.recommended":
            SettingsSections.set("home.recommended", true)
        case "home.aiSetup", "aiSetup":
            SettingsSections.set("aiSetup", true)
        default:
            break
        }
    }

    // MARK: - Helpers

    private func showNextTip() {
        activeTip = SettingsTips.next()
        invalidate()
    }

    private func handleJourneyAction(_ action: String) {
        switch action {
        case "connect":
            connectTelegram()
        case "cancelPairing":
            cancelPairing()
        case "resolveTelegramProblem":
            handle(event: "resolveTelegramProblem", args: [])
        case "chooseModel":
            openSection(.model, nil)
        case "signInAgain":
            guard let provider = LLMProviders.provider(id: controller.provider), provider.signIn else { return }
            state.signingIn = true
            state.signInError = nil
            invalidate()
            controller.useAccount(provider) { [weak self] message in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.state.signingIn = false
                    self.state.signInError = message
                    self.controller.refreshAccounts()
                    self.invalidate()
                }
            }
        case "provisionThenStart":
            provisionThenStart()
        default:
            break
        }
    }

    private func handleAddonAction(id: String, kind: String) {
        guard let item = controller.addonItem(id) else { return }
        if case let .service(plugin) = item {
            if let app = MacAppPlugin(rawValue: plugin.id) {
                let status = controller.macAppStatuses[app] ?? .disconnected
                if kind == "disconnect" || status == .connected {
                    controller.disconnectMacApp(app)
                } else if status == .denied {
                    controller.openMacAppPrivacy(app)
                } else {
                    controller.connectMacApp(app)
                }
                invalidate()
                return
            }
            if plugin.id == "maccalendar" {
                let status = controller.macCalendarStatus
                if kind == "disconnect" || status.connected {
                    controller.disconnectMacCalendar()
                } else if status.needsSettings {
                    controller.openCalendarPrivacySettings()
                } else {
                    controller.connectMacCalendar()
                }
                invalidate()
                return
            }
            if plugin.id == "googlecalendar" {
                if kind == "cancel" {
                    controller.cancelCalendarSignIn()
                } else if kind == "disconnect" || controller.calendarAccount != nil {
                    controller.disconnectCalendar()
                } else {
                    controller.connectCalendar()
                }
                invalidate()
                return
            }
        }
        if controller.addonNeedsSetup(item) {
            controller.pluginsTab = "forYou"
            openSection(.plugins, nil)
            return
        }
        installAddon(item)
        invalidate()
    }

    private struct HeroPrimaryState {
        let kind: String
        let title: String
        let enabled: Bool
        let blocked: [Value]
    }

    private func buildHeroPrimary() -> HeroPrimaryState {
        if !controller.paired {
            if controller.pairingRequested {
                return HeroPrimaryState(kind: "pairingRequested", title: "", enabled: true, blocked: [])
            }
            return HeroPrimaryState(kind: "connect", title: "", enabled: true, blocked: [])
        }
        if controller.stopping || controller.agentUpdateStep != nil {
            return HeroPrimaryState(kind: "spinner", title: controller.phaseTitle, enabled: true, blocked: [])
        }
        let blocked = controller.blockedAgentActions
        if !blocked.isEmpty {
            return HeroPrimaryState(kind: "blocked", title: "", enabled: true, blocked: Self.blockedActionRecords(blocked))
        }
        if controller.isRunning && controller.phase != .provisioning && controller.phase != .installingPlugin {
            return HeroPrimaryState(kind: "stop", title: "", enabled: true, blocked: [])
        }
        if !controller.isProvisioned {
            return HeroPrimaryState(kind: "setup", title: "", enabled: !controller.isBusy, blocked: [])
        }
        return HeroPrimaryState(kind: "start", title: "", enabled: controller.canStart, blocked: [])
    }

    private struct JourneyStepModel {
        let id: String
        let state: String
        let title: String
        let detail: String
        let accessoryKind: String
        let accessoryTitle: String
        let accessoryEnabled: Bool
        let event: String
    }

    private func buildTelegramStep() -> JourneyStepModel {
        let title = L10n.tr("homePage.connect.telegram")
        if controller.paired {
            return JourneyStepModel(
                id: "telegram",
                state: "done",
                title: title,
                detail: controller.telegramConnected ? L10n.tr("homePage.connected") : L10n.tr("homePage.allowed.waiting.for.telegram.to.open"),
                accessoryKind: "none",
                accessoryTitle: "",
                accessoryEnabled: true,
                event: ""
            )
        }
        if let problem = controller.telegramAppProblem {
            let buttonTitle: String
            if case .wrongBuildRunning(_, _?) = problem {
                buttonTitle = L10n.tr("homePage.switch.telegram")
            } else {
                buttonTitle = L10n.tr("homePage.get.telegram")
            }
            return JourneyStepModel(
                id: "telegram",
                state: "failed",
                title: title,
                detail: HomeSettingsPage.problemTitle(problem) + ".",
                accessoryKind: "primary",
                accessoryTitle: buttonTitle,
                accessoryEnabled: true,
                event: "resolveTelegramProblem"
            )
        }
        if controller.pairingRequested {
            return JourneyStepModel(
                id: "telegram",
                state: "working",
                title: title,
                detail: L10n.tr("homePage.telegram.is.asking.you.to.allow.dictator.accept"),
                accessoryKind: "secondary",
                accessoryTitle: L10n.tr("hUDLabView.cancel"),
                accessoryEnabled: true,
                event: "cancelPairing"
            )
        }
        let detail = controller.pairingDeclined
            ? L10n.tr("homePage.the.request.was.declined.in.telegram.connect.to")
            : L10n.tr("homePage.telegram.will.ask.you.to.allow.dictator")
        return JourneyStepModel(
            id: "telegram",
            state: "todo",
            title: title,
            detail: detail,
            accessoryKind: "primary",
            accessoryTitle: L10n.tr("homePage.connect"),
            accessoryEnabled: true,
            event: "connect"
        )
    }

    private func buildModelStep() -> JourneyStepModel {
        if controller.hasModelKey {
            state.signInError = nil
            let detail = [controller.providerTitle, controller.model].filter { !$0.isEmpty }.joined(separator: " · ")
            return JourneyStepModel(
                id: "model",
                state: "done",
                title: L10n.tr("homePage.choose.the.ai.it.thinks.with"),
                detail: detail,
                accessoryKind: "none",
                accessoryTitle: "",
                accessoryEnabled: true,
                event: ""
            )
        }
        guard HomeSettingsPage.signedOut(controller), let provider = LLMProviders.provider(id: controller.provider), provider.signIn else {
            return JourneyStepModel(
                id: "model",
                state: "todo",
                title: L10n.tr("homePage.choose.the.ai.it.thinks.with"),
                detail: L10n.tr("homePage.sign.in.with.chatgpt.or.use.an.api"),
                accessoryKind: "primary",
                accessoryTitle: L10n.tr("homePage.choose"),
                accessoryEnabled: true,
                event: "chooseModel"
            )
        }
        let title = L10n.tr("homePage.sign.in.to.chatgpt.again")
        if state.signingIn {
            return JourneyStepModel(
                id: "model",
                state: "working",
                title: title,
                detail: L10n.tr("homePage.finish.the.sign.in.in.your.browser"),
                accessoryKind: "spinner",
                accessoryTitle: "",
                accessoryEnabled: true,
                event: ""
            )
        }
        let who = controller.accounts.first { $0.provider.id == provider.id }?.detail.map { " (\($0))" } ?? ""
        let detail = state.signInError ?? L10n.tr("homePage.this.mac.is.no.longer.signed.in.to", L10n.argument(who))
        return JourneyStepModel(
            id: "model",
            state: "failed",
            title: title,
            detail: detail,
            accessoryKind: "primary",
            accessoryTitle: L10n.tr("homePage.sign.in"),
            accessoryEnabled: true,
            event: "signInAgain"
        )
    }

    private func buildComputerStep(preparing: Bool, shown: Double?) -> JourneyStepModel {
        let title = L10n.tr("homePage.prepare.the.agent.s.computer")
        if controller.isProvisioned {
            return JourneyStepModel(
                id: "computer",
                state: "done",
                title: title,
                detail: L10n.tr("dictationOnboardingView.ready"),
                accessoryKind: "none",
                accessoryTitle: "",
                accessoryEnabled: true,
                event: ""
            )
        }
        if preparing {
            return JourneyStepModel(
                id: "computer",
                state: "working",
                title: title,
                detail: computerDetail(preparing: preparing),
                accessoryKind: "text",
                accessoryTitle: Self.percent(shown ?? controller.progress ?? 0),
                accessoryEnabled: true,
                event: ""
            )
        }
        if controller.checkingNetwork {
            return JourneyStepModel(
                id: "computer",
                state: "working",
                title: title,
                detail: L10n.tr("homePage.checking.the.network.first"),
                accessoryKind: "spinner",
                accessoryTitle: "",
                accessoryEnabled: true,
                event: ""
            )
        }
        if HomeSettingsPage.setupFailure(controller) != nil {
            return JourneyStepModel(
                id: "computer",
                state: "failed",
                title: title,
                detail: computerDetail(preparing: preparing),
                accessoryKind: "primary",
                accessoryTitle: L10n.tr("homePage.try.again"),
                accessoryEnabled: !controller.isBusy,
                event: "provisionThenStart"
            )
        }
        return JourneyStepModel(
            id: "computer",
            state: "todo",
            title: title,
            detail: computerDetail(preparing: preparing),
            accessoryKind: "primary",
            accessoryTitle: controller.setupBlocked == nil ? L10n.tr("desktopView.start") : L10n.tr("harnessController.start.anyway"),
            accessoryEnabled: !controller.isBusy,
            event: "provisionThenStart"
        )
    }

    private func computerDetail(preparing: Bool) -> String {
        if controller.isProvisioned {
            return L10n.tr("dictationOnboardingView.ready")
        }
        if let reason = HomeSettingsPage.setupFailure(controller) {
            let retries = controller.setup?.isFailed == true && controller.retriesSetupOnItsOwn
            return reason.prefix(1).uppercased() + reason.dropFirst() + (retries ? L10n.tr("homePage.dictator.tries.again.on.its.own.in.a") : "")
        }
        if preparing, let setup = controller.setup {
            return L10n.tr("homePage.getting.ready.in.the.background", L10n.argument(SetupTime.left(setup.remaining(at: controller.now))))
        }
        if let blocked = controller.setupBlocked {
            return blocked
        }
        return L10n.tr("homePage.a.private.linux.computer.just.for.the.agent", L10n.argument(SetupProgress.goldenMinutes))
    }

    private func buildStats() -> [Value] {
        let telegram = controller.telegramConnected
            ? L10n.tr("homePage.connected")
            : controller.telegramAppProblem.map(HomeSettingsPage.problemSummary) ?? (controller.paired ? L10n.tr("homePage.waiting.for.the.app") : L10n.tr("homePage.not.connected"))
        let requests = controller.dailyLimit > 0
            ? L10n.tr("homePage.of", L10n.argument(controller.requestsToday), L10n.argument(controller.dailyLimit))
            : "\(controller.requestsToday)"
        let memories = controller.memories.isEmpty
            ? L10n.tr("homePage.nothing.yet")
            : "\(controller.memories.count) \(controller.memories.count == 1 ? "memory" : "memories")"
        let secrets = controller.secretRequests.isEmpty
            ? (controller.secretNames.isEmpty ? L10n.tr("homePage.none") : L10n.tr("homePage.saved", controller.secretNames.count))
            : L10n.tr("homePage.requested", controller.secretRequests.count)
        let requestsFraction = controller.dailyLimit > 0 ? min(1.0, Double(controller.requestsToday) / Double(controller.dailyLimit)) : 0.0

        let rows: [(id: String, icon: String, title: String, value: String, section: Section, focus: String, hasMeter: Bool, meterFraction: Double)] = [
            ("statTelegram", "icon:paperplane.fill:telegram", "Telegram", telegram, .telegram, "telegram.access", false, 0.0),
            ("statModel", "icon:cpu.fill:mint", controller.hasModelKey ? controller.providerTitle : L10n.tr("homePage.model"), controller.hasModelKey ? controller.model : L10n.tr("homePage.not.chosen.yet"), .model, "model.model", false, 0.0),
            ("statRequests", "icon:gauge.with.dots.needle.67percent:amber", L10n.tr("homePage.requests.today"), requests, .model, "model.dailyLimit", controller.dailyLimit > 0, requestsFraction),
            ("statPlugins", "icon:puzzlepiece.extension.fill:violet", L10n.tr("homePage.plugins"), HomeSettingsPage.pluginsSummary(controller), .plugins, "", false, 0.0),
            ("statMemory", "icon:brain.head.profile.fill:memory", L10n.tr("computerPage.memory"), memories, .memory, "memory.list", false, 0.0),
            ("statSecrets", "icon:key.fill:amber", L10n.tr("homePage.secrets"), secrets, .secrets, controller.secretRequests.isEmpty ? "secrets.add" : "secrets.requests", false, 0.0)
        ]

        return rows.map { row in
            .record([
                "id": .string(row.id),
                "icon": .string(row.icon),
                "title": .string(row.title),
                "value": .string(row.value),
                "section": .string(row.section.rawValue),
                "focus": .string(row.focus),
                "hasMeter": .bool(row.hasMeter),
                "meterFraction": .double(row.meterFraction)
            ])
        }
    }

    private struct RecommendedSnapshot {
        let open: Bool
        let headerSubtitle: String
        let chips: [Value]
        let hasSelected: Bool
        let allSetTitle: String
        let addons: [Value]
        let hasMore: Bool
        let showMoreTitle: String
        let installAllTitle: String

        static let empty = RecommendedSnapshot(
            open: false,
            headerSubtitle: "",
            chips: [],
            hasSelected: false,
            allSetTitle: "",
            addons: [],
            hasMore: false,
            showMoreTitle: "",
            installAllTitle: ""
        )
    }

    private func buildRecommendations() -> RecommendedSnapshot {
        if state.detects {
            state.detects = false
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.state.detect(self.controller)
                self.invalidate()
            }
        }
        let defaults = UserDefaults.standard
        let stored = defaults.string(forKey: AddonPreferences.profilesKey) ?? ""
        let selected = AddonPreferences.decode(stored)
        let openDefault = selected.isEmpty && defaults.bool(forKey: "addonProfilesSeeded")
        let open = SettingsSections.isOpen("home.recommended", default: openDefault)

        let subtitle: String
        let found = selected.compactMap { state.detected[$0] }
        if selected.isEmpty {
            subtitle = L10n.tr("homePage.what.do.you.do.pick.one.or.more")
        } else if !found.isEmpty, stored == selected.joined(separator: ",") {
            subtitle = L10n.tr("homePage.picked.for.your.work.found.on.this.mac", L10n.argument(ListFormatter.localizedString(byJoining: found)))
        } else {
            subtitle = L10n.tr("homePage.picked.for.your.work.change.it.anytime")
        }

        let chips: [Value] = open ? AddonProfiles.all.map { profile in
            .record([
                "id": .string(profile.id),
                "title": .string(profile.title),
                "symbol": .string(profile.symbol),
                "selected": .bool(selected.contains(profile.id))
            ])
        } : []

        var summary: String?
        var allSetTitle = ""
        var addons: [Value] = []
        var hasMore = false
        var showMoreTitle = ""
        var installAllTitle = ""

        if !selected.isEmpty {
            let pending = AddonProfiles.picks(for: selected).compactMap(controller.addonItem).filter { !controller.isAddonInstalled($0) }
            if !open {
                let work = ListFormatter.localizedString(byJoining: AddonProfiles.all.filter { selected.contains($0.id) }.map(\.title))
                summary = pending.isEmpty
                    ? L10n.tr("homePage.everything.for.is.set.up", L10n.argument(work))
                    : L10n.tr("home.plugins.forWork", pending.count, work)
            } else if pending.isEmpty {
                allSetTitle = L10n.tr("homePage.everything.for.is.set.up.543", L10n.argument(selected.count == 1 ? L10n.tr("common.work.singular") : L10n.tr("common.work.plural")))
            } else {
                let visible = state.showAllAddons ? pending : Array(pending.prefix(4))
                addons = visible.map(buildAddonRecord)
                let ready = pending.filter { !controller.addonNeedsSetup($0) && controller.addonBlocked($0) == nil && !controller.isAddonBusy($0) }
                if pending.count > 4 {
                    hasMore = true
                    showMoreTitle = state.showAllAddons ? L10n.tr("homePage.show.less") : L10n.tr("homePage.show.more", pending.count - 4)
                }
                if ready.count > 1 {
                    installAllTitle = L10n.tr("homePage.install.all", L10n.argument(ready.count))
                }
            }
        }

        let headerSubtitle = open ? subtitle : (summary ?? subtitle)
        return RecommendedSnapshot(
            open: open,
            headerSubtitle: headerSubtitle,
            chips: chips,
            hasSelected: !selected.isEmpty,
            allSetTitle: allSetTitle,
            addons: addons,
            hasMore: hasMore,
            showMoreTitle: showMoreTitle,
            installAllTitle: installAllTitle
        )
    }

    private func buildAddonRecord(_ item: AddonItem) -> Value {
        let icon = Self.brandIcon(for: item)
        if case let .service(plugin) = item {
            if let app = MacAppPlugin(rawValue: plugin.id) {
                let status = controller.macAppStatuses[app] ?? .disconnected
                let pending = controller.pendingMacApps.contains(app)
                let subtitle = status == .denied
                    ? CoreL10n.tr("macApp.denied", app.name)
                    : status == .connected
                        ? CoreL10n.tr("macApp.connected", app.name)
                        : plugin.localizedSummary
                let accessoryKind: String
                let actionTitle: String
                if pending {
                    accessoryKind = "spinner"
                    actionTitle = ""
                } else if status == .connected {
                    accessoryKind = "destructive"
                    actionTitle = L10n.tr("homePage.disconnect")
                } else if status == .denied {
                    accessoryKind = "secondary"
                    actionTitle = CoreL10n.tr("calendar.mac.privacy")
                } else {
                    accessoryKind = "primary"
                    actionTitle = L10n.tr("homePage.connect")
                }
                return .record([
                    "id": .string(plugin.id),
                    "icon": .string(icon),
                    "title": .string(plugin.localizedName),
                    "subtitle": .string(subtitle),
                    "accessoryKind": .string(accessoryKind),
                    "actionTitle": .string(actionTitle),
                    "actionEnabled": .bool(true),
                    "pickerTitle": .string("")
                ])
            }
            if plugin.id == "maccalendar" {
                let status = controller.macCalendarStatus
                let accessoryKind: String
                let actionTitle: String
                if controller.macCalendarPending {
                    accessoryKind = "spinner"
                    actionTitle = ""
                } else if status.connected {
                    accessoryKind = "destructive"
                    actionTitle = L10n.tr("homePage.disconnect")
                } else if status.needsSettings {
                    accessoryKind = "secondary"
                    actionTitle = CoreL10n.tr("calendar.mac.privacy")
                } else {
                    accessoryKind = "primary"
                    actionTitle = L10n.tr("homePage.connect")
                }
                return .record([
                    "id": .string(plugin.id),
                    "icon": .string(icon),
                    "title": .string(plugin.localizedName),
                    "subtitle": .string(status.detail),
                    "accessoryKind": .string(accessoryKind),
                    "actionTitle": .string(actionTitle),
                    "actionEnabled": .bool(true),
                    "pickerTitle": .string("")
                ])
            }
            if plugin.id == "googlecalendar" {
                let subtitle: String
                let accessoryKind: String
                let actionTitle: String
                let pickerTitle: String
                if let account = controller.calendarAccount {
                    subtitle = L10n.tr("settingsWindow.connected.as", L10n.argument(account))
                    actionTitle = L10n.tr("homePage.disconnect")
                    if controller.macCalendarStatus.connected {
                        accessoryKind = "calendarConnected"
                        pickerTitle = controller.preferGoogleCalendar ? CoreL10n.tr("calendar.mac.useGoogle") : CoreL10n.tr("calendar.mac.useMac")
                    } else {
                        accessoryKind = "destructive"
                        pickerTitle = ""
                    }
                } else if controller.calendarSigningIn {
                    subtitle = L10n.tr("pluginsPage.finish.signing.in.with.google.in.your.browser")
                    accessoryKind = "spinnerCancel"
                    actionTitle = ""
                    pickerTitle = ""
                } else {
                    subtitle = controller.calendarError ?? plugin.localizedSummary
                    accessoryKind = "primary"
                    actionTitle = L10n.tr("homePage.connect")
                    pickerTitle = ""
                }
                return .record([
                    "id": .string(plugin.id),
                    "icon": .string(icon),
                    "title": .string(plugin.localizedName),
                    "subtitle": .string(subtitle),
                    "accessoryKind": .string(accessoryKind),
                    "actionTitle": .string(actionTitle),
                    "actionEnabled": .bool(true),
                    "pickerTitle": .string(pickerTitle)
                ])
            }
        }

        let installed = controller.isAddonInstalled(item)
        let busy = controller.isAddonBusy(item)
        let needsSetup = controller.addonNeedsSetup(item)
        let blocked = controller.addonBlocked(item)
        var isApp = false
        var subtitle = "\(item.place.title) · \(item.summary)"
        if case let .app(server) = item {
            isApp = true
            if let error = server.environmentIssue?.localizedMessage ?? controller.mcpErrors[server.id] {
                subtitle = error
            } else if !installed, !server.isRemote {
                subtitle += "\n" + server.launchDescription
            }
        }
        let accessoryKind: String
        let actionTitle: String
        let actionEnabled: Bool
        if installed {
            accessoryKind = "checkmark"
            actionTitle = ""
            actionEnabled = true
        } else if busy {
            accessoryKind = "spinner"
            actionTitle = ""
            actionEnabled = true
        } else if needsSetup {
            accessoryKind = "secondary"
            actionTitle = L10n.tr("homePage.set.up")
            actionEnabled = true
        } else {
            accessoryKind = "secondary"
            actionTitle = isApp ? L10n.tr("homePage.connect") : L10n.tr("computerPage.install")
            actionEnabled = blocked == nil
        }
        return .record([
            "id": .string(item.id),
            "icon": .string(icon),
            "title": .string(item.name),
            "subtitle": .string(subtitle),
            "accessoryKind": .string(accessoryKind),
            "actionTitle": .string(actionTitle),
            "actionEnabled": .bool(actionEnabled),
            "pickerTitle": .string("")
        ])
    }

    private static func brandIcon(for item: AddonItem) -> String {
        let style = item.style
        let tintName: String
        switch item {
        case .vm:
            tintName = "violet"
        case let .service(plugin):
            switch ServiceStyle.of(plugin).category {
            case .everyday: tintName = "accent"
            case .productivity, .developer, .custom: tintName = "violet"
            case .social: tintName = "amber"
            }
        case .app:
            tintName = "violet"
        }
        return "brand:\(item.id):\(style.symbol):\(tintName)"
    }

    private static func statusColorKind(_ controller: HarnessController) -> String {
        if controller.stopping || HomeSettingsPage.signedOut(controller) || controller.agentUpdateStep != nil {
            return "amber"
        }
        switch controller.phase {
        case .ready: return "mint"
        case .starting, .provisioning, .installingPlugin: return "amber"
        case .failed: return "rose"
        case .stopped, .notProvisioned: return "gray"
        }
    }

    private static func blockedActionRecords(_ actions: [BlockedAgentAction]) -> [Value] {
        actions.map { action in
            switch action {
            case .startAnyway:
                return .record([
                    "id": .string("startAnyway"),
                    "kind": .string("startAnyway"),
                    "title": .string(L10n.tr("homePage.start.anyway"))
                ])
            case .rebuild:
                return .record([
                    "id": .string("rebuild"),
                    "kind": .string("rebuild"),
                    "title": .string(L10n.tr("computerPage.rebuild.vm"))
                ])
            }
        }
    }

    private static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)))
    }

    private static func activity(_ setup: SetupProgress) -> String {
        guard let item = setup.items.first(where: { $0.state == .active }) else { return "" }
        return item.detail.isEmpty ? item.title : "\(item.title) · \(item.detail)"
    }

    private static func fraction(_ setup: SetupProgress, _ state: HomePageState, _ now: Date) -> Double {
        if setup.isFinished {
            return 1
        }
        if state.shownFor != setup.startedAt {
            state.shownFor = setup.startedAt
            state.shown = 0
        }
        state.shown = max(state.shown, setup.fraction(at: now))
        return state.shown
    }

    private static func stepRecords(_ setup: SetupProgress, _ now: Date, note: (SetupProgress.Item) -> String?) -> [Value] {
        setup.visibleSteps.map { item in
            let detail = note(item) ?? (item.detail.isEmpty ? "" : item.detail)
            let timed = item.state == .active || item.state == .done || item.state == .failed
            let duration = timed ? (item.duration(at: now).map(SetupTime.clock) ?? "") : ""
            let icon: String
            switch item.state {
            case .done: icon = "icon:checkmark:mint"
            case .active: icon = "icon:\(item.step.symbol):accent"
            case .failed: icon = "icon:exclamationmark:amber"
            case .skipped: icon = "icon:minus:gray"
            case .pending: icon = "icon:\(item.step.symbol):gray"
            }
            let running = item.state == .active
            let fraction = running ? (item.fraction.flatMap { $0 > 0 ? min($0, 1) : nil } ?? 0.0) : 0.0
            return .record([
                "id": .string(item.step.rawValue),
                "icon": .string(icon),
                "title": .string(item.title),
                "subtitle": .string(detail),
                "duration": .string(duration),
                "running": .bool(running),
                "fraction": .double(fraction)
            ])
        }
    }

    private func boolArg(_ value: Value?) -> Bool? {
        if case let .bool(flag) = value { return flag }
        return nil
    }

    private func stringArg(_ value: Value?) -> String? {
        if case let .string(text) = value { return text }
        return nil
    }

    static func defaultConfirmResetAgent(_ accept: @MainActor @escaping () -> Void) {
        SettingsAlert.confirm(
            L10n.tr("homePage.reset.the.agent.s.memory"),
            L10n.tr("homePage.the.agent.s.disk.and.chat.sessions.are"),
            ok: L10n.tr("hUDLabView.reset"),
            destructive: true,
            accept
        )
    }

    static func defaultConfirmDisconnectTelegram(_ accept: @MainActor @escaping () -> Void) {
        SettingsAlert.confirm(
            L10n.tr("homePage.disconnect.from.telegram.473"),
            L10n.tr("homePage.the.agent.stops.answering.in.telegram.until.you"),
            ok: L10n.tr("homePage.disconnect"),
            destructive: true,
            accept
        )
    }
}

@MainActor
final class HomeHeroBrainView: NSView {
    private let onBurst: () -> Void
    private let iconView = NSImageView()
    private let nameMotion = DictatorHomeNameMotion()
    private var mind: ChatNeuralActivityView?
    private var busy = false
    private var ready = false
    private var working = false
    private(set) var lifted = false
    private var occlusionObserver: NSObjectProtocol?

    override var isFlipped: Bool { true }

    init(onBurst: @escaping () -> Void) {
        self.onBurst = onBurst
        super.init(frame: NSRect(x: 0, y: 0, width: 116, height: 116))
        wantsLayer = true
        layer?.masksToBounds = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.frame = NSRect(x: 20, y: 20, width: 76, height: 76)
        addSubview(iconView)
        refreshIcon()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
    }

    override func layout() {
        super.layout()
        iconView.frame.origin = CGPoint(x: bounds.midX - 38, y: bounds.midY - 38)
        seatMind()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            play(false)
            nameMotion.stop()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
            self.occlusionObserver = nil
        }
        if let window {
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncVisibility()
                }
            }
        }
        syncMind()
    }

    func update(busy: Bool, ready: Bool, working: Bool) {
        let started = ready && !self.ready || working && !self.working
        self.busy = busy
        self.ready = ready
        self.working = working
        refreshIcon()
        syncMind()
        if started { spark() }
    }

    func spark() {
        guard isWindowVisible, SettingsMotion.enabled else { return }
        mind?.excite()
        mind?.layer?.settingsPop(from: 1.12, stiffness: 260, damping: 14)
    }

    func rejoice() {
        guard isWindowVisible, SettingsMotion.enabled else { return }
        spark()
        mind?.layer?.settingsPop(from: 1.3, stiffness: 200, damping: 11)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.isWindowVisible else { return }
            self.mind?.excite()
        }
    }

    private func refreshIcon() {
        if let cg = SettingsTheme.appIcon {
            iconView.image = NSImage(cgImage: cg, size: NSSize(width: 76, height: 76))
        } else {
            iconView.image = NSApp.applicationIconImage
        }
    }

    private var isWindowVisible: Bool {
        window?.occlusionState.contains(.visible) == true
    }

    private func syncVisibility() {
        mind?.isHidden = !isWindowVisible
    }

    private func syncMind() {
        let shouldShowMind = SettingsMotion.enabled && window != nil
        iconView.isHidden = shouldShowMind
        guard shouldShowMind else {
            play(false)
            nameMotion.stop()
            mind?.removeFromSuperview()
            mind = nil
            lifted = false
            return
        }
        let view = mind ?? ChatNeuralActivityView(frame: bounds)
        view.color = SettingsTheme.palette.accent
        view.isQuiet = !(working || busy)
        view.isHidden = !isWindowVisible
        let fresh = mind == nil
        if fresh {
            view.cloudSide = 116
            view.isInteractive = true
            view.interactionChanged = { [weak self] active in self?.play(active) }
            view.burst = { [weak self] in
                guard let self else { return }
                self.nameMotion.bang()
                if !self.showTipCard() {
                    self.onBurst()
                }
            }
            addSubview(view)
            mind = view
            seatMind()
        }
        updateMindLevel(duration: fresh ? 0 : 0.5)
    }

    private func seatMind() {
        guard let mind else { return }
        if lifted, let host = window?.contentView {
            mind.frame = host.bounds
            let center = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil)
            mind.stretch(to: host.bounds, cloudCenter: mind.convert(center, from: nil))
        } else {
            mind.stretch(to: bounds, cloudCenter: nil)
        }
    }

    func play(_ active: Bool) {
        guard let mind, lifted != active else { return }
        let host = window?.contentView
        guard !active || host != nil else { return }
        lifted = active
        if active {
            let ancestors = sequence(first: self as NSView) { $0.superview }
            if let loom = ancestors.lazy.compactMap({ $0 as? LoomView }).first {
                nameMotion.begin(in: loom) { [weak mind] in mind?.reached }
            }
        } else {
            nameMotion.end()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if active, let host {
            host.addSubview(mind)
            mind.autoresizingMask = []
            mind.layer?.zPosition = 1
        } else {
            addSubview(mind)
            mind.autoresizingMask = [.width, .height]
            mind.layer?.zPosition = 0
        }
        seatMind()
        CATransaction.commit()
        updateMindLevel(duration: active ? 0.18 : 0.6)
    }

    var mindView: ChatNeuralActivityView? { mind }

    @discardableResult
    func showTipCard() -> Bool {
        guard let mind, let window, window.occlusionState.contains(.visible), let host = window.contentView else { return false }
        let point = host.convert(mind.reached ?? mind.convert(NSPoint(x: mind.bounds.midX, y: mind.bounds.midY), to: nil), from: nil)
        let start = NSPoint(x: min(max(point.x, host.bounds.minX), host.bounds.maxX), y: min(max(point.y, host.bounds.minY), host.bounds.maxY))
        let next = SettingsTips.next()
        SettingsTipCard.show(next.tip, number: next.number, total: SettingsTips.all.count, in: host, from: start)
        return true
    }

    private func updateMindLevel(duration: Double) {
        guard let layer = mind?.layer else { return }
        let level: Float = lifted || ready ? 1 : busy ? 0.72 : 0.42
        guard layer.opacity != level else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if duration > 0, isWindowVisible {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
            fade.toValue = level
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "level")
        }
        layer.opacity = level
        CATransaction.commit()
    }
}

@MainActor
private final class HomeDesktopPreviewMediaView: NSView {
    private let glyph = NSImageView()
    private var display: DesktopMachineView?
    private weak var machine: VZVirtualMachine?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        let config = NSImage.SymbolConfiguration(pointSize: 22, weight: .light)
            .applying(.init(paletteColors: [NSColor.white.withAlphaComponent(0.5)]))
        glyph.image = NSImage(systemSymbolName: "display", accessibilityDescription: nil)?.withSymbolConfiguration(config)
        glyph.imageScaling = .scaleNone
        addSubview(glyph)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        glyph.frame = bounds
        display?.frame = bounds
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        attach()
    }

    func update(machine: VZVirtualMachine?) {
        self.machine = machine
        attach()
    }

    private func attach() {
        guard window != nil, let machine else {
            display?.release()
            display?.virtualMachine = nil
            display?.removeFromSuperview()
            display = nil
            return
        }
        if display == nil {
            let view = DesktopMachineView(frame: bounds)
            view.passive = true
            view.automaticallyReconfiguresDisplay = false
            view.autoresizingMask = [.width, .height]
            addSubview(view)
            display = view
        }
        if display?.virtualMachine !== machine {
            display?.virtualMachine = machine
        }
    }
}
