import AppKit
import LoomUI

@MainActor
enum DictatorCardMotion {
    private static let margin: CGFloat = 12

    static func sweep(_ id: String, in page: DictatorLoomPageView?, colors: [NSColor]) {
        guard let first = colors.first, let (host, outline) = overlay(id, in: page) else { return }
        let duration = 0.95
        let lag = 0.3
        let timing = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.3, 1)
        func stroke(width: CGFloat, color: NSColor) -> CAShapeLayer {
            let shape = CAShapeLayer()
            shape.frame = host.bounds
            shape.path = outline
            shape.fillColor = nil
            shape.strokeColor = color.cgColor
            shape.lineWidth = width
            shape.lineCap = .round
            shape.strokeStart = 1
            shape.strokeEnd = 1
            return shape
        }

        func reveal(_ shape: CAShapeLayer) {
            let head = CABasicAnimation(keyPath: "strokeEnd")
            head.fromValue = 0
            head.toValue = 1
            head.duration = duration
            head.timingFunction = timing
            let tail = CABasicAnimation(keyPath: "strokeStart")
            tail.fromValue = 0
            tail.toValue = 1
            tail.duration = duration
            tail.beginTime = shape.settingsBegin(lag)
            tail.fillMode = .backwards
            tail.timingFunction = timing
            shape.add(head, forKey: "head")
            shape.add(tail, forKey: "tail")
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { host.removeFromSuperlayer() }
        let glow = stroke(width: 5, color: first.withAlphaComponent(0.35))
        glow.shadowColor = first.cgColor
        glow.shadowOpacity = 0.9
        glow.shadowRadius = 6
        glow.shadowOffset = .zero
        host.addSublayer(glow)
        let gradient = CAGradientLayer()
        gradient.frame = host.bounds
        gradient.colors = (colors.count > 1 ? colors : [first, first]).map(\.cgColor)
        gradient.startPoint = .zero
        gradient.endPoint = CGPoint(x: 1, y: 1)
        let mask = stroke(width: 2, color: .white)
        gradient.mask = mask
        host.addSublayer(gradient)
        reveal(glow)
        reveal(mask)
        CATransaction.commit()
    }

    static func clamp(_ id: String, in page: DictatorLoomPageView?, color: NSColor) {
        guard let (host, outline) = overlay(id, in: page) else { return }
        let border = CAShapeLayer()
        border.frame = host.bounds
        border.path = outline
        border.fillColor = nil
        border.strokeColor = color.cgColor
        border.lineWidth = 2
        border.opacity = 0
        host.addSublayer(border)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { host.removeFromSuperlayer() }
        border.settingsPop(from: 1.09, stiffness: 520, damping: 17)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.1, 0.72, 1]
        fade.duration = 1.4
        border.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    private static func overlay(_ id: String, in page: DictatorLoomPageView?) -> (CALayer, CGPath)? {
        guard let page, DictatorPageMotion.active(page),
              let target = page.loomView.element(id: id), let layer = target.renderObject as? CALayer,
              layer.superlayer != nil, !layer.bounds.isEmpty else { return nil }
        let host = CALayer()
        host.frame = layer.bounds.insetBy(dx: -margin, dy: -margin)
        host.zPosition = 2
        layer.addSublayer(host)
        let card = host.bounds.insetBy(dx: margin + 1, dy: margin + 1)
        return (host, CGPath(roundedRect: card, cornerWidth: 9, cornerHeight: 9, transform: nil))
    }
}
