import XCTest
@testable import HarnessCore

final class PlanModeTests: XCTestCase {
    func testPlanCommandCarriesItsTask() {
        XCTAssertEqual(PlanMode.task("/plan clean up my downloads"), "clean up my downloads")
        XCTAssertEqual(PlanMode.task("  /PLAN   move the VM\nto the SSD "), "move the VM\nto the SSD")
        XCTAssertNil(PlanMode.task("/plan"))
        XCTAssertNil(PlanMode.task("/plan   "))
        XCTAssertNil(PlanMode.task("/planner draw a chart"))
        XCTAssertNil(PlanMode.task("plan my week"))
    }

    func testGoalAndPlanAcceptOnlyLeadingCommandsAfterWhitespace() {
        let planning = ClientServer.goalOrPlan("\u{3000}\t/PLAN   проверить Café")
        XCTAssertEqual(planning.plan, "проверить Café")
        XCTAssertNil(planning.goal)

        let setting = ClientServer.goalOrPlan("\u{00A0}/GOAL finish --turns=4\n\n[context]")
        XCTAssertEqual(setting.goal, .set(condition: "finish", turns: 4, seconds: GoalCommand.defaultSeconds))
        XCTAssertNil(setting.plan)

        for text in ["Review /plan later", "\u{200D}/goal status", "／plan draft", " \n ", "/planner task"] {
            let result = ClientServer.goalOrPlan(text)
            XCTAssertNil(result.goal)
            XCTAssertNil(result.plan)
        }
    }

    func testMixedCaseCommandsPreserveLongTaskTextAndRequireASeparator() {
        let task = String(repeating: "Check Café и отчёт. ", count: 60) + "Done"
        XCTAssertEqual(ClientServer.goalOrPlan("/pLaN\t" + task).plan, task)
        XCTAssertEqual(
            ClientServer.goalOrPlan("/gOaL " + task + " --turns 3").goal,
            .set(condition: task, turns: 3, seconds: GoalCommand.defaultSeconds)
        )
        XCTAssertNil(ClientServer.goalOrPlan("/plan\u{301} " + task).plan)
        XCTAssertNil(ClientServer.goalOrPlan("/goalkeeper " + task).goal)
    }

    func testPlanPromptAsksForTheParseableFormatBeforeTheTask() {
        let prompt = PlanMode.prompt("book a table")
        XCTAssertTrue(prompt.hasPrefix("[Plan mode"))
        XCTAssertTrue(prompt.hasSuffix("\n\nbook a table"))
        XCTAssertTrue(prompt.contains("```plan\nTitle: <short title>\n1. <first step>"))
        XCTAssertTrue(prompt.contains("Run Plan"))
    }

    func testPlanIsSuggestedWithTheOtherCommands() {
        let suggested = ClientServer.suggestedCommands
        XCTAssertEqual(suggested.filter { $0.command == "plan" }.count, 1)
        XCTAssertEqual(suggested.first { $0.command == "plan" }?.description, "Plan first, run after you approve")
        XCTAssertNil(ClientServer.commands.first { $0.names.contains("plan") })
    }
}
