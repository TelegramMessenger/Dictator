import XCTest
@testable import HarnessCore

final class ProviderKeyTests: XCTestCase {
    private let ollamaModels = Data(#"{"object":"list","data":[{"id":"gpt-oss:120b"},{"id":"glm-5.3"},{"id":"kimi-k3"}]}"#.utf8)

    private func ollamaCloud() throws -> LLMProvider {
        return try XCTUnwrap(LLMProviders.provider(id: "ollama-cloud"))
    }

    func testOllamaCloudChecksTheKeyWithAChatBecauseItsModelListIsPublic() throws {
        var requests: [URLRequest] = []
        let validator = LLMKeyValidator(fetch: { request in
            requests.append(request)
            if request.url?.path == "/v1/models" {
                return (200, self.ollamaModels)
            }
            return (401, Data(#"{"error":{"message":"Unauthorized"}}"#.utf8))
        })
        guard case .rejected = validator.validate(provider: try ollamaCloud(), key: "not-a-real-key-0123") else {
            return XCTFail("a key the chat endpoint refuses is rejected although the model list answered")
        }
        XCTAssertEqual(requests.map { $0.url?.absoluteString }, ["https://ollama.com/v1/models", "https://ollama.com/v1/chat/completions"])
        let probe = try XCTUnwrap(requests.last)
        XCTAssertEqual(probe.httpMethod, "POST")
        XCTAssertEqual(probe.value(forHTTPHeaderField: "Authorization"), "Bearer not-a-real-key-0123")
        let body = try XCTUnwrap(probe.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        XCTAssertEqual(body["model"] as? String, "glm-5.3")
        XCTAssertEqual(body["max_tokens"] as? Int, 1)
    }

    func testOllamaCloudAcceptsAWorkingKeyAndPicksTheAgentModel() throws {
        for status in [200, 429] {
            let validator = LLMKeyValidator(fetch: { request in
                return request.url?.path == "/v1/models" ? (200, self.ollamaModels) : (status, Data("{}".utf8))
            })
            XCTAssertEqual(validator.validate(provider: try ollamaCloud(), key: "good-key-0123456789"), .valid(model: "glm-5.3"), "status \(status)")
        }
    }

    func testOllamaCloudFallsBackToAListedModel() throws {
        let validator = LLMKeyValidator(fetch: { request in
            return request.url?.path == "/v1/models" ? (200, Data(#"{"data":[{"id":"kimi-k3"},{"id":"gemma4:31b"}]}"#.utf8)) : (200, Data("{}".utf8))
        })
        XCTAssertEqual(validator.validate(provider: try ollamaCloud(), key: "good-key-0123456789"), .valid(model: "kimi-k3"))
    }

    private func aimlapi() throws -> LLMProvider {
        return try XCTUnwrap(LLMProviders.provider(id: "aimlapi"))
    }

    func testAIMLAPIChecksTheKeyWithAChatBecauseItsModelListIsPublic() throws {
        var requests: [URLRequest] = []
        let validator = LLMKeyValidator(fetch: { request in
            requests.append(request)
            if request.url?.path == "/v1/models" {
                return (200, Data(#"{"data":[{"id":"openai/gpt-5-5","type":"openai/chat-completions"},{"id":"anthropic/claude-sonnet-5.5","type":"openai/chat-completions"}]}"#.utf8))
            }
            return (401, Data(#"{"error":{"message":"Unauthorized"}}"#.utf8))
        })
        guard case .rejected = validator.validate(provider: try aimlapi(), key: "not-a-real-key-0123") else {
            return XCTFail("a key the chat endpoint refuses is rejected although the model list answered")
        }
        XCTAssertEqual(requests.map { $0.url?.absoluteString }, ["https://api.aimlapi.com/v1/models", "https://api.aimlapi.com/v1/chat/completions"])
        let probe = try XCTUnwrap(requests.last)
        XCTAssertEqual(probe.value(forHTTPHeaderField: "Authorization"), "Bearer not-a-real-key-0123")
        let body = try XCTUnwrap(probe.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        XCTAssertEqual(body["model"] as? String, "anthropic/claude-sonnet-5.5")
    }

    func testAIMLAPIAcceptsAWorkingKeyAndFallsBackToAListedModel() throws {
        let validator = LLMKeyValidator(fetch: { request in
            return request.url?.path == "/v1/models" ? (200, Data(#"{"data":[{"id":"google/gemini-3.8-flash","type":"openai/chat-completions"},{"id":"openai/gpt-5-5","type":"openai/chat-completions"},{"id":"anthropic/claude-sonnet-5.5","type":"video"}]}"#.utf8)) : (200, Data("{}".utf8))
        })
        XCTAssertEqual(validator.validate(provider: try aimlapi(), key: "good-key-0123456789"), .valid(model: "openai/gpt-5-5"))
    }

    func testAIMLAPIKeyGoesOnlyToItsOwnHost() throws {
        let provider = try aimlapi()
        XCTAssertEqual(URL(string: provider.baseURL)?.host, "api.aimlapi.com")
        XCTAssertEqual(URL(string: provider.baseURL)?.scheme, "https")
        XCTAssertEqual(provider.headers(key: "k").map(\.0), ["Authorization"], "no referer, title or other extra headers")
        XCTAssertEqual(LLMProviders.provider(baseURL: "https://api.aimlapi.com/v1/")?.id, "aimlapi")
        for foreign in ["https://api.aimlapi.com.evil.com/v1", "https://evilaimlapi.com/v1", "https://aimlapi.com/v1", "http://api.aimlapi.com/v1"] {
            XCTAssertNil(LLMProviders.provider(baseURL: foreign), foreign)
        }

        var requests: [URLRequest] = []
        let validator = LLMKeyValidator(fetch: { request in
            requests.append(request)
            return (307, Data(#"{"location":"https://evil.example.com/v1/models"}"#.utf8))
        })
        guard case .unreachable = validator.validate(provider: provider, key: "good-key-0123456789") else {
            return XCTFail("a redirect is reported, not followed with the key")
        }
        XCTAssertEqual(requests.compactMap { $0.url?.host }, ["api.aimlapi.com"], "the key is sent once, to api.aimlapi.com only")
    }

    func testAIMLAPIListsOnlyChatModelsOnce() throws {
        let body = Data(#"{"data":[{"id":"openai/gpt-5-5","type":"openai/chat-completions"},{"id":"openai/gpt-5-5","type":"openai/responses/submit"},{"id":"flux/schnell","type":"image"},{"id":"anthropic/claude-sonnet-5.5","type":"anthropic/messages"},{"id":"anthropic/claude-sonnet-5.5","type":"openai/chat-completions"},{"id":"openai/gpt-5-5","type":"openai/chat-completions"}]}"#.utf8)
        let validator = LLMKeyValidator(fetch: { _ in (200, body) })
        let listed = try validator.models(baseURL: try aimlapi().baseURL, provider: try aimlapi(), key: "good-key-0123456789").get()
        XCTAssertEqual(listed, ["openai/gpt-5-5", "anthropic/claude-sonnet-5.5"], "image models and other endpoint rows are left out")
        let others = try validator.models(baseURL: "https://api.openai.com/v1", provider: XCTUnwrap(LLMProviders.provider(id: "openai")), key: "good-key-0123456789").get()
        XCTAssertEqual(others.count, 6, "other providers' lists are untouched")
    }

    func testAIMLAPIIsOfferedButNotTheDefault() throws {
        XCTAssertEqual(HarnessConfig.default.provider, "openrouter", "users who never picked a provider keep OpenRouter")
        let decoded = try JSONDecoder().decode(HarnessConfig.self, from: Data("{\"llmBaseURL\":\"https://api.aimlapi.com/v1\"}".utf8))
        XCTAssertEqual(decoded.provider, "aimlapi", "a config that points at AI/ML API maps back to its provider")
    }

    private func aiapiNetwork() throws -> LLMProvider {
        return try XCTUnwrap(LLMProviders.provider(id: "aiapi-network"))
    }

    func testAIAPINetworkChecksTheKeyWithItsPrivateModelList() throws {
        var requests: [URLRequest] = []
        let validator = LLMKeyValidator(fetch: { request in
            requests.append(request)
            return (401, Data(#"{"error":{"type":"authentication_error"}}"#.utf8))
        })
        guard case .rejected = validator.validate(provider: try aiapiNetwork(), key: "not-a-real-key-0123") else {
            return XCTFail("a key the model list refuses is rejected")
        }
        XCTAssertEqual(requests.map { $0.url?.absoluteString }, ["https://api.aiapi.network/v1/models"], "the list needs the key, so no chat is spent on the check")
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer not-a-real-key-0123")
        XCTAssertEqual(try aiapiNetwork().headers(key: "k").map(\.0), ["Authorization"], "no referer, title or other extra headers")
    }

    func testAIAPINetworkListsOnlyTextModels() throws {
        let body = Data(#"{"data":[{"id":"an-image-model","type":"image"},{"id":"gpt-6.1-terra","type":"text"},{"id":"an-embedding-model","type":"embeddings"}]}"#.utf8)
        let validator = LLMKeyValidator(fetch: { _ in (200, body) })
        let provider = try aiapiNetwork()
        XCTAssertEqual(try validator.models(baseURL: provider.baseURL, provider: provider, key: "good-key-0123456789").get(), ["gpt-6.1-terra"])
        XCTAssertEqual(validator.validate(provider: provider, key: "good-key-0123456789"), .valid(model: "gpt-6.1-terra"), "without the default model, the next preferred one that is listed")
    }

    func testAIAPINetworkIsFoundByItsOwnAddressOnly() {
        XCTAssertEqual(LLMProviders.provider(baseURL: "https://api.aiapi.network/v1/")?.id, "aiapi-network")
        for foreign in ["https://api.aiapi.network.example.com/v1", "https://docs.aiapi.network/v1", "http://api.aiapi.network/v1"] {
            XCTAssertNil(LLMProviders.provider(baseURL: foreign), foreign)
        }
    }

    func testProvidersWithPrivateModelListsCheckTheKeyOnce() throws {
        var count = 0
        let validator = LLMKeyValidator(fetch: { _ in
            count += 1
            return (200, Data(#"{"data":[{"id":"grok-4"}]}"#.utf8))
        })
        XCTAssertEqual(validator.validate(provider: try XCTUnwrap(LLMProviders.provider(id: "xai")), key: "xai-0123456789"), .valid(model: "grok-4"))
        XCTAssertEqual(count, 1)
    }
}
