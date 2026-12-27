import AppKit
import ColorPalette
import ImageIO
import QuartzCore

extension CGFloat {
    @MainActor
    static var borderSize: CGFloat {
        1 / Swift.max(1, SettingsTheme.backingScale)
    }
}

extension NSColor {
    convenience init(_ rgb: UInt32, _ alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 0xff) / 255,
            green: CGFloat((rgb >> 8) & 0xff) / 255,
            blue: CGFloat(rgb & 0xff) / 255,
            alpha: alpha
        )
    }

    var hexString: String {
        let rgb = usingColorSpace(.sRGB) ?? self
        let r = Int(round(max(0, min(1, rgb.redComponent)) * 255))
        let g = Int(round(max(0, min(1, rgb.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, rgb.blueComponent)) * 255))
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}

extension NSImage {
    @MainActor
    var raster: CGImage? {
        return cgImage(
            forProposedRect: nil,
            context: nil,
            hints: [.ctm: AffineTransform(scale: SettingsTheme.backingScale) as NSAffineTransform]
        )
    }
}

extension NSWindow {
    @MainActor
    func windowImageShot() -> CGImage? {
        guard let view = contentView, view.bounds.width > 0, view.bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return nil
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }
}

@MainActor
enum SettingsTheme {
    private(set) static var palette: ColorPalette = SettingsMono.light
    private(set) static var backingScale: CGFloat = 2

    static var isRTL: Bool {
        if let application = NSApp {
            return application.userInterfaceLayoutDirection == .rightToLeft
        }
        return NSParagraphStyle.defaultWritingDirection(forLanguage: L10n.bundle.preferredLocalizations.first) == .rightToLeft
    }

    static var textAlignment: NSTextAlignment { isRTL ? .right : .left }

    static func directional(_ rect: NSRect, in width: CGFloat) -> NSRect {
        return L10n.directional(rect, in: width, rtl: isRTL)
    }

    static func mirrorSubviews(in view: NSView) {
        guard isRTL else { return }
        for child in view.subviews {
            child.frame = directional(child.frame, in: view.bounds.width)
        }
    }

    static func apply() {
        let dark = NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let next = monochrome ? (dark ? SettingsMono.dark : SettingsMono.light) : (dark ? nightAccentPalette : dayClassicPalette)
        guard palette.isDark != next.isDark || palette.name != next.name else { return }
        icons.removeAll()
        palette = next
    }

    static let monochrome = true

    @discardableResult
    static func updateScale(_ value: CGFloat?) -> Bool {
        guard let value, value >= 1, backingScale != value else { return false }
        backingScale = value
        icons.removeAll()
        return true
    }

    static var onAccent: NSColor { palette.underSelectedColor.nsColor }

    private static func tileColor(_ color: NSColor) -> NSColor {
        return monochrome ? palette.text.nsColor.withAlphaComponent(0.1) : color
    }

    private static var tileInk: NSColor {
        return monochrome ? palette.text.nsColor : .white
    }

    static func tint(_ color: NSColor) -> NSColor {
        guard monochrome else { return color }
        let saturation = color.usingColorSpace(.deviceRGB)?.saturationComponent ?? 1
        return saturation < 0.1 ? color : palette.text.nsColor
    }

    static var disclosure: CGImage? {
        let color = palette.grayIcon.nsColor
        return tile("disclosure|\(color.hexString)", nil, side: disclosureSize) { rect in
            let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold).applying(.init(paletteColors: [color]))
            if let image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let size = image.size
                image.draw(in: CGRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
            }
        }
    }

    private static let googleSignInParts: [(String, NSColor)] = [
        ("M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z", NSColor(red: 0.918, green: 0.263, blue: 0.208, alpha: 1)),
        ("M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z", NSColor(red: 0.259, green: 0.522, blue: 0.957, alpha: 1)),
        ("M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z", NSColor(red: 0.984, green: 0.737, blue: 0.020, alpha: 1)),
        ("M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z", NSColor(red: 0.204, green: 0.659, blue: 0.325, alpha: 1))
    ]

    static var googleSignInMark: CGImage? {
        return tile("google-sign-in-mark", nil, side: 16) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            let unit = rect.width / 48
            var transform = CGAffineTransform(translationX: 0, y: rect.height).scaledBy(x: unit, y: -unit)
            for (data, color) in googleSignInParts {
                guard let path = SVGPath.parse(data)?.copy(using: &transform) else { continue }
                context.addPath(path)
                context.setFillColor(color.cgColor)
                context.fillPath()
            }
        }
    }

    static func searchIcon(clear: Bool) -> CGImage? {
        let ink = palette.grayIcon.nsColor
        let colors = clear ? [palette.background.nsColor, ink] : [ink]
        let symbol = clear ? "xmark.circle.fill" : "magnifyingglass"
        let side: CGFloat = clear ? 15 : 16
        let key = "search|\(symbol)|\(colors.map(\.hexString).joined(separator: "|"))"
        return tile(key, nil, side: side) { rect in
            let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium).applying(.init(paletteColors: colors))
            guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
            let x = ((rect.width - image.size.width) / 2 * backingScale).rounded() / backingScale
            let y = ((rect.height - image.size.height) / 2 * backingScale).rounded() / backingScale
            image.draw(in: CGRect(origin: CGPoint(x: x, y: y), size: image.size))
        }
    }

    static let disclosureSize: CGFloat = 14

    static func inset(_ width: CGFloat) -> CGFloat {
        return max(20, floor((width - contentWidth) / 2))
    }

    static let contentWidth: CGFloat = 720
    static let padding: CGFloat = 14
    static let iconSize: CGFloat = 26
    static let spacing: CGFloat = 12

    private static var icons: [String: CGImage] = [:]

    static func icon(_ symbol: String, _ color: NSColor, scale: CGFloat? = nil) -> CGImage? {
        return tile("\(symbol)|\(color.hexString)", tileColor(color), scale: scale) { rect in
            let configuration = NSImage.SymbolConfiguration(pointSize: rect.width / 2, weight: .semibold).applying(.init(hierarchicalColor: tileInk))
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let size = image.size
                image.draw(in: CGRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
            }
        }
    }

    static func blank(_ color: NSColor) -> CGImage? {
        return tile("blank|\(color.hexString)", tileColor(color)) { _ in }
    }

    static func mark(_ symbol: String, _ color: NSColor) -> CGImage? {
        let ink = monochrome ? palette.text.nsColor : color
        let filled = symbol.hasSuffix(".fill")
        let configuration = NSImage.SymbolConfiguration(pointSize: filled ? 15 : 12, weight: .semibold)
            .applying(.init(paletteColors: filled ? [monochrome ? onAccent : .white, ink] : [ink]))
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.raster
    }

    static func glyph(_ text: String, _ color: NSColor) -> CGImage? {
        return tile("#\(text)|\(color.hexString)", tileColor(color)) { rect in
            let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold), .foregroundColor: tileInk])
            let size = string.size()
            string.draw(at: NSMakePoint((rect.width - size.width) / 2, (rect.height - size.height) / 2))
        }
    }

    static func brand(_ id: String, _ symbol: String, _ color: NSColor) -> CGImage? {
        guard let logo = BrandMarks.logo(for: id), let path = BrandMarks.path(for: id) else {
            return icon(symbol, color)
        }
        let dark = logo.luminance < 0.08
        let light = logo.luminance > 0.62
        let background = dark ? NSColor(white: 0.16, alpha: 1) : NSColor(red: logo.red, green: logo.green, blue: logo.blue, alpha: 1)
        return tile("brand|\(id)", tileColor(background)) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            let side = rect.width * 0.56
            let scale = side / 24
            var transform = CGAffineTransform(translationX: (rect.width - side) / 2, y: (rect.height + side) / 2).scaledBy(x: scale, y: -scale)
            guard let glyph = path.copy(using: &transform) else { return }
            ctx.addPath(glyph)
            ctx.setFillColor(monochrome ? tileInk.cgColor : light ? NSColor.black.withAlphaComponent(0.82).cgColor : NSColor.white.cgColor)
            ctx.fillPath()
        }
    }

    static func selectedIcon(_ symbol: String) -> CGImage? {
        return tile("selected|\(symbol)", onAccent.withAlphaComponent(monochrome ? 0.12 : 0.24)) { rect in
            let configuration = NSImage.SymbolConfiguration(pointSize: rect.width / 2, weight: .semibold).applying(.init(paletteColors: [onAccent]))
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let size = image.size
                image.draw(in: CGRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
            }
        }
    }

    private static let appIconSource: CGImage? = {
        var rect = CGRect(x: 0, y: 0, width: 256, height: 256)
        return NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath).cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }()

    static func applyDockIcon() {
        apply()
        updateDockIcon()
    }

    static func updateDockIcon() {
        let dark = NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let image = monochrome && NSApp?.activationPolicy() == .regular ? monochromeIcon(dark: dark) : nil
        NSApp?.applicationIconImage = image.map { NSImage(cgImage: $0, size: NSSize(width: 128, height: 128)) }
    }

    private static var appIcons: [Bool: CGImage?] = [:]

    static var appIcon: CGImage? {
        guard monochrome else { return appIconSource }
        let dark = palette.isDark
        return monochromeIcon(dark: dark) ?? appIconSource
    }

    private static func monochromeIcon(dark: Bool) -> CGImage? {
        if let cached = appIcons[dark] {
            return cached
        }
        let image = renderMonochromeIcon(dark: dark)
        appIcons[dark] = image
        return image
    }

    private static func renderMonochromeIcon(dark: Bool) -> CGImage? {
        guard let url = Bundle.main.url(forResource: dark ? "AppIconMonoDark" : "AppIconMonoLight", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let side: CGFloat = 512
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let margin = side * 50 / 512
        context.interpolationQuality = .high
        context.setShadow(offset: CGSize(width: 0, height: -side / 128), blur: side / 64, color: NSColor.black.withAlphaComponent(0.28).cgColor)
        context.draw(image, in: CGRect(x: margin, y: margin, width: side - margin * 2, height: side - margin * 2))
        return context.makeImage()
    }

    private static func tile(_ key: String, _ color: NSColor?, side: CGFloat? = nil, radius: CGFloat = 7, scale: CGFloat? = nil, draw: (CGRect) -> Void) -> CGImage? {
        let side = side ?? iconSize
        let scale = scale ?? backingScale
        let cacheKey = "\(key)@\(scale)"
        if let cached = icons[cacheKey] {
            return cached
        }
        let pixels = Int(side * scale)
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        if let color {
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        draw(rect)
        NSGraphicsContext.restoreGraphicsState()
        let result = ctx.makeImage()
        icons[cacheKey] = result
        return result
    }
}

enum SettingsSections {
    private static let key = "settingsSections"
    static var override: Bool?

    static func isOpen(_ id: String, default value: Bool = false) -> Bool {
        if let override {
            return override
        }
        return (UserDefaults.standard.dictionary(forKey: key)?[id] as? Bool) ?? value
    }

    static func set(_ id: String, _ open: Bool) {
        var stored = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        stored[id] = open
        UserDefaults.standard.set(stored, forKey: key)
    }
}

enum SettingsMotion {
    static let duration: Double = 0.2

    static var enabled: Bool {
        return !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func appear(_ view: NSView?, duration: Double = SettingsMotion.duration) {
        guard enabled, let view, view.window != nil, let layer = view.layer else { return }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 0
        anim.toValue = 1
        anim.duration = duration
        layer.add(anim, forKey: "appear")
    }
}

struct SettingsLift {
    static let rise: CGFloat = 8
    static let fall: CGFloat = 2
    static let pull: CGFloat = 320
    private(set) var value: CGFloat = 0
    private(set) var raised = false
    private var speed: CGFloat = 0

    var settled: Bool {
        return speed == 0 && value == (raised ? 1 : 0)
    }

    mutating func aim(offset: CGFloat, covered: Bool) -> Bool {
        let goal = !covered && offset > (raised ? SettingsLift.fall : SettingsLift.rise)
        guard goal != raised else { return false }
        raised = goal
        return true
    }

    mutating func snap() {
        value = raised ? 1 : 0
        speed = 0
    }

    mutating func step(_ passed: CFTimeInterval) {
        let goal: CGFloat = raised ? 1 : 0
        var left = CGFloat(min(0.05, max(0, passed)))
        while left > 0 {
            let slice = min(left, 0.004)
            speed += (SettingsLift.pull * (goal - value) - 2 * sqrt(SettingsLift.pull) * speed) * slice
            value += speed * slice
            left -= slice
        }
        value = min(max(value, 0), 1)
        if abs(goal - value) < 0.002 && abs(speed) < 0.05 {
            snap()
        }
    }
}

private final class SettingsMorphWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
enum SettingsWindowMorph {
    static let openDuration: Double = 0.42
    static let closeDuration: Double = 0.3
    private static var stage: NSWindow?
    private static var opening = false
    private(set) static var busy = false

    private static func makeStage(on screen: NSScreen) -> (NSWindow, CALayer)? {
        stage?.orderOut(nil)
        let window = SettingsMorphWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        window.contentView = view
        guard let host = view.layer else { return nil }
        stage = window
        return (window, host)
    }

    private static func card(_ image: CGImage?, frame: CGRect, radius: CGFloat) -> CALayer {
        let card = CALayer()
        card.bounds = CGRect(origin: .zero, size: frame.size)
        card.position = CGPoint(x: frame.midX, y: frame.midY)
        card.shadowColor = NSColor.black.cgColor
        card.shadowOpacity = 0.28
        card.shadowRadius = 24
        card.shadowOffset = CGSize(width: 0, height: -10)
        let face = CALayer()
        face.frame = card.bounds
        face.cornerRadius = radius
        face.cornerCurve = .continuous
        face.masksToBounds = true
        face.backgroundColor = SettingsTheme.palette.listBackground.cgColor
        face.contents = image
        face.contentsGravity = .resize
        card.addSublayer(face)
        return card
    }

    private static func finish(_ window: NSWindow) {
        window.orderOut(nil)
        if stage === window {
            stage = nil
        }
    }

    static func usable(_ source: NSRect?, _ window: NSWindow) -> (NSScreen, NSRect)? {
        guard SettingsMotion.enabled, let source, source.width > 4, let screen = window.screen ?? NSScreen.main, screen.frame.intersects(source), !window.styleMask.contains(.fullScreen) else { return nil }
        return (screen, source)
    }

    static func open(_ window: NSWindow, from source: NSRect?, show: @escaping () -> Void, done: @escaping () -> Void) {
        guard !opening else { return }
        guard !window.isVisible, !window.isMiniaturized, let (screen, source) = usable(source, window) else {
            show()
            done()
            return
        }
        opening = true
        busy = true
        let level = window.level
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window.alphaValue = 1
        window.orderFrontRegardless()
        window.displayIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
            let image = window.windowImageShot()
            window.alphaValue = 0
            window.level = level
            opening = false
            guard let image, let (stageWindow, host) = makeStage(on: screen) else {
                window.alphaValue = 1
                busy = false
                show()
                done()
                return
            }
            let target = window.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
            let start = source.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
            let layer = card(image, frame: target, radius: 16)
            let scale = max(0.04, min(start.width / target.width, start.height / target.height))
            host.addSublayer(layer)
            stageWindow.orderFrontRegardless()
            show()
            let grow = CASpringAnimation(keyPath: "transform.scale")
            grow.fromValue = scale
            grow.toValue = 1
            grow.mass = 1
            grow.stiffness = 380
            grow.damping = 34
            grow.duration = grow.settlingDuration
            let move = CASpringAnimation(keyPath: "position")
            move.fromValue = CGPoint(x: start.midX, y: start.midY)
            move.toValue = layer.position
            move.mass = 1
            move.stiffness = 380
            move.damping = 34
            move.duration = move.settlingDuration
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0
            appear.toValue = 1
            appear.duration = 0.09
            layer.add(grow, forKey: "grow")
            layer.add(move, forKey: "move")
            layer.add(appear, forKey: "appear")
            DispatchQueue.main.asyncAfter(deadline: .now() + openDuration) {
                window.alphaValue = 1
                busy = false
                done()
                CATransaction.begin()
                CATransaction.setCompletionBlock {
                    finish(stageWindow)
                }
                let leave = CABasicAnimation(keyPath: "opacity")
                leave.fromValue = 1
                leave.toValue = 0
                leave.duration = 0.12
                layer.opacity = 0
                layer.add(leave, forKey: "leave")
                CATransaction.commit()
            }
        }
    }

    static func snapshot(of view: NSView) -> (CGImage, NSRect)? {
        guard let window = view.window, window.occlusionState.contains(.visible), let image = window.windowImageShot() else { return nil }
        let local = view.convert(view.bounds, to: nil)
        let scale = CGFloat(image.width) / max(1, window.frame.width)
        guard let piece = image.cropping(to: CGRect(x: local.minX * scale, y: (window.frame.height - local.maxY) * scale, width: local.width * scale, height: local.height * scale)) else { return nil }
        return (piece, window.convertToScreen(local))
    }

    static func zoom(_ image: CGImage, from source: NSRect, to target: NSRect, shown: @escaping () -> Void) -> Bool {
        guard SettingsMotion.enabled, let screen = NSScreen.screens.first(where: { $0.frame.intersects(target) }) ?? NSScreen.main, let (stageWindow, host) = makeStage(on: screen) else { return false }
        let start = source.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let end = target.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let layer = card(image, frame: end, radius: 12)
        host.addSublayer(layer)
        stageWindow.orderFrontRegardless()
        let scale = CGSize(width: start.width / max(1, end.width), height: start.height / max(1, end.height))
        let grow = CASpringAnimation(keyPath: "transform")
        grow.fromValue = CATransform3DMakeScale(scale.width, scale.height, 1)
        grow.toValue = CATransform3DIdentity
        let move = CASpringAnimation(keyPath: "position")
        move.fromValue = CGPoint(x: start.midX, y: start.midY)
        move.toValue = layer.position
        for spring in [grow, move] {
            spring.mass = 1
            spring.stiffness = 300
            spring.damping = 31
            spring.duration = spring.settlingDuration
        }
        layer.add(grow, forKey: "grow")
        layer.add(move, forKey: "move")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.46) {
            shown()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                CATransaction.begin()
                CATransaction.setCompletionBlock {
                    finish(stageWindow)
                }
                let leave = CABasicAnimation(keyPath: "opacity")
                leave.fromValue = 1
                leave.toValue = 0
                leave.duration = 0.22
                layer.opacity = 0
                layer.add(leave, forKey: "leave")
                CATransaction.commit()
            }
        }
        return true
    }

    static func close(_ window: NSWindow, to source: NSRect?) -> Bool {
        guard window.isVisible, window.occlusionState.contains(.visible), let (screen, source) = usable(source, window), let image = window.windowImageShot(), let (stageWindow, host) = makeStage(on: screen) else {
            return false
        }
        let from = window.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let end = source.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let layer = card(image, frame: from, radius: 16)
        let scale = max(0.04, min(end.width / from.width, end.height / from.height))
        host.addSublayer(layer)
        stageWindow.orderFrontRegardless()
        let timing = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.9, 0.5)
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            finish(stageWindow)
        }
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = scale
        shrink.duration = closeDuration
        shrink.timingFunction = timing
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = layer.position
        move.toValue = CGPoint(x: end.midX, y: end.midY)
        move.duration = closeDuration
        move.timingFunction = timing
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = closeDuration
        fade.timingFunction = timing
        layer.transform = CATransform3DMakeScale(scale, scale, 1)
        layer.position = CGPoint(x: end.midX, y: end.midY)
        layer.opacity = 0
        layer.add(shrink, forKey: "shrink")
        layer.add(move, forKey: "move")
        layer.add(fade, forKey: "fade")
        CATransaction.commit()
        return true
    }
}
