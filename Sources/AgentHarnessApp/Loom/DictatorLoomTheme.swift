import AppKit
import ColorPalette
import LoomCore
import LoomUI

@MainActor
enum DictatorLoomTheme {
    static func color(named name: String) -> NSColor {
        if case let .rgba(value)? = ColorRef(string: name),
           let color = NSColor(cgColor: LoomTheme.rgb(value >> 8, CGFloat(value & 0xff) / 255)) {
            return color
        }
        switch name {
        case "accent": return SettingsColors.accent
        case "violet": return SettingsColors.violet
        case "mint": return SettingsColors.mint
        case "amber": return SettingsColors.amber
        case "rose": return SettingsColors.rose
        case "gray": return .systemGray
        case "dictation": return Section.dictation.nsColor
        case "computer": return Section.computer.nsColor
        case "telegram": return Section.telegram.nsColor
        case "memory": return Section.memory.nsColor
        default: return SettingsColors.accent
        }
    }

    static func image(named name: String) -> CGImage? {
        if name == "disclosure" {
            return SettingsTheme.disclosure
        }
        if name == "google-mark" {
            return SettingsTheme.googleSignInMark
        }
        if name == "icon.searchField" || name == "icon.searchClear" {
            return SettingsTheme.searchIcon(clear: name == "icon.searchClear")
        }
        if name.hasPrefix("icon:") {
            let parts = name.split(separator: ":", maxSplits: 2).map(String.init)
            guard parts.count >= 2 else { return nil }
            let tint = parts.count >= 3 ? color(named: parts[2]) : SettingsColors.accent
            return SettingsTheme.icon(parts[1], tint)
        }
        if name.hasPrefix("mark:") {
            let parts = name.split(separator: ":", maxSplits: 2).map(String.init)
            guard parts.count >= 2 else { return nil }
            let tint = parts.count >= 3 ? color(named: parts[2]) : SettingsColors.accent
            return SettingsTheme.mark(parts[1], tint)
        }
        if name.hasPrefix("brand:") {
            let parts = name.split(separator: ":", maxSplits: 3).map(String.init)
            guard parts.count >= 3 else { return nil }
            let tint = parts.count >= 4 ? color(named: parts[3]) : SettingsColors.accent
            return SettingsTheme.brand(parts[1], parts[2], tint)
        }
        return nil
    }

    static func theme() -> LoomTheme {
        let colors = SettingsTheme.palette
        let isDark = colors.isDark
        let switchOn = SettingsTheme.monochrome ? (isDark ? NSColor(0x9a9a9a) : NSColor(0x000000)) : colors.accent.nsColor
        let accentText = SettingsTheme.monochrome ? colors.underSelectedColor.nsColor : NSColor.white
        let lightAccentText = (accentText.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1) > 0.55
        let featuredSheen = lightAccentText ? NSColor.white.withAlphaComponent(0.42) : NSColor.black.withAlphaComponent(0.2)
        let surface = colors.grayBackground

        let palette: [String: CGColor] = [
            "text": colors.text.cgColor,
            "secondary": colors.grayText.cgColor,
            "muted": colors.darkGrayText.cgColor,
            "accent": colors.accent.cgColor,
            "switchOn": switchOn.cgColor,
            "accentText": accentText.cgColor,
            "featuredSheen": featuredSheen.cgColor,
            "buttonHover": (surface.blended(withFraction: 0.07, of: colors.text) ?? surface).cgColor,
            "buttonPress": (surface.blended(withFraction: 0.14, of: colors.text) ?? surface).cgColor,
            "primaryHover": (colors.accent.nsColor.blended(withFraction: 0.12, of: accentText) ?? colors.accent.nsColor).cgColor,
            "primaryPress": (colors.accent.nsColor.blended(withFraction: 0.22, of: accentText) ?? colors.accent.nsColor).cgColor,
            "googleButtonFill": (isDark ? NSColor(red: 0.075, green: 0.075, blue: 0.078, alpha: 1) : .white).cgColor,
            "googleButtonBorder": (isDark ? NSColor(red: 0.557, green: 0.569, blue: 0.561, alpha: 1) : NSColor(red: 0.455, green: 0.467, blue: 0.459, alpha: 1)).cgColor,
            "googleButtonText": (isDark ? NSColor(white: 0.89, alpha: 1) : NSColor(white: 0.12, alpha: 1)).cgColor,
            "background": colors.background.cgColor,
            "groupedBackground": colors.listBackground.cgColor,
            "surface": surface.cgColor,
            "compactSegmentSelection": (isDark ? colors.text.withAlphaComponent(0.16) : colors.background).cgColor,
            "card": colors.background.cgColor,
            "heroBorder": colors.text.withAlphaComponent(isDark ? 0.08 : 0.06).cgColor,
            "heroStatusFill": colors.text.withAlphaComponent(isDark ? 0.09 : 0.06).cgColor,
            "separator": colors.border.cgColor,
            "track": colors.grayForeground.cgColor,
            "disabledTrack": colors.grayTransparent.cgColor,
            "overlay": NSColor.black.withAlphaComponent(isDark ? 0.55 : 0.35).cgColor,
            "red": colors.redUI.cgColor,
            "green": SettingsColors.mint.cgColor,
            "orange": SettingsColors.amber.cgColor,
            "blue": SettingsColors.accent.cgColor,
            "yellow": SettingsColors.amber.cgColor,
            "purple": SettingsColors.violet.cgColor,
            "pink": SettingsColors.rose.cgColor,
            "gray": colors.grayIcon.cgColor,
            "sidebarStatusGray": NSColor(white: 0.62, alpha: 1).cgColor,
            "teal": Section.computer.nsColor.cgColor,
            "indigo": SettingsColors.violet.cgColor,
            "meterMint": SettingsTheme.tint(SettingsColors.mint).cgColor,
            "meterViolet": SettingsTheme.tint(SettingsColors.violet).cgColor,
            "meterAmber": SettingsTheme.tint(SettingsColors.amber).cgColor,
            "meterRose": SettingsTheme.tint(SettingsColors.rose).cgColor,
            "white": NSColor.white.cgColor,
            "black": NSColor.black.cgColor,
            "clear": NSColor.clear.cgColor
        ]

        let fonts: [String: (CGFloat, String)] = [
            "largeTitle": (26, "bold"),
            "title": (22, "bold"),
            "title2": (18, "bold"),
            "headline": (15, "medium"),
            "body": (13, "regular"),
            "callout": (11.5, "regular"),
            "subheadline": (12.5, "medium"),
            "caption": (13, "medium"),
            "footnote": (12, "regular")
        ]

        var result = LoomTheme(colors: palette, fontSizes: fonts, isDark: isDark, images: { name in
            MainActor.assumeIsolated {
                DictatorLoomTheme.image(named: name)
            }
        })
        result.imageScale = SettingsTheme.backingScale
        result.compactSegmentStyle = LoomCompactSegmentStyle(
            height: 26, fontSize: 12, minimumSlotWidth: 62, titleInset: 11, selectionInset: 2, springDuration: 0.35,
            track: .token("surface"), selection: .token("compactSegmentSelection"), inactiveText: .token("secondary"),
            rightToLeft: SettingsTheme.isRTL
        )
        return result
    }

    static func context() -> LoomUIContext {
        var context = LoomUIContext(
            theme: theme(),
            localize: { key in
                L10n.tr(key)
            },
            nativeControls: [.textField, .progress, .slider],
            makeNativeControl: { element, changed in
                switch element.kind {
                case .textField:
                    return DictatorNativeTextField(secure: element.style.secure, changed: changed)
                case .progress:
                    return DictatorGrainProgressView()
                case .slider:
                    return DictatorNativeSlider(changed: changed)
                default:
                    return nil
                }
            }
        )
        context.makeGlass = { spec in
            MainActor.assumeIsolated { DictatorGlass(spec: spec) }
        }
        return context
    }
}

private final class DictatorNativeSlider: NSSlider, LoomInputReceiver {
    private let changed: (Value) -> Void

    var view: NSView { self }
    var followsAncestorOpacity: Bool { true }
    var followsAncestorMotion: Bool { true }

    init(changed: @escaping (Value) -> Void) {
        self.changed = changed
        super.init(frame: .zero)
        wantsLayer = true
        controlSize = .small
        isContinuous = true
        target = self
        action = #selector(valueChanged)
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateInput(_ element: any LoomInputSlot, theme: LoomTheme, animated: Bool) {
        let style = element.input
        minValue = style.minValue
        maxValue = style.maxValue
        if doubleValue != style.value { doubleValue = style.value }
        isEnabled = !style.disabled
        if let tint = NSColor(cgColor: theme.color(style.tint, default: "accent")) {
            trackFillColor = SettingsTheme.tint(tint)
        }
        appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        setAccessibilityLabel(style.accessibilityLabel)
        setAccessibilityValueDescription(style.accessibilityValue.asString)
    }

    @objc private func valueChanged() {
        guard isEnabled else { return }
        changed(.double(doubleValue))
    }
}

@MainActor
struct DictatorLoomMenuItem {
    let title: String
    let selected: Bool
    let destructive: Bool
    let enabled: Bool
    let separatorBefore: Bool
    let action: @MainActor () -> Void

    init(
        _ title: String,
        selected: Bool = false,
        destructive: Bool = false,
        enabled: Bool = true,
        separatorBefore: Bool = false,
        action: @escaping @MainActor () -> Void
    ) {
        self.title = title
        self.selected = selected
        self.destructive = destructive
        self.enabled = enabled
        self.separatorBefore = separatorBefore
        self.action = action
    }
}

private final class DictatorMenuActionTarget: NSObject {
    private let handler: @MainActor () -> Void

    init(_ handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }

    @objc func invoke(_ sender: Any?) {
        MainActor.assumeIsolated {
            handler()
        }
    }
}

@MainActor
enum DictatorLoomMenu {
    private static weak var activeMenu: NSMenu?

    static func closeAll() {
        activeMenu?.cancelTracking()
        activeMenu = nil
    }

    static func present(items: [DictatorLoomMenuItem]) {
        closeAll()
        let menu = NSMenu()
        menu.autoenablesItems = false
        var targets: [DictatorMenuActionTarget] = []
        var selectedItem: NSMenuItem?
        for entry in items {
            if entry.separatorBefore && !menu.items.isEmpty {
                menu.addItem(.separator())
            }
            let target = DictatorMenuActionTarget(entry.action)
            targets.append(target)
            let item = NSMenuItem(title: entry.title, action: #selector(DictatorMenuActionTarget.invoke(_:)), keyEquivalent: "")
            item.target = target
            item.isEnabled = entry.enabled
            item.state = entry.selected ? .on : .off
            if entry.destructive {
                let color = entry.enabled ? SettingsTheme.palette.redUI : SettingsTheme.palette.redUI.withAlphaComponent(0.45)
                item.attributedTitle = NSAttributedString(
                    string: entry.title,
                    attributes: [.foregroundColor: color, .font: NSFont.menuFont(ofSize: 0)]
                )
            }
            if entry.selected {
                selectedItem = item
            }
            menu.addItem(item)
        }
        activeMenu = menu
        defer {
            if activeMenu === menu {
                activeMenu = nil
            }
        }
        withExtendedLifetime(targets) {
            if let event = NSApp?.currentEvent,
               event.type == .leftMouseDown || event.type == .leftMouseUp || event.type == .rightMouseDown || event.type == .rightMouseUp,
               let view = event.window?.contentView ?? NSApp?.keyWindow?.contentView {
                NSMenu.popUpContextMenu(menu, with: event, for: view)
            } else {
                menu.popUp(positioning: selectedItem, at: NSEvent.mouseLocation, in: nil)
            }
        }
    }
}

@MainActor
final class DictatorLogScrollView: NSView {
    private let scroll = NSScrollView()
    private let textView = NSTextView()
    private var lastText = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true

        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.autoresizingMask = [.width, .height]

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        scroll.documentView = textView
        addSubview(scroll)
        applyTheme()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
    }

    func applyTheme() {
        let colors = SettingsTheme.palette
        layer?.backgroundColor = colors.background.cgColor
        scroll.appearance = NSAppearance(named: colors.isDark ? .darkAqua : .aqua)
        textView.textColor = colors.text.nsColor
    }

    func update(_ text: String) {
        applyTheme()
        guard text != lastText else { return }
        let atBottom = scroll.documentVisibleRect.maxY >= (scroll.documentView?.bounds.maxY ?? 0) - 24
        lastText = text
        textView.string = text
        if atBottom {
            textView.scrollToEndOfDocument(nil)
        }
    }
}

final class DictatorNativeTextField: NSObject, LoomSecretInput, LoomInputReceiver, NSTextFieldDelegate {
    private let field: NSTextField
    private let changed: (Value) -> Void
    private var limit: Int = 0
    private var isMultiline = false
    private var lastEmittedText: String?
    var onSubmit: ((String) -> Void)?

    var view: NSView { field }
    var responder: NSResponder? { field }
    var secretText: String { field.stringValue }

    init(secure: Bool, changed: @escaping (Value) -> Void) {
        self.field = secure ? NSSecureTextField() : NSTextField()
        self.changed = changed
        super.init()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
    }

    static func isMultiline(_ element: any LoomInputSlot) -> Bool {
        element.isTextField && element.input.lineLimit >= 2 && !element.input.secure
    }

    static func insertsNewline(_ selector: Selector, modifiers: NSEvent.ModifierFlags) -> Bool {
        if selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) || selector == #selector(NSResponder.insertLineBreak(_:)) {
            return true
        }
        return selector == #selector(NSResponder.insertNewline(_:)) && !modifiers.intersection([.shift, .option]).isEmpty
    }

    func updateInput(_ element: any LoomInputSlot, theme: LoomTheme, animated: Bool) {
        limit = element.input.limit
        let multiline = Self.isMultiline(element)
        if multiline != isMultiline {
            isMultiline = multiline
            field.cell?.usesSingleLineMode = !multiline
            field.cell?.isScrollable = !multiline
            field.cell?.wraps = multiline
            field.lineBreakMode = multiline ? .byWordWrapping : .byClipping
        }
        field.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        let font = theme.font(element.effectiveFont)
        field.font = font
        field.textColor = NSColor(cgColor: theme.color(element.effectiveForeground, default: "text"))
        let placeholderColor = NSColor(cgColor: theme.color(nil, default: "secondary")) ?? .secondaryLabelColor
        let placeholder = NSAttributedString(
            string: element.input.placeholder,
            attributes: [.font: font, .foregroundColor: placeholderColor]
        )
        if field.placeholderAttributedString != placeholder {
            field.placeholderAttributedString = placeholder
        }
        field.isEnabled = !element.input.disabled
        field.setAccessibilityLabel(element.input.accessibilityLabel.isEmpty ? element.input.placeholder : element.input.accessibilityLabel)
        guard element.input.secretField.isEmpty else { return }
        let incoming = element.input.text
        if incoming == lastEmittedText {
            lastEmittedText = nil
            return
        }
        lastEmittedText = nil
        if field.stringValue != incoming {
            setSecretText(incoming)
        }
    }

    func setSecretText(_ text: String) {
        if let editor = field.currentEditor() as? NSTextView {
            editor.string = text
        }
        field.stringValue = text
    }

    func submitSecretText() {
        onSubmit?(secretText)
    }

    func shake() {
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = [0, -6, 6, -4, 4, -2, 2, 0]
        animation.duration = 0.3
        field.wantsLayer = true
        field.layer?.add(animation, forKey: "shake")
    }

    func controlTextDidChange(_ obj: Notification) {
        var text = field.stringValue
        if limit > 0, text.count > limit {
            text = String(text.prefix(limit))
            field.stringValue = text
        }
        lastEmittedText = text
        changed(.string(text))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if isMultiline, Self.insertsNewline(commandSelector, modifiers: NSApp.currentEvent?.modifierFlags ?? []) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onSubmit?(field.stringValue)
            return true
        }
        return false
    }
}
