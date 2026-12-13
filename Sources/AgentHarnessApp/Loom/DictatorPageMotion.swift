import AppKit
import LoomCore
import LoomUI

extension CALayer {
    func settingsScale(_ scale: CGFloat) -> CATransform3D {
        let offset = CGPoint(x: (0.5 - anchorPoint.x) * bounds.width, y: (0.5 - anchorPoint.y) * bounds.height)
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(offset.x, offset.y, 0), scale, scale, 1), -offset.x, -offset.y, 0)
    }

    func settingsPop(from scale: CGFloat, stiffness: CGFloat = 420, damping: CGFloat = 16) {
        let pop = CASpringAnimation(keyPath: "transform")
        pop.fromValue = settingsScale(scale)
        pop.toValue = CATransform3DIdentity
        pop.isAdditive = true
        pop.mass = 1
        pop.stiffness = stiffness
        pop.damping = damping
        pop.duration = pop.settlingDuration
        add(pop, forKey: "pop")
    }

    func settingsBegin(_ delay: Double) -> CFTimeInterval {
        return convertTime(CACurrentMediaTime(), from: nil) + delay
    }
}

final class DictatorPageGhost: NSView {
    init(frame frameRect: NSRect, image: CGImage) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.contentsGravity = .resize
        layer?.contents = image
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

private final class DictatorCheckArtwork: CALayer {}

@MainActor
enum DictatorPageMotion {
    static let contentID = "page-content"
    static let headerIconID = "page-header-icon"
    static let flightDuration: CFTimeInterval = 0.26
    private static let holdKey = "headerHold"
    private static let completedIcon = "icon:checkmark:mint"
    private static let blankCheckKey = "settings-check-blank"
    private static weak var flying: CALayer?

    struct Turn {
        let anchor: String
        let travel: CGFloat
        let rises: Bool

        init?(screen: String, before: [String: Value], after: [String: Value]) {
            let key: String
            switch screen {
            case "computer", "plugins": key = "tabIndex"
            case "memory": key = "learnedTab"
            case "telegram": key = "activityTab"
            case "home": key = "heroDone"
            default: return nil
            }
            guard let old = before[key], let new = after[key], old != new else { return nil }
            rises = screen == "home"
            anchor = rises ? "home-hero" : "page-tabs"
            travel = (new.asInt ?? (new == .bool(true) ? 1 : 0)) > (old.asInt ?? (old == .bool(true) ? 1 : 0)) ? 1 : -1
        }
    }

    static func active(_ view: NSView) -> Bool {
        guard SettingsMotion.enabled, let window = view.window else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }

    static func updateCheckmarks(in loom: LoomView, animated: Bool, update: () -> Void) {
        guard animated else {
            update()
            return
        }
        let visible = loom.visibleRect
        let tiles = loom.elements(where: { element in
            guard element.kind == .image, element.style.image.hasPrefix("icon:"),
                  let layer = element.renderObject as? CALayer, layer.superlayer != nil,
                  layer.bounds.size == CGSize(width: SettingsTheme.iconSize, height: SettingsTheme.iconSize) else { return false }
            return loom.renderedFrame(element).intersects(visible)
        }, limit: .max).map { ($0, $0.style.image) }
        update()
        for (element, previous) in tiles where previous != element.style.image {
            guard let icon = element.renderObject as? CALayer, icon.superlayer != nil else { continue }
            if element.style.image == completedIcon, loom.renderedFrame(element).intersects(visible) {
                drawCheck(on: element, icon: icon, in: loom)
            } else if previous == completedIcon, let artwork = icon.sublayers?.first(where: { $0 is DictatorCheckArtwork }) {
                icon.removeAnimation(forKey: blankCheckKey)
                icon.removeAnimation(forKey: "pop")
                artwork.removeFromSuperlayer()
            }
        }
    }

    private static func drawCheck(on element: Element, icon: CALayer, in loom: LoomView) {
        guard let contents = icon.contents, let blank = SettingsTheme.blank(SettingsColors.mint) else { return }
        let artwork = DictatorCheckArtwork()
        artwork.frame = icon.bounds
        artwork.contents = contents
        artwork.contentsScale = icon.contentsScale
        artwork.contentsGravity = icon.contentsGravity

        let side = icon.bounds.width
        let path = CGMutablePath()
        path.move(to: CGPoint(x: side * 0.29, y: side * 0.52))
        path.addLine(to: CGPoint(x: side * 0.43, y: side * 0.67))
        path.addLine(to: CGPoint(x: side * 0.72, y: side * 0.32))
        let mask = CAShapeLayer()
        mask.frame = artwork.bounds
        mask.path = path
        mask.fillColor = nil
        mask.strokeColor = NSColor.white.cgColor
        mask.lineWidth = side * 0.36
        mask.lineCap = .round
        mask.lineJoin = .round
        artwork.mask = mask

        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = 0.42
        draw.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
        let blankTile = CABasicAnimation(keyPath: "contents")
        blankTile.fromValue = blank
        blankTile.toValue = blank
        blankTile.duration = draw.duration

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if loom.attachImagePlaceholder(artwork, to: element, clip: LoomImageOptions()) {
            CATransaction.setCompletionBlock { [weak artwork] in
                artwork?.removeFromSuperlayer()
            }
            icon.add(blankTile, forKey: blankCheckKey)
            mask.add(draw, forKey: "draw")
        }
        CATransaction.commit()
        if artwork.superlayer === icon {
            icon.settingsPop(from: 0.7, stiffness: 360, damping: 15)
        }
    }

    static func capture(_ area: NSRect, in root: NSView) -> CGImage? {
        guard active(root), root.window?.contentView === root else { return nil }
        return pageImage(area, in: root)
    }

    private static func canCachePage(_ area: NSRect, in root: NSView) -> Bool {
        guard let view = root.subviews.last as? DictatorLoomPageView, view.frame == area,
              view.loomView.subviews.isEmpty, flying?.superlayer == nil else { return false }
        return !(view.page is HomeLoomPage || view.page is ComputerLoomPage || view.page is SetupLabLoomPage)
    }

    static func pageImage(_ area: NSRect, in root: NSView) -> CGImage? {
        let bounds = root.convertToBacking(root.bounds)
        let pixels = root.convertToBacking(area)
        if canCachePage(area, in: root), !area.isEmpty, root.bounds.contains(area),
           bounds == bounds.integral, pixels == pixels.integral,
           let bitmap = root.bitmapImageRepForCachingDisplay(in: area) {
            root.cacheDisplay(in: area, to: bitmap)
            if let image = bitmap.cgImage { return image }
        }
        guard let image = root.window?.windowImageShot() else { return nil }
        let scale = CGFloat(image.width) / max(1, root.bounds.width)
        return image.cropping(to: CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale))
    }

    static func leave(_ ghost: NSView, travel: CGFloat) {
        leave(ghost, axis: "transform.translation.y", distance: -12 * travel, duration: 0.09)
    }

    private static func leave(_ ghost: NSView, axis: String, distance: CGFloat, duration: Double) {
        guard let layer = ghost.layer else {
            ghost.removeFromSuperview()
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak ghost] in
            ghost?.removeFromSuperview()
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let leave = CABasicAnimation(keyPath: axis)
        leave.fromValue = 0
        leave.toValue = distance
        leave.duration = duration
        leave.timingFunction = CAMediaTimingFunction(name: .easeIn)
        layer.opacity = 0
        layer.add(fade, forKey: "fade")
        layer.add(leave, forKey: "leave")
        CATransaction.commit()
    }

    static func captureTurn(_ anchor: CGRect, in view: DictatorLoomPageView) -> DictatorPageGhost? {
        guard let root = view.window?.contentView, root.isFlipped else { return nil }
        var area = view.convert(view.visibleRect, to: root).intersection(root.bounds)
        let top = max(area.minY, view.convert(anchor, to: root).maxY)
        area = CGRect(x: area.minX, y: top, width: area.width, height: area.maxY - top)
        guard area.height > 1, let image = capture(area, in: root) else { return nil }
        return DictatorPageGhost(frame: view.convert(area, from: root), image: image)
    }

    static func animateTurn(_ turn: Turn, from before: CGRect, ghost: DictatorPageGhost?, in view: DictatorLoomPageView) {
        let loom = view.loomView
        let axis = turn.rises ? "transform.translation.y" : "transform.translation.x"
        if let ghost {
            view.addSubview(ghost, positioned: .above, relativeTo: loom)
            leave(ghost, axis: axis, distance: (turn.rises ? -12 : -22) * turn.travel, duration: turn.rises ? 0.14 : 0.1)
        }
        guard let anchor = loom.element(id: turn.anchor), let content = loom.element(id: contentID) else { return }
        let frame = loom.absoluteFrame(anchor)
        let shift = before.minY - frame.minY
        let visible = view.convert(view.visibleRect, to: loom)
        var order = 0
        for block in content.layoutChildren where !block.style.hidden {
            let rect = loom.absoluteFrame(block)
            guard rect.intersects(visible) else { continue }
            let enters = rect.minY >= frame.maxY - 0.5
            let layers = layers(of: block, in: loom)
            if enters && !layers.isEmpty {
                let delay = (turn.rises ? 0.1 : 0.065) + Double(min(order, 10)) * (turn.rises ? 0.03 : 0.012)
                for (layer, sign) in layers {
                    let slide = spring(axis, from: (turn.rises ? 20 * sign : 22) * turn.travel, stiffness: turn.rises ? 300 : 400, damping: turn.rises ? 28 : 34)
                    slide.beginTime = layer.settingsBegin(delay)
                    slide.fillMode = .backwards
                    slide.isAdditive = true
                    let fade = CABasicAnimation(keyPath: "opacity")
                    fade.fromValue = 0
                    fade.toValue = layer.opacity
                    fade.duration = turn.rises ? 0.26 : 0.2
                    fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    fade.beginTime = slide.beginTime
                    fade.fillMode = .backwards
                    layer.add(fade, forKey: "turnFade")
                    layer.add(slide, forKey: "turnSlide")
                }
                order += 1
            }
            if abs(shift) > 0.5 {
                for (layer, sign) in layers {
                    let glide = spring("transform.translation.y", from: shift * sign, stiffness: 300, damping: 32)
                    glide.isAdditive = true
                    layer.add(glide, forKey: "turnGlide")
                }
            }
        }
    }

    static func filterSnapshot(in loom: LoomView) -> [ObjectIdentifier: Element] {
        var previous: [ObjectIdentifier: Element] = [:]
        loom.element(id: contentID)?.forEachDescendant { previous[ObjectIdentifier($0)] = $0 }
        return previous
    }

    static func fadeNewFilterResults(in loom: LoomView, previous: [ObjectIdentifier: Element]) {
        guard let content = loom.element(id: contentID) else { return }
        let visible = loom.visibleRect

        func visit(_ element: Element) {
            guard !element.style.hidden, loom.absoluteFrame(element).intersects(visible) else { return }
            if previous[ObjectIdentifier(element)] == nil {
                for (layer, _) in layers(of: element, in: loom) {
                    let fade = CABasicAnimation(keyPath: "opacity")
                    fade.fromValue = 0
                    fade.toValue = layer.opacity
                    fade.duration = SettingsMotion.duration
                    fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    layer.add(fade, forKey: "filterAppear")
                }
            } else {
                element.layoutChildren.forEach(visit)
            }
        }

        content.layoutChildren.forEach(visit)
    }

    private static func spring(_ axis: String, from: CGFloat, stiffness: CGFloat, damping: CGFloat) -> CASpringAnimation {
        let animation = CASpringAnimation(keyPath: axis)
        animation.fromValue = from
        animation.toValue = 0
        animation.mass = 1
        animation.stiffness = stiffness
        animation.damping = damping
        animation.duration = animation.settlingDuration
        return animation
    }

    /// Cascades the top-level blocks of a Loom page (header, captions, cards) like the legacy table rows.
    /// Native views (text fields, hosted media) don't follow Loom layer animations, so they get the same motion.
    /// A Loom page without layers moves as one block; other hosted views are left to `SettingsMotion.appear`.
    @discardableResult
    static func cascade(_ view: NSView, from offset: CGFloat) -> Bool {
        guard active(view), let page = view as? DictatorLoomPageView else { return false }
        let loom = page.loomView
        var order = 0
        if let content = loom.element(id: contentID) {
            for child in content.layoutChildren where !child.style.hidden && loom.absoluteFrame(child).intersects(loom.bounds) {
                let targets = layers(of: child, in: loom)
                guard !targets.isEmpty else { continue }
                let delay = 0.05 + Double(min(order, 12)) * 0.012
                order += 1
                for (layer, sign) in targets {
                    rise(layer, delay: delay, from: offset * sign)
                }
            }
        }
        if order == 0, let layer = page.layer {
            rise(layer, delay: 0.05, from: offset)
        }
        return true
    }

    private static func layers(of element: Element, in loom: LoomView) -> [(CALayer, CGFloat)] {
        var out: [(CALayer, CGFloat)] = []
        var covers: [CALayer] = []
        func covered(_ layer: CALayer) -> Bool {
            var current = layer.superlayer
            while let item = current {
                if covers.contains(where: { $0 === item }) { return true }
                current = item.superlayer
            }
            return false
        }
        func visit(_ e: Element) {
            guard !e.style.hidden else { return }
            if let layer = e.renderObject as? CALayer, layer.superlayer != nil, !covered(layer) {
                covers.append(layer)
                out.append((layer, 1))
            }
            if let native = loom.nativeView(for: e), let layer = native.layer {
                out.append((layer, native.superview?.isFlipped == true ? 1 : -1))
            }
            for child in e.layoutChildren {
                visit(child)
            }
        }
        visit(element)
        return out
    }

    private static func rise(_ layer: CALayer, delay: Double, from offset: CGFloat) {
        let start = layer.settingsBegin(delay)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.15
        fade.beginTime = start
        fade.fillMode = .backwards
        let rise = CASpringAnimation(keyPath: "transform.translation.y")
        rise.fromValue = offset
        rise.toValue = 0
        rise.mass = 1
        rise.stiffness = 380
        rise.damping = 32
        rise.duration = rise.settlingDuration
        rise.beginTime = start
        rise.fillMode = .backwards
        layer.add(fade, forKey: "cascadeFade")
        layer.add(rise, forKey: "cascadeRise")
    }

    static func headerIcon(of view: NSView?) -> (LoomView, Element)? {
        guard let page = view as? DictatorLoomPageView, let icon = page.loomView.element(id: headerIconID) else { return nil }
        return (page.loomView, icon)
    }

    /// Flies the section tile from the sidebar (`source`, root coordinates) into the page header icon slot.
    /// The header icon is hidden by an opacity animation rather than its model value, so Loom re-renders
    /// can't undo it and it can't stay hidden: it expires on its own if the landing never comes.
    static func flyIcon(in root: NSView, from source: NSRect?, to page: NSView?) {
        flying?.removeAllAnimations()
        guard let source, active(root), let (loom, icon) = headerIcon(of: page), let layer = icon.renderObject as? CALayer, layer.superlayer != nil,
              let image = DictatorLoomTheme.image(named: icon.style.image) else { return }
        let slot = root.convert(loom.absoluteFrame(icon), from: loom)
        let landed = run(in: root, image: image, from: source, to: slot) { [weak layer] in
            guard let layer else { return }
            layer.removeAnimation(forKey: holdKey)
            layer.settingsPop(from: 1.1, stiffness: 420, damping: 17)
        }
        guard landed else { return }
        layer.removeAnimation(forKey: "cascadeFade")
        let hold = CABasicAnimation(keyPath: "opacity")
        hold.fromValue = 0
        hold.toValue = 0
        hold.duration = flightDuration + 0.1
        layer.add(hold, forKey: holdKey)
    }

    private static func run(in root: NSView, image: CGImage, from: NSRect, to: NSRect, landed: @escaping () -> Void) -> Bool {
        guard let host = root.layer, to.width > 0, to.height > 0 else { return false }
        let tile = CALayer()
        tile.contents = image
        tile.contentsGravity = .resize
        tile.bounds = CGRect(origin: .zero, size: to.size)
        tile.position = CGPoint(x: to.midX, y: to.midY)
        tile.zPosition = 20
        tile.shadowColor = NSColor.black.cgColor
        tile.shadowOpacity = 0
        tile.shadowRadius = 7
        tile.shadowOffset = CGSize(width: 0, height: 3)
        host.addSublayer(tile)
        flying = tile
        let start = CGPoint(x: from.midX, y: from.midY)
        let end = tile.position
        let path = CGMutablePath()
        path.move(to: start)
        path.addCurve(to: end, control1: CGPoint(x: start.x + (end.x - start.x) * 0.66, y: start.y), control2: CGPoint(x: end.x - (end.x - start.x) * 0.47, y: end.y))
        let fly = CAKeyframeAnimation(keyPath: "position")
        fly.path = path
        fly.calculationMode = .paced
        let size = CABasicAnimation(keyPath: "bounds.size")
        size.fromValue = from.size
        size.toValue = to.size
        let lift = CAKeyframeAnimation(keyPath: "transform.scale")
        lift.values = [1, 1.24, 1.1]
        lift.keyTimes = [0, 0.5, 1]
        let shade = CAKeyframeAnimation(keyPath: "shadowOpacity")
        shade.values = [0, 0.45, 0]
        shade.keyTimes = [0, 0.5, 1]
        let group = CAAnimationGroup()
        group.animations = [fly, size, lift, shade]
        group.duration = flightDuration
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0, 0.25, 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            tile.removeFromSuperlayer()
            landed()
        }
        tile.add(group, forKey: "flight")
        CATransaction.commit()
        return true
    }
}
