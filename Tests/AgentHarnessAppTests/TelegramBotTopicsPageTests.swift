import HarnessCore
import LoomCore
import XCTest
@testable import AgentHarnessApp

@MainActor
final class TelegramBotTopicsPageTests: XCTestCase {
    private func state(_ status: TelegramBotStatus) -> [String: Value] {
        let controller = HarnessController.preview(SettingsPagesTests.states[2].1)
        controller.telegramBot = status
        let page = TelegramLoomPage(
            controller: controller,
            state: TelegramPageState(),
            activity: TelegramActivityFeed(url: URL(fileURLWithPath: "/nonexistent/telegram-actions.log")),
            invalidate: {}
        )
        return page.makeState()
    }

    func testAnInFlightRetryDoesNotClaimTheBotIsConnected() {
        var bot = TelegramBotStatus()
        bot.enabled = true
        bot.hasToken = true
        bot.bot = "testbot"
        bot.state = .polling
        XCTAssertTrue(bot.connected)
        let connected = TelegramSettingsPage.botStatus(bot)
        bot.disconnectedSince = Date()
        XCTAssertFalse(bot.connected)
        let retrying = TelegramSettingsPage.botStatus(bot)
        XCTAssertNotEqual(retrying, connected)
        XCTAssertEqual(state(bot)["botStatus"], .string(retrying))
        bot.disconnectedSince = nil
        XCTAssertEqual(TelegramSettingsPage.botStatus(bot), connected)
    }

    func testTheTopicsSwitchShowsItsOptionsOnlyWhileTopicsAreOn() {
        var status = TelegramBotStatus()
        status.hasToken = true
        status.enabled = true
        status.state = .polling
        status.bot = "dictator_test_bot"
        let off = state(status)
        XCTAssertEqual(off["botHasToken"], .bool(true))
        XCTAssertEqual(off["botTopicsEnabled"], .bool(false))

        status.topics = TelegramBotTopics(enabled: true, usersCreate: true, sidebar: false)
        let on = state(status)
        XCTAssertEqual(on["botHasToken"], .bool(true))
        XCTAssertEqual(on["botTopicsEnabled"], .bool(true))
        XCTAssertEqual(on["botTopicsUsersCreate"], .bool(true))
        XCTAssertEqual(on["botTopicsSidebar"], .bool(false))

        status.hasToken = false
        let noToken = state(status)
        XCTAssertEqual(noToken["botHasToken"], .bool(false), "there is no bot to set up without a token")
    }
}
