import AppKit
import HarnessCore
import LoomCore
import LoomUI

@MainActor
final class SettingsSidebarLoomView: NSView {
    static let width: CGFloat = 220

    struct SectionItem: Equatable {
        let section: Section
        var title: String
        var icon: String
        var badge: Int
        var selected: Bool

        init(
            section: Section,
            title: String? = nil,
            icon: String? = nil,
            badge: Int = 0,
            selected: Bool = false
        ) {
            self.section = section
            self.title = title ?? section.title
            self.icon = icon ?? SettingsSidebarLoomView.iconName(for: section, selected: selected)
            self.badge = badge
            self.selected = selected
        }
    }

    struct Group: Equatable {
        let id: String
        var title: String
        var items: [SectionItem]

        init(id: String, title: String = "", items: [SectionItem]) {
            self.id = id
            self.title = title
            self.items = items
        }
    }

    struct SearchResult: Equatable {
        let id: String
        let section: Section
        var focus: String?
        var icon: String
        var title: String
        var subtitle: String

        init(
            id: String,
            section: Section,
            focus: String? = nil,
            icon: String? = nil,
            title: String,
            subtitle: String = ""
        ) {
            self.id = id
            self.section = section
            self.focus = focus
            self.icon = icon ?? SettingsSidebarLoomView.iconName(for: section, selected: false)
            self.title = title
            self.subtitle = subtitle
        }

        init(_ search: SettingsSearch) {
            self.init(
                id: search.id,
                section: search.section,
                focus: search.focus,
                icon: SettingsSidebarLoomView.iconName(for: search.section, selected: false),
                title: search.title,
                subtitle: search.title == search.section.title ? "" : search.section.title
            )
        }
    }

    struct Status: Equatable {
        var title: String
        var subtitle: String
        var colorKind: String
        var symbol: String?
        var busy: Bool
        var ready: Bool
        var label: String
        var canOpen: Bool
        var hint: String?

        init(
            title: String = "",
            subtitle: String = "",
            colorKind: String = "gray",
            symbol: String? = nil,
            busy: Bool = false,
            ready: Bool = false,
            label: String = "",
            canOpen: Bool = false,
            hint: String? = nil
        ) {
            self.title = title
            self.subtitle = subtitle
            self.colorKind = colorKind
            self.symbol = symbol
            self.busy = busy
            self.ready = ready
            self.label = label
            self.canOpen = canOpen
            self.hint = hint
        }
    }

    struct State: Equatable {
        var query: String
        var selected: Section
        var groups: [Group]
        var searchResults: [SearchResult]
        var status: Status

        init(
            query: String = "",
            selected: Section = .overview,
            groups: [Group] = [],
            searchResults: [SearchResult] = [],
            status: Status = Status()
        ) {
            self.query = query
            self.selected = selected
            self.groups = groups
            self.searchResults = searchResults
            self.status = status
        }
    }

    let loomView: LoomView
    private(set) var state: State = State()
    private var lastSlots: [String: Value] = [:]
    private var wasSearching = false
    private var lastSelected: Section?
    private var rasterizedIcons: [String: CGImage] = [:]

    var onSelectSection: ((Section) -> Void)?
    var onOpenSearchResult: ((Section, String?) -> Void)?
    var onSearchChange: ((String) -> Void)?
    var onStatusAction: (() -> Void)?
    var onOpenStatus: (() -> Void)?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect = NSMakeRect(0, 0, 220, 600)) {
        let document = try! DictatorLoomCatalog.document(id: "settings_sidebar")
        let initialContext = DictatorLoomTheme.context()
        self.loomView = LoomView(
            document: document,
            context: initialContext,
            initialState: [:],
            frame: NSRect(origin: .zero, size: frameRect.size),
            trust: .app
        )

        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        loomView.backgroundToken = "clear"
        loomView.passesThroughUnpainted = false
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
        configureSearchCommands()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateTheme()
    }

    func update(_ state: State) {
        self.state = state
        let trimmed = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSearching = !trimmed.isEmpty
        let emptySearchText = isSearching
            ? L10n.tr("settingsWindow.no.settings.match", L10n.argument(trimmed))
            : ""

        let groupValues: [Value] = state.groups.map { group in
            let itemValues: [Value] = group.items.map { item in
                let isSelected = item.section == state.selected
                let plainIcon = Self.iconName(for: item.section, selected: false)
                let selectedIcon = Self.iconName(for: item.section, selected: true)
                // Rows always draw unselected; the selection pill overlays a selected-style copy.
                let icon = item.icon == selectedIcon ? plainIcon : item.icon
                let pillIcon = item.icon == plainIcon ? selectedIcon : item.icon
                return .record([
                    "id": .string(item.section.rawValue),
                    "icon": .string(icon),
                    "selectedIcon": .string(pillIcon),
                    "title": .string(item.title),
                    "badge": .int(item.badge),
                    "selected": .bool(isSelected)
                ])
            }
            return .record([
                "id": .string(group.id),
                "title": .string(group.title),
                "items": .list(itemValues)
            ])
        }

        let searchValues: [Value] = state.searchResults.map { result in
            .record([
                "id": .string(result.id),
                "sectionID": .string(result.section.rawValue),
                "focus": .string(result.focus ?? ""),
                "icon": .string(result.icon),
                "title": .string(result.title),
                "subtitle": .string(result.subtitle)
            ])
        }

        var nextSlots: [String: Value] = [
            "query": .string(state.query),
            "emptySearchText": .string(emptySearchText),
            "groups": .list(groupValues),
            "searchResults": .list(searchValues),
            "monochrome": .bool(SettingsTheme.monochrome),
            "statusTitle": .string(state.status.title),
            "statusSubtitle": .string(state.status.subtitle),
            "statusColorKind": .string(state.status.colorKind),
            "statusSymbol": .string(state.status.symbol ?? ""),
            "statusLabel": .string(state.status.label),
            "statusCanOpen": .bool(state.status.canOpen),
            "statusHint": .string(state.status.hint ?? "")
        ]

        let searchToggled = isSearching != wasSearching
        if searchToggled {
            wasSearching = isSearching
            nextSlots["hoveredRowID"] = .string("")
        }

        if state.selected != lastSelected {
            let slides = lastSelected != nil
                && !searchToggled
                && !isSearching
                && SettingsMotion.enabled
                && window?.occlusionState.contains(.visible) == true
            lastSelected = state.selected
            nextSlots["selectionSlides"] = .bool(slides)
        }

        var changed = false
        for (key, value) in nextSlots {
            if lastSlots[key] != value || loomView.runtime.value(of: key) != value {
                loomView.runtime.set(key, value)
                changed = true
            }
        }
        let statusActivity: Value = .record(["busy": .bool(state.status.busy), "ready": .bool(state.status.ready)])
        if loomView.runtime.value(of: "statusActivity") != statusActivity {
            changed = loomView.runtime.handle("updateStatusActivity", [statusActivity]) || changed
        }
        lastSlots = nextSlots
        if changed {
            loomView.updateNow()
        }
        configureSearchCommands()
        updateSelectionY()
    }

    /// Places the selection pill on the selected row's laid-out frame (rows don't depend on the selection).
    private func updateSelectionY() {
        var y = -1.0
        if let row = loomView.element(id: "sidebar-section-\(state.selected.rawValue)"),
           let rows = loomView.element(id: "sidebar-rows") {
            y = Double(loomView.absoluteFrame(row).minY - loomView.absoluteFrame(rows).minY)
        }
        let value = Value.double(y)
        guard loomView.runtime.value(of: "selectionY") != value else { return }
        loomView.runtime.set("selectionY", value)
        loomView.updateNow()
    }

    func updateTheme() {
        rasterizedIcons.removeAll()
        let context = makeContext()
        loomView.update(theme: context)
        loomView.replaceTheme(context.theme)
        loomView.backgroundToken = "clear"

        let monochromeValue: Value = .bool(SettingsTheme.monochrome)
        if lastSlots["monochrome"] != monochromeValue || loomView.runtime.value(of: "monochrome") != monochromeValue {
            lastSlots["monochrome"] = monochromeValue
            loomView.runtime.set("monochrome", monochromeValue)
            loomView.updateNow()
        }
    }

    /// The section's sidebar icon rect in this view's (flipped) coordinate space, following the
    /// sidebar's scroll offset; nil while searching or when the icon is entirely outside the visible scroll area.
    func iconFrame(for section: Section) -> NSRect? {
        guard state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let icon = loomView.element(id: "sidebar-icon-\(section.rawValue)"),
              let scroll = loomView.element(id: "sidebar-scroll") else { return nil }
        let rect = loomView.renderedFrame(icon)
        guard !rect.isEmpty, loomView.renderedFrame(scroll).intersects(rect) else { return nil }
        return convert(rect, from: loomView)
    }

    func focusSearch() {
        loomView.updateNow()
        loomView.focusField(id: "sidebar-search")
    }

    private func configureSearchCommands() {
        guard let element = loomView.element(id: "sidebar-search"),
              let search = loomView.nativeView(for: element) as? LoomSearchView, search.onCommand == nil else { return }
        search.onCommand = { [weak loomView, weak element] selector in
            guard selector == #selector(NSResponder.insertNewline(_:)), let loomView, let element,
                  let submit = element.style.onTap else { return false }
            loomView.runtime.perform(action: submit, on: element, arguments: [.string(element.style.text)])
            return true
        }
    }

    nonisolated static func iconName(for section: Section, selected: Bool) -> String {
        selected ? "sidebar-selected:\(section.rawValue)" : "sidebar-section:\(section.rawValue)"
    }

    static func makeGroups(selected: Section, badges: [Section: Int] = [:]) -> [Group] {
        Section.groups.enumerated().map { index, entry in
            let title = entry.0 ?? ""
            let groupID = title.isEmpty ? "group-\(index)" : "group-\(index)-\(title)"
            let items = entry.1.map { section in
                let isSelected = section == selected
                return SectionItem(
                    section: section,
                    title: section.title,
                    icon: iconName(for: section, selected: isSelected),
                    badge: badges[section] ?? 0,
                    selected: isSelected
                )
            }
            return Group(id: groupID, title: title, items: items)
        }
    }

    static func makeSearchResults(for query: String, setupDone: Bool) -> [SearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return SettingsSearch.results(for: trimmed, setupDone: setupDone).map(SearchResult.init)
    }

    static func statusColorKind(for controller: HarnessController) -> String {
        if controller.stopping || HomeSettingsPage.signedOut(controller) || controller.agentUpdateStep != nil {
            return "amber"
        }
        switch controller.phase {
        case .ready: return "mint"
        case .starting, .provisioning, .installingPlugin: return "amber"
        case .failed: return "rose"
        case .stopped, .notProvisioned: return "gray"
        }
    }

    static func makeStatus(for controller: HarnessController) -> Status {
        let failed = controller.setup?.isFailed == true && !controller.isProvisioned
        let title = failed
            ? L10n.tr("homePage.setup.needs.attention")
            : HomeSettingsPage.signedOut(controller) && !controller.stopping
                ? L10n.tr("settingsWindow.needs.sign.in")
                : controller.phaseTitle
        let subtitle = controller.telegramConnected
            ? L10n.tr("settingsWindow.telegram.connected")
            : controller.paired
                ? L10n.tr("settingsWindow.waiting.for.telegram.to.open")
                : L10n.tr("settingsWindow.telegram.not.connected")
        var symbol: String?
        var label = ""
        let busy = controller.stopping || controller.isBusy
        if controller.paired {
            if controller.stopping {
                symbol = "stop.fill"
                label = L10n.tr("settingsWindow.stop.now")
            } else if controller.isRunning && controller.phase != .provisioning && controller.phase != .installingPlugin {
                symbol = "stop.fill"
                label = L10n.tr("settingsWindow.stop.the.agent")
            } else if controller.canStart {
                symbol = "play.fill"
                label = L10n.tr("settingsWindow.start.the.agent")
            }
        }
        let hint = controller.paired
            ? (controller.telegramConnected ? L10n.tr("settingsWindow.show.telegram") : L10n.tr("homePage.open.telegram"))
            : nil
        return Status(
            title: title,
            subtitle: subtitle,
            colorKind: statusColorKind(for: controller),
            symbol: symbol,
            busy: busy,
            ready: controller.phase == .ready && !controller.stopping,
            label: label,
            canOpen: controller.paired,
            hint: hint
        )
    }

    private func handle(event: String, args: [Value]) {
        switch event {
        case "search":
            guard case let .string(text)? = args.first else { return }
            state.query = text
            lastSlots["query"] = .string(text)
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let emptyText = trimmed.isEmpty
                ? ""
                : L10n.tr("settingsWindow.no.settings.match", L10n.argument(trimmed))
            lastSlots["emptySearchText"] = .string(emptyText)
            loomView.runtime.set("emptySearchText", .string(emptyText))
            onSearchChange?(text)

        case "submitSearch":
            guard let first = state.searchResults.first else { return }
            onOpenSearchResult?(first.section, first.focus)

        case "selectSection":
            guard case let .string(raw)? = args.first, let section = Section(rawValue: raw) else { return }
            onSelectSection?(section)

        case "openSearchResult":
            guard case let .string(raw)? = args.first, let section = Section(rawValue: raw) else { return }
            let focus: String?
            if args.count > 1, case let .string(rawFocus) = args[1], !rawFocus.isEmpty {
                focus = rawFocus
            } else {
                focus = nil
            }
            onOpenSearchResult?(section, focus)

        case "statusAction":
            onStatusAction?()

        case "openStatus":
            guard state.status.canOpen else { return }
            onOpenStatus?()

        default:
            break
        }
    }

    private func makeContext() -> LoomUIContext {
        var context = DictatorLoomTheme.context()
        let baseImages = context.theme.images
        context.theme.images = { [weak self] name in
            if name.hasPrefix("sidebar-section:") || name.hasPrefix("sidebar-selected:") {
                return MainActor.assumeIsolated {
                    self?.resolveSidebarIcon(named: name)
                }
            }
            if name == "icon.searchField" || name == "icon.searchClear" {
                return MainActor.assumeIsolated {
                    SettingsTheme.sidebarSearchIcon(clear: name == "icon.searchClear")
                }
            }
            return baseImages?(name)
        }
        return context
    }

    private func resolveSidebarIcon(named key: String) -> CGImage? {
        if let cached = rasterizedIcons[key] {
            return cached
        }
        let image: CGImage?
        if key.hasPrefix("sidebar-selected:") {
            let raw = String(key.dropFirst("sidebar-selected:".count))
            image = Section(rawValue: raw).flatMap { SettingsTheme.selectedIcon($0.symbol) }
        } else if key.hasPrefix("sidebar-section:") {
            let raw = String(key.dropFirst("sidebar-section:".count))
            let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            image = Section(rawValue: raw).flatMap { SettingsTheme.icon($0.symbol, $0.nsColor, scale: scale) }
        } else {
            image = nil
        }
        if let image {
            rasterizedIcons[key] = image
        }
        return image
    }
}
