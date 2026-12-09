import XCTest
@testable import HarnessCore

final class DictationHarvestTests: XCTestCase {
    private func tally(_ replies: [String], source: Int = 0) -> DictationHarvest.Tally {
        var tally = DictationHarvest.Tally()
        for reply in replies {
            tally.add(reply, source: source)
        }
        return tally
    }

    private func harvest(_ replies: [String]) -> [String] {
        DictationHarvest.result(tally(replies), titles: ["Claude Code"], existing: []).candidates.map(\.term.written)
    }

    private func thrice(_ text: String) -> [String] {
        ["сейчас", "завтра", "потом"].map { "\(text) \($0)" }
    }

    private func thriceLatin(_ text: String) -> [String] {
        ["now", "today", "later"].map { "use \(text) \($0)" }
    }

    func testTokensAndCleaning() {
        XCTAssertNil(DictationHarvest.cleaned("!ls -la"))
        XCTAssertEqual(harvest(thrice("!ls -la HLTB")), [])
        XCTAssertEqual(DictationHarvest.tokens(DictationHarvest.cleaned("/review открой worktree") ?? ""), ["открой", "worktree"])
        XCTAssertEqual(harvest(thrice("/review открой worktree")), ["worktree"])
        XCTAssertEqual(DictationHarvest.tokens(DictationHarvest.cleaned("[Pasted text #1 +40 lines] глянь") ?? ""), ["глянь"])
        XCTAssertEqual(DictationHarvest.tokens(DictationHarvest.cleaned("[Image #2]") ?? "x"), [])
        XCTAssertEqual(DictationHarvest.tokens(DictationHarvest.cleaned("до ```let OlmaBek = HLTB``` после") ?? ""), ["до", "после"])
        XCTAssertEqual(harvest(thrice("глянь [Pasted text #1 +40 lines] [Image #2] ```OlmaBek HLTB```")), [])
        XCTAssertEqual(harvest(thrice("глянь abc/DEF123+xyz==")), [])
        XCTAssertEqual(harvest(["глянь `OlmaBek` сейчас", "глянь **OlmaBek** завтра", "глянь `OlmaBek's` потом"]), ["OlmaBek"])
        XCTAssertEqual(DictationHarvest.tokens("`OlmaBek's` Claude’s"), ["OlmaBek", "Claude"])
        XCTAssertEqual(harvest(thrice("открой _worktree_")), ["worktree"])
        XCTAssertEqual(DictationHarvest.tokens("_access_token_"), ["access_token"])
    }

    func testLatinIsland() {
        XCTAssertEqual(harvest(thrice("открой worktree в Claude Code")), ["worktree", "Claude Code"])
        XCTAssertEqual(harvest(thrice("запусти alpha beta gamma delta")), [])
        let english = tally(["open the file now", "open the file today", "open the file later"])
        XCTAssertTrue(english.islands.isEmpty)
        XCTAssertTrue(english.counts.isEmpty)
        XCTAssertEqual(harvest(thrice("откати на 1044202c")), [])
        XCTAssertEqual(harvest(thrice("e.g. так")), [])
        XCTAssertEqual(harvest(thrice("встреча 09.12")), [])
        let file = tally(thrice("открой file 1"))
        XCTAssertEqual(file.counts["file"], 3)
        XCTAssertTrue(file.islands.contains("file"))
        XCTAssertNil(file.counts["file 1"])
        XCTAssertEqual(harvest(thrice("положи в S3")), ["S3"])
    }

    func testMixedCaseAcronymDigit() {
        for term in ["OlmaBek", "HLTB", "v2RayTun", "CLAUDE.md", "S3", "H264", "o3", "M2", "4K"] {
            XCTAssertEqual(harvest(thriceLatin(term)), [term], term)
        }
        for noise in ["12345", "1044202c", "4.5", "09.12", "192.168.1.10", "e.g."] {
            XCTAssertEqual(harvest(thriceLatin(noise)), [], noise)
        }
        XCTAssertEqual(harvest(thrice("т.е. так")), [])
        XCTAssertEqual(harvest(["Вчера Ромашкин сказал про дом", "Вчера Ромашкин сказал про сад", "Вчера Ромашкин сказал про лес"]), [])
    }

    func testThresholdAndDedup() {
        let fivefold = "OlmaBek OlmaBek OlmaBek OlmaBek OlmaBek"
        XCTAssertEqual(harvest(["глянь \(fivefold) сейчас", "глянь \(fivefold) завтра"]), [])
        XCTAssertEqual(harvest(thrice("глянь OlmaBek")), ["OlmaBek"])
        XCTAssertEqual(harvest(Array(repeating: "глянь OlmaBek сейчас", count: 3)), [])
        XCTAssertEqual(harvest(["глянь `OlmaBek` сейчас", "глянь OlmaBek сейчас", "глянь **OlmaBek** сейчас"]), [])
    }

    func testCaseVariantsAndOrigin() {
        let replies = ["глянь olmabek утром"] + thrice("глянь OlmaBek")
        let found = DictationHarvest.result(tally(replies), titles: ["Claude Code"], existing: []).candidates
        XCTAssertEqual(found.map(\.term.written), ["OlmaBek"])
        XCTAssertEqual(found.map(\.origin), ["Claude Code · 4"])

        var mixed = DictationHarvest.Tally()
        mixed.add("глянь HLTB сейчас", source: 0)
        mixed.add("глянь HLTB завтра", source: 2)
        mixed.add("глянь HLTB потом", source: 1)
        mixed.add("глянь HLTB вечером", source: 2)
        let origins = DictationHarvest.result(mixed, titles: ["Claude Code", "Codex", "Claude Code"], existing: []).candidates.map(\.origin)
        XCTAssertEqual(origins, ["Claude Code, Codex · 4"])
    }
}
