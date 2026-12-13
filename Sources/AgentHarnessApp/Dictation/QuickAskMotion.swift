import AppKit
import CoreText
import QuartzCore

@MainActor
final class QuickAskOrb: NSView {
    private var listening: Bool?
    private var dots: [CALayer] = []

    func setActive(_ active: Bool, recording: Bool) {
        let mode = active ? recording : nil
        guard dots.isEmpty || listening != mode else { return }
        listening = mode
        wantsLayer = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        for i in 0..<85 {
            if dots.count == i {
                let star = CALayer()
                let size = 1.2 + 1.8 * pow(CGFloat((i * 37) % 83) / 83, 3)
                star.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                star.cornerRadius = size / 2
                star.backgroundColor = NSColor.white.cgColor
                star.shadowColor = NSColor.white.cgColor
                star.shadowOffset = .zero
                star.shadowRadius = 2
                star.shadowOpacity = 0.7
                star.opacity = 0.27 + Float((i * 31) % 75) / 110
                layer?.addSublayer(star)
                dots.append(star)
            }
            let star = dots[i]
            let a = CGFloat(i) * 2.39996
            let r = bounds.width * 0.43 * sqrt(CGFloat(i + 1) / 85)
            let x = CGFloat(i % 17 - 8)
            let y = CGFloat(i / 17 - 2) * (7 - abs(x) * 0.7)
            star.position = recording ? CGPoint(x: center.x + x * 2.25, y: center.y + y)
                                      : CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
            star.removeAllAnimations()
            if active && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let pulse = CABasicAnimation(keyPath: recording ? "position.y" : "opacity")
                pulse.fromValue = recording ? center.y + y * 0.23 : 0.22
                pulse.toValue = recording ? center.y + y : 0.94
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.duration = recording ? 0.28 : 0.77
                pulse.timeOffset = recording ? Double(i % 17) * 0.075 : Double(i) * 0.137
                star.add(pulse, forKey: "pulse")
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = 0.76
        spring.toValue = 1
        spring.damping = 12
        spring.duration = spring.settlingDuration
        layer?.add(spring, forKey: "press")
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

@MainActor
enum QuickAskMotion {
    static func open(card: NSView, orb: NSView, text: NSTextView, controls: [NSView]) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = card.layer else { return }
        let start = CGRect(x: card.bounds.midX - 90, y: card.bounds.maxY - 56, width: 180, height: 56)
        let path = CGPath(roundedRect: card.bounds, cornerWidth: 25, cornerHeight: 25, transform: nil)
        let shape = CAShapeLayer()
        shape.path = path
        layer.mask = shape
        let opening = CABasicAnimation(keyPath: "path")
        opening.fromValue = CGPath(roundedRect: start, cornerWidth: 28, cornerHeight: 28, transform: nil)
        opening.toValue = path
        opening.duration = 0.32
        opening.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        shape.add(opening, forKey: "expand")
        let border = CAShapeLayer()
        border.path = path
        border.lineWidth = 2
        border.fillColor = nil
        border.strokeColor = NSColor.white.withAlphaComponent(0.65).cgColor
        border.strokeEnd = 0
        layer.addSublayer(border)
        let time = CACurrentMediaTime()
        for key in ["strokeStart", "strokeEnd"] {
            let draw = CABasicAnimation(keyPath: key)
            draw.fromValue = 0
            draw.toValue = 1
            draw.duration = 0.52
            draw.beginTime = time + (key == "strokeStart" ? 0.19 : 0.07)
            draw.fillMode = .forwards
            draw.isRemovedOnCompletion = false
            border.add(draw, forKey: key)
        }
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = CGPoint(x: start.minX + 33, y: start.midY)
        move.duration = 0.31
        move.timingFunction = opening.timingFunction
        orb.layer?.add(move, forKey: "dock")
        for item in controls {
            item.wantsLayer = true
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.fillMode = .backwards
            fade.beginTime = time + 0.31
            fade.duration = 0.14
            item.layer?.add(fade, forKey: "appear")
        }
        if let scroll = text.enclosingScrollView {
            scroll.wantsLayer = true
            let reveal = CAGradientLayer()
            reveal.frame = scroll.bounds
            reveal.colors = [NSColor.black.cgColor, NSColor.clear.cgColor]
            let rtl = card.userInterfaceLayoutDirection == .rightToLeft
            func point(_ x: CGFloat) -> CGPoint { CGPoint(x: rtl ? 1 - x : x, y: 0.5) }
            reveal.startPoint = point(1)
            reveal.endPoint = point(1.45)
            for (key, from, to) in [("startPoint", point(-0.45), point(1)), ("endPoint", point(0), point(1.45))] {
                let sweep = CABasicAnimation(keyPath: key)
                sweep.fromValue = from
                sweep.toValue = to
                sweep.beginTime = time + 0.43
                sweep.duration = 0.64
                sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                sweep.fillMode = .backwards
                reveal.add(sweep, forKey: key)
            }
            scroll.layer?.mask = reveal
            dust(from: orb.frame, to: text, in: card, time: time)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.08) { [weak scroll] in
                scroll?.layer?.mask = nil
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak layer] in layer?.mask = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.72) { border.removeFromSuperlayer() }
    }

    static func letterPoints(in text: NSTextView) -> [CGPoint] {
        guard let layout = text.layoutManager, let font = text.font else { return [] }
        let prefix = text.string.split(whereSeparator: { $0.isWhitespace }).prefix(3)
        guard let end = prefix.last?.endIndex else { return [] }
        let characters = NSRange(text.string.startIndex..<end, in: text.string)
        let glyphs = layout.glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        var points: [CGPoint] = []
        for i in glyphs.location..<min(NSMaxRange(glyphs), glyphs.location + 32) {
            let line = layout.lineFragmentRect(forGlyphAt: i, effectiveRange: nil)
            guard line.minY == 0 else { break }
            let origin = layout.location(forGlyphAt: i)
            var matrix = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: origin.x + line.minX, ty: origin.y)
            guard let path = CTFontCreatePathForGlyph(font as CTFont, layout.cgGlyph(at: i), &matrix) else { continue }
            let box = path.boundingBoxOfPath
            for x in stride(from: box.minX, to: box.maxX, by: 2) {
                for y in stride(from: box.minY, to: box.maxY, by: 2) {
                    let point = CGPoint(x: x, y: y)
                    if path.contains(point) { points.append(point) }
                    if points.count >= 240 { return points }
                }
            }
        }
        return points
    }

    private static func dust(from orb: NSRect, to text: NSTextView, in card: NSView, time: CFTimeInterval) {
        let points = letterPoints(in: text)
        guard !points.isEmpty, let answer = text.enclosingScrollView?.frame else { return }
        let group = CALayer()
        group.frame = card.bounds
        card.layer?.addSublayer(group)
        for (i, point) in points.enumerated() {
            let star = CALayer()
            star.bounds = CGRect(x: 0, y: 0, width: 1.3, height: 1.3)
            star.cornerRadius = 0.65
            star.backgroundColor = NSColor.white.cgColor
            star.opacity = 0
            group.addSublayer(star)
            let x = CGFloat(i) / CGFloat(points.count)
            let jitter = sin(CGFloat(i) * 73)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: orb.midX + jitter * 12, y: orb.midY))
            path.addCurve(to: text.convert(point, to: card),
                          control1: CGPoint(x: orb.midX + jitter * 16, y: answer.minY - 4),
                          control2: CGPoint(x: orb.midX, y: answer.minY + jitter * 6))
            let flight = CAKeyframeAnimation(keyPath: "position")
            flight.path = path
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 0.64, 0.84, 0]
            let animation = CAAnimationGroup()
            animation.beginTime = time + 0.28 + Double(x) * 0.15
            animation.duration = 0.26
            animation.animations = [flight, fade]
            star.add(animation, forKey: "speak")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.71) { group.removeFromSuperlayer() }
    }
}
