import AppKit
import Foundation
import LoomCompiler
import LoomCore
import LoomUI

@MainActor
enum DictatorLoomCatalog {
    private static var cachedPrelude: String?
    private static var cachedDocuments: [String: Document] = [:]

    static func preludeSource() throws -> String {
        if let cachedPrelude {
            return cachedPrelude
        }
        guard let url = L10n.bundle.url(forResource: "prelude", withExtension: "loom", subdirectory: "LoomScreens") else {
            throw DictatorLoomError.missingResource("prelude.loom")
        }
        let source = try String(contentsOf: url, encoding: .utf8)
        cachedPrelude = source
        return source
    }

    static func screenSource(id: String) throws -> String {
        guard let url = L10n.bundle.url(forResource: id, withExtension: "loom", subdirectory: "LoomScreens") else {
            throw DictatorLoomError.missingResource("\(id).loom")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    static func document(id: String) throws -> Document {
        if let cached = cachedDocuments[id] {
            return cached
        }
        let prelude = try preludeSource()
        let source = try screenSource(id: id)
        let document = try LoomCompiler.compile(source, prelude: prelude, libraries: nil, trust: .app)
        cachedDocuments[id] = document
        return document
    }

    static func clearCache() {
        cachedPrelude = nil
        cachedDocuments.removeAll()
    }
}

enum DictatorLoomError: Error, LocalizedError {
    case missingResource(String)

    var errorDescription: String? {
        switch self {
        case let .missingResource(name):
            return "Missing Loom resource: \(name)"
        }
    }
}

@MainActor
protocol DictatorLoomPage: AnyObject {
    var screenID: String { get }
    func makeState() -> [String: Value]
    func handle(event: String, args: [Value])
    func bind(to view: LoomView)
    func reveal(_ focus: String)
    func makeMedia(name: String) -> NSView?
    func updateTheme()
}

extension DictatorLoomPage {
    func bind(to view: LoomView) {}
    func reveal(_ focus: String) {}
    func makeMedia(name: String) -> NSView? { nil }
    func updateTheme() {}
}

private final class DictatorHostedMediaControl: LoomNativeControl {
    let view: NSView

    init(view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

@MainActor
final class DictatorLoomPageView: NSView {
    let page: any DictatorLoomPage
    let loomView: LoomView
    private var lastState: [String: Value] = [:]
    private var shownAt: CFTimeInterval?
    private(set) var dissolved: [String] = []
    static let structuralAnimation: Double = 0.2
    static let settleDelay: CFTimeInterval = 0.35
    var now: () -> CFTimeInterval = { CACurrentMediaTime() }
    private var titleLift: DictatorTitleLift?
    private let expansion = DictatorExpandMotion()
    private let controlPress = DictatorControlPress()

    override var isFlipped: Bool { true }

    init(page: any DictatorLoomPage, frame: NSRect = NSMakeRect(0, 0, 720, 600)) throws {
        self.page = page
        let document = try DictatorLoomCatalog.document(id: page.screenID)
        let initialState = page.makeState()
        let context = DictatorLoomTheme.context()
        self.loomView = LoomView(
            document: document,
            context: context,
            initialState: initialState,
            frame: NSRect(origin: .zero, size: frame.size),
            media: { [weak page] element, _ in
                MainActor.assumeIsolated {
                    guard let page, let hosted = page.makeMedia(name: element.style.image) else { return nil }
                    return DictatorHostedMediaControl(view: hosted)
                }
            },
            trust: .app
        )
        self.lastState = initialState
        super.init(frame: frame)
        wantsLayer = true
        loomView.autoresizingMask = [.width, .height]
        loomView.onEmit = { [weak self] event, args in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event == "controlPress" {
                    self.controlPress.handle(args, in: self.loomView)
                } else if event == "armExpansion" {
                    guard DictatorPageMotion.active(self), args.count == 3,
                          let card = args[0].asString, let x = args[1].asDouble, let y = args[2].asDouble else { return }
                    self.expansion.arm(card, at: CGPoint(x: x, y: y), in: self.loomView)
                } else {
                    self.page.handle(event: event, args: args)
                }
            }
        }
        loomView.onScroll = { [weak self] scroll in
            MainActor.assumeIsolated {
                guard scroll.style.id == DictatorTitleLift.scrollID else { return }
                self?.refreshTitleLift()
            }
        }
        addSubview(loomView)
        page.bind(to: loomView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        loomView.frame = bounds
        titleLift?.frame.size.width = bounds.width
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        shownAt = window == nil ? nil : now()
        syncMotion()
        guard window != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + DictatorLoomPageView.settleDelay) { [weak self] in
            MainActor.assumeIsolated {
                self?.syncMotion()
            }
        }
    }

    var animatesStructure: Bool {
        guard SettingsMotion.enabled, window != nil, let shownAt else { return false }
        return now() - shownAt >= DictatorLoomPageView.settleDelay
    }

    private func syncMotion() {
        loomView.structuralAnimation = animatesStructure ? DictatorLoomPageView.structuralAnimation : 0
    }

    func syncState() {
        let next = page.makeState()
        let turn = DictatorPageMotion.active(self) ? DictatorPageMotion.Turn(screen: page.screenID, before: lastState, after: next) : nil
        let anchor = turn.flatMap { loomView.element(id: $0.anchor) }.map { loomView.absoluteFrame($0) }
        let ghost = anchor.flatMap { DictatorPageMotion.captureTurn($0, in: self) }
        let filtersPlugins = page.screenID == "plugins" && lastState["tabIndex"] == next["tabIndex"]
            && (lastState["query"] != next["query"] || lastState["servicesFilterTitle"] != next["servicesFilterTitle"])
        let previousResults = filtersPlugins && DictatorPageMotion.active(self) ? DictatorPageMotion.filterSnapshot(in: loomView) : nil
        var changed = false
        for (key, value) in next {
            if lastState[key] != value || loomView.runtime.value(of: key) != value {
                loomView.runtime.set(key, value)
                changed = true
            }
        }
        lastState = next
        guard changed else { return }
        syncMotion()
        let dust = SettingsDust.isArmed() ? DictatorLoomDust.capture(loomView) : nil
        if anchor != nil || filtersPlugins {
            loomView.structuralAnimation = 0
        }
        DictatorPageMotion.updateCheckmarks(in: loomView, animated: animatesStructure && anchor == nil && !filtersPlugins && DictatorPageMotion.active(self)) {
            loomView.updateNow(quietAppears: anchor != nil || filtersPlugins)
        }
        syncMotion()
        if let previousResults {
            DictatorPageMotion.fadeNewFilterResults(in: loomView, previous: previousResults)
        }
        if let dust {
            let gone = dust.release(in: loomView)
            if !gone.isEmpty {
                dissolved = gone
            }
        }
        expansion.update(in: loomView, animated: DictatorPageMotion.active(self))
        if let turn, let anchor {
            DictatorPageMotion.animateTurn(turn, from: anchor, ghost: ghost, in: self)
        }
        refreshTitleLift()
    }

    private func refreshTitleLift() {
        if let titleLift {
            titleLift.refresh()
        } else if window != nil,
                  loomView.element(id: DictatorTitleLift.titleID) != nil,
                  let scroll = loomView.scrollElement(id: DictatorTitleLift.scrollID), scroll.scrollOffset.y > 0,
                  let bar = try? DictatorTitleLift(page: loomView, width: bounds.width) {
            titleLift = bar
            addSubview(bar, positioned: .above, relativeTo: loomView)
        }
    }

    func updateTheme() {
        loomView.update(theme: DictatorLoomTheme.context())
        titleLift?.updateTheme()
        page.updateTheme()
    }

    func reveal(_ focus: String) {
        page.reveal(focus)
        syncState()
    }
}
