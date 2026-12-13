import AppKit
import HarnessCore
import LoomCore
import LoomUI
import NeuralActivityViews

private final class StatusPanelMediaControl: LoomNativeControl {
    let view: NSView

    init(view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

@MainActor
final class StatusPanelBrainView: NSView {
    private static let mindSide: CGFloat = 58
    private static let iconFrame = NSMakeRect(12, 12, 44, 44)

    let iconView = NSImageView(frame: StatusPanelBrainView.iconFrame)
    private(set) var mind: ChatNeuralActivityView?

    private var hasState = false
    private var ready = false
    private var busy = false
    private var working = false
    var motionEnabledOverride: Bool?

    var motionEnabled: Bool {
        motionEnabledOverride ?? SettingsMotion.enabled
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect = NSMakeRect(0, 0, 68, 68)) {
        super.init(frame: frameRect)
        wantsLayer = true
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.setAccessibilityElement(false)
        addSubview(iconView)
        updateFallbackIcon()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        iconView.frame = Self.iconFrame
        mind?.frame = bounds
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncMind(animated: false)
    }

    override func mouseDown(with event: NSEvent) {
        if let mind {
            mind.excite()
        } else {
            super.mouseDown(with: event)
        }
    }

    func update(ready: Bool, busy: Bool, working: Bool, animated: Bool) {
        let first = !hasState
        let woke = animated && !first && ready && !self.ready
        let stirred = animated && !first && working && !self.working
        hasState = true
        self.ready = ready
        self.busy = busy
        self.working = working
        updateFallbackIcon()
        syncMind(animated: animated && !first)
        if woke {
            mind?.excite()
            popMind()
        } else if stirred {
            mind?.excite()
        }
    }

    func updateTheme() {
        updateFallbackIcon()
        mind?.color = Self.mindColor()
    }

    private func updateFallbackIcon() {
        if let cgImage = SettingsTheme.appIcon {
            iconView.image = NSImage(cgImage: cgImage, size: NSSize(width: 44, height: 44))
        } else {
            iconView.image = NSApp?.applicationIconImage
        }
    }

    private static func mindColor() -> NSColor {
        let theme = DictatorLoomTheme.theme()
        let key = SettingsTheme.monochrome ? "text" : "accent"
        return NSColor(cgColor: theme.color(nil, default: key)) ?? .labelColor
    }

    private func syncMind(animated: Bool) {
        guard motionEnabled, window != nil, hasState else {
            mind?.removeFromSuperview()
            mind = nil
            iconView.isHidden = false
            return
        }
        iconView.isHidden = true
        let fresh = mind == nil
        let targetFrame = bounds.isEmpty ? NSMakeRect(0, 0, 68, 68) : bounds
        let view = mind ?? ChatNeuralActivityView(frame: targetFrame)
        view.color = Self.mindColor()
        view.isQuiet = !(working || busy)
        if fresh {
            view.cloudSide = Self.mindSide
            addSubview(view, positioned: .below, relativeTo: iconView)
            mind = view
        }
        let level: Float = ready ? 1 : busy ? 0.72 : 0.42
        guard let layer = view.layer, fresh || layer.opacity != level else { return }
        if animated, !fresh {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
            fade.toValue = level
            fade.duration = 0.5
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "level")
        }
        layer.opacity = level
    }

    private func popMind() {
        guard motionEnabled, let layer = mind?.layer else { return }
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = 1.12
        spring.toValue = 1.0
        spring.mass = 1
        spring.stiffness = 260
        spring.damping = 14
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "pop")
    }
}

@MainActor
final class StatusPanelLoomView: NSView {
    static let width: CGFloat = 320
    static let pad: CGFloat = 12
    static let headerHeight: CGFloat = 72
    static let tileHeight: CGFloat = 54
    static let rowHeight: CGFloat = 36

    let loomView: LoomView
    let brainView: StatusPanelBrainView

    private(set) var model: StatusPanelModel?
    private(set) var selectedIndex: Int = -1
    private let controlPress = DictatorControlPress()
    private var flatCommands: [StatusPanelCommand] = []
    private var lastShape: (Int, [Int])?
    private var commandIcons: [String: (symbol: String, color: NSColor)] = [:]
    private var rasterizedIcons: [String: CGImage] = [:]

    var activate: ((StatusPanelCommand) -> Void)?
    var visit: ((StatusPanelStat) -> Void)?
    var onDismiss: (() -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect = NSMakeRect(0, 0, 320, 300)) {
        let brainView = StatusPanelBrainView(frame: NSMakeRect(0, 0, 68, 68))
        self.brainView = brainView

        let document = try! DictatorLoomCatalog.document(id: "status_panel")
        let initialContext = DictatorLoomTheme.context()
        self.loomView = LoomView(
            document: document,
            context: initialContext,
            initialState: [:],
            frame: NSRect(origin: .zero, size: frameRect.size),
            media: { [weak brainView] element, _ in
                MainActor.assumeIsolated {
                    guard element.style.image == "status-brain", let brainView else { return nil }
                    return StatusPanelMediaControl(view: brainView)
                }
            },
            trust: .app
        )

        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1

        loomView.autoresizingMask = [.width, .height]
        loomView.onEmit = { [weak self] event, args in
            MainActor.assumeIsolated {
                self?.handle(event: event, args: args)
            }
        }
        addSubview(loomView)

        updateTheme()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        loomView.frame = bounds
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        rasterizedIcons.removeAll()
        updateTheme()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        loomView.runtime.set("motionEnabled", .bool(playsMotion))
        loomView.updateNow()
    }

    private var playsMotion: Bool {
        window != nil && SettingsMotion.enabled
    }

    static func height(for model: StatusPanelModel) -> CGFloat {
        var total = headerHeight
        if !model.stats.isEmpty {
            total += tileHeight + 10
        }
        for (index, group) in model.groups.enumerated() {
            if index > 0 {
                total += 8
            }
            total += CGFloat(group.count) * rowHeight + 8
        }
        total += pad
        return total
    }

    @discardableResult
    func update(_ model: StatusPanelModel, animated: Bool = false) -> CGFloat {
        self.model = model
        let nextShape = (model.stats.count, model.groups.map(\.count))
        if let lastShape, lastShape.0 != nextShape.0 || lastShape.1 != nextShape.1 {
            selectedIndex = -1
        }
        lastShape = nextShape

        flatCommands = model.groups.flatMap { $0 }
        commandIcons.removeAll(keepingCapacity: true)

        let tileWidth = Self.tileWidth(forCount: model.stats.count)
        let statValues: [Value] = model.stats.enumerated().map { index, stat in
            .record([
                "id": .string("stat-\(index)"),
                "index": .int(index),
                "value": .string(stat.value),
                "valueSize": .double(Double(Self.statValueFontSize(for: stat.value, width: tileWidth))),
                "caption": .string(stat.caption),
                "accessibilityLabel": .string("\(stat.caption): \(stat.value)")
            ])
        }

        var nextFlatIndex = model.stats.count
        var nextCommandIndex = 0
        let groupValues: [Value] = model.groups.enumerated().map { groupIndex, group in
            let itemValues: [Value] = group.map { command in
                let flatIndex = nextFlatIndex
                let commandIndex = nextCommandIndex
                nextFlatIndex += 1
                nextCommandIndex += 1
                let hex = Self.hexString(for: command.color)
                let iconKey = "status-cmd:\(command.symbol):\(hex)"
                commandIcons[iconKey] = (symbol: command.symbol, color: command.color)
                return .record([
                    "id": .string("\(command.role.rawValue)-\(commandIndex)"),
                    "role": .string(command.role.rawValue),
                    "flatIndex": .int(flatIndex),
                    "commandIndex": .int(commandIndex),
                    "icon": .string(iconKey),
                    "title": .string(command.title),
                    "shortcut": .string(command.shortcut ?? ""),
                    "enabled": .bool(command.enabled)
                ])
            }
            return .record([
                "id": .string("group-\(groupIndex)"),
                "items": .list(itemValues)
            ])
        }

        let headerLabel = L10n.tr(
            "statusPanel.dictator",
            L10n.argument(model.status),
            L10n.argument(model.detail)
        )

        loomView.runtime.set("status", .string(model.status))
        loomView.runtime.set("detail", .string(model.detail))
        loomView.runtime.set("statusColor", .string(Self.hexString(for: model.color)))
        loomView.runtime.set("busy", .bool(model.busy))
        loomView.runtime.set("ready", .bool(model.ready))
        loomView.runtime.set("working", .bool(model.working))
        loomView.runtime.set("motionEnabled", .bool(playsMotion))
        loomView.runtime.set("headerLabel", .string(headerLabel))
        loomView.runtime.set("stats", .list(statValues))
        loomView.runtime.set("tileWidth", .double(Double(tileWidth)))
        loomView.runtime.set("groups", .list(groupValues))
        loomView.runtime.set("selectedIndex", .int(selectedIndex))
        loomView.runtime.set("hoveredIndex", .int(-1))

        brainView.update(ready: model.ready, busy: model.busy, working: model.working, animated: animated)
        applyBorderColor()
        loomView.updateNow()

        return Self.height(for: model)
    }

    func select(delta: Int) {
        guard let model, delta != 0 else { return }
        let tileCount = model.stats.count
        let total = tileCount + flatCommands.count
        guard total > 0 else { return }

        var index = selectedIndex >= 0 ? selectedIndex : (delta > 0 ? tileCount - 1 : 0)
        for _ in 0..<total {
            index = ((index + delta) % total + total) % total
            if isSelectable(flatIndex: index, tileCount: tileCount) {
                selectedIndex = index
                loomView.runtime.set("selectedIndex", .int(index))
                loomView.runtime.set("hoveredIndex", .int(-1))
                loomView.updateNow()
                return
            }
        }
    }

    @discardableResult
    func activateSelected() -> Bool {
        guard let model, selectedIndex >= 0 else { return false }
        let tileCount = model.stats.count
        if selectedIndex < tileCount {
            visit?(model.stats[selectedIndex])
            return true
        }
        let commandIndex = selectedIndex - tileCount
        guard commandIndex >= 0, commandIndex < flatCommands.count else { return false }
        let command = flatCommands[commandIndex]
        guard command.enabled else { return false }
        invoke(command)
        return true
    }

    func release(at point: NSPoint) -> Bool {
        guard let model else { return false }
        let local = window != nil ? convert(point, from: nil) : point
        guard bounds.contains(local) else { return false }

        if local.y < Self.headerHeight {
            return false
        }

        if !model.stats.isEmpty {
            let tileTop = Self.headerHeight
            if local.y >= tileTop && local.y < tileTop + Self.tileHeight {
                let gap: CGFloat = 8
                let side = Self.tileWidth(forCount: model.stats.count)
                for (index, stat) in model.stats.enumerated() {
                    let minX = Self.pad + CGFloat(index) * (side + gap)
                    if local.x >= minX && local.x < minX + side {
                        visit?(stat)
                        return true
                    }
                }
                return false
            }
        }

        var top = Self.headerHeight + (model.stats.isEmpty ? 0 : Self.tileHeight + 10)
        for (groupIndex, group) in model.groups.enumerated() {
            if groupIndex > 0 {
                top += 8
            }
            let cardMinX = Self.pad + 4
            let cardMaxX = Self.width - Self.pad - 4
            for (rowIndex, command) in group.enumerated() {
                let rowMinY = top + 4 + CGFloat(rowIndex) * Self.rowHeight
                let rowMaxY = rowMinY + Self.rowHeight
                if local.x >= cardMinX && local.x < cardMaxX && local.y >= rowMinY && local.y < rowMaxY {
                    guard command.enabled else { return false }
                    invoke(command)
                    return true
                }
            }
            top += CGFloat(group.count) * Self.rowHeight + 8
        }
        return false
    }

    func updateTheme() {
        rasterizedIcons.removeAll()
        loomView.update(theme: makeContext())
        applyBorderColor()
        brainView.updateTheme()
    }

    private func handle(event: String, args: [Value]) {
        switch event {
        case "controlPress":
            controlPress.handle(args, in: loomView)
        case "selectStat":
            guard let model, case let .int(index)? = args.first, index >= 0, index < model.stats.count else { return }
            visit?(model.stats[index])
        case "selectCommand":
            guard case let .int(index)? = args.first, index >= 0, index < flatCommands.count else { return }
            let command = flatCommands[index]
            guard command.enabled else { return }
            invoke(command)
        case "clearSelection":
            selectedIndex = -1
        case "dismiss":
            onDismiss?()
        default:
            break
        }
    }

    private func invoke(_ command: StatusPanelCommand) {
        if let activate {
            activate(command)
        } else {
            command.run()
        }
    }

    private func isSelectable(flatIndex: Int, tileCount: Int) -> Bool {
        if flatIndex < tileCount {
            return true
        }
        let commandIndex = flatIndex - tileCount
        guard commandIndex >= 0, commandIndex < flatCommands.count else { return false }
        return flatCommands[commandIndex].enabled
    }

    private func makeContext() -> LoomUIContext {
        var context = DictatorLoomTheme.context()
        let baseImages = context.theme.images
        context.theme.images = { [weak self] name in
            if name.hasPrefix("status-cmd:") {
                return MainActor.assumeIsolated {
                    self?.resolveCommandIcon(named: name)
                }
            }
            return baseImages?(name)
        }
        return context
    }

    private func resolveCommandIcon(named key: String) -> CGImage? {
        if let cached = rasterizedIcons[key] {
            return cached
        }
        guard let spec = commandIcons[key] else { return nil }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard let image = Self.symbolIcon(symbol: spec.symbol, color: spec.color, scale: scale) else {
            return nil
        }
        rasterizedIcons[key] = image
        return image
    }

    private func applyBorderColor() {
        let theme = DictatorLoomTheme.theme()
        let text = NSColor(cgColor: theme.color(nil, default: "text")) ?? .labelColor
        layer?.borderColor = text.withAlphaComponent(theme.isDark ? 0.12 : 0.08).cgColor
    }

    private static func tileWidth(forCount count: Int) -> CGFloat {
        guard count > 0 else { return width - pad * 2 }
        let gap: CGFloat = 8
        return floor((width - pad * 2 - gap * CGFloat(max(0, count - 1))) / CGFloat(count))
    }

    private static func statValueFontSize(for value: String, width: CGFloat) -> CGFloat {
        let available = max(24, width - 8)
        for size in [16, 14, 12.5, 11] as [CGFloat] {
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
            let measured = (value as NSString).size(withAttributes: [.font: font]).width
            if measured <= available {
                return size
            }
        }
        return 11
    }

    private static func hexString(for color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) ?? color.usingColorSpace(.deviceRGB) else {
            return "#8e8e93"
        }
        let r = Int(round(max(0, min(1, rgb.redComponent)) * 255))
        let g = Int(round(max(0, min(1, rgb.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, rgb.blueComponent)) * 255))
        let a = Int(round(max(0, min(1, rgb.alphaComponent)) * 255))
        if a < 255 {
            return String(format: "#%02x%02x%02x%02x", r, g, b, a)
        }
        return String(format: "#%02x%02x%02x", r, g, b)
    }

    private static func symbolIcon(symbol: String, color: NSColor, scale: CGFloat) -> CGImage? {
        SettingsTheme.icon(symbol, color, scale: scale)
    }
}
