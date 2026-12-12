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

@MainActor
enum DictatorPageMotion {
    static let contentID = "page-content"
    static let headerIconID = "page-header-icon"
    static let flightDuration: CFTimeInterval = 0.26
    private static let holdKey = "headerHold"
    private static weak var flying: CALayer?

    static func active(_ view: NSView) -> Bool {
        guard SettingsMotion.enabled, let window = view.window else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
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
        fade.duration = 0.09
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let leave = CABasicAnimation(keyPath: "transform.translation.y")
        leave.fromValue = 0
        leave.toValue = -12 * travel
        leave.duration = 0.09
        leave.timingFunction = CAMediaTimingFunction(name: .easeIn)
        layer.opacity = 0
        layer.add(fade, forKey: "fade")
        layer.add(leave, forKey: "leave")
        CATransaction.commit()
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
