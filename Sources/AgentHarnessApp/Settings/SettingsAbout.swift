import AppKit
import LoomCore
import LoomUI

struct DictatorBuildInfo: Equatable {
    let version: String
    let build: String
    let commit: String?
    let built: Date?
    let configuration: String?

    init(version: String, build: String, commit: String?, built: Date?, configuration: String?) {
        self.version = version
        self.build = build
        self.commit = commit
        self.built = built
        self.configuration = configuration
    }

    init(info: [String: Any]) {
        func text(_ key: String) -> String? {
            guard let value = info[key] as? String else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed == "unknown" ? nil : trimmed
        }
        version = text("CFBundleShortVersionString") ?? "1.0"
        build = text("CFBundleVersion") ?? "1"
        commit = text("DictatorCommit")
        built = text("DictatorBuilt").flatMap { ISO8601DateFormatter().date(from: $0) }
        configuration = text("DictatorConfiguration")
    }

    static var current: DictatorBuildInfo {
        DictatorBuildInfo(info: Bundle.main.infoDictionary ?? [:])
    }

    var isLocal: Bool {
        return (Int(build) ?? 0) <= 1
    }

    var isDebug: Bool {
        return configuration?.lowercased() == "debug"
    }

    var changed: Bool {
        return commit?.hasSuffix("+") == true
    }

    var shortCommit: String? {
        return commit.map { $0.hasSuffix("+") ? String($0.dropLast()) : $0 }
    }

    var versionText: String {
        return isLocal ? L10n.tr("settingsAbout.version.local.build", L10n.argument(version)) : L10n.tr("settingsAbout.version", L10n.argument(version), L10n.argument(build))
    }

    func details(now: Date = Date()) -> [String] {
        var lines: [String] = []
        if let shortCommit {
            var line = L10n.tr("settingsAbout.commit", L10n.argument(shortCommit))
            if changed {
                line += L10n.tr("settingsAbout.with.local.changes")
            }
            if isDebug {
                line += L10n.tr("settingsAbout.debug")
            }
            lines.append(line)
        } else if isDebug {
            lines.append(L10n.tr("settingsAbout.debug.build"))
        }
        if let built {
            lines.append(L10n.tr("settingsAbout.built", L10n.argument(DictatorBuildInfo.dateText(built, now: now))))
        }
        return lines
    }

    var copyText: String {
        var parts = ["Dictator \(version) (\(build))"]
        if let commit {
            parts.append(L10n.tr("settingsAbout.copy.commit", commit))
        }
        if let configuration {
            parts.append(configuration)
        }
        if let built {
            parts.append(L10n.tr("settingsAbout.copy.built", ISO8601DateFormatter().string(from: built)))
        }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        parts.append("macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)")
        return parts.joined(separator: ", ")
    }

    static func dateText(_ date: Date, now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.formatLocale()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = Calendar.current.isDate(date, inSameDayAs: now) || Calendar.current.isDate(date, inSameDayAs: now.addingTimeInterval(-86400))
        return formatter.string(from: date)
    }
}

private final class SettingsAboutHostView: NSView {
    private(set) var loomView: LoomView?
    var onAppearanceChange: (() -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    func install(_ loomView: LoomView) {
        self.loomView?.removeFromSuperview()
        self.loomView = loomView
        loomView.frame = bounds
        loomView.autoresizingMask = [.width, .height]
        addSubview(loomView)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        loomView?.frame = bounds
    }
}

final class SettingsAboutController: DictatorModalController {
    static let width: CGFloat = 320
    static let iconSide: CGFloat = 96
    static let top: CGFloat = 34
    static let buttonHeight: CGFloat = 30
    static let bottom: CGFloat = 24

    let info: DictatorBuildInfo
    private let detailLines: [String]
    private var restore: DispatchWorkItem?
    private(set) var loomView: LoomView?

    var writePasteboard: (String) -> Void = { text in
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    init(info: DictatorBuildInfo = .current, now: Date = Date()) {
        self.info = info
        let lines = info.details(now: now)
        self.detailLines = lines
        let inner = SettingsAboutController.width - 40
        let titleHeight = Self.measuredTextHeight("Dictator", font: .boldSystemFont(ofSize: 20), width: inner)
        let versionHeight = Self.measuredTextHeight(info.versionText, font: .systemFont(ofSize: 13), width: inner)
        let detailsHeight: CGFloat = lines.isEmpty
            ? 0
            : lines.reduce(0) { $0 + Self.measuredTextHeight($1, font: .systemFont(ofSize: 12), width: inner) }
        let text = 14 + titleHeight + 4 + versionHeight + (detailsHeight > 0 ? 8 + detailsHeight : 0)
        let height = SettingsAboutController.top + SettingsAboutController.iconSide + text + 18 + SettingsAboutController.buttonHeight + SettingsAboutController.bottom
        super.init(frame: NSMakeRect(0, 0, SettingsAboutController.width, ceil(height)))
    }

    override func makeView() -> NSView {
        SettingsAboutHostView(frame: NSRect(origin: .zero, size: frame.size))
    }

    private var hostView: SettingsAboutHostView { view as! SettingsAboutHostView }

    override var containerBackground: NSColor {
        return SettingsTheme.palette.listBackground.nsColor
    }

    override var shouldCloseAllTheSameModals: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        let view = hostView
        view.layer?.backgroundColor = SettingsTheme.palette.listBackground.cgColor
        view.onAppearanceChange = { [weak self] in
            self?.updateTheme()
        }
        guard let document = try? DictatorLoomCatalog.document(id: "about") else { return }
        let context = Self.makeContext()
        let loomView = LoomView(
            document: document,
            context: context,
            initialState: makeInitialState(),
            frame: view.bounds,
            trust: .app
        )
        loomView.onEmit = { [weak self] event, _ in
            MainActor.assumeIsolated {
                self?.handle(event: event)
            }
        }
        view.install(loomView)
        loomView.updateNow()
        self.loomView = loomView
        view.setAccessibilityLabel((["Dictator", info.versionText] + detailLines).joined(separator: ", "))
        view.needsLayout = true
    }

    override func updateTheme() {
        guard isViewLoaded else { return }
        SettingsTheme.apply()
        hostView.layer?.backgroundColor = SettingsTheme.palette.listBackground.cgColor
        loomView?.update(theme: Self.makeContext())
        loomView?.updateNow()
    }

    private static func makeContext() -> LoomUIContext {
        var context = DictatorLoomTheme.context()
        let baseImages = context.theme.images
        context.theme.images = { name in
            if name == "appicon" {
                return MainActor.assumeIsolated { SettingsTheme.appIcon }
            }
            return baseImages?(name)
        }
        return context
    }

    private func makeInitialState() -> [String: Value] {
        let details: [Value] = detailLines.enumerated().map { index, line in
            .record([
                "id": .string("detail-\(index)"),
                "text": .string(line)
            ])
        }
        return [
            "versionText": .string(info.versionText),
            "details": .list(details),
            "copyTitle": .string(L10n.tr("settingsAbout.copy.version.info")),
            "copiedTitle": .string(L10n.tr("dictationHUD.copied")),
            "copied": .bool(false)
        ]
    }

    private func handle(event: String) {
        switch event {
        case "copy":
            copyInfo()
        case "close":
            close()
        default:
            break
        }
    }

    private func setCopied(_ copied: Bool) {
        guard let loomView else { return }
        loomView.runtime.set("copied", .bool(copied))
        loomView.updateNow()
    }

    private func copyInfo() {
        writePasteboard(info.copyText)
        setCopied(true)
        restore?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.setCopied(false)
            }
        }
        restore = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    override func returnKeyAction() -> Bool {
        close()
        return true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        restore?.cancel()
        restore = nil
    }

    private static func measuredTextHeight(_ text: String, font: NSFont, width: CGFloat) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byWordWrapping
        let attributed = NSAttributedString(
            string: text,
            attributes: [.font: font, .paragraphStyle: style]
        )
        let rect = attributed.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        return ceil(rect.height)
    }
}

@MainActor
enum SettingsAbout {
    static func show() {
        NSApp.activate(ignoringOtherApps: true)
        DictatorModals.show(SettingsAboutController(), in: SettingsWindow.present())
    }
}
