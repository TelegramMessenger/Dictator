import AppKit
import HarnessCore

private final class QuickAskCard: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class QuickAskPanel: NSPanel {
    var onDismiss: (() -> Void)?
    var onFollowUp: (() -> Void)?

    private let card = QuickAskCard()
    private let orb = QuickAskOrb()
    private let heading = NSTextField(labelWithString: "")
    private let preview = NSTextField(labelWithString: "")
    private let full = NSButton()
    private let follow = NSButton()
    private let copyText = NSButton()
    private let jump = NSButton()
    private let status = NSTextField(labelWithString: "")
    let expand = NSButton()
    let closeButton = NSButton()
    let scroll = NSScrollView()
    let text = NSTextView()
    private var reply = QuickAskReply()
    private var expanded = false
    private var readingQuestion = false
    private var questionOffset: CGFloat = 0
    private var answerOffset: CGFloat = 0
    private var available = NSRect.zero
    private var copied = false
    private var intro = true
    private var rtl: Bool { card.userInterfaceLayoutDirection == .rightToLeft }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        isExcludedFromWindowsMenu = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        level = .statusBar
        contentView = card
        card.appearance = NSAppearance(named: .darkAqua)
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(white: 0.035, alpha: 1).cgColor
        card.layer?.cornerCurve = .continuous
        card.layer?.borderColor = NSColor.white.withAlphaComponent(0.21).cgColor
        card.layer?.borderWidth = 1
        card.layer?.masksToBounds = true
        for view in [orb, heading, preview, full, follow, copyText, jump, status, expand, closeButton, scroll] as [NSView] {
            card.addSubview(view)
        }
        for label in [heading, preview, status] {
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.textColor = .white
        }
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        status.font = .systemFont(ofSize: 15, weight: .medium)
        preview.font = .systemFont(ofSize: 14)
        preview.textColor = NSColor(white: 0.8, alpha: 1)
        for button in [full, follow, copyText, jump, expand, closeButton] {
            button.isBordered = false
            button.setButtonType(.momentaryChange)
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.target = self
            button.wantsLayer = true
            button.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.105).cgColor
            button.contentTintColor = .white
        }
        closeButton.action = #selector(dismissReply)
        expand.action = #selector(toggleSize)
        full.action = #selector(switchPage)
        copyText.action = #selector(copyVisible)
        follow.action = #selector(followUp)
        jump.action = #selector(jumpToEdge)
        follow.layer?.backgroundColor = NSColor.white.cgColor
        follow.contentTintColor = .black
        full.layer?.backgroundColor = nil
        full.alignment = .natural
        icon(closeButton, "xmark", L10n.tr("quickAsk.close"))
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.drawsBackground = false
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = text
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateJump), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }

    func show(_ next: QuickAskReply) {
        let screen = (isVisible ? self.screen : DictationHUD.pointerScreen()) ?? NSScreen.main
        guard let screen else { return }
        update(next, in: screen.visibleFrame)
        if !isVisible { orderFrontRegardless() }
    }

    func update(_ next: QuickAskReply, in visible: NSRect) {
        available = visible
        let compact = next.phase == .listening || next.phase == .thinking
        let opening = !compact && (reply.phase == .listening || reply.phase == .thinking)
        let offset = scroll.contentView.bounds.minY
        let appended = next.phase == .writing && reply.phase == .writing && !readingQuestion
        reply = next
        let maxWidth = max(220, visible.width - 24)
        let width = min(maxWidth, compact ? 180 : expanded ? 690 : 480)
        let padding: CGFloat = 20
        let content = width - 2 * padding
        let unanswered = next.answer.isEmpty
        let longQuestion = next.question.size(withAttributes: [.font: preview.font as Any]).width > width - 188 || next.question.contains("\n")
        let offerQuestion = !readingQuestion && !next.question.isEmpty && (longQuestion || unanswered)
        let header: CGFloat = offerQuestion ? 94 : 78
        let report = readingQuestion ? next.question : next.text
        let long = expanded || readingQuestion || report.count > 110 || report.contains("\n") || next.phase == .writing
        let font = NSFont.systemFont(ofSize: long ? (expanded ? 17 : 16) : 20, weight: long ? .regular : .medium)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white, .paragraphStyle: style]
        let limit = max(74, floor(visible.height * (expanded ? 0.78 : 0.40)) - header - 76)
        let bodyWidth = content - 10
        let measured = ceil((report as NSString).boundingRect(with: NSSize(width: bodyWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes).height) + 5
        let bodyHeight = min(limit, max(29, measured))
        let height = compact ? 56 : header + bodyHeight + 76
        let target = NSRect(x: floor(visible.midX - width / 2), y: visible.minY + 24, width: width, height: height)
        if frame != target {
            setFrame(target, display: false)
            invalidateShadow()
        }
        let bounds = card.bounds
        card.layer?.cornerRadius = compact ? 28 : 25
        func place(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            view.frame = L10n.directional(NSRect(x: x, y: y, width: max(0, w), height: h), in: bounds.width, rtl: rtl)
            if let button = view as? NSButton { button.layer?.cornerRadius = h / 2 }
        }
        status.isHidden = !compact
        for item in [heading, preview, scroll, follow, copyText, expand, closeButton] as [NSView] { item.isHidden = compact }
        full.isHidden = compact || !offerQuestion
        place(orb, compact ? 9 : 15, compact ? 4 : 14, compact ? 48 : 54, compact ? 48 : 54)
        orb.setActive(compact, recording: next.phase == .listening)
        if compact {
            jump.isHidden = true
            status.stringValue = next.phase == .listening ? L10n.tr("quickAsk.listening") : L10n.tr("quickAsk.thinking")
            place(status, 62, 17, width - 70, 23)
            return
        }
        heading.stringValue = readingQuestion ? L10n.tr("quickAsk.yourQuestion") : next.followUp != nil ? L10n.tr("quickAsk.followUp") : next.phase == .writing ? L10n.tr("quickAsk.writing") : "Dictator"
        preview.stringValue = next.followUp.map { L10n.tr("quickAsk.hold", $0) } ?? next.question
        preview.isHidden = readingQuestion || preview.stringValue.isEmpty
        place(heading, 77, preview.isHidden ? 27 : 14, width - 174, 23)
        place(preview, 77, 38, width - 174, 20)
        label(full, L10n.tr("quickAsk.fullQuestion"), symbol: "chevron.forward", trailing: true)
        place(full, 77, 59, min(full.fittingSize.width + 10, width - 102), 23)
        icon(expand, expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", expanded ? L10n.tr("quickAsk.collapse") : L10n.tr("quickAsk.expand"))
        place(closeButton, width - 47, 16, 31, 31)
        place(expand, width - 85, 16, 31, 31)
        place(scroll, padding, header, content, bodyHeight)
        scroll.layer?.mask?.frame = scroll.bounds
        text.setFrameSize(NSSize(width: bodyWidth, height: max(measured, bodyHeight)))
        text.textContainer?.widthTracksTextView = false
        text.textContainer?.containerSize = NSSize(width: bodyWidth, height: CGFloat.greatestFiniteMagnitude)
        if appended, report.hasPrefix(text.string), text.font == font {
            let delta = String(report.dropFirst(text.string.count))
            text.textStorage?.append(NSAttributedString(string: delta, attributes: attributes))
        } else if text.string != report || text.font != font {
            text.textStorage?.setAttributedString(NSAttributedString(string: report, attributes: attributes))
        }
        if let container = text.textContainer { text.layoutManager?.ensureLayout(for: container) }
        scrollTo(offset)
        let y = height - 55
        label(follow, readingQuestion ? L10n.tr("quickAsk.back") : L10n.tr("quickAsk.followUp"), symbol: readingQuestion ? "arrow.backward" : "mic", dark: true)
        follow.isHidden = !readingQuestion && next.phase != .complete
        let first = follow.isHidden ? 0 : min(follow.fittingSize.width + 26, content - 95)
        place(follow, padding, y, first, 36)
        label(copyText, copied ? L10n.tr("quickAsk.copied") : L10n.tr("quickAsk.copy"), symbol: copied ? "checkmark" : "doc.on.doc")
        let space = content - first - 52
        if copyText.fittingSize.width + 24 > space {
            icon(copyText, copied ? "checkmark" : "doc.on.doc", copied ? L10n.tr("quickAsk.copied") : L10n.tr("quickAsk.copy"))
            copyText.imagePosition = .imageOnly
        }
        copyText.isHidden = !readingQuestion && next.copyText.isEmpty
        place(copyText, padding + (first > 0 ? first + 8 : 0), y, copyText.imagePosition == .imageOnly ? 36 : copyText.fittingSize.width + 24, 36)
        place(jump, width - padding - 36, y, 36, 36)
        updateJump()
        if opening && intro && isVisible {
            intro = false
            QuickAskMotion.open(card: card, orb: orb, text: text, controls: [heading, preview, full, expand, closeButton, follow, copyText, jump])
        }
    }

    private func icon(_ button: NSButton, _ symbol: String, _ name: String) {
        guard button.toolTip != name || button.image == nil else { return }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?.withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        button.toolTip = name
        button.setAccessibilityLabel(name)
    }

    private func label(_ button: NSButton, _ name: String, symbol: String, trailing: Bool = false, dark: Bool = false) {
        guard button.toolTip != name || button.imagePosition != .noImage else { return }
        button.toolTip = name
        button.setAccessibilityLabel(name)
        button.image = nil
        button.imagePosition = .noImage
        let color = dark ? NSColor.black : NSColor.white
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: color]
        let caption = NSMutableAttributedString(string: name, attributes: attributes)
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium).applying(.init(paletteColors: [color]))
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?.withSymbolConfiguration(configuration) {
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = NSRect(x: 0, y: -3, width: image.size.width, height: image.size.height)
            let glyph = NSAttributedString(attachment: attachment)
            let gap = NSAttributedString(string: "  ", attributes: attributes)
            if trailing {
                caption.append(gap)
                caption.append(glyph)
            } else {
                caption.insert(gap, at: 0)
                caption.insert(glyph, at: 0)
            }
        }
        button.attributedTitle = caption
    }

    private func scrollTo(_ offset: CGFloat) {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, min(offset, text.frame.height - scroll.contentView.bounds.height))))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private var atBottom: Bool { scroll.contentView.bounds.maxY >= text.frame.height - 2 }

    @objc private func updateJump() {
        jump.isHidden = scroll.isHidden || text.frame.height <= scroll.contentView.bounds.height + 2
        if !jump.isHidden {
            icon(jump, atBottom ? "arrow.up" : "arrow.down", atBottom ? L10n.tr("quickAsk.top") : L10n.tr("quickAsk.bottom"))
        }
    }

    @objc private func jumpToEdge() {
        scrollTo(atBottom ? 0 : text.frame.height)
    }

    @objc func switchPage() {
        if readingQuestion { questionOffset = scroll.contentView.bounds.minY } else { answerOffset = scroll.contentView.bounds.minY }
        readingQuestion.toggle()
        copied = false
        update(reply, in: available)
        scrollTo(readingQuestion ? questionOffset : answerOffset)
    }

    @objc private func followUp() {
        if readingQuestion { switchPage() } else { onFollowUp?() }
    }

    @objc private func toggleSize() {
        expanded.toggle()
        update(reply, in: available)
    }

    @objc private func dismissReply() { onDismiss?() }

    @objc private func copyVisible() {
        DictationPaster.shared.copy(readingQuestion ? reply.question : reply.copyText)
        copied = true
        update(reply, in: available)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            self.copied = false
            self.update(self.reply, in: self.available)
        }
    }
}
