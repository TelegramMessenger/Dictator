import AppKit
import HarnessCore
import XCTest
@testable import AgentHarnessApp

@MainActor
final class QuickAskPanelTests: XCTestCase {
    private let screen = NSRect(x: -1200, y: 38, width: 1200, height: 910)
    private let long = (1...260).map { "Paragraph \($0) — an answer that continues beyond the current viewport." }.joined(separator: "\n\n")

    private func panel() -> QuickAskPanel {
        _ = NSApplication.shared
        return QuickAskPanel()
    }

    func testShortAndLongQuestionsKeepTheAnswerVisible() {
        for question in ["Question?", long] {
            let panel = panel()
            panel.update(QuickAskReply(phase: .complete, question: question, answer: "Yes."), in: screen)
            XCTAssertLessThan(panel.frame.height, 250)
            XCTAssertEqual(panel.text.string, "Yes.")
            let points = QuickAskMotion.letterPoints(in: panel.text)
            XCTAssertFalse(points.isEmpty)
            XCTAssertTrue(points.allSatisfy { panel.text.bounds.contains($0) })
            XCTAssertTrue(screen.contains(panel.frame))
            XCTAssertFalse(panel.canBecomeKey)
            XCTAssertFalse(panel.canBecomeMain)
            XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
            for button in [panel.expand, panel.closeButton] {
                XCTAssertNotNil(button.image)
                XCTAssertTrue(button.image?.isValid == true)
                XCTAssertFalse(button.isHidden)
                XCTAssertTrue(panel.contentView!.bounds.contains(button.frame))
                XCTAssertNotNil(button.action)
            }
            var closed = false
            panel.onDismiss = { closed = true }
            panel.closeButton.performClick(nil)
            XCTAssertTrue(closed)
        }
    }

    func testStreamingAndReadingFullQuestionKeepIndependentPositions() {
        let panel = panel()
        var reply = QuickAskReply(phase: .writing, question: long, answer: long)
        panel.update(reply, in: screen)
        XCTAssertLessThanOrEqual(panel.frame.height, screen.height * 0.40)
        XCTAssertGreaterThan(panel.text.frame.height, panel.scroll.bounds.height)
        panel.scroll.contentView.scroll(to: NSPoint(x: 0, y: 250))
        reply.answer += " More."
        panel.update(reply, in: screen)
        XCTAssertEqual(panel.scroll.contentView.bounds.minY, 250, accuracy: 1)
        panel.switchPage()
        XCTAssertEqual(panel.text.string, long)
        panel.scroll.contentView.scroll(to: NSPoint(x: 0, y: 125))
        reply.phase = .complete
        reply.answer += " Done."
        panel.update(reply, in: screen)
        XCTAssertEqual(panel.scroll.contentView.bounds.minY, 125, accuracy: 1)
        panel.switchPage()
        XCTAssertEqual(panel.text.string, reply.answer)
        XCTAssertEqual(panel.scroll.contentView.bounds.minY, 250, accuracy: 1)
        panel.switchPage()
        XCTAssertEqual(panel.scroll.contentView.bounds.minY, 125, accuracy: 1)
        panel.expand.performClick(nil)
        XCTAssertGreaterThan(panel.frame.height, screen.height * 0.40)
        XCTAssertTrue(screen.contains(panel.frame))
        XCTAssertNotNil(panel.expand.image)
        panel.expand.performClick(nil)
        XCTAssertLessThanOrEqual(panel.frame.height, screen.height * 0.40)
    }

    func testShortQuestionLongAnswerIsScrollableAndCopyIncludesTheLastWord() {
        let panel = panel()
        let reply = QuickAskReply(phase: .complete, question: "How?", answer: long)
        panel.update(reply, in: screen)
        XCTAssertEqual(panel.text.string, long)
        XCTAssertEqual(reply.copyText, long)
        XCTAssertGreaterThan(panel.text.frame.height, panel.scroll.bounds.height)
        XCTAssertLessThanOrEqual(panel.frame.height, screen.height * 0.40)
    }

    func testFollowUpUsesOnlyAnExplicitlySelectedFinishedTurn() {
        var reply = QuickAskReply(phase: .complete, question: "Q", answer: "A")
        XCTAssertNil(reply.previous)
        reply.followUp = "⌥⇧Space"
        XCTAssertEqual(reply.previous, QuickAskTurn(question: "Q", answer: "A"))
        reply.phase = .failed
        XCTAssertNil(reply.previous)
        reply.answer = ""
        XCTAssertEqual(reply.copyText, "Q")
    }

    func testCancellationDropsBufferedAndLateDeltas() {
        let request = QuickAskRequest(id: 12, previous: nil)
        XCTAssertTrue(request.enqueue("first"))
        XCTAssertFalse(request.enqueue(" second"))
        XCTAssertEqual(request.drain(), "first second")
        XCTAssertTrue(request.enqueue("third"))
        request.cancel()
        XCTAssertTrue(request.isCancelled)
        XCTAssertFalse(request.enqueue("late"))
        XCTAssertEqual(request.drain(), "")
    }
}
