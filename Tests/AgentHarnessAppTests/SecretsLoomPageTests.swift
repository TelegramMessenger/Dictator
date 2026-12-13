import AppKit
import LoomCore
import XCTest
@testable import AgentHarnessApp
@testable import HarnessCore

@MainActor
final class SecretsLoomPageTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
    }

    func testSecretsDocumentCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "secrets")
        XCTAssertFalse(document.nodes.isEmpty)
        XCTAssertNotNil(document.slot(named: "requests"))
        XCTAssertNotNil(document.slot(named: "stored"))
        XCTAssertNil(document.slot(named: "requestDraft"))
        XCTAssertNotNil(document.slot(named: "newName"))
        XCTAssertNotNil(document.slot(named: "newValue"))
        if let valueSlot = document.slot(named: "newValue") {
            XCTAssertTrue(document.secretSlots.contains(valueSlot))
        }
    }

    func testRendersAndSyncsEmptyStoredAndPendingRequestStates() throws {
        let controller = HarnessController.preview()
        let page = SecretsLoomPage(controller: controller, invalidate: {})
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))

        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "requests"), .list([]))
        XCTAssertEqual(view.loomView.runtime.value(of: "stored"), .list([]))

        controller.secretNames = ["GITHUB_TOKEN", "OPENAI_API_KEY"]
        view.syncState()

        XCTAssertEqual(
            view.loomView.runtime.value(of: "stored"),
            .list([
                .record(["name": .string("GITHUB_TOKEN")]),
                .record(["name": .string("OPENAI_API_KEY")])
            ])
        )

        let request = SecretRequest(
            name: "STRIPE_KEY",
            reason: "Needed to query invoices",
            requestedAt: Date().addingTimeInterval(-120)
        )
        controller.secretRequests = [request]
        view.syncState()

        guard case let .list(requestValues)? = view.loomView.runtime.value(of: "requests") else {
            return XCTFail("Expected requests list in Loom runtime")
        }
        XCTAssertEqual(requestValues.count, 1)
        if case let .record(record) = requestValues[0] {
            XCTAssertEqual(record["name"], .string("STRIPE_KEY"))
            let detail = record["detail"]?.asString ?? ""
            XCTAssertTrue(detail.contains("Needed to query invoices"))
        } else {
            XCTFail("Expected request record")
        }

        view.updateTheme()
    }

    func testRendersAcrossPreviewStateVariants() throws {
        for (name, previewState) in SettingsPagesTests.states {
            let controller = HarnessController.preview(previewState)
            let page = SecretsLoomPage(controller: controller, invalidate: {})
            let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))
            view.layoutSubtreeIfNeeded()
            view.loomView.updateNow()
            XCTAssertEqual(view.page.screenID, "secrets", name)
        }
    }

    func testEventsTriggerExpectedControllerAndRemoveActions() {
        let controller = HarnessController.preview()
        var invalidations = 0
        var removedNames: [String] = []
        let page = SecretsLoomPage(
            controller: controller,
            invalidate: { invalidations += 1 },
            confirmRemove: { name, _ in removedNames.append(name) }
        )

        page.handle(event: "addSecret", args: [.string("   "), .string("secret")])
        page.handle(event: "addSecret", args: [.string("GITHUB_TOKEN"), .string("")])
        XCTAssertEqual(invalidations, 0)
        XCTAssertNil(controller.message)

        page.handle(event: "addSecret", args: [.string("  github_token "), .string("ghp_123456")])
        XCTAssertEqual(invalidations, 1)
        XCTAssertEqual(
            controller.message,
            L10n.tr("harnessController.Secrets.saved.the.agent.can.use.it.now", L10n.argument("GITHUB_TOKEN"))
        )

        controller.message = nil
        page.handle(event: "declineRequest", args: [.string("STRIPE_KEY")])
        XCTAssertEqual(invalidations, 2)

        page.handle(event: "removeSecret", args: [.string("GITHUB_TOKEN")])
        XCTAssertEqual(removedNames, ["GITHUB_TOKEN"])

        page.handle(event: "unknownEvent", args: [])
        XCTAssertEqual(invalidations, 2)
    }

    func testPendingRequestsKeepIndependentNativeDraftsUntilSubmitted() throws {
        let controller = HarnessController.preview()
        controller.secretRequests = [
            SecretRequest(name: "PREVIEW_INVOICE_KEY", reason: "Sample invoices", requestedAt: Date()),
            SecretRequest(name: "PREVIEW_REPORT_KEY", reason: "Sample reports", requestedAt: Date())
        ]
        var invalidations = 0
        let page = SecretsLoomPage(controller: controller, invalidate: { invalidations += 1 })
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        defer { window.contentView = nil }
        let loom = view.loomView
        loom.updateNow()

        let invoiceID = "req-input-PREVIEW_INVOICE_KEY"
        let reportID = "req-input-PREVIEW_REPORT_KEY"
        for id in [invoiceID, reportID] {
            let element = try XCTUnwrap(loom.element(id: id))
            XCTAssertTrue(loom.nativeView(for: element) is NSSecureTextField)
            XCTAssertEqual(element.style.secretField, id)
            XCTAssertEqual(loom.absoluteFrame(element).height, 18, accuracy: 0.5)
        }
        let invoiceField = loom.secretField(invoiceID)
        let reportField = loom.secretField(reportID)
        invoiceField.submit()
        XCTAssertEqual(invalidations, 0)
        invoiceField.set("sample-invoice")
        reportField.set("sample-report")

        controller.secretNames = ["PREVIEW_EXISTING_KEY"]
        view.syncState()
        XCTAssertEqual(invoiceField.text, "sample-invoice")
        XCTAssertEqual(reportField.text, "sample-report")
        invoiceField.submit()
        XCTAssertEqual(invalidations, 1)
        XCTAssertEqual(controller.message, L10n.tr("harnessController.Secrets.saved.the.agent.can.use.it.now", L10n.argument("PREVIEW_INVOICE_KEY")))
        XCTAssertEqual(invoiceField.text, "")
        XCTAssertEqual(reportField.text, "sample-report")

        let saveReport = try XCTUnwrap(loom.element(id: "req-save-PREVIEW_REPORT_KEY"))
        let saveAction = try XCTUnwrap(saveReport.style.onTap)
        loom.runtime.perform(action: saveAction, on: saveReport, arguments: [])
        XCTAssertEqual(invalidations, 2)
        XCTAssertEqual(controller.message, L10n.tr("harnessController.Secrets.saved.the.agent.can.use.it.now", L10n.argument("PREVIEW_REPORT_KEY")))
        XCTAssertEqual(reportField.text, "")
    }
}
