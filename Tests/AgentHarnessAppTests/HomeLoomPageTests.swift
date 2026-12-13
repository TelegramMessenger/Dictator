import AppKit
import NeuralActivityViews
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp
@testable import HarnessCore

@MainActor
final class HomeLoomPageTests: XCTestCase {
    func testHeroKeepsThePreLoomStageAndBrainGeometry() throws {
        let controller = HarnessController.preview(SettingsPagesTests.states[2].1)
        let page = HomeLoomPage(controller: controller, state: HomePageState(), openSection: { _, _ in }, invalidate: {})
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 760, 680))
        let loom = view.loomView
        loom.updateNow()
        func frame(_ id: String) throws -> CGRect {
            loom.absoluteFrame(try XCTUnwrap(loom.element(id: id)))
        }
        let stage = try frame("home-hero")
        let brain = try frame("home-hero-brain")
        XCTAssertEqual(stage.minY, 14, accuracy: 0.5)
        XCTAssertEqual(stage.height, 124, accuracy: 0.5)
        XCTAssertEqual(brain.size, CGSize(width: 116, height: 116))
        XCTAssertEqual(brain.midX - stage.minX, 62, accuracy: 0.5)
        XCTAssertEqual(brain.midY, stage.midY, accuracy: 0.5)
        XCTAssertEqual(try frame("home-hero-title").minX - stage.minX, 118, accuracy: 0.5)
        XCTAssertEqual(stage.maxX - (try frame("hero-more")).maxX, 16, accuracy: 0.5)
    }

    func testBrainKeepsItsOnscreenCenterWhenItsCanvasExpands() throws {
        guard SettingsMotion.enabled else { throw XCTSkip("Reduce Motion is on") }
        let page = HomeLoomPage(controller: HarnessController.preview(), state: HomePageState(), openSection: { _, _ in }, invalidate: {})
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 760, 680))
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        view.loomView.updateNow()
        let brain = try XCTUnwrap(page.makeMedia(name: "home-hero-brain"))
        let neuralView = try XCTUnwrap(brain.subviews.compactMap { $0 as? ChatNeuralActivityView }.first)
        let center = neuralView.convert(CGPoint(x: neuralView.bounds.midX, y: neuralView.bounds.midY), to: view)
        XCTAssertLessThan(center.y, 100)

        neuralView.interactionChanged?(true)
        let cloudCenter = try XCTUnwrap(neuralView.cloudCenter)
        let playingCenter = neuralView.convert(cloudCenter, to: view)
        XCTAssertEqual(playingCenter.x, center.x, accuracy: 0.5)
        XCTAssertEqual(playingCenter.y, center.y, accuracy: 0.5)
        XCTAssertEqual(neuralView.bounds.size, view.bounds.size)

        neuralView.interactionChanged?(false)
        XCTAssertNil(neuralView.cloudCenter)
        XCTAssertEqual(neuralView.convert(CGPoint(x: neuralView.bounds.midX, y: neuralView.bounds.midY), to: view), center)
    }

    private var savedProfiles: Any?
    private var savedHidden: Any?
    private var savedSeeded: Any?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
        SettingsSections.override = nil
        let defaults = UserDefaults.standard
        savedProfiles = defaults.object(forKey: AddonPreferences.profilesKey)
        savedHidden = defaults.object(forKey: AddonPreferences.hiddenKey)
        savedSeeded = defaults.object(forKey: "addonProfilesSeeded")
    }

    override func tearDown() {
        SettingsSections.override = nil
        let defaults = UserDefaults.standard
        defaults.set(savedProfiles, forKey: AddonPreferences.profilesKey)
        defaults.set(savedHidden, forKey: AddonPreferences.hiddenKey)
        defaults.set(savedSeeded, forKey: "addonProfilesSeeded")
        super.tearDown()
    }

    private func previewState(named name: String) throws -> HarnessController.PreviewState {
        try XCTUnwrap(SettingsPagesTests.states.first { $0.0 == name }?.1, "Missing preview state \(name)")
    }

    private func makePage(
        controller: HarnessController,
        state: HomePageState? = nil,
        openSection: @escaping @MainActor (Section, String?) -> Void = { _, _ in },
        invalidate: @escaping () -> Void = {},
        confirmResetAgent: @MainActor @escaping (@MainActor @escaping () -> Void) -> Void = { $0() },
        confirmDisconnectTelegram: @MainActor @escaping (@MainActor @escaping () -> Void) -> Void = { $0() }
    ) -> HomeLoomPage {
        let homeState = state ?? {
            let s = HomePageState()
            s.detects = false
            return s
        }()
        return HomeLoomPage(
            controller: controller,
            state: homeState,
            openSection: openSection,
            invalidate: invalidate,
            confirmResetAgent: confirmResetAgent,
            confirmDisconnectTelegram: confirmDisconnectTelegram
        )
    }

    func testHomeDocumentCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "home")
        XCTAssertFalse(document.nodes.isEmpty)

        let slotNames = Set(document.state.map(\.name))
        let expected: Set<String> = [
            "heroStatus",
            "heroBusy",
            "heroStatusColor",
            "heroDone",
            "heroPrimaryKind",
            "hasTelegramProblem",
            "lockdown",
            "showJourney",
            "journeySteps",
            "journeyHasProgress",
            "journeyProgress",
            "journeyStepRows",
            "showReady",
            "readyExamples",
            "showProgress",
            "progressFraction",
            "progressStepRows",
            "hasCrashReports",
            "backgroundInstalls",
            "hasIncidents",
            "incidents",
            "showStats",
            "stats",
            "showDesktopPreview",
            "isRehearsal",
            "showPresence",
            "opensAtLogin",
            "keepsMacAwake",
            "menuBarOnly",
            "showRecommendations",
            "profileChips",
            "visibleAddons",
            "showAISetup",
            "aiSetupOpen",
            "aiClaudeCode",
            "aiDoctor",
            "aiCopied"
        ]
        XCTAssertTrue(expected.isSubset(of: slotNames), "Missing slots: \(expected.subtracting(slotNames))")
    }

    func testRendersAcrossAllFivePreviewStates() throws {
        XCTAssertEqual(SettingsPagesTests.states.map(\.0), ["first-run", "setting-up", "ready", "just-set-up", "setup-failed"])

        for open in [false, true] {
            SettingsSections.override = open
            for (name, preview) in SettingsPagesTests.states {
                let controller = HarnessController.preview(preview)
                let page = makePage(controller: controller)
                let view = try DictatorLoomPageView(page: page, frame: NSRect(x: 0, y: 0, width: 760, height: 680))
                view.layoutSubtreeIfNeeded()
                view.syncState()

                let state = page.makeState()
                switch name {
                case "first-run":
                    XCTAssertEqual(state["showJourney"], .bool(true), name)
                    XCTAssertEqual(state["showStats"], .bool(false), name)
                    XCTAssertEqual(state["showPresence"], .bool(false), name)
                    XCTAssertEqual(state["journeyHasProgress"], .bool(true), name)
                    XCTAssertTrue(page.state.ticks, name)
                case "setting-up":
                    XCTAssertEqual(state["showJourney"], .bool(true), name)
                    XCTAssertEqual(state["journeyHasProgress"], .bool(true), name)
                    XCTAssertTrue(page.state.ticks, name)
                case "ready":
                    XCTAssertEqual(state["showJourney"], .bool(false), name)
                    XCTAssertEqual(state["showReady"], .bool(false), name)
                    XCTAssertEqual(state["showStats"], .bool(true), name)
                    XCTAssertEqual(state["showPresence"], .bool(true), name)
                    XCTAssertEqual(state["heroStatusColor"], .string("mint"), name)
                    XCTAssertFalse(page.state.ticks, name)
                case "just-set-up":
                    XCTAssertEqual(state["showJourney"], .bool(false), name)
                    XCTAssertEqual(state["showReady"], .bool(true), name)
                    XCTAssertEqual(state["showStats"], .bool(true), name)
                    XCTAssertEqual(state["showRecommendations"], .bool(false), name)
                case "setup-failed":
                    XCTAssertEqual(state["showJourney"], .bool(true), name)
                    XCTAssertEqual(state["heroStatusColor"], .string("rose"), name)
                    XCTAssertFalse(page.state.ticks, name)
                default:
                    XCTFail("Unexpected preview state \(name)")
                }
            }
        }
    }

    func testRendersAllSetupLabRehearsalScenes() throws {
        let lab = SetupRehearsal()
        lab.home.detects = false
        let page = makePage(controller: lab.controller, state: lab.home)
        let view = try DictatorLoomPageView(page: page, frame: NSRect(x: 0, y: 0, width: 760, height: 680))

        for scene in SetupRehearsal.Scene.allCases {
            lab.jump(to: scene)
            lab.pause()
            view.syncState()
            view.layoutSubtreeIfNeeded()

            let state = page.makeState()
            XCTAssertEqual(state["isRehearsal"], .bool(true), scene.rawValue)
            XCTAssertEqual(state["showPresence"], .bool(false), "rehearsal must not show real presence toggles in \(scene.rawValue)")
            XCTAssertEqual(state["showRecommendations"], .bool(false), scene.rawValue)
            XCTAssertEqual(state["showAISetup"], .bool(false), scene.rawValue)
        }

        // Settled scene is ready without ready tip
        let settled = page.makeState()
        XCTAssertEqual(settled["showStats"], .bool(true))
        XCTAssertEqual(settled["showReady"], .bool(false))
        XCTAssertEqual(settled["showJourney"], .bool(false))
    }

    func testHeroAndJourneyActionsAndMoreMenu() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        var opened: [(Section, String?)] = []
        var invalidations = 0
        var resetConfirmed = 0
        var disconnectConfirmed = 0
        var connected = 0
        var cancelledPairing = 0
        var started = 0
        var stopped = 0
        var provisioned = 0
        var resetCount = 0
        var disconnected = 0
        var startedBlocked = 0
        var rebuiltBlocked = 0
        var gotTelegram = 0
        var presentedMenuItems: [DictatorLoomMenuItem] = []

        let page = makePage(
            controller: controller,
            openSection: { opened.append(($0, $1)) },
            invalidate: { invalidations += 1 },
            confirmResetAgent: { accept in
                resetConfirmed += 1
                accept()
            },
            confirmDisconnectTelegram: { accept in
                disconnectConfirmed += 1
                accept()
            }
        )
        page.connectTelegram = { connected += 1 }
        page.cancelPairing = { cancelledPairing += 1 }
        page.startAgent = { started += 1 }
        page.stopAgent = { stopped += 1 }
        page.provisionThenStart = { provisioned += 1 }
        page.resetAgent = { resetCount += 1 }
        page.disconnectTelegram = { disconnected += 1 }
        page.startBlockedAgent = { startedBlocked += 1 }
        page.rebuildBlockedAgent = { rebuiltBlocked += 1 }
        page.getTelegramForTeleharness = { gotTelegram += 1 }
        page.presentMenu = { presentedMenuItems = $0 }

        page.handle(event: "connect", args: [])
        page.handle(event: "cancelPairing", args: [])
        page.handle(event: "start", args: [])
        page.handle(event: "stop", args: [])
        page.handle(event: "provisionThenStart", args: [])
        page.handle(event: "startBlockedAgent", args: [])
        page.handle(event: "rebuildBlockedAgent", args: [])

        XCTAssertEqual(connected, 1)
        XCTAssertEqual(cancelledPairing, 1)
        XCTAssertEqual(started, 1)
        XCTAssertEqual(stopped, 1)
        XCTAssertEqual(provisioned, 1)
        XCTAssertEqual(startedBlocked, 1)
        XCTAssertEqual(rebuiltBlocked, 1)

        // Journey actions
        page.handle(event: "journeyAction", args: [.string("connect")])
        page.handle(event: "journeyAction", args: [.string("chooseModel")])
        page.handle(event: "journeyAction", args: [.string("provisionThenStart")])
        XCTAssertEqual(connected, 2)
        XCTAssertEqual(provisioned, 2)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened.first?.0, .model)
        XCTAssertNil(opened.first?.1)

        // Telegram problem resolution
        var problemPreview = try previewState(named: "first-run")
        problemPreview.telegramAppProblem = .notInstalled(others: [])
        controller.apply(problemPreview)
        page.handle(event: "resolveTelegramProblem", args: [])
        XCTAssertEqual(gotTelegram, 1)

        // Toggle journey steps
        XCTAssertFalse(page.state.showsSteps)
        page.handle(event: "toggleSetupSteps", args: [])
        XCTAssertTrue(page.state.showsSteps)

        // Hero More menu items + confirmations
        controller.apply(try previewState(named: "ready"))
        page.handle(event: "openHeroMoreMenu", args: [])
        XCTAssertEqual(presentedMenuItems.count, 3)
        presentedMenuItems[0].action()
        presentedMenuItems[1].action()
        presentedMenuItems[2].action()
        XCTAssertEqual(provisioned, 3)
        XCTAssertEqual(resetConfirmed, 1)
        XCTAssertEqual(resetCount, 1)
        XCTAssertEqual(disconnectConfirmed, 1)
        XCTAssertEqual(disconnected, 1)
        XCTAssertGreaterThan(invalidations, 0)
    }

    func testReadyButtonSheenKeepsItsSweepAndHonorsReduceMotion() throws {
        let controller = HarnessController.preview(try previewState(named: "just-set-up"))
        let page = makePage(controller: controller)
        let view = try DictatorLoomPageView(page: page, frame: NSRect(x: 0, y: 0, width: 760, height: 680))
        let loom = view.loomView
        loom.runtime.set("reduceFeaturedMotion", .bool(false))
        loom.updateNow()
        let button = try XCTUnwrap(loom.element(id: "ready-open-telegram"))
        let sheen = try XCTUnwrap(loom.element(id: "featured-button-sheen"))
        let band = try XCTUnwrap(sheen.renderObject as? CALayer)
        let animation = try XCTUnwrap(band.animation(forKey: "loom.kf.x") as? CAKeyframeAnimation)
        let width = loom.absoluteFrame(button).width
        XCTAssertEqual(band.bounds.width, max(36, min(90, width * 0.4)), accuracy: 0.5)
        XCTAssertEqual(animation.duration, 2.6, accuracy: 0.001)
        let sweepEnd = try XCTUnwrap(animation.keyTimes?[1])
        XCTAssertEqual(sweepEnd.doubleValue * animation.duration, 0.9, accuracy: 0.001)

        loom.runtime.set("reduceFeaturedMotion", .bool(true))
        loom.updateNow()
        XCTAssertNil(loom.element(id: "featured-button-sheen"))
        XCTAssertNotNil(loom.element(id: "ready-open-telegram")?.style.onTap)
    }

    func testReadyTipAndProgressActions() throws {
        let controller = HarnessController.preview(try previewState(named: "just-set-up"))
        var dismissedWithTelegram: [Bool] = []
        var setupDismissed = 0
        var setupRetried = 0
        var opened: [Section] = []
        var invalidations = 0

        let page = makePage(
            controller: controller,
            openSection: { section, _ in opened.append(section) },
            invalidate: { invalidations += 1 }
        )
        page.dismissReadyTip = { dismissedWithTelegram.append($0) }
        page.dismissSetup = { setupDismissed += 1 }
        page.retrySetup = { setupRetried += 1 }

        page.handle(event: "dismissReadyTip", args: [.bool(false)])
        page.handle(event: "dismissReadyTip", args: [.bool(true)])
        XCTAssertEqual(dismissedWithTelegram, [false, true])

        XCTAssertTrue(page.state.expanded)
        page.handle(event: "toggleProgressExpanded", args: [])
        XCTAssertFalse(page.state.expanded)
        XCTAssertEqual(invalidations, 1)

        page.handle(event: "dismissSetup", args: [])
        page.handle(event: "retrySetup", args: [])
        page.handle(event: "openActivity", args: [])
        XCTAssertEqual(setupDismissed, 1)
        XCTAssertEqual(setupRetried, 1)
        XCTAssertEqual(opened, [.activity])
    }

    func testNavigationStatsEvents() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        var opened: [(Section, String?)] = []
        let page = makePage(controller: controller, openSection: { opened.append(($0, $1)) })

        let targets: [(String, String, Section, String?)] = [
            ("telegram", "telegram.access", .telegram, "telegram.access"),
            ("model", "model.model", .model, "model.model"),
            ("model", "model.dailyLimit", .model, "model.dailyLimit"),
            ("plugins", "", .plugins, nil),
            ("memory", "memory.list", .memory, "memory.list"),
            ("secrets", "secrets.add", .secrets, "secrets.add")
        ]

        for (rawSection, rawFocus, _, _) in targets {
            page.handle(event: "openSection", args: [.string(rawSection), .string(rawFocus)])
        }

        XCTAssertEqual(opened.count, targets.count)
        for (index, target) in targets.enumerated() {
            XCTAssertEqual(opened[index].0, target.2)
            XCTAssertEqual(opened[index].1, target.3)
        }
    }

    func testPreferencesToggles() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        var loginValues: [Bool] = []
        var awakeValues: [Bool] = []
        var menuBarValues: [Bool] = []
        var invalidations = 0

        let page = makePage(controller: controller, invalidate: { invalidations += 1 })
        page.setOpensAtLogin = { loginValues.append($0) }
        page.setKeepsMacAwake = { awakeValues.append($0) }
        page.setMenuBarOnly = { menuBarValues.append($0) }

        page.handle(event: "setOpensAtLogin", args: [.bool(true)])
        page.handle(event: "setKeepsMacAwake", args: [.bool(false)])
        page.handle(event: "setMenuBarOnly", args: [.bool(true)])

        XCTAssertEqual(loginValues, [true])
        XCTAssertEqual(awakeValues, [false])
        XCTAssertEqual(menuBarValues, [true])
        XCTAssertEqual(invalidations, 3)
    }

    func testAISetupSnippetCopyingAndToggle() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let customSnippets = AISetupSnippets(executable: "/Applications/Dictator.app/Contents/MacOS/dictator")
        var copiedStrings: [String] = []
        var invalidations = 0

        let page = makePage(controller: controller, invalidate: { invalidations += 1 })
        page.snippetsProvider = { customSnippets }
        page.copyToPasteboard = { copiedStrings.append($0) }

        let beforeOpen = SettingsSections.isOpen("aiSetup", default: false)
        page.handle(event: "toggleAISetup", args: [])
        XCTAssertEqual(SettingsSections.isOpen("aiSetup", default: false), !beforeOpen)

        page.handle(event: "copyAISetup", args: [.string("claude")])
        XCTAssertEqual(copiedStrings.last, customSnippets.claudeCode)
        XCTAssertEqual(page.state.copiedAISetup, "claude")
        XCTAssertEqual(page.makeState()["aiCopied"], .string("claude"))

        page.handle(event: "copyAISetup", args: [.string("mcp")])
        XCTAssertEqual(copiedStrings.last, customSnippets.mcpServers)
        XCTAssertEqual(page.state.copiedAISetup, "mcp")

        page.handle(event: "copyAISetup", args: [.string("doctor")])
        XCTAssertEqual(copiedStrings.last, customSnippets.doctor)
        XCTAssertEqual(page.state.copiedAISetup, "doctor")

        page.handle(event: "copyAISetup", args: [.string("guide")])
        XCTAssertEqual(copiedStrings.last, customSnippets.guide)
        XCTAssertEqual(page.state.copiedAISetup, "guide")
        XCTAssertEqual(invalidations, 5)
    }

    func testRecommendationsProfilesMenuAndReveal() throws {
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: AddonPreferences.hiddenKey)
        defaults.set("", forKey: AddonPreferences.profilesKey)
        defaults.set(true, forKey: "addonProfilesSeeded")

        let controller = HarnessController.preview(try previewState(named: "ready"))
        var opened: [(Section, String?)] = []
        var menuItems: [DictatorLoomMenuItem] = []

        let page = makePage(controller: controller, openSection: { opened.append(($0, $1)) })
        page.presentMenu = { menuItems = $0 }

        let firstProfile = try XCTUnwrap(AddonProfiles.all.first)
        page.handle(event: "toggleProfile", args: [.string(firstProfile.id)])
        XCTAssertEqual(defaults.string(forKey: AddonPreferences.profilesKey), firstProfile.id)
        XCTAssertTrue(SettingsSections.isOpen("home.recommended"))

        page.handle(event: "toggleShowAllAddons", args: [])
        XCTAssertTrue(page.state.showAllAddons)

        page.handle(event: "openRecommendedMenu", args: [])
        XCTAssertEqual(menuItems.count, 2)
        menuItems[0].action()
        XCTAssertEqual(controller.pluginsTab, "forYou")
        XCTAssertEqual(opened.first?.0, .plugins)

        menuItems[1].action()
        XCTAssertTrue(defaults.bool(forKey: AddonPreferences.hiddenKey))
        XCTAssertEqual(page.makeState()["showRecommendations"], .bool(false))

        SettingsSections.set("aiSetup", false)
        page.reveal("aiSetup")
        XCTAssertTrue(SettingsSections.isOpen("aiSetup"))
    }

    func testCollapsedRecommendationsKeepTheSummaryWithoutBuildingRows() throws {
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: AddonPreferences.hiddenKey)
        defaults.set("apple", forKey: AddonPreferences.profilesKey)

        let controller = HarnessController.preview(try previewState(named: "ready"))
        controller.mcpPresets = []
        controller.integrations = []
        let page = makePage(controller: controller)
        let profile = try XCTUnwrap(AddonProfiles.profile("apple"))

        SettingsSections.override = false
        let collapsed = page.makeState()
        XCTAssertEqual(collapsed["showRecommendations"], .bool(true))
        XCTAssertEqual(collapsed["recommendedOpen"], .bool(false))
        XCTAssertEqual(collapsed["recommendedHeaderSubtitle"], .string(L10n.tr("home.plugins.forWork", 1, profile.title)))
        XCTAssertEqual(collapsed["profileChips"], .list([]))
        XCTAssertEqual(collapsed["visibleAddons"], .list([]))

        SettingsSections.override = true
        let expanded = page.makeState()
        XCTAssertEqual(expanded["recommendedOpen"], .bool(true))
        guard case let .list(chips)? = expanded["profileChips"],
              case let .list(addons)? = expanded["visibleAddons"] else {
            return XCTFail("Expected recommendation rows")
        }
        XCTAssertEqual(chips.count, AddonProfiles.all.count)
        XCTAssertEqual(addons.count, 1)
    }

    func testCrashReportsIncidentsAndTips() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        var dismissedCrash = 0
        var sentCrash = 0
        var retriedBg = 0
        var dismissedIncidents: [UUID?] = []

        let page = makePage(controller: controller)
        page.dismissCrashReports = { dismissedCrash += 1 }
        page.sendCrashReports = { sentCrash += 1 }
        page.retryBackgroundInstalls = { retriedBg += 1 }
        page.dismissIncident = { dismissedIncidents.append($0) }

        page.handle(event: "dismissCrashReports", args: [])
        page.handle(event: "sendCrashReports", args: [])
        page.handle(event: "retryBackgroundInstalls", args: [])

        let incidentID = UUID()
        page.handle(event: "dismissIncident", args: [.string("")])
        page.handle(event: "dismissIncident", args: [.string(incidentID.uuidString)])
        page.handle(event: "toggleIncidentsExpanded", args: [])

        XCTAssertEqual(dismissedCrash, 1)
        XCTAssertEqual(sentCrash, 1)
        XCTAssertEqual(retriedBg, 1)
        XCTAssertEqual(dismissedIncidents, [nil, incidentID])
        XCTAssertTrue(page.state.incidentsExpanded)

        XCTAssertEqual(page.makeState()["tipVisible"], .bool(false))
        page.handle(event: "showNextTip", args: [])
        XCTAssertEqual(page.makeState()["tipVisible"], .bool(true))
        page.handle(event: "dismissTip", args: [])
        XCTAssertEqual(page.makeState()["tipVisible"], .bool(false))
    }
}
