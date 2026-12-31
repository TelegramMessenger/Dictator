import AppKit
import HarnessCore
import LoomCore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AgentHarnessApp

@MainActor
final class SettingsSidebarLoomTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
    }

    private func previewState(named name: String) throws -> HarnessController.PreviewState {
        try XCTUnwrap(SettingsPagesTests.states.first { $0.0 == name }?.1, "Missing preview state \(name)")
    }

    private func findElement(id: String, in view: SettingsSidebarLoomView) -> Element? {
        view.loomView.element(id: id)
    }

    private func show(_ view: SettingsSidebarLoomView) -> NSWindow {
        let host = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = view
        addTeardownBlock { @MainActor in host.close() }
        return host
    }

    private func click(_ frame: NSRect, in view: SettingsSidebarLoomView, line: UInt = #line) throws {
        let host = try XCTUnwrap(view.window, line: line)
        let point = view.loomView.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
        let hit = try XCTUnwrap(view.hitTest(view.superview?.convert(point, from: nil) ?? point), line: line)
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1), line: line)
            if type == .leftMouseDown { hit.mouseDown(with: event) } else { hit.mouseUp(with: event) }
        }
    }

    private func click(_ id: String, in view: SettingsSidebarLoomView, line: UInt = #line) throws {
        try click(renderedFrame(id, in: view), in: view, line: line)
    }

    private func promptFrame(in view: SettingsSidebarLoomView, line: UInt = #line) throws -> NSRect {
        let field = try renderedFrame("sidebar-search", in: view)
        let root = try XCTUnwrap(view.loomView.layer, line: line)
        var waiting = [root], prompts: [NSRect] = []
        while let layer = waiting.popLast() {
            let frame = layer.convert(layer.bounds, to: root)
            if layer.sublayers?.count == 2, frame.width < field.width, field.contains(frame) { prompts.append(frame) }
            waiting += layer.sublayers ?? []
        }
        XCTAssertEqual(prompts.count, 1, line: line)
        return try XCTUnwrap(prompts.first, line: line).offsetBy(dx: -field.minX, dy: -field.minY)
    }

    // MARK: - Compilation

    func testStatusOnlyUpdateRetainsSectionRowsAndRepairsTheRuntimeSlot() throws {
        let view = SettingsSidebarLoomView(frame: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 640))
        var state = SettingsSidebarLoomView.State(
            selected: .overview,
            groups: SettingsSidebarLoomView.makeGroups(selected: .overview, badges: [.plugins: 2])
        )
        view.update(state)
        let groups = try XCTUnwrap(view.loomView.runtime.value(of: "groups"))

        view.loomView.runtime.set("groups", .list([]))
        state.status.title = "Checking"
        view.update(state)
        XCTAssertEqual(view.loomView.runtime.value(of: "groups"), groups)
        XCTAssertEqual(view.loomView.runtime.value(of: "statusTitle"), .string("Checking"))

        state.groups = SettingsSidebarLoomView.makeGroups(selected: .overview, badges: [.plugins: 3])
        view.update(state)
        let updated = try XCTUnwrap(view.loomView.runtime.value(of: "groups"))
        XCTAssertNotEqual(updated, groups)

        state.selected = .plugins
        view.update(state)
        XCTAssertNotEqual(view.loomView.runtime.value(of: "groups"), updated)
        XCTAssertNotNil(findElement(id: "sidebar-section-plugins", in: view))
    }

    func testSettingsSidebarDocumentCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "settings_sidebar")
        XCTAssertFalse(document.nodes.isEmpty)

        let slots = Set(document.state.map(\.name))
        let expectedSlots: Set<String> = [
            "query",
            "emptySearchText",
            "groups",
            "searchResults",
            "monochrome",
            "hoveredRowID",
            "statusTitle",
            "statusSubtitle",
            "statusColorKind",
            "statusSymbol",
            "statusActivity",
            "statusLabel",
            "statusCanOpen",
            "statusHint",
            "statusPressed"
        ]
        XCTAssertTrue(
            expectedSlots.isSubset(of: slots),
            "Missing settings_sidebar slots: \(expectedSlots.subtracting(slots))"
        )
    }

    // MARK: - Grouped Sections, Badges & Selection

    func testSettingsSidebarRendersGroupedSectionsBadgesAndSelection() throws {
        let view = SettingsSidebarLoomView(frame: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 640))
        XCTAssertEqual(view.loomView.backgroundToken, "clear")
        XCTAssertFalse(view.loomView.passesThroughUnpainted)
        XCTAssertFalse(view.isOpaque)

        var selectedSections: [Section] = []
        view.onSelectSection = { selectedSections.append($0) }

        let badges: [Section: Int] = [
            .overview: 2,
            .secrets: 3,
            .updates: 1
        ]
        var state = SettingsSidebarLoomView.State(
            query: "",
            selected: .overview,
            groups: SettingsSidebarLoomView.makeGroups(selected: .overview, badges: badges),
            searchResults: [],
            status: SettingsSidebarLoomView.Status(
                title: "Ready",
                subtitle: "Telegram connected",
                colorKind: "mint",
                symbol: "stop.fill",
                busy: false,
                label: "Stop the agent",
                canOpen: true
            )
        )
        view.update(state)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        guard case let .list(groupValues)? = view.loomView.runtime.value(of: "groups") else {
            return XCTFail("Expected groups list in runtime state")
        }
        XCTAssertEqual(groupValues.count, state.groups.count)

        _ = show(view)
        for section: Section in [.overview, .dictation, .model, .secrets, .updates] {
            selectedSections = []
            try click("sidebar-section-\(section.rawValue)", in: view)
            XCTAssertEqual(selectedSections, [section])
        }
        XCTAssertNil(findElement(id: "sidebar-no-results", in: view))

        XCTAssertNotNil(findElement(id: "sidebar-badge-overview", in: view))
        XCTAssertNotNil(findElement(id: "sidebar-badge-secrets", in: view))
        XCTAssertNotNil(findElement(id: "sidebar-badge-updates", in: view))
        XCTAssertNil(findElement(id: "sidebar-badge-model", in: view))

        selectedSections = []
        try click("sidebar-section-telegram", in: view)
        XCTAssertEqual(selectedSections, [.telegram])

        // Updating state.selected reconciles selected flag and selected/unselected icons.
        state.selected = .model
        view.update(state)
        view.loomView.updateNow()

        guard case let .list(updatedGroups)? = view.loomView.runtime.value(of: "groups") else {
            return XCTFail("Expected updated groups list")
        }
        var foundOverviewSelected: Bool?
        var foundOverviewIcon: String?
        var foundModelSelected: Bool?
        var foundModelIcon: String?
        var foundModelSelectedIcon: String?
        for groupValue in updatedGroups {
            guard case let .record(groupRecord) = groupValue,
                  case let .list(items)? = groupRecord.dictionary["items"] else { continue }
            for itemValue in items {
                guard case let .record(item) = itemValue,
                      case let .string(id)? = item.dictionary["id"] else { continue }
                if id == Section.overview.rawValue {
                    if case let .bool(selected)? = item.dictionary["selected"] {
                        foundOverviewSelected = selected
                    }
                    foundOverviewIcon = item.dictionary["icon"]?.asString
                } else if id == Section.model.rawValue {
                    if case let .bool(selected)? = item.dictionary["selected"] {
                        foundModelSelected = selected
                    }
                    foundModelIcon = item.dictionary["icon"]?.asString
                    foundModelSelectedIcon = item.dictionary["selectedIcon"]?.asString
                }
            }
        }
        XCTAssertEqual(foundOverviewSelected, false)
        XCTAssertEqual(foundOverviewIcon, SettingsSidebarLoomView.iconName(for: .overview, selected: false))
        XCTAssertEqual(foundModelSelected, true)
        // Rows always draw unselected; the selection pill draws the selected icon.
        XCTAssertEqual(foundModelIcon, SettingsSidebarLoomView.iconName(for: .model, selected: false))
        XCTAssertEqual(foundModelSelectedIcon, SettingsSidebarLoomView.iconName(for: .model, selected: true))
    }

    // MARK: - Search Filtering & Result Emission

    func testSettingsSidebarSearchFilteringResultEmissionAndClear() throws {
        let view = SettingsSidebarLoomView(frame: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 640))
        var opened: [(Section, String?)] = []
        var queries: [String] = []
        view.onOpenSearchResult = { section, focus in
            opened.append((section, focus))
        }
        view.onSearchChange = { query in
            queries.append(query)
        }

        let results = SettingsSidebarLoomView.makeSearchResults(for: "telegram", setupDone: true)
        XCTAssertFalse(results.isEmpty)
        let focusedResult = try XCTUnwrap(results.first { $0.focus != nil })

        let state = SettingsSidebarLoomView.State(
            query: "telegram",
            selected: .overview,
            groups: SettingsSidebarLoomView.makeGroups(selected: .overview),
            searchResults: results,
            status: SettingsSidebarLoomView.Status(title: "Ready", subtitle: "Telegram connected", colorKind: "mint")
        )
        view.update(state)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertNil(findElement(id: "sidebar-section-overview", in: view), "grouped sections hide while searching")
        XCTAssertNil(findElement(id: "sidebar-no-results", in: view))

        _ = show(view)
        try click("sidebar-result-\(focusedResult.id)", in: view)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened.first?.0, focusedResult.section)
        XCTAssertEqual(opened.first?.1, focusedResult.focus)

        let element = try XCTUnwrap(findElement(id: "sidebar-search", in: view))
        let search = try XCTUnwrap(view.loomView.searchField(for: element))
        XCTAssertEqual(search.query, "telegram")
        view.focusSearch()
        XCTAssertTrue(view.window?.firstResponder === search.textInput)
        XCTAssertTrue(search.textView(search.textInput, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(opened.count, 2)
        XCTAssertEqual(opened.last?.0, results.first?.section)
        XCTAssertEqual(opened.last?.1, results.first?.focus)

        search.cancelSearch()
        view.loomView.updateNow()
        XCTAssertEqual(view.loomView.runtime.value(of: "query"), .string(""))
        XCTAssertEqual(queries.last, "")
    }

    func testSettingsSidebarEmptySearchState() throws {
        let view = SettingsSidebarLoomView(frame: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 640))
        var opened: [(Section, String?)] = []
        view.onOpenSearchResult = { opened.append(($0, $1)) }

        let state = SettingsSidebarLoomView.State(
            query: "zzzz-no-match",
            selected: .overview,
            groups: SettingsSidebarLoomView.makeGroups(selected: .overview),
            searchResults: [],
            status: SettingsSidebarLoomView.Status(title: "Stopped", subtitle: "Telegram not connected", colorKind: "gray")
        )
        view.update(state)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertNotNil(findElement(id: "sidebar-no-results", in: view))
        XCTAssertEqual(
            view.loomView.runtime.value(of: "emptySearchText"),
            .string(L10n.tr("settingsWindow.no.settings.match", L10n.argument("zzzz-no-match")))
        )
        XCTAssertNil(findElement(id: "sidebar-section-overview", in: view))

        view.loomView.onEmit?("submitSearch", [])
        XCTAssertTrue(opened.isEmpty, "submitSearch does nothing when searchResults is empty")
    }

    // MARK: - Status Card

    func testSettingsSidebarStatusCardUpdatesAndActionEmission() throws {
        let view = SettingsSidebarLoomView(frame: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 640))
        var finishRipple: (() -> Void)?
        view.loomView.runtime.actionTimerClock = { _, _, fire in
            finishRipple = fire
            return { finishRipple = nil }
        }
        var actionCount = 0
        var openCount = 0
        view.onStatusAction = { actionCount += 1 }
        view.onOpenStatus = { openCount += 1 }

        // First-run (unpaired): cannot open status, no action button.
        let firstRunController = HarnessController.preview(try previewState(named: "first-run"))
        let firstRunStatus = SettingsSidebarLoomView.makeStatus(for: firstRunController)
        XCTAssertFalse(firstRunStatus.canOpen)
        XCTAssertNil(firstRunStatus.symbol)

        view.update(SettingsSidebarLoomView.State(
            selected: .overview,
            groups: SettingsSidebarLoomView.makeGroups(selected: .overview),
            status: firstRunStatus
        ))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertNil(findElement(id: "sidebar-status-action", in: view))
        view.loomView.onEmit?("openStatus", [])
        XCTAssertEqual(openCount, 0, "openStatus must be ignored when statusCanOpen is false")

        // Ready (paired & running): can open status, stop button present.
        var readyPreview = try previewState(named: "ready")
        readyPreview.running = true
        let readyController = HarnessController.preview(readyPreview)
        let readyStatus = SettingsSidebarLoomView.makeStatus(for: readyController)
        XCTAssertTrue(readyStatus.canOpen)
        XCTAssertEqual(readyStatus.symbol, "stop.fill")
        XCTAssertEqual(readyStatus.colorKind, "mint")
        XCTAssertFalse(readyStatus.busy)

        view.update(SettingsSidebarLoomView.State(
            selected: .overview,
            groups: SettingsSidebarLoomView.makeGroups(selected: .overview),
            status: readyStatus
        ))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertNotNil(findElement(id: "sidebar-status-dot", in: view))
        XCTAssertNil(findElement(id: "sidebar-status-spinner", in: view))

        let actionIcon = try XCTUnwrap(findElement(id: "sidebar-status-action-icon", in: view))
        XCTAssertEqual(view.loomView.absoluteFrame(actionIcon).size, CGSize(width: 11, height: 11))
        _ = show(view)
        try click("sidebar-status-action", in: view)
        XCTAssertEqual(actionCount, 1)

        try click(renderedFrame("sidebar-status-title", in: view), in: view)
        XCTAssertEqual(openCount, 1)

        let statusCard = try XCTUnwrap(findElement(id: "sidebar-status-card", in: view))
        let statusFrame = view.loomView.absoluteFrame(statusCard)
        XCTAssertEqual(statusFrame, NSRect(x: 10, y: 578, width: 200, height: 52))

        var busyStatus = readyStatus
        busyStatus.busy = true
        busyStatus.ready = false
        busyStatus.symbol = nil
        view.update(SettingsSidebarLoomView.State(
            selected: .overview,
            groups: SettingsSidebarLoomView.makeGroups(selected: .overview),
            status: busyStatus
        ))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        let spinner = try XCTUnwrap(findElement(id: "sidebar-status-spinner", in: view))
        let dot = try XCTUnwrap(findElement(id: "sidebar-status-dot", in: view))
        let title = try XCTUnwrap(findElement(id: "sidebar-status-title", in: view))
        let pulse = try XCTUnwrap(findElement(id: "sidebar-status-pulse", in: view))
        XCTAssertEqual(view.loomView.absoluteFrame(spinner).midX, statusFrame.maxX - 24, accuracy: 0.5)
        XCTAssertEqual(view.loomView.absoluteFrame(spinner).midY, statusFrame.midY, accuracy: 0.5)
        XCTAssertEqual(view.loomView.absoluteFrame(dot).minX, statusFrame.minX + 10, accuracy: 0.5)
        XCTAssertEqual(view.loomView.absoluteFrame(dot).midY, view.loomView.absoluteFrame(title).midY, accuracy: 0.5)
        XCTAssertEqual(view.loomView.absoluteFrame(title).minX, statusFrame.minX + 26, accuracy: 0.5)
        XCTAssertEqual(pulse.style.keyframes?.values["scale"], [1, 2.6])
        XCTAssertNil(findElement(id: "sidebar-status-action", in: view))

        view.setFrameSize(NSSize(width: SettingsSidebarLoomView.width, height: 600))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        XCTAssertEqual(try view.loomView.absoluteFrame(XCTUnwrap(findElement(id: "sidebar-status-card", in: view))), NSRect(x: 10, y: 538, width: 200, height: 52))

        view.loomView.runtime.set("reduceStatusMotion", .bool(false))
        view.update(SettingsSidebarLoomView.State(selected: .overview, status: readyStatus))
        XCTAssertNil(findElement(id: "sidebar-status-pulse", in: view))
        let ripple = try XCTUnwrap(findElement(id: "sidebar-status-ripple-first", in: view))
        let readyDot = try XCTUnwrap(findElement(id: "sidebar-status-dot", in: view))
        XCTAssertEqual(view.loomView.absoluteFrame(ripple), view.loomView.absoluteFrame(readyDot))
        XCTAssertNotNil(findElement(id: "sidebar-status-ripple-second", in: view))
        try XCTUnwrap(finishRipple)()
        view.loomView.updateNow()
        XCTAssertNil(findElement(id: "sidebar-status-ripple-first", in: view))
        XCTAssertNil(findElement(id: "sidebar-status-ripple-second", in: view))

        // Setup-failed preview variant renders cleanly.
        let failedController = HarnessController.preview(try previewState(named: "setup-failed"))
        let failedStatus = SettingsSidebarLoomView.makeStatus(for: failedController)
        view.update(SettingsSidebarLoomView.State(
            selected: .overview,
            groups: SettingsSidebarLoomView.makeGroups(selected: .overview),
            status: failedStatus
        ))
        view.loomView.updateNow()
        XCTAssertEqual(view.loomView.runtime.value(of: "statusTitle"), .string(failedStatus.title))
    }

    // MARK: - Focus & Theme

    func testSettingsSidebarFocusSearchAndThemeUpdate() throws {
        let host = NSWindow(
            contentRect: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 640),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let view = SettingsSidebarLoomView(frame: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 640))
        host.contentView = view
        view.update(SettingsSidebarLoomView.State(
            selected: .overview,
            groups: SettingsSidebarLoomView.makeGroups(selected: .overview),
            status: SettingsSidebarLoomView.Status(title: "Ready", subtitle: "Telegram connected", colorKind: "mint")
        ))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        let element = try XCTUnwrap(findElement(id: "sidebar-search", in: view))
        let search = try XCTUnwrap(view.loomView.searchField(for: element))
        XCTAssertEqual(search.frame, NSRect(x: 10, y: 43, width: SettingsSidebarLoomView.width - 20, height: 30))
        XCTAssertEqual(try promptFrame(in: view).midX, search.bounds.midX, accuracy: 0.5)

        view.focusSearch()
        XCTAssertTrue(host.firstResponder === search.textInput)
        XCTAssertEqual(search.state, .focus)
        view.loomView.updateNow()
        let prompt = try promptFrame(in: view)
        XCTAssertEqual(prompt.minX, 10, accuracy: 0.5)
        let inHost = try XCTUnwrap(search.host).convert(CGPoint.zero, from: search.textInput)
        let textOrigin = CGPoint(x: inHost.x - search.frame.minX, y: inHost.y - search.frame.minY)
        let caretX = textOrigin.x + search.textInput.textContainerOrigin.x + (search.textInput.textContainer?.lineFragmentPadding ?? 0)
        XCTAssertEqual(caretX, prompt.minX + 28, accuracy: 1)

        var query: String?
        view.onSearchChange = { query = $0 }
        search.textInput.string = "model"
        search.textDidChange(Notification(name: NSText.didChangeNotification, object: search.textInput))
        XCTAssertEqual(query, "model")
        search.cancelSearch()
        XCTAssertEqual(query, "")
        XCTAssertTrue(host.makeFirstResponder(nil))
        view.loomView.updateNow()
        XCTAssertEqual(try promptFrame(in: view).midX, search.bounds.midX, accuracy: 0.5)

        view.updateTheme()
        XCTAssertEqual(view.loomView.backgroundToken, "clear")
        XCTAssertNotNil(view.loomView.theme.images?(SettingsSidebarLoomView.iconName(for: .overview, selected: false)))
        XCTAssertNotNil(view.loomView.theme.images?(SettingsSidebarLoomView.iconName(for: .overview, selected: true)))
    }

    // MARK: - Icon Frames & Selection Pill

    private func sidebarState(selected: Section, query: String = "", badges: [Section: Int] = [:]) -> SettingsSidebarLoomView.State {
        SettingsSidebarLoomView.State(
            query: query,
            selected: selected,
            groups: SettingsSidebarLoomView.makeGroups(selected: selected, badges: badges),
            searchResults: SettingsSidebarLoomView.makeSearchResults(for: query, setupDone: true),
            status: SettingsSidebarLoomView.Status(title: "Ready", subtitle: "Telegram connected", colorKind: "mint")
        )
    }

    func testSettingsSidebarIconFrameIsInSidebarCoordinates() throws {
        let view = SettingsSidebarLoomView(frame: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 600))
        view.update(sidebarState(selected: .overview))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        let overview = try XCTUnwrap(view.iconFrame(for: .overview))
        XCTAssertEqual(overview.width, 22, accuracy: 0.5)
        XCTAssertEqual(overview.height, 22, accuracy: 0.5)
        XCTAssertTrue(view.bounds.contains(overview), "\(overview) outside \(view.bounds)")
        XCTAssertEqual(overview.minY, 90, accuracy: 0.5)
        // Row padding 10 + 8 inside the row.
        XCTAssertEqual(overview.minX, 18, accuracy: 0.5)

        let row = try XCTUnwrap(findElement(id: "sidebar-section-overview", in: view))
        let rowFrame = view.convert(view.loomView.renderedFrame(row), from: view.loomView)
        XCTAssertEqual(overview.midY, rowFrame.midY, accuracy: 0.5)

        let dictation = try XCTUnwrap(view.iconFrame(for: .dictation))
        XCTAssertGreaterThan(dictation.minY, overview.minY)

        view.update(sidebarState(selected: .overview, query: "model"))
        view.loomView.updateNow()
        XCTAssertNil(view.iconFrame(for: .overview))
    }

    func testSettingsSidebarIconFrameFollowsScrollViewport() throws {
        let view = SettingsSidebarLoomView(frame: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 260))
        view.update(sidebarState(selected: .overview))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        let viewport = try renderedFrame("sidebar-scroll", in: view)
        var hidden = 0
        for section in Section.groups.flatMap(\.1) {
            let icon = try renderedFrame("sidebar-icon-\(section.rawValue)", in: view)
            let frame = view.iconFrame(for: section)
            if viewport.intersects(icon) {
                XCTAssertEqual(frame, icon, "\(section)")
            } else {
                XCTAssertNil(frame, "\(section)")
                hidden += 1
            }
        }
        XCTAssertGreaterThan(hidden, 0, "a short sidebar should scroll some icons out of view")
    }

    private func renderedFrame(_ id: String, in view: SettingsSidebarLoomView) throws -> NSRect {
        view.loomView.renderedFrame(try XCTUnwrap(view.loomView.element(id: id), "missing \(id)"))
    }

    func testSettingsSidebarSelectionPillOverlaysSelectedRow() throws {
        let view = SettingsSidebarLoomView(frame: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 640))
        _ = show(view)
        var clicked: [Section] = []
        view.onSelectSection = { clicked.append($0) }
        view.update(sidebarState(selected: .overview, badges: [.model: 2]))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        XCTAssertEqual(view.loomView.runtime.value(of: "selectionSlides"), .bool(false), "first render must not slide")

        func assertPill(on section: Section, line: UInt = #line) throws {
            let pill = try renderedFrame("sidebar-selection", in: view)
            let row = try renderedFrame("sidebar-section-\(section.rawValue)", in: view)
            XCTAssertEqual(pill, row.insetBy(dx: 0, dy: 2), line: line)
            XCTAssertEqual(pill.minX, 10, accuracy: 0.5, line: line)
            XCTAssertEqual(pill.width, SettingsSidebarLoomView.width - 20, accuracy: 0.5, line: line)
            XCTAssertEqual(pill.height, 30, accuracy: 0.5, line: line)
            // The selected-style copy lines up with the real rows underneath.
            XCTAssertEqual(try renderedFrame("sidebar-selection-content", in: view).origin,
                           try renderedFrame("sidebar-rows", in: view).origin, line: line)
            // Clicks over the pill reach the row below.
            clicked = []
            try click(pill, in: view, line: line)
            XCTAssertEqual(clicked, [section], line: line)
        }
        try assertPill(on: .overview)

        view.update(sidebarState(selected: .model, badges: [.model: 2]))
        view.loomView.updateNow()
        try assertPill(on: .model)
        // Without a visible window the change lands at once.
        XCTAssertEqual(view.loomView.runtime.value(of: "selectionSlides"), .bool(false))

        view.update(sidebarState(selected: .model, query: "model"))
        view.loomView.updateNow()
        XCTAssertNil(view.loomView.element(id: "sidebar-selection"))
        view.update(sidebarState(selected: .model))
        view.loomView.updateNow()
        try assertPill(on: .model)
    }

    func testSettingsSidebarSelectionSlideIsGatedByVisibleWindow() throws {
        let host = NSWindow(
            contentRect: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 640),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        host.isReleasedWhenClosed = false
        defer { host.close() }
        let view = SettingsSidebarLoomView(frame: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 640))
        host.contentView = view
        host.orderFrontRegardless()
        view.update(sidebarState(selected: .overview))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        XCTAssertEqual(view.loomView.runtime.value(of: "selectionSlides"), .bool(false))

        view.update(sidebarState(selected: .model))
        view.loomView.updateNow()
        let expected = SettingsMotion.enabled && host.occlusionState.contains(.visible)
        XCTAssertEqual(view.loomView.runtime.value(of: "selectionSlides"), .bool(expected))
    }

    func testSettingsSidebarSelectionPillSpringsWithCounterMovingContent() throws {
        // Headless runs never report a visible window, so drive the document's gate directly.
        let view = SettingsSidebarLoomView(frame: NSMakeRect(0, 0, SettingsSidebarLoomView.width, 640))
        view.update(sidebarState(selected: .overview))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        let rows = try renderedFrame("sidebar-rows", in: view)
        let modelY = try renderedFrame("sidebar-section-model", in: view).minY - rows.minY
        view.loomView.runtime.set("selectionSlides", .bool(true))
        view.loomView.runtime.set("selectionY", .double(Double(modelY)))
        view.loomView.updateNow()

        func slide(_ id: String) throws -> CAKeyframeAnimation {
            let moves = view.loomView.attachmentLayers(id: id).flatMap { layer in
                (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CAKeyframeAnimation }
            }.filter { $0.keyPath == "transform.translation.y" }
            XCTAssertEqual(moves.count, 1, id)
            return try XCTUnwrap(moves.first, id)
        }
        func samples(_ move: CAKeyframeAnimation) throws -> [Double] {
            try XCTUnwrap(move.values as? [NSNumber]).map(\.doubleValue)
        }
        let pill = try slide("sidebar-selection"), content = try slide("sidebar-selection-content")
        for (move, distance) in try [(pill, samples(pill)), (content, samples(content))] {
            let times = try XCTUnwrap(move.keyTimes).map { $0.doubleValue * move.duration }
            let first = try XCTUnwrap(distance.first), last = try XCTUnwrap(distance.last)
            XCTAssertGreaterThan(abs(first - last), 50)
            XCTAssertGreaterThan(times.count, 10)
            let (stiffness, damping, mass) = (330.0, 30.0, 1.0)
            let decay = damping / (2 * mass), turn = (stiffness / mass - decay * decay).squareRoot()
            for (time, value) in zip(times, distance) {
                let left = exp(-decay * time) * (cos(turn * time) + decay / turn * sin(turn * time))
                XCTAssertEqual((value - last) / (first - last), left, accuracy: 0.01, "at \(time)")
            }
        }
        for (down, up) in try zip(samples(pill), samples(content)) {
            XCTAssertEqual(down, -up, accuracy: 0.5, "pill content should counter-move")
        }

        // A hover-only update keeps the slide running.
        view.loomView.runtime.set("hoveredRowID", .string("secrets"))
        view.loomView.updateNow()
        XCTAssertEqual(try samples(slide("sidebar-selection")), try samples(pill), "hover update must not cut the slide")
    }
}
