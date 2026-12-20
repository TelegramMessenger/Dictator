import XCTest
@testable import HarnessCore

final class MediaLinesTests: XCTestCase {
    func testMediaLinesAreRemovedAndTheirPathsKept() {
        let reply = "Первый снимок чёрной дыры M87*.\n\nMEDIA:/home/hermes/.hermes/cache/scratch/black-hole.jpg"
        let parsed = AgentLink.mediaLines(reply)
        XCTAssertEqual(parsed.text, "Первый снимок чёрной дыры M87*.")
        XCTAssertEqual(parsed.paths, ["/home/hermes/.hermes/cache/scratch/black-hole.jpg"])
    }

    func testSeveralAndQuotedMediaLines() {
        let parsed = AgentLink.mediaLines("Here:\n`MEDIA: ~/images/a.png`\n  MEDIA:/tmp/b.pdf\nDone")
        XCTAssertEqual(parsed.paths, ["~/images/a.png", "/tmp/b.pdf"])
        XCTAssertEqual(parsed.text, "Here:\nDone")
    }

    func testMultilineReplyWithoutAMarkerKeepsItsOriginalBytes() {
        let reply = "\r\nMarkdown with Cafe\u{301}\n\n  Maybe print ME\u{301}DIA: \t\n"
        let parsed = AgentLink.mediaLines(reply)
        XCTAssertEqual(Array(parsed.text.utf8), Array(reply.utf8))
        XCTAssertTrue(parsed.paths.isEmpty)
    }

    func testReplyStreamHidesMediaLinesAndStillRequestsTheFiles() throws {
        for newline in ["\n", "\r\n"] {
            let hermes = FakeHermes()
            let first = "First" + newline + "  `ME"
            let chunk = try JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": first]]]])
            hermes.events = { _ in "data: " + String(decoding: chunk, as: UTF8.self) + "\n\n" }
            let reply = ["DIA: ~/images/a.png`", "MEDIA:/reports/b.pdf", "Last"].joined(separator: newline)
            hermes.answer = { text, _ in text == "Show files" ? reply : "NO_REPLY" }
            let link = AgentLink(apiKey: UUID().uuidString, sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
            XCTAssertTrue(link.waitUntilReady(timeout: 5))
            var shown = ""
            let result = try link.message(chat: "42", text: "Show files", onDelta: { shown += $0 })
            XCTAssertEqual(result.text, "First" + newline + "Last")
            XCTAssertEqual(shown, result.text)
            let calls = hermes.requests.filter { $0.path == "/v1/chat/completions" }
            XCTAssertEqual(calls.count, 2)
            let request = try XCTUnwrap(calls.last)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
            let prompt = (body["messages"] as? [[String: String]])?.last?["content"]
            XCTAssertEqual(prompt, AgentLink.mediaFollowUp(["~/images/a.png", "/reports/b.pdf"]))
        }
    }

    func testTextWithoutMediaPathsIsUntouched() {
        let reply = "Use MEDIA: lines? No.\nMEDIA: is a Hermes tag"
        let parsed = AgentLink.mediaLines(reply)
        XCTAssertEqual(parsed.text, reply)
        XCTAssertTrue(parsed.paths.isEmpty)
    }

    func testAReplyThatWasOnlyMediaBecomesEmpty() {
        let parsed = AgentLink.mediaLines("MEDIA:/tmp/x.jpg")
        XCTAssertEqual(parsed.text, "")
        XCTAssertEqual(parsed.paths, ["/tmp/x.jpg"])
    }
}
