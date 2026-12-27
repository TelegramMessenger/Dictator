import AppKit
import LoomCore
import LoomUI

@MainActor
final class PickerLoomPanel: DictatorModalController {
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

    let selectedID: String?
    let copy: Copy
    let options: [Option]
    let loomView: LoomView
    let hostView: NSView

    private let choose: (String) -> Void

    private(set) var results: [Option] = []
    private(set) var query: String = ""
    private(set) var highlightedIndex: Int = -1
    var onDismiss: (() -> Void)?

    var isOpen: Bool { isPresented }
    override var shouldCloseAllTheSameModals: Bool { true }
    override var containerBackground: NSColor { SettingsTheme.palette.listBackground.nsColor }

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
        self.selectedID = selectedID
        self.copy = copy
        self.choose = choose

        var known = Set<String>()
        self.options = options.filter { known.insert($0.id).inserted }

        let initialSize = NSSize(width: Self.width, height: Self.panelHeight(options: self.options.count))
        let hostView = HostView(frame: NSRect(origin: .zero, size: initialSize))
        hostView.setAccessibilityLabel(title)
        hostView.wantsLayer = true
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

        super.init(frame: hostView.frame)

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

        filter("")
    }

    override func makeView() -> NSView { hostView }

    override func presentationSize(fitting availableSize: NSSize?) -> NSSize {
        NSSize(width: Self.width, height: Self.panelHeight(options: options.count, maxHeight: availableSize.map { $0.height - 120 }))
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
        DictatorModals.show(self, in: parent)
        loomView.updateNow()
        loomView.focusField(id: "picker-search")
    }

    override func viewDidDisappear(_ animated: Bool) {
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
        loomView.runtime.handle("resetResultsScroll")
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
        loomView.runtime.handle("revealHighlight")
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

    override func handleKeyEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags.isEmpty else { return super.handleKeyEvent(event) }

        switch event.keyCode {
        case 125:
            moveSelection(delta: 1)
            return true
        case 126:
            moveSelection(delta: -1)
            return true
        default:
            return super.handleKeyEvent(event)
        }
    }

    override func returnKeyAction() -> Bool {
        activateHighlighted()
    }

    override func updateTheme() {
        SettingsTheme.apply()
        loomView.update(theme: DictatorLoomTheme.context())
        loomView.updateNow()
    }

    func windowDidResignKey(_ notification: Notification) {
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
        case "close":
            close()
        default:
            break
        }
    }

}
