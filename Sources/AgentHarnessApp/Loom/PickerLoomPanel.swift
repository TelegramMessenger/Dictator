import AppKit
import LoomCore
import LoomUI

private final class PickerPanelWindow: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if onKeyEvent?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKeyEvent?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

@MainActor
final class PickerLoomPanel: NSObject, NSWindowDelegate {
    static let rowHeight: CGFloat = 44
    static let headerHeight: CGFloat = 56
    static let searchHeight: CGFloat = 44
    static let sideInset: CGFloat = 20
    static let width: CGFloat = 400

    struct Option: Hashable {
        let id: String
        let title: String
        var subtitle: String = ""
        var badge: String = ""

        init(id: String, title: String, subtitle: String = "", badge: String = "") {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.badge = badge
        }
    }

    struct Copy: Equatable {
        let searchPlaceholder: String
        let emptyTitle: String
        let emptySubtitle: String

        init(searchPlaceholder: String, emptyTitle: String, emptySubtitle: String) {
            self.searchPlaceholder = searchPlaceholder
            self.emptyTitle = emptyTitle
            self.emptySubtitle = emptySubtitle
        }
    }

    private final class HostView: NSView {
        var onAppearanceChange: (() -> Void)?

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            onAppearanceChange?()
        }
    }

    private static var activePanels: [PickerLoomPanel] = []

    static func hasOpenPanel(in parent: NSWindow?) -> Bool {
        activePanels.removeAll { !$0.isOpen }
        guard let parent else {
            return !activePanels.isEmpty
        }
        return activePanels.contains { $0.parentWindow === parent }
    }

    static func closeAll(in parent: NSWindow?) {
        activePanels.removeAll { !$0.isOpen }
        let targets = parent.map { window in activePanels.filter { $0.parentWindow === window } } ?? activePanels
        for picker in targets.reversed() {
            picker.close()
        }
    }

    static func updateThemeAll() {
        activePanels.removeAll { !$0.isOpen }
        for picker in activePanels {
            picker.updateTheme()
        }
    }

    let pickerTitle: String
    let selectedID: String?
    let copy: Copy
    let options: [Option]
    let loomView: LoomView
    let hostView: NSView

    private let choose: (String) -> Void
    private(set) var panel: NSPanel?
    private weak var parentWindow: NSWindow?
    nonisolated(unsafe) private var keyMonitor: Any?
    private var presentedAsSheet = false

    private(set) var results: [Option] = []
    private(set) var query: String = ""
    private(set) var highlightedIndex: Int = -1
    var onDismiss: (() -> Void)?

    var isOpen: Bool {
        panel != nil
    }

    static func height(options: Int) -> CGFloat {
        let rows = options > 8 ? 8.5 : CGFloat(max(3, options))
        return rows * rowHeight + searchHeight + (options > 8 ? 0 : sideInset)
    }

    static func panelHeight(options: Int, maxHeight: CGFloat? = nil) -> CGFloat {
        let natural = headerHeight + height(options: options)
        guard let maxHeight else { return natural }
        let least = headerHeight + rowHeight * 3 + searchHeight
        return min(natural, max(least, maxHeight))
    }

    static func optionKey(for id: String) -> String {
        id.isEmpty ? "__empty__" : id
    }

    init(
        title: String,
        options: [Option],
        selectedID: String?,
        copy: Copy,
        choose: @escaping (String) -> Void
    ) {
        self.pickerTitle = title
        self.selectedID = selectedID
        self.copy = copy
        self.choose = choose

        var known = Set<String>()
        self.options = options.filter { known.insert($0.id).inserted }

        let initialSize = NSSize(width: Self.width, height: Self.panelHeight(options: self.options.count))
        let hostView = HostView(frame: NSRect(origin: .zero, size: initialSize))
        hostView.wantsLayer = true
        hostView.layer?.cornerRadius = 14
        hostView.layer?.cornerCurve = .continuous
        hostView.layer?.masksToBounds = true
        hostView.layer?.borderWidth = 1
        self.hostView = hostView

        let document = try! DictatorLoomCatalog.document(id: "picker")
        let context = DictatorLoomTheme.context()
        self.loomView = LoomView(
            document: document,
            context: context,
            initialState: [
                "title": .string(title),
                "query": .string(""),
                "searchPlaceholder": .string(copy.searchPlaceholder),
                "emptyTitle": .string(copy.emptyTitle),
                "emptySubtitle": .string(copy.emptySubtitle),
                "closeLabel": .string(L10n.tr("settingsAbout.close")),
                "selectedID": .string(selectedID ?? ""),
                "highlightedIndex": .int(-1),
                "hoveredIndex": .int(-1),
                "hasBottomInset": .bool(self.options.count <= 8),
                "options": .list([])
            ],
            frame: hostView.bounds,
            trust: .app
        )

        super.init()

        hostView.onAppearanceChange = { [weak self] in
            self?.updateTheme()
        }

        loomView.autoresizingMask = [.width, .height]
        loomView.onEmit = { [weak self] event, args in
            MainActor.assumeIsolated {
                self?.handle(event: event, args: args)
            }
        }
        hostView.addSubview(loomView)

        applyBorderColor()
        filter("")
    }

    deinit {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    @discardableResult
    static func present(
        title: String,
        options: [Option],
        selectedID: String?,
        copy: Copy,
        in parent: NSWindow? = nil,
        choose: @escaping (String) -> Void
    ) -> PickerLoomPanel {
        let picker = PickerLoomPanel(
            title: title,
            options: options,
            selectedID: selectedID,
            copy: copy,
            choose: choose
        )
        picker.present(in: parent)
        return picker
    }

    func present(in parent: NSWindow? = nil) {
        close()

        let maxHeight: CGFloat? = parent.map { max(Self.headerHeight + Self.rowHeight * 3 + Self.searchHeight, $0.frame.height - 64) }
        let panelHeight = Self.panelHeight(options: options.count, maxHeight: maxHeight)
        let size = NSSize(width: Self.width, height: panelHeight)
        hostView.frame = NSRect(origin: .zero, size: size)
        loomView.frame = hostView.bounds

        let origin: NSPoint
        if let parent {
            origin = NSPoint(
                x: round(parent.frame.midX - size.width / 2),
                y: round(parent.frame.midY - size.height / 2)
            )
        } else if let screen = NSScreen.main?.visibleFrame {
            origin = NSPoint(
                x: round(screen.midX - size.width / 2),
                y: round(screen.midY - size.height / 2)
            )
        } else {
            origin = .zero
        }

        let window = PickerPanelWindow(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = hostView
        window.setAccessibilityLabel(pickerTitle)
        window.onKeyEvent = { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleKeyEvent(event) ?? false
            }
        }
        window.onCancel = { [weak self] in
            MainActor.assumeIsolated {
                self?.close()
            }
        }

        panel = window
        parentWindow = parent
        if !Self.activePanels.contains(where: { $0 === self }) {
            Self.activePanels.append(self)
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, event.window === panel else {
                    return event
                }
                return self.handleKeyEvent(event) ? nil : event
            }
        }

        loomView.updateNow()

        if let parent, parent.attachedSheet == nil {
            presentedAsSheet = true
            parent.beginSheet(window) { _ in }
        } else {
            presentedAsSheet = false
            window.makeKeyAndOrderFront(nil)
        }

        focusSearchField()
    }

    func close() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }

        guard let window = panel else { return }
        panel = nil
        window.delegate = nil
        if let pickerWindow = window as? PickerPanelWindow {
            pickerWindow.onKeyEvent = nil
            pickerWindow.onCancel = nil
        }

        let parent = parentWindow
        let wasSheet = presentedAsSheet
        parentWindow = nil
        presentedAsSheet = false

        if wasSheet, let parent {
            parent.endSheet(window)
        }
        window.orderOut(nil)

        Self.activePanels.removeAll { $0 === self }
        onDismiss?()
    }

    func filter(_ text: String) {
        query = text
        let terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
        results = terms.isEmpty ? options : options.filter { option in
            terms.allSatisfy { needle in
                option.title.localizedStandardContains(needle)
                    || (option.id.compare(option.title, options: .literal) != .orderedSame && option.id.localizedStandardContains(needle))
                    || (!option.subtitle.isEmpty && option.subtitle.localizedStandardContains(needle))
            }
        }

        if results.isEmpty {
            highlightedIndex = -1
        } else if terms.isEmpty, let selectedID, let selectedIdx = results.firstIndex(where: { $0.id == selectedID }) {
            highlightedIndex = selectedIdx
        } else {
            highlightedIndex = 0
        }

        let optionValues: [Value] = results.map { option in
            .record([
                "key": .string(Self.optionKey(for: option.id)),
                "id": .string(option.id),
                "title": .string(option.title),
                "subtitle": .string(option.subtitle),
                "badge": .string(option.badge),
                "selected": .bool(option.id == selectedID)
            ])
        }

        if loomView.runtime.value(of: "query") != .string(text) {
            loomView.runtime.set("query", .string(text))
        }
        loomView.runtime.set("options", .list(optionValues))
        loomView.runtime.set("highlightedIndex", .int(highlightedIndex))
        loomView.runtime.set("hoveredIndex", .int(-1))
        loomView.runtime.set("hasBottomInset", .bool(options.count <= 8))
        loomView.updateNow()
    }

    func moveSelection(delta: Int) {
        guard !results.isEmpty, delta != 0 else { return }
        let count = results.count
        if highlightedIndex < 0 {
            highlightedIndex = delta > 0 ? 0 : count - 1
        } else {
            highlightedIndex = ((highlightedIndex + delta) % count + count) % count
        }
        loomView.runtime.set("highlightedIndex", .int(highlightedIndex))
        loomView.runtime.set("hoveredIndex", .int(-1))
        loomView.updateNow()
    }

    @discardableResult
    func activateHighlighted() -> Bool {
        guard !results.isEmpty else { return false }
        let index: Int
        if highlightedIndex >= 0 && highlightedIndex < results.count {
            index = highlightedIndex
        } else if results.count == 1 {
            index = 0
        } else {
            return false
        }
        select(id: results[index].id)
        return true
    }

    func select(id: String) {
        guard let option = options.first(where: { $0.id == id }) else { return }
        close()
        if option.id != selectedID {
            choose(option.id)
        }
    }

    func handleKeyEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            let typed = [event.charactersIgnoringModifiers, event.characters].compactMap { $0?.lowercased() }
            if typed.contains("w") {
                close()
                return true
            }
            return false
        }

        switch event.keyCode {
        case 53: // Escape
            close()
            return true
        case 125: // Down arrow
            moveSelection(delta: 1)
            return true
        case 126: // Up arrow
            moveSelection(delta: -1)
            return true
        case 36, 76: // Return / Enter
            return activateHighlighted()
        default:
            return false
        }
    }

    func updateTheme() {
        SettingsTheme.apply()
        loomView.update(theme: DictatorLoomTheme.context())
        loomView.updateNow()
        applyBorderColor()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let panel, notification.object as? NSWindow === panel, !presentedAsSheet else { return }
        close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel, notification.object as? NSWindow === panel else { return }
        close()
    }

    private func handle(event: String, args: [Value]) {
        switch event {
        case "search":
            if case let .string(text)? = args.first {
                filter(text)
            }
        case "select":
            if case let .string(id)? = args.first {
                select(id: id)
            }
        case "submit":
            _ = activateHighlighted()
        case "close":
            close()
        default:
            break
        }
    }

    private func applyBorderColor() {
        let theme = DictatorLoomTheme.theme()
        let text = NSColor(cgColor: theme.color(nil, default: "text")) ?? .labelColor
        hostView.layer?.borderColor = text.withAlphaComponent(theme.isDark ? 0.14 : 0.1).cgColor
    }

    private func focusSearchField() {
        guard let panel else { return }
        if let field = Self.findTextField(in: loomView) {
            panel.makeFirstResponder(field)
        }
    }

    private static func findTextField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable {
            return field
        }
        for child in view.subviews {
            if let found = findTextField(in: child) {
                return found
            }
        }
        return nil
    }
}
