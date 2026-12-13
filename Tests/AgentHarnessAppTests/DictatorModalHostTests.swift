import AppKit
import XCTest
@testable import AgentHarnessApp

@MainActor
final class DictatorModalHostTests: XCTestCase {
    private class SpyModalController: DictatorModalController {
        var viewDidLoadCount = 0
        var viewDidDisappearCount = 0
        var returnKeyCount = 0
        var escapeKeyCount = 0
        var handlesReturn = false
        var closesOnReturn = false
        var customBackground: NSColor = .controlBackgroundColor

        init(size: NSSize = NSSize(width: 320, height: 220)) {
            super.init(frame: NSRect(origin: .zero, size: size))
        }

        override var containerBackground: NSColor {
            customBackground
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            viewDidLoadCount += 1
            view.setAccessibilityLabel("Spy Modal")
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            viewDidDisappearCount += 1
        }

        override func returnKeyAction() -> Bool {
            returnKeyCount += 1
            if closesOnReturn {
                close()
            }
            return handlesReturn
        }

        override func escapeKeyAction() -> Bool {
            escapeKeyCount += 1
            return super.escapeKeyAction()
        }
    }

    private final class UniqueModalController: SpyModalController {
        override var shouldCloseAllTheSameModals: Bool { true }
    }

    private final class StackableModalController: SpyModalController {
        override var shouldCloseAllTheSameModals: Bool { false }
    }

    override func setUp() {
        super.setUp()
        DictatorModals.closeAll(in: nil)
    }

    override func tearDown() {
        DictatorModals.closeAll(in: nil)
        super.tearDown()
    }

    private func makeWindow(frame: NSRect = NSRect(x: 120, y: 120, width: 640, height: 480)) -> NSWindow {
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        return window
    }

    private func makeKeyEvent(
        keyCode: UInt16,
        characters: String = "",
        charactersIgnoringModifiers: String? = nil,
        modifiers: NSEvent.ModifierFlags = [],
        windowNumber: Int = 0
    ) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: 0,
                windowNumber: windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: charactersIgnoringModifiers ?? characters,
                isARepeat: false,
                keyCode: keyCode
            )
        )
    }

    func testShowHasModalsAndCloseAllAcrossStandaloneAndParentWindows() {
        let windowA = makeWindow()
        let windowB = makeWindow()
        defer {
            windowA.orderOut(nil)
            windowB.orderOut(nil)
        }

        XCTAssertFalse(DictatorModals.hasModals(in: nil))
        XCTAssertFalse(DictatorModals.hasModals(in: windowA))
        XCTAssertFalse(DictatorModals.hasModals(in: windowB))

        let standalone = SpyModalController(size: NSSize(width: 300, height: 180))
        DictatorModals.show(standalone, in: nil)

        XCTAssertTrue(standalone.isViewLoaded)
        XCTAssertEqual(standalone.viewDidLoadCount, 1)
        XCTAssertNotNil(standalone.panel)
        XCTAssertEqual(standalone.panel?.frame.size, NSSize(width: 300, height: 180))
        XCTAssertEqual(standalone.panel?.styleMask, [.borderless])
        XCTAssertEqual(standalone.panel?.isOpaque, false)
        XCTAssertEqual(standalone.panel?.hasShadow, true)
        XCTAssertEqual(standalone.panel?.accessibilityLabel(), "Spy Modal")
        XCTAssertTrue(DictatorModals.hasModals(in: nil))
        XCTAssertFalse(DictatorModals.hasModals(in: windowA))

        let modalA = SpyModalController()
        let modalB = SpyModalController()
        DictatorModals.show(modalA, in: windowA)
        DictatorModals.show(modalB, in: windowB)

        XCTAssertTrue(DictatorModals.hasModals(in: windowA))
        XCTAssertTrue(DictatorModals.hasModals(in: windowB))

        DictatorModals.closeAll(in: windowA)
        XCTAssertNil(modalA.panel)
        XCTAssertEqual(modalA.viewDidDisappearCount, 1)
        XCTAssertFalse(DictatorModals.hasModals(in: windowA))
        XCTAssertTrue(DictatorModals.hasModals(in: windowB))
        XCTAssertNotNil(modalB.panel)
        XCTAssertNotNil(standalone.panel)

        // Closing an already closed modal is a safe no-op.
        modalA.close()
        XCTAssertEqual(modalA.viewDidDisappearCount, 1)

        DictatorModals.closeAll(in: nil)
        XCTAssertNil(modalB.panel)
        XCTAssertNil(standalone.panel)
        XCTAssertEqual(modalB.viewDidDisappearCount, 1)
        XCTAssertEqual(standalone.viewDidDisappearCount, 1)
        XCTAssertFalse(DictatorModals.hasModals(in: nil))
        XCTAssertFalse(DictatorModals.hasModals(in: windowB))
    }

    func testVisibleParentCentersModalAndRestoresFocusOnOutsideClick() throws {
        let parent = makeWindow()
        parent.orderFront(nil)
        defer { parent.orderOut(nil) }
        let host = try XCTUnwrap(parent.contentView)
        let field = NSTextField(frame: NSRect(x: 20, y: 20, width: 140, height: 24))
        host.addSubview(field)
        XCTAssertTrue(parent.makeFirstResponder(field))
        let previousResponder = parent.firstResponder

        let modal = SpyModalController()
        DictatorModals.show(modal, in: parent)

        XCTAssertNil(parent.attachedSheet)
        XCTAssertNil(modal.panel)
        XCTAssertTrue(modal.view.window === parent)
        XCTAssertTrue(DictatorModals.hasModals(in: parent))
        XCTAssertEqual(modal.view.superview?.layer?.cornerRadius, 20)
        XCTAssertEqual(modal.view.superview?.layer?.borderColor, SettingsTheme.palette.grayText.withAlphaComponent(0.1).cgColor)
        let overlay = try XCTUnwrap(parent.firstResponder as? NSView)
        XCTAssertTrue(overlay.isAccessibilityModal())
        if SettingsMotion.enabled {
            let cardLayer = try XCTUnwrap(modal.view.superview?.superview?.layer)
            let rise = try XCTUnwrap(cardLayer.animation(forKey: "transform.translation.y") as? CASpringAnimation)
            XCTAssertEqual(rise.fromValue as? CGFloat, 100)
            XCTAssertEqual(rise.toValue as? CGFloat, 0)
            XCTAssertEqual(rise.duration / Double(rise.speed), 0.2, accuracy: 0.0001)
        }

        for size in [host.bounds.size, NSSize(width: 760, height: 560)] {
            parent.setContentSize(size)
            host.layoutSubtreeIfNeeded()
            let content = modal.view.convert(modal.view.bounds, to: host)
            XCTAssertEqual(content.size, modal.frame.size)
            XCTAssertEqual(content.midX, host.bounds.midX, accuracy: 1)
            XCTAssertEqual(content.midY, host.bounds.midY, accuracy: 1)
        }

        let point = field.convert(NSPoint(x: 5, y: 5), to: nil)
        let hit = try XCTUnwrap(host.hitTest(host.superview?.convert(point, from: nil) ?? point))
        XCTAssertTrue(hit === overlay)
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point,
                modifierFlags: [], timestamp: 0, windowNumber: parent.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { hit.mouseDown(with: event) }
            else { hit.mouseUp(with: event) }
        }
        XCTAssertTrue(parent.firstResponder === previousResponder)
        XCTAssertEqual(modal.viewDidDisappearCount, 1)
        XCTAssertFalse(DictatorModals.hasModals(in: parent))
    }

    func testDuplicateReplacementHonorsShouldCloseAllTheSameModals() {
        let parent = makeWindow()
        defer { parent.orderOut(nil) }

        let firstUnique = UniqueModalController()
        let stackableOne = StackableModalController()
        DictatorModals.show(firstUnique, in: parent)
        DictatorModals.show(stackableOne, in: parent)

        XCTAssertNotNil(firstUnique.panel)
        XCTAssertNotNil(stackableOne.panel)

        // Showing another UniqueModalController closes firstUnique, but preserves StackableModalController.
        let secondUnique = UniqueModalController()
        DictatorModals.show(secondUnique, in: parent)

        XCTAssertNil(firstUnique.panel)
        XCTAssertEqual(firstUnique.viewDidDisappearCount, 1)
        XCTAssertNotNil(secondUnique.panel)
        XCTAssertNotNil(stackableOne.panel)
        XCTAssertEqual(stackableOne.viewDidDisappearCount, 0)

        // Showing another StackableModalController keeps stackableOne open.
        let stackableTwo = StackableModalController()
        DictatorModals.show(stackableTwo, in: parent)

        XCTAssertNotNil(stackableOne.panel)
        XCTAssertNotNil(stackableTwo.panel)
        XCTAssertEqual(stackableOne.viewDidDisappearCount, 0)

        DictatorModals.closeAll(in: parent)
        XCTAssertNil(secondUnique.panel)
        XCTAssertNil(stackableOne.panel)
        XCTAssertNil(stackableTwo.panel)
        XCTAssertEqual(secondUnique.viewDidDisappearCount, 1)
        XCTAssertEqual(stackableOne.viewDidDisappearCount, 1)
        XCTAssertEqual(stackableTwo.viewDidDisappearCount, 1)
        XCTAssertFalse(DictatorModals.hasModals(in: parent))
    }

    func testReturnKeypadEnterEscapeAndCommandWKeyRouting() throws {
        let modal = SpyModalController()
        modal.handlesReturn = false
        DictatorModals.show(modal, in: nil)

        let panel = try XCTUnwrap(modal.panel)
        let windowNumber = panel.windowNumber

        // Unrelated key is not consumed.
        let letterA = try makeKeyEvent(keyCode: 0, characters: "a", windowNumber: windowNumber)
        XCTAssertFalse(modal.handleKeyEvent(letterA))
        XCTAssertEqual(modal.returnKeyCount, 0)
        XCTAssertEqual(modal.escapeKeyCount, 0)
        XCTAssertNotNil(modal.panel)

        // Return (36) and Keypad Enter (76) route to returnKeyAction().
        let returnEvent = try makeKeyEvent(keyCode: 36, characters: "\r", windowNumber: windowNumber)
        XCTAssertFalse(modal.handleKeyEvent(returnEvent))
        XCTAssertEqual(modal.returnKeyCount, 1)

        modal.handlesReturn = true
        let keypadEnter = try makeKeyEvent(keyCode: 76, characters: "\r", windowNumber: windowNumber)
        XCTAssertTrue(modal.handleKeyEvent(keypadEnter))
        XCTAssertEqual(modal.returnKeyCount, 2)
        XCTAssertNotNil(modal.panel)

        // Command+A is ignored.
        let cmdA = try makeKeyEvent(keyCode: 0, characters: "a", modifiers: .command, windowNumber: windowNumber)
        XCTAssertFalse(modal.handleKeyEvent(cmdA))
        XCTAssertNotNil(modal.panel)

        // Escape (53) routes to escapeKeyAction() and closes the modal.
        let escapeEvent = try makeKeyEvent(keyCode: 53, characters: "\u{1b}", windowNumber: windowNumber)
        XCTAssertTrue(modal.handleKeyEvent(escapeEvent))
        XCTAssertEqual(modal.escapeKeyCount, 1)
        XCTAssertNil(modal.panel)
        XCTAssertEqual(modal.viewDidDisappearCount, 1)
        XCTAssertFalse(DictatorModals.hasModals(in: nil))

        // Command+W routes to escapeKeyAction() via performKeyEquivalent and closes the modal.
        let second = SpyModalController()
        DictatorModals.show(second, in: nil)
        let secondPanel = try XCTUnwrap(second.panel)
        let cmdW = try makeKeyEvent(
            keyCode: 13,
            characters: "w",
            charactersIgnoringModifiers: "w",
            modifiers: .command,
            windowNumber: secondPanel.windowNumber
        )
        XCTAssertTrue(secondPanel.performKeyEquivalent(with: cmdW))
        XCTAssertEqual(second.escapeKeyCount, 1)
        XCTAssertNil(second.panel)
        XCTAssertEqual(second.viewDidDisappearCount, 1)

        // Return action that closes modal via panel.keyDown(with:).
        let third = SpyModalController()
        third.handlesReturn = true
        third.closesOnReturn = true
        DictatorModals.show(third, in: nil)
        let thirdPanel = try XCTUnwrap(third.panel)
        let thirdReturn = try makeKeyEvent(keyCode: 36, characters: "\r", windowNumber: thirdPanel.windowNumber)
        thirdPanel.keyDown(with: thirdReturn)
        XCTAssertEqual(third.returnKeyCount, 1)
        XCTAssertNil(third.panel)
        XCTAssertEqual(third.viewDidDisappearCount, 1)
    }

    func testLazyViewLoadingAndRoundedContainerChrome() throws {
        let modal = SpyModalController(size: NSSize(width: 340, height: 200))
        modal.customBackground = .windowBackgroundColor

        XCTAssertFalse(modal.isViewLoaded)
        XCTAssertEqual(modal.viewDidLoadCount, 0)

        let loadedView = modal.view
        XCTAssertTrue(modal.isViewLoaded)
        XCTAssertEqual(modal.viewDidLoadCount, 1)
        XCTAssertTrue(modal.view === loadedView)
        XCTAssertEqual(modal.viewDidLoadCount, 1)

        DictatorModals.show(modal, in: nil)
        let panel = try XCTUnwrap(modal.panel)
        let container = try XCTUnwrap(panel.contentView)
        XCTAssertTrue(loadedView.superview === container)
        XCTAssertEqual(container.layer?.cornerRadius, 14)
        XCTAssertEqual(container.layer?.masksToBounds, true)
        XCTAssertEqual(modal.viewDidLoadCount, 1)
    }
}
