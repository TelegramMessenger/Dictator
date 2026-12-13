import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp
@testable import HarnessCore

@MainActor
final class ComputerLoomPageTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
        SettingsSections.override = nil
    }

    override func tearDown() {
        SettingsSections.override = nil
        super.tearDown()
    }

    private func previewState(named name: String) throws -> HarnessController.PreviewState {
        try XCTUnwrap(SettingsPagesTests.states.first { $0.0 == name }?.1, "Missing preview state \(name)")
    }

    private func sampleStats() throws -> VMStats {
        let json = """
        {
            "cpus": 4,
            "load": 1.5,
            "memory_total": 4294967296,
            "memory_available": 2147483648,
            "swap_total": 1073741824,
            "swap_free": 536870912,
            "disk_total": 34359738368,
            "disk_free": 17179869184,
            "uptime": 7320,
            "processes": [
                {"pid": 101, "cpu": 12.5, "memory": 134217728, "seconds": 300, "user": "hermes", "command": "python3 report.py"},
                {"pid": 202, "cpu": 3.0, "memory": 67108864, "seconds": 900, "user": "root", "command": "/usr/local/bin/service"},
                {"pid": 303, "cpu": 4.2, "memory": 33554432, "seconds": 45, "user": "hermes", "command": "node server.js"}
            ]
        }
        """
        return try XCTUnwrap(VMStats.parse(json))
    }

    func testComputerDocumentCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "computer")
        XCTAssertFalse(document.nodes.isEmpty)

        let slotNames = Set(document.state.map(\.name))
        let expected: Set<String> = [
            "hasMoreActions",
            "tabTitles",
            "tabIndex",
            "lockdown",
            "lockdownSubtitle",
            "hasUsageStats",
            "cpuFraction",
            "cpuDetail",
            "cpuPercent",
            "memoryFraction",
            "memoryDetail",
            "memoryPercent",
            "diskFraction",
            "diskDetail",
            "diskPercent",
            "usageError",
            "usageNote",
            "vmOpen",
            "vmSubtitle",
            "vmSummary",
            "cpuValueText",
            "memoryValueText",
            "diskValueText",
            "storageDetail",
            "storageIsExternal",
            "storageMoving",
            "storageProgress",
            "resourcesDirty",
            "diskCopies",
            "consoleOpen",
            "consoleTranscript",
            "commandText",
            "canRunCommand",
            "consoleSuggestions",
            "processesOpen",
            "processesSummary",
            "processesEmptyTitle",
            "processes",
            "servicesNote",
            "softwareOpen",
            "softwareSummary",
            "softwareAddedText",
            "softwarePip",
            "packagesText",
            "evalsSubtitle",
            "evalsButtonTitle",
            "evalsEnabled",
            "desktopInstalled",
            "desktopOfferMode",
            "desktopOfferSubtitle",
            "desktopOfferReady",
            "desktopOfferBlockedNote",
            "desktopOfferSizeNote",
            "logFilter",
            "problemsOnly",
            "sharingDiagnostics",
            "activityLogText"
        ]
        XCTAssertTrue(expected.isSubset(of: slotNames), "Missing slots: \(expected.subtracting(slotNames))")
    }

    func testRendersAcrossTabsAndPreviewStates() throws {
        let variantNames = ["first-run", "ready", "setup-failed"]
        for name in variantNames {
            let preview = try previewState(named: name)
            for tab in ComputerTab.allCases {
                let controller = HarnessController.preview(preview)
                controller.computerTab = tab
                let page = ComputerLoomPage(controller: controller, invalidate: {})
                defer { page.stopObservingActivityLog() }

                let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 640))
                view.layoutSubtreeIfNeeded()
                view.loomView.updateNow()
                view.syncState()
                view.updateTheme()

                XCTAssertEqual(view.page.screenID, "computer", "\(name)-\(tab)")
                let expectedIndex = ComputerTab.allCases.firstIndex(of: tab) ?? 0
                XCTAssertEqual(view.loomView.runtime.value(of: "tabIndex"), .int(expectedIndex), "\(name)-\(tab)")
                XCTAssertEqual(view.loomView.runtime.value(of: "desktopInstalled"), .bool(false), "\(name)-\(tab)")
            }
        }

        // Also render Desktop tab when the desktop plugin IS installed.
        var desktopReady = try previewState(named: "ready")
        desktopReady.installedPlugins.insert(HarnessPlugins.desktopId)
        let controller = HarnessController.preview(desktopReady)
        controller.computerTab = .desktop
        let page = ComputerLoomPage(controller: controller, invalidate: {})
        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 640))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()
        view.syncState()

        XCTAssertEqual(view.loomView.runtime.value(of: "tabIndex"), .int(1))
        XCTAssertEqual(view.loomView.runtime.value(of: "desktopInstalled"), .bool(true))
    }

    func testTabSwitchingCollapsibleSectionsAndReveal() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        var invalidations = 0
        let page = ComputerLoomPage(controller: controller, invalidate: { invalidations += 1 })
        defer { page.stopObservingActivityLog() }

        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 640))
        view.layoutSubtreeIfNeeded()

        // Tab switching updates controller.computerTab and ignores out-of-range indices.
        page.handle(event: "selectTab", args: [.int(1)])
        XCTAssertEqual(controller.computerTab, .desktop)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "tabIndex"), .int(1))

        page.handle(event: "selectTab", args: [.int(2)])
        XCTAssertEqual(controller.computerTab, .activity)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "tabIndex"), .int(2))

        page.handle(event: "selectTab", args: [.int(99)])
        XCTAssertEqual(controller.computerTab, .activity)

        page.handle(event: "selectTab", args: [.int(0)])
        XCTAssertEqual(controller.computerTab, .overview)

        // Collapsible sections follow SettingsSections.
        SettingsSections.set("computer.vm", false)
        SettingsSections.set("computer.console", false)
        SettingsSections.set("computer.processes", false)
        SettingsSections.set("computer.software", false)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "vmOpen"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "consoleOpen"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "processesOpen"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "softwareOpen"), .bool(false))

        page.handle(event: "toggleSection", args: [.string("computer.vm")])
        page.handle(event: "toggleSection", args: [.string("computer.console")])
        page.handle(event: "toggleSection", args: [.string("computer.processes")])
        page.handle(event: "toggleSection", args: [.string("computer.software")])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "vmOpen"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "consoleOpen"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "processesOpen"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "softwareOpen"), .bool(true))

        // Unknown section ID is ignored.
        let countBefore = invalidations
        page.handle(event: "toggleSection", args: [.string("computer.unknown")])
        XCTAssertEqual(invalidations, countBefore)

        // Reveal switches tabs and opens target section.
        SettingsSections.set("computer.software", false)
        view.reveal("computer.desktop")
        XCTAssertEqual(controller.computerTab, .desktop)
        view.reveal("computer.software")
        XCTAssertEqual(controller.computerTab, .overview)
        XCTAssertTrue(SettingsSections.isOpen("computer.software"))
        view.reveal("computer.activity")
        XCTAssertEqual(controller.computerTab, .activity)
    }

    func testDiskGrowthKeepsPendingCPUAndMemoryEdits() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        let current = controller.resources
        var previous = current
        previous.diskGB = current.diskGB - min(current.diskGB, GuestHealth.growStepGB)
        var expected = current
        expected.cpus = 1
        expected.memoryMB = 2048

        let untouched = ComputerPageState()
        untouched.base = previous
        untouched.resources = previous
        let cleanPage = ComputerLoomPage(controller: controller, state: untouched, invalidate: {})
        XCTAssertEqual(cleanPage.makeState()["resourcesDirty"], .bool(false))
        XCTAssertEqual(untouched.resources, current)

        for refreshFirst in [true, false] {
            let state = ComputerPageState()
            state.base = previous
            state.resources = previous
            state.resources.cpus = expected.cpus
            state.resources.memoryMB = expected.memoryMB
            let page = ComputerLoomPage(controller: controller, state: state, invalidate: {})
            var applied: [HarnessResources] = []
            page.applyResources = { applied.append($0) }

            if refreshFirst {
                XCTAssertEqual(page.makeState()["resourcesDirty"], .bool(true))
                XCTAssertEqual(state.resources, expected)
            }
            page.handle(event: "applyResources", args: [])
            XCTAssertEqual(applied, [expected])
            XCTAssertEqual(state.base, current)
            page.handle(event: "revertResources", args: [])
            XCTAssertEqual(state.resources, current)
            XCTAssertEqual(page.makeState()["resourcesDirty"], .bool(false))
        }
    }

    func testResourceEditingSteppingRevertAndApply() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        SettingsSections.override = true
        let pageState = ComputerPageState()
        var applied: [HarnessResources] = []
        var invalidations = 0

        let page = ComputerLoomPage(controller: controller, state: pageState, invalidate: { invalidations += 1 })
        page.applyResources = { applied.append($0) }

        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 640))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "resourcesDirty"), .bool(false))
        XCTAssertEqual(pageState.base, controller.resources)
        let value = try XCTUnwrap(view.loomView.element(id: "computer-disk-value"))
        XCTAssertEqual(value.style.contentTransition, "pushNumeric")

        // Step disk up by 8 GB.
        let baseDisk = controller.resources.diskGB
        page.handle(event: "stepResource", args: [.string("disk"), .int(1)])
        XCTAssertEqual(pageState.resources.diskGB, baseDisk + 8)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "resourcesDirty"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "diskValueText"), .string(L10n.argument(baseDisk + 8)))
        if case let .string(summary)? = view.loomView.runtime.value(of: "vmSummary") {
            XCTAssertTrue(summary.contains(L10n.tr("computerPage.not.applied.yet")))
        } else {
            XCTFail("Expected vmSummary string")
        }

        // Disk cannot shrink below controller.resources.diskGB.
        page.handle(event: "setResource", args: [.string("disk"), .int(1)])
        XCTAssertEqual(pageState.resources.diskGB, baseDisk)

        // Step disk up again, then apply.
        page.handle(event: "stepResource", args: [.string("disk"), .int(1)])
        page.handle(event: "applyResources", args: [])
        XCTAssertEqual(applied.count, 1)
        XCTAssertEqual(applied[0].diskGB, baseDisk + 8)

        // Revert restores controller.resources.
        page.handle(event: "revertResources", args: [])
        XCTAssertEqual(pageState.resources, controller.resources)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "resourcesDirty"), .bool(false))
        XCTAssertGreaterThan(invalidations, 0)
    }

    func testHiddenConsoleAndProcessesReloadWhenShown() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        controller.vmStats = try sampleStats()
        controller.console = [ConsoleEntry(command: "example", output: "first", code: 0)]
        SettingsSections.override = true
        let page = ComputerLoomPage(controller: controller, invalidate: {})
        let view = try DictatorLoomPageView(page: page)
        let runtime = view.loomView.runtime
        let processes = try XCTUnwrap(runtime.value(of: "processes"))
        let summary = try XCTUnwrap(runtime.value(of: "processesSummary"))
        XCTAssertNotEqual(processes, .list([]))

        SettingsSections.override = false
        view.syncState()
        XCTAssertEqual(runtime.value(of: "consoleTranscript"), .string(""))
        XCTAssertEqual(runtime.value(of: "processes"), .list([]))
        XCTAssertEqual(runtime.value(of: "servicesNote"), .string(""))
        XCTAssertEqual(runtime.value(of: "processesSummary"), summary)

        controller.console[0].output = "updated"
        controller.computerTab = .desktop
        SettingsSections.override = true
        view.syncState()
        XCTAssertEqual(runtime.value(of: "consoleTranscript"), .string(""))
        XCTAssertEqual(runtime.value(of: "processes"), .list([]))

        controller.computerTab = .overview
        view.syncState()
        XCTAssertEqual(runtime.value(of: "consoleTranscript"), .string(ComputerSettingsPage.transcript(controller.console[0])))
        XCTAssertEqual(runtime.value(of: "processes"), processes)
    }

    func testUsageStatsConsoleProcessesSoftwareAndEvals() throws {
        var ready = try previewState(named: "ready")
        ready.running = true
        let controller = HarnessController.preview(ready)
        let stats = try sampleStats()
        controller.vmStats = stats
        controller.extras = ToolboxExtras(apt: ["jq"], pip: ["pandas"])
        SettingsSections.override = true

        var commands: [String] = []
        var stoppedPids: [Int] = []
        var installedSoftware: [([String], Bool)] = []
        var evalCalls = 0

        let pageState = ComputerPageState()
        let page = ComputerLoomPage(controller: controller, state: pageState, invalidate: {})
        page.runInVM = { commands.append($0) }
        page.stopProcess = { stoppedPids.append($0) }
        page.installSoftware = { installedSoftware.append(($0, $1)) }
        page.runEvals = { evalCalls += 1 }

        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 640))
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        for name in ["console", "software"] {
            let row = try XCTUnwrap(view.loomView.element(id: "computer-\(name)-input-row"))
            let field = try XCTUnwrap(view.loomView.element(id: "computer-\(name)-input"))
            let rowFrame = view.loomView.rect(of: row)
            let fieldFrame = view.loomView.rect(of: field)
            XCTAssertEqual(rowFrame.height, 44)
            XCTAssertEqual(fieldFrame.height, 18)
            XCTAssertEqual(fieldFrame.midY, rowFrame.midY, accuracy: 0.5)
        }

        // Usage stats & memory detail + uptime note.
        XCTAssertEqual(view.loomView.runtime.value(of: "hasUsageStats"), .bool(true))
        XCTAssertEqual(
            view.loomView.runtime.value(of: "memoryDetail"),
            .string(ComputerSettingsPage.memoryDetail(stats))
        )
        XCTAssertEqual(
            view.loomView.runtime.value(of: "usageNote"),
            .string(L10n.tr("computerPage.up.updates.every.5.seconds", L10n.argument(ComputerSettingsPage.duration(stats.uptime))))
        )

        let percent = NumberFormatter()
        percent.locale = L10n.formatLocale()
        percent.numberStyle = .percent
        percent.maximumFractionDigits = 0
        for (slot, fraction) in [("cpuPercent", 0.375), ("memoryPercent", 0.5), ("diskPercent", 0.5)] {
            let expected = try XCTUnwrap(percent.string(from: NSNumber(value: fraction)))
            XCTAssertEqual(view.loomView.runtime.value(of: slot), .string(expected))
        }

        // Processes exclude service process (pid 202) and populate servicesNote.
        guard case let .list(procs)? = view.loomView.runtime.value(of: "processes") else {
            return XCTFail("Expected processes list")
        }
        XCTAssertEqual(procs.count, 2)
        for (record, fraction) in zip(procs, [0.125, 0.042]) {
            guard case let .record(row) = record else { return XCTFail("Expected process record") }
            let expected = try XCTUnwrap(percent.string(from: NSNumber(value: fraction))) + " CPU"
            XCTAssertTrue(row["detail"]?.asString?.hasPrefix(expected) == true)
        }
        if case let .string(note)? = view.loomView.runtime.value(of: "servicesNote") {
            XCTAssertFalse(note.isEmpty)
        } else {
            XCTFail("Expected non-empty servicesNote")
        }

        page.handle(event: "stopProcess", args: [.int(101)])
        XCTAssertEqual(stoppedPids, [101])

        // Console suggestions, command execution, transcript, and clear.
        page.handle(event: "pickSuggestion", args: [.string("df -h /")])
        XCTAssertEqual(pageState.command, "df -h /")
        XCTAssertEqual(pageState.commandRevision, 1)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "commandText"), .string("df -h /"))

        page.handle(event: "runCommand", args: [.string("  df -h /  ")])
        XCTAssertEqual(commands, ["df -h /"])
        XCTAssertEqual(pageState.command, "")

        controller.console = [ConsoleEntry(command: "df -h /", output: "/dev/vda1 32G", code: 0, seconds: 0.1)]
        view.syncState()
        XCTAssertEqual(
            view.loomView.runtime.value(of: "consoleTranscript"),
            .string(ComputerSettingsPage.transcript(controller.console[0]))
        )

        page.handle(event: "clearConsole", args: [])
        XCTAssertTrue(controller.console.isEmpty)

        // Software pip switch & install.
        XCTAssertEqual(view.loomView.runtime.value(of: "softwareAddedText"), .string("jq (apt) · pandas (pip)"))
        page.handle(event: "setSoftwarePip", args: [.bool(true)])
        XCTAssertTrue(pageState.pip)
        page.handle(event: "installSoftware", args: [.string("yfinance, openai")])
        XCTAssertEqual(installedSoftware.count, 1)
        XCTAssertEqual(installedSoftware[0].0, ["yfinance", "openai"])
        XCTAssertEqual(installedSoftware[0].1, true)

        // Evals enabled when ready.
        XCTAssertEqual(view.loomView.runtime.value(of: "evalsEnabled"), .bool(true))
        page.handle(event: "runEvals", args: [])
        XCTAssertEqual(evalCalls, 1)
    }

    func testMoreMenuAndVMActionsRespectGuards() throws {
        // First-run (provisioning): all more actions disabled.
        let firstRun = HarnessController.preview(try previewState(named: "first-run"))
        let firstRunPage = ComputerLoomPage(controller: firstRun, invalidate: {})
        XCTAssertTrue(firstRunPage.moreMenuActions().allSatisfy { !$0.enabled })

        // Ready (not running): Rebuild VM and Remove VM enabled, Restart VM disabled.
        var ready = try previewState(named: "ready")
        ready.running = false
        let controller = HarnessController.preview(ready)
        var presentedItems: [DictatorLoomMenuItem] = []
        var restarts = 0
        var provisions = 0
        var removals = 0

        let page = ComputerLoomPage(controller: controller, invalidate: {})
        page.presentMoreMenu = { presentedItems = $0 }
        page.restartVM = { restarts += 1 }
        page.provisionVM = { provisions += 1 }
        page.removeVM = { removals += 1 }

        page.handle(event: "openMoreMenu", args: [])
        XCTAssertEqual(
            presentedItems.map(\.title),
            [L10n.tr("desktopView.restart.vm"), L10n.tr("computerPage.rebuild.vm"), L10n.tr("computerPage.remove.vm")]
        )
        XCTAssertEqual(presentedItems.map(\.enabled), [false, true, true])
        XCTAssertEqual(presentedItems.last?.destructive, true)
        XCTAssertEqual(presentedItems.last?.separatorBefore, true)

        // Direct restartVM is ignored when not running.
        page.handle(event: "restartVM", args: [])
        XCTAssertEqual(restarts, 0)

        // Trigger Rebuild and Remove via menu actions.
        presentedItems[1].action()
        presentedItems[2].action()
        XCTAssertEqual(provisions, 1)
        XCTAssertEqual(removals, 1)

        // Running: Restart VM and Remove VM enabled, Rebuild VM disabled.
        ready.running = true
        controller.apply(ready)
        presentedItems = []
        page.handle(event: "openMoreMenu", args: [])
        XCTAssertEqual(
            presentedItems.map(\.title),
            [L10n.tr("desktopView.restart.vm"), L10n.tr("computerPage.rebuild.vm"), L10n.tr("computerPage.remove.vm")]
        )
        XCTAssertEqual(presentedItems.map(\.enabled), [true, false, true])
        presentedItems[0].action()
        XCTAssertEqual(restarts, 1)

        // Direct provisionVM is ignored while running.
        page.handle(event: "provisionVM", args: [])
        XCTAssertEqual(provisions, 1)
    }

    func testActivityFilteringCopyRevealAndDiagnosticsConfirmation() throws {
        let controller = HarnessController.preview(try previewState(named: "ready"))
        controller.computerTab = .activity
        let sampleLog = [
            "12:00:01 info VM booted cleanly",
            "12:00:05 error failed to reach upstream",
            "12:00:09 info heartbeat ok",
            "12:00:12 warning retrying connection"
        ].joined(separator: "\n")

        var copied: [String] = []
        var revealCalls = 0
        var pendingConfirm: (@MainActor () -> Void)?
        var pendingDiagnosticsCompletion: (@MainActor (URL) -> Void)?
        var sharedURLs: [URL] = []

        let pageState = ComputerPageState()
        let page = ComputerLoomPage(
            controller: controller,
            state: pageState,
            invalidate: {},
            confirmDiagnostics: { accept in
                pendingConfirm = accept
            }
        )
        defer { page.stopObservingActivityLog() }

        page.activityText = { sampleLog }
        page.copyText = { copied.append($0) }
        page.revealLog = { revealCalls += 1 }
        page.makeDiagnostics = { completion in
            pendingDiagnosticsCompletion = completion
        }
        page.shareDiagnostics = { sharedURLs.append($0) }

        let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 640))
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        defer { window.contentView = nil }
        let loom = view.loomView
        loom.updateNow()
        let filter = try XCTUnwrap(loom.element(id: "computer-activity-filter"))
        let row = try XCTUnwrap(loom.element(id: "computer-activity-search-row"))
        let copy = try XCTUnwrap(loom.element(id: "computer-activity-copy"))
        let search = try XCTUnwrap(loom.nativeView(for: filter) as? LoomSearchView)
        XCTAssertEqual(loom.absoluteFrame(row).height, 42, accuracy: 0.5)
        XCTAssertEqual(loom.absoluteFrame(copy).minX - loom.absoluteFrame(filter).maxX, 10, accuracy: 0.5)
        XCTAssertEqual(search.bounds.height, 30, accuracy: 0.5)

        XCTAssertEqual(view.loomView.runtime.value(of: "activityLogText"), .string(sampleLog))

        // Filter by text.
        search.change(state: .focus, animated: false)
        search.setString("heartbeat")
        XCTAssertEqual(pageState.filter, "heartbeat")
        view.syncState()
        XCTAssertEqual(
            view.loomView.runtime.value(of: "activityLogText"),
            .string("12:00:09 info heartbeat ok")
        )

        // Enable problems only with non-matching filter -> nothing matches.
        page.handle(event: "setProblemsOnly", args: [.bool(true)])
        view.syncState()
        XCTAssertEqual(
            view.loomView.runtime.value(of: "activityLogText"),
            .string(L10n.tr("computerPage.nothing.matches"))
        )

        // Clear text filter but keep problemsOnly -> only error + warning lines.
        search.cancelSearch()
        XCTAssertEqual(pageState.filter, "")
        XCTAssertTrue(pageState.problemsOnly)
        view.syncState()
        let expectedProblems = [
            "12:00:05 error failed to reach upstream",
            "12:00:12 warning retrying connection"
        ].joined(separator: "\n")
        XCTAssertEqual(view.loomView.runtime.value(of: "activityLogText"), .string(expectedProblems))

        // Copy copies the currently shown (filtered) log text and updates controller.message.
        page.handle(event: "copyLog", args: [])
        XCTAssertEqual(copied, [expectedProblems])
        XCTAssertEqual(controller.message, L10n.tr("computerPage.copied.the.log"))

        page.handle(event: "setProblemsOnly", args: [.bool(false)])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "activityLogText"), .string(sampleLog))

        // Reveal in Finder.
        page.handle(event: "revealLog", args: [])
        XCTAssertEqual(revealCalls, 1)

        // Share diagnostics confirms first, marks sharing while running, then shares URL.
        page.handle(event: "shareDiagnostics", args: [])
        XCTAssertNotNil(pendingConfirm)
        XCTAssertFalse(pageState.sharing)
        XCTAssertNil(pendingDiagnosticsCompletion)

        pendingConfirm?()
        XCTAssertTrue(pageState.sharing)
        XCTAssertNotNil(pendingDiagnosticsCompletion)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "sharingDiagnostics"), .bool(true))

        // Duplicate shareDiagnostics while sharing is ignored.
        pendingConfirm = nil
        page.handle(event: "shareDiagnostics", args: [])
        XCTAssertNil(pendingConfirm)

        let archiveURL = URL(fileURLWithPath: "/tmp/dictator-diagnostics.zip")
        pendingDiagnosticsCompletion?(archiveURL)
        XCTAssertFalse(pageState.sharing)
        XCTAssertEqual(sharedURLs, [archiveURL])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "sharingDiagnostics"), .bool(false))
    }
}
