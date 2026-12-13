import AppKit
import LoomCore
import LoomUI

@MainActor
final class DictatorTitleLift: NSView {
    static let height: CGFloat = 56
    static let scrollID = "page-scroll"
    static let titleID = "page-header-title"

    private let bar: LoomView
    private weak var page: LoomView?
    private var lift = SettingsLift()
    private var clock: CADisplayLink?
    private var timestamp: CFTimeInterval = 0
    private var renderedTitle = ""
    private var renderedIcon = ""
    private weak var sourceTitle: CALayer?
    private weak var sourceIcon: CALayer?

    override var isFlipped: Bool { true }

    init(page: LoomView, width: CGFloat) throws {
        self.page = page
        let frame = CGRect(x: 0, y: 0, width: width, height: Self.height)
        bar = LoomView(document: try DictatorLoomCatalog.document(id: "settings_title_bar"), context: DictatorLoomTheme.context(), frame: frame, trust: .app)
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        bar.autoresizingMask = [.width, .height]
        bar.onEmit = { [weak page] event, _ in
            MainActor.assumeIsolated {
                guard event == "scrollToTop" else { return }
                page?.scroll(id: Self.scrollID, toOffset: 0, animated: SettingsMotion.enabled)
            }
        }
        addSubview(bar)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        bar.frame = bounds
        refresh()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, lift.value > 0.5, let superview, let button = bar.element(id: "title-bar-button") else { return nil }
        let target = bar.absoluteFrame(button).insetBy(dx: -10, dy: -8)
        return target.contains(bar.convert(point, from: superview)) ? bar : nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopClock()
            lift.snap()
        } else {
            refresh()
        }
    }

    func updateTheme() {
        bar.update(theme: DictatorLoomTheme.context())
        refresh()
    }

    func refresh() {
        let running = sample()
        guard running, clock == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        clock = link
        timestamp = 0
    }

    private func stopClock() {
        clock?.invalidate()
        clock = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        lift.step(link.targetTimestamp - (timestamp == 0 ? link.timestamp : timestamp))
        timestamp = link.targetTimestamp
        if !sample() { stopClock() }
    }

    private func sample() -> Bool {
        guard let page, let scroll = page.scrollElement(id: Self.scrollID), let title = page.element(id: Self.titleID) else {
            restoreSources()
            lift = SettingsLift()
            isHidden = true
            return false
        }
        let modelOffset = scroll.scrollOffset.y
        let visibleOffset = page.visualScrollOffset(of: scroll).y
        let animate = DictatorPageMotion.active(self)
        _ = lift.aim(offset: animate ? visibleOffset : modelOffset, covered: false)
        if !animate { lift.snap() }
        let icon = page.element(id: DictatorPageMotion.headerIconID)
        if lift.value > 0 {
            present(title: title, icon: icon, displacement: modelOffset - visibleOffset, morph: animate)
        } else {
            restoreSources()
            isHidden = true
        }
        return animate && (!lift.settled || abs(modelOffset - visibleOffset) > 0.5)
    }

    private func restoreSources() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sourceTitle?.isHidden = false
        sourceIcon?.isHidden = false
        CATransaction.commit()
        sourceTitle = nil
        sourceIcon = nil
    }

    private func present(title: Element, icon: Element?, displacement: CGFloat, morph: Bool) {
        guard let page else { return }
        let newTitle = title.style.text
        let newIcon = icon?.style.image ?? ""
        if renderedTitle != newTitle || renderedIcon != newIcon {
            renderedTitle = newTitle
            renderedIcon = newIcon
            bar.runtime.set("title", .string(newTitle))
            bar.runtime.set("icon", .string(newIcon))
            bar.updateNow()
        }
        isHidden = false
        guard let small = bar.element(id: "title-bar-small"), let large = bar.element(id: "title-bar-large") else { return }
        let compactTitle = bar.absoluteFrame(small)
        let fullTitle = bar.convert(page.absoluteFrame(title), from: page).offsetBy(dx: 0, dy: displacement)
        let amount = lift.value
        let target = morph ? Self.between(fullTitle, compactTitle, at: amount) : compactTitle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if morph {
            if let old = sourceTitle, old !== (title.renderObject as? CALayer) { old.isHidden = false }
            if let old = sourceIcon, old !== (icon?.renderObject as? CALayer) { old.isHidden = false }
            sourceTitle = title.renderObject as? CALayer
            sourceIcon = icon?.renderObject as? CALayer
            sourceTitle?.isHidden = true
            sourceIcon?.isHidden = true
        } else {
            restoreSources()
        }
        (bar.element(id: "title-bar-veil")?.renderObject as? CALayer)?.opacity = Float(amount)
        place(small, at: target, opacity: Float(amount))
        place(large, at: target, opacity: morph ? Float(1 - amount) : 0)
        if let icon, let mark = bar.element(id: "title-bar-icon") {
            let rest = bar.absoluteFrame(mark)
            let from = bar.convert(page.absoluteFrame(icon), from: page).offsetBy(dx: 0, dy: displacement)
            place(mark, at: morph ? Self.between(from, rest, at: amount) : rest, opacity: morph ? 1 : Float(amount))
        }
        CATransaction.commit()
    }

    private func place(_ element: Element, at target: CGRect, opacity: Float) {
        guard let layer = element.renderObject as? CALayer else { return }
        let base = bar.absoluteFrame(element)
        guard base.width > 0, base.height > 0 else { return }
        let anchor = layer.anchorPoint
        let dx = target.minX - base.minX + anchor.x * (target.width - base.width)
        let dy = target.minY - base.minY + anchor.y * (target.height - base.height)
        layer.transform = CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), target.width / base.width, target.height / base.height, 1)
        layer.opacity = opacity
    }

    static func between(_ start: CGRect, _ end: CGRect, at amount: CGFloat) -> CGRect {
        let remaining = 1 - amount
        return CGRect(x: start.minX * remaining + end.minX * amount, y: start.minY * remaining + end.minY * amount,
                      width: start.width * remaining + end.width * amount, height: start.height * remaining + end.height * amount)
    }
}
