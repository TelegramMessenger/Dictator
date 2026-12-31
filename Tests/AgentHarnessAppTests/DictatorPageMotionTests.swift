import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp
@testable import HarnessCore

@MainActor
final class DictatorPageMotionTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
    }

    private func secretsPage() throws -> DictatorLoomPageView {
        let page = SecretsLoomPage(controller: HarnessController.preview(), invalidate: {})
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        return view
    }

    func testPageExposesContentAndRenderedHeaderIcon() throws {
        let view = try secretsPage()
        let loom = view.loomView
        let content = try XCTUnwrap(loom.element(id: DictatorPageMotion.contentID))
        XCTAssertGreaterThan(content.layoutChildren.count, 2)
        let (host, icon) = try XCTUnwrap(DictatorPageMotion.headerIcon(of: view))
        XCTAssertTrue(host === loom)
        XCTAssertEqual(icon.style.image, "icon:key.fill:amber")
        XCTAssertNotNil(loom.attachmentLayer(for: icon))
        XCTAssertNotNil(DictatorLoomTheme.image(named: icon.style.image))
        XCTAssertEqual(loom.absoluteFrame(icon).size, NSMakeSize(28, 28))
    }

    func testSettingsTabsUseTheLegacyGlassGeometryAndSendSelections() throws {
        let controller = HarnessController.preview()
        for (section, id) in [(Section.computer, "computer"), (.plugins, "plugins"), (.memory, "memory"), (.telegram, "telegram")] {
            let plugins = PluginsPageState()
            plugins.tab = .forYou
            let page = try XCTUnwrap(DictatorLoomPages.makePage(for: section, controller: controller, pluginsState: plugins, invalidate: {}))
            let view = try DictatorLoomPageView(page: page)
            let loom = view.loomView
            loom.updateNow()
            let row = try XCTUnwrap(loom.element(id: "page-tabs"))
            let tabs = try XCTUnwrap(loom.element(id: "\(id)-tabs"))
            let action = try XCTUnwrap(tabs.style.onChange)
            XCTAssertTrue(tabs.style.overlapping)
            XCTAssertEqual(loom.absoluteFrame(tabs).height, 30)
            XCTAssertEqual(loom.absoluteFrame(row).height, 46)
            XCTAssertEqual(loom.absoluteFrame(tabs).minY - loom.absoluteFrame(row).minY, 4)
            let before = page.makeState()
            loom.runtime.perform(action: action, on: tabs, arguments: [.int(1)])
            let after = page.makeState()
            let turn = try XCTUnwrap(DictatorPageMotion.Turn(screen: id, before: before, after: after), id)
            XCTAssertEqual(turn.anchor, "page-tabs")
            XCTAssertEqual(turn.travel, 1)
            XCTAssertFalse(turn.rises)
            XCTAssertEqual(DictatorPageMotion.Turn(screen: id, before: after, after: before)?.travel, -1)
        }
    }

    func testScrollingPresentsTheLoomTitleBarAndReturnsToTop() throws {
        let page = try XCTUnwrap(DictatorLoomPages.makePage(for: .plugins, controller: HarnessController.preview(), invalidate: {}))
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 220))
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        view.loomView.updateNow()
        XCTAssertTrue(view.loomView.scroll(id: DictatorTitleLift.scrollID, toOffset: 80, animated: false))
        let bar = try XCTUnwrap(view.subviews.compactMap { $0 as? DictatorTitleLift }.first)
        XCTAssertFalse(bar.isHidden)
        let titleLoom = try XCTUnwrap(bar.subviews.first as? LoomView)
        XCTAssertEqual(titleLoom.layer?.sublayers?.first?.backgroundColor?.alpha ?? 0, 0)
        let button = try XCTUnwrap(titleLoom.element(id: "title-bar-button"))
        XCTAssertEqual(titleLoom.runtime.value(of: "title"), .string(L10n.tr("homePage.plugins")))
        XCTAssertNotNil(titleLoom.placement(id: "title-bar-large"))
        titleLoom.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        bar.refresh()
        XCTAssertEqual(view.loomView.scrollElement(id: DictatorTitleLift.scrollID)?.scrollOffset.y, 0)
        XCTAssertTrue(bar.isHidden)
    }

    func testMotionIsNoOpWithoutWindow() throws {
        let view = try secretsPage()
        let root = NSView(frame: NSMakeRect(0, 0, 900, 600))
        root.wantsLayer = true
        root.addSubview(view)
        XCTAssertNil(DictatorPageMotion.capture(view.frame, in: root))
        XCTAssertFalse(DictatorPageMotion.cascade(view, from: 14))
        DictatorPageMotion.flyIcon(in: root, from: NSMakeRect(10, 10, 26, 26), to: view)
        XCTAssertTrue(root.layer?.sublayers?.allSatisfy { $0.delegate is NSView } ?? true)
        let (loom, icon) = try XCTUnwrap(DictatorPageMotion.headerIcon(of: view))
        let layer = try XCTUnwrap(loom.attachmentLayer(for: icon))
        XCTAssertNil(layer.animationKeys())
    }

    func testCheckmarkDrawStaysOnTheExistingIconAndDoesNotReplayForInsertedRows() throws {
        let source = """
        state completed = false
        state showHistory = false
        VStack {
            Image(completed ? "icon:checkmark:mint" : "icon:lock.fill:amber").frame(width: 26, height: 26).id("action")
            if showHistory {
                Image("icon:checkmark:mint").frame(width: 26, height: 26).id("history")
            }
        }
        """
        let frame = NSMakeRect(0, 0, 300, 300)
        let loom = LoomView(document: try LoomCompiler.compile(source), context: DictatorLoomTheme.context(), frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = loom
        defer { window.contentView = nil }
        loom.updateNow()
        let action = try XCTUnwrap(loom.element(id: "action"))
        let tile = try XCTUnwrap(loom.attachmentLayer(for: action))

        DictatorPageMotion.updateCheckmarks(in: loom, animated: true) {
            loom.runtime.set("completed", .bool(true))
            loom.runtime.set("showHistory", .bool(true))
            loom.updateNow()
        }
        XCTAssertTrue(loom.attachmentLayer(for: action) === tile)
        let artwork = try XCTUnwrap(tile.sublayers?.first { $0.mask is CAShapeLayer })
        XCTAssertTrue(artwork.superlayer === tile)
        XCTAssertEqual(artwork.frame, tile.bounds)
        let draw = try XCTUnwrap(artwork.mask?.animation(forKey: "draw") as? CABasicAnimation)
        XCTAssertEqual(draw.keyPath, "strokeEnd")
        XCTAssertEqual(draw.duration, 0.42, accuracy: 0.001)
        let history = try XCTUnwrap(loom.attachmentLayer(id: "history"))
        XCTAssertNil(history.animation(forKey: "settings-check-blank"))

        DictatorPageMotion.updateCheckmarks(in: loom, animated: true) {
            loom.runtime.set("completed", .bool(false))
            loom.updateNow()
        }
        XCTAssertNil(artwork.superlayer)
        XCTAssertNil(tile.animation(forKey: "settings-check-blank"))
        DictatorPageMotion.updateCheckmarks(in: loom, animated: false) {
            loom.runtime.set("completed", .bool(true))
            loom.updateNow()
        }
        XCTAssertNil(tile.animation(forKey: "settings-check-blank"))
    }

    private final class PageRoot: NSView {
        override var isFlipped: Bool { true }
        var captured: NSRect?

        override func bitmapImageRepForCachingDisplay(in rect: NSRect) -> NSBitmapImageRep? {
            captured = rect
            return super.bitmapImageRepForCachingDisplay(in: rect)
        }
    }

    func testPageSnapshotMatchesTheWindowCropAtBothSidebarEdges() throws {
        func png(_ image: CGImage) throws -> Data {
            try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        }
        let root = PageRoot(frame: NSMakeRect(0, 0, 980, 680))
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = root
        let view = try DictatorLoomPageView(page: UpdatesLoomPage(controller: HarnessController.preview(), invalidate: {}))
        root.addSubview(view)
        let scale = window.backingScaleFactor
        for sidebar in [220, 220 + 0.5 / scale] {
            for x in [0, sidebar] {
                let area = NSMakeRect(x, 0, root.bounds.width - sidebar, root.bounds.height)
                view.frame = area
                view.layoutSubtreeIfNeeded()
                view.loomView.updateNow()
                let image = try XCTUnwrap(window.windowImageShot())
                root.captured = nil
                let rect = NSMakeRect(x * scale, 0, area.width * scale, area.height * scale)
                let expected = try XCTUnwrap(image.cropping(to: rect))
                let actual = try XCTUnwrap(DictatorPageMotion.pageImage(area, in: root))
                XCTAssertEqual(root.captured, sidebar == 220 ? area : root.bounds)
                XCTAssertEqual(actual.width, expected.width)
                XCTAssertEqual(actual.height, expected.height)
                XCTAssertEqual(try png(actual), try png(expected))
            }
        }
    }

    func testNativePagesKeepTheWindowSnapshot() throws {
        let root = PageRoot(frame: NSMakeRect(0, 0, 980, 680))
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = root
        let area = NSMakeRect(220, 0, 760, 680)
        let controller = HarnessController.preview()
        for section in [Section.overview, .computer, .setupLab, .updates] {
            let page = try XCTUnwrap(DictatorLoomPages.makePage(for: section, controller: controller, invalidate: {}))
            let view = try DictatorLoomPageView(page: page, frame: area)
            root.addSubview(view)
            view.layoutSubtreeIfNeeded()
            view.loomView.updateNow()
            if section == .updates {
                let overlay = NSView(frame: area)
                root.addSubview(overlay)
                root.captured = nil
                XCTAssertNotNil(DictatorPageMotion.pageImage(area, in: root))
                XCTAssertEqual(root.captured, root.bounds)
                overlay.removeFromSuperview()
                view.loomView.addSubview(NSView(frame: view.bounds))
            }
            root.captured = nil
            XCTAssertNotNil(DictatorPageMotion.pageImage(area, in: root))
            XCTAssertEqual(root.captured, root.bounds, page.screenID)
            view.removeFromSuperview()
        }
    }

    func testAnIconDoesNotFlyToAHostedViewWithoutLoom() {
        let root = NSView(frame: NSMakeRect(0, 0, 900, 600))
        root.wantsLayer = true
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = root
        for page in [NSView(), nil] {
            DictatorPageMotion.flyIcon(in: root, from: NSMakeRect(10, 10, 26, 26), to: page)
            XCTAssertTrue(root.layer?.sublayers?.isEmpty ?? true)
        }
    }
}
