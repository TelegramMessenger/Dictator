import AppKit
import ColorPalette
import Combine
import HarnessCore
import Observation
import QuartzCore

private final class SettingsToastCloseButton: NSButton {
    private var tracking: NSTrackingArea?
    private var hovering = false
    private let onTap: () -> Void

    init(frame frameRect: NSRect, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: frameRect)
        wantsLayer = true
        isBordered = false
        title = ""
        imagePosition = .imageOnly
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        target = self
        action = #selector(handleClick)
        setAccessibilityLabel(L10n.tr("settingsAbout.close"))
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func handleClick() {
        onTap()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        hovering = true
        updateBackground()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hovering = false
        updateBackground()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            hovering = false
            updateBackground()
        }
    }

    func updateAppearance() {
        let palette = SettingsTheme.palette
        let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold).applying(.init(paletteColors: [palette.grayText]))
        image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        updateBackground()
    }

    private func updateBackground() {
        let color = hovering ? SettingsTheme.palette.text.withAlphaComponent(0.08) : NSColor.clear
        layer?.backgroundColor = color.cgColor
    }
}

private final class SettingsToastView: NSView {
    let text: String

    static func duration(_ text: String) -> Double {
        return min(12, 4 + Double(text.count) / 20)
    }

    private let glass = NSVisualEffectView()
    private let icon = NSImageView(frame: NSMakeRect(0, 0, 18, 18))
    private let label = NSTextField(wrappingLabelWithString: "")
    private let closeButton: SettingsToastCloseButton
    private var measuredLabelSize: NSSize = .zero

    override var isFlipped: Bool { true }

    init(_ text: String, dismiss: @escaping () -> Void) {
        self.text = text
        self.closeButton = SettingsToastCloseButton(frame: NSMakeRect(0, 0, 24, 24), onTap: dismiss)
        super.init(frame: NSMakeRect(0, 0, 300, 44))
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = 22
        layer?.cornerCurve = .continuous
        layer?.borderWidth = .borderSize

        shadow = NSShadow()
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 12
        layer?.shadowOffset = NSMakeSize(0, -4)

        glass.material = .popover
        glass.blendingMode = .withinWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 22
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        addSubview(glass)

        icon.imageAlignment = .alignCenter
        icon.imageScaling = .scaleNone
        icon.setAccessibilityElement(false)
        addSubview(icon)

        label.stringValue = text
        label.font = .systemFont(ofSize: 13)
        label.alignment = SettingsTheme.textAlignment
        label.maximumNumberOfLines = 3
        label.lineBreakMode = .byWordWrapping
        label.isEditable = false
        label.isSelectable = false
        label.isBezeled = false
        label.drawsBackground = false
        label.setAccessibilityElement(false)
        addSubview(label)

        addSubview(closeButton)

        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
        updateTheme()

        DispatchQueue.main.asyncAfter(deadline: .now() + SettingsToastView.duration(text)) { [weak self] in
            if self?.superview != nil {
                dismiss()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateTheme() {
        let palette = SettingsTheme.palette
        glass.appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
        layer?.borderColor = palette.border.cgColor
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold).applying(.init(paletteColors: [SettingsTheme.onAccent, palette.accent]))
        icon.image = NSImage(systemSymbolName: "info.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        label.textColor = palette.text
        label.alignment = SettingsTheme.textAlignment
        closeButton.updateAppearance()
    }

    func fit(_ maxWidth: CGFloat) -> NSSize {
        let horizontalChrome: CGFloat = 16 + 18 + 10 + 10 + closeButton.frame.width + 12
        let availableWidth = max(60, maxWidth - horizontalChrome)
        let font = NSFont.systemFont(ofSize: 13)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.alignment = SettingsTheme.textAlignment
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: style])
        let rect = attributed.boundingRect(
            with: NSSize(width: availableWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let clampedHeight = min(ceil(rect.height), lineHeight * 3 + 4)
        let measuredWidth = min(availableWidth, ceil(rect.width) + 2)
        measuredLabelSize = NSSize(width: measuredWidth, height: clampedHeight)
        return NSMakeSize(min(maxWidth, measuredWidth + horizontalChrome), max(44, clampedHeight + 24))
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        icon.frame = NSMakeRect(16, floor((frame.height - 18) / 2), 18, 18)
        let labelHeight = measuredLabelSize.height > 0 ? measuredLabelSize.height : label.fittingSize.height
        let labelWidth = max(40, frame.width - 16 - 18 - 10 - 10 - closeButton.frame.width - 12)
        label.frame = NSMakeRect(16 + 18 + 10, floor((frame.height - labelHeight) / 2), labelWidth, labelHeight)
        closeButton.frame = NSMakeRect(frame.width - closeButton.frame.width - 10, floor((frame.height - closeButton.frame.height) / 2), closeButton.frame.width, closeButton.frame.height)
        if SettingsTheme.isRTL {
            for child in [icon, label, closeButton] as [NSView] {
                child.frame = SettingsTheme.directional(child.frame, in: bounds.width)
            }
        }
    }
}

@MainActor
private final class SettingsRootView: NSView {
    static let sidebarWidth: CGFloat = SettingsSidebarLoomView.width

    private let glass = NSVisualEffectView()
    private let shade = NSView()
    let sidebarView = SettingsSidebarLoomView(frame: .zero)
    private let divider = NSView()
    private let contentBackdrop = NSView()
    private(set) var hosted: NSView?
    private var toast: SettingsToastView?

    override var isFlipped: Bool { true }

    var contentFrame: NSRect {
        let x = SettingsRootView.sidebarWidth + .borderSize
        let ltr = NSMakeRect(x, 0, max(0, frame.width - x), frame.height)
        return SettingsTheme.isRTL ? SettingsTheme.directional(ltr, in: bounds.width) : ltr
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .followsWindowActiveState
        addSubview(glass)

        shade.wantsLayer = true
        addSubview(shade)

        addSubview(sidebarView)

        divider.wantsLayer = true
        addSubview(divider)

        contentBackdrop.wantsLayer = true
        addSubview(contentBackdrop)

        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setHosted(_ view: NSView?) {
        guard view !== hosted else { return }
        hosted?.removeFromSuperview()
        hosted = view
        if let view {
            view.frame = contentFrame
            if let toast {
                addSubview(view, positioned: .below, relativeTo: toast)
            } else {
                addSubview(view)
            }
            if !(view is DictatorLoomPageView) {
                SettingsMotion.appear(view)
            }
        }
        needsLayout = true
    }

    func capturePage() -> CGImage? {
        return DictatorPageMotion.capture(contentFrame, in: self)
    }

    func sidebarIcon(_ section: Section) -> NSRect? {
        return sidebarView.iconFrame(for: section).map { convert($0, from: sidebarView) }
    }

    func turnPage(from snapshot: CGImage?, icon source: NSRect?, forward: Bool) {
        let travel: CGFloat = forward ? 1 : -1
        if let snapshot {
            let ghost = DictatorPageGhost(frame: contentFrame, image: snapshot)
            addSubview(ghost, positioned: .above, relativeTo: hosted ?? contentBackdrop)
            DictatorPageMotion.leave(ghost, travel: travel)
        }
        if let hosted {
            DictatorPageMotion.cascade(hosted, from: 14 * travel)
        }
        DictatorPageMotion.flyIcon(in: self, from: source, to: hosted)
    }

    func showToast(_ text: String?, dismiss: @escaping () -> Void) {
        guard toast?.text != text else { return }
        let old = toast
        toast = text.map { SettingsToastView($0, dismiss: dismiss) }
        if let toast {
            addSubview(toast)
            placeToast()
            if SettingsMotion.enabled, window?.occlusionState.contains(.visible) == true, let layer = toast.layer {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = SettingsMotion.duration
                layer.add(fade, forKey: "toastFade")

                let rise = CABasicAnimation(keyPath: "transform.translation.y")
                rise.fromValue = 14
                rise.toValue = 0
                rise.duration = 0.26
                rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(rise, forKey: "toastRise")
            }
        }
        if let old {
            dismissToastView(old)
        }
        needsLayout = true
    }

    private func dismissToastView(_ view: NSView) {
        guard SettingsMotion.enabled, view.window != nil, let layer = view.layer else {
            view.removeFromSuperview()
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak view] in
            view?.removeFromSuperview()
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
        fade.toValue = 0
        fade.duration = SettingsMotion.duration
        layer.opacity = 0
        layer.add(fade, forKey: "toastDismiss")
        CATransaction.commit()
    }

    private func placeToast() {
        guard let toast else { return }
        let area = contentFrame
        let size = toast.fit(min(560, max(160, area.width - 40)))
        toast.frame = NSMakeRect(floor(area.midX - size.width / 2), frame.height - size.height - 18, size.width, size.height)
    }

    func updateColors() {
        let palette = SettingsTheme.palette
        glass.appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
        let shadeColor = SettingsTheme.monochrome
            ? (palette.isDark ? NSColor.black.withAlphaComponent(0.45) : NSColor.white.withAlphaComponent(0.35))
            : .clear
        shade.layer?.backgroundColor = shadeColor.cgColor
        divider.layer?.backgroundColor = palette.border.cgColor
        contentBackdrop.layer?.backgroundColor = palette.listBackground.cgColor
        layer?.backgroundColor = palette.listBackground.cgColor
        sidebarView.updateTheme()
        toast?.updateTheme()
    }

    override func layout() {
        super.layout()
        let sidebarRect = NSMakeRect(0, 0, SettingsRootView.sidebarWidth, frame.height)
        glass.frame = sidebarRect
        shade.frame = sidebarRect
        sidebarView.frame = sidebarRect
        divider.frame = NSMakeRect(SettingsRootView.sidebarWidth, 0, .borderSize, frame.height)
        let contentX = SettingsRootView.sidebarWidth + .borderSize
        let ltrContent = NSMakeRect(contentX, 0, max(0, frame.width - contentX), frame.height)
        contentBackdrop.frame = ltrContent
        hosted?.frame = ltrContent
        if SettingsTheme.isRTL {
            for child in [glass, shade, sidebarView, divider, contentBackdrop] as [NSView] {
                child.frame = SettingsTheme.directional(child.frame, in: bounds.width)
            }
            if let hosted {
                hosted.frame = SettingsTheme.directional(hosted.frame, in: bounds.width)
            }
        }
        placeToast()
    }
}

private struct SettingsMoments: Equatable {
    var fullAccess: Bool
    var lockdown: Bool
    var paired: Bool
}

private struct SettingsEffects {
    var moments: SettingsMoments?
    var linked: Date?
}

@MainActor
@Observable
final class SettingsPageObservation {
    private final class Subscription: Sendable {}

    @ObservationIgnored private var current: Subscription?
    private var revision = 0

    func cancel() {
        current = nil
        revision += 1
    }

    func track<T>(_ read: () -> T, onChange: @escaping @MainActor () -> Void) -> T {
        cancel()
        let subscription = Subscription()
        current = subscription
        return withObservationTracking {
            _ = revision
            return read()
        } onChange: { [weak subscription] in
            guard subscription != nil else { return }
            DispatchQueue.main.async { [weak subscription] in
                guard subscription != nil else { return }
                onChange()
            }
        }
    }
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private static var shared: SettingsWindow?

    static func show(_ section: Section? = nil, focus: String? = nil, from source: NSRect? = nil) {
        SettingsTheme.apply()
        let settings = shared ?? SettingsWindow(controller: HarnessController.shared)
        shared = settings
        settings.scaleChanged()
        if let section {
            settings.open(section, focus: focus)
        }
        if settings.window.isMiniaturized {
            settings.window.deminiaturize(nil)
        }
        SettingsWindowMorph.open(settings.window, from: source, show: {
            settings.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }, done: {
            settings.presentOnboarding(DictationOnboardingState.shared.shown)
            settings.celebrateIfReady()
        })
    }

    static func screensChanged() {
        if let shared, shared.window.isVisible {
            shared.scaleChanged()
        } else {
            SettingsTheme.updateScale(NSScreen.main?.backingScaleFactor)
        }
    }

    static func present() -> NSWindow {
        if shared?.window.isVisible != true || shared?.window.isMiniaturized == true {
            show()
        }
        return shared!.window
    }

    static func route(_ value: String) {
        let controller = HarnessController.shared
        if value == "desktop" {
            controller.computerTab = .desktop
        }
        show(Section(rawValue: value) ?? (value == "desktop" ? .computer : nil))
    }

    let window: NSWindow
    private let root: SettingsRootView
    private let controller: HarnessController
    private var section: Section = .overview
    private var switched: CFTimeInterval = 0
    private let memory = MemoryPageState()
    private let telegramPage = TelegramPageState()
    private lazy var telegramActivity = TelegramActivityFeed(urls: (controller.harness?.paths ?? HarnessPaths()).telegramActivityLogs)
    private let model = ModelPageState()
    private let dictation = DictationPageState()
    private let home = HomePageState()
    private let plugins = PluginsPageState()
    private let computer = ComputerPageState()
    private var poller: Timer?
    private var ticker: Timer?
    private var observers: Set<AnyCancellable> = []
    private var reloadScheduled = false
    private var onboarding: NSWindow?
    private let tracking = SettingsPageObservation()
    private var appearance: NSKeyValueObservation?
    private var appliedPaletteName = SettingsTheme.palette.name
    private var history: [Section] = []
    private var keys: Any?
    private var query = ""
    private var dictationBadge = 0
    private var watchingDictation = false
    private var effects = SettingsEffects()
    private var stagedEffects = SettingsEffects()
    private var stagedTake = 0
    private var lab: SetupRehearsal?
    private var loomPageView: DictatorLoomPageView?

    private func hostedView(for target: Section) -> NSView? {
        if let page = DictatorLoomPages.makePage(
            for: target,
            controller: staged,
            homeState: home,
            pluginsState: plugins,
            dictationState: dictation,
            memoryState: memory,
            modelState: model,
            telegramState: telegramPage,
            telegramActivity: telegramActivity,
            computerState: computer,
            setupRehearsal: target == .setupLab ? rehearsal : nil,
            openSection: { [weak self] section, focus in
                self?.open(section, focus: focus)
            },
            anchor: { [weak self] in self?.root },
            invalidate: { [weak self] in
                self?.scheduleReload()
            }
        ), let view = try? DictatorLoomPageView(page: page, frame: root.contentFrame) {
            loomPageView = view
            return view
        }
        loomPageView = nil
        return HostedPages.view(target)
    }

    private var rehearsal: SetupRehearsal {
        if let lab {
            return lab
        }
        let made = SetupRehearsal()
        made.changed = { [weak self] in
            guard let self, self.section == .setupLab else { return }
            self.reload()
        }
        lab = made
        return made
    }

    private var staged: HarnessController {
        return section == .setupLab ? rehearsal.controller : controller
    }

    private init(controller: HarnessController) {
        self.controller = controller
        SettingsDustRenderer.warm()
        let rect = NSMakeRect(0, 0, 980, 680)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.title = "Dictator"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = NSMakeSize(880, 600)
        window.isReleasedWhenClosed = false
        window.backgroundColor = SettingsTheme.palette.listBackground
        root = SettingsRootView(frame: rect)
        window.contentView = root
        super.init()
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Teleharness.main")

        root.sidebarView.onSelectSection = { [weak self] target in
            self?.select(target)
        }
        root.sidebarView.onOpenSearchResult = { [weak self] target, focus in
            self?.open(target, focus: focus)
        }
        root.sidebarView.onSearchChange = { [weak self] text in
            self?.query = text
            self?.reload()
        }
        root.sidebarView.onStatusAction = { [weak self] in
            self?.performStatusAction()
        }
        root.sidebarView.onOpenStatus = { [weak self] in
            self?.openStatusTelegram()
        }

        root.layoutSubtreeIfNeeded()
        root.setHosted(hostedView(for: section))

        let changes: [AnyPublisher<Void, Never>] = [
            DictationSettingsStore.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            DictationController.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            dictation.shortcut.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            dictation.quickAsk.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            dictation.cancel.objectWillChange.map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(changes).sink { [weak self] in
            guard let self else { return }
            if self.section == .dictation {
                self.scheduleReload()
            } else {
                DispatchQueue.main.async { [weak self] in
                    if let self, DictationSettingsStore.shared.badge != self.dictationBadge {
                        self.reload()
                    }
                }
            }
        }.store(in: &observers)

        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, !DictatorModals.hasModals(in: self.window) else { return event }
            let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if held.isEmpty, event.keyCode == 125 || event.keyCode == 126, self.query.isEmpty, !self.hasPopupMenuOnScreen(), self.stepsSections(self.window.firstResponder) {
                self.step(event.keyCode == 125 ? 1 : -1)
                return nil
            }
            guard held == .command else { return event }
            switch event.charactersIgnoringModifiers {
            case "[":
                self.back()
            case "f":
                self.root.sidebarView.focusSearch()
            default:
                return event
            }
            return nil
        }

        DictationOnboardingState.shared.$shown.removeDuplicates().sink { [weak self] shown in
            DispatchQueue.main.async { self?.presentOnboarding(shown) }
        }.store(in: &observers)

        appearance = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.appearanceChanged() }
        }

        reload()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refresh(self.section)
        }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        reload()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        if window.occlusionState.contains(.visible) {
            reload()
        } else {
            updateTicker()
            updatePoller()
        }
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        scaleChanged()
    }

    func scaleChanged() {
        guard SettingsTheme.updateScale(window.screen?.backingScaleFactor ?? window.backingScaleFactor) else { return }
        root.updateColors()
        DictatorModals.updateTheme()
        window.backgroundColor = SettingsTheme.palette.listBackground
        reload(rebuild: true)
    }

    private func appearanceChanged() {
        SettingsTheme.apply()
        guard SettingsTheme.palette.name != appliedPaletteName else { return }
        appliedPaletteName = SettingsTheme.palette.name
        SettingsTheme.applyDockIcon()
        root.updateColors()
        DictatorModals.updateTheme()
        window.backgroundColor = SettingsTheme.palette.listBackground
        reload(rebuild: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard onboarding == nil, !DictatorModals.hasModals(in: window), SettingsWindowMorph.close(window, to: StatusBar.shared.iconFrame) else {
            return true
        }
        window.close()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        DictatorModals.closeAll(in: window)
        telegramActivity.end()
        SettingsDust.reset()
        appearance?.invalidate()
        appearance = nil
        if let keys {
            NSEvent.removeMonitor(keys)
        }
        keys = nil
        stopWatchingDictation()
        dictation.shortcut.stop()
        dictation.quickAsk.stop()
        dictation.cancel.stop()
        ticker?.invalidate()
        ticker = nil
        lab?.pause()
        poller?.invalidate()
        poller = nil
        model.key = ""
        tracking.cancel()
        SettingsWindow.shared = nil
    }

    private func scheduleReload() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.reloadScheduled = false
            self?.reload()
        }
    }

    private func presentOnboarding(_ shown: Bool) {
        if shown, onboarding == nil, window.isVisible, !SettingsWindowMorph.busy {
            let sheet = HostedPages.onboarding()
            onboarding = sheet
            window.beginSheet(sheet)
        } else if !shown, let sheet = onboarding {
            onboarding = nil
            window.endSheet(sheet)
        }
    }

    private func open(_ target: Section, focus: String?) {
        if let focus {
            controller.focusTarget = focus
            if target == .telegram {
                telegramPage.activity = focus == "telegram.activityLog"
                telegramPage.showAll = false
            }
            if let card = ["updates.agentAuto": UpdatesSettingsPage.agentCard(controller), "updates.appAuto": UpdatesSettingsPage.appCard(controller)][focus] {
                SettingsSections.set(card, true)
            }
        }
        let shown = (target == .activity ? Section.computer : target) == section
        select(target)
        if shown, focus != nil {
            reload()
        }
        if let focus {
            loomPageView?.reveal(focus)
            controller.focusTarget = nil
        }
    }

    private func back() {
        select(history.popLast() ?? .overview, remember: false)
    }

    private func hasPopupMenuOnScreen() -> Bool {
        window.attachedSheet != nil || NSApp.windows.contains { $0.isVisible && $0.level.rawValue >= NSWindow.Level.popUpMenu.rawValue }
    }

    private func stepsSections(_ responder: NSResponder?) -> Bool {
        guard let view = responder as? NSView else { return responder === window }
        var current: NSView? = view
        while let item = current {
            if item is NSText || item is NSControl || String(describing: type(of: item)).contains("Hosting") {
                return false
            }
            current = item.superview
        }
        return true
    }

    private func step(_ offset: Int) {
        let order = Section.groups.flatMap(\.1)
        guard let index = order.firstIndex(of: section), order.indices.contains(index + offset) else { return }
        select(order[index + offset])
    }

    func select(_ target: Section, remember: Bool = true) {
        if target == .activity {
            controller.computerTab = .activity
        }
        let target = target == .activity ? Section.computer : target
        guard target != section else { return }
        if remember {
            history = Array((history + [section]).suffix(20))
        }
        SectionTiming.begin(target, from: section, journal: controller.harness?.journal)
        if section == .dictation {
            dictation.shortcut.stop()
            dictation.quickAsk.stop()
            dictation.cancel.stop()
            stopWatchingDictation()
        }
        if section == .setupLab {
            lab?.pause()
        }
        if section == .model {
            model.key = ""
        }
        let order = Section.groups.flatMap(\.1)
        let forward = (order.firstIndex(of: target) ?? 0) >= (order.firstIndex(of: section) ?? 0)
        let now = CACurrentMediaTime()
        let rapid = now - switched < 0.25
        switched = now
        let snapshot = rapid ? nil : root.capturePage()
        let source = rapid ? nil : root.sidebarIcon(target)
        section = target
        if target == .plugins, controller.pluginsTab == "forYou" {
            plugins.tab = .forYou
            controller.pluginsTab = nil
        }
        SettingsDust.reset()
        root.setHosted(hostedView(for: target))
        reload()
        root.layoutSubtreeIfNeeded()
        if !rapid {
            loomPageView?.loomView.updateNow()
            root.turnPage(from: snapshot, icon: source, forward: forward)
        }
        root.displayIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.section == target else { return }
            self.refresh(target)
        }
    }

    private func stopWatchingDictation() {
        guard watchingDictation else { return }
        watchingDictation = false
        DictationSettingsStore.shared.disappear()
    }

    private func refresh(_ section: Section) {
        switch section {
        case .overview:
            controller.refreshMemory()
            controller.refreshSecrets()
            home.detects = true
            reload()
        case .telegram, .mac:
            controller.reloadSettings()
        case .secrets:
            controller.refreshSecrets()
        case .plugins:
            PluginsSettingsPage.refresh(controller, plugins.tab)
        case .computer:
            controller.refreshComputer()
            controller.refreshStorage()
            controller.refreshAgentRelease()
        case .memory:
            controller.refreshMemory()
        case .updates:
            controller.refreshAgentRelease()
        case .model:
            controller.refreshAccounts()
            controller.loadModels()
            controller.refreshChatGPT()
        case .dictation:
            guard SettingsWindow.shared === self, !watchingDictation else { return }
            watchingDictation = true
            DictationSettingsStore.shared.appear()
        default:
            break
        }
    }

    private func reload(rebuild: Bool = false) {
        let stage = staged
        let (sidebarState, message) = tracking.track {
            let state = makeSidebarState(for: stage)
            loomPageView?.syncState()
            return (state, stage.message)
        } onChange: { [weak self] in
            self?.reload()
        }
        root.sidebarView.update(sidebarState)
        if rebuild {
            loomPageView?.updateTheme()
        }
        playEffects()
        updatePoller()
        watchTelegramActivity()
        root.showToast(message) { [weak stage] in
            if stage?.message == message {
                stage?.message = nil
            }
        }
        updateTicker()
    }

    private func makeSidebarState(for stage: HarnessController) -> SettingsSidebarLoomView.State {
        let badges: [Section: Int] = [
            .overview: controller.incidents.filter { $0.resolved == nil }.count,
            .dictation: {
                dictationBadge = DictationSettingsStore.shared.badge
                return dictationBadge
            }(),
            .secrets: controller.secretRequests.count,
            .updates: UpdatesSettingsPage.badge(controller)
        ]
        let groups = SettingsSidebarLoomView.makeGroups(selected: section, badges: badges)
        let setupDone = HomeSettingsPage.setupDone(controller)
        let searchResults = SettingsSidebarLoomView.makeSearchResults(for: query, setupDone: setupDone)
        let status = SettingsSidebarLoomView.makeStatus(for: stage)
        return SettingsSidebarLoomView.State(
            query: query,
            selected: section,
            groups: groups,
            searchResults: searchResults,
            status: status
        )
    }

    private func performStatusAction() {
        let stage = staged
        guard stage.paired else { return }
        if stage.stopping {
            stage.stop()
        } else if stage.isRunning && stage.phase != .provisioning && stage.phase != .installingPlugin {
            stage.stop()
        } else if stage.canStart {
            stage.start()
        }
    }

    private func openStatusTelegram() {
        let stage = staged
        guard stage.paired else { return }
        stage.showTelegram()
    }

    private func watchTelegramActivity() {
        if section == .telegram, telegramPage.activity, window.isVisible {
            telegramActivity.visible = { [weak self] in
                guard let window = self?.window else { return false }
                return window.isVisible && window.occlusionState.contains(.visible) && !NSApp.isHidden
            }
            telegramActivity.begin()
        } else {
            telegramActivity.end()
        }
    }

    private func playEffects() {
        let rehearsing = section == .setupLab
        let stage = staged
        if rehearsing, stagedTake != rehearsal.take {
            stagedTake = rehearsal.take
            stagedEffects = SettingsEffects()
        }
        var track = rehearsing ? stagedEffects : effects
        defer {
            if rehearsing {
                stagedEffects = track
            } else {
                effects = track
            }
        }
        let next = SettingsMoments(fullAccess: stage.telegram.fullAccess && stage.telegram.enabled, lockdown: stage.lockdown, paired: stage.paired)
        let previous = track.moments
        track.moments = next
        celebrateIfReady()
        guard let previous, window.occlusionState.contains(.visible) else {
            if previous != nil, next.paired, previous?.paired == false {
                track.linked = Date()
            }
            return
        }
        if next.paired, !previous.paired {
            track.linked = Date()
        }
        if next.fullAccess, !previous.fullAccess, section == .telegram {
            let colors = SettingsTheme.monochrome ? [SettingsTheme.palette.text, SettingsTheme.palette.grayText] : [SettingsColors.amber, SettingsColors.rose, SettingsColors.violet]
            DictatorCardMotion.sweep("telegram-access-card", in: loomPageView, colors: colors)
        }
        if next.lockdown, !previous.lockdown, section == .overview || section == .computer {
            let card = section == .overview ? "home-lockdown-card" : "computer-lockdown-card"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak page = loomPageView] in
                DictatorCardMotion.clamp(card, in: page, color: SettingsTheme.tint(SettingsColors.violet))
            }
        }
        if let linked = track.linked, section == .overview || rehearsing, window.isKeyWindow {
            track.linked = nil
            if Date().timeIntervalSince(linked) < 300 {
                if let homePage = loomPageView?.page as? HomeLoomPage {
                    homePage.celebrateLink(in: loomPageView)
                } else if let labPage = loomPageView?.page as? SetupLabLoomPage {
                    labPage.celebrateLink()
                }
            }
        }
    }

    private func celebrateIfReady() {
        let stage = staged
        guard section == .overview || section == .setupLab, window.isVisible, window.occlusionState.contains(.visible), !SettingsWindowMorph.busy, !stage.readyCelebrated, HomeSettingsPage.setupDone(stage), HomeSettingsPage.showsReady(stage), !HomeSettingsPage.finishing(stage) else { return }
        stage.readyCelebrated = true
        if let homePage = loomPageView?.page as? HomeLoomPage {
            homePage.celebrateReady(in: loomPageView)
            playReadySweep(in: loomPageView)
        } else if let labPage = loomPageView?.page as? SetupLabLoomPage {
            labPage.celebrateReady()
            playReadySweep(in: labPage.homePageView)
        }
    }

    private func playReadySweep(in page: DictatorLoomPageView?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak page] in
            let colors = SettingsTheme.monochrome ? [SettingsTheme.palette.text, SettingsTheme.palette.grayText] : [SettingsColors.mint, SettingsColors.accent, SettingsColors.violet]
            DictatorCardMotion.sweep("home-ready", in: page, colors: colors)
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if (section == .setupLab ? stagedEffects : effects).linked != nil {
            playEffects()
        }
    }

    private func updatePoller() {
        let wanted = section == .computer && controller.computerTab == .overview && window.isVisible && window.occlusionState.contains(.visible)
        if wanted, poller == nil {
            poller = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.controller.refreshComputer()
                }
            }
        } else if !wanted, let poller {
            poller.invalidate()
            self.poller = nil
        }
    }

    private func updateTicker() {
        let wanted = ((section == .overview && home.ticks) || (section == .plugins && plugins.ticks) || (section == .dictation && dictation.ticks) || (section == .updates && controller.appUpdateLastCheck != nil)) && window.isVisible && window.occlusionState.contains(.visible)
        if wanted, ticker == nil {
            ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reload()
                }
            }
        } else if !wanted, let ticker {
            ticker.invalidate()
            self.ticker = nil
        }
    }
}

enum TelegramSettingsPage {
    static func botStatus(_ bot: TelegramBotStatus) -> String {
        guard bot.hasToken else { return L10n.tr("settingsWindow.add.a.bot.token.to.start") }
        guard bot.enabled else { return L10n.tr("dictationPage.off") }
        let name = bot.bot.map { "@\($0)" } ?? L10n.tr("settingsWindow.the.bot")
        if let since = bot.disconnectedSince {
            let status = L10n.tr("settingsWindow.bot.disconnectedSince", L10n.argument(since.formatted(date: .omitted, time: .standard)))
            if case let .backoff(until) = bot.state {
                return status + " · " + L10n.tr("settingsWindow.reconnecting.at", L10n.argument(until.formatted(date: .omitted, time: .standard)), L10n.argument(bot.error ?? ""))
            }
            return status + " · " + L10n.tr("pluginsPage.connecting")
        }
        switch bot.state {
        case .off:
            return L10n.tr("dictationPage.off")
        case .validating:
            return L10n.tr("pluginsPage.connecting")
        case .polling:
            let connected = bot.busy ? L10n.tr("settingsWindow.connected.as.answering", L10n.argument(name)) : L10n.tr("settingsWindow.connected.as", L10n.argument(name))
            guard let conflict = bot.conflict else { return connected }
            return connected + " · " + L10n.tr("settingsWindow.bot.conflict.at", L10n.argument(conflict.formatted(date: .omitted, time: .shortened)))
        case let .backoff(until):
            let at = until.formatted(date: .omitted, time: .standard)
            return L10n.tr("settingsWindow.reconnecting.at", L10n.argument(at), L10n.argument(bot.error ?? ""))
        case let .failed(reason):
            return reason
        }
    }

    static func copyToPasteboard(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    static let titles: [String: (String, String)] = Dictionary(uniqueKeysWithValues: TelegramCatalog.tools.map { ($0.name, ($0.localizedTitle, $0.localizedSubtitle)) })
    static let rules = ["allow", "confirm", "deny"]
    static let ruleTitles = [L10n.tr("dictationOnboardingView.allow"), L10n.tr("memoryPage.ask"), L10n.tr("pluginsPage.never")]

    static func ruleTitle(_ value: String) -> String {
        switch value {
        case "on":
            return L10n.tr("settingsRows.on")
        case "off":
            return L10n.tr("dictationPage.off")
        default:
            return rules.firstIndex(of: value).map { ruleTitles[$0] } ?? value
        }
    }

    static func grantRow(_ grant: TelegramPermissions.Grant) -> (title: String, subtitle: String) {
        let change = ruleTitle(grant.from) + " → " + ruleTitle(grant.to)
        let parts = grant.key.split(separator: ".", maxSplits: 1).map(String.init)
        let name = parts.count == 2 ? parts[1] : grant.key
        switch parts.first ?? "" {
        case "action":
            return (titles[name]?.0 ?? name, change)
        case "enabled":
            return (L10n.tr("section.let.the.agent.use.telegram"), change)
        case "fullAccess":
            return (L10n.tr("section.full.access"), change)
        case "savedMessages":
            return (L10n.tr("settingsWindow.saved.messages.read"), change)
        case "maxMessages":
            return (L10n.tr("settingsWindow.messages.per.read"), change)
        case "unblock":
            return (name, L10n.tr("settingsWindow.reset.review.unblocked"))
        case "block":
            return (name, L10n.tr("settingsWindow.reset.review.blocked"))
        case "always":
            return (name, L10n.tr("settingsWindow.always.allowed"))
        case "forget":
            return (name, L10n.tr("settingsWindow.reset.review.forgotten"))
        default:
            return (grant.key, change)
        }
    }
}
