import AppKit
import ColorPalette
import LoomUI

@MainActor
final class DictatorGlass: @preconcurrency LoomHostedGlass {
    let view: NSView
    private let tintOverlay: NSView?

    init(spec: LoomGlassSpec) {
        #if arch(arm64)
        if #available(macOS 26.0, *), !spec.forceBlur {
            let glass = NSGlassEffectView()
            glass.wantsLayer = true
            view = glass
            tintOverlay = nil
            return
        }
        #endif
        let effect = NSVisualEffectView()
        effect.wantsLayer = true
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        let tint = NSView()
        tint.wantsLayer = true
        tint.autoresizingMask = [.width, .height]
        effect.addSubview(tint)
        view = effect
        tintOverlay = tint
    }

    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {
        let palette = SettingsTheme.palette
        let dark = spec.appearance.map { $0 == "dark" } ?? palette.isDark
        let tint = spec.tint.flatMap(NSColor.init(cgColor:))
        let radius = max(0, min(spec.radius, min(size.width, size.height) / 2))
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let frame = CGRect(origin: .zero, size: size)

        if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
            glass.cornerRadius = radius
            let background = dark ? darkPalette.background : whitePalette.background
            glass.tintColor = tint ?? background.nsColor.withAlphaComponent(spec.tintAlpha)
        } else if let effect = view as? NSVisualEffectView {
            effect.material = dark ? .hudWindow : .titlebar
            effect.layer?.cornerRadius = radius
            effect.layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.1) : NSColor.black.withAlphaComponent(0.04)).cgColor
            effect.layer?.borderWidth = spec.border ? 0.5 : 0
            tintOverlay?.layer?.backgroundColor = tint?.cgColor
            if spec.shadow, effect.shadow == nil {
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.12)
                shadow.shadowBlurRadius = 15
                shadow.shadowOffset = .zero
                effect.shadow = shadow
            } else if !spec.shadow {
                effect.shadow = nil
            }
        }

        guard view.frame != frame else { return }
        if let transition {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = transition.duration
                context.timingFunction = transition.timingFunction
                context.allowsImplicitAnimation = true
                view.frame = frame
            }
        } else {
            view.frame = frame
        }
        tintOverlay?.frame = view.bounds
    }
}
