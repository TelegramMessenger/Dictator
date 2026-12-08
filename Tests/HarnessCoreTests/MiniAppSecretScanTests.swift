import XCTest
@testable import HarnessCore

final class MiniAppSecretScanTests: XCTestCase {
    let githubToken = "a GitHub token"

    func problem(_ text: String, secrets: [String: String] = [:]) -> String? {
        return MiniAppTemplate.secretProblem("the page", text, secrets: secrets)
    }

    func testATokenSplitAcrossConcatenatedLiteralsIsFlagged() {
        XCTAssertEqual(problem("const key = 'ghp_abcdefghijklmnop' + 'qrstuvwxyz0123456789ABCD';"), "the page contains what looks like \(githubToken)")
        XCTAssertEqual(problem("const key = 'ghp_abcdefghijklmnop'+\"qrstuvwxyz0123456789ABCD\";"), "the page contains what looks like \(githubToken)")
        XCTAssertEqual(problem("const key = 'ghp_abcdefghijklmnop' + 'qrstuvwxyz' + `0123456789ABCD`;"), "the page contains what looks like \(githubToken)")
    }

    func testATokenSplitAcrossLinesWithDoubleQuotesIsFlagged() {
        let text = "const key = \"ghp_abcdefghijklmnop\"\n    +\n    \"qrstuvwxyz0123456789ABCD\";"
        XCTAssertEqual(problem(text), "the page contains what looks like \(githubToken)")
    }

    func testATokenSplitByATemplateInterpolationIsFlagged() {
        XCTAssertEqual(problem("const key = `ghp_abcdefghijklmnop${'qrstuvwxyz0123456789ABCD'}`;"), "the page contains what looks like \(githubToken)")
        XCTAssertEqual(problem("const key = `ghp_abcdefghijklmnop${ \"qrstuvwxyz0123456789ABCD\" }`;"), "the page contains what looks like \(githubToken)")
    }

    func testAKnownSecretSplitAcrossConcatenatedLiteralsNamesTheSecret() {
        let secrets = ["OTHER_KEY": "plain-secret-value-1234"]
        XCTAssertEqual(problem("const key = 'plain-secret-' + 'value-1234';", secrets: secrets), "the page contains the secret OTHER_KEY")
        XCTAssertEqual(problem("const key = 'plain-secret-value-1234';", secrets: secrets), "the page contains the secret OTHER_KEY")
    }

    func testOrdinaryConcatenationIsNotFlagged() {
        XCTAssertNil(problem("const a = 'hello' + 'world';"))
        XCTAssertNil(problem("const a = `x${'y'}z`; const b = \"a\"\n+ \"b\";", secrets: ["OTHER_KEY": "plain-secret-value-1234"]))
    }
}
