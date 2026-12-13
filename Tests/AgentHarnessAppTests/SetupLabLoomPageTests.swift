import AppKit
import HarnessCore
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp

@MainActor
final class SetupLabLoomPageTests: XCTestCase {
    private var activeRehearsals: [SetupRehearsal] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
    }

    override func tearDown() {
        for rehearsal in activeRehearsals {
            rehearsal.pause()
        }
        activeRehearsals.removeAll()
        super.tearDown()
    }

    private func makeRehearsal() -> SetupRehearsal {
        let rehearsal = SetupRehearsal()
        rehearsal.home.detects = false
        activeRehearsals.append(rehearsal)
        return rehearsal
    }

    private func chipSelectionMap(_ value: Value?) -> [String: Bool] {
        guard case let .list(items)? = value else { return [:] }
        var map: [String: Bool] = [:]
        for item in items {
            if case let .record(fields) = item,
               case let .string(id)? = fields["id"],
               case let .bool(selected)? = fields["selected"] {
                map[id] = selected
            }
        }
        return map
    }

    func testSetupLabDocumentCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "setup_lab")
        XCTAssertFalse(document.nodes.isEmpty)

        let slotNames = Set(document.state.map(\.name))
        let expected: Set<String> = [
            "transportIcon",
            "transportTitle",
            "transportSubtitle",
            "speedIndex",
            "playButtonTitle",
            "hands",
            "scenes",
            "troubles"
        ]
        XCTAssertTrue(expected.isSubset(of: slotNames), "Missing slots: \(expected.subtracting(slotNames))")
    }

    func testRendersAndMountsEmbeddedHomeLoomPage() throws {
        let rehearsal = makeRehearsal()
        let page = SetupLabLoomPage(rehearsal: rehearsal, invalidate: {})
        let view = try DictatorLoomPageView(page: page, frame: NSRect(x: 0, y: 0, width: 760, height: 900))
        view.layoutSubtreeIfNeeded()
        view.syncState()

        let embedded = try XCTUnwrap(page.homePageView)
        XCTAssertTrue(embedded.page === page.homePage)
        XCTAssertTrue(page.makeMedia(name: "setup-lab-home") === embedded)
        XCTAssertNil(page.makeMedia(name: "unknown-media"))

        let state = page.makeState()
        XCTAssertEqual(state["transportIcon"], .string("icon:pause.fill:accent"))
        XCTAssertEqual(state["transportTitle"], .string("\(rehearsal.clock) · \(rehearsal.stage)"))
        XCTAssertEqual(state["transportSubtitle"], .string(L10n.tr("setupLab.paused")))
        XCTAssertEqual(state["speedIndex"], .int(1))
        XCTAssertEqual(state["playButtonTitle"], .string(L10n.tr("setupLab.play")))
        XCTAssertEqual(state["hands"], .bool(true))

        let sceneMap = chipSelectionMap(state["scenes"])
        XCTAssertEqual(sceneMap.count, SetupRehearsal.Scene.allCases.count)
        XCTAssertTrue(sceneMap.values.allSatisfy { !$0 })

        let troubleMap = chipSelectionMap(state["troubles"])
        XCTAssertEqual(troubleMap.count, SetupRehearsal.Trouble.allCases.count)
        XCTAssertTrue(troubleMap.values.allSatisfy { !$0 })

        let homeState = page.homePage.makeState()
        XCTAssertEqual(homeState["isRehearsal"], .bool(true))
        XCTAssertEqual(homeState["showJourney"], .bool(true))
        XCTAssertEqual(homeState["showPresence"], .bool(false))
        XCTAssertEqual(homeState["showAISetup"], .bool(false))

        page.updateTheme()
        page.celebrateLink()
        page.celebrateReady()
    }

    func testPlaybackButtonsStayOnOneLineAtTheMinimumWindowWidth() throws {
        let rehearsal = makeRehearsal()
        let page = SetupLabLoomPage(rehearsal: rehearsal, invalidate: {})
        let side = SettingsSidebarLoomView.width
        let view = try DictatorLoomPageView(page: page, frame: NSRect(x: 0, y: 0, width: 880 - side, height: 600))
        let loom = view.loomView
        rehearsal.jump(to: .agent)
        view.syncState()
        loom.updateNow()
        let speed = try XCTUnwrap(loom.element(id: "lab-speed"))
        XCTAssertEqual(loom.absoluteFrame(speed).size, CGSize(width: 186, height: 26))
        let font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        for id in ["lab-restart", "lab-play-toggle"] {
            let button = try XCTUnwrap(loom.element(id: id))
            let label = try XCTUnwrap(button.layoutChildren.first)
            let titleWidth = (label.style.text as NSString).size(withAttributes: [.font: font]).width
            let frame = loom.absoluteFrame(button)
            XCTAssertEqual(frame.height, 26, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(frame.width + 0.5, titleWidth + 28)
            XCTAssertTrue(view.bounds.contains(frame))
        }
    }

    func testTransportControlsAndHandsToggle() throws {
        let rehearsal = makeRehearsal()
        var invalidations = 0
        let page = SetupLabLoomPage(rehearsal: rehearsal, invalidate: { invalidations += 1 })
        let view = try DictatorLoomPageView(page: page, frame: NSRect(x: 0, y: 0, width: 760, height: 900))
        view.layoutSubtreeIfNeeded()

        // Speed selection
        page.handle(event: "setSpeed", args: [.int(2)])
        XCTAssertEqual(rehearsal.speed, 2)
        XCTAssertEqual(invalidations, 1)
        view.syncState()
        XCTAssertEqual(page.makeState()["speedIndex"], .int(2))

        // Out-of-bounds speed leaves speed unchanged
        page.handle(event: "setSpeed", args: [.int(99)])
        XCTAssertEqual(rehearsal.speed, 2)

        // Play / pause toggle
        page.handle(event: "togglePlay", args: [])
        XCTAssertTrue(rehearsal.playing)
        view.syncState()
        let playingState = page.makeState()
        XCTAssertEqual(playingState["transportIcon"], .string("icon:play.fill:accent"))
        XCTAssertEqual(playingState["playButtonTitle"], .string(L10n.tr("setupLab.pause")))
        XCTAssertEqual(playingState["transportSubtitle"], .string(L10n.tr("setupLab.playing.at", L10n.argument("20×"))))

        page.handle(event: "togglePlay", args: [])
        XCTAssertFalse(rehearsal.playing)
        view.syncState()
        let pausedState = page.makeState()
        XCTAssertEqual(pausedState["transportIcon"], .string("icon:pause.fill:accent"))
        XCTAssertEqual(pausedState["playButtonTitle"], .string(L10n.tr("setupLab.play")))
        XCTAssertEqual(pausedState["transportSubtitle"], .string(L10n.tr("setupLab.paused")))

        // Hands toggle
        page.handle(event: "setHands", args: [.bool(false)])
        XCTAssertFalse(rehearsal.hands)
        XCTAssertEqual(page.makeState()["hands"], .bool(false))

        page.handle(event: "setHands", args: [.bool(true)])
        rehearsal.pause()
        XCTAssertTrue(rehearsal.hands)
        XCTAssertEqual(page.makeState()["hands"], .bool(true))

        // Restart clears selection and starts a fresh take
        page.handle(event: "jumpScene", args: [.string(SetupRehearsal.Scene.download.rawValue)])
        rehearsal.pause()
        XCTAssertEqual(page.selectedScene, .download)
        let takeBeforeRestart = rehearsal.take

        page.handle(event: "restart", args: [])
        XCTAssertTrue(rehearsal.playing)
        rehearsal.pause()
        XCTAssertEqual(rehearsal.take, takeBeforeRestart + 1)
        XCTAssertNil(page.selectedScene)
        XCTAssertNil(page.selectedTrouble)
        XCTAssertEqual(rehearsal.clock, "0:00")

        // Finished rehearsal displays Play Again and Finished, and togglePlay restarts
        page.handle(event: "jumpScene", args: [.string(SetupRehearsal.Scene.ready.rawValue)])
        rehearsal.pause()
        rehearsal.skip(SetupRehearsal.boots + 5)
        XCTAssertTrue(rehearsal.finished)
        let finishedState = page.makeState()
        XCTAssertEqual(finishedState["transportSubtitle"], .string(L10n.tr("setupLab.finished")))
        XCTAssertEqual(finishedState["playButtonTitle"], .string(L10n.tr("setupLab.play.again")))

        let takeBeforeReplay = rehearsal.take
        page.handle(event: "togglePlay", args: [])
        XCTAssertTrue(rehearsal.playing)
        rehearsal.pause()
        XCTAssertEqual(rehearsal.take, takeBeforeReplay + 1)
        XCTAssertNil(page.selectedScene)
    }

    func testJumpSceneUpdatesSelectionAndEmbeddedHome() throws {
        let rehearsal = makeRehearsal()
        let page = SetupLabLoomPage(rehearsal: rehearsal, invalidate: {})
        let view = try DictatorLoomPageView(page: page, frame: NSRect(x: 0, y: 0, width: 760, height: 900))
        view.layoutSubtreeIfNeeded()

        for scene in SetupRehearsal.Scene.allCases {
            page.handle(event: "jumpScene", args: [.string(scene.rawValue)])
            rehearsal.pause()
            view.syncState()

            XCTAssertEqual(page.selectedScene, scene, scene.rawValue)
            XCTAssertNil(page.selectedTrouble, scene.rawValue)
            XCTAssertEqual(rehearsal.clock, SetupTime.clock(scene.time), scene.rawValue)

            let state = page.makeState()
            XCTAssertEqual(state["transportTitle"], .string("\(rehearsal.clock) · \(rehearsal.stage)"), scene.rawValue)

            let selectedScenes = chipSelectionMap(state["scenes"])
            for candidate in SetupRehearsal.Scene.allCases {
                XCTAssertEqual(selectedScenes[candidate.rawValue], candidate == scene, "\(scene.rawValue) -> \(candidate.rawValue)")
            }
        }

        // At .settled (last scene), embedded HomeLoomPage should reflect ready & settled state
        let embeddedHomeState = page.homePage.makeState()
        XCTAssertEqual(embeddedHomeState["showJourney"], .bool(false))
        XCTAssertEqual(embeddedHomeState["showReady"], .bool(false))
        XCTAssertEqual(embeddedHomeState["showStats"], .bool(true))
        XCTAssertEqual(embeddedHomeState["showPresence"], .bool(false))
        XCTAssertEqual(page.homePageView?.loomView.runtime.value(of: "showStats"), .bool(true))

        // Invalid scene id is ignored
        page.handle(event: "jumpScene", args: [.string("not-a-scene")])
        XCTAssertEqual(page.selectedScene, .settled)
    }

    func testTriggerTroubleUpdatesSelectionAndEmbeddedHome() throws {
        let rehearsal = makeRehearsal()
        let page = SetupLabLoomPage(rehearsal: rehearsal, invalidate: {})
        let view = try DictatorLoomPageView(page: page, frame: NSRect(x: 0, y: 0, width: 760, height: 900))
        view.layoutSubtreeIfNeeded()

        for trouble in SetupRehearsal.Trouble.allCases {
            page.handle(event: "triggerTrouble", args: [.string(trouble.rawValue)])
            rehearsal.pause()
            view.syncState()

            XCTAssertEqual(page.selectedTrouble, trouble, trouble.rawValue)
            XCTAssertNil(page.selectedScene, trouble.rawValue)

            let selectedTroubles = chipSelectionMap(page.makeState()["troubles"])
            for candidate in SetupRehearsal.Trouble.allCases {
                XCTAssertEqual(selectedTroubles[candidate.rawValue], candidate == trouble, "\(trouble.rawValue) -> \(candidate.rawValue)")
            }

            switch trouble {
            case .telegram:
                XCTAssertEqual(page.homePageView?.loomView.runtime.value(of: "hasTelegramProblem"), .bool(true))
            case .signedOut:
                XCTAssertTrue(HomeSettingsPage.signedOut(rehearsal.controller))
                XCTAssertEqual(page.homePageView?.loomView.runtime.value(of: "showJourney"), .bool(true))
            case .failed:
                rehearsal.skip(5)
                view.syncState()
                XCTAssertEqual(rehearsal.controller.phase, .failed)
                XCTAssertEqual(page.homePageView?.loomView.runtime.value(of: "heroStatusColor"), .string("rose"))
            case .offline, .declined, .boot:
                break
            }
        }

        // Invalid trouble id is ignored
        let lastTrouble = page.selectedTrouble
        page.handle(event: "triggerTrouble", args: [.string("not-a-trouble")])
        XCTAssertEqual(page.selectedTrouble, lastTrouble)
    }

    func testEmbeddedHomeModelActionChoosesModelInRehearsal() throws {
        let rehearsal = makeRehearsal()
        var outerInvalidations = 0
        let page = SetupLabLoomPage(rehearsal: rehearsal, invalidate: { outerInvalidations += 1 })
        let view = try DictatorLoomPageView(page: page, frame: NSRect(x: 0, y: 0, width: 760, height: 900))
        view.layoutSubtreeIfNeeded()

        page.handle(event: "setHands", args: [.bool(false)])
        rehearsal.skip(SetupRehearsal.began + SetupRehearsal.installs + 1)
        view.syncState()

        XCTAssertTrue(rehearsal.controller.isProvisioned)
        XCTAssertFalse(rehearsal.controller.hasModelKey)

        // Choosing a model through the embedded HomeLoomPage triggers rehearsal.chooseModel()
        page.homePage.handle(event: "journeyAction", args: [.string("chooseModel")])
        rehearsal.pause()
        view.syncState()

        XCTAssertTrue(rehearsal.controller.hasModelKey)
        XCTAssertEqual(rehearsal.controller.phase, .starting)
        XCTAssertEqual(page.homePageView?.loomView.runtime.value(of: "showJourney"), .bool(true))

        // Toggling local Home UI state syncs the embedded view and notifies outer invalidate
        let before = outerInvalidations
        page.homePage.handle(event: "toggleSetupSteps", args: [])
        XCTAssertEqual(outerInvalidations, before + 1)
        XCTAssertEqual(page.homePageView?.loomView.runtime.value(of: "journeyShowSteps"), .bool(rehearsal.home.showsSteps))
    }
}
