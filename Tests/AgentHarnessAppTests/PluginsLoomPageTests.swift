import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp
@testable import HarnessCore

@MainActor
final class PluginsLoomPageTests: XCTestCase {
    private var defaultsSuiteName: String!
    private var testDefaults: UserDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
        defaultsSuiteName = "plugins-loom-tests-\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: defaultsSuiteName)
    }

    override func tearDownWithError() throws {
        if let defaultsSuiteName {
            UserDefaults.standard.removePersistentDomain(forName: defaultsSuiteName)
        }
        testDefaults = nil
        defaultsSuiteName = nil
        try super.tearDownWithError()
    }

    private func previewState(named name: String) throws -> HarnessController.PreviewState {
        try XCTUnwrap(SettingsPagesTests.states.first { $0.0 == name }?.1, "Missing preview state \(name)")
    }

    private func recordField(_ field: String, in record: Value) -> Value? {
        guard case let .record(fields) = record else { return nil }
        return fields[field]
    }

    private func makePage(
        controller: HarnessController,
        state: PluginsPageState = PluginsPageState(),
        openSection: @escaping @MainActor (Section) -> Void = { _ in },
        invalidate: @escaping () -> Void = {}
    ) -> PluginsLoomPage {
        let page = PluginsLoomPage(
            controller: controller,
            state: state,
            openSection: openSection,
            invalidate: invalidate
        )
        page.defaults = testDefaults
        page.refreshTab = { _ in }
        return page
    }

    func testTypingInSearchRemovesOldRowsBeforeShowingFilteredRows() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        controller.integrations = [
            HarnessIntegration(id: "weather", name: "Weather", summary: "Local forecasts", secrets: [], setup: "", guide: "", custom: false),
            HarnessIntegration(id: "gmail", name: "Gmail", summary: "Read Gmail", secrets: [], setup: "", guide: "", custom: false)
        ]
        let state = PluginsPageState()
        state.tab = .services
        weak var pageView: DictatorLoomPageView?
        let page = makePage(controller: controller, state: state, invalidate: { pageView?.syncState() })
        let view = try DictatorLoomPageView(page: page, frame: NSRect(x: 0, y: 0, width: 760, height: 680))
        pageView = view
        var time: CFTimeInterval = 100
        view.now = { time }
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        defer { window.contentView = nil }
        let loom = view.loomView
        loom.updateNow()
        func titleLayer(_ id: String, text: String) throws -> CALayer {
            let row = try XCTUnwrap(loom.element(id: id))
            var title: CALayer?
            row.forEachDescendant { element in
                if element.kind == .text, element.style.text == text { title = element.renderObject as? CALayer }
            }
            return try XCTUnwrap(title)
        }
        let weather = try titleLayer("service-weather", text: "Weather")
        let gmail = try titleLayer("service-gmail", text: "Gmail")
        let field = try XCTUnwrap(loom.element(id: "plugins-search"))
        let search = try XCTUnwrap(loom.nativeView(for: field) as? LoomSearchView)
        time += DictatorLoomPageView.settleDelay + 0.05

        search.setString("gmail")
        XCTAssertEqual(state.query, "gmail")
        XCTAssertNil(loom.element(id: "service-weather"))
        XCTAssertNil(weather.superlayer)
        XCTAssertTrue(try titleLayer("service-gmail", text: "Gmail") === gmail)
        XCTAssertNil(gmail.animation(forKey: "position"))
        XCTAssertTrue(loom.nativeView(for: field) === search)

        search.cancelSearch()
        XCTAssertEqual(state.query, "")
        XCTAssertNotNil(loom.element(id: "service-weather"))
        XCTAssertTrue(loom.nativeView(for: field) === search)
    }

    func testPluginsDocumentCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "plugins")
        XCTAssertFalse(document.nodes.isEmpty)

        let slotNames = Set(document.state.map(\.name))
        let expected: Set<String> = [
            "tabTitles",
            "tabIndex",
            "query",
            "servicesFilterTitle",
            "showsRebuildVM",
            "canRebuildVM",
            "emptyText",
            "ruleTitles",
            "forYouChips",
            "forYouProfiles",
            "addingCustom",
            "customAddress",
            "customHintIcon",
            "customHintText",
            "customName",
            "customNamePlaceholder",
            "customIsLocal",
            "customSecrets",
            "canConnectCustom",
            "appsMacApps",
            "showsClaudeCode",
            "claudeSubtitle",
            "claudeMode",
            "claudeReady",
            "claudeEnabled",
            "claudeAskEachTask",
            "claudeAllowShell",
            "claudeModelTitle",
            "claudeFolders",
            "claudeJobs",
            "connectedApps",
            "onlinePresets",
            "localPresets",
            "showAllAppsTitle",
            "serviceCategories",
            "activeSecretKey",
            "secretDraft",
            "phoneKeyDraft",
            "phoneKeyPlaceholder",
            "phoneFromDraft",
            "phoneTestNumber",
            "addOns",
            "showsLog"
        ]
        XCTAssertTrue(expected.isSubset(of: slotNames))
    }

    func testRendersAndSyncsAcrossAllTabsAndPreviewStates() throws {
        let targetNames = ["first-run", "ready"]
        for name in targetNames {
            let preview = try previewState(named: name)
            for tab in PluginsPageState.Tab.allCases {
                let controller = HarnessController.preview(preview)
                let state = PluginsPageState()
                state.tab = tab
                let page = makePage(controller: controller, state: state)
                let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))

                view.layoutSubtreeIfNeeded()
                view.loomView.updateNow()
                view.syncState()
                view.updateTheme()

                XCTAssertEqual(view.page.screenID, "plugins", "\(name)-\(tab)")
                XCTAssertEqual(view.loomView.runtime.value(of: "tabIndex"), .int(tab.rawValue), "\(name)-\(tab)")
                if case let .list(titles)? = view.loomView.runtime.value(of: "tabTitles") {
                    XCTAssertEqual(titles.count, 4, "\(name)-\(tab)")
                } else {
                    XCTFail("Expected tabTitles list for \(name)-\(tab)")
                }
            }
        }
    }

    func testAppSearchMatchesNamesHintsAndGroupTitlesBeyondThePreview() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        controller.mcpServers = []
        controller.mcpPresets = (0 ..< 8).map { index in
            MacMCPServer(id: "item-\(index)", name: "Item \(index)", command: "fixture", args: [], setupHint: "Guide \(index)")
        }
        let state = PluginsPageState()
        state.tab = .apps
        let page = makePage(controller: controller, state: state)
        func ids(_ query: String) throws -> [String] {
            state.query = query
            guard case let .list(rows)? = page.makeState()["localPresets"] else {
                XCTFail("Missing local presets")
                return []
            }
            return try rows.map { try XCTUnwrap(recordField("id", in: $0)?.asString) }
        }

        XCTAssertEqual(try ids("   "), controller.mcpPresets.prefix(6).map(\.id))
        XCTAssertEqual(try ids("item 7"), ["item-7"])
        XCTAssertEqual(try ids(" GUIDE 6 "), ["item-6"])
        XCTAssertEqual(try ids(PluginsSettingsPage.localTitle), controller.mcpPresets.map(\.id))
        XCTAssertEqual(try ids("missing"), [])
    }

    func testTabSwitchingAndSearchFiltering() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let state = PluginsPageState()
        var refreshedTabs: [PluginsPageState.Tab] = []
        var invalidations = 0
        let page = makePage(controller: controller, state: state, invalidate: { invalidations += 1 })
        page.refreshTab = { refreshedTabs.append($0) }

        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()

        for tab in PluginsPageState.Tab.allCases {
            page.handle(event: "selectTab", args: [.int(tab.rawValue)])
            view.syncState()
            XCTAssertEqual(state.tab, tab)
            XCTAssertEqual(view.loomView.runtime.value(of: "tabIndex"), .int(tab.rawValue))
        }
        XCTAssertEqual(refreshedTabs, PluginsPageState.Tab.allCases)
        XCTAssertGreaterThanOrEqual(invalidations, PluginsPageState.Tab.allCases.count)

        page.handle(event: "selectTab", args: [.int(PluginsPageState.Tab.addOns.rawValue)])
        page.handle(event: "setQuery", args: [.string("zzzz-no-such-plugin-xyz")])
        view.syncState()

        XCTAssertEqual(state.query, "zzzz-no-such-plugin-xyz")
        XCTAssertEqual(view.loomView.runtime.value(of: "addOns"), .list([]))
        XCTAssertEqual(
            view.loomView.runtime.value(of: "emptyText"),
            .string(L10n.tr("pluginsPage.no.integrations.match", L10n.argument("zzzz-no-such-plugin-xyz")))
        )

        page.handle(event: "setQuery", args: [.string("")])
        view.syncState()
        XCTAssertEqual(state.query, "")
        XCTAssertEqual(view.loomView.runtime.value(of: "emptyText"), .string(""))
        if case let .list(addOns)? = view.loomView.runtime.value(of: "addOns") {
            XCTAssertEqual(addOns.count, HarnessPlugins.all.count)
        } else {
            XCTFail("Expected addOns list")
        }
    }

    func testPluginSearchUsesTheLegacyCapsuleAndClearsThroughTheNativeControl() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let state = PluginsPageState()
        let page = makePage(controller: controller, state: state)
        let view = try DictatorLoomPageView(page: page)
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        let loom = view.loomView
        loom.updateNow()

        let field = try XCTUnwrap(loom.element(id: "plugins-search"))
        let capsule = try XCTUnwrap(loom.element(id: "plugins-search-capsule"))
        let row = try XCTUnwrap(loom.element(id: "plugins-search-row"))
        let search = try XCTUnwrap(loom.nativeView(for: field) as? LoomSearchView)
        XCTAssertEqual(loom.absoluteFrame(row).height, 42, accuracy: 0.5)
        XCTAssertEqual(loom.absoluteFrame(field), loom.absoluteFrame(capsule))
        XCTAssertEqual(search.bounds.height, 30, accuracy: 0.5)
        XCTAssertEqual(search.state, .none)

        search.change(state: .focus, animated: false)
        XCTAssertEqual(search.state, .focus)
        search.textInput.string = "calendar"
        search.textDidChange(Notification(name: NSText.didChangeNotification, object: search.textInput))
        XCTAssertEqual(state.query, "calendar")
        search.change(state: .none, animated: false)
        XCTAssertEqual(state.query, "")
        XCTAssertEqual(search.state, .none)
    }

    func testHomeDetectionRespectsAnEmptyForYouSelection() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Xcode.app"), withIntermediateDirectories: true)
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let state = PluginsPageState()
        state.tab = .forYou
        let page = makePage(controller: controller, state: state)
        let home = HomePageState()
        let key = AddonPreferences.profilesKey

        page.handle(event: "toggleProfile", args: [.string("design")])
        home.detect(controller, defaults: testDefaults, applications: [folder])
        XCTAssertEqual(testDefaults.string(forKey: key), "design")
        page.handle(event: "toggleProfile", args: [.string("design")])
        XCTAssertEqual(testDefaults.string(forKey: key), "")
        home.detect(controller, defaults: testDefaults, applications: [folder])
        XCTAssertEqual(testDefaults.string(forKey: key), "")
        guard case let .list(chips)? = page.makeState()["forYouChips"] else {
            return XCTFail("Missing profile choices")
        }
        XCTAssertFalse(chips.contains { recordField("selected", in: $0) == .bool(true) })

        testDefaults.removeObject(forKey: key)
        testDefaults.removeObject(forKey: "addonProfilesSeeded")
        home.detect(controller, defaults: testDefaults, applications: [folder])
        XCTAssertEqual(testDefaults.string(forKey: key), "apple")
    }

    func testForYouProfileToggleAndSetupNavigation() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let state = PluginsPageState()
        state.tab = .forYou
        var refreshedTabs: [PluginsPageState.Tab] = []
        let page = makePage(controller: controller, state: state)
        page.refreshTab = { refreshedTabs.append($0) }

        let view = try DictatorLoomPageView(page: page)
        let firstProfile = try XCTUnwrap(AddonProfiles.all.first)

        page.handle(event: "toggleProfile", args: [.string(firstProfile.id)])
        view.syncState()

        let stored = AddonPreferences.decode(testDefaults.string(forKey: AddonPreferences.profilesKey) ?? "")
        XCTAssertEqual(stored, [firstProfile.id])

        if case let .list(chips)? = view.loomView.runtime.value(of: "forYouChips"),
           let chip = chips.first(where: { recordField("id", in: $0) == .string(firstProfile.id) }) {
            XCTAssertEqual(recordField("selected", in: chip), .bool(true))
        } else {
            XCTFail("Expected selected profile chip")
        }

        page.handle(event: "openAddonSetup", args: [])
        view.syncState()
        XCTAssertEqual(state.tab, .services)
        XCTAssertEqual(refreshedTabs, [.services])
    }

    func testCustomMCPServerValidationAndConnect() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let state = PluginsPageState()
        state.tab = .apps
        var connectedServers: [MacMCPServer] = []
        let page = makePage(controller: controller, state: state)
        page.connectAppAction = { server in
            connectedServers.append(server)
            return true
        }

        let view = try DictatorLoomPageView(page: page)
        XCTAssertEqual(view.loomView.runtime.value(of: "addingCustom"), .bool(false))

        page.handle(event: "toggleAddingCustom", args: [])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "addingCustom"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "canConnectCustom"), .bool(false))

        page.handle(event: "setCustomAddress", args: [.string("https://mcp.example.com/sse")])
        page.handle(event: "setCustomName", args: [.string("My CRM")])
        view.syncState()

        XCTAssertEqual(view.loomView.runtime.value(of: "customIsLocal"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "canConnectCustom"), .bool(true))

        page.handle(event: "connectCustom", args: [])
        view.syncState()

        let created = try XCTUnwrap(connectedServers.first)
        XCTAssertEqual(created.name, "My CRM")
        XCTAssertTrue(created.isRemote)
        XCTAssertTrue(state.expandedApps.contains(created.id))
        XCTAssertFalse(state.adding)
        XCTAssertEqual(state.address, "")
        XCTAssertEqual(state.name, "")
        XCTAssertEqual(state.secrets, "")

        page.handle(event: "toggleAddingCustom", args: [])
        page.handle(event: "setCustomAddress", args: [.string("npx -y @example/local-mcp")])
        page.handle(event: "setCustomSecrets", args: [.string("api_key, token_2")])
        view.syncState()

        XCTAssertEqual(view.loomView.runtime.value(of: "customIsLocal"), .bool(true))
        XCTAssertEqual(state.secretNames, ["API_KEY", "TOKEN_2"])
    }

    func testConnectedMCPServerExpandToolsMenuAndConfirmRemove() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let server = MacMCPServer(
            id: "custom-crm",
            name: "Custom CRM",
            command: "/usr/bin/env",
            args: ["crm-mcp"],
            enabled: true,
            rules: ["list_contacts": "allow"]
        )
        controller.mcpServers = [server]
        controller.mcpTools[server.id] = [
            MacMCPTool(name: "list_contacts", description: "Lists contacts", inputSchema: [:]),
            MacMCPTool(name: "delete_contact", description: "Deletes a contact", inputSchema: [:])
        ]

        let state = PluginsPageState()
        state.tab = .apps
        var presentedMenus: [[DictatorLoomMenuItem]] = []
        var confirmRequests: [(title: String, destructive: Bool, accept: @MainActor () -> Void)] = []
        var removedIDs: [String] = []
        var dustArmed = 0

        let page = makePage(controller: controller, state: state)
        page.presentMenu = { presentedMenus.append($0) }
        page.confirmAction = { title, _, _, destructive, accept in
            confirmRequests.append((title, destructive, accept))
        }
        page.removeMCPAction = { removedIDs.append($0) }
        page.armDust = { dustArmed += 1 }

        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()

        func currentServerRecord() throws -> Value {
            guard case let .list(connected)? = view.loomView.runtime.value(of: "connectedApps") else {
                return try XCTUnwrap(nil as Value?, "Expected connected server list")
            }
            return try XCTUnwrap(connected.first)
        }

        let collapsed = try currentServerRecord()
        XCTAssertEqual(recordField("expanded", in: collapsed), .bool(false))
        XCTAssertEqual(recordField("hasTools", in: collapsed), .bool(true))
        XCTAssertEqual(recordField("tools", in: collapsed), .list([]))
        XCTAssertEqual(recordField("subtitle", in: collapsed), .string(L10n.tr("pluginsPage.tools.allowed.ask.first", L10n.argument(2), L10n.argument(1), L10n.argument(1))))

        page.handle(event: "toggleAppExpanded", args: [.string(server.id)])
        view.syncState()

        XCTAssertTrue(state.expandedApps.contains(server.id))
        let serverRecord = try currentServerRecord()
        XCTAssertEqual(recordField("subtitle", in: serverRecord), recordField("subtitle", in: collapsed))
        XCTAssertEqual(recordField("expanded", in: serverRecord), .bool(true))
        XCTAssertEqual(recordField("hasTools", in: serverRecord), .bool(true))
        if case let .list(tools)? = recordField("tools", in: serverRecord) {
            XCTAssertEqual(tools.map { recordField("ruleIndex", in: $0) }, [.int(0), .int(1)])
        } else {
            XCTFail("Expected tools list")
        }

        page.handle(event: "openSetAllRulesMenu", args: [.string(server.id)])
        XCTAssertEqual(presentedMenus.last?.count, 3)

        page.handle(event: "removeApp", args: [.string(server.id)])
        XCTAssertEqual(confirmRequests.count, 1)
        XCTAssertEqual(confirmRequests.first?.destructive, true)
        XCTAssertTrue(removedIDs.isEmpty)

        confirmRequests.first?.accept()
        XCTAssertEqual(dustArmed, 1)
        XCTAssertEqual(removedIDs, [server.id])
    }

    func testServicesFilterMenuGmailToggleAndUninstallConfirmation() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let gmail = HarnessIntegration(
            id: "gmail",
            name: "Gmail",
            summary: "Read and send Gmail",
            secrets: [HarnessIntegration.Secret(name: "GMAIL_APP_PASSWORD", reason: "App password")],
            setup: "",
            guide: "",
            custom: false
        )
        let customPlugin = HarnessIntegration(
            id: "my-custom",
            name: "My Custom Tool",
            summary: "Custom integration",
            secrets: [],
            setup: "",
            guide: "",
            custom: true
        )
        controller.integrations = [gmail, customPlugin]
        controller.installedIntegrations[customPlugin.id] = Date()

        let state = PluginsPageState()
        state.tab = .services
        var presentedMenus: [[DictatorLoomMenuItem]] = []
        var confirmRequests: [(title: String, destructive: Bool, accept: @MainActor () -> Void)] = []
        var removedIntegrationIDs: [String] = []
        var copiedTexts: [String] = []

        let page = makePage(controller: controller, state: state)
        page.presentMenu = { presentedMenus.append($0) }
        page.confirmAction = { title, _, _, destructive, accept in
            confirmRequests.append((title, destructive, accept))
        }
        page.removeIntegrationAction = { removedIntegrationIDs.append($0) }
        page.copyToPasteboard = { copiedTexts.append($0) }

        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()

        view.loomView.updateNow()
        let signIn = try XCTUnwrap(view.loomView.element(id: "gmail-signin"))
        XCTAssertEqual(view.loomView.absoluteFrame(signIn).height, 30, accuracy: 0.5)
        XCTAssertEqual(signIn.style.cornerRadius, 15)
        let mark = try XCTUnwrap(view.loomView.theme.images?("google-mark"))
        let image = NSBitmapImageRep(cgImage: mark)
        let colors = (0..<image.pixelsHigh).flatMap { y in
            (0..<image.pixelsWide).compactMap { x in image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) }
        }
        for expected in [NSColor(0xEA4335), NSColor(0x4285F4), NSColor(0xFBBC05), NSColor(0x34A853)] {
            XCTAssertTrue(colors.contains { color in
                color.alphaComponent > 0.9 && abs(color.redComponent - expected.redComponent) < 0.03
                    && abs(color.greenComponent - expected.greenComponent) < 0.03 && abs(color.blueComponent - expected.blueComponent) < 0.03
            }, "Missing Google brand color \(expected)")
        }

        page.handle(event: "openServicesFilterMenu", args: [])
        XCTAssertEqual(presentedMenus.last?.count, 3)
        presentedMenus.last?[1].action()
        view.syncState()
        XCTAssertEqual(state.filter, 1)

        presentedMenus.last?[0].action()
        view.syncState()
        XCTAssertEqual(state.filter, 0)

        page.handle(event: "useGmailAppPassword", args: [.bool(true)])
        view.syncState()
        XCTAssertTrue(state.gmailAppPassword)

        page.handle(event: "useGmailAppPassword", args: [.bool(false)])
        view.syncState()
        XCTAssertFalse(state.gmailAppPassword)

        page.handle(event: "openServiceMoreMenu", args: [.string(customPlugin.id)])
        let deleteItem = try XCTUnwrap(presentedMenus.last?.last)
        XCTAssertTrue(deleteItem.destructive)
        deleteItem.action()
        XCTAssertEqual(confirmRequests.count, 1)
        XCTAssertTrue(removedIntegrationIDs.isEmpty)
        confirmRequests.first?.accept()
        XCTAssertEqual(removedIntegrationIDs, [customPlugin.id])

        page.handle(event: "copySignInCode", args: [.string("ABCD-1234")])
        XCTAssertEqual(copiedTexts, ["ABCD-1234"])
        XCTAssertTrue(state.copiedCode)
    }

    func testAddOnsInstallOpenDesktopAndLiveProgressAndLog() throws {
        var preview = try previewState(named: "ready")
        preview.installedPlugins.insert(HarnessPlugins.desktopId)
        let controller = HarnessController.preview(preview)
        let state = PluginsPageState()
        state.tab = .addOns

        var openedSections: [Section] = []
        var installedAddOns: [String] = []
        var retriedAddOns: [String] = []
        var cancelCalls = 0
        var activeProgress: PluginInstallProgress?

        let page = makePage(controller: controller, state: state, openSection: { openedSections.append($0) })
        page.installAddOnAction = { installedAddOns.append($0.id) }
        page.retryInstallAction = { retriedAddOns.append($0.id) }
        page.cancelInstallAction = { cancelCalls += 1 }
        page.readInstallProgress = { id in
            activeProgress?.plugin == id ? activeProgress : nil
        }

        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()

        page.handle(event: "openDesktop", args: [])
        XCTAssertEqual(controller.computerTab, .desktop)
        XCTAssertEqual(openedSections, [.computer])

        let targetPlugin = try XCTUnwrap(HarnessPlugins.all.first { $0.id != HarnessPlugins.desktopId && !preview.installedPlugins.contains($0.id) })
        page.handle(event: "installAddOn", args: [.string(targetPlugin.id)])
        XCTAssertEqual(installedAddOns, [targetPlugin.id])

        var progress = PluginInstallProgress(plugin: targetPlugin.id, name: targetPlugin.name, stage: .installing)
        progress.apply(.guest("downloading package"))
        activeProgress = progress
        view.syncState()

        XCTAssertTrue(state.ticks)
        if case let .list(addOns)? = view.loomView.runtime.value(of: "addOns"),
           let record = addOns.first(where: { recordField("id", in: $0) == .string(targetPlugin.id) }) {
            XCTAssertEqual(recordField("progressMode", in: record), .string("active"))
        } else {
            XCTFail("Expected active progress record")
        }

        page.handle(event: "cancelAddOnInstall", args: [])
        XCTAssertEqual(cancelCalls, 1)

        progress.apply(.failed("network timeout"))
        activeProgress = progress
        view.syncState()

        XCTAssertFalse(state.ticks)
        if case let .list(addOns)? = view.loomView.runtime.value(of: "addOns"),
           let record = addOns.first(where: { recordField("id", in: $0) == .string(targetPlugin.id) }) {
            XCTAssertEqual(recordField("progressMode", in: record), .string("failed"))
            XCTAssertEqual(recordField("progressHasLog", in: record), .bool(true))
        } else {
            XCTFail("Expected failed progress record")
        }

        page.handle(event: "toggleAddOnLog", args: [])
        view.syncState()
        XCTAssertTrue(state.showsLog)
        XCTAssertEqual(view.loomView.runtime.value(of: "showsLog"), .bool(true))

        page.handle(event: "retryAddOnInstall", args: [.string(targetPlugin.id)])
        XCTAssertEqual(retriedAddOns, [targetPlugin.id])
    }

    func testVMAddOnSubtitlesKeepLocalizedDownloadSizes() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let state = PluginsPageState()
        state.tab = .addOns
        let page = makePage(controller: controller, state: state)
        page.readInstallProgress = { _ in nil }

        guard case let .list(rows)? = page.makeState()["addOns"] else {
            return XCTFail("Missing VM add-ons")
        }
        XCTAssertEqual(rows.count, HarnessPlugins.all.count)
        let formatter = NumberFormatter()
        formatter.locale = L10n.formatLocale()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 6
        for (row, plugin) in zip(rows, HarnessPlugins.all) {
            let number = NSNumber(value: plugin.downloadMB)
            let size = formatter.string(from: number) ?? number.stringValue
            let expected = L10n.tr("plugins.download.summary", plugin.localizedSummary, plugin.localizedDetail, size)
            XCTAssertEqual(recordField("id", in: row), .string(plugin.id))
            XCTAssertEqual(recordField("subtitle", in: row), .string(expected))
        }
    }

    func testQueuedVMAddOnCannotBeStartedFromTheOtherTab() throws {
        var preview = try previewState(named: "ready")
        let id = HarnessPlugins.browserId
        preview.installedPlugins.remove(id)
        let controller = HarnessController.preview(preview)
        let state = PluginsPageState()
        state.tab = .addOns
        let page = makePage(controller: controller, state: state)
        page.readInstallProgress = { _ in nil }
        var starts: [String] = []
        page.installAddOnAction = { starts.append($0.id) }

        controller.queuedAddons = [id]
        guard case let .list(rows)? = page.makeState()["addOns"] else {
            return XCTFail("Missing VM add-ons")
        }
        let row = try XCTUnwrap(rows.first { recordField("id", in: $0) == .string(id) })
        XCTAssertEqual(recordField("accessoryMode", in: row), .string("busy"))
        page.handle(event: "installAddOn", args: [.string(id)])
        XCTAssertTrue(starts.isEmpty)

        controller.queuedAddons.removeAll()
        page.handle(event: "installAddOn", args: [.string(id)])
        XCTAssertEqual(starts, [id])
        preview.installedPlugins.insert(id)
        controller.apply(preview)
        page.handle(event: "installAddOn", args: [.string(id)])
        XCTAssertEqual(starts, [id])
    }
}
