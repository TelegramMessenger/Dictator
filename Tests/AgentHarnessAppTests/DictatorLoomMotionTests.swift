import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp

@MainActor
private final class MotionProbePage: DictatorLoomPage {
    let screenID = "home"
    var state: [String: Value]

    init(_ state: [String: Value]) {
        self.state = state
    }

    func makeState() -> [String: Value] { state }
    func handle(event: String, args: [Value]) {}
}

@MainActor
final class DictatorLoomMotionTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var clock: CFTimeInterval = 100

    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
        SettingsDust.reset()
        clock = 100
    }

    override func tearDown() {
        SettingsTipCard.current?.dismiss()
        SettingsDust.reset()
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private static func incident(_ id: String) -> Value {
        .record(["id": .string(id), "icon": .string("icon:exclamationmark.triangle.fill:amber"), "title": .string("Problem \(id)"), "subtitle": .string("Detail \(id)")])
    }

    private static func incidents(_ ids: [String]) -> [String: Value] {
        [
            "heroStatus": .string("Ready"),
            "hasIncidents": .bool(!ids.isEmpty),
            "incidentsUnresolved": .bool(true),
            "incidentsIcon": .string("icon:exclamationmark.triangle.fill:amber"),
            "incidentsTitle": .string("Something went wrong"),
            "incidents": .list(ids.map(incident))
        ]
    }

    private func host(_ view: NSView, size: NSSize = NSSize(width: 720, height: 900)) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        window.contentView = content
        content.addSubview(view)
        windows.append(window)
        return window
    }

    private func pageView(_ state: [String: Value]) throws -> (DictatorLoomPageView, MotionProbePage) {
        let page = MotionProbePage(state)
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 900))
        view.now = { [unowned self] in self.clock }
        _ = host(view)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        return (view, page)
    }

    private func animatedLayers(_ view: DictatorLoomPageView) -> [String] {
        var keys: [String] = []
        func visit(_ layer: CALayer) {
            keys += layer.animationKeys() ?? []
            layer.sublayers?.forEach(visit)
        }
        if let layer = view.loomView.layer { visit(layer) }
        return keys
    }

    func testRemovedRowsFadeAndTheRestSlideOnceThePageHasSettled() throws {
        let (view, page) = try pageView(Self.incidents(["a", "b", "c"]))
        XCTAssertFalse(view.animatesStructure)
        clock += DictatorLoomPageView.settleDelay + 0.05
        XCTAssertTrue(view.animatesStructure)
        page.state = Self.incidents(["a", "c"])
        view.syncState()
        XCTAssertNil(view.loomView.element(id: "incident-b"))
        XCTAssertEqual(view.loomView.structuralAnimation, DictatorLoomPageView.structuralAnimation)
        let keys = animatedLayers(view)
        XCTAssertTrue(keys.contains("retire"), "the removed row fades out: \(keys)")
        XCTAssertTrue(keys.contains("position"), "the rows below slide up: \(keys)")
    }

    func testUpdatesRightAfterThePageAppearsDoNotAnimate() throws {
        let (view, page) = try pageView(Self.incidents(["a", "b"]))
        page.state = Self.incidents(["a"])
        view.syncState()
        XCTAssertEqual(view.loomView.structuralAnimation, 0)
        XCTAssertEqual(animatedLayers(view), [])
    }

    func testChangingTextAloneDoesNotAnimate() throws {
        let (view, page) = try pageView(Self.incidents(["a", "b"]))
        clock += DictatorLoomPageView.settleDelay + 0.05
        page.state["incidentsTitle"] = .string("Two problems")
        view.syncState()
        XCTAssertEqual(view.loomView.structuralAnimation, DictatorLoomPageView.structuralAnimation)
        XCTAssertEqual(animatedLayers(view), [])
    }

    func testChangingTheHeroStatusCrossfadesWithoutRetiringRows() throws {
        let (view, page) = try pageView(Self.incidents(["a", "b"]))
        clock += DictatorLoomPageView.settleDelay + 0.05
        page.state["heroStatus"] = .string("Working on it")
        view.syncState()
        let keys = animatedLayers(view)
        XCTAssertTrue(keys.contains("transition"))
        XCTAssertFalse(keys.contains("retire"))
    }

    func testDismissDissolvesOnlyTheRowThatDisappears() throws {
        let (view, page) = try pageView(Self.incidents(["a", "b", "c"]))
        clock += DictatorLoomPageView.settleDelay + 0.05
        SettingsDust.arm()
        page.state["heroStatus"] = .string("Still ready")
        view.syncState()
        XCTAssertEqual(view.dissolved, [])
        XCTAssertTrue(SettingsDust.isArmed(), "a change that removes nothing keeps the dust armed")

        page.state = Self.incidents(["a", "c"])
        view.syncState()
        XCTAssertEqual(view.dissolved, ["incident-b"])
        XCTAssertFalse(SettingsDust.isArmed())

        page.state = Self.incidents(["a"])
        view.syncState()
        XCTAssertEqual(view.dissolved, ["incident-b"], "without a fresh Dismiss nothing dissolves")

        SettingsDust.arm()
        page.state = Self.incidents([])
        view.syncState()
        XCTAssertEqual(view.dissolved, ["home-incidents"], "the whole card dissolves as one piece")
    }

    func testDustSlicesCropTheRemovedRowsFromTheCapturedPage() throws {
        let (view, page) = try pageView(Self.incidents(["a", "b"]))
        let dust = try XCTUnwrap(DictatorLoomDust.capture(view.loomView))
        let row = try XCTUnwrap(dust.rows["incident-b"])
        XCTAssertEqual(row.ancestors.last, "home-incidents")
        page.state = Self.incidents(["a"])
        view.syncState()
        let gone = dust.vanished(remaining: DictatorLoomDust.ids(in: view.loomView))
        XCTAssertEqual(gone, ["incident-b"])
        let slices = dust.slices(gone, in: view.loomView)
        XCTAssertEqual(slices.count, 1)
        XCTAssertEqual(slices.first?.rect, view.loomView.convert(row.rect, to: nil))
        let scale = CGFloat(try XCTUnwrap(dust.image).width) / dust.captured.width
        XCTAssertEqual(CGFloat(try XCTUnwrap(slices.first?.image).width), (row.rect.width * scale).rounded(), accuracy: 1)
    }

    func testARowWhoseOnlyIdIsItsButtonDissolvesAsTheWholeRow() throws {
        let source = """
        state items = [["id": "x", "chat": "@first"], ["id": "y", "chat": "@second"]]
        SettingsPage {
            SettingsCard {
                for item, i in items key item.id {
                    VStack(spacing: 0, alignment: .leading) {
                        if i > 0 {
                            RowDivider()
                        }
                        SettingsRow(title: item.chat) {
                            DestructiveButton(title: "Remove").id("unblock-\\(item.id)")
                        }
                    }.fillWidth()
                }
            }
        }
        """
        let document = try LoomCompiler.compile(source, prelude: try DictatorLoomCatalog.preludeSource(), libraries: nil, trust: .app)
        let loom = LoomView(document: document, context: DictatorLoomTheme.context(), frame: NSMakeRect(0, 0, 720, 400), trust: .app)
        _ = host(loom)
        loom.updateNow()
        let button = try XCTUnwrap(loom.element(id: "unblock-y"))
        XCTAssertLessThan(loom.rect(of: button).height, DictatorLoomDust.minimumSize.height)
        let dust = try XCTUnwrap(DictatorLoomDust.capture(loom))
        let row = try XCTUnwrap(dust.rows["unblock-y"])
        XCTAssertGreaterThanOrEqual(row.rect.height, DictatorLoomDust.minimumSize.height)
        XCTAssertGreaterThan(row.rect.width, 600)
        XCTAssertTrue(row.rect.contains(loom.rect(of: button)))
        loom.runtime.set("items", .list([.record(["id": .string("x"), "chat": .string("@first")])]))
        loom.updateNow()
        XCTAssertEqual(dust.vanished(remaining: DictatorLoomDust.ids(in: loom)), ["unblock-y"])
    }

    func testDraggingTheBrainLiftsItsCloudOverTheWindowAndPutsItBack() throws {
        let brain = HomeHeroBrainView(onBurst: {})
        let holder = NSView(frame: NSRect(x: 40, y: 300, width: 300, height: 200))
        brain.frame = NSRect(x: 30, y: 40, width: 96, height: 96)
        holder.addSubview(brain)
        let window = host(holder)
        let content = try XCTUnwrap(window.contentView)
        let mind = try XCTUnwrap(brain.mindView)
        XCTAssertTrue(mind.superview === brain)

        brain.play(true)
        XCTAssertTrue(brain.lifted)
        XCTAssertTrue(mind.superview === content)
        XCTAssertTrue(content.subviews.last === mind, "the cloud is raised above every other view")
        XCTAssertEqual(mind.frame, content.bounds)
        XCTAssertEqual(mind.layer?.zPosition, 1)
        let center = try XCTUnwrap(mind.cloudCenter)
        let expected = mind.convert(brain.convert(NSPoint(x: 48, y: 48), to: nil), from: nil)
        XCTAssertEqual(center.x, expected.x, accuracy: 0.5)
        XCTAssertEqual(center.y, expected.y, accuracy: 0.5)

        brain.play(false)
        XCTAssertFalse(brain.lifted)
        XCTAssertTrue(mind.superview === brain)
        XCTAssertEqual(mind.frame, brain.bounds)
        XCTAssertEqual(mind.layer?.zPosition, 0)
    }

    func testBrainPullSplitsTheLoomTitleAndSpinsTheGlyphOnRelease() throws {
        guard SettingsMotion.enabled else { throw XCTSkip("Reduce Motion is on") }
        let (view, _) = try pageView(Self.incidents([]))
        let loom = view.loomView
        let title = try XCTUnwrap(loom.element(id: "home-hero-title"))
        let titleLayer = try XCTUnwrap(title.renderObject as? CALayer)
        let parent = try XCTUnwrap(titleLayer.superlayer)
        let motion = DictatorHomeNameMotion()
        defer { motion.stop() }
        motion.visible = { _ in true }
        motion.held = { true }
        motion.luck = { 0.5 }
        var point = CGPoint(x: 60, y: 700)
        motion.begin(in: loom) { point }
        motion.advance(1.0 / 60)
        XCTAssertFalse(titleLayer.isHidden)

        point.x += 184
        for _ in 0 ..< 25 { motion.advance(1.0 / 60) }
        let stage = try XCTUnwrap(parent.sublayers?.first { $0.name == "home-hero-title-animation" })
        let glyph = try XCTUnwrap(stage.sublayers?.first { $0.name == "home-hero-title-glyph" })
        XCTAssertEqual(stage.frame, titleLayer.frame)
        XCTAssertTrue(titleLayer.isHidden)
        XCTAssertEqual(stage.sublayers?.count, title.style.text.count + 2)
        XCTAssertGreaterThan(glyph.opacity, 0)

        motion.end()
        motion.bang()
        var rotated = false
        for _ in 0 ..< 240 {
            motion.advance(1.0 / 60)
            rotated = rotated || abs(glyph.transform.m12) > 0.01
        }
        XCTAssertTrue(rotated)
        XCTAssertFalse(titleLayer.isHidden)
        XCTAssertNil(stage.superlayer)
    }

    func testLeavingTheWindowWhileLiftedTakesTheCloudAlong() throws {
        let brain = HomeHeroBrainView(onBurst: {})
        brain.frame = NSRect(x: 30, y: 40, width: 96, height: 96)
        let window = host(brain)
        let mind = try XCTUnwrap(brain.mindView)
        brain.play(true)
        XCTAssertTrue(mind.superview === window.contentView)
        brain.removeFromSuperview()
        XCTAssertFalse(brain.lifted)
        XCTAssertNil(mind.superview)
        XCTAssertFalse(window.contentView?.subviews.contains(mind) ?? true)
    }

    func testTheTipCardShowsTheNextTipAndAdvancesOnPress() throws {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let window = host(NSView(frame: .zero), size: content.frame.size)
        window.contentView = content
        let first = SettingsTips.next()
        let card = SettingsTipCard.show(first.tip, number: first.number, total: SettingsTips.all.count, in: content, from: NSPoint(x: 100, y: 500))
        XCTAssertTrue(card.superview === content)
        XCTAssertEqual(card.frame, content.bounds)
        XCTAssertEqual(card.size.width, SettingsTipCard.width)
        XCTAssertGreaterThan(card.size.height, 18 + 16 + 12 + 7 + 22)
        XCTAssertEqual(card.rect.midX, content.bounds.midX, accuracy: 1)
        XCTAssertEqual(card.accessibilityLabel(), first.tip.title + ". " + first.tip.text)
        XCTAssertTrue(card.accessibilityPerformPress())
        XCTAssertNotEqual(card.spoken, first.tip.title + ". " + first.tip.text)

        let second = SettingsTips.next()
        let replacement = SettingsTipCard.show(second.tip, number: second.number, total: SettingsTips.all.count, in: content, from: .zero)
        XCTAssertTrue(card.closing, "a new tip replaces the one on screen")
        XCTAssertTrue(SettingsTipCard.current === replacement)
    }
}
