import AppKit
import Combine
import Foundation
import HarnessCore
import LoomCore

@MainActor
final class ComputerLoomPage: DictatorLoomPage {
    let screenID = "computer"

    struct MoreMenuAction: Equatable {
        let id: String
        let title: String
        let enabled: Bool
        let destructive: Bool
    }

    static let consoleSuggestions = [
        "ls -la ~/work",
        "df -h /",
        "free -h",
        "ps -u hermes -o pid,etime,args",
        "tail -n 50 ~/.hermes/logs/*.log"
    ]

    private static let sectionIDs: Set<String> = [
        "computer.vm",
        "computer.console",
        "computer.processes",
        "computer.software"
    ]

    private let controller: HarnessController
    let state: ComputerPageState
    private let invalidate: () -> Void
    private let confirmDiagnostics: @MainActor (@MainActor @escaping () -> Void) -> Void
    private var activityWatch: ActivityLogWatch?

    var presentMoreMenu: @MainActor ([DictatorLoomMenuItem]) -> Void
    var restartVM: @MainActor () -> Void
    var provisionVM: @MainActor () -> Void
    var removeVM: @MainActor () -> Void
    var applyResources: @MainActor (HarnessResources) -> Void
    var moveStorage: @MainActor (URL?) -> Void
    var chooseStorage: @MainActor () -> Void
    var putBackDiskCopy: @MainActor (VMDiskCopy) -> Void
    var removeDiskCopy: @MainActor (VMDiskCopy) -> Void
    var runInVM: @MainActor (String) -> Void
    var stopProcess: @MainActor (Int) -> Void
    var installSoftware: @MainActor ([String], Bool) -> Void
    var runEvals: @MainActor () -> Void
    var installPlugin: @MainActor (HarnessPlugin) -> Void
    var revealLog: @MainActor () -> Void
    var copyText: @MainActor (String) -> Void
    var makeDiagnostics: @MainActor (@escaping @MainActor (URL) -> Void) -> Void
    var shareDiagnostics: @MainActor (URL) -> Void
    var activityText: @MainActor () -> String
    var makeDesktopView: @MainActor () -> NSView
    private var activityLogView: DictatorLogScrollView?
    private var latestActivityLogText = ""

    func makeMedia(name: String) -> NSView? {
        if name == "desktop-view" {
            return makeDesktopView()
        }
        if name == "activity-log" {
            let logView = activityLogView ?? DictatorLogScrollView()
            activityLogView = logView
            logView.update(latestActivityLogText)
            return logView
        }
        return nil
    }

    init(
        controller: HarnessController,
        state: ComputerPageState = ComputerPageState(),
        anchor: @escaping @MainActor () -> NSView? = { NSApp.keyWindow?.contentView },
        invalidate: @escaping () -> Void,
        confirmDiagnostics: @MainActor @escaping (@MainActor @escaping () -> Void) -> Void = ComputerLoomPage.defaultConfirmDiagnostics
    ) {
        self.controller = controller
        self.state = state
        self.invalidate = invalidate
        self.confirmDiagnostics = confirmDiagnostics

        self.presentMoreMenu = { items in
            DictatorLoomMenu.present(items: items)
        }
        self.restartVM = { [weak controller] in
            controller?.ensureRunning(restart: true)
        }
        self.provisionVM = { [weak controller] in
            guard let controller else { return }
            controller.provision(thenStart: controller.paired)
        }
        self.removeVM = { [weak controller] in
            controller?.removeVM()
        }
        self.applyResources = { [weak controller] resources in
            controller?.applyResources(resources)
        }
        self.moveStorage = { [weak controller] url in
            controller?.moveStorage(to: url)
        }
        self.chooseStorage = { [weak controller] in
            controller?.chooseStorage()
        }
        self.putBackDiskCopy = { [weak controller] copy in
            controller?.putBackDiskCopy(copy)
        }
        self.removeDiskCopy = { [weak controller] copy in
            controller?.removeDiskCopy(copy)
        }
        self.runInVM = { [weak controller] command in
            controller?.runInVM(command)
        }
        self.stopProcess = { [weak controller] pid in
            controller?.stopProcess(pid)
        }
        self.installSoftware = { [weak controller] names, pip in
            controller?.installSoftware(names, pip: pip)
        }
        self.runEvals = { [weak controller] in
            controller?.runEvals()
        }
        self.installPlugin = { [weak controller] plugin in
            controller?.install(plugin)
        }
        self.revealLog = { [weak controller] in
            controller?.revealLog()
        }
        self.copyText = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        self.makeDiagnostics = { [weak controller] completion in
            controller?.makeDiagnostics { url in
                MainActor.assumeIsolated {
                    completion(url)
                }
            }
        }
        self.shareDiagnostics = { url in
            DiagnosticsSharer.shared.share(url, from: anchor())
        }
        self.activityText = { [weak controller] in
            controller?.activityLog.text ?? ""
        }
        self.makeDesktopView = { [weak controller] in
            HostedPages.desktop(controller ?? HarnessController.shared)
        }
    }

    func moreMenuActions() -> [MoreMenuAction] {
        var actions = [
            MoreMenuAction(
                id: "restartVM",
                title: L10n.tr("desktopView.restart.vm"),
                enabled: controller.isRunning,
                destructive: false
            ),
            MoreMenuAction(
                id: "provisionVM",
                title: controller.isProvisioned ? L10n.tr("computerPage.rebuild.vm") : L10n.tr("computerPage.set.up.vm"),
                enabled: !controller.isBusy && !controller.isRunning,
                destructive: false
            )
        ]
        if controller.isProvisioned {
            actions.append(MoreMenuAction(
                id: "removeVM",
                title: L10n.tr("computerPage.remove.vm"),
                enabled: !controller.isBusy && !controller.removingVM && controller.storageProgress == nil,
                destructive: true
            ))
        }
        return actions
    }

    func stopObservingActivityLog() {
        activityWatch?.stop()
        activityWatch = nil
    }

    func makeState() -> [String: Value] {
        syncActivityLogObservation()

        syncResourcesBaseIfNeeded()

        let actions = moreMenuActions()
        let hasMoreActions = actions.contains(where: \.enabled)

        let tabs = ComputerTab.allCases
        let tabTitles: [Value] = tabs.map { .string($0.title) }
        let tabIndex = tabs.firstIndex(of: controller.computerTab) ?? 0

        let lockdownSubtitle = controller.lockdown
            ? ([L10n.tr("computerPage.turned.on.in.telegram.settings.privacy.and.security")]
                + LockdownPolicy.localizedDisabledSummary(remote: controller.isRemote).map { "–  \($0)" }).joined(separator: "\n")
            : ""

        let stats = controller.vmStats
        let cpuFraction = stats.map { min(1, $0.load / Double(max($0.cpus, 1))) }
        let memoryFraction = stats.map { $0.memoryTotal > 0 ? 1 - Double($0.memoryAvailable) / Double($0.memoryTotal) : 0 }
        let diskFraction = stats.map { $0.diskTotal > 0 ? 1 - Double($0.diskFree) / Double($0.diskTotal) : 0 }

        let cpuDetail = stats.map { L10n.tr("computerPage.1f.load.d.cores", $0.load, $0.cpus) } ?? "–"
        let memoryDetail = stats.map { ComputerSettingsPage.memoryDetail($0) } ?? "–"
        let diskDetail = stats.map {
            L10n.tr(
                "computerPage.of",
                L10n.argument(ComputerSettingsPage.bytes($0.diskTotal - $0.diskFree)),
                L10n.argument(ComputerSettingsPage.bytes($0.diskTotal))
            )
        } ?? "–"

        lazy var formatPercent = L10n.makePercentFormatter()
        let cpuPercent = cpuFraction.map { formatPercent($0) } ?? "–"
        let memoryPercent = memoryFraction.map { formatPercent($0) } ?? "–"
        let diskPercent = diskFraction.map { formatPercent($0) } ?? "–"

        let usageError = controller.vmStatsError ?? ""
        let usageNote: String
        if usageError.isEmpty, let stats {
            usageNote = L10n.tr("computerPage.up.updates.every.5.seconds", L10n.argument(ComputerSettingsPage.duration(stats.uptime)))
        } else {
            usageNote = ""
        }

        let limits = HarnessResources.limits
        let resources = state.resources
        let vmOpen = SettingsSections.isOpen("computer.vm")
        let vmSubtitle = controller.diskUsedGB > 0
            ? L10n.tr("computerPage.the.disk.uses.gb.now.and.can.only", L10n.argument(String(format: "%.1f", controller.diskUsedGB)))
            : L10n.tr("computerPage.its.disk.can.only.grow.never.shrink")
        let vmSummary = Self.machineSummary(controller, resources)

        let memoryGB = Int(resources.memoryMB / 1024)
        let maxMemoryGB = max(2, Int(limits.memoryMB / 1024))
        let minDiskGB = Int(controller.resources.diskGB)
        let maxDiskGB = max(512, minDiskGB)
        let diskGB = Int(resources.diskGB)

        let storageDetail = Self.storageDetail(controller)
        let storageIsExternal = controller.storage?.isExternal == true
        let storageMoving = controller.storageProgress != nil
        let storageProgress = controller.storageProgress ?? 0.0
        let resourcesDirty = resources != controller.resources

        let diskCopyBusy = controller.diskCopyBusy || controller.storageProgress != nil || controller.removingVM
        let updating = controller.agentUpdateStep != nil
        let diskCopies: [Value] = controller.diskCopies.map { copy in
            .record([
                "id": .string(copy.url.lastPathComponent),
                "title": .string(ComputerSettingsPage.diskCopyTitle(copy)),
                "subtitle": .string(ComputerSettingsPage.diskCopySubtitle(copy)),
                "canPutBack": .bool(copy.canPutBack),
                "putBackEnabled": .bool(!diskCopyBusy && !updating),
                "removeEnabled": .bool(!diskCopyBusy && !(copy.kind == .beforeUpdate && updating))
            ])
        }

        let onOverview = controller.computerTab == .overview
        let consoleOpen = SettingsSections.isOpen("computer.console")
        let consoleTranscript = onOverview && consoleOpen
            ? controller.console.map(ComputerSettingsPage.transcript).joined(separator: "\n\n")
            : ""
        let canRunCommand = !controller.consoleBusy && controller.isRunning
        let consoleSuggestions: [Value] = Self.consoleSuggestions.enumerated().map { index, suggestion in
            .record([
                "id": .int(index),
                "title": .string(suggestion)
            ])
        }

        let processesOpen = SettingsSections.isOpen("computer.processes")
        let showProcesses = onOverview && processesOpen
        let allProcesses = controller.vmStats?.processes ?? []
        let agentProcesses = Array(allProcesses.filter { !$0.isService }.prefix(12))
        let serviceProcesses = showProcesses ? allProcesses.filter(\.isService) : []
        let processesSummary: String
        if controller.vmStats == nil {
            processesSummary = L10n.tr("computerPage.waiting.for.the.vm")
        } else if agentProcesses.isEmpty {
            processesSummary = L10n.tr("computerPage.nothing.of.the.agent.s.own")
        } else {
            processesSummary = L10n.tr(
                "computerPage.cpu",
                L10n.argument(L10n.tr("common.process.count", agentProcesses.count)),
                L10n.argument(String(format: "%.0f%%", agentProcesses.map(\.cpu).reduce(0, +))),
                L10n.argument(ComputerSettingsPage.bytes(agentProcesses.map(\.memory).reduce(0, +)))
            )
        }
        let processesEmptyTitle = controller.vmStats == nil
            ? L10n.tr("computerPage.waiting.for.the.vm")
            : L10n.tr("computerPage.the.agent.isn.t.running.anything.of.its")
        let visibleProcesses = showProcesses ? agentProcesses : []
        let processes: [Value] = visibleProcesses.map { process in
            let detail = "\(formatPercent(process.cpu / 100)) CPU · \(ComputerSettingsPage.bytes(process.memory)) · \(ComputerSettingsPage.duration(process.seconds))"
            return .record([
                "id": .int(process.pid),
                "pid": .int(process.pid),
                "command": .string(process.command),
                "detail": .string(detail),
                "stopping": .bool(controller.stoppingProcesses.contains(process.pid))
            ])
        }
        let servicesNote: String
        if !serviceProcesses.isEmpty {
            servicesNote = L10n.tr(
                "computerPage.plus.dictator.services.cpu.use.restart.vm.to",
                L10n.argument(serviceProcesses.count),
                L10n.argument(String(format: "%.0f%%", serviceProcesses.map(\.cpu).reduce(0, +))),
                L10n.argument(ComputerSettingsPage.bytes(serviceProcesses.map(\.memory).reduce(0, +)))
            )
        } else {
            servicesNote = ""
        }

        let softwareOpen = SettingsSections.isOpen("computer.software")
        let addedSoftware = controller.extras.apt.map { "\($0) (apt)" } + controller.extras.pip.map { "\($0) (pip)" }
        let softwareAddedText = addedSoftware.joined(separator: " · ")
        let softwareSummary = addedSoftware.isEmpty
            ? L10n.tr("computerPage.add.debian.or.python.packages.to.the.vm")
            : L10n.tr("computer.software.added", addedSoftware.count, softwareAddedText)

        var evalLines: [String] = []
        if let run = controller.lastEval {
            evalLines.append(L10n.tr(
                "computerPage.passed.median",
                L10n.argument(run.passed),
                L10n.argument(run.counted.count),
                L10n.argument(EvalRun.format(run.medianSeconds)),
                L10n.argument(run.date.formatted(date: .abbreviated, time: .shortened))
            ))
            evalLines += run.counted.filter { !$0.passed }.map { "✗ \($0.id): \($0.failures.joined(separator: "; "))" }
            evalLines += controller.evalRegressions.map { "↓ \($0)" }
        } else {
            evalLines.append(L10n.tr("computerPage.run.a.fixed.set.of.read.only.tasks"))
        }
        if let evaluating = controller.evaluating {
            evalLines.append(evaluating)
        }
        let evalsRunning = controller.evaluating != nil
        let evalsSubtitle = evalLines.joined(separator: "\n")
        let evalsButtonTitle = evalsRunning ? L10n.tr("computerPage.running") : L10n.tr("computerPage.run")
        let evalsEnabled = !evalsRunning && controller.phase == .ready

        let desktopInstalled = controller.installedPlugins.contains(HarnessPlugins.desktopId)
        let desktopPlugin = HarnessPlugins.plugin(id: HarnessPlugins.desktopId)
        let desktopInstalling = controller.installingPlugin == HarnessPlugins.desktopId
        let desktopWaiting = controller.waitingToInstall == HarnessPlugins.desktopId
        let desktopReady = Self.desktopOfferReady(controller)
        let desktopOfferMode: String
        let desktopOfferSubtitle: String
        if desktopInstalling {
            desktopOfferMode = "spinner"
            desktopOfferSubtitle = controller.detail.isEmpty ? L10n.tr("computerPage.installing") : controller.detail
        } else if desktopWaiting {
            desktopOfferMode = "spinner"
            desktopOfferSubtitle = L10n.tr("computerPage.waiting.for.the.agent.to.finish.what.it")
        } else if desktopPlugin != nil {
            desktopOfferMode = "install"
            desktopOfferSubtitle = L10n.tr("computerPage.a.light.linux.desktop.inside.the.vm.watch")
        } else {
            desktopOfferMode = "none"
            desktopOfferSubtitle = L10n.tr("computerPage.a.light.linux.desktop.inside.the.vm.watch")
        }
        let desktopOfferBlockedNote: String
        if !desktopReady && !desktopInstalling && !desktopWaiting {
            desktopOfferBlockedNote = controller.isProvisioned
                ? L10n.tr("computerPage.available.once.the.vm.finishes.what.it.s")
                : L10n.tr("computerPage.set.up.the.vm.first.on.home")
        } else {
            desktopOfferBlockedNote = ""
        }
        let desktopOfferSizeNote = L10n.tr(
            "computerPage.xfce.chromium.file.manager.and.terminal.about.mb",
            L10n.argument(desktopPlugin?.downloadMB ?? 700)
        )

        let activityLogText = ComputerSettingsPage.shown(activityText(), state)

        latestActivityLogText = activityLogText
        activityLogView?.update(activityLogText)
        return [
            "hasMoreActions": .bool(hasMoreActions),
            "tabTitles": .list(tabTitles),
            "tabIndex": .int(tabIndex),
            "lockdown": .bool(controller.lockdown),
            "lockdownSubtitle": .string(lockdownSubtitle),
            "hasUsageStats": .bool(stats != nil),
            "cpuFraction": .double(cpuFraction ?? 0),
            "cpuDetail": .string(cpuDetail),
            "cpuPercent": .string(cpuPercent),
            "memoryFraction": .double(memoryFraction ?? 0),
            "memoryDetail": .string(memoryDetail),
            "memoryPercent": .string(memoryPercent),
            "diskFraction": .double(diskFraction ?? 0),
            "diskDetail": .string(diskDetail),
            "diskPercent": .string(diskPercent),
            "usageError": .string(usageError),
            "usageNote": .string(usageNote),
            "vmOpen": .bool(vmOpen),
            "vmSubtitle": .string(vmSubtitle),
            "vmSummary": .string(vmSummary),
            "cpuValueText": .string(L10n.argument(resources.cpus)),
            "cpuSubtitle": .string(L10n.tr("computerPage.of", L10n.argument(resources.cpus), L10n.argument(limits.cpus))),
            "canDecreaseCpus": .bool(resources.cpus > 1),
            "canIncreaseCpus": .bool(resources.cpus < limits.cpus),
            "memoryValueText": .string(L10n.argument(memoryGB)),
            "memorySubtitle": .string(L10n.tr("computerPage.gb", L10n.argument(memoryGB))),
            "canDecreaseMemory": .bool(memoryGB > 2),
            "canIncreaseMemory": .bool(memoryGB < maxMemoryGB),
            "diskValueText": .string(L10n.argument(diskGB)),
            "diskSubtitle": .string(L10n.tr("computerPage.gb", L10n.argument(diskGB))),
            "canDecreaseDisk": .bool(diskGB > minDiskGB),
            "canIncreaseDisk": .bool(diskGB < maxDiskGB),
            "storageDetail": .string(storageDetail),
            "storageIsExternal": .bool(storageIsExternal),
            "storageMoving": .bool(storageMoving),
            "storageProgress": .double(storageProgress),
            "resourcesDirty": .bool(resourcesDirty),
            "diskCopies": .list(diskCopies),
            "consoleOpen": .bool(consoleOpen),
            "consoleTranscript": .string(consoleTranscript),
            "commandText": .string(state.command),
            "canRunCommand": .bool(canRunCommand),
            "consoleSuggestions": .list(consoleSuggestions),
            "processesOpen": .bool(processesOpen),
            "processesSummary": .string(processesSummary),
            "processesEmptyTitle": .string(processesEmptyTitle),
            "processes": .list(processes),
            "servicesNote": .string(servicesNote),
            "softwareOpen": .bool(softwareOpen),
            "softwareSummary": .string(softwareSummary),
            "softwareAddedText": .string(softwareAddedText),
            "softwarePip": .bool(state.pip),
            "packagesText": .string(state.packages),
            "evalsSubtitle": .string(evalsSubtitle),
            "evalsButtonTitle": .string(evalsButtonTitle),
            "evalsEnabled": .bool(evalsEnabled),
            "desktopInstalled": .bool(desktopInstalled),
            "desktopOfferMode": .string(desktopOfferMode),
            "desktopOfferSubtitle": .string(desktopOfferSubtitle),
            "desktopOfferReady": .bool(desktopReady),
            "desktopOfferBlockedNote": .string(desktopOfferBlockedNote),
            "desktopOfferSizeNote": .string(desktopOfferSizeNote),
            "logFilter": .string(state.filter),
            "problemsOnly": .bool(state.problemsOnly),
            "sharingDiagnostics": .bool(state.sharing),
            "activityLogText": .string(activityLogText)
        ]
    }

    func handle(event: String, args: [Value]) {
        switch event {
        case "openMoreMenu":
            let items = moreMenuActions().map { action in
                DictatorLoomMenuItem(
                    action.title,
                    destructive: action.destructive,
                    enabled: action.enabled,
                    separatorBefore: action.destructive
                ) { [weak self] in
                    self?.handle(event: action.id, args: [])
                }
            }
            guard !items.isEmpty else { return }
            presentMoreMenu(items)

        case "restartVM":
            guard controller.isRunning else { return }
            restartVM()
            invalidate()

        case "provisionVM":
            guard !controller.isBusy, !controller.isRunning else { return }
            provisionVM()
            invalidate()

        case "removeVM":
            guard controller.isProvisioned, !controller.isBusy, !controller.removingVM, controller.storageProgress == nil else { return }
            removeVM()
            invalidate()

        case "selectTab":
            let tabs = ComputerTab.allCases
            guard let index = Self.intArg(args.first), tabs.indices.contains(index) else { return }
            controller.computerTab = tabs[index]
            syncActivityLogObservation()
            invalidate()

        case "toggleSection":
            guard let id = args.first?.asString, Self.sectionIDs.contains(id) else { return }
            SettingsSections.set(id, !SettingsSections.isOpen(id))
            invalidate()

        case "stepResource":
            guard let kind = args.first?.asString,
                  let delta = Self.intArg(args.dropFirst().first),
                  delta != 0 else { return }
            syncResourcesBaseIfNeeded()
            if stepResource(kind: kind, direction: delta > 0 ? 1 : -1) {
                invalidate()
            }

        case "setResource":
            guard let kind = args.first?.asString,
                  let value = Self.intArg(args.dropFirst().first) else { return }
            syncResourcesBaseIfNeeded()
            if setResource(kind: kind, value: value) {
                invalidate()
            }

        case "revertResources":
            state.resources = controller.resources
            state.base = controller.resources
            invalidate()

        case "applyResources":
            syncResourcesBaseIfNeeded()
            guard state.resources != controller.resources else { return }
            applyResources(state.resources)
            invalidate()

        case "useThisMacStorage":
            guard controller.storageProgress == nil, controller.storage?.isExternal == true else { return }
            moveStorage(nil)
            invalidate()

        case "chooseStorage":
            guard controller.storageProgress == nil else { return }
            chooseStorage()
            invalidate()

        case "putBackDiskCopy":
            guard let id = args.first?.asString,
                  let copy = controller.diskCopies.first(where: { $0.url.lastPathComponent == id }) else { return }
            let busy = controller.diskCopyBusy || controller.storageProgress != nil || controller.removingVM
            let updating = controller.agentUpdateStep != nil
            guard copy.canPutBack, !busy, !updating else { return }
            putBackDiskCopy(copy)
            invalidate()

        case "removeDiskCopy":
            guard let id = args.first?.asString,
                  let copy = controller.diskCopies.first(where: { $0.url.lastPathComponent == id }) else { return }
            let busy = controller.diskCopyBusy || controller.storageProgress != nil || controller.removingVM
            let updating = controller.agentUpdateStep != nil
            guard !busy, !(copy.kind == .beforeUpdate && updating) else { return }
            removeDiskCopy(copy)
            invalidate()

        case "clearConsole":
            controller.console = []
            invalidate()

        case "setCommandText":
            guard let text = args.first?.asString else { return }
            state.command = text

        case "runCommand":
            guard !controller.consoleBusy, controller.isRunning,
                  let raw = args.first?.asString else { return }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            state.command = ""
            runInVM(trimmed)
            invalidate()

        case "pickSuggestion":
            guard let suggestion = args.first?.asString else { return }
            state.command = suggestion
            state.commandRevision += 1
            invalidate()

        case "stopProcess":
            guard let pid = Self.intArg(args.first),
                  !controller.stoppingProcesses.contains(pid) else { return }
            stopProcess(pid)
            invalidate()

        case "setSoftwarePip":
            guard let pip = Self.boolArg(args.first) else { return }
            state.pip = pip
            invalidate()

        case "setPackagesText":
            guard let text = args.first?.asString else { return }
            state.packages = text

        case "installSoftware":
            guard let raw = args.first?.asString else { return }
            let names = raw.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
            guard !names.isEmpty else { return }
            state.packages = ""
            installSoftware(names, state.pip)
            invalidate()

        case "runEvals":
            guard controller.evaluating == nil, controller.phase == .ready else { return }
            runEvals()
            invalidate()

        case "installDesktop":
            let installing = controller.installingPlugin == HarnessPlugins.desktopId
            let waiting = controller.waitingToInstall == HarnessPlugins.desktopId
            guard !installing, !waiting, Self.desktopOfferReady(controller),
                  let plugin = HarnessPlugins.plugin(id: HarnessPlugins.desktopId) else { return }
            installPlugin(plugin)
            invalidate()

        case "setLogFilter":
            guard let text = args.first?.asString else { return }
            state.filter = text
            invalidate()

        case "setProblemsOnly":
            guard let enabled = Self.boolArg(args.first) else { return }
            state.problemsOnly = enabled
            invalidate()

        case "copyLog":
            copyText(ComputerSettingsPage.shown(activityText(), state))
            controller.message = L10n.tr("computerPage.copied.the.log")
            invalidate()

        case "revealLog":
            revealLog()

        case "shareDiagnostics":
            guard !state.sharing else { return }
            confirmDiagnostics { [weak self] in
                guard let self, !self.state.sharing else { return }
                self.state.sharing = true
                self.invalidate()
                self.makeDiagnostics { [weak self] url in
                    guard let self else { return }
                    self.state.sharing = false
                    self.invalidate()
                    self.shareDiagnostics(url)
                }
            }

        default:
            break
        }
    }

    func reveal(_ focus: String) {
        switch focus {
        case "computer.vm", "computer.cpus", "computer.memory", "computer.disk", "computer.storage":
            controller.computerTab = .overview
            SettingsSections.set("computer.vm", true)
        case "computer.console":
            controller.computerTab = .overview
            SettingsSections.set("computer.console", true)
        case "computer.processes":
            controller.computerTab = .overview
            SettingsSections.set("computer.processes", true)
        case "computer.software":
            controller.computerTab = .overview
            SettingsSections.set("computer.software", true)
        case "computer.desktop":
            controller.computerTab = .desktop
        case "computer.activity":
            controller.computerTab = .activity
        default:
            break
        }
        syncActivityLogObservation()
    }

    static func defaultConfirmDiagnostics(accept: @MainActor @escaping () -> Void) {
        SettingsAlert.confirm(
            L10n.tr("harnessController.share.diagnostics"),
            L10n.tr("harnessController.dictator.makes.one.archive.with.its.activity.log"),
            ok: L10n.tr("harnessController.make.archive")
        ) {
            MainActor.assumeIsolated { accept() }
        }
    }

    private func syncActivityLogObservation() {
        if controller.computerTab == .activity {
            if activityWatch == nil {
                activityWatch = ActivityLogWatch(log: controller.activityLog) { [weak self] in
                    self?.invalidate()
                }
            }
        } else if let watch = activityWatch {
            watch.stop()
            activityWatch = nil
        }
    }

    private func syncResourcesBaseIfNeeded() {
        let current = controller.resources
        guard state.base != current else { return }
        if state.base?.cpus != current.cpus {
            state.resources.cpus = current.cpus
        }
        if state.base?.memoryMB != current.memoryMB {
            state.resources.memoryMB = current.memoryMB
        }
        if state.base?.diskGB != current.diskGB {
            state.resources.diskGB = current.diskGB
        }
        state.base = current
    }

    private func stepResource(kind: String, direction: Int) -> Bool {
        let limits = HarnessResources.limits
        switch kind {
        case "cpus":
            let next = min(limits.cpus, max(1, state.resources.cpus + direction))
            guard next != state.resources.cpus else { return false }
            state.resources.cpus = next
            return true
        case "memory":
            let current = Int(state.resources.memoryMB / 1024)
            let maxGB = max(2, Int(limits.memoryMB / 1024))
            let next = min(maxGB, max(2, current + direction))
            guard next != current else { return false }
            state.resources.memoryMB = UInt64(next) * 1024
            return true
        case "disk":
            let current = Int(state.resources.diskGB)
            let minGB = Int(controller.resources.diskGB)
            let maxGB = max(512, minGB)
            let next = min(maxGB, max(minGB, current + direction * 8))
            guard next != current else { return false }
            state.resources.diskGB = UInt64(next)
            return true
        default:
            return false
        }
    }

    private func setResource(kind: String, value: Int) -> Bool {
        let limits = HarnessResources.limits
        switch kind {
        case "cpus":
            let next = min(limits.cpus, max(1, value))
            guard next != state.resources.cpus else { return false }
            state.resources.cpus = next
            return true
        case "memory":
            let maxGB = max(2, Int(limits.memoryMB / 1024))
            let next = min(maxGB, max(2, value))
            let nextMB = UInt64(next) * 1024
            guard nextMB != state.resources.memoryMB else { return false }
            state.resources.memoryMB = nextMB
            return true
        case "disk":
            let minGB = Int(controller.resources.diskGB)
            let maxGB = max(512, minGB)
            let next = UInt64(min(maxGB, max(minGB, value)))
            guard next != state.resources.diskGB else { return false }
            state.resources.diskGB = next
            return true
        default:
            return false
        }
    }

    private static func desktopOfferReady(_ controller: HarnessController) -> Bool {
        controller.isProvisioned
            && controller.installingPlugin == nil
            && controller.phase != .provisioning
            && (controller.paths?.imageVersion ?? 0) >= GuestScripts.imageVersion
    }

    private static func machineSummary(_ controller: HarnessController, _ resources: HarnessResources) -> String {
        if let progress = controller.storageProgress {
            return L10n.tr("computerPage.moving.its.files", L10n.argument(Int(progress * 100)))
        }
        if case .missing = controller.storage?.availability {
            return storageDetail(controller)
        }
        let summary = L10n.tr(
            "computerPage.gb.memory.gb.disk",
            L10n.argument(resources.cpus),
            L10n.argument(resources.cpus == 1 ? "CPU" : "CPUs"),
            L10n.argument(resources.memoryMB / 1024),
            L10n.argument(resources.diskGB)
        )
        return resources == controller.resources ? summary : summary + L10n.tr("computerPage.not.applied.yet")
    }

    private static func storageDetail(_ controller: HarnessController) -> String {
        guard let storage = controller.storage else {
            return "…"
        }
        if case let .missing(volume) = storage.availability {
            return L10n.tr("computerPage.isn.t.connected", L10n.argument(volume), L10n.argument(storage.location.path))
        }
        let place = storage.isExternal ? (storage.volumeName ?? storage.location.path) : L10n.tr("computerPage.this.mac")
        let free = storage.freeBytes.map { L10n.tr("computerPage.free", L10n.argument(VMStorage.bytes($0))) } ?? ""
        return L10n.tr("computerPage.used", L10n.argument(place), L10n.argument(VMStorage.bytes(storage.usedBytes)), L10n.argument(free))
    }

    private static func boolArg(_ value: Value?) -> Bool? {
        if case let .bool(flag) = value {
            return flag
        }
        return nil
    }

    private static func intArg(_ value: Value?) -> Int? {
        switch value {
        case let .int(index):
            return index
        case let .double(number):
            return Int(number)
        default:
            return nil
        }
    }
}

private final class ActivityLogWatch {
    private weak var log: ActivityLog?
    private var cancellable: AnyCancellable?

    @MainActor
    init(log: ActivityLog, onChange: @escaping @MainActor () -> Void) {
        self.log = log
        log.begin()
        self.cancellable = log.objectWillChange.sink { _ in
            DispatchQueue.main.async {
                onChange()
            }
        }
    }

    @MainActor
    func stop() {
        cancellable?.cancel()
        cancellable = nil
        log?.end()
        log = nil
    }

    deinit {
        cancellable?.cancel()
        let log = self.log
        if let log {
            Task { @MainActor in
                log.end()
            }
        }
    }
}
