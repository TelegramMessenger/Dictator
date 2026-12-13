import AppKit
import LoomCore
import LoomUI
import QuartzCore

final class DictatorGrainProgressView: NSView, LoomNativeControl {
    private static let thickness: CGFloat = 12
    private let track = CALayer()
    private let fill = CALayer()
    private var canvas: CAMetalLayer?
    private var link: CADisplayLink?
    private var fraction: Double = 0
    private var color: NSColor = .clear
    private var level: CGFloat = -1
    private var velocity: CGFloat = 0
    private var last: CFTimeInterval = 0
    private var calm = false
    private var lead: CGFloat = -1
    private var noted: CFTimeInterval = 0
    private var period: CFTimeInterval = 1
    private var flow: Double = 0
    private var energy: CGFloat = 0
    private var field = SettingsGrainField(seed: UInt64.random(in: 1 ... UInt64.max))
    private var packed: [Float] = []
    private var cursor: SIMD2<Float>?
    private var tracking: NSTrackingArea?

    var view: NSView { self }
    var followsAncestorOpacity: Bool { true }
    var followsAncestorMotion: Bool { true }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        track.cornerRadius = Self.thickness / 2
        track.masksToBounds = true
        layer?.addSublayer(track)
        fill.cornerRadius = Self.thickness / 2
        track.addSublayer(fill)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(1)
        NotificationCenter.default.addObserver(self, selector: #selector(rendererReady), name: SettingsGrainRenderer.didWarm, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(rendererReady), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var target: CGFloat {
        let width = track.frame.width
        return fraction >= 1 ? width + 14 : max(DictatorGrainProgressView.thickness, width * fraction)
    }

    @objc private func rendererReady() {
        place(animated: true)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        place(animated: true)
    }

    private func place(animated: Bool) {
        let width = track.frame.width
        guard width > 0 else { return }
        let moving = SettingsMotion.enabled && window?.occlusionState.contains(.visible) == true
        let renderer = moving ? SettingsGrainRenderer.shared : nil
        if moving, renderer == nil {
            SettingsGrainRenderer.warm()
        }
        let flows = renderer != nil
        if !animated || level < 0 || !flows {
            level = target
            lead = target
            velocity = 0
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.backgroundColor = SettingsTheme.palette.grayBackground.cgColor
        fill.anchorPoint = CGPoint(x: SettingsTheme.isRTL ? 1 : 0, y: 0)
        fill.position = CGPoint(x: SettingsTheme.isRTL ? width : 0, y: 0)
        fill.backgroundColor = color.cgColor
        fill.bounds = CGRect(x: 0, y: 0, width: min(width, target), height: DictatorGrainProgressView.thickness)
        fill.isHidden = flows
        CATransaction.commit()
        guard let renderer else {
            stop()
            canvas?.removeFromSuperlayer()
            canvas = nil
            return
        }
        let layer = canvas ?? renderer.makeLayer()
        if canvas == nil {
            track.addSublayer(layer)
            canvas = layer
        }
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setAffineTransform(CGAffineTransform(scaleX: SettingsTheme.isRTL ? -1 : 1, y: 1))
        layer.frame = track.bounds
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: max(1, track.bounds.width * scale), height: max(1, track.bounds.height * scale))
        CATransaction.commit()
        start()
    }

    private func start() {
        guard link == nil else {
            return
        }
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        last = CACurrentMediaTime()
        render()
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        guard window != nil, canvas != nil else {
            stop()
            return
        }
        if link.targetTimestamp - link.timestamp < 0.012 {
            calm.toggle()
            if calm {
                return
            }
        }
        let delta = CGFloat(min(0.05, max(0, now - last)))
        last = now
        let goal = target
        let ends = fraction <= 0 || fraction >= 1
        let active: CGFloat = ends ? 0 : 1
        energy += (active - energy) * min(1, delta * 4)
        if ends, abs(goal - level) < 0.3, abs(velocity) < 2, abs(energy - active) < 0.02 {
            level = goal
            lead = goal
            velocity = 0
            energy = active
            if fraction <= 0 {
                field = SettingsGrainField(seed: UInt64.random(in: 1 ... UInt64.max))
            } else {
                field.step(delta: 1 / 60, level: Float(level), flow: Float(flow), energy: 0, height: Float(track.bounds.height), width: Float(track.bounds.width))
            }
            render()
            stop()
            return
        }
        if ends || lead < 0 || abs(goal - lead) > 36 {
            lead = goal
        } else {
            let left = max(Double(delta), noted + period - now)
            lead += (goal - lead) * min(1, delta / CGFloat(left))
        }
        velocity += ((lead - level) * 90 - velocity * 19) * delta
        level += velocity * delta
        let wanted = min(1.3, pow(fraction, 1.15) + min(0.4, Double(abs(velocity)) / 300))
        flow += (wanted - flow) * min(1, Double(delta) * 1.5)
        field.step(delta: Float(delta), level: Float(level), flow: Float(flow), energy: Float(energy), height: Float(track.bounds.height), width: Float(track.bounds.width), cursor: cursor)
        render()
    }

    private func render() {
        guard let renderer = SettingsGrainRenderer.shared, let canvas else { return }
        var uniforms = SettingsGrainUniforms()
        uniforms.ink = SettingsGrainRenderer.components(color)
        uniforms.size = SIMD4(Float(track.bounds.width), Float(track.bounds.height), Float(canvas.contentsScale), 0)
        field.write(into: &packed, level: Float(level), width: Float(track.bounds.width))
        canvas.opacity = fraction <= 0 ? Float(energy) : 1
        renderer.draw(uniforms, grains: packed, into: canvas)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let next = min(max(element.style.value, 0), 1)
        let ink = NSColor(cgColor: theme.color(element.style.tint, default: "accent")) ?? SettingsColors.accent
        setAccessibilityLabel(element.style.accessibilityLabel)
        setAccessibilityValue(next)
        let trackColor = SettingsTheme.palette.grayBackground.cgColor
        guard next != fraction || ink != color || track.backgroundColor != trackColor else { return }
        if next != self.fraction {
            let now = CACurrentMediaTime()
            let gap = now - noted
            if noted > 0, gap > 0.05, gap < 4 {
                period = min(2.5, max(0.2, period * 0.5 + gap * 0.5))
            }
            noted = now
        }
        self.fraction = next
        self.color = ink
        place(animated: animated)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    private func follow(_ event: NSEvent) {
        let spot = convert(event.locationInWindow, from: nil)
        cursor = SIMD2(Float(SettingsTheme.isRTL ? track.bounds.width - spot.x : spot.x), Float(spot.y - track.frame.minY))
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        follow(event)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        follow(event)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        cursor = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        stop()
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cursor = nil
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(rendererReady), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        place(animated: false)
    }

    override func layout() {
        super.layout()
        let thickness = Self.thickness
        let frame = NSRect(x: 0, y: floor((bounds.height - thickness) / 2), width: bounds.width, height: thickness)
        guard track.frame != frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = frame
        CATransaction.commit()
        place(animated: false)
    }
}
