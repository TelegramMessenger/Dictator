import AppKit
import HarnessCore
import Observation
import QuartzCore

struct StatusPanelCommand {
    enum Role: String {
        case attention
        case setup
        case start
        case stop
        case open
        case copyDictation
        case recentDictations
        case restart
        case check
        case quit
    }

    let role: Role
    let symbol: String
    let color: NSColor
    let title: String
    var shortcut: String?
    var enabled = true
    var stays = false
    let run: () -> Void
}

struct StatusPanelStat {
    let caption: String
    let value: String
    let section: Section
    let focus: String?
}

struct StatusPanelModel {
    var status: String
    var detail: String
    var color: NSColor
    var busy: Bool
    var stats: [StatusPanelStat]
    var groups: [[StatusPanelCommand]]
    var ready = false
    var working = false

    var shape: [[StatusPanelCommand.Role]] {
        return groups.map { $0.map(\.role) }
    }

    @MainActor
    static func make(_ controller: HarnessController, history: DictationHistory? = nil, open: @escaping (Section?, String?) -> Void) -> StatusPanelModel {
        let telegram = controller.telegramConnected ? L10n.tr("settingsWindow.telegram.connected") : controller.telegramAppProblem.map { L10n.tr("statusPanel.telegram", L10n.argument(HomeSettingsPage.problemSummary($0).lowercased())) } ?? L10n.tr("settingsWindow.telegram.not.connected")
        let model = !controller.model.isEmpty && controller.hasModelKey ? controller.model : nil
        let busy = controller.stopping || controller.isBusy
        let ready = controller.phase == .ready && !controller.stopping
        let stats = [
            StatusPanelStat(caption: L10n.tr("homePage.requests.today"), value: controller.dailyLimit > 0 ? L10n.tr("statusPanel.value", L10n.argument(controller.requestsToday), L10n.argument(controller.dailyLimit)) : "\(controller.requestsToday)", section: .model, focus: "model.dailyLimit"),
            StatusPanelStat(caption: L10n.tr("homePage.plugins"), value: L10n.tr("statusPanel.value.1290", L10n.argument(controller.installedPlugins.count + controller.installedIntegrations.count)), section: .plugins, focus: nil),
            StatusPanelStat(caption: L10n.tr("statusPanel.memories"), value: "\(controller.memories.count)", section: .memory, focus: "memory.list")
        ]
        var agent: [StatusPanelCommand] = []
        if let attention = StatusBar.attention(controller) {
            agent.append(StatusPanelCommand(role: .attention, symbol: "exclamationmark.triangle.fill", color: SettingsColors.amber, title: attention.title, run: { open(attention.section, attention.focus) }))
        }
        if !HomeSettingsPage.setupDone(controller) {
            agent.append(StatusPanelCommand(role: .setup, symbol: "sparkles", color: SettingsColors.accent, title: L10n.tr("statusPanel.finish.setting.up"), run: { open(.overview, nil) }))
        } else if controller.isRunning && controller.phase != .provisioning && controller.phase != .installingPlugin {
            agent.append(StatusPanelCommand(role: .stop, symbol: "stop.fill", color: SettingsColors.rose, title: L10n.tr("statusPanel.stop.agent"), enabled: !controller.stopping, stays: true, run: { controller.stop() }))
        } else {
            agent.append(StatusPanelCommand(role: .start, symbol: "play.fill", color: SettingsColors.mint, title: L10n.tr("dictationOnboardingView.start.agent"), enabled: controller.canStart, stays: true, run: { controller.start() }))
        }
        agent.append(StatusPanelCommand(role: .open, symbol: "macwindow", color: SettingsColors.accent, title: L10n.tr("statusPanel.open.dictator"), run: { open(nil, nil) }))
        let history = history ?? .shared
        if history.lastText != nil {
            agent.append(StatusPanelCommand(role: .copyDictation, symbol: "doc.on.doc", color: SettingsColors.accent, title: L10n.tr("dictationHistory.copyLast"), run: { history.copyLast() }))
        }
        if history.entries.count > 1 {
            agent.append(StatusPanelCommand(role: .recentDictations, symbol: "clock", color: SettingsColors.accent, title: L10n.tr("dictationHistory.title"), run: { open(.dictation, "dictation.history") }))
        }
        var app: [StatusPanelCommand] = []
        if let update = controller.appUpdateReady {
            app.append(StatusPanelCommand(role: .restart, symbol: "arrow.triangle.2.circlepath", color: SettingsColors.mint, title: L10n.tr("statusPanel.restart.to.update.to", L10n.argument(update.title)), run: { controller.installAppUpdate() }))
        }
        let checks = controller.canUpdateApp && !controller.appUpdateChecking
        let check = {
            controller.checkForAppUpdates()
            open(.updates, nil)
        }
        app.append(StatusPanelCommand(role: .check, symbol: "arrow.down.circle", color: SettingsColors.violet, title: L10n.tr("statusPanel.check.for.updates"), enabled: checks, run: check))
        app.append(StatusPanelCommand(role: .quit, symbol: "power", color: NSColor(white: 0.62, alpha: 1), title: L10n.tr("statusPanel.quit.dictator"), shortcut: "⌘Q", run: { NSApp.terminate(nil) }))
        return StatusPanelModel(status: HomeSettingsPage.status(controller), detail: [telegram, model].compactMap { $0 }.joined(separator: " · "), color: HomeSettingsPage.statusColor(controller), busy: busy, stats: stats, groups: [agent, app], ready: ready, working: ready && controller.working)
    }
}

final class StatusPanelWindow: NSPanel {
    var keys: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }

    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        _ = keys?(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), keys?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class StatusPanel: NSObject, NSWindowDelegate {
    private var window: StatusPanelWindow?
    private var view: StatusPanelLoomView?
    private var timer: Timer?
    private var monitors: [Any] = []
    private var watchers: [NSObjectProtocol] = []
    private var appearance: NSKeyValueObservation?
    private var generation = 0
    private var top: CGFloat = 0
    private var opened: TimeInterval = 0
    private var stayed: TimeInterval = 0
    private(set) var closedAt: TimeInterval = 0
    private(set) var dismissedAt: TimeInterval = 0
    var yieldsPressToSource = true
    private var navigate: ((Section?, String?) -> Void)?
    private var closed: (() -> Void)?
    private weak var controller: HarnessController?
    private weak var source: NSWindow?

    var isOpen: Bool {
        return window != nil
    }

    var frame: NSRect? {
        return window?.frame
    }

    func open(under anchor: NSRect, source: NSWindow?, controller: HarnessController, navigate: @escaping (Section?, String?) -> Void, closed: @escaping () -> Void) {
        close(animated: false)
        SettingsTheme.apply()
        self.controller = controller
        self.source = source
        self.navigate = navigate
        self.closed = closed
        let view = StatusPanelLoomView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, 300))
        view.activate = { [weak self] command in self?.run(command) }
        view.visit = { [weak self] stat in self?.go(stat.section, stat.focus) }
        view.onDismiss = { [weak self] in self?.close() }
        self.view = view
        let height = view.update(model(), animated: false)
        let screen = source?.screen ?? NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? anchor
        top = min(anchor.minY, visible.maxY) - 6
        let left = min(max(anchor.midX - StatusPanelLoomView.width / 2, visible.minX + 8), visible.maxX - StatusPanelLoomView.width - 8)
        let panel = StatusPanelWindow(contentRect: NSMakeRect(round(left), round(top - height), StatusPanelLoomView.width, height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.worksWhenModal = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary, .moveToActiveSpace]
        panel.delegate = self
        panel.keys = { [weak self] event in self?.key(event) ?? false }
        panel.setAccessibilityLabel("Dictator")
        let host = NSView(frame: NSMakeRect(0, 0, StatusPanelLoomView.width, height))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        view.frame = host.bounds
        view.autoresizingMask = [.width, .height]
        host.addSubview(view)
        panel.contentView = host
        window = panel
        opened = ProcessInfo.processInfo.systemUptime
        let moves = SettingsMotion.enabled
        panel.alphaValue = moves ? 0 : 1
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        if moves {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
            if let layer = view.layer {
                let origin = min(max(anchor.midX - round(left), 28), StatusPanelLoomView.width - 28)
                let pop = CASpringAnimation(keyPath: "transform")
                pop.fromValue = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(origin, 0, 0), 0.94, 0.94, 1), -origin, 0, 0)
                pop.toValue = CATransform3DIdentity
                pop.mass = 1
                pop.stiffness = 520
                pop.damping = 36
                pop.duration = pop.settlingDuration
                layer.add(pop, forKey: "pop")
            }
        }
        generation += 1
        watch()
        appearance = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.window != nil else { return }
                SettingsTheme.apply()
                self.view?.updateTheme()
                self.refresh()
            }
        }
        let next = Timer(timeInterval: HarnessController.visibleRefresh, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.controller?.refreshNow()
                self?.refresh()
            }
        }
        RunLoop.main.add(next, forMode: .common)
        timer = next
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, !self.spares(event) else { return }
                self.dismiss(by: event)
            }
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let window = self.window else { return }
                if event.window !== window, !self.spares(event) {
                    self.dismiss(by: event)
                }
            }
            return event
        }) {
            monitors.append(monitor)
        }
        let center = NSWorkspace.shared.notificationCenter
        watchers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, ProcessInfo.processInfo.systemUptime - self.opened > 0.5 else { return }
                self.close(animated: false)
            }
        })
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            watchers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.close(animated: false)
                }
            })
        }
    }

    func release(at point: NSPoint) {
        guard let window, let view, window.frame.contains(point) else { return }
        _ = view.release(at: window.convertPoint(fromScreen: point))
    }

    private func model() -> StatusPanelModel {
        guard let controller else {
            return StatusPanelModel(status: "", detail: "", color: .clear, busy: false, stats: [], groups: [])
        }
        return StatusPanelModel.make(controller, open: { [weak self] section, focus in self?.go(section, focus) })
    }

    private func watch() {
        let token = generation
        withObservationTracking {
            refresh()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == token, self.window != nil else { return }
                self.watch()
            }
        }
    }

    private func refresh() {
        guard let view, let window else { return }
        let height = view.update(model(), animated: true)
        guard abs(height - window.frame.height) > 0.5 else { return }
        let frame = NSMakeRect(window.frame.minX, round(top - height), window.frame.width, height)
        window.setFrame(frame, display: true)
        window.contentView?.frame = NSMakeRect(0, 0, frame.width, height)
        view.frame = NSMakeRect(0, 0, frame.width, height)
        window.invalidateShadow()
    }

    func run(_ command: StatusPanelCommand) {
        if command.stays {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - stayed > min(NSEvent.doubleClickInterval, 0.5) else { return }
            stayed = now
            command.run()
        } else {
            close(animated: false)
            command.run()
        }
    }

    private func go(_ section: Section?, _ focus: String?) {
        let navigate = self.navigate
        close(animated: false)
        navigate?(section, focus)
    }

    private func key(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            let typed = [event.charactersIgnoringModifiers, event.characters].compactMap { $0?.lowercased() }
            if typed.contains("q") {
                close(animated: false)
                NSApp.terminate(nil)
                return true
            }
            if typed.contains("w") {
                close()
                return true
            }
            return false
        }
        switch event.keyCode {
        case 53:
            close()
            return true
        case 125, 124:
            view?.select(delta: 1)
            return true
        case 126, 123:
            view?.select(delta: -1)
            return true
        case 48:
            view?.select(delta: flags.contains(.shift) ? -1 : 1)
            return true
        case 36, 76, 49:
            return event.isARepeat || (view?.activateSelected() ?? false)
        default:
            return false
        }
    }

    static func covers(_ frame: NSRect, _ point: NSPoint, top: CGFloat) -> Bool {
        return point.x >= frame.minX && point.x < frame.maxX && point.y >= frame.minY && point.y <= max(top, frame.maxY)
    }

    private func covers(_ point: NSPoint) -> Bool {
        guard let source else { return false }
        return StatusPanel.covers(source.frame, point, top: source.screen?.frame.maxY ?? source.frame.maxY)
    }

    private var overSource: Bool {
        return covers(NSEvent.mouseLocation)
    }

    static let sourceGrace: TimeInterval = 0.25

    static func spares(yields: Bool, aims: Bool, onSource: Bool, timestamp: TimeInterval, opened: TimeInterval) -> Bool {
        if yields {
            return aims
        }
        return timestamp <= opened || (onSource && timestamp <= opened + sourceGrace)
    }

    private func spares(_ event: NSEvent) -> Bool {
        return StatusPanel.spares(yields: yieldsPressToSource, aims: aimsAtSource(event), onSource: source != nil && event.window === source, timestamp: event.timestamp, opened: opened)
    }

    private func dismiss(by event: NSEvent) {
        if aimsAtSource(event) {
            dismissedAt = ProcessInfo.processInfo.systemUptime
        }
        close()
    }

    private func aimsAtSource(_ event: NSEvent) -> Bool {
        guard event.type != .otherMouseDown, let source else { return false }
        let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
        return event.window === source || covers(point) || overSource
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (yieldsPressToSource && overSource ? 0.3 : 0)) { [weak self] in
            guard let self, self.window === window, !window.isKeyWindow else { return }
            self.close()
        }
    }

    func close(animated: Bool = true) {
        guard let window else { return }
        self.window = nil
        closedAt = ProcessInfo.processInfo.systemUptime
        generation += 1
        appearance?.invalidate()
        appearance = nil
        timer?.invalidate()
        timer = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        watchers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        watchers = []
        window.delegate = nil
        window.keys = nil
        let view = self.view
        view?.activate = nil
        view?.visit = nil
        view?.onDismiss = nil
        self.view = nil
        navigate = nil
        let closed = self.closed
        self.closed = nil
        if animated, SettingsMotion.enabled {
            window.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.1
                window.animator().alphaValue = 0
            }, completionHandler: {
                window.orderOut(nil)
                view?.removeFromSuperview()
            })
        } else {
            window.orderOut(nil)
            view?.removeFromSuperview()
        }
        closed?()
    }
}
