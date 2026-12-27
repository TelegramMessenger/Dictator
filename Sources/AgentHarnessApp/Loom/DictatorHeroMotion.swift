import AppKit
import LoomUI

@MainActor
enum DictatorHeroMotion {
    static func ready(in page: DictatorLoomPageView?) {
        guard let (host, center) = anchor(in: page) else { return }
        let color = SettingsTheme.palette.accent.nsColor
        for index in 0..<3 {
            ring(in: host, center: center, ink: color, from: 24, to: 86, delay: Double(index) * 0.14, duration: 1.1)
        }
        burst(in: host, center: center, ink: color, count: 26, reach: 84)
    }

    static func paired(in page: DictatorLoomPageView?, landed: @escaping () -> Void) {
        guard let (host, center) = anchor(in: page) else { return }
        let ink = SettingsTheme.tint(Section.telegram.nsColor)
        let route = CGMutablePath()
        route.move(to: CGPoint(x: center.x + 300, y: 18))
        route.addCurve(to: center, control1: CGPoint(x: center.x + 138, y: 6), control2: CGPoint(x: center.x + 22, y: 2))
        let plane = CALayer()
        plane.contents = SettingsTheme.icon("paperplane.fill", Section.telegram.nsColor)
        plane.bounds = CGRect(x: 0, y: 0, width: 22, height: 22)
        let comet = CALayer()
        let tail = CAGradientLayer()
        tail.colors = [ink.withAlphaComponent(0).cgColor, ink.withAlphaComponent(0.9).cgColor]
        tail.startPoint = CGPoint(x: 0, y: 0.5)
        tail.endPoint = CGPoint(x: 1, y: 0.5)
        tail.anchorPoint = CGPoint(x: 1, y: 0.5)
        tail.bounds = CGRect(x: 0, y: 0, width: 74, height: 3)
        tail.position = CGPoint(x: -8, y: 0)
        tail.cornerRadius = 1.5
        tail.shadowColor = ink.cgColor
        tail.shadowOpacity = 0.8
        tail.shadowRadius = 4
        tail.shadowOffset = .zero
        comet.addSublayer(tail)
        let duration = 0.55
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak page, weak host] in
            plane.removeFromSuperlayer()
            comet.removeFromSuperlayer()
            MainActor.assumeIsolated {
                guard let page, let host, DictatorPageMotion.active(page) else { return }
                landed()
                burst(in: host, center: center, ink: ink, count: 14, reach: 46)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak page] in
                    ignite(in: page)
                }
            }
        }
        for (layer, turns, depth) in [(plane, false, 5.0), (comet, true, 4.0)] {
            layer.position = center
            layer.opacity = 0
            layer.zPosition = depth
            host.addSublayer(layer)
            let fly = CAKeyframeAnimation(keyPath: "position")
            fly.path = route
            fly.calculationMode = .paced
            fly.rotationMode = turns ? .rotateAuto : nil
            fly.duration = duration
            fly.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.75, 1)
            layer.add(fly, forKey: "fly")
            layer.add(keyframes("opacity", values: [0, 1, 1, 0], times: [0, 0.18, 0.88, 1], duration: duration), forKey: "appear")
        }
        plane.add(keyframes("transform.scale", values: [0.6, 1, 1, 0.3], times: [0, 0.2, 0.78, 1], duration: duration), forKey: "size")
        tail.add(keyframes("transform.scale.x", values: [0.1, 0.7, 1, 0.15], times: [0, 0.3, 0.75, 1], duration: duration), forKey: "stretch")
        CATransaction.commit()
    }

    private static func ignite(in page: DictatorLoomPageView?) {
        guard let page, DictatorPageMotion.active(page),
              let dot = page.loomView.element(id: "hero-status-dot"), let layer = dot.renderObject as? CALayer,
              let parent = layer.superlayer else { return }
        layer.settingsPop(from: 0.3, stiffness: 420, damping: 13)
        let center = CGPoint(x: layer.frame.midX, y: layer.frame.midY)
        for index in 0..<2 {
            ring(in: parent, center: center, ink: SettingsTheme.palette.accent.nsColor, from: 4, to: 18, delay: Double(index) * 0.14, duration: 0.7)
        }
    }

    private static func anchor(in page: DictatorLoomPageView?) -> (CALayer, CGPoint)? {
        guard let page, DictatorPageMotion.active(page),
              let hero = page.loomView.element(id: "home-hero"), let host = hero.renderObject as? CALayer,
              let brain = page.loomView.element(id: "home-hero-brain") else { return nil }
        let card = page.loomView.absoluteFrame(hero)
        let head = page.loomView.absoluteFrame(brain)
        return (host, CGPoint(x: head.midX - card.minX, y: head.midY - card.minY))
    }

    private static func ring(in host: CALayer, center: CGPoint, ink: NSColor, from: CGFloat, to: CGFloat, delay: Double, duration: Double) {
        let ring = CAShapeLayer()
        ring.bounds = CGRect(x: 0, y: 0, width: to * 2, height: to * 2)
        ring.position = center
        ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 1, dy: 1), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = ink.cgColor
        ring.lineWidth = 1.5
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = from / to
        grow.toValue = 1
        grow.duration = duration
        let fade = keyframes("opacity", values: [0, 0.75, 0], times: [0, 0.15, 1], duration: duration)
        play([grow, fade], on: ring, in: host, duration: duration, delay: delay, timing: CAMediaTimingFunction(name: .easeOut))
    }

    private static func burst(in host: CALayer, center: CGPoint, ink: NSColor, count: Int, reach: CGFloat) {
        for index in 0..<count {
            let angle = CGFloat(index) * .pi * 2 / CGFloat(count) + CGFloat(index % 2) * 0.2
            let distance = reach * (index % 2 == 0 ? 1 : 0.68)
            let spark = CALayer()
            spark.bounds = CGRect(x: 0, y: 0, width: 3, height: 3)
            spark.cornerRadius = 1.5
            spark.backgroundColor = ink.cgColor
            spark.position = center
            let fly = CABasicAnimation(keyPath: "position")
            fly.fromValue = center
            fly.toValue = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
            fly.duration = 0.5
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1
            shrink.toValue = 0.3
            shrink.duration = 0.5
            let fade = keyframes("opacity", values: [1, 1, 0], times: [0, 0.45, 1], duration: 0.5)
            play([fly, fade, shrink], on: spark, in: host, duration: 0.5, delay: 0, timing: CAMediaTimingFunction(controlPoints: 0.1, 0.7, 0.3, 1))
        }
    }

    private static func play(_ animations: [CAAnimation], on layer: CALayer, in host: CALayer, duration: Double, delay: Double, timing: CAMediaTimingFunction) {
        layer.opacity = 0
        layer.zPosition = 3
        host.addSublayer(layer)
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.beginTime = layer.settingsBegin(delay)
        group.timingFunction = timing
        CATransaction.begin()
        CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
        layer.add(group, forKey: "heroCelebration")
        CATransaction.commit()
    }

    private static func keyframes(_ key: String, values: [Double], times: [NSNumber], duration: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = values
        animation.keyTimes = times
        animation.duration = duration
        return animation
    }
}
