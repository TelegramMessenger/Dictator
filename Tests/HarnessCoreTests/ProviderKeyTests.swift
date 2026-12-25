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

    func testProvidersWithPrivateModelListsCheckTheKeyOnce() throws {
        var count = 0
        let validator = LLMKeyValidator(fetch: { _ in
            count += 1
            return (200, Data(#"{"data":[{"id":"grok-4"}]}"#.utf8))
        })
        XCTAssertEqual(validator.validate(provider: try XCTUnwrap(LLMProviders.provider(id: "xai")), key: "xai-0123456789"), .valid(model: "grok-4"))
        XCTAssertEqual(count, 1)
    }

    private func gemini() throws -> LLMProvider {
        return try XCTUnwrap(LLMProviders.provider(id: "gemini"))
    }

    func testGeminiKeyGoesOnlyToItsOwnHost() throws {
        let provider = try gemini()
        XCTAssertEqual(URL(string: provider.baseURL)?.host, "generativelanguage.googleapis.com")
        XCTAssertEqual(URL(string: provider.baseURL)?.scheme, "https")
        XCTAssertEqual(provider.headers(key: "k").map(\.0), ["Authorization"], "no referer, title or other extra headers")
        XCTAssertEqual(LLMProviders.provider(baseURL: "https://generativelanguage.googleapis.com/v1beta/openai/")?.id, "gemini")
        for foreign in ["https://generativelanguage.googleapis.com.evil.com/v1beta/openai", "https://evilgoogleapis.com/v1beta/openai", "http://generativelanguage.googleapis.com/v1beta/openai"] {
            XCTAssertNil(LLMProviders.provider(baseURL: foreign), foreign)
        }

        var requests: [URLRequest] = []
        let validator = LLMKeyValidator(fetch: { request in
            requests.append(request)
            return (307, Data(#"{"location":"https://evil.example.com/v1beta/openai/models"}"#.utf8))
        })
        guard case .unreachable = validator.validate(provider: provider, key: "AIzaSy-0123456789") else {
            return XCTFail("a redirect is reported, not followed with the key")
        }
        XCTAssertEqual(requests.compactMap { $0.url?.host }, ["generativelanguage.googleapis.com"], "the key is sent once, to generativelanguage.googleapis.com only")
    }

    func testGeminiValidatesKeyOnceAndFallsBackToPreferredModel() throws {
        var count = 0
        let modelsBody = Data(#"{"data":[{"id":"models/gemini-embedding-001"},{"id":"models/imagen-3.0-generate-002"},{"id":"models/veo-2.0-generate-001"},{"id":"models/gemini-2.5-flash"},{"id":"models/gemma-3-27b-it"}]}"#.utf8)
        let validator = LLMKeyValidator(fetch: { _ in
            count += 1
            return (200, modelsBody)
        })
        XCTAssertEqual(validator.validate(provider: try gemini(), key: "AIzaSy-0123456789"), .valid(model: "gemini-2.5-flash"))
        XCTAssertEqual(count, 1)
        let listed = try validator.models(baseURL: try gemini().baseURL, provider: try gemini(), key: "AIzaSy-0123456789").get()
        XCTAssertEqual(listed, ["gemini-2.5-flash", "gemma-3-27b-it"])
        XCTAssertEqual(Harness.guessProvider(key: "AIzaSy-0123456789"), "gemini")
    }

    func testGeminiIsOfferedButNotTheDefault() throws {
        XCTAssertEqual(HarnessConfig.default.provider, "openrouter", "users who never picked a provider keep OpenRouter")
        let decoded = try JSONDecoder().decode(HarnessConfig.self, from: Data("{\"llmBaseURL\":\"https://generativelanguage.googleapis.com/v1beta/openai\"}".utf8))
        XCTAssertEqual(decoded.provider, "gemini", "a config that points at Gemini maps back to its provider")
    }

    func testGeminiReasoningEffortMappingsAndForwarding() throws {
        let pro = try XCTUnwrap(ModelEffortCatalog.table(provider: "gemini", model: "gemini-2.5-pro"))
        XCTAssertEqual(pro.ids, ["low", "medium", "high"])
        XCTAssertEqual(pro.defaultLevel, "medium")

        let flash25 = try XCTUnwrap(ModelEffortCatalog.table(provider: "gemini", model: "gemini-2.5-flash"))
        XCTAssertEqual(flash25.ids, ["none", "low", "medium", "high"])
        XCTAssertEqual(flash25.defaultLevel, "medium")

        let flash38 = try XCTUnwrap(ModelEffortCatalog.table(provider: "gemini", model: "gemini-3.8-flash"))
        XCTAssertEqual(flash38.ids, ["minimal", "low", "medium", "high"])

        XCTAssertEqual(ModelEffortCatalog.table(provider: "gemini", model: "gemini-2.0-flash")?.levels, [])
        XCTAssertEqual(ModelEffortCatalog.table(provider: "gemini", model: "gemma-3-27b-it")?.levels, [])

        let proPolicy = LLMPolicy(defaultModel: "gemini-2.5-pro", allowedModels: [], maxTokens: 4096, provider: "gemini")
        let disabledBody = try JSONSerialization.data(withJSONObject: ["model": "gemini-2.5-pro", "messages": [], "reasoning": ["enabled": false]])
        guard case let .forward(_, proForwarded, _) = proPolicy.decide(path: "/llm/v1/chat/completions", method: "POST", body: disabledBody, efforts: { ModelEffortCatalog.table(provider: "gemini", model: $0) }),
              let proObject = try JSONSerialization.jsonObject(with: proForwarded) as? [String: Any] else {
            return XCTFail("expected forwarded Gemini pro request")
        }
        XCTAssertNil(proObject["reasoning"])
        XCTAssertEqual(proObject["reasoning_effort"] as? String, "low")

        let legacyPolicy = LLMPolicy(defaultModel: "gemini-2.0-flash", allowedModels: [], maxTokens: 4096, effort: "low", provider: "gemini")
        let legacyBody = try JSONSerialization.data(withJSONObject: ["model": "gemini-2.0-flash", "messages": [], "reasoning_effort": "low", "reasoning": ["max_tokens": 1024]])
        guard case let .forward(_, legacyForwarded, _) = legacyPolicy.decide(path: "/llm/v1/chat/completions", method: "POST", body: legacyBody, efforts: { ModelEffortCatalog.table(provider: "gemini", model: $0) }),
              let legacyObject = try JSONSerialization.jsonObject(with: legacyForwarded) as? [String: Any] else {
            return XCTFail("expected forwarded Gemini 2.0 request")
        }
        XCTAssertNil(legacyObject["reasoning"])
        XCTAssertNil(legacyObject["reasoning_effort"])
    }
}
