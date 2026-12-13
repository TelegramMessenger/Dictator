import AppKit
import HarnessCore
import LoomCore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AgentHarnessApp

@MainActor
final class StatusPanelAndPickerLoomTests: XCTestCase {
    private static let modelPickerCopy = PickerLoomPanel.Copy(
        searchPlaceholder: "Search models",
        emptyTitle: "No models found",
        emptySubtitle: "Try a different model or provider name."
    )

    private static let languagePickerCopy = PickerLoomPanel.Copy(
        searchPlaceholder: "Search languages",
        emptyTitle: "No languages found",
        emptySubtitle: "Try a language name or locale code."
    )

    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
    }

    private func previewState(named name: String) throws -> HarnessController.PreviewState {
        try XCTUnwrap(SettingsPagesTests.states.first { $0.0 == name }?.1, "Missing preview state \(name)")
    }

    private func makeCommand(
        _ role: StatusPanelCommand.Role,
        enabled: Bool = true,
        shortcut: String? = nil,
        run: @escaping () -> Void = {}
    ) -> StatusPanelCommand {
        StatusPanelCommand(
            role: role,
            symbol: "power",
            color: SettingsColors.accent,
            title: role.rawValue,
            shortcut: shortcut,
            enabled: enabled,
            run: run
        )
    }

    private func sampleModel(_ groups: [[StatusPanelCommand]], ready: Bool = true, busy: Bool = false, working: Bool = false) -> StatusPanelModel {
        let stats = [
            StatusPanelStat(caption: "Requests today", value: "1280/2000", section: .model, focus: "model.dailyLimit"),
            StatusPanelStat(caption: "Plugins", value: "6", section: .plugins, focus: nil),
            StatusPanelStat(caption: "Memories", value: "23", section: .memory, focus: "memory.list")
        ]
        return StatusPanelModel(
            status: "Running",
            detail: "Telegram connected · gpt-6-astra",
            color: SettingsColors.mint,
            busy: busy,
            stats: stats,
            groups: groups,
            ready: ready,
            working: working
        )
    }

    // MARK: - Compilation

    func testStatusPanelAndPickerDocumentsCompile() throws {
        let statusDoc = try DictatorLoomCatalog.document(id: "status_panel")
        XCTAssertFalse(statusDoc.nodes.isEmpty)
        let statusSlots = Set(statusDoc.state.map(\.name))
        let expectedStatusSlots: Set<String> = [
            "status",
            "detail",
            "statusColor",
            "busy",
            "ready",
            "working",
            "headerLabel",
            "stats",
            "groups",
            "selectedIndex",
            "hoveredIndex"
        ]
        XCTAssertTrue(expectedStatusSlots.isSubset(of: statusSlots), "Missing status_panel slots: \(expectedStatusSlots.subtracting(statusSlots))")

        let pickerDoc = try DictatorLoomCatalog.document(id: "picker")
        XCTAssertFalse(pickerDoc.nodes.isEmpty)
        let pickerSlots = Set(pickerDoc.state.map(\.name))
        let expectedPickerSlots: Set<String> = [
            "title",
            "query",
            "searchPlaceholder",
            "emptyTitle",
            "emptySubtitle",
            "closeLabel",
            "options",
            "selectedID",
            "highlightedIndex",
            "hoveredIndex",
            "hasBottomInset"
        ]
        XCTAssertTrue(expectedPickerSlots.isSubset(of: pickerSlots), "Missing picker slots: \(expectedPickerSlots.subtracting(pickerSlots))")
    }

    // MARK: - StatusPanelLoomView

    func testStatusPanelLoomViewRendersAcrossPreviewStates() throws {
        let variants = ["first-run", "ready", "setup-failed"]
        for name in variants {
            let preview = try previewState(named: name)
            let controller = HarnessController.preview(preview)
            let model = StatusPanelModel.make(controller, open: { _, _ in })

            let view = StatusPanelLoomView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 320))
            let height = view.update(model)
            XCTAssertEqual(height, StatusPanelLoomView.height(for: model), name)
            view.frame = NSMakeRect(0, 0, StatusPanelLoomView.width, height)
            view.layoutSubtreeIfNeeded()
            view.loomView.updateNow()

            XCTAssertEqual(view.loomView.runtime.value(of: "status"), .string(model.status), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "detail"), .string(model.detail), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "busy"), .bool(model.busy), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "ready"), .bool(model.ready), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "working"), .bool(model.working), name)

            guard case let .list(stats)? = view.loomView.runtime.value(of: "stats") else {
                return XCTFail("Expected stats list for \(name)")
            }
            XCTAssertEqual(stats.count, 3, name)

            guard case let .list(groups)? = view.loomView.runtime.value(of: "groups") else {
                return XCTFail("Expected groups list for \(name)")
            }
            XCTAssertEqual(groups.count, model.groups.count, name)

            XCTAssertNotNil(view.loomView.findTappable("status-stat-0"), name)
            XCTAssertNotNil(view.loomView.findTappable("status-stat-1"), name)
            XCTAssertNotNil(view.loomView.findTappable("status-stat-2"), name)
            XCTAssertNotNil(view.loomView.findTappable("status-cmd-open"), name)
            XCTAssertNotNil(view.loomView.findTappable("status-cmd-quit"), name)

            view.updateTheme()
        }
    }

    func testStatusColorKeepsPaddedRGBAndRGBAOnRefresh() {
        let view = StatusPanelLoomView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 300))
        var model = sampleModel([[makeCommand(.open)]])
        let color = NSColor(srgbRed: 0, green: 15.0 / 255, blue: 0.5, alpha: 1)
        let cases: [(NSColor, String)] = [
            (color, "#000f80"),
            (color.withAlphaComponent(1.0 / 255), "#000f8001"),
            (color.withAlphaComponent(0.999), "#000f80"),
            (.clear, "#00000000")
        ]
        for (input, expected) in cases {
            model.color = input
            view.update(model)
            XCTAssertEqual(view.loomView.runtime.value(of: "statusColor"), .string(expected))
        }
    }

    func testStatusPanelLoomViewHeightTracksRowsAndShrinksBack() {
        let view = StatusPanelLoomView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 300))
        let short = view.update(sampleModel([[makeCommand(.stop), makeCommand(.open)], [makeCommand(.check), makeCommand(.quit)]]))
        let same = view.update(sampleModel([[makeCommand(.start), makeCommand(.open)], [makeCommand(.check, enabled: false), makeCommand(.quit)]]))
        let tall = view.update(sampleModel([[makeCommand(.attention), makeCommand(.stop), makeCommand(.open)], [makeCommand(.restart), makeCommand(.check), makeCommand(.quit)]]))

        XCTAssertEqual(same, short)
        XCTAssertEqual(tall, short + 2 * StatusPanelLoomView.rowHeight)
        XCTAssertEqual(
            view.update(sampleModel([[makeCommand(.stop), makeCommand(.open)], [makeCommand(.check), makeCommand(.quit)]])),
            short
        )
    }

    func testStatusPanelRestoresLegacyInsetsAndPulsesWhileBusy() throws {
        let view = StatusPanelLoomView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 400))
        let groups = [[makeCommand(.open)], [makeCommand(.quit)]]
        let height = view.update(sampleModel(groups, ready: false, busy: true))
        view.setFrameSize(NSSize(width: StatusPanelLoomView.width, height: height))
        let loom = view.loomView
        XCTAssertNil(loom.element(id: "status-pulse"))

        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        loom.updateNow()

        func frame(_ id: String) throws -> NSRect {
            loom.absoluteFrame(try XCTUnwrap(loom.element(id: id)))
        }
        XCTAssertEqual(loom.convert(view.brainView.bounds, from: view.brainView), NSRect(x: 2, y: 2, width: 68, height: 68))
        XCTAssertEqual(try frame("status-title").minX, 68, accuracy: 0.5)
        XCTAssertEqual(try frame("status-dot").midX, 73, accuracy: 0.5)
        XCTAssertEqual(try frame("status-text").minX, 82, accuracy: 0.5)
        XCTAssertEqual(try frame("status-stat-0").width, 93, accuracy: 0.01)
        XCTAssertEqual(try frame("status-stat-2").minX, 214, accuracy: 0.01)
        XCTAssertEqual(try frame("status-cmd-label-open").minX - frame("status-cmd-open").minX, 43, accuracy: 0.5)
        let icon = try XCTUnwrap(loom.element(id: "status-cmd-icon-open"))
        let iconLayer = try XCTUnwrap(icon.renderObject as? CALayer)
        let image = try XCTUnwrap(iconLayer.contents.map { $0 as! CGImage })
        let expected = try XCTUnwrap(DictatorLoomTheme.image(named: icon.style.image))
        XCTAssertEqual(image.dataProvider?.data as Data?, expected.dataProvider?.data as Data?)

        if SettingsMotion.enabled {
            let pulse = try XCTUnwrap(loom.element(id: "status-pulse"))
            let layer = try XCTUnwrap(pulse.renderObject as? CALayer)
            let scale = try XCTUnwrap(layer.animation(forKey: "loom.kf.scale"))
            let opacity = try XCTUnwrap(layer.animation(forKey: "loom.kf.opacity"))
            XCTAssertEqual(scale.duration, 1.2)
            XCTAssertEqual(opacity.duration, 1.2)
            XCTAssertGreaterThan(scale.repeatCount, 1)
        }
        _ = view.update(sampleModel(groups))
        XCTAssertNil(loom.element(id: "status-pulse"))
    }

    func testStatusPanelPressLightsTheTileAtThePointer() throws {
        let view = StatusPanelLoomView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 400))
        let height = view.update(sampleModel([[makeCommand(.open)], [makeCommand(.quit)]]))
        view.setFrameSize(NSSize(width: StatusPanelLoomView.width, height: height))
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let loom = view.loomView
        loom.updateNow()

        let tile = try XCTUnwrap(loom.element(id: "status-stat-0"))
        let layer = try XCTUnwrap(tile.renderObject as? CALayer)
        let bounds = loom.rect(of: tile)
        let local = CGPoint(x: 21, y: 17)
        let location = loom.convert(CGPoint(x: bounds.minX + local.x, y: bounds.minY + local.y), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [],
                                                   timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                   eventNumber: 1, clickCount: 1, pressure: 1))
        let press = DictatorControlPress()
        var eventName: String?
        loom.onEmit = { name, args in
            eventName = name
            press.handle(args, in: loom, event: event)
        }
        let action = try XCTUnwrap(tile.style.onPress)
        loom.runtime.perform(action: action, on: tile, arguments: [.bool(true), .double(local.x), .double(local.y)])

        XCTAssertEqual(eventName, "controlPress")
        let overlay = try XCTUnwrap(layer.sublayers?.first { $0.name == "dictator-control-press" })
        let gradient = try XCTUnwrap(overlay.sublayers?.first as? CAGradientLayer)
        XCTAssertEqual(overlay.cornerRadius, 12)
        XCTAssertEqual(gradient.position, local)
        XCTAssertEqual(overlay.animation(forKey: "opacity")?.duration, 0.11)
        if SettingsMotion.enabled {
            let spring = try XCTUnwrap(layer.animation(forKey: "dictator-control-press") as? CASpringAnimation)
            XCTAssertEqual(spring.stiffness, 620)
            XCTAssertEqual(spring.damping, 34)
        }
        loom.runtime.perform(action: action, on: tile, arguments: [.bool(false), .double(local.x), .double(local.y)])
    }

    func testStatusPanelKeepsTheHoveredRowThroughStatusRefreshes() throws {
        let view = StatusPanelLoomView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 400))
        var model = sampleModel([[makeCommand(.open)], [makeCommand(.quit)]])
        let height = view.update(model)
        view.setFrameSize(NSSize(width: StatusPanelLoomView.width, height: height))
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let loom = view.loomView
        loom.updateNow()
        let row = try XCTUnwrap(loom.element(id: "status-cmd-open"))
        let highlight = try XCTUnwrap(loom.element(id: "status-highlight-open-0"))
        XCTAssertEqual(highlight.style.opacity, 0)
        let frame = loom.rect(of: row)
        let point = loom.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
        let move = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
                                                  timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                  eventNumber: 0, clickCount: 0, pressure: 0))
        loom.mouseMoved(with: move)
        loom.updateNow()
        XCTAssertEqual(loom.runtime.value(of: "hoveredIndex"), .int(3))
        XCTAssertEqual(highlight.style.opacity, 0.08)
        model.detail = "Telegram connected"
        _ = view.update(model, animated: true)
        XCTAssertEqual(loom.runtime.value(of: "hoveredIndex"), .int(3))
        XCTAssertTrue(loom.element(id: "status-highlight-open-0") === highlight)
        XCTAssertEqual(highlight.style.opacity, 0.08)
        loom.mouseExited(with: move)
        loom.updateNow()
        XCTAssertEqual(loom.runtime.value(of: "hoveredIndex"), .int(-1))
        XCTAssertEqual(highlight.style.opacity, 0)
        window.contentView = nil
    }

    func testStatusPanelLoomViewKeyboardNavigationSkipsDisabledRowsAndWraps() {
        let view = StatusPanelLoomView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 320))
        var ran: [StatusPanelCommand.Role] = []
        var visited: [Section] = []
        view.activate = { ran.append($0.role) }
        view.visit = { visited.append($0.section) }

        _ = view.update(sampleModel([
            [makeCommand(.stop), makeCommand(.open)],
            [makeCommand(.check, enabled: false), makeCommand(.quit, shortcut: "⌘Q")]
        ]))

        XCTAssertEqual(view.selectedIndex, -1)
        XCTAssertFalse(view.activateSelected())

        view.select(delta: 1)
        XCTAssertEqual(view.selectedIndex, 3)
        XCTAssertEqual(view.loomView.runtime.value(of: "selectedIndex"), .int(3))
        XCTAssertTrue(view.activateSelected())

        view.select(delta: 1)
        XCTAssertEqual(view.selectedIndex, 4)
        XCTAssertTrue(view.activateSelected())

        view.select(delta: 1)
        XCTAssertEqual(view.selectedIndex, 6, "disabled .check at index 5 must be skipped")
        XCTAssertTrue(view.activateSelected())

        XCTAssertEqual(ran, [.stop, .open, .quit])

        view.select(delta: 1)
        XCTAssertEqual(view.selectedIndex, 0, "past the last row, focus wraps to the first stat tile")
        XCTAssertTrue(view.activateSelected())
        XCTAssertEqual(visited, [.model])

        view.select(delta: -1)
        XCTAssertEqual(view.selectedIndex, 6)
        XCTAssertTrue(view.activateSelected())
        XCTAssertEqual(ran.last, .quit)
    }

    func testStatusPanelLoomViewUpFromNothingChoosesLastRow() {
        let view = StatusPanelLoomView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 320))
        var ran: [StatusPanelCommand.Role] = []
        view.activate = { ran.append($0.role) }

        _ = view.update(sampleModel([
            [makeCommand(.stop), makeCommand(.open)],
            [makeCommand(.check), makeCommand(.quit)]
        ]))

        view.select(delta: -1)
        XCTAssertTrue(view.activateSelected())
        XCTAssertEqual(ran, [.quit])
    }

    func testStatusPanelLoomViewStatTileAndCommandTapsAndRelease() throws {
        let host = NSWindow(
            contentRect: NSMakeRect(0, 0, StatusPanelLoomView.width, 400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        let view = StatusPanelLoomView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 400))
        var ran: [StatusPanelCommand.Role] = []
        var visited: [(Section, String?)] = []
        var dismissCount = 0
        view.activate = { ran.append($0.role) }
        view.visit = { visited.append(($0.section, $0.focus)) }
        view.onDismiss = { dismissCount += 1 }

        let height = view.update(sampleModel([
            [makeCommand(.stop), makeCommand(.open)],
            [makeCommand(.check, enabled: false), makeCommand(.quit, shortcut: "⌘Q")]
        ]))
        let root = NSView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 400))
        host.contentView = root
        view.frame = NSMakeRect(0, 0, StatusPanelLoomView.width, height)
        root.addSubview(view)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        let stat0 = try XCTUnwrap(view.loomView.findTappable("status-stat-0"))
        let stat2 = try XCTUnwrap(view.loomView.findTappable("status-stat-2"))
        view.loomView.tap(stat0)
        view.loomView.tap(stat2)
        XCTAssertEqual(visited.map(\.0), [.model, .memory])
        XCTAssertEqual(visited.map(\.1), ["model.dailyLimit", "memory.list"])

        let stopRow = try XCTUnwrap(view.loomView.findTappable("status-cmd-stop"))
        let quitRow = try XCTUnwrap(view.loomView.findTappable("status-cmd-quit"))
        view.loomView.tap(stopRow)
        view.loomView.tap(quitRow)
        XCTAssertEqual(ran, [.stop, .quit])

        func windowPoint(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            view.convert(NSMakePoint(x, y), to: nil)
        }

        let first = StatusPanelLoomView.headerHeight + StatusPanelLoomView.tileHeight + 10 + 4
        XCTAssertTrue(view.release(at: windowPoint(160, first + StatusPanelLoomView.rowHeight * 0.5)))
        XCTAssertTrue(view.release(at: windowPoint(160, first + StatusPanelLoomView.rowHeight * 1.5)))
        XCTAssertEqual(ran, [.stop, .quit, .stop, .open])

        XCTAssertFalse(view.release(at: windowPoint(160, 30)), "header is not a button")
        let second = first + StatusPanelLoomView.rowHeight * 2 + 4 + 8 + 4
        XCTAssertFalse(view.release(at: windowPoint(160, second + StatusPanelLoomView.rowHeight * 0.5)), "disabled row does nothing")
        XCTAssertTrue(view.release(at: windowPoint(160, second + StatusPanelLoomView.rowHeight * 1.5)))
        XCTAssertEqual(ran, [.stop, .quit, .stop, .open, .quit])

        view.loomView.onEmit?("dismiss", [])
        XCTAssertEqual(dismissCount, 1)
    }

    func testStatusPanelLoomViewHostsBrainOnlyWhileInWindow() {
        let view = StatusPanelLoomView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 400))
        view.brainView.motionEnabledOverride = true
        _ = view.update(sampleModel([[makeCommand(.stop), makeCommand(.open)], [makeCommand(.check), makeCommand(.quit)]]))

        XCTAssertNil(view.brainView.mind, "nothing animates before the panel is in a window")
        XCTAssertFalse(view.brainView.iconView.isHidden)

        let host = NSWindow(
            contentRect: NSMakeRect(0, 0, StatusPanelLoomView.width, 400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        let root = NSView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 400))
        host.contentView = root
        root.addSubview(view)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertTrue(view.brainView.isDescendant(of: view.loomView))
        XCTAssertNotNil(view.brainView.mind)
        XCTAssertTrue(view.brainView.iconView.isHidden)

        view.removeFromSuperview()
        XCTAssertNil(view.brainView.mind, "removing the panel leaves no brain running")
        XCTAssertFalse(view.brainView.iconView.isHidden)
    }

    // MARK: - PickerLoomPanel

    func testPickerSearchUsesTheLegacyCapsuleAndNativeClear() throws {
        let picker = PickerLoomPanel(
            title: "Model",
            options: [.init(id: "alpha", title: "Alpha"), .init(id: "beta", title: "Beta")],
            selectedID: nil,
            copy: Self.modelPickerCopy,
            choose: { _ in }
        )
        let window = NSWindow(contentRect: picker.hostView.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = picker.hostView
        let loom = picker.loomView
        loom.updateNow()
        let capsule = try XCTUnwrap(loom.element(id: "picker-search-capsule"))
        let field = try XCTUnwrap(loom.element(id: "picker-search"))
        let search = try XCTUnwrap(loom.nativeView(for: field) as? LoomSearchView)
        let rectangle = NSRect(x: 20, y: 58, width: 360, height: 30)
        XCTAssertEqual(loom.absoluteFrame(capsule), rectangle)
        XCTAssertEqual(loom.absoluteFrame(field), rectangle)
        XCTAssertTrue(loom.focusField(id: "picker-search"))
        XCTAssertTrue(window.firstResponder === search.textInput)

        search.textInput.string = "beta"
        search.textDidChange(Notification(name: NSText.didChangeNotification, object: search.textInput))
        XCTAssertEqual(picker.results.map(\.id), ["beta"])
        search.cancelSearch()
        XCTAssertEqual(picker.results.map(\.id), ["alpha", "beta"])
    }

    func testPickerLoomPanelRendersOptionsDeduplicatesAndSelectsCurrentOptionFirst() throws {
        var chosen: [String] = []
        let options: [PickerLoomPanel.Option] = [
            .init(id: "saved/model", title: "saved/model", subtitle: "Saved", badge: "Current"),
            .init(id: "openai/gpt-5-mini", title: "openai/gpt-5-mini", subtitle: "OpenAI", badge: "Fast"),
            .init(id: "anthropic/claude-sonnet-5.5", title: "anthropic/claude-sonnet-5.5", subtitle: "Anthropic"),
            .init(id: "openai/gpt-5-mini", title: "openai/gpt-5-mini")
        ]
        let picker = PickerLoomPanel(
            title: "Model",
            options: options,
            selectedID: "openai/gpt-5-mini",
            copy: Self.modelPickerCopy
        ) {
            chosen.append($0)
        }

        XCTAssertEqual(picker.results.map(\.id), ["saved/model", "openai/gpt-5-mini", "anthropic/claude-sonnet-5.5"])
        XCTAssertEqual(picker.highlightedIndex, 1, "current selectedID is highlighted first")
        XCTAssertEqual(picker.loomView.runtime.value(of: "highlightedIndex"), .int(1))
        XCTAssertEqual(picker.loomView.runtime.value(of: "title"), .string("Model"))
        XCTAssertEqual(picker.loomView.runtime.value(of: "searchPlaceholder"), .string("Search models"))

        guard case let .list(renderedOptions)? = picker.loomView.runtime.value(of: "options") else {
            return XCTFail("Expected options list in Picker Loom state")
        }
        XCTAssertEqual(renderedOptions.count, 3)
        if case let .record(second) = renderedOptions[1] {
            XCTAssertEqual(second.dictionary["id"], .string("openai/gpt-5-mini"))
            XCTAssertEqual(second.dictionary["subtitle"], .string("OpenAI"))
            XCTAssertEqual(second.dictionary["badge"], .string("Fast"))
            XCTAssertEqual(second.dictionary["selected"], .bool(true))
        } else {
            XCTFail("Expected record for rendered option")
        }

        XCTAssertTrue(picker.activateHighlighted())
        XCTAssertTrue(chosen.isEmpty, "selecting the already-selected option does not invoke choose")

        picker.moveSelection(delta: 1)
        XCTAssertEqual(picker.highlightedIndex, 2)
        XCTAssertTrue(picker.activateHighlighted())
        XCTAssertEqual(chosen, ["anthropic/claude-sonnet-5.5"])
    }

    func testPickerLoomPanelFiltersModelsLanguageLabelsAndLocaleIDs() throws {
        var chosenModels: [String] = []
        let modelPicker = PickerLoomPanel(
            title: "Fast model",
            options: [
                .init(id: "", title: "Same as main model"),
                .init(id: "openai/gpt-5-mini", title: "openai/gpt-5-mini"),
                .init(id: "anthropic/claude-sonnet-5.5", title: "anthropic/claude-sonnet-5.5")
            ],
            selectedID: "openai/gpt-5-mini",
            copy: Self.modelPickerCopy
        ) {
            chosenModels.append($0)
        }

        XCTAssertEqual(modelPicker.results.first?.id, "")
        XCTAssertEqual(modelPicker.highlightedIndex, 1)

        modelPicker.filter("same main")
        XCTAssertEqual(modelPicker.results.map(\.id), [""])
        XCTAssertEqual(modelPicker.highlightedIndex, 0)
        XCTAssertTrue(modelPicker.activateHighlighted())
        XCTAssertEqual(chosenModels, [""])

        var chosenLanguages: [String] = []
        let languagePicker = PickerLoomPanel(
            title: "Language",
            options: [
                .init(id: "", title: "Automatic"),
                .init(id: "en-US", title: "English (United States)"),
                .init(id: "fr-CA", title: "Français (Canada)")
            ],
            selectedID: "",
            copy: Self.languagePickerCopy
        ) {
            chosenLanguages.append($0)
        }

        XCTAssertEqual(languagePicker.highlightedIndex, 0)

        languagePicker.filter("francais")
        XCTAssertEqual(languagePicker.results.map(\.id), ["fr-CA"])
        XCTAssertEqual(languagePicker.highlightedIndex, 0)

        languagePicker.filter("en-US")
        XCTAssertEqual(languagePicker.results.map(\.title), ["English (United States)"])
        XCTAssertTrue(languagePicker.activateHighlighted())
        XCTAssertEqual(chosenLanguages, ["en-US"])
    }

    func testPickerLoomPanelSearchesSharedLabelsAndSubtitlesAcrossTerms() {
        let picker = PickerLoomPanel(
            title: "Model",
            options: [
                .init(id: "alpha/one", title: "alpha/one", subtitle: "Local"),
                .init(id: "alpha/two", title: "Second", subtitle: "Remote"),
                .init(id: "Cafe\u{301}/three", title: "Café/three")
            ],
            selectedID: "alpha/two",
            copy: Self.modelPickerCopy
        ) { _ in }

        picker.filter("LOCAL\tone")
        XCTAssertEqual(picker.results.map(\.id), ["alpha/one"])
        picker.filter("alpha second")
        XCTAssertEqual(picker.results.map(\.id), ["alpha/two"])
        picker.filter("\u{301}/three")
        XCTAssertEqual(picker.results.map(\.title), ["Café/three"])
        picker.filter(" \n ")
        XCTAssertEqual(picker.results, picker.options)
        XCTAssertEqual(picker.highlightedIndex, 1)
    }

    func testPickerLoomPanelHandlesEmptyStateTapsAndEscape() throws {
        var chosen: [String] = []
        var dismissCount = 0
        let picker = PickerLoomPanel(
            title: "Model",
            options: [
                .init(id: "saved/model", title: "saved/model"),
                .init(id: "openai/gpt-5-mini", title: "openai/gpt-5-mini")
            ],
            selectedID: "saved/model",
            copy: Self.modelPickerCopy
        ) {
            chosen.append($0)
        }
        picker.onDismiss = { dismissCount += 1 }

        picker.filter("no matches")
        XCTAssertTrue(picker.results.isEmpty)
        XCTAssertEqual(picker.highlightedIndex, -1)
        XCTAssertEqual(picker.loomView.runtime.value(of: "options"), .list([]))
        XCTAssertEqual(picker.loomView.runtime.value(of: "emptyTitle"), .string("No models found"))
        XCTAssertEqual(picker.loomView.runtime.value(of: "emptySubtitle"), .string("Try a different model or provider name."))
        XCTAssertFalse(picker.activateHighlighted())
        XCTAssertTrue(chosen.isEmpty)

        picker.filter("")
        XCTAssertEqual(picker.results.count, 2)
        XCTAssertEqual(picker.highlightedIndex, 0)

        picker.hostView.layoutSubtreeIfNeeded()
        picker.loomView.updateNow()

        let optionButton = try XCTUnwrap(picker.loomView.findTappable("picker-option-openai/gpt-5-mini"))
        picker.loomView.tap(optionButton)
        XCTAssertEqual(chosen, ["openai/gpt-5-mini"])

        picker.present(in: nil)
        XCTAssertTrue(picker.isOpen)
        let closeButton = try XCTUnwrap(picker.loomView.findTappable("picker-close"))
        picker.loomView.tap(closeButton)
        XCTAssertFalse(picker.isOpen)
        XCTAssertEqual(dismissCount, 1)

        picker.present(in: nil)
        XCTAssertTrue(picker.isOpen)
        if let escape = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false,
            keyCode: 53
        ) {
            XCTAssertTrue(picker.handleKeyEvent(escape))
        }
        XCTAssertFalse(picker.isOpen)
        XCTAssertEqual(dismissCount, 2)
    }

    func testPickerLoomPanelHeightScalingMatchesSettingsPicker() {
        let row = PickerLoomPanel.rowHeight
        XCTAssertEqual(PickerLoomPanel.height(options: 1), PickerLoomPanel.height(options: 3))
        XCTAssertEqual(PickerLoomPanel.height(options: 8) - PickerLoomPanel.height(options: 3), row * 5)
        XCTAssertEqual(PickerLoomPanel.height(options: 9), PickerLoomPanel.height(options: 500))
        XCTAssertEqual(PickerLoomPanel.height(options: 9) - PickerLoomPanel.height(options: 8), row / 2 - PickerLoomPanel.sideInset)
        XCTAssertEqual(PickerLoomPanel.panelHeight(options: 100, maxHeight: 300), 300)
    }

    func testPickerCentersInSettingsAndKeepsTheKeyboardHighlightVisible() throws {
        let parent = NSWindow(
            contentRect: NSRect(x: 120, y: 120, width: 850, height: 680),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        parent.isReleasedWhenClosed = false
        parent.orderFront(nil)
        defer { parent.orderOut(nil) }
        let host = try XCTUnwrap(parent.contentView)
        let picker = PickerLoomPanel(
            title: "Language",
            options: (0..<32).map { .init(id: "\($0)", title: "Language \($0)") },
            selectedID: nil, copy: Self.languagePickerCopy
        ) { _ in XCTFail("Moving the highlight must leave the selection alone") }
        defer { picker.close() }
        picker.present(in: parent)
        XCTAssertNil(parent.attachedSheet)
        XCTAssertTrue(picker.hostView.window === parent)
        XCTAssertTrue(parent.firstResponder === picker.loomView.textInputResponder(id: "picker-search"))

        parent.setContentSize(NSSize(width: 800, height: 500))
        host.layoutSubtreeIfNeeded()
        picker.loomView.updateNow()
        let bounds = picker.hostView.convert(picker.hostView.bounds, to: host)
        XCTAssertEqual(bounds.size, NSSize(width: 400, height: 380))
        XCTAssertEqual(bounds.midX, host.bounds.midX, accuracy: 1)
        XCTAssertEqual(bounds.midY, host.bounds.midY, accuracy: 1)
        let first = try XCTUnwrap(picker.loomView.element(id: "picker-option-0"))
        let second = try XCTUnwrap(picker.loomView.element(id: "picker-option-1"))
        XCTAssertEqual(picker.loomView.absoluteFrame(second).minY - picker.loomView.absoluteFrame(first).minY, 44)
        XCTAssertEqual(picker.loomView.runtime.value(of: "keyboardHighlight"), .bool(false))
        let search = try XCTUnwrap(picker.loomView.element(id: "picker-search"))
        let searchView = try XCTUnwrap(picker.loomView.nativeView(for: search))
        XCTAssertEqual(searchView.layer?.backgroundColor?.alpha, 0)
        #if arch(arm64)
        if #available(macOS 26.0, *) {
            let glass = picker.loomView.subviews.flatMap(\.subviews).compactMap { $0 as? NSGlassEffectView }
            XCTAssertTrue(glass.contains { $0.cornerRadius == 15 && $0.bounds.size == NSSize(width: 360, height: 30) })
        }
        #endif

        picker.moveSelection(delta: -1)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        let list = try XCTUnwrap(picker.loomView.scrollElement(id: "picker-list"))
        let last = try XCTUnwrap(picker.loomView.element(id: "picker-option-31"))
        XCTAssertEqual(picker.highlightedIndex, 31)
        XCTAssertEqual(picker.loomView.runtime.value(of: "keyboardHighlight"), .bool(true))
        XCTAssertGreaterThan(list.scrollOffset.y, 0)
        XCTAssertTrue(picker.loomView.absoluteFrame(list).contains(picker.loomView.absoluteFrame(last)))

        picker.filter("Language")
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(picker.highlightedIndex, 0)
        XCTAssertEqual(list.scrollOffset.y, 0)

        DictatorModals.closeAll(in: parent)
        XCTAssertFalse(picker.isOpen)
    }
}
