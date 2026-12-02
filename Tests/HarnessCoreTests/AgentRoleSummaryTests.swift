import Foundation
import XCTest
@testable import HarnessCore

final class AgentRoleSummaryTests: XCTestCase {
    func testRoleSummariesKeepTheFirstNonblankSentenceAcrossLineEndings() {
        for separator in ["\n", "\r", "\r\n", "\u{0085}", "\u{000B}", "\u{000C}", "\u{2028}", "\u{2029}"] {
            let instructions = ["", "  \t", "  Check the fixtures. Keep each result.  ", "Next line"].joined(separator: separator)
            XCTAssertEqual(CustomAgent.role(instructions), "Check the fixtures")
        }
        XCTAssertEqual(CustomAgent.role(" \n\t "), "")
        XCTAssertEqual(CustomAgent.role(".Lead with the result. Add details."), "Lead with the result")
        let role = String(repeating: "é", count: 100)
        XCTAssertEqual(CustomAgent.role(role + "\nSecond line"), String(role.prefix(89)) + "…")
    }

    func testGroupPromptUsesOneRoleLinePerPeerAndKeepsTheCurrentAgentsInstructions() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let own = "Check the samples.\nKeep the full instructions for this role."
        let agent = CustomAgent(id: 1, name: "Reviewer", instructions: own, created: date)
        let peer = CustomAgent(id: 2, name: "Reader", instructions: "\n Collect reports. Compare the totals.\nUse the full export.", created: date)
        let prompt = agent.groupPrompt("Review the sample", members: [agent, peer], named: false)
        XCTAssertTrue(prompt.contains("Reader (Collect reports)"))
        XCTAssertTrue(prompt.contains(own))
        XCTAssertFalse(prompt.contains("Use the full export"))
    }
}
