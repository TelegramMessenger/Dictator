import Foundation
import XCTest
@testable import HarnessCore

final class ExternalTranscriptionTests: XCTestCase {
    private let wav = DictationClip.wav([0, 0.25, -0.25])

    func testExternalEngineRequiresOptInAndLocalFallbackIsOneWay() {
        let automatic = DictationEnginePlan.choose(.automatic, apple: [], whisperEligible: false, externalReady: true)
        XCTAssertNil(automatic.primary)
        XCTAssertNil(automatic.fallback)
        XCTAssertNil(DictationEnginePlan.choose(.external, apple: [], whisperEligible: true).primary)
        let standalone = DictationEnginePlan.choose(.external, apple: [], whisperEligible: false, externalReady: true)
        XCTAssertEqual(standalone.primary, .external)
        XCTAssertNil(standalone.fallback)
        XCTAssertFalse(DictationEngineKind.external.isApple)
        XCTAssertFalse(DictationEngineKind.external.isLive)
        let fallback = DictationEnginePlan.choose(.external, apple: [], whisperEligible: true, externalReady: true, localFallback: .whisper)
        XCTAssertEqual(DictationFallback.backup(engine: .external, plan: fallback, retried: false), .whisper)
        XCTAssertNil(DictationFallback.backup(engine: .external, plan: fallback, retried: true))
        let blocked = DictationRecognitionError.failed(ExternalTranscriptionError.blocked.rawValue)
        XCTAssertEqual(DictationFallback.decide(engine: .external, result: .failure(blocked), loudestDBFS: 0, plan: fallback, retried: false), .fail(blocked))
        let tiny = DictationEnginePlan.choose(.external, apple: [.init(kind: .dictationTranscriber, locale: "uk-UA", readiness: .ready)], whisperEligible: false, tiny: ["uk"], externalReady: true, localFallback: .tinyasr)
        XCTAssertEqual(tiny.fallback, .tinyasr)
        XCTAssertEqual(tiny.locales, ["uk-UA"])
    }

    func testOnlyCustomProvidersCanChangeDestinationAndPlainHTTPStaysLocal() {
        let presets: [(ExternalTranscriptionProvider, String)] = [
            (.openAI, "https://api.openai.com/v1/audio/transcriptions"),
            (.groq, "https://api.groq.com/openai/v1/audio/transcriptions"),
            (.elevenLabs, "https://api.elevenlabs.io/v1/speech-to-text")
        ]
        for (provider, endpoint) in presets {
            let config = ExternalTranscription(provider: provider, baseURL: "https://other.invalid")
            XCTAssertEqual(config.endpoint?.absoluteString, endpoint)
            XCTAssertThrowsError(try config.request(wav: wav, apiKey: nil, language: nil))
        }
        for address in ["http://localhost:8080", "http://127.0.0.1:9000", "http://[::1]:9000", "https://speech.example/proxy"] {
            let url = address + "/v1/audio/transcriptions"
            for base in [address + "/v1/", url] {
                XCTAssertEqual(ExternalTranscription(provider: .custom, baseURL: base).endpoint?.absoluteString, url)
            }
        }
        for address in ["", "file:///a", "http://speech.example", "http://localhost.example", "http://127.0.0.1@host.example", "https://key@host.example", "https://host.example/?key=abc", "https://host.example/#abc"] {
            XCTAssertFalse(ExternalTranscription(provider: .custom, baseURL: address).isValid, address)
        }
    }

    func testMultipartUsesWaveAndOmitsAutomaticLanguageAndOptionalCredentials() throws {
        let config = ExternalTranscription(provider: .custom, baseURL: "http://localhost:8080/v1", model: "some/whisper")
        let request = try config.request(wav: wav, apiKey: nil, language: nil)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let type = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
        let boundary = try XCTUnwrap(type.components(separatedBy: "boundary=").last)
        let body = try XCTUnwrap(request.httpBody)
        XCTAssertNotNil(body.range(of: wav))
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"model\"\r\n\r\nsome/whisper\r\n"))
        XCTAssertTrue(text.contains("name=\"file\"; filename=\"dictation.wav\"\r\nContent-Type: audio/wav"))
        XCTAssertFalse(text.contains("language"))
        XCTAssertTrue(text.hasSuffix("\r\n--\(boundary)--\r\n"))
    }

    func testFieldNamesAndCredentialsFollowTheProvider() throws {
        let groq = ExternalTranscription(provider: .groq)
        let request = try groq.request(wav: wav, apiKey: "example-key", language: "ru-RU")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer example-key")
        XCTAssertNil(request.value(forHTTPHeaderField: "xi-api-key"))
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"language\"\r\n\r\nru\r\n"))
        XCTAssertFalse(body.contains("example-key"))
        let eleven = try ExternalTranscription(provider: .elevenLabs).request(wav: wav, apiKey: "example-key", language: "uk-UA")
        XCTAssertNil(eleven.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(eleven.value(forHTTPHeaderField: "xi-api-key"), "example-key")
        let scribe = String(decoding: try XCTUnwrap(eleven.httpBody), as: UTF8.self)
        XCTAssertTrue(scribe.contains("name=\"model_id\"\r\n\r\nscribe_v3\r\n"))
        XCTAssertTrue(scribe.contains("name=\"language_code\"\r\n\r\nuk\r\n"))
        XCTAssertThrowsError(try groq.request(wav: wav, apiKey: "key\r\nextra", language: nil))
        XCTAssertFalse(ExternalTranscription(model: "model\nextra").isValid)
    }

    func testUploadGateAndCancellationBeforeSending() async throws {
        let config = ExternalTranscription(provider: .custom, baseURL: "http://127.0.0.1:1")
        let recognizer = ExternalTranscriptionRecognizer(configuration: config, apiKey: nil, language: nil, mayUpload: { false })
        recognizer.begin()
        recognizer.append([0.1])
        do {
            _ = try await recognizer.finish()
            XCTFail("Expected an upload refusal")
        } catch let failure as DictationRecognitionError {
            XCTAssertEqual(failure, .failed(ExternalTranscriptionError.blocked.rawValue))
        }
        recognizer.begin()
        recognizer.append([0.1])
        await recognizer.cancel()
        do {
            _ = try await recognizer.finish()
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    private final class Stub: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            let url = request.url!
            let status = Int(url.lastPathComponent) ?? 200
            let reply = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
            let data: Data
            switch url.lastPathComponent {
            case "valid": data = Data(#"{"text":"  Привіт!  "}"#.utf8)
            case "big": data = Data(repeating: 32, count: ExternalTranscription.responseLimit + 1)
            default: data = Data(#"{"error":"private text echoed by server"}"#.utf8)
            }
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    func testResponseSizeAndErrorsNeverExposeServerText() async throws {
        func send(_ path: String) async throws -> String {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [Stub.self]
            let request = URLRequest(url: URL(string: "https://test.invalid/" + path)!)
            return try await ExternalTranscription.send(request, configuration: config)
        }
        let text = try await send("valid")
        XCTAssertEqual(text, "Привіт!")
        let errors: [String: ExternalTranscriptionError] = ["401": .authentication, "403": .authentication, "307": .request, "500": .request, "bad": .response, "big": .response]
        for (path, failure) in errors {
            do {
                _ = try await send(path)
                XCTFail("Unexpected success for \(path)")
            } catch let error as ExternalTranscriptionError {
                XCTAssertEqual(error, failure, path)
            }
        }
    }
}
