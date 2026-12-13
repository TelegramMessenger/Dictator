import AppKit
import LoomUI

@MainActor
final class DictatorExpandMotion {
    private struct Arm {
        let cardID: String
        weak var container: CALayer?
        let original: CGRect
        let point: CGPoint
        let deadline: CFTimeInterval
    }

    private var armed: Arm?
    private weak var overlay: CALayer?
    private static let radius: CGFloat = 9

    func arm(_ id: String, at point: CGPoint, in loom: LoomView) {
        guard let (container, frame) = Self.placement(id, in: loom) else { return }
        armed = Arm(cardID: id, container: container, original: frame,
                    point: CGPoint(x: frame.minX + point.x, y: frame.minY + point.y), deadline: CACurrentMediaTime() + 0.5)
    }

    func update(in loom: LoomView, animated: Bool) {
        guard let armed else { return }
        guard animated, CACurrentMediaTime() < armed.deadline,
              let (container, frame) = Self.placement(armed.cardID, in: loom), container === armed.container else {
            self.armed = nil
            return
        }
        guard abs(frame.height - armed.original.height) > 0.5 else { return }
        self.armed = nil
        play(in: container, from: armed.original, to: frame, at: armed.point)
    }

    private static func placement(_ id: String, in loom: LoomView) -> (CALayer, CGRect)? {
        guard let card = loom.element(id: id), let layer = card.renderObject as? CALayer,
              let container = layer.superlayer, !layer.bounds.isEmpty else { return nil }
        return (container, layer.convert(layer.bounds, to: container))
    }

    private static func outline(_ size: CGSize) -> CGPath {
        let box = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
        let corner = max(0, min(radius, size.height / 2) - 0.5)
        return CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }

    private func play(in container: CALayer, from start: CGRect, to end: CGRect, at point: CGPoint) {
        overlay?.removeFromSuperlayer()
        let host = CALayer()
        host.frame = start.union(end)
        host.zPosition = 60
        host.opacity = 0
        overlay = host

        let frame = host.frame
        let from = start.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let to = end.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let opening = to.height > from.height
        let dark = SettingsTheme.palette.isDark
        let ink = SettingsTheme.palette.accent
        let white = NSColor.white
        let body = CAGradientLayer()
        body.masksToBounds = true
        body.cornerCurve = .continuous
        body.cornerRadius = Self.radius
        let glow = CAGradientLayer()
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        let reach = max(110, max(from.height, to.height) * 1.2)
        let span = dark ? reach : reach + frame.width + frame.height
        if dark {
            body.colors = [0.105, 0.06].map { ink.withAlphaComponent($0).cgColor }
            glow.colors = [0.15, 0.05, 0].map { white.withAlphaComponent($0).cgColor }
            glow.locations = [0, 0.45, 1]
        } else {
            glow.colors = [0.015, 0.046, 0.066, 0.066].map { ink.withAlphaComponent($0).cgColor }
            glow.locations = [0, NSNumber(value: Double(0.45 * reach / span)), NSNumber(value: Double(reach / span)), 1]
        }
        let rim = CAGradientLayer()
        rim.colors = dark
            ? [0.52, 0.17, 0.05, 0.22].map { white.withAlphaComponent($0).cgColor }
            : [white.cgColor, white.withAlphaComponent(0.6).cgColor, ink.withAlphaComponent(0.06).cgColor, ink.withAlphaComponent(0.17).cgColor]
        rim.startPoint = CGPoint(x: 0.32, y: 0)
        rim.endPoint = CGPoint(x: 0.68, y: 1)
        rim.locations = [0, 0.3, 0.7, 1]
        let stroke = CAShapeLayer()
        stroke.fillColor = nil
        stroke.strokeColor = NSColor.black.cgColor
        stroke.lineWidth = 1
        rim.mask = stroke
        body.addSublayer(glow)
        host.addSublayer(body)
        host.addSublayer(rim)

        let duration = SettingsMotion.duration
        let drift = opening ? 0.55 : 0.3
        let curve = CAMediaTimingFunction(name: .easeOut)
        let soft = CAMediaTimingFunction(controlPoints: 0.22, 0.9, 0.3, 1)
        let press = CGPoint(x: min(max(point.x - frame.minX, 0), frame.width), y: min(max(point.y - frame.minY, 0), frame.height))
        let wide = opening ? to : from
        let narrow = opening ? from : to
        let rest = CGPoint(x: press.x - wide.minX, y: min(wide.height - 12, narrow.height + (wide.height - narrow.height) * 0.55))
        let touch = CGPoint(x: press.x - narrow.minX, y: press.y - narrow.minY)
        let initialScale: CGFloat = opening ? 1 : 1.6
        let finalScale: CGFloat = opening ? 1.6 : 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { host.removeFromSuperlayer() }
        container.addSublayer(host)
        for layer in [body, rim] {
            layer.bounds = CGRect(origin: .zero, size: to.size)
            layer.position = CGPoint(x: to.midX, y: to.midY)
            Self.animate(layer, "bounds", from: CGRect(origin: .zero, size: from.size), to: layer.bounds, duration: duration, curve: curve)
            Self.animate(layer, "position", from: CGPoint(x: from.midX, y: from.midY), to: layer.position, duration: duration, curve: curve)
        }
        stroke.path = Self.outline(to.size)
        Self.animate(stroke, "path", from: Self.outline(from.size), to: Self.outline(to.size), duration: duration, curve: curve)
        glow.bounds = CGRect(x: 0, y: 0, width: span * 2, height: span * 2)
        glow.position = opening ? rest : touch
        glow.transform = CATransform3DMakeScale(finalScale, finalScale, 1)
        Self.animate(glow, "position", from: opening ? touch : rest, to: glow.position, duration: drift, curve: soft)
        Self.animate(glow, "transform.scale", from: initialScale, to: finalScale, duration: drift, curve: soft)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = opening ? [0, 0.14, 0.5, 1] : [0, 0.2, 0.5, 1]
        fade.timingFunctions = [curve, CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeIn)]
        fade.duration = opening ? 0.8 : 0.5
        host.add(fade, forKey: "expandGlow")
        CATransaction.commit()
    }

    private static func animate(_ layer: CALayer, _ key: String, from: Any, to: Any, duration: Double, curve: CAMediaTimingFunction) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = curve
        layer.add(animation, forKey: key)
    }
}
