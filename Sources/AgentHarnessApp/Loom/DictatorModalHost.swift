import AppKit

private final class DictatorModalPanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if onKeyEvent?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKeyEvent?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

private final class DictatorModalContainerView: NSView {
    var backgroundProvider: () -> NSColor = { .windowBackgroundColor }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    func applyColors() {
        SettingsTheme.apply()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = backgroundProvider().cgColor
            layer?.borderColor = SettingsTheme.palette.grayText.withAlphaComponent(0.1).cgColor
        }
    }
}

private final class DictatorModalOverlayView: NSView {
    private let dimmer = CALayer()
    private let card: NSView
    private let contentSize: (NSSize) -> NSSize
    let container: DictatorModalContainerView
    private var clickedOutside = false
    private var closing = false
    var onDismiss: (() -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(frame: NSRect, contentSize: @escaping (NSSize) -> NSSize) {
        self.contentSize = contentSize
        let size = contentSize(frame.size)
        let cardFrame = NSRect(origin: .zero, size: NSSize(width: size.width + 2, height: size.height + 2))
        card = NSView(frame: cardFrame)
        container = DictatorModalContainerView(frame: cardFrame)
        super.init(frame: frame)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        dimmer.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        dimmer.opacity = 0
        layer?.addSublayer(dimmer)

        card.wantsLayer = true
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.3
        card.layer?.shadowRadius = 20
        card.layer?.shadowOffset = .zero
        container.layer?.cornerRadius = 20
        card.addSubview(container)
        addSubview(card)

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityModal(true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimmer.frame = bounds
        let size = contentSize(bounds.size)
        card.frame = NSRect(
            x: (bounds.midX - (size.width + 2) / 2).rounded(),
            y: (bounds.midY - (size.height + 2) / 2).rounded(),
            width: size.width + 2,
            height: size.height + 2
        )
        container.frame = card.bounds
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        closing ? nil : super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        clickedOutside = !card.frame.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        let outside = !card.frame.contains(convert(event.locationInWindow, from: nil))
        if clickedOutside && outside { onDismiss?() }
        clickedOutside = false
    }

    override func scrollWheel(with event: NSEvent) {}

    func enter() {
        guard SettingsMotion.enabled, let layer = card.layer else { return }
        func spring(_ keyPath: String, from: CGFloat, to: CGFloat, duration: Double) {
            let animation = CASpringAnimation(keyPath: keyPath)
            animation.fromValue = from
            animation.toValue = to
            animation.mass = 3
            animation.stiffness = 1000
            animation.damping = 500
            animation.duration = 0.5
            animation.speed = Float(0.5 / duration)
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            layer.add(animation, forKey: keyPath)
        }
        spring("transform.translation.y", from: 100, to: 0, duration: 0.2)
        spring("opacity", from: 0.1, to: 1, duration: 0.25)
    }

    func setDimmed(_ dimmed: Bool) {
        let opacity: Float = dimmed ? 1 : 0
        guard dimmer.opacity != opacity else { return }
        animateOpacity(on: dimmer, to: opacity, duration: 0.15)
    }

    func exit(animated: Bool) {
        closing = true
        setAccessibilityHidden(true)
        guard animated, SettingsMotion.enabled, let layer else {
            removeFromSuperview()
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.removeFromSuperview() }
        animateOpacity(on: layer, to: 0, duration: 0.25)
        CATransaction.commit()
    }

    private func animateOpacity(on layer: CALayer, to opacity: Float, duration: Double) {
        let from = layer.presentation()?.opacity ?? layer.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = opacity
        if from != opacity && SettingsMotion.enabled {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = from
            animation.toValue = opacity
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(animation, forKey: "opacity")
        }
        CATransaction.commit()
    }
}

@MainActor
class DictatorModalController: NSObject, NSWindowDelegate {
    let frame: NSRect
    private(set) var panel: NSPanel?
    private weak var parentWindow: NSWindow?
    private weak var previousResponder: NSResponder?
    private var overlay: DictatorModalOverlayView?

    private var backingView: NSView?
    private(set) var isViewLoaded = false
    nonisolated(unsafe) private var keyMonitor: Any?

    var isPresented: Bool { panel != nil || overlay != nil }
    private var eventWindow: NSWindow? { overlay?.window ?? panel }

    var view: NSView {
        if let backingView {
            if !isViewLoaded {
                isViewLoaded = true
                viewDidLoad()
            }
            return backingView
        }
        let created = makeView()
        backingView = created
        isViewLoaded = true
        viewDidLoad()
        return created
    }

    var containerBackground: NSColor {
        .windowBackgroundColor
    }

    var shouldCloseAllTheSameModals: Bool {
        false
    }

    func updateTheme() {}

    func presentationSize(fitting availableSize: NSSize?) -> NSSize { frame.size }

    init(frame: NSRect) {
        self.frame = frame
        super.init()
    }

    deinit {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func makeView() -> NSView {
        let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
        content.wantsLayer = true
        content.autoresizingMask = [.width, .height]
        return content
    }

    func loadViewIfNeeded() {
        _ = view
    }

    func viewDidLoad() {}

    func viewDidDisappear(_ animated: Bool) {}

    func returnKeyAction() -> Bool {
        false
    }

    func escapeKeyAction() -> Bool {
        close()
        return true
    }

    func handleKeyEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            let typed = [event.charactersIgnoringModifiers, event.characters].compactMap { $0?.lowercased() }
            if typed.contains("w") {
                return escapeKeyAction()
            }
            return false
        }

        guard flags.isEmpty else { return false }

        switch event.keyCode {
        case 53: // Escape
            return escapeKeyAction()
        case 36, 76: // Return / Keypad Enter
            return returnKeyAction()
        default:
            return false
        }
    }

    fileprivate func showPresentation(in parent: NSWindow?) {
        let contentView = view
        let size = presentationSize(fitting: parent?.contentView?.bounds.size)
        contentView.removeFromSuperview()
        parentWindow = parent

        if let parent, let host = parent.contentView, parent.isVisible, parent.attachedSheet == nil {
            let overlay = DictatorModalOverlayView(frame: host.bounds) { [weak self] availableSize in
                self?.presentationSize(fitting: availableSize) ?? size
            }
            configure(overlay.container, content: contentView, inset: 1)
            overlay.setAccessibilityLabel(contentView.accessibilityLabel())
            overlay.onDismiss = { [weak self] in self?.close() }
            self.overlay = overlay
            if let editor = parent.firstResponder as? NSTextView, editor.isFieldEditor,
               let field = editor.delegate as? NSView {
                previousResponder = field
            } else {
                previousResponder = parent.firstResponder
            }
            host.addSubview(overlay)
            overlay.needsLayout = true
            overlay.layoutSubtreeIfNeeded()
            parent.makeFirstResponder(overlay)
            overlay.enter()
            installKeyMonitor()
            NSAccessibility.post(element: overlay, notification: .layoutChanged)
            return
        }

        let container = DictatorModalContainerView(frame: NSRect(origin: .zero, size: size))
        configure(container, content: contentView, inset: 0)
        presentPanel(container, in: parent)
    }

    private func configure(_ container: DictatorModalContainerView, content: NSView, inset: CGFloat) {
        container.backgroundProvider = { [weak self] in
            self?.containerBackground ?? .windowBackgroundColor
        }
        container.applyColors()
        content.frame = container.bounds.insetBy(dx: inset, dy: inset)
        content.autoresizingMask = [.width, .height]
        container.addSubview(content)
    }

    private func presentPanel(_ container: DictatorModalContainerView, in parent: NSWindow?) {
        let size = container.frame.size
        let window = DictatorModalPanel(
            contentRect: NSRect(origin: Self.centeredOrigin(for: size, in: parent), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = container
        if let label = view.accessibilityLabel(), !label.isEmpty {
            window.setAccessibilityLabel(label)
        }
        window.onKeyEvent = { [weak self] event in
            self?.handleKeyEvent(event) ?? false
        }
        window.onCancel = { [weak self] in
            _ = self?.escapeKeyAction()
        }

        panel = window

        installKeyMonitor()
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        removeKeyMonitor()

        guard isPresented else { return }
        let parent = parentWindow
        let wasTopmost = DictatorModals.topmost(in: parent) === self
        let overlay = self.overlay
        let window = panel
        let previousResponder = self.previousResponder
        self.overlay = nil
        panel = nil
        parentWindow = nil
        self.previousResponder = nil
        DictatorModals.unregister(self)

        window?.delegate = nil
        if let modalPanel = window as? DictatorModalPanel {
            modalPanel.onKeyEvent = nil
            modalPanel.onCancel = nil
        }
        window?.orderOut(nil)
        overlay?.exit(animated: parent?.isVisible == true)
        if let parent, overlay != nil, wasTopmost {
            if let next = DictatorModals.topmost(in: parent)?.overlay {
                parent.makeFirstResponder(next)
            } else if let previousResponder = previousResponder as? NSView, previousResponder.window === parent, !(previousResponder is DictatorModalOverlayView) {
                parent.makeFirstResponder(previousResponder)
            } else {
                parent.makeFirstResponder(nil)
            }
        }

        viewDidDisappear(false)
    }

    fileprivate func setTopmost(_ topmost: Bool) {
        overlay?.setDimmed(topmost)
    }

    fileprivate func updatePresentationTheme() {
        let container = overlay?.container ?? panel?.contentView as? DictatorModalContainerView
        container?.applyColors()
        updateTheme()
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel, notification.object as? NSWindow === panel else { return }
        close()
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, let window = self.eventWindow, event.window === window,
                      self.overlay == nil || DictatorModals.topmost(in: window) === self else {
                    return false
                }
                return self.handleKeyEvent(event)
            }
            return consumed ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private static func centeredOrigin(for size: NSSize, in parent: NSWindow?) -> NSPoint {
        if let parent {
            return NSPoint(
                x: round(parent.frame.midX - size.width / 2),
                y: round(parent.frame.midY - size.height / 2)
            )
        }
        if let screen = NSScreen.main?.visibleFrame {
            return NSPoint(
                x: round(screen.midX - size.width / 2),
                y: round(screen.midY - size.height / 2)
            )
        }
        return .zero
    }
}

@MainActor
enum DictatorModals {
    private struct Entry {
        let controller: DictatorModalController
        weak var parent: NSWindow?
    }

    private static var entries: [Entry] = []

    static func show(_ controller: DictatorModalController, in parent: NSWindow?) {
        prune()
        if controller.shouldCloseAllTheSameModals {
            let modalType = type(of: controller)
            let duplicates = entries
                .filter { $0.parent === parent && type(of: $0.controller) == modalType }
                .map(\.controller)
            for duplicate in duplicates {
                duplicate.close()
            }
        }
        if controller.isPresented {
            controller.close()
        }
        controller.showPresentation(in: parent)
        entries.append(Entry(controller: controller, parent: parent))
        updateStack(in: parent)
    }

    static func closeAll(in parent: NSWindow?) {
        prune()
        let targets: [DictatorModalController]
        if let parent {
            targets = entries.filter { $0.parent === parent }.map(\.controller)
        } else {
            targets = entries.map(\.controller)
        }
        for controller in targets.reversed() {
            controller.close()
        }
    }

    static func hasModals(in parent: NSWindow?) -> Bool {
        prune()
        guard let parent else {
            return !entries.isEmpty
        }
        return entries.contains { $0.parent === parent }
    }

    static func updateTheme() {
        prune()
        SettingsTheme.apply()
        for entry in entries {
            entry.controller.updatePresentationTheme()
        }
    }

    fileprivate static func unregister(_ controller: DictatorModalController) {
        let parent = entries.first { $0.controller === controller }?.parent
        entries.removeAll { $0.controller === controller }
        updateStack(in: parent)
    }

    fileprivate static func topmost(in parent: NSWindow?) -> DictatorModalController? {
        entries.last { $0.parent === parent }?.controller
    }

    private static func updateStack(in parent: NSWindow?) {
        let top = topmost(in: parent)
        for entry in entries where entry.parent === parent {
            entry.controller.setTopmost(entry.controller === top)
        }
    }

    private static func prune() {
        entries.removeAll { !$0.controller.isPresented }
    }
}
