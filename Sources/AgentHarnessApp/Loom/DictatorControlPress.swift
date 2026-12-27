import AppKit
import LoomCore
import LoomUI

@MainActor
final class DictatorControlPress {
    private let effects = NSMapTable<CALayer, DictatorPressGlow>.weakToStrongObjects()
    private weak var active: DictatorPressGlow?

    func handle(_ args: [Value], in view: LoomView, event: NSEvent? = nil) {
        guard args.count == 4, case let .bool(pressed) = args[0] else { return }
        if !pressed {
            active?.release()
            active = nil
            return
        }
        guard let event = event ?? NSApp.currentEvent, let window = view.window, event.window === window,
              let x = args[1].asDouble, let y = args[2].asDouble, case let .bool(accent) = args[3] else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        guard let element = view.deepestElement(at: point, where: { $0.style.onPress != nil && !$0.style.disabled }),
              let layer = view.attachmentLayer(for: element) else { return }
        let glow = effects.object(forKey: layer) ?? DictatorPressGlow(layer: layer)
        effects.setObject(glow, forKey: layer)
        active?.release()
        active = glow
        glow.press(at: CGPoint(x: x, y: y), radius: element.style.cornerRadius, accent: accent,
                   depth: element.kind == .segments ? 0.97 : 0.95)
    }
}

@MainActor
private final class DictatorPressGlow {
    private weak var target: CALayer?
    private let box = CALayer()
    private let glow = CAGradientLayer()
    private let rim = CAGradientLayer()
    private let stroke = CAShapeLayer()
    private var generation = 0
    private var downAt: CFTimeInterval?
    private var depth: CGFloat = 0.95

    init(layer: CALayer) {
        target = layer
        let immediate: [String: CAAction] = [
            "bounds": NSNull(), "position": NSNull(), "colors": NSNull(), "opacity": NSNull(),
            "path": NSNull(), "cornerRadius": NSNull()
        ]
        for layer in [box, glow, rim, stroke] {
            layer.actions = immediate
        }
        box.name = "dictator-control-press"
        box.opacity = 0
        box.masksToBounds = true
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.locations = [0, 0.45, 1]
        rim.startPoint = CGPoint(x: 0.32, y: 0)
        rim.endPoint = CGPoint(x: 0.68, y: 1)
        rim.locations = [0, 0.3, 0.7, 1]
        stroke.fillColor = nil
        stroke.strokeColor = NSColor.black.cgColor
        stroke.lineWidth = 1
        rim.mask = stroke
        box.addSublayer(glow)
        box.addSublayer(rim)
    }

    func press(at point: CGPoint, radius: CGFloat, accent: Bool, depth: CGFloat) {
        guard let target, !target.bounds.isEmpty else { return }
        self.depth = depth
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if box.superlayer !== target { target.addSublayer(box) }
        box.frame = target.bounds
        let bounds = box.bounds
        let corner = min(radius, bounds.height / 2)
        box.cornerRadius = corner
        rim.frame = bounds
        stroke.frame = bounds
        stroke.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                             cornerWidth: max(0, corner - 0.5), cornerHeight: max(0, corner - 0.5), transform: nil)
        let reach = max(54, bounds.height * 2.2)
        glow.bounds = CGRect(x: 0, y: 0, width: reach * 2, height: reach * 2)
        glow.position = CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX),
                                y: min(max(point.y, bounds.minY), bounds.maxY))
        paint(accent: accent)
        CATransaction.commit()

        generation += 1
        downAt = CACurrentMediaTime()
        move(down: true)
        watch(generation)
    }

    func release() {
        guard let downAt else { return }
        self.downAt = nil
        generation += 1
        let token = generation
        let remaining = 0.1 - (CACurrentMediaTime() - downAt)
        guard remaining > 0.005 else {
            move(down: false)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
            guard let self, self.generation == token else { return }
            self.move(down: false)
        }
    }

    private func watch(_ token: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.generation == token, self.downAt != nil else { return }
            if NSEvent.pressedMouseButtons & 1 == 0 {
                self.release()
            } else {
                self.watch(token)
            }
        }
    }

    private func paint(accent: Bool) {
        let white = NSColor.white
        if accent {
            let ink = SettingsTheme.onAccent
            glow.colors = [0.2, 0.07, 0].map { ink.withAlphaComponent($0).cgColor }
            rim.colors = [0.55, 0.2, 0.07, 0.26].map { ink.withAlphaComponent($0).cgColor }
        } else if SettingsTheme.palette.isDark {
            glow.colors = [0.17, 0.06, 0].map { white.withAlphaComponent($0).cgColor }
            rim.colors = [0.52, 0.17, 0.05, 0.22].map { white.withAlphaComponent($0).cgColor }
        } else {
            let ink = SettingsTheme.palette.text
            glow.colors = [0.8, 0.28, 0].map { white.withAlphaComponent($0).cgColor }
            rim.colors = [white.cgColor, white.withAlphaComponent(0.6).cgColor,
                          ink.withAlphaComponent(0.06).cgColor, ink.withAlphaComponent(0.17).cgColor]
        }
    }

    private func move(down: Bool) {
        let token = generation
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !down {
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == token else { return }
                    self.box.removeFromSuperlayer()
                }
            }
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = (box.presentation() ?? box).opacity
        fade.toValue = down ? 1 : 0
        fade.duration = down ? 0.11 : 0.22
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        box.opacity = down ? 1 : 0
        box.add(fade, forKey: "opacity")

        if SettingsMotion.enabled, let target {
            let spring = CASpringAnimation(keyPath: "transform")
            spring.fromValue = (target.presentation() ?? target).transform
            spring.toValue = down ? CATransform3DConcat(target.transform, target.settingsScale(depth)) : target.transform
            spring.mass = 1
            spring.stiffness = down ? 620 : 400
            spring.damping = down ? 34 : 19
            spring.duration = spring.settlingDuration
            if down {
                spring.fillMode = .forwards
                spring.isRemovedOnCompletion = false
            }
            target.add(spring, forKey: "dictator-control-press")
        }
        CATransaction.commit()
    }
}
