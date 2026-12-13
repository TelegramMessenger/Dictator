import AppKit
import HarnessCore
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp

@MainActor
final class UpdatesLoomPageTests: XCTestCase {
    private var savedSections: Any?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
        savedSections = UserDefaults.standard.object(forKey: "settingsSections")
        UserDefaults.standard.removeObject(forKey: "settingsSections")
        SettingsSections.override = nil
    }

    override func tearDown() {
        SettingsSections.override = nil
        if let savedSections {
            UserDefaults.standard.set(savedSections, forKey: "settingsSections")
        } else {
            UserDefaults.standard.removeObject(forKey: "settingsSections")
        }
        super.tearDown()
    }

    private func previewState(named name: String) throws -> HarnessController.PreviewState {
        try XCTUnwrap(SettingsPagesTests.states.first { $0.0 == name }?.1, "Missing preview state \(name)")
    }

    func testUpdatesScreenCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "updates")
        XCTAssertNotNil(document)
    }

    func testUpdateCardGlowFollowsTheLoomCardWhenOpeningAndClosing() throws {
        let page = UpdatesLoomPage(controller: HarnessController.preview(), invalidate: {})
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 580, 420))
        let loom = view.loomView
        let motion = DictatorExpandMotion()
        let onEmit = loom.onEmit
        loom.onEmit = { [weak loom] event, args in
            if event == "armExpansion" {
                XCTAssertEqual(args, [.string("updates-app-card"), .double(40), .double(10)])
                if let loom {
                    MainActor.assumeIsolated { motion.arm("updates-app-card", at: CGPoint(x: 40, y: 10), in: loom) }
                }
            } else {
                onEmit?(event, args)
            }
        }
        loom.updateNow()
        for open in [true, false] {
            let header = try XCTUnwrap(loom.element(id: "appHeader"))
            let card = try XCTUnwrap(loom.element(id: "updates-app-card"))
            let original = loom.absoluteFrame(card)
            loom.runtime.perform(action: try XCTUnwrap(header.style.onPress), on: header, arguments: [.bool(false), .double(40), .double(10)])
            loom.runtime.perform(action: try XCTUnwrap(header.style.onTap), on: header)
            view.syncState()
            motion.update(in: loom, animated: true)
            let resized = try XCTUnwrap(loom.element(id: "updates-app-card"))
            let frame = loom.absoluteFrame(resized)
            XCTAssertEqual(frame.height > original.height, open)
            let layer = try XCTUnwrap(resized.renderObject as? CALayer)
            XCTAssertTrue(layer.masksToBounds)
            let glow = try XCTUnwrap(layer.sublayers?.first { $0.animation(forKey: "expandGlow") != nil })
            XCTAssertEqual(glow.frame.height, max(frame.height, original.height), accuracy: 0.5)
            XCTAssertEqual(try XCTUnwrap(glow.animation(forKey: "expandGlow")).duration, open ? 0.8 : 0.5)
        }
    }

    func testStateSyncAcrossPreviewStates() throws {
        let firstRun = try previewState(named: "first-run")
        var ready = try previewState(named: "ready")
        ready.running = true

        let controller = HarnessController.preview(firstRun)
        let page = UpdatesLoomPage(controller: controller, invalidate: {})
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "agentOpen"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "appOpen"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "canUpdateAgent"), .bool(false))
        XCTAssertEqual(
            view.loomView.runtime.value(of: "agentDetail"),
            .string(L10n.tr("updatesPage.hermes.start.the.agent.to.see.its.version"))
        )
        XCTAssertEqual(view.loomView.runtime.value(of: "appVersionTitle"), .string(controller.appVersionTitle))
        XCTAssertEqual(view.loomView.runtime.value(of: "appSummary"), .string(controller.appUpdateDetail))
        XCTAssertEqual(view.loomView.runtime.value(of: "appDetail"), .string(controller.appUpdateDetail))
        XCTAssertEqual(view.loomView.runtime.value(of: "appUpdateReady"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "canUpdateApp"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "canCheckAppUpdates"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "autoUpdateAgent"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "appAutoInstall"), .bool(true))

        controller.apply(ready)
        view.syncState()

        XCTAssertEqual(view.loomView.runtime.value(of: "canUpdateAgent"), .bool(true))
        XCTAssertEqual(
            view.loomView.runtime.value(of: "agentDetail"),
            .string(L10n.tr("updatesPage.hermes.reading.the.version"))
        )
    }

    func testAppReadyStateOpensCardAndIncludesReleaseNotes() throws {
        let xml = """
        <rss><channel><item>
        <description>Faster startup</description>
        <enclosure url="https://example.com/Dictator.zip" sparkle:version="42" sparkle:shortVersionString="2.1" sparkle:dsaSignature="sig" length="1024"/>
        </item></channel></rss>
        """
        let item = try XCTUnwrap(HarnessAppcastItem.parse(Data(xml.utf8)).first)

        let controller = HarnessController.preview(try previewState(named: "ready"))
        controller.appUpdate = .ready(item, URL(fileURLWithPath: "/tmp/Dictator.app"))
        let page = UpdatesLoomPage(controller: controller, invalidate: {})
        let view = try DictatorLoomPageView(page: page)

        XCTAssertEqual(view.loomView.runtime.value(of: "appOpen"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "appUpdateReady"), .bool(true))
        view.loomView.runtime.set("reduceFeaturedMotion", .bool(false))
        view.loomView.updateNow()
        XCTAssertNotNil(view.loomView.element(id: "appInstall")?.style.onTap)
        let sheen = try XCTUnwrap(view.loomView.element(id: "featured-button-sheen")?.renderObject as? CALayer)
        XCTAssertEqual(sheen.animation(forKey: "loom.kf.x")?.duration, 2.6)
        XCTAssertEqual(view.loomView.runtime.value(of: "appSummary"), .string(controller.appUpdateDetail))
        XCTAssertEqual(
            view.loomView.runtime.value(of: "appDetail"),
            .string("\(controller.appUpdateDetail)\nFaster startup")
        )
    }

    func testDisclosureTogglingUpdatesSectionsAndRuntimeState() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        var invalidations = 0
        let page = UpdatesLoomPage(controller: controller, invalidate: { invalidations += 1 })
        let view = try DictatorLoomPageView(page: page)

        XCTAssertEqual(view.loomView.runtime.value(of: "agentOpen"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "appOpen"), .bool(false))

        page.handle(event: "toggleAgentCard", args: [])
        XCTAssertEqual(invalidations, 1)
        XCTAssertTrue(SettingsSections.isOpen(UpdatesSettingsPage.agentCard(controller), default: false))
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "agentOpen"), .bool(true))

        page.handle(event: "toggleAgentCard", args: [])
        XCTAssertEqual(invalidations, 2)
        XCTAssertFalse(SettingsSections.isOpen(UpdatesSettingsPage.agentCard(controller), default: false))
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "agentOpen"), .bool(false))

        page.handle(event: "toggleAppCard", args: [])
        XCTAssertEqual(invalidations, 3)
        XCTAssertTrue(SettingsSections.isOpen(UpdatesSettingsPage.appCard(controller), default: false))
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "appOpen"), .bool(true))

        page.handle(event: "toggleAppCard", args: [])
        XCTAssertEqual(invalidations, 4)
        XCTAssertFalse(SettingsSections.isOpen(UpdatesSettingsPage.appCard(controller), default: false))
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "appOpen"), .bool(false))
    }

    func testRevealFocusExpandsMatchingCard() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let page = UpdatesLoomPage(controller: controller, invalidate: {})
        let view = try DictatorLoomPageView(page: page)

        XCTAssertEqual(view.loomView.runtime.value(of: "agentOpen"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "appOpen"), .bool(false))

        view.reveal("updates.agentAuto")
        XCTAssertTrue(SettingsSections.isOpen(UpdatesSettingsPage.agentCard(controller), default: false))
        XCTAssertEqual(view.loomView.runtime.value(of: "agentOpen"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "appOpen"), .bool(false))

        view.reveal("updates.appAuto")
        XCTAssertTrue(SettingsSections.isOpen(UpdatesSettingsPage.appCard(controller), default: false))
        XCTAssertEqual(view.loomView.runtime.value(of: "appOpen"), .bool(true))
    }

    func testToggleAndButtonEventsInvokeActions() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        var invalidations = 0
        let page = UpdatesLoomPage(controller: controller, invalidate: { invalidations += 1 })

        var autoUpdateValues: [Bool] = []
        var appAutoInstallValues: [Bool] = []
        var agentUpdates = 0
        var appInstalls = 0
        var appChecks = 0

        page.setAutoUpdateAgent = { autoUpdateValues.append($0) }
        page.setAppAutoInstall = { appAutoInstallValues.append($0) }
        page.updateAgent = { agentUpdates += 1 }
        page.installAppUpdate = { appInstalls += 1 }
        page.checkForAppUpdates = { appChecks += 1 }

        page.handle(event: "setAutoUpdateAgent", args: [.bool(true)])
        XCTAssertEqual(autoUpdateValues, [true])
        XCTAssertEqual(invalidations, 1)

        page.handle(event: "setAppAutoInstall", args: [.bool(false)])
        XCTAssertEqual(appAutoInstallValues, [false])
        XCTAssertEqual(invalidations, 2)

        page.handle(event: "updateAgent", args: [])
        XCTAssertEqual(agentUpdates, 1)

        page.handle(event: "installAppUpdate", args: [])
        XCTAssertEqual(appInstalls, 1)

        page.handle(event: "checkForAppUpdates", args: [])
        XCTAssertEqual(appChecks, 1)
        XCTAssertEqual(invalidations, 3)

        page.handle(event: "openReleaseNotes", args: [])
    }

    func testDefaultCheckForAppUpdatesCallsController() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let page = UpdatesLoomPage(controller: controller, invalidate: {})

        page.handle(event: "checkForAppUpdates", args: [])
        XCTAssertEqual(
            controller.message,
            L10n.tr("harnessController.AppUpdate.this.build.of.dictator.doesn.t.update.itself")
        )
    }
}
