import AppKit
import QuartzCore

@MainActor
final class SettingsTipCard: NSView {
    private static weak var shown: SettingsTipCard?
    static let width: CGFloat = 372
    private static let inset: CGFloat = 20
    private static let radius: CGFloat = 20
    private static let orb: CGFloat = 12
    static let flight: Double = 0.56

    static var current: SettingsTipCard? { shown }

    private let scrim = CALayer()
    private let stage = CALayer()
    private let plate = CAShapeLayer()
    private let inner = CALayer()
    private let cut = CAShapeLayer()
    private let sheen = CAGradientLayer()
    private let glow = CAGradientLayer()
    private let rim = CAGradientLayer()
    private let stroke = CAShapeLayer()
    private let mark = CALayer()
    private let arrow = CALayer()
    private let label = CALayer()
    private var count = CALayer()
    private var title = CALayer()
    private var text = CALayer()
    private let total: Int
    private(set) var spoken = ""
    private(set) var size = NSSize.zero
    private var monitor: Any?
    private var area: NSTrackingArea?
    private var token = 0
    private var ready = false
    private(set) var closing = false
    private var pressed = false
    private var sunk = false
    private var hovered = false

    override var isFlipped: Bool { true }

    @discardableResult
    static func show(_ tip: SettingsTip, number: Int, total: Int, in host: NSView, from start: NSPoint) -> SettingsTipCard {
        shown?.dismiss()
        let card = SettingsTipCard(tip, number: number, total: total)
        shown = card
        card.frame = host.bounds
        card.autoresizingMask = [.width, .height]
        host.addSubview(card)
        card.layer?.zPosition = 2
        card.layoutSubtreeIfNeeded()
        card.arrive(from: card.convert(start, from: host), in: host)
        return card
    }

    private init(_ tip: SettingsTip, number: Int, total: Int) {
        self.total = total
        super.init(frame: NSMakeRect(0, 0, SettingsTipCard.width, 120))
        wantsLayer = true
        let colors = SettingsTheme.palette
        let ink = colors.text.nsColor
        let dark = colors.isDark
        let white = NSColor.white
        let gray = colors.grayText.nsColor
        let scale = SettingsTheme.backingScale
        layer?.masksToBounds = false
        let still: [String: CAAction] = ["bounds": NSNull(), "position": NSNull(), "colors": NSNull(), "path": NSNull(), "opacity": NSNull(), "contents": NSNull(), "sublayerTransform": NSNull()]
        for item in [scrim, stage, plate, inner, cut, sheen, glow, rim, stroke, mark, arrow, label] {
            item.actions = still
        }
        scrim.backgroundColor = NSColor.black.withAlphaComponent(dark ? 0.26 : 0.1).cgColor
        layer?.addSublayer(scrim)
        stage.masksToBounds = false
        layer?.addSublayer(stage)
        plate.fillColor = (colors.background.nsColor.blended(withFraction: dark ? 0.08 : 0, of: ink) ?? colors.background.nsColor).cgColor
        plate.strokeColor = (dark ? white : ink).withAlphaComponent(0.08).cgColor
        plate.lineWidth = 1
        plate.shadowColor = NSColor.black.cgColor
        plate.shadowOpacity = dark ? 0.55 : 0.22
        plate.shadowRadius = 26
        plate.shadowOffset = NSMakeSize(0, 10)
        stage.addSublayer(plate)
        inner.anchorPoint = .zero
        inner.mask = cut
        stage.addSublayer(inner)
        sheen.colors = [ink.withAlphaComponent(dark ? 0.08 : 0.03).cgColor, ink.withAlphaComponent(0).cgColor]
        sheen.startPoint = CGPoint(x: 0.5, y: 0)
        sheen.endPoint = CGPoint(x: 0.5, y: 1)
        inner.addSublayer(sheen)
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.locations = [0, 0.45, 1]
        glow.bounds = CGRect(x: 0, y: 0, width: 440, height: 440)
        glow.opacity = 0
        if dark {
            glow.colors = [white.withAlphaComponent(0.15).cgColor, white.withAlphaComponent(0.05).cgColor, white.withAlphaComponent(0).cgColor]
        } else {
            glow.colors = [ink.withAlphaComponent(0.07).cgColor, ink.withAlphaComponent(0.025).cgColor, ink.withAlphaComponent(0).cgColor]
        }
        inner.addSublayer(glow)
        rim.startPoint = CGPoint(x: 0.32, y: 0)
        rim.endPoint = CGPoint(x: 0.68, y: 1)
        rim.locations = [0, 0.3, 0.7, 1]
        if dark {
            rim.colors = [white.withAlphaComponent(0.6).cgColor, white.withAlphaComponent(0.22).cgColor, white.withAlphaComponent(0.08).cgColor, white.withAlphaComponent(0.28).cgColor]
        } else {
            rim.colors = [white.cgColor, white.withAlphaComponent(0.6).cgColor, ink.withAlphaComponent(0.07).cgColor, ink.withAlphaComponent(0.19).cgColor]
        }
        stroke.fillColor = nil
        stroke.strokeColor = NSColor.black.cgColor
        stroke.lineWidth = 1
        rim.mask = stroke
        inner.addSublayer(rim)
        for item in [mark, arrow] {
            item.contentsGravity = .center
            item.contentsScale = scale
            inner.addSublayer(item)
        }
        mark.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
        mark.contents = SettingsTipCard.symbol("sparkles", 11, gray)
        arrow.bounds = CGRect(x: 0, y: 0, width: 8, height: 14)
        arrow.contents = SettingsTipCard.symbol(SettingsTheme.isRTL ? "chevron.left" : "chevron.right", 9, gray)
        SettingsTipCard.paint(label, L10n.tr("settingsTips.caption"), font: .systemFont(ofSize: 11, weight: .medium), color: gray, width: 120, lines: 1)
        inner.addSublayer(label)
        for item in [count, title, text] {
            adopt(item)
        }
        fill(tip, number: number)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp(L10n.tr("settingsTips.shows.the.next.tip"))
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func symbol(_ name: String, _ size: CGFloat, _ color: NSColor) -> CGImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold).applying(.init(paletteColors: [color]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.raster
    }

    static func measure(_ string: String, font: NSFont, color: NSColor, width: CGFloat, lines: Int = 0, spacing: CGFloat = 0) -> (text: NSAttributedString, size: NSSize) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = SettingsTheme.textAlignment
        paragraph.lineSpacing = spacing
        paragraph.lineBreakMode = .byWordWrapping
        let attributed = L10n.directionalText(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]))
        let bounds = attributed.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
        var height = ceil(bounds.height)
        if lines > 0 {
            let line = ceil(NSLayoutManager().defaultLineHeight(for: font))
            height = min(height, line * CGFloat(lines) + spacing * CGFloat(lines - 1))
        }
        return (attributed, NSSize(width: ceil(min(width, bounds.width)), height: height))
    }

    private static func paint(_ item: CALayer, _ string: String, font: NSFont, color: NSColor, width: CGFloat, lines: Int = 0, spacing: CGFloat = 0, fills: Bool = false) {
        let (attributed, measured) = measure(string, font: font, color: color, width: width, lines: lines, spacing: spacing)
        let size = NSSize(width: fills ? width : measured.width, height: measured.height)
        let scale = SettingsTheme.backingScale
        item.anchorPoint = .zero
        item.bounds = CGRect(origin: .zero, size: size)
        item.contentsScale = scale
        item.contentsGravity = .resize
        let pixels = (Int(ceil(size.width * scale)), Int(ceil(size.height * scale)))
        guard pixels.0 > 0, pixels.1 > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels.0, height: pixels.1, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            item.contents = nil
            return
        }
        context.translateBy(x: 0, y: CGFloat(pixels.1))
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        attributed.draw(with: NSRect(origin: .zero, size: size), options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
        item.contents = context.makeImage()
    }

    private func adopt(_ item: CALayer) {
        item.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "opacity": NSNull()]
        inner.addSublayer(item)
    }

    private func fill(_ tip: SettingsTip, number: Int) {
        let colors = SettingsTheme.palette
        let ink = colors.text.nsColor
        spoken = tip.title + ". " + tip.text
        SettingsTipCard.paint(count, L10n.tr("tips.position", L10n.argument(number), L10n.argument(total)), font: .systemFont(ofSize: 11), color: colors.grayText.nsColor, width: 120, lines: 1)
        let width = SettingsTipCard.width - SettingsTipCard.inset * 2
        SettingsTipCard.paint(title, tip.title, font: .systemFont(ofSize: 17, weight: .medium), color: ink, width: width, lines: 2, fills: true)
        SettingsTipCard.paint(text, tip.text, font: .systemFont(ofSize: 13.5), color: ink.withAlphaComponent(0.74), width: width, spacing: 3, fills: true)
        size = NSMakeSize(SettingsTipCard.width, 18 + 16 + 12 + title.bounds.height + 7 + text.bounds.height + 22)
        setAccessibilityLabel(spoken)
    }

    var rect: NSRect {
        return NSMakeRect(floor((bounds.width - size.width) / 2), floor((bounds.height - size.height) / 2), size.width, size.height)
    }

    private static func round(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
        let corner = max(0, min(radius, min(rect.width, rect.height) / 2))
        let bend = corner * 0.5523
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + corner, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - corner, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY + corner), control1: CGPoint(x: rect.maxX - corner + bend, y: rect.minY), control2: CGPoint(x: rect.maxX, y: rect.minY + corner - bend))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - corner))
        path.addCurve(to: CGPoint(x: rect.maxX - corner, y: rect.maxY), control1: CGPoint(x: rect.maxX, y: rect.maxY - corner + bend), control2: CGPoint(x: rect.maxX - corner + bend, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + corner, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.minX, y: rect.maxY - corner), control1: CGPoint(x: rect.minX + corner - bend, y: rect.maxY), control2: CGPoint(x: rect.minX, y: rect.maxY - corner + bend))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + corner))
        path.addCurve(to: CGPoint(x: rect.minX + corner, y: rect.minY), control1: CGPoint(x: rect.minX, y: rect.minY + corner - bend), control2: CGPoint(x: rect.minX + corner - bend, y: rect.minY))
        path.closeSubpath()
        return path
    }

    private static func outline(_ rect: CGRect, _ radius: CGFloat) -> [(point: CGPoint, tangent: CGPoint, normal: CGPoint)] {
        let corner = max(0, min(radius, min(rect.width, rect.height) / 2))
        var result: [(point: CGPoint, tangent: CGPoint, normal: CGPoint)] = []
        func line(_ from: CGPoint, _ to: CGPoint, _ normal: CGPoint) {
            let length = hypot(to.x - from.x, to.y - from.y)
            guard length > 0 else { return }
            let steps = max(1, Int(length / 3))
            let tangent = CGPoint(x: (to.x - from.x) / length, y: (to.y - from.y) / length)
            for index in 0 ..< steps {
                let part = CGFloat(index) / CGFloat(steps)
                result.append((CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part), tangent, normal))
            }
        }
        func arc(_ center: CGPoint, _ from: CGFloat) {
            let steps = max(1, Int(corner * .pi / 6))
            for index in 0 ..< steps {
                let angle = from + .pi / 2 * CGFloat(index) / CGFloat(steps)
                let normal = CGPoint(x: cos(angle), y: sin(angle))
                result.append((CGPoint(x: center.x + normal.x * corner, y: center.y + normal.y * corner), CGPoint(x: -normal.y, y: normal.x), normal))
            }
        }
        line(CGPoint(x: rect.minX + corner, y: rect.minY), CGPoint(x: rect.maxX - corner, y: rect.minY), CGPoint(x: 0, y: -1))
        arc(CGPoint(x: rect.maxX - corner, y: rect.minY + corner), -.pi / 2)
        line(CGPoint(x: rect.maxX, y: rect.minY + corner), CGPoint(x: rect.maxX, y: rect.maxY - corner), CGPoint(x: 1, y: 0))
        arc(CGPoint(x: rect.maxX - corner, y: rect.maxY - corner), 0)
        line(CGPoint(x: rect.maxX - corner, y: rect.maxY), CGPoint(x: rect.minX + corner, y: rect.maxY), CGPoint(x: 0, y: 1))
        arc(CGPoint(x: rect.minX + corner, y: rect.maxY - corner), .pi / 2)
        line(CGPoint(x: rect.minX, y: rect.maxY - corner), CGPoint(x: rect.minX, y: rect.minY + corner), CGPoint(x: -1, y: 0))
        arc(CGPoint(x: rect.minX + corner, y: rect.minY + corner), .pi)
        return result
    }

    private static func spring(_ value: CGFloat, _ decay: CGFloat, _ rate: CGFloat) -> CGFloat {
        guard value > 0 else { return 0 }
        guard value < 1 else { return 1 }
        return 1 - exp(-decay * value) * (cos(rate * value) + decay / rate * sin(rate * value))
    }

    private static func morph(_ shape: CAShapeLayer, _ values: [CGPath], _ duration: Double) {
        let animation = CAKeyframeAnimation(keyPath: "path")
        animation.values = values
        animation.duration = duration
        animation.calculationMode = .linear
        shape.add(animation, forKey: "morph")
    }

    private static func reveal(_ item: CALayer, delay: Double, from offset: CGPoint) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.24
        fade.beginTime = item.settingsBegin(delay)
        fade.fillMode = .backwards
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        item.add(fade, forKey: "reveal")
        let rise = CABasicAnimation(keyPath: "position")
        rise.fromValue = offset
        rise.toValue = CGPoint.zero
        rise.isAdditive = true
        rise.duration = 0.38
        rise.beginTime = item.settingsBegin(delay)
        rise.fillMode = .backwards
        rise.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1)
        item.add(rise, forKey: "rise")
    }

    override func layout() {
        super.layout()
        let inset = SettingsTipCard.inset
        let rect = self.rect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrim.frame = bounds
        stage.frame = bounds
        plate.frame = bounds
        plate.path = SettingsTipCard.round(rect, SettingsTipCard.radius)
        inner.bounds = CGRect(origin: .zero, size: rect.size)
        inner.position = rect.origin
        cut.frame = inner.bounds
        cut.path = SettingsTipCard.round(inner.bounds, SettingsTipCard.radius)
        sheen.frame = CGRect(x: 0, y: 0, width: rect.width, height: min(rect.height, 90))
        rim.frame = inner.bounds
        stroke.frame = inner.bounds
        stroke.path = SettingsTipCard.round(inner.bounds.insetBy(dx: 0.5, dy: 0.5), SettingsTipCard.radius - 0.5)
        mark.frame = CGRect(x: inset - 1, y: 18, width: 14, height: 14)
        label.position = CGPoint(x: inset + 18, y: 18 + floor((16 - label.bounds.height) / 2))
        arrow.frame = CGRect(x: rect.width - inset - 8 + 2, y: 19, width: 8, height: 14)
        count.position = CGPoint(x: arrow.frame.minX - 5 - count.bounds.width, y: 18 + floor((16 - count.bounds.height) / 2))
        title.position = CGPoint(x: inset, y: 18 + 16 + 12)
        text.position = CGPoint(x: inset, y: title.position.y + title.bounds.height + 7)
        CATransaction.commit()
    }

    private func arm() {
        token += 1
        expire(token, after: min(22, 7 + Double(spoken.count) / 13))
    }

    private func expire(_ turn: Int, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.token == turn, !self.closing else { return }
                if self.hovered || self.pressed {
                    self.expire(turn, after: 3)
                } else {
                    self.dismiss()
                }
            }
        }
    }

    private func announce() {
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [.announcement: spoken, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    private func arrive(from start: NSPoint, in host: NSView) {
        watch()
        arm()
        announce()
        guard SettingsMotion.enabled, host.window?.occlusionState.contains(.visible) == true else {
            ready = true
            if let layer {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = 0.2
                layer.add(fade, forKey: "show")
            }
            return
        }
        let base = stage
        let rect = self.rect
        let end = CGPoint(x: rect.midX, y: rect.midY)
        let way = CGPoint(x: start.x - end.x, y: start.y - end.y)
        let length = max(1, hypot(way.x, way.y))
        let bend = min(110, length * 0.3)
        let control = CGPoint(x: end.x + way.x / 2 + way.y / length * bend, y: end.y + way.y / 2 - way.x / length * bend)
        let flight = SettingsTipCard.flight
        let steps = 40
        let orb = SettingsTipCard.orb
        var plates: [CGPath] = []
        var cuts: [CGPath] = []
        var strokes: [CGPath] = []
        var points: [CGPoint] = []
        for index in 0 ... steps {
            let time = CGFloat(index) / CGFloat(steps)
            let part = SettingsTipCard.spring(time, 7.5, 5)
            let back = 1 - part
            let point = CGPoint(x: back * back * start.x + 2 * back * part * control.x + part * part * end.x, y: back * back * start.y + 2 * back * part * control.y + part * part * end.y)
            let wide = SettingsTipCard.spring((time - 0.04) / 0.96, 8, 6.5)
            let tall = SettingsTipCard.spring((time - 0.16) / 0.84, 8, 6.5)
            let width = orb + (rect.width - orb) * wide
            let height = orb + (rect.height - orb) * tall
            let corner = orb / 2 + (SettingsTipCard.radius - orb / 2) * min(1, tall)
            let frame = index == steps ? rect : CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
            let local = frame.offsetBy(dx: -rect.minX, dy: -rect.minY)
            plates.append(SettingsTipCard.round(frame, corner))
            cuts.append(SettingsTipCard.round(local, corner))
            strokes.append(SettingsTipCard.round(local.insetBy(dx: 0.5, dy: 0.5), corner - 0.5))
            points.append(point)
        }
        SettingsTipCard.morph(plate, plates, flight)
        SettingsTipCard.morph(cut, cuts, flight)
        SettingsTipCard.morph(stroke, strokes, flight)
        let show = CABasicAnimation(keyPath: "opacity")
        show.fromValue = 0
        show.toValue = 1
        show.duration = 0.06
        plate.add(show, forKey: "show")
        let dim = CABasicAnimation(keyPath: "opacity")
        dim.fromValue = 0
        dim.toValue = 1
        dim.duration = 0.45
        dim.beginTime = scrim.settingsBegin(flight * 0.5)
        dim.fillMode = .backwards
        scrim.add(dim, forKey: "dim")
        for (index, item) in [mark, label, count, arrow, title, text].enumerated() {
            SettingsTipCard.reveal(item, delay: flight * 0.3 + 0.045 * Double(max(0, index - 3)), from: CGPoint(x: 0, y: 10))
        }
        let ink = SettingsTheme.palette.text.nsColor
        var lengths: [CGFloat] = [0]
        for index in 1 ..< points.count {
            lengths.append(lengths[index - 1] + hypot(points[index].x - points[index - 1].x, points[index].y - points[index - 1].y))
        }
        let line = CGMutablePath()
        line.move(to: points[0])
        for point in points.dropFirst() {
            line.addLine(to: point)
        }
        let whole = max(1, lengths.last ?? 1)
        let marks = lengths.map { NSNumber(value: Double($0 / whole)) }
        let tail = CAShapeLayer()
        tail.frame = bounds
        tail.path = line
        tail.fillColor = nil
        tail.strokeColor = ink.withAlphaComponent(0.7).cgColor
        tail.lineWidth = 1.5
        tail.lineCap = .round
        tail.lineJoin = .round
        tail.strokeStart = 1
        base.insertSublayer(tail, below: plate)
        let head = CAKeyframeAnimation(keyPath: "strokeEnd")
        head.values = marks
        head.duration = flight
        tail.add(head, forKey: "head")
        let rear = CAKeyframeAnimation(keyPath: "strokeStart")
        rear.values = marks
        rear.duration = flight
        rear.beginTime = tail.settingsBegin(0.08)
        rear.fillMode = .backwards
        tail.add(rear, forKey: "rear")
        let pulse = CAShapeLayer()
        pulse.frame = rect
        pulse.path = SettingsTipCard.round(CGRect(origin: .zero, size: rect.size), SettingsTipCard.radius)
        pulse.fillColor = nil
        pulse.strokeColor = ink.withAlphaComponent(0.55).cgColor
        pulse.lineWidth = 1
        pulse.opacity = 0
        base.insertSublayer(pulse, below: plate)
        let swell = CABasicAnimation(keyPath: "transform")
        swell.fromValue = CATransform3DIdentity
        swell.toValue = pulse.settingsScale(1.07)
        swell.duration = 0.5
        swell.beginTime = pulse.settingsBegin(flight * 0.5)
        swell.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pulse.add(swell, forKey: "swell")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0
        fade.duration = 0.5
        fade.beginTime = pulse.settingsBegin(flight * 0.5)
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pulse.add(fade, forKey: "fade")
        flow(from: start, to: rect, in: base)
        DispatchQueue.main.asyncAfter(deadline: .now() + flight * 0.5) {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + flight * 0.8) { [weak self] in
            MainActor.assumeIsolated {
                self?.ready = true
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + flight + 0.8) {
            tail.removeFromSuperlayer()
            pulse.removeFromSuperlayer()
        }
    }

    private func flow(from start: CGPoint, to rect: CGRect, in base: CALayer) {
        let edge = rect.insetBy(dx: 0.5, dy: 0.5)
        let outline = SettingsTipCard.outline(edge, SettingsTipCard.radius - 0.5)
        let facing = outline.indices.filter { (start.x - outline[$0].point.x) * outline[$0].normal.x + (start.y - outline[$0].point.y) * outline[$0].normal.y > 0 }
        guard outline.count > 16, !facing.isEmpty else { return }
        let dark = SettingsTheme.palette.isDark
        let ink = SettingsTheme.palette.text.nsColor
        let steps = 28
        var layers: [CALayer] = []
        for _ in 0 ..< 54 {
            let entry = facing[Int.random(in: 0 ..< facing.count)]
            let spot = outline[entry]
            let toward = CGPoint(x: spot.point.x - start.x, y: spot.point.y - start.y)
            let distance = max(1, hypot(toward.x, toward.y))
            let along = spot.tangent.x * toward.x + spot.tangent.y * toward.y
            let way = abs(along) < distance * 0.2 ? (Bool.random() ? 1 : -1) : (along > 0 ? 1 : -1)
            let side = CGFloat(way)
            let run = Int(CGFloat(outline.count) * CGFloat.random(in: 0.2 ... 0.5))
            let lead = min(distance * 0.5, CGFloat.random(in: 50 ... 130))
            let lift = lead * CGFloat.random(in: 0.25 ... 0.7)
            let turn = CGFloat.random(in: -0.8 ... 0.8)
            let reach = distance * CGFloat.random(in: 0.25 ... 0.55)
            let first = CGPoint(x: start.x + (toward.x * cos(turn) - toward.y * sin(turn)) / distance * reach, y: start.y + (toward.x * sin(turn) + toward.y * cos(turn)) / distance * reach)
            let second = CGPoint(x: spot.point.x - spot.tangent.x * side * lead + spot.normal.x * lift, y: spot.point.y - spot.tangent.y * side * lead + spot.normal.y * lift)
            let path = CGMutablePath()
            path.move(to: start)
            path.addCurve(to: spot.point, control1: first, control2: second)
            var length: CGFloat = 0
            var last = start
            for index in 1 ... 20 {
                let part = CGFloat(index) / 20
                let back = 1 - part
                let point = CGPoint(x: back * back * back * start.x + 3 * back * back * part * first.x + 3 * back * part * part * second.x + part * part * part * spot.point.x, y: back * back * back * start.y + 3 * back * back * part * first.y + 3 * back * part * part * second.y + part * part * part * spot.point.y)
                length += hypot(point.x - last.x, point.y - last.y)
                last = point
            }
            for index in 1 ... max(1, run) {
                let point = outline[((entry + way * index) % outline.count + outline.count) % outline.count].point
                path.addLine(to: point)
                length += hypot(point.x - last.x, point.y - last.y)
                last = point
            }
            let comet = CGFloat.random(in: 44 ... 96) / max(1, length)
            var heads: [NSNumber] = []
            var tails: [NSNumber] = []
            for index in 0 ... steps {
                let time = CGFloat(index) / CGFloat(steps)
                let front = (1 - cos(.pi * pow(time, 0.8))) / 2 * (1 + comet)
                heads.append(NSNumber(value: Double(min(1, front))))
                tails.append(NSNumber(value: Double(max(0, front - comet))))
            }
            let strand = CAShapeLayer()
            strand.frame = base.bounds
            strand.path = path
            strand.fillColor = nil
            strand.strokeColor = ink.withAlphaComponent(CGFloat.random(in: 0.5 ... 1)).cgColor
            strand.lineWidth = CGFloat.random(in: 0.7 ... 1.5)
            strand.lineCap = .round
            strand.lineJoin = .round
            strand.strokeStart = 1
            strand.opacity = 0
            base.addSublayer(strand)
            let begin = strand.settingsBegin(Double.random(in: 0 ... 0.32))
            let duration = Double.random(in: 0.6 ... 0.86)
            let head = CAKeyframeAnimation(keyPath: "strokeEnd")
            head.values = heads
            head.duration = duration
            head.beginTime = begin
            strand.add(head, forKey: "head")
            let rear = CAKeyframeAnimation(keyPath: "strokeStart")
            rear.values = tails
            rear.duration = duration
            rear.beginTime = begin
            strand.add(rear, forKey: "rear")
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.08, 0.72, 1]
            fade.duration = duration
            fade.beginTime = begin
            strand.add(fade, forKey: "fade")
            layers.append(strand)
        }
        let flare = CAShapeLayer()
        flare.frame = base.bounds
        flare.path = SettingsTipCard.round(edge, SettingsTipCard.radius - 0.5)
        flare.fillColor = nil
        flare.strokeColor = (dark ? NSColor.white : ink).withAlphaComponent(dark ? 0.9 : 0.45).cgColor
        flare.lineWidth = 1
        flare.shadowColor = NSColor.white.cgColor
        flare.shadowOpacity = dark ? 0.9 : 0
        flare.shadowRadius = 4
        flare.shadowOffset = .zero
        flare.opacity = 0
        base.addSublayer(flare)
        let shine = CAKeyframeAnimation(keyPath: "opacity")
        shine.values = [0, 0.8, 0]
        shine.keyTimes = [0, 0.4, 1]
        shine.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        shine.duration = 0.9
        shine.beginTime = flare.settingsBegin(0.3)
        flare.add(shine, forKey: "shine")
        layers.append(flare)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            for layer in layers {
                layer.removeFromSuperlayer()
            }
        }
    }

    func advance() {
        guard ready, !closing else { return }
        let next = SettingsTips.next()
        let before = (plate.presentation() ?? plate).path?.boundingBoxOfPath ?? rect
        let leaving = [count, title, text]
        count = CALayer()
        title = CALayer()
        text = CALayer()
        for item in [count, title, text] {
            adopt(item)
        }
        fill(next.tip, number: next.number)
        needsLayout = true
        layoutSubtreeIfNeeded()
        let after = rect
        arm()
        announce()
        guard SettingsMotion.enabled else {
            for item in leaving {
                item.removeFromSuperlayer()
            }
            return
        }
        for item in leaving {
            let seen = (item.presentation() ?? item).opacity
            item.removeAnimation(forKey: "reveal")
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = seen
            fade.toValue = 0
            fade.duration = 0.1
            item.opacity = 0
            item.add(fade, forKey: "leave")
            let slide = CABasicAnimation(keyPath: "position")
            slide.fromValue = CGPoint.zero
            slide.toValue = CGPoint(x: -10, y: 0)
            slide.isAdditive = true
            slide.duration = 0.1
            slide.timingFunction = CAMediaTimingFunction(name: .easeIn)
            item.add(slide, forKey: "slide")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) {
            for item in leaving {
                item.removeFromSuperlayer()
            }
        }
        for (index, item) in [count, title, text].enumerated() {
            SettingsTipCard.reveal(item, delay: 0.1 + 0.04 * Double(index), from: CGPoint(x: 12, y: 0))
        }
        let nudge = CAKeyframeAnimation(keyPath: "position")
        nudge.values = [CGPoint.zero, CGPoint(x: 5, y: 0), CGPoint.zero]
        nudge.keyTimes = [0, 0.35, 1]
        nudge.isAdditive = true
        nudge.duration = 0.34
        nudge.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        arrow.add(nudge, forKey: "nudge")
        reshape(from: before, to: after)
    }

    private func reshape(from before: NSRect, to after: NSRect) {
        guard abs(before.height - after.height) > 0.5 || abs(before.minY - after.minY) > 0.5 else { return }
        let steps = 30
        let radius = SettingsTipCard.radius
        var plates: [CGPath] = []
        var cuts: [CGPath] = []
        var strokes: [CGPath] = []
        var shifts: [CGPoint] = []
        for index in 0 ... steps {
            let part = SettingsTipCard.spring(CGFloat(index) / CGFloat(steps), 7, 9)
            let frame = CGRect(x: after.minX, y: before.minY + (after.minY - before.minY) * part, width: after.width, height: before.height + (after.height - before.height) * part)
            let local = CGRect(origin: .zero, size: frame.size)
            plates.append(SettingsTipCard.round(frame, radius))
            cuts.append(SettingsTipCard.round(local, radius))
            strokes.append(SettingsTipCard.round(local.insetBy(dx: 0.5, dy: 0.5), radius - 0.5))
            shifts.append(CGPoint(x: 0, y: frame.minY - after.minY))
        }
        SettingsTipCard.morph(plate, plates, 0.46)
        SettingsTipCard.morph(cut, cuts, 0.46)
        SettingsTipCard.morph(stroke, strokes, 0.46)
        let shift = CAKeyframeAnimation(keyPath: "position")
        shift.values = shifts
        shift.isAdditive = true
        shift.duration = 0.46
        shift.calculationMode = .linear
        inner.add(shift, forKey: "shift")
    }

    private func watch() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let source = event.window
            let escape = event.keyCode == 53
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, source === self.window else { return false }
                self.dismiss()
                return true
            }
            return handled && escape ? nil : event
        }
    }

    func dismiss() {
        guard !closing else { return }
        closing = true
        pressed = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        guard SettingsMotion.enabled, window != nil, let layer else {
            removeFromSuperview()
            return
        }
        let base = stage
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                self?.removeFromSuperview()
            }
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? 1
        fade.toValue = 0
        fade.duration = 0.2
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        layer.opacity = 0
        layer.add(fade, forKey: "leave")
        let shrink = CABasicAnimation(keyPath: "sublayerTransform")
        shrink.fromValue = base.presentation()?.sublayerTransform ?? CATransform3DIdentity
        shrink.toValue = base.settingsScale(0.96)
        shrink.duration = 0.2
        shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
        base.sublayerTransform = base.settingsScale(0.96)
        base.add(shrink, forKey: "sink")
        CATransaction.commit()
    }

    private func sink(_ down: Bool) {
        guard sunk != down else { return }
        sunk = down
        guard SettingsMotion.enabled else { return }
        let base = stage
        let target = down ? base.settingsScale(0.972) : CATransform3DIdentity
        let spring = CASpringAnimation(keyPath: "sublayerTransform")
        spring.fromValue = (base.presentation() ?? base).sublayerTransform
        spring.toValue = target
        spring.mass = 1
        spring.stiffness = down ? 620 : 400
        spring.damping = down ? 34 : 21
        spring.duration = spring.settlingDuration
        base.sublayerTransform = target
        base.add(spring, forKey: "sink")
    }

    private func light() {
        let value: Float = pressed ? 1 : (hovered ? 0.7 : 0)
        guard glow.opacity != value else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = (glow.presentation() ?? glow).opacity
        fade.toValue = value
        fade.duration = 0.18
        glow.opacity = value
        glow.add(fade, forKey: "light")
    }

    private func aim(_ point: NSPoint) {
        let rect = self.rect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.position = CGPoint(x: min(max(point.x - rect.minX, 0), rect.width), y: min(max(point.y - rect.minY, 0), rect.height))
        CATransaction.commit()
    }

    private func follow(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        aim(point)
        hovered = rect.contains(point)
        light()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area {
            removeTrackingArea(area)
        }
        let next = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(next)
        area = next
    }

    override func mouseMoved(with event: NSEvent) {
        follow(event)
    }

    override func mouseEntered(with event: NSEvent) {
        follow(event)
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        light()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !closing, frame.contains(point) else { return nil }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard rect.contains(point) else {
            dismiss()
            return
        }
        guard ready, !closing else { return }
        pressed = true
        aim(point)
        light()
        sink(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard pressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        aim(point)
        sink(rect.contains(point))
    }

    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        hovered = rect.contains(convert(event.locationInWindow, from: nil))
        light()
        sink(false)
        if hovered {
            advance()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        dismiss()
    }

    override func scrollWheel(with event: NSEvent) {
    }

    override func accessibilityPerformPress() -> Bool {
        advance()
        return true
    }

    override func accessibilityFrame() -> NSRect {
        guard let window else {
            return super.accessibilityFrame()
        }
        return window.convertToScreen(convert(rect, to: nil))
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}
