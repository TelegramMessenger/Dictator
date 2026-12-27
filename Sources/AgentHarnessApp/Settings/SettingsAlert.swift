import AppKit
import LoomCore
import LoomUI

private final class SettingsAlertHostView: NSView {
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

final class SettingsAlertController: DictatorModalController {
    static let padding: CGFloat = 20
    static let buttonHeight: CGFloat = 40

    private let titleText: String
    private let infoText: String?
    private let ok: String
    private let cancelTitle: String
    private let destructive: Bool
    private let accept: () -> Void
    private let dismissed: () -> Void
    private var answered = false
    private(set) var loomView: LoomView?

    init(title: String, text: String?, ok: String, cancel: String, destructive: Bool, accept: @escaping () -> Void, dismissed: @escaping () -> Void) {
        let width: CGFloat = 340
        let inner = width - SettingsAlertController.padding * 2
        self.titleText = title
        let normalizedInfo = text.flatMap { $0.isEmpty ? nil : $0 }
        self.infoText = normalizedInfo
        self.ok = ok
        self.cancelTitle = cancel
        self.destructive = destructive
        self.accept = accept
        self.dismissed = dismissed

        let titleHeight = Self.measuredTextHeight(title, font: .systemFont(ofSize: 15, weight: .medium), width: inner)
        let infoHeight = normalizedInfo.map { Self.measuredTextHeight($0, font: .systemFont(ofSize: 13, weight: .regular), width: inner) }
        let height = SettingsAlertController.padding + titleHeight + (infoHeight.map { 6 + $0 } ?? 0) + 22 + SettingsAlertController.buttonHeight + SettingsAlertController.padding
        super.init(frame: NSMakeRect(0, 0, width, ceil(height)))
    }

    override func makeView() -> NSView {
        SettingsAlertHostView(frame: NSRect(origin: .zero, size: frame.size))
    }

    private var hostView: SettingsAlertHostView { view as! SettingsAlertHostView }

    override var containerBackground: NSColor {
        SettingsTheme.palette.background.nsColor
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let view = hostView
        view.layer?.backgroundColor = SettingsTheme.palette.background.cgColor
        view.onAppearanceChange = { [weak self] in
            self?.updateTheme()
        }
        guard let document = try? DictatorLoomCatalog.document(id: "alert") else { return }
        let context = DictatorLoomTheme.context()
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
        view.setAccessibilityLabel(titleText)
        view.needsLayout = true
    }

    override func updateTheme() {
        guard isViewLoaded else { return }
        SettingsTheme.apply()
        hostView.layer?.backgroundColor = SettingsTheme.palette.background.cgColor
        loomView?.update(theme: DictatorLoomTheme.context())
        loomView?.updateNow()
    }

    override var shouldCloseAllTheSameModals: Bool { false }

    private func makeInitialState() -> [String: Value] {
        [
            "title": .string(titleText),
            "info": .string(infoText ?? ""),
            "okTitle": .string(ok),
            "cancelTitle": .string(cancelTitle),
            "destructive": .bool(destructive)
        ]
    }

    private func handle(event: String) {
        switch event {
        case "confirm":
            confirm()
        case "cancel":
            cancel()
        default:
            break
        }
    }

    private func confirm() {
        guard !answered else { return }
        answered = true
        close()
        SettingsDust.veil(for: 0.4)
        accept()
    }

    private func cancel() {
        guard !answered else { return }
        answered = true
        close()
        dismissed()
    }

    override func returnKeyAction() -> Bool {
        confirm()
        return true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !answered {
            answered = true
            dismissed()
        }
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
enum SettingsAlert {
    static func confirm(_ title: String, _ text: String? = nil, ok: String, cancel: String = L10n.tr("hUDLabView.cancel"), destructive: Bool = false, declined: @escaping () -> Void = {}, _ accept: @escaping () -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let window = SettingsWindow.present()
        DictatorModals.show(
            SettingsAlertController(title: title, text: text, ok: ok, cancel: cancel, destructive: destructive, accept: accept, dismissed: declined),
            in: window
        )
    }
}
