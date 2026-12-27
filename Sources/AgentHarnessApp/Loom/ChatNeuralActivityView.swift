import AppKit
import NeuralActivityViews
import PlatformServices

final class ChatNeuralActivityView: NSView {
    var color: NSColor = .labelColor {
        didSet {
            configure()
        }
    }

    var isQuiet: Bool = false {
        didSet {
            surface.setQuiet(isQuiet)
        }
    }

    func excite() {
        surface.excite()
    }

    var isInteractive = false {
        didSet {
            window?.invalidateCursorRects(for: self)
        }
    }

    var cloudSide: CGFloat? {
        didSet {
            surface.cloudSide = cloudSide
        }
    }

    var effectSide: CGFloat? {
        didSet {
            surface.setReach(effectSide)
        }
    }

    private(set) var cloudCenter: CGPoint?

    func stretch(to frame: NSRect, cloudCenter center: CGPoint?) {
        guard self.frame != frame || cloudCenter != center else {
            return
        }
        cloudCenter = center
        surface.setAnchor(center)
        self.frame = frame
        window?.invalidateCursorRects(for: self)
        if window != nil, !isHidden {
            surface.flush()
        }
    }

    var interactionChanged: ((Bool) -> Void)?
    var burst: (() -> Void)?
    private(set) var reached: NSPoint?

    private var dragging = false
    private var interacting = false
    private var movedAt: CFTimeInterval = 0
    private var tappedAt: CFTimeInterval = 0
    private var pull: Float = 0
    private var notch = 0
    private var buttonWatch: Timer?
    private let surface = ChatNeuralActivitySurface()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        surface.settled = { [weak self] in
            self?.settle()
        }
        surface.tore = { [weak self] in
            guard let self, self.window != nil else {
                return
            }
            self.pull = 0
            self.notch = 0
            self.tap(.levelChange)
        }
        surface.burst = { [weak self] in
            guard let self, self.window != nil else {
                return
            }
            self.pull = 0
            self.notch = 0
            self.tap(.levelChange)
            self.burst?()
        }
        surface.landed = { [weak self] in
            guard let self, self.window != nil else {
                return
            }
            self.tap(.alignment)
        }
        wantsLayer = true
        surface.layer.actions = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        surface.layer.frame = bounds
        layer?.addSublayer(surface.layer)
        configure()
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool {
        return true
    }

    override func updateLayer() {
    }

    override var isFlipped: Bool {
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configure()
        updateTimer()
        if window == nil {
            endInteraction()
        }
    }

    private func settle() {
        guard interacting, !dragging else {
            return
        }
        interacting = false
        interactionChanged?(false)
    }

    private var grip: NSRect {
        guard let cloudSide, cloudSide > 0 else {
            return bounds
        }
        let center = cloudCenter ?? CGPoint(x: bounds.midX, y: bounds.midY)
        return NSRect(x: center.x - cloudSide / 2, y: center.y - cloudSide / 2, width: cloudSide, height: cloudSide)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        guard view === self, isInteractive, let superview else {
            return view
        }
        return grip.contains(convert(point, from: superview)) ? view : nil
    }

    override var mouseDownCanMoveWindow: Bool {
        return isInteractive ? false : super.mouseDownCanMoveWindow
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return isInteractive ? true : super.acceptsFirstMouse(for: event)
    }

    private func tap(_ pattern: PlatformHapticPattern) {
        tappedAt = CACurrentMediaTime()
        Platform.current.haptics.perform(pattern, performanceTime: .now)
    }

    private static func notch(_ pull: Float) -> Int {
        return Int(pow(min(1, max(0, pull)), 1.6) * 14)
    }

    private func watch() {
        let now = CACurrentMediaTime()
        if now - movedAt > 0.4, Platform.current.input.pressedMouseButtons & 1 == 0 {
            drop()
            return
        }
        guard pull > 0.45, pull < 1 else {
            return
        }
        let beat = 0.42 - 0.34 * Double((pull - 0.45) / 0.55)
        if now - tappedAt >= beat {
            tap(.generic)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isInteractive {
            addCursorRect(grip, cursor: .openHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isInteractive, !dragging, surface.grab(at: convert(event.locationInWindow, from: nil)) else {
            super.mouseDown(with: event)
            return
        }
        dragging = true
        movedAt = CACurrentMediaTime()
        reached = event.locationInWindow
        pull = 0
        notch = 0
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            self?.watch()
        }
        RunLoop.main.add(timer, forMode: .common)
        buttonWatch = timer
        Platform.current.cursor.push(.closedHand)
        tap(.alignment)
        if !interacting {
            interacting = true
            interactionChanged?(true)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else {
            super.mouseDragged(with: event)
            return
        }
        movedAt = CACurrentMediaTime()
        reached = event.locationInWindow
        guard let pull = surface.drag(to: convert(event.locationInWindow, from: nil)) else {
            return
        }
        self.pull = pull
        let level = ChatNeuralActivityView.notch(pull)
        if level != notch {
            notch = level
            if movedAt - tappedAt > 0.03 {
                tap(.alignment)
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else {
            super.mouseUp(with: event)
            return
        }
        drop()
    }

    private func drop() {
        guard dragging else {
            return
        }
        dragging = false
        buttonWatch?.invalidate()
        buttonWatch = nil
        Platform.current.cursor.pop()
        if pull > 0.15, pull < 1 {
            tap(.generic)
        }
        pull = 0
        notch = 0
        if !surface.release() {
            settle()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        configure()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.layer.frame = bounds
        CATransaction.commit()
        configure()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateTimer()
        endInteraction()
    }

    private func endInteraction() {
        drop()
        if interacting {
            surface.calm()
        }
        settle()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateTimer()
    }

    private var backingScale: CGFloat {
        return window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 2
    }

    func morph(radius: CGFloat, mark: CGImage, markSize: NSSize, completion: @escaping () -> Void) {
        surface.morph(radius: radius, mark: mark, markSize: markSize, completion: completion)
    }

    private func configure() {
        surface.update(size: bounds.size, scale: backingScale, tint: color.cgColor, space: window?.colorSpace?.cgColorSpace ?? CGColorSpaceCreateDeviceRGB())
    }

    private func updateTimer() {
        surface.setPlaying(!isHiddenOrHasHiddenAncestor, in: window)
    }

    deinit {
        buttonWatch?.invalidate()
    }
}
