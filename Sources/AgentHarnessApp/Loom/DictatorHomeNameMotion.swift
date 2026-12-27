import AppKit
import CoreText
import LoomUI

@MainActor
final class DictatorHomeNameMotion: NSObject {
    private struct Glyph {
        let image: CGImage
        let width: CGFloat
        let ink: CGRect
    }

    private struct Fling {
        let shift: CGFloat
        let size: CGFloat
        let narrow: CGFloat
        let tall: CGFloat
        let shade: CGFloat
        let center: CGFloat
    }

    private static let letter = "k"
    private static let slack: CGFloat = 6
    private static let full: CGFloat = 184
    private static let pop: CGFloat = 0.4
    private static let ready: CGFloat = 0.9
    private static let push: CGFloat = 2.5
    private static let tremble: CGFloat = 0.9

    private weak var loom: LoomView?
    private weak var title: CALayer?
    private let stage = CALayer()
    private let glyph = CALayer()
    private let ghost = CALayer()
    private var pieces: [CALayer] = []
    private var cut: SettingsNameCut?
    private var letters: SettingsNameLetters?
    private var motion = SettingsNameMotion()
    private var cipher = SettingsNameCipher()
    private var squeeze: SettingsNameSqueeze?
    private var fling: Fling?
    private var face: [NSAttributedString.Key: Any] = [:]
    private var glyphs: [String: Glyph] = [:]
    private var currentGlyph: Glyph?
    private var glyphFrame = CGRect.zero
    private var fit: CGFloat = 1
    private var ghostFit: CGFloat = 1
    private var baseline: CGFloat = 0
    private var scale: CGFloat = 1
    private var reach: (() -> NSPoint?)?
    private var anchor: NSPoint?
    private var last: NSPoint?
    private var seen: NSPoint?
    private var armed = false
    private var barred = false
    private var pending = false
    private var link: CADisplayLink?
    private var stamp: CFTimeInterval = 0

    var held: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    var visible: (NSWindow) -> Bool = { $0.isVisible }
    var luck: () -> Double = { Double.random(in: 0 ..< 1) }
    var active: Bool { cut != nil }

    override init() {
        super.init()
        stage.name = "home-hero-title-animation"
        stage.anchorPoint = .zero
        glyph.name = "home-hero-title-glyph"
        stage.addSublayer(ghost)
        stage.addSublayer(glyph)
    }

    func begin(in loom: LoomView, reach: @escaping () -> NSPoint?) {
        guard SettingsMotion.enabled, let window = loom.window, visible(window) else { return }
        if self.loom !== loom { stop() }
        self.loom = loom
        if cipher.solved, !motion.struck {
            cipher = SettingsNameCipher()
            placeGlyph(swapped: true)
        }
        self.reach = reach
        armed = true
        barred = false
        anchor = reach()
        seen = anchor
        last = anchor
        run()
    }

    func end() {
        reach = nil
        anchor = nil
        motion.drop()
    }

    func bang() {
        guard SettingsMotion.enabled, let window = loom?.window, visible(window), squeeze == nil, !pending,
              active || build() else { return }
        armed = false
        if !motion.struck, luck() >= 0.2 {
            crush()
            return
        }
        if cipher.solve() {
            placeGlyph(swapped: true)
        }
        motion.bang()
        apply()
        run()
        let center = CGPoint(x: glyphFrame.midX, y: glyphFrame.midY)
        ripple(at: center)
        sparks(at: center, count: 10, reach: 24, opacity: 0.8)
    }

    func stop() {
        end()
        motion.snap()
        clear()
        halt()
        loom = nil
    }

    func advance(_ passed: CFTimeInterval) {
        guard let loom, loom.window != nil, SettingsMotion.enabled else {
            stop()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if active {
            guard let title, let parent = title.superlayer,
                  parent === stage.superlayer, title.frame.size == stage.bounds.size else {
                stop()
                return
            }
            if stage.position != title.frame.origin { stage.position = title.frame.origin }
            if !title.isHidden { title.isHidden = true }
        }
        cipher.step(passed)
        watch()
        if squeeze == nil, motion.wanted, !active, barred || !build() {
            barred = true
            motion.snap()
        }
        if var squeeze {
            let burst = squeeze.step(passed)
            self.squeeze = squeeze.settled ? nil : squeeze
            if burst, let cut, let fling {
                let point = CGPoint(
                    x: glyphFrame.midX + fling.shift + (squeeze.glyph.x - squeeze.start) * cut.gap,
                    y: baseline - fling.center * fling.size * fit * fling.tall
                )
                sparks(at: point, count: 7, reach: 14, opacity: 0.6)
            }
        }
        motion.step(passed)
        if pending, motion.open >= Self.ready {
            crush()
        }
        apply()
        if motion.resting, squeeze == nil {
            clear()
            if reach == nil {
                halt()
            }
        }
    }

    private func watch() {
        guard let reach else { return }
        let spot = reach()
        guard held() else {
            anchor = nil
            last = nil
            armed = true
            seen = spot
            motion.drop()
            return
        }
        guard armed, squeeze == nil, let spot else { return }
        guard let anchor else {
            if spot != seen {
                self.anchor = spot
                last = spot
            }
            return
        }
        let moved = last.map { hypot(spot.x - $0.x, spot.y - $0.y) } ?? 0
        last = spot
        let distance = hypot(spot.x - anchor.x, spot.y - anchor.y)
        guard distance > Self.slack || motion.wanted else { return }
        motion.pull(distance / Self.full)
        if cipher.drag(moved), active {
            placeGlyph(swapped: true)
        }
    }

    private func build() -> Bool {
        guard let loom, let titleElement = loom.element(id: "home-hero-title"),
              let title = loom.attachmentLayer(for: titleElement), let parent = title.superlayer,
              let actions = loom.element(id: "home-hero-actions") else { return false }
        let width = title.bounds.width
        let height = title.bounds.height
        let font = loom.theme.font(titleElement.style.font)
        let color = loom.theme.color(titleElement.effectiveForeground, default: "text")
        let text = NSAttributedString(string: titleElement.style.text, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ])
        let scale = loom.window?.backingScaleFactor ?? 2
        let space = loom.absoluteFrame(actions).minX - loom.absoluteFrame(titleElement).maxX
        guard height > 0, width > 0, scale > 0,
              let cut = SettingsNameCut.measure(text, adding: Self.letter, scale: scale),
              let letters = SettingsNameLetters.measure(text, cut: cut, scale: scale),
              let last = letters.cuts.last, last < width,
              space >= cut.gap + Self.push * 2 + SettingsTheme.spacing else { return false }

        let line = CTLineCreateWithAttributedString(text)
        let lineHeight = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        let spacing = floor(lineHeight * 0.12)
        let baseline = lineHeight - spacing * 2 + max(0, ((height - lineHeight - spacing) / 2).rounded())
        let edges = [0] + letters.cuts + [width]
        let pieces = zip(edges, edges.dropFirst()).compactMap { left, right -> CALayer? in
            let frame = CGRect(x: left, y: 0, width: right - left, height: height)
            guard let image = Self.raster(line, width: frame.width, height: height, baseline: baseline, from: left, scale: scale) else { return nil }
            let layer = CALayer()
            layer.contents = image
            layer.contentsScale = scale
            layer.frame = frame
            return layer
        }
        guard pieces.count == letters.widths.count else { return false }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.frame = title.frame
        for piece in pieces {
            stage.insertSublayer(piece, below: ghost)
        }
        parent.insertSublayer(stage, above: title)
        title.isHidden = true
        self.title = title
        self.pieces = pieces
        self.cut = cut
        self.letters = letters
        self.scale = scale
        self.baseline = baseline
        face = text.attributes(at: cut.index - 1, effectiveRange: nil)
        placeGlyph(swapped: false)
        CATransaction.commit()
        return true
    }

    private static func raster(_ line: CTLine, width: CGFloat, height: CGFloat, baseline: CGFloat, from left: CGFloat, scale: CGFloat) -> CGImage? {
        let pixels = CGSize(width: ceil(width * scale), height: ceil(height * scale))
        guard pixels.width > 0, pixels.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        canvas.scaleBy(x: scale, y: scale)
        canvas.textPosition = CGPoint(x: -left, y: height - baseline)
        CTLineDraw(line, canvas)
        return canvas.makeImage()
    }

    private func placeGlyph(swapped: Bool) {
        guard let cut else { return }
        let symbol = cipher.shown(Self.letter)
        let mark: Glyph
        if let shown = glyphs[symbol] {
            mark = shown
        } else {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: symbol, attributes: face))
            let width = ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) * scale) / scale
            guard let image = Self.raster(line, width: width, height: stage.bounds.height, baseline: baseline, from: 0, scale: scale) else { return }
            mark = Glyph(image: image, width: width, ink: CTLineGetBoundsWithOptions(line, .useGlyphPathBounds))
            glyphs[symbol] = mark
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if swapped, let currentGlyph {
            place(ghost, mark: currentGlyph, frame: glyphFrame)
            ghostFit = fit
        }
        let left = cipher.solved ? cut.slot : ((cut.slot + (cut.gap - mark.width) / 2) * scale).rounded() / scale
        glyphFrame = CGRect(x: left, y: 0, width: mark.width, height: stage.bounds.height)
        place(glyph, mark: mark, frame: glyphFrame)
        fit = cipher.solved ? 1 : min(1, cut.gap / max(1, mark.width))
        currentGlyph = mark
        CATransaction.commit()
    }

    private func place(_ layer: CALayer, mark: Glyph, frame: CGRect) {
        layer.bounds = CGRect(origin: .zero, size: frame.size)
        layer.position = CGPoint(x: frame.midX, y: frame.midY)
        layer.contentsScale = scale
        layer.contents = mark.image
    }

    private func clear() {
        guard active else { return }
        cut = nil
        letters = nil
        squeeze = nil
        fling = nil
        pending = false
        cipher = SettingsNameCipher()
        glyphs.removeAll()
        currentGlyph = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        title?.isHidden = false
        title = nil
        stage.removeFromSuperlayer()
        for layer in stage.sublayers ?? [] where layer !== ghost && layer !== glyph {
            layer.removeFromSuperlayer()
        }
        pieces.removeAll()
        for layer in [glyph, ghost] {
            layer.contents = nil
            layer.transform = CATransform3DIdentity
            layer.opacity = 0
        }
        CATransaction.commit()
    }

    private func rigid(_ cut: SettingsNameCut) -> (head: CGFloat, tail: CGFloat, shift: CGFloat) {
        let push = Self.push * motion.punch
        let head = motion.strain - push + Self.tremble * motion.shiver(0)
        let tail = motion.open * cut.gap + push - motion.strain + Self.tremble * motion.shiver(1)
        let shift = (motion.open - 1) * cut.gap / 2 + Self.tremble * 0.5 * motion.shiver(2)
        return (head, tail, shift)
    }

    private func crush() {
        guard let cut, let letters, let currentGlyph else { return }
        guard motion.open >= Self.ready else {
            pending = true
            motion.brace()
            apply()
            run()
            return
        }
        pending = false
        let gap = cut.gap
        let rigid = rigid(cut)
        let eased = 1 - (1 - cipher.flip) * (1 - cipher.flip)
        let pop = cipher.solved ? 1 : 1 + Self.pop * (1 - eased)
        let narrow = 1 - 0.08 * motion.strain
        let tall = 1 + 0.04 * motion.strain
        let size = motion.size * fit * pop
        let ink = currentGlyph.ink
        let inkWidth = ink.isNull ? gap / 2 : ink.width
        let edge = letters.edges[letters.split - 1]
        let dice = (0 ..< 4).map { _ in CGFloat(min(1, max(0, luck()))) }
        squeeze = SettingsNameSqueeze(
            offsets: letters.widths.indices.map { ($0 < letters.split ? rigid.head : rigid.tail) / gap },
            masses: letters.widths.map { $0 / gap },
            spaces: letters.spaces.map { $0 / gap },
            split: letters.split, width: inkWidth * size * narrow / gap,
            glyph: (glyphFrame.midX + rigid.shift - edge) / gap,
            pinch: 0.56 + 0.1 * dice[0], kick: (dice[1] * 2 - 1) * 0.8,
            spin: (dice[2] < 0.5 ? -1 : 1) * (6 + 5 * dice[3])
        )
        fling = Fling(shift: rigid.shift, size: motion.size, narrow: narrow, tall: tall,
                      shade: motion.shade, center: ink.isNull ? 0 : ink.midY)
        motion.snap()
        apply()
        run()
    }

    private func apply() {
        guard let cut, let letters else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let eased = 1 - (1 - cipher.flip) * (1 - cipher.flip)
        let pop = cipher.solved ? 1 : 1 + Self.pop * (1 - eased)
        let fade = cipher.solved ? 1 : 0.3 + 0.7 * eased
        let leaving = cipher.gone != nil && ghost.contents != nil
        if let squeeze, let fling {
            for (piece, offset) in zip(pieces, squeeze.offsets) {
                piece.transform = CATransform3DMakeTranslation(offset * cut.gap, 0, 0)
            }
            let shift = fling.shift + (squeeze.glyph.x - squeeze.start) * cut.gap
            let lift = squeeze.glyph.y * cut.gap
            let width = fling.narrow * squeeze.form
            let height = fling.tall * squeeze.stretch
            let size = fling.size * fit * pop
            let fading = fling.size * ghostFit * (1 - 0.45 * eased)
            shape(glyph, width: size * width, height: size * height, shift: shift, lift: lift, angle: squeeze.angle,
                  center: fling.center, opacity: fling.shade * fade * squeeze.opacity)
            shape(ghost, width: fading * width, height: fading * height, shift: shift, lift: lift, angle: squeeze.angle,
                  center: fling.center, opacity: leaving ? fling.shade * (1 - eased) * squeeze.opacity : 0)
            return
        }
        let rigid = rigid(cut)
        for (index, piece) in pieces.enumerated() {
            piece.transform = CATransform3DMakeTranslation(index < letters.split ? rigid.head : rigid.tail, 0, 0)
        }
        let narrow = 1 - 0.08 * motion.strain
        let tall = 1 + 0.04 * motion.strain
        let size = motion.size * fit * pop
        let fading = motion.size * ghostFit * (1 - 0.45 * eased)
        shape(glyph, width: size * narrow, height: size * tall, shift: rigid.shift, opacity: motion.shade * fade)
        shape(ghost, width: fading * narrow, height: fading * tall, shift: rigid.shift, opacity: leaving ? motion.shade * (1 - eased) : 0)
    }

    private func shape(_ layer: CALayer, width: CGFloat, height: CGFloat, shift: CGFloat, lift: CGFloat = 0,
                       angle: CGFloat = 0, center: CGFloat = 0, opacity: CGFloat) {
        let height = max(0.01, height)
        let foot = baseline - layer.bounds.midY
        var transform = CATransform3DMakeTranslation(0, -foot, 0)
        transform = CATransform3DConcat(transform, CATransform3DMakeScale(max(0.01, width), height, 1))
        transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(0, foot, 0))
        if angle != 0 {
            let pivot = foot - center * height
            transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(0, -pivot, 0))
            transform = CATransform3DConcat(transform, CATransform3DMakeRotation(angle, 0, 0, 1))
            transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(0, pivot, 0))
        }
        layer.transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(shift, -lift, 0))
        layer.opacity = Float(min(1, max(0, opacity)))
    }

    private func ripple(at center: CGPoint) {
        let ring = CAShapeLayer()
        ring.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        ring.position = center
        ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 1, dy: 1), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = SettingsTheme.palette.text.withAlphaComponent(0.5).cgColor
        ring.lineWidth = 1.5
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 7.0 / 22.0
        grow.toValue = 1
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 0.75, 0]
        fade.keyTimes = [0, 0.15, 1]
        animate(ring, animations: [grow, fade], duration: 0.45, timing: CAMediaTimingFunction(name: .easeOut))
    }

    private func sparks(at center: CGPoint, count: Int, reach: CGFloat, opacity: CGFloat) {
        let color = SettingsTheme.palette.text.withAlphaComponent(opacity).cgColor
        for index in 0 ..< count {
            let angle = CGFloat(index) / CGFloat(count) * .pi * 2 + CGFloat(index % 2) * 0.2
            let distance = reach * (index % 2 == 0 ? 1 : 0.68)
            let spark = CALayer()
            spark.bounds = CGRect(x: 0, y: 0, width: 3, height: 3)
            spark.cornerRadius = 1.5
            spark.backgroundColor = color
            spark.position = center
            let fly = CABasicAnimation(keyPath: "position")
            fly.fromValue = center
            fly.toValue = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            fade.keyTimes = [0, 0.45, 1]
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1
            shrink.toValue = 0.3
            animate(spark, animations: [fly, fade, shrink], duration: 0.5,
                    timing: CAMediaTimingFunction(controlPoints: 0.1, 0.7, 0.3, 1))
        }
    }

    private func animate(_ layer: CALayer, animations: [CAAnimation], duration: Double, timing: CAMediaTimingFunction) {
        layer.opacity = 0
        stage.addSublayer(layer)
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.timingFunction = timing
        CATransaction.begin()
        CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
        layer.add(group, forKey: "spark")
        CATransaction.commit()
    }

    private func run() {
        guard link == nil, let loom else { return }
        let link = loom.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        stamp = 0
    }

    private func halt() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let passed = stamp == 0 ? link.targetTimestamp - link.timestamp : link.targetTimestamp - stamp
        stamp = link.targetTimestamp
        advance(passed)
    }
}
