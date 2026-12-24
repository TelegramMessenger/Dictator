import XCTest
@testable import HarnessCore

final class SentFilesTests: XCTestCase {
    private func sendFile(_ broker: ActionBroker, chat: String, data: Data) throws -> [String: Any] {
        let params = try JSONSerialization.data(withJSONObject: ["chat": chat, "name": "nick.html", "data": data.base64EncodedString(), "caption": "Генератор ников"])
        guard case let .success(body) = broker.call(action: "send_file", paramsJSON: params, fromAgent: true, account: "42") else {
            XCTFail("send_file should succeed")
            return [:]
        }
        return (try JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }

    func testTheSameFileIsNotSentTwiceToTheSameChat() throws {
        let broker = ActionBroker(journal: Journal(url: nil))
        let app = FakeApp(broker: broker) { request in
            guard request.action == "send_file" else {
                return .failure("unexpected")
            }
            let target = (request.json["params"] as? [String: Any])?["chat"] as? String ?? ""
            return .success((try? JSONSerialization.data(withJSONObject: ["sent": "nick.html", "chat": ["title": target]])) ?? Data())
        }
        defer { app.stop() }
        app.waitUntilConnected()
        let page = Data("<html>nick</html>".utf8)
        let first = try sendFile(broker, chat: "vl", data: page)
        XCTAssertEqual(first["sent"] as? String, "nick.html")
        let second = try sendFile(broker, chat: "VL ", data: page)
        XCTAssertEqual(second["already_sent"] as? Bool, true)
        XCTAssertTrue((second["note"] as? String ?? "").contains("already sent to “vl”"))
        XCTAssertEqual(app.handled.count, 1, "the repeat never reached Telegram")
        _ = try sendFile(broker, chat: "anna", data: page)
        _ = try sendFile(broker, chat: "vl", data: Data("<html>v2</html>".utf8))
        XCTAssertEqual(app.handled.count, 3, "another chat or another file still goes out")
    }

    func testSameContentWithDifferentNameCanBeSentAgain() throws {
        let broker = ActionBroker(journal: Journal(url: nil))
        let app = FakeApp(broker: broker) { request in
            guard request.action == "send_file" else {
                return .failure("unexpected")
            }
            let params = (request.json["params"] as? [String: Any]) ?? [:]
            let name = params["name"] as? String ?? ""
            let target = params["chat"] as? String ?? ""
            return .success((try? JSONSerialization.data(withJSONObject: ["sent": name, "chat": ["title": target]])) ?? Data())
        }
        defer { app.stop() }
        app.waitUntilConnected()
        let content = Data("test".utf8)
        let first = try JSONSerialization.data(withJSONObject: ["chat": "vl", "name": "test-md-1.md", "data": content.base64EncodedString(), "caption": ""])
        guard case let .success(body1) = broker.call(action: "send_file", paramsJSON: first, fromAgent: true, account: "42") else {
            XCTFail("first send should succeed")
            return
        }
        XCTAssertEqual(((try? JSONSerialization.jsonObject(with: body1)) as? [String: Any])?["sent"] as? String, "test-md-1.md")
        let second = try JSONSerialization.data(withJSONObject: ["chat": "vl", "name": "test-txt-1.txt", "data": content.base64EncodedString(), "caption": ""])
        guard case let .success(body2) = broker.call(action: "send_file", paramsJSON: second, fromAgent: true, account: "42") else {
            XCTFail("same content with a different name should still be sendable")
            return
        }
        let result = (try? JSONSerialization.jsonObject(with: body2)) as? [String: Any] ?? [:]
        XCTAssertEqual(result["sent"] as? String, "test-txt-1.txt")
        XCTAssertNil(result["already_sent"])
        XCTAssertEqual(app.handled.count, 2, "a different file name means a different attachment")
    }

    func testPendingAndDeclinedFileSendsCanBeRetried() throws {
        let broker = ActionBroker(journal: Journal(url: nil))
        var responses: [ActionOutcome] = [
            .success(Data(#"{"drafted":"nick.html","awaiting_user":true}"#.utf8)),
            .failure("declined"),
            .success(Data(#"{"sent":"nick.html"}"#.utf8))
        ]
        let app = FakeApp(broker: broker) { _ in responses.removeFirst() }
        defer { app.stop() }
        app.waitUntilConnected()
        let file = Data("nick".utf8)
        let params = try JSONSerialization.data(withJSONObject: ["chat": "vl", "name": "nick.html", "data": file.base64EncodedString()])
        let pending = try sendFile(broker, chat: "vl", data: file)
        XCTAssertEqual(pending["awaiting_user"] as? Bool, true)
        XCTAssertNil(broker.sentFiles.earlier(chat: "42", digest: SentFiles.digest(file), target: nil))
        XCTAssertEqual(broker.call(action: "send_file", paramsJSON: params, fromAgent: true, account: "42"), .failure("declined"))
        XCTAssertNil(broker.sentFiles.earlier(chat: "42", digest: SentFiles.digest(file), target: nil))
        XCTAssertEqual(try sendFile(broker, chat: "vl", data: file)["sent"] as? String, "nick.html")
        XCTAssertEqual(app.handled.count, 3)
    }

    func testFailedSendsAndOldSendsDontBlock() {
        let ledger = SentFiles()
        let digest = SentFiles.digest(Data([1, 2, 3]))
        let then = Date(timeIntervalSince1970: 1_000_000)
        ledger.note(chat: "42", digest: digest, target: "vl", text: "sent", now: then)
        XCTAssertNotNil(ledger.earlier(chat: "42", digest: digest, target: "vl", now: then.addingTimeInterval(60)))
        XCTAssertNotNil(ledger.earlier(chat: "42", digest: digest, target: nil, now: then.addingTimeInterval(60)), "the card is already in the AI chat")
        XCTAssertNil(ledger.earlier(chat: "42", digest: digest, target: "anna", now: then.addingTimeInterval(60)))
        XCTAssertNil(ledger.earlier(chat: "7", digest: digest, target: "vl", now: then.addingTimeInterval(60)))
        XCTAssertNil(ledger.earlier(chat: "42", digest: digest, target: "vl", now: then.addingTimeInterval(SentFiles.window + 1)))
        XCTAssertNil(ActionBroker.sentFile(action: "send_message", params: ["chat": "vl", ActionBroker.accountParameter: "42"]))
        XCTAssertNil(ActionBroker.sentFile(action: "send_file", params: ["chat": "vl", "data": Data([1]).base64EncodedString()]), "without the calling chat there's nothing to compare")
        XCTAssertEqual(ActionBroker.sentFile(action: "send_file", params: ["chat": "vl", "topic": 5, "data": Data([1]).base64EncodedString(), ActionBroker.accountParameter: "42"])?.target, "vl#5")
    }
}
