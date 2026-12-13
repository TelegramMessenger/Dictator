import Foundation
import XCTest
@testable import HarnessCore

private final class DNSFailureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
    }

    override func stopLoading() {}
}

final class ChatGPTSignInTests: XCTestCase {
    private func exchangeFailure(fetch: @escaping ChatGPTAccount.Fetch) -> String {
        let store = MemoryChatGPTStore()
        let account = ChatGPTAccount(store: store, fetch: fetch)
        let attempt = account.beginSignIn(redirectURI: "http://127.0.0.1:23456/auth/callback")
        let result = account.completeSignIn(attempt, callback: ["state": attempt.state, "code": "private-code", "client_id": "oaiapp_test"])
        guard case let .failure(error) = result else {
            XCTFail("The token exchange succeeded")
            return ""
        }
        XCTAssertNil(store.load())
        XCTAssertFalse(error.message.contains("private-code"))
        XCTAssertFalse(error.message.contains(attempt.verifier))
        return error.message
    }

    func testTokenExchangeReportsHTTPAndOAuthErrors() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let replies = [
            (400, #"{"error":"invalid_grant","error_description":"private-code"}"#, "HTTP 400, invalid_grant"),
            (401, #"{"error":{"code":"invalid_client","message":"private-code"}}"#, "HTTP 401, invalid_client"),
            (403, "", "HTTP 403"),
            (503, "<html>private-code</html>", "HTTP 503"),
            (400, #"{"error":"private-code"}"#, "HTTP 400")
        ]
        for (status, body, expected) in replies {
            StubProtocol.respond = { _ in (status, [:], Data(body.utf8)) }
            let message = exchangeFailure { try LLMKeyValidator.httpResponse($0, session: session) }
            XCTAssertTrue(message.contains(expected), message)
            XCTAssertFalse(message.contains("internet"), message)
        }
    }

    func testIncompleteTokenResponsesNeverCountAsSignedIn() {
        for body in ["not JSON", "{}", #"{"access_token":"private-code","refresh_token":"","id_token":"id"}"#] {
            let message = exchangeFailure { _ in (200, Data(body.utf8)) }
            XCTAssertEqual(message, CoreL10n.string("chatGPTAccount.incompleteSignInResponse", language: "en"))
        }
    }

    func testDeadlineKeepsARefusalWhoseBodyNeverFinishes() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        StubProtocol.respond = { _ in (403, ["Content-Type": "application/json"], Data()) }
        StubProtocol.silentRequests = 1
        let message = exchangeFailure { request in
            var request = request
            request.timeoutInterval = 0
            return try LLMKeyValidator.httpResponse(request, session: session)
        }
        XCTAssertTrue(message.contains("HTTP 403"), message)
    }

    func testURLSessionFailureReachesTheSignInMessage() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DNSFailureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let message = exchangeFailure { try LLMKeyValidator.httpResponse($0, session: session) }
        XCTAssertTrue(message.contains("auth.openai.com"), message)
        XCTAssertTrue(message.contains("DNS"), message)
        XCTAssertTrue(message.contains("-1003"), message)
    }

    func testTimeoutAndAuthenticationChallengeHaveDistinctMessages() {
        let timedOut = exchangeFailure { _ in throw URLError(.timedOut) }
        XCTAssertTrue(timedOut.contains("timed out"), timedOut)
        let auth = exchangeFailure { _ in throw URLError(.userAuthenticationRequired) }
        XCTAssertTrue(auth.contains("Authentication"), auth)
        XCTAssertTrue(auth.contains("-1013"), auth)
        let offline = exchangeFailure { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertTrue(offline.contains("internet connection"), offline)
    }

    func testBrowserOnlyConfirmsAnExchangedAndVerifiedPlan() throws {
        let key = try TestRSAKey()
        for (status, scope) in [(nil, ""), (401, ""), (200, "openid"), (200, ChatGPTAccount.planScope)] as [(Int?, String)] {
            let store = MemoryChatGPTStore()
            var nonce = ""
            var redirect = ""
            let account = ChatGPTAccount(store: store) { request in
                if request.url?.absoluteString == ChatGPTAccount.jwksURL {
                    return (200, key.jwks)
                }
                XCTAssertEqual(request.url?.absoluteString, ChatGPTAccount.tokenURL)
                let form = ChatGPTLoopback.parse(query: String(decoding: request.httpBody ?? Data(), as: UTF8.self))
                XCTAssertEqual(form["redirect_uri"], redirect)
                guard let status else { throw URLError(.networkConnectionLost) }
                if status == 401 { return (401, Data(#"{"error":"invalid_grant"}"#.utf8)) }
                let token = key.sign(["aud": "oaiapp_test", "iss": ChatGPTAccount.issuer, "nonce": nonce, "sub": "me", "exp": Date().timeIntervalSince1970 + 600])
                let tokens = ["access_token": "access", "refresh_token": "refresh", "id_token": token, "scope": scope]
                return (200, try JSONSerialization.data(withJSONObject: tokens))
            }
            let page = expectation(description: "loopback page")
            let canUsePlan = scope == ChatGPTAccount.planScope
            let signIn = ChatGPTSignIn(account: account) { url in
                let query = ChatGPTLoopback.parse(query: url.query ?? "")
                nonce = query["nonce"]!
                redirect = query["redirect_uri"]!
                let callback = URL(string: redirect + "?state=" + query["state"]! + "&code=private-code&client_id=oaiapp_test")!
                URLSession.shared.dataTask(with: callback) { data, _, error in
                    XCTAssertNil(error)
                    XCTAssertEqual(String(decoding: data ?? Data(), as: UTF8.self), ChatGPTLoopback.page(succeeded: canUsePlan))
                    page.fulfill()
                }.resume()
            }
            let result = signIn.run(timeout: 5)
            if status != 200 {
                XCTAssertThrowsError(try result.get())
                XCTAssertNil(store.load())
            } else {
                XCTAssertEqual(try result.get().canUsePlan, canUsePlan)
                XCTAssertEqual(store.load()?.canUsePlan, canUsePlan)
            }
            wait(for: [page], timeout: 5)
        }
    }
}
