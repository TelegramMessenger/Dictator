import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AgentHarnessApp

@MainActor
final class LoomModalsTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-11-12T16:00:00Z")!

    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
    }

    override func tearDown() {
        SettingsDust.reset()
        SettingsDust.veil(for: 0, now: 0)
        super.tearDown()
    }

    func testAboutAndAlertDocumentsCompile() throws {
        let about = try DictatorLoomCatalog.document(id: "about")
        let aboutSlots = Set(about.state.map(\.name))
        let expectedAboutSlots: Set<String> = [
            "versionText",
            "details",
            "copyTitle",
            "copiedTitle",
            "copied"
        ]
        XCTAssertTrue(expectedAboutSlots.isSubset(of: aboutSlots))

        let alert = try DictatorLoomCatalog.document(id: "alert")
        let alertSlots = Set(alert.state.map(\.name))
        let expectedAlertSlots: Set<String> = [
            "title",
            "info",
            "okTitle",
            "cancelTitle",
            "destructive"
        ]
        XCTAssertTrue(expectedAlertSlots.isSubset(of: alertSlots))
    }

    func testSettingsAboutControllerHostsLoomViewRendersDetailsAndHandlesCopyAndClose() throws {
        let info = DictatorBuildInfo(info: [
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "4108",
            "DictatorCommit": "6f6d8eb9b",
            "DictatorBuilt": "2026-11-12T15:45:00Z",
            "DictatorConfiguration": "release"
        ])
        let controller = SettingsAboutController(info: info, now: now)
        var copiedTexts: [String] = []
        controller.writePasteboard = { copiedTexts.append($0) }

        let hostView = controller.view
        let loomView = try XCTUnwrap(controller.loomView)
        XCTAssertTrue(loomView.superview === hostView)

        hostView.layoutSubtreeIfNeeded()
        loomView.updateNow()

        XCTAssertEqual(loomView.runtime.value(of: "versionText"), .string(info.versionText))
        XCTAssertEqual(loomView.runtime.value(of: "copied"), .bool(false))
        XCTAssertEqual(loomView.runtime.value(of: "copyTitle"), .string(L10n.tr("settingsAbout.copy.version.info")))
        XCTAssertEqual(loomView.runtime.value(of: "copiedTitle"), .string(L10n.tr("dictationHUD.copied")))

        guard case let .list(detailValues)? = loomView.runtime.value(of: "details") else {
            return XCTFail("Expected details list in About Loom state")
        }
        let renderedDetails: [String] = detailValues.compactMap { item in
            guard case let .record(record) = item,
                  case let .string(text)? = record.dictionary["text"] else {
                return nil
            }
            return text
        }
        XCTAssertEqual(renderedDetails, info.details(now: now))

        let copyButton = try XCTUnwrap(loomView.findTappable("about-copy"))
        loomView.tap(copyButton)
        XCTAssertEqual(copiedTexts, [info.copyText])
        XCTAssertEqual(loomView.runtime.value(of: "copied"), .bool(true))

        let closeButton = try XCTUnwrap(loomView.findTappable("about-close"))
        let closeFrame = loomView.absoluteFrame(closeButton)
        XCTAssertEqual(closeFrame, NSRect(x: 10, y: 10, width: 36, height: 36))
        loomView.tap(closeButton)
        XCTAssertTrue(controller.returnKeyAction())
        controller.viewDidDisappear(false)
    }

    func testSettingsAboutControllerRendersBareBuildWithoutDetails() throws {
        let bareInfo = DictatorBuildInfo(info: ["CFBundleVersion": "4108"])
        let controller = SettingsAboutController(info: bareInfo, now: now)

        let hostView = controller.view
        let loomView = try XCTUnwrap(controller.loomView)
        hostView.layoutSubtreeIfNeeded()
        loomView.updateNow()

        XCTAssertEqual(loomView.runtime.value(of: "versionText"), .string(bareInfo.versionText))
        XCTAssertEqual(loomView.runtime.value(of: "details"), .list([]))
        XCTAssertNotNil(loomView.findTappable("about-copy"))
        XCTAssertNotNil(loomView.findTappable("about-close"))
    }

    func testSettingsAlertControllerNonDestructiveHostsLoomViewAndConfirmsOnce() throws {
        var acceptCount = 0
        var dismissCount = 0
        let controller = SettingsAlertController(
            title: "Move the VM?",
            text: "This keeps your files intact.",
            ok: "Move",
            cancel: "Cancel",
            destructive: false,
            accept: { acceptCount += 1 },
            dismissed: { dismissCount += 1 }
        )

        let hostView = controller.view
        let loomView = try XCTUnwrap(controller.loomView)
        XCTAssertTrue(loomView.superview === hostView)

        hostView.layoutSubtreeIfNeeded()
        loomView.updateNow()

        XCTAssertEqual(loomView.runtime.value(of: "title"), .string("Move the VM?"))
        XCTAssertEqual(loomView.runtime.value(of: "info"), .string("This keeps your files intact."))
        XCTAssertEqual(loomView.runtime.value(of: "okTitle"), .string("Move"))
        XCTAssertEqual(loomView.runtime.value(of: "cancelTitle"), .string("Cancel"))
        XCTAssertEqual(loomView.runtime.value(of: "destructive"), .bool(false))

        let confirmButton = try XCTUnwrap(loomView.findTappable("alert-confirm"))
        XCTAssertNotNil(loomView.findTappable("alert-cancel"))
        assertGlassTints(in: loomView, confirmTint: SettingsTheme.palette.accent.nsColor)

        loomView.tap(confirmButton)
        loomView.tap(confirmButton)
        XCTAssertTrue(controller.returnKeyAction())
        controller.viewDidDisappear(false)

        XCTAssertEqual(acceptCount, 1)
        XCTAssertEqual(dismissCount, 0)
    }

    func testSettingsAlertControllerDestructiveDismissesCleanlyOnCancel() throws {
        var acceptCount = 0
        var dismissCount = 0
        let controller = SettingsAlertController(
            title: "Remove this disk?",
            text: nil,
            ok: "Remove Disk",
            cancel: "Cancel",
            destructive: true,
            accept: { acceptCount += 1 },
            dismissed: { dismissCount += 1 }
        )

        let hostView = controller.view
        let loomView = try XCTUnwrap(controller.loomView)
        XCTAssertTrue(loomView.superview === hostView)

        hostView.layoutSubtreeIfNeeded()
        loomView.updateNow()

        XCTAssertEqual(loomView.runtime.value(of: "title"), .string("Remove this disk?"))
        XCTAssertEqual(loomView.runtime.value(of: "info"), .string(""))
        XCTAssertEqual(loomView.runtime.value(of: "okTitle"), .string("Remove Disk"))
        XCTAssertEqual(loomView.runtime.value(of: "cancelTitle"), .string("Cancel"))
        XCTAssertEqual(loomView.runtime.value(of: "destructive"), .bool(true))

        let cancelButton = try XCTUnwrap(loomView.findTappable("alert-cancel"))
        let confirmButton = try XCTUnwrap(loomView.findTappable("alert-confirm"))
        assertGlassTints(in: loomView, confirmTint: SettingsTheme.palette.redUI.nsColor)

        loomView.tap(cancelButton)
        loomView.tap(confirmButton)
        controller.viewDidDisappear(false)

        XCTAssertEqual(acceptCount, 0)
        XCTAssertEqual(dismissCount, 1)
    }

    func testSettingsAlertControllerDismissesOnceOnDisappearWithoutSelection() throws {
        var acceptCount = 0
        var dismissCount = 0
        let controller = SettingsAlertController(
            title: "Discard changes?",
            text: "",
            ok: "Discard",
            cancel: "Cancel",
            destructive: true,
            accept: { acceptCount += 1 },
            dismissed: { dismissCount += 1 }
        )

        _ = controller.view
        let loomView = try XCTUnwrap(controller.loomView)
        XCTAssertEqual(loomView.runtime.value(of: "info"), .string(""))

        controller.viewDidDisappear(false)
        controller.viewDidDisappear(false)

        XCTAssertEqual(acceptCount, 0)
        XCTAssertEqual(dismissCount, 1)
    }

    private func assertGlassTints(in view: LoomView, confirmTint: NSColor, file: StaticString = #filePath, line: UInt = #line) {
        #if arch(arm64)
        if #available(macOS 26.0, *) {
            let glass = view.subviews.flatMap(\.subviews).compactMap { $0 as? NSGlassEffectView }
            XCTAssertEqual(glass.count, 2, file: file, line: line)
            XCTAssertTrue(glass.allSatisfy { $0.cornerRadius == 20 }, file: file, line: line)
            XCTAssertTrue(glass.contains { $0.tintColor?.usingColorSpace(.sRGB) == confirmTint.usingColorSpace(.sRGB) }, file: file, line: line)
            XCTAssertTrue(glass.contains { abs(($0.tintColor?.alphaComponent ?? 0) - 0.3) < 0.001 }, file: file, line: line)
        }
        #endif
    }
}
