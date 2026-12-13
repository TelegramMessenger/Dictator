import AppKit
import HarnessCore
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp

@MainActor
final class MacLoomPageTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
    }

    func testMacDocumentCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "mac")
        let slotNames = Set(document.state.map(\.name))
        let expected: Set<String> = [
            "macEnabled",
            "trusted",
            "accessibilitySubtitle",
            "turnOnTitle",
            "hasCursorServer",
            "cursorEnabled",
            "ruleTitles",
            "scripts",
            "remembered",
            "forgetTitle"
        ]
        XCTAssertTrue(expected.isSubset(of: slotNames))
    }

    func testMacLoomPageRendersAndSyncsAcrossPreviewStates() throws {
        for (name, state) in SettingsPagesTests.states {
            let controller = HarnessController.preview(state)
            let page = MacLoomPage(controller: controller, invalidate: {})
            let view = try DictatorLoomPageView(page: page)

            view.layoutSubtreeIfNeeded()
            view.loomView.updateNow()
            view.syncState()
            view.updateTheme()

            XCTAssertEqual(view.loomView.runtime.value(of: "macEnabled"), .bool(controller.mac.enabled), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "trusted"), .bool(controller.accessibility), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "hasCursorServer"), .bool(false), name)
            XCTAssertEqual(
                view.loomView.runtime.value(of: "ruleTitles"),
                .list(TelegramSettingsPage.ruleTitles.map(Value.string)),
                name
            )

            guard case let .list(scripts)? = view.loomView.runtime.value(of: "scripts") else {
                return XCTFail("Expected scripts list for \(name)")
            }
            XCTAssertEqual(scripts.count, MacScripts.all.count, name)
        }
    }

    func testSetMacEnabledAndSetScriptRuleUpdateControllerAndSyncState() throws {
        let controller = HarnessController.preview()
        var invalidations = 0
        let page = MacLoomPage(controller: controller, invalidate: { invalidations += 1 })
        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        page.handle(event: "setMacEnabled", args: [.bool(false)])
        XCTAssertFalse(controller.mac.enabled)
        XCTAssertEqual(invalidations, 1)

        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "macEnabled"), .bool(false))

        page.handle(event: "setMacEnabled", args: [.bool(true)])
        XCTAssertTrue(controller.mac.enabled)
        XCTAssertEqual(invalidations, 2)

        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "macEnabled"), .bool(true))

        let script = try XCTUnwrap(MacScripts.all.first)
        page.handle(event: "setScriptRule", args: [.string(script.name), .int(2)])
        XCTAssertEqual(controller.mac.scripts[script.name], "deny")
        XCTAssertEqual(invalidations, 3)

        view.syncState()
        XCTAssertEqual(selectedRuleIndex(for: script.name, in: view), 2)

        page.handle(event: "setScriptRule", args: [.string(script.name), .int(1)])
        XCTAssertEqual(controller.mac.scripts[script.name], "confirm")
        XCTAssertEqual(invalidations, 4)

        view.syncState()
        XCTAssertEqual(selectedRuleIndex(for: script.name, in: view), 1)

        // Invalid arguments are ignored without mutating state or invalidating.
        page.handle(event: "setScriptRule", args: [.string(script.name), .int(99)])
        page.handle(event: "setScriptRule", args: [.string("nonexistent_script"), .int(0)])
        XCTAssertEqual(controller.mac.scripts[script.name], "confirm")
        XCTAssertEqual(invalidations, 4)
    }

    func testCursorServerAndRememberedAnswersSyncAndActions() throws {
        let controller = HarnessController.preview()
        controller.mcpServers = [
            MacMCPServer(
                id: "mac-apps",
                name: "Mac Apps",
                command: MacControl.selfCommand,
                args: [MacControl.serveArgument]
            )
        ]
        controller.rememberedAnswers = try [
            makeRememberedAnswer(key: "allow-notes", script: "create_note", title: "Create a note", allowed: true),
            makeRememberedAnswer(key: "deny-mail", script: "send_mail", title: "Send email", allowed: false)
        ]

        var invalidations = 0
        let page = MacLoomPage(controller: controller, invalidate: { invalidations += 1 })
        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "hasCursorServer"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "cursorEnabled"), .bool(true))
        guard case let .list(rememberedBefore)? = view.loomView.runtime.value(of: "remembered") else {
            return XCTFail("Expected remembered list")
        }
        XCTAssertEqual(rememberedBefore.count, 2)

        page.handle(event: "setCursorEnabled", args: [.bool(false)])
        XCTAssertFalse(MacControl.cursorEnabled(controller.mcpServers[0].env))
        XCTAssertEqual(invalidations, 1)

        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "cursorEnabled"), .bool(false))

        page.handle(event: "forgetRemembered", args: [.string("allow-notes")])
        XCTAssertEqual(controller.rememberedAnswers.map(\.key), ["deny-mail"])
        XCTAssertEqual(invalidations, 2)

        view.syncState()
        guard case let .list(rememberedAfter)? = view.loomView.runtime.value(of: "remembered") else {
            return XCTFail("Expected remembered list after forget")
        }
        XCTAssertEqual(rememberedAfter.count, 1)
    }

    func testRememberedPreviewShowsTheNextAnswerAfterForgettingOne() throws {
        let controller = HarnessController.preview()
        controller.rememberedAnswers = try (0...100).map { index in
            try makeRememberedAnswer(
                key: "fixture-\(index)",
                script: "fixture",
                title: "Sommaire \(index) 🧪",
                allowed: index.isMultiple(of: 2)
            )
        }
        let page = MacLoomPage(controller: controller, invalidate: {})
        func displayedKeys() -> [String] {
            guard case let .list(rows)? = page.makeState()["remembered"] else {
                XCTFail("Expected remembered answers")
                return []
            }
            return rows.compactMap { row in
                guard case let .record(record) = row else { return nil }
                return record.dictionary["id"]?.asString
            }
        }

        XCTAssertEqual(displayedKeys(), (0..<100).map { "fixture-\($0)" })
        XCTAssertEqual(controller.rememberedAnswers.count, 101)
        page.handle(event: "forgetRemembered", args: [.string("fixture-0")])
        XCTAssertEqual(displayedKeys(), (1...100).map { "fixture-\($0)" })
        XCTAssertEqual(controller.rememberedAnswers.count, 100)
    }

    private func selectedRuleIndex(for scriptName: String, in view: DictatorLoomPageView) -> Int? {
        guard case let .list(items)? = view.loomView.runtime.value(of: "scripts") else {
            return nil
        }
        for item in items {
            guard case let .record(record) = item,
                  record.dictionary["id"] == .string(scriptName),
                  case let .int(selected)? = record.dictionary["selected"] else {
                continue
            }
            return selected
        }
        return nil
    }

    private func makeRememberedAnswer(
        key: String,
        script: String,
        title: String,
        allowed: Bool
    ) throws -> RememberedAnswers.Entry {
        let json: [String: Any] = [
            "key": key,
            "script": script,
            "title": title,
            "allowed": allowed,
            "at": "2026-12-07T12:00:00Z"
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(RememberedAnswers.Entry.self, from: data)
    }
}
