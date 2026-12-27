import XCTest
import SwiftSignalKit
import TelegramCore
@testable import LocalAgent

final class LocalAgentMessageLookupTests: LocalAgentTestCase {
    func testPrivateChannelIsNotAnEmptyHistory() {
        var error: LocalAgentActionError?
        let disposable = TelegramAgentEnvironment.messageLookup(.fail(.privateChannel)).start(next: { result in
            if case let .failure(reason) = result {
                error = reason
            }
        })
        disposable.dispose()
        XCTAssertEqual(error, .failed("That chat isn't available."))
    }

    func testProgressDoesNotMaskAnEmptySuccessfulLookup() {
        var counts: [Int] = []
        let source = Signal<GetMessagesResult, GetMessagesError>.single(.progress) |> then(.single(.result([])))
        let disposable = TelegramAgentEnvironment.messageLookup(source).start(next: { result in
            if case let .success(messages) = result {
                counts.append(messages.count)
            }
        })
        disposable.dispose()
        XCTAssertEqual(counts, [0])
    }
}
