import Foundation

public enum ExternalTranscriptionProvider: String, Codable, CaseIterable, Sendable {
    case openAI
    case groq
    case elevenLabs
    case custom

    public var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .groq: return "https://api.groq.com/openai/v1"
        case .elevenLabs: return "https://api.elevenlabs.io/v1"
        case .custom: return ""
        }
    }

    public var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4o-transcribe"
        case .groq: return "whisper-large-v3"
        case .elevenLabs: return "scribe_v3"
        case .custom: return "whisper-1"
        }
    }
}

public enum ExternalTranscriptionError: String, Error, CaseIterable, Sendable {
    case configuration = "Invalid transcription settings."
    case authentication = "Check the transcription API key."
    case request = "The transcription service rejected the request."
    case connection = "Could not reach the transcription service."
    case response = "The transcription service returned an invalid response."
    case tooLong = "The recording is too long for external transcription."
    case timeout = "The transcription service timed out."
    case blocked = "External transcription is blocked."
}

public struct ExternalTranscription: Codable, Equatable, Sendable {
    public static let timeout: TimeInterval = 60
    static let responseLimit = 1024 * 1024
    static let audioLimit = 25_000_000
    public var provider: ExternalTranscriptionProvider
    public var baseURL: String
    public var model: String

    public init(provider: ExternalTranscriptionProvider = .openAI, baseURL: String = "", model: String = "") {
        self.provider = provider
        self.baseURL = baseURL.isEmpty ? provider.defaultBaseURL : baseURL
        self.model = model.isEmpty ? provider.defaultModel : model
    }

    public var endpoint: URL? {
        let address = provider == .custom ? baseURL.trimmingCharacters(in: .whitespacesAndNewlines) : provider.defaultBaseURL
        guard let url = URL(string: address, encodingInvalidCharacters: false),
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.scheme == "https" || (url.scheme == "http" && (host == "[::1]" || InjectionGuard.isLoopback(host))) else {
            return nil
        }
        let path = provider == .elevenLabs ? "speech-to-text" : "audio/transcriptions"
        return url.path.hasSuffix("/" + path) ? url : url.appendingPathComponent(path)
    }

    public var isValid: Bool {
        endpoint != nil && !model.isEmpty && model.utf8.count <= 256 && model.utf8.allSatisfy { (33...126).contains($0) }
    }

    public func accepts(apiKey: String?) -> Bool {
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (provider == .custom || !key.isEmpty) && key.utf8.allSatisfy { (33...126).contains($0) }
    }

    func request(wav: Data, apiKey: String?, language: String?) throws -> URLRequest {
        guard isValid, let endpoint else { throw ExternalTranscriptionError.configuration }
        guard wav.count <= Self.audioLimit else { throw ExternalTranscriptionError.tooLong }
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard accepts(apiKey: key) else {
            throw ExternalTranscriptionError.authentication
        }
        var request = URLRequest(url: endpoint, timeoutInterval: Self.timeout)
        request.httpMethod = "POST"
        let scribe = provider == .elevenLabs
        if !key.isEmpty {
            request.setValue(scribe ? key : "Bearer " + key, forHTTPHeaderField: scribe ? "xi-api-key" : "Authorization")
        }
        let boundary = UUID().uuidString
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
        }
        field(scribe ? "model_id" : "model", model)
        if let language, let code = Locale(identifier: language).language.languageCode?.identifier,
           (2...3).contains(code.count), code.allSatisfy({ $0.isASCII && $0.isLetter }) {
            field(scribe ? "language_code" : "language", code)
        }
        if scribe { field("tag_audio_events", "false") }
        body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"dictation.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8)
        body.append(wav)
        body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
        request.httpBody = body
        return request
    }

    public func testConnection(apiKey: String?) async throws {
        let silence = DictationClip.wav([Float](repeating: 0, count: Int(DictationAudioFormat.sampleRate)))
        _ = try await Self.send(request(wav: silence, apiKey: apiKey, language: nil))
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func send(_ request: URLRequest, configuration: URLSessionConfiguration = .ephemeral) async throws -> String {
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw ExternalTranscriptionError.response }
            switch http.statusCode {
            case 200...299: break
            case 401, 403: throw ExternalTranscriptionError.authentication
            default: throw ExternalTranscriptionError.request
            }
            guard response.expectedContentLength <= responseLimit else { throw ExternalTranscriptionError.response }
            var data = Data()
            for try await byte in bytes {
                guard data.count < responseLimit else { throw ExternalTranscriptionError.response }
                data.append(byte)
            }
            struct Transcript: Decodable { let text: String }
            guard let result = try? JSONDecoder().decode(Transcript.self, from: data) else { throw ExternalTranscriptionError.response }
            return DictationText.clean(result.text)
        } catch let error as ExternalTranscriptionError {
            throw error
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            if (error as? URLError)?.code == .timedOut { throw ExternalTranscriptionError.timeout }
            throw ExternalTranscriptionError.connection
        }
    }
}

public final class ExternalTranscriptionRecognizer: DictationRecognizer, @unchecked Sendable {
    public let kind = DictationEngineKind.external
    private let configuration: ExternalTranscription
    private let apiKey: String?
    private let language: String?
    private let mayUpload: @Sendable () -> Bool
    private let lock = NSLock()
    private var samples: [Float] = []
    private var cancelled = false
    private var pending: Task<String, Error>?

    public init(configuration: ExternalTranscription, apiKey: String?, language: String?, mayUpload: @escaping @Sendable () -> Bool = { true }) {
        self.configuration = configuration
        self.apiKey = apiKey
        self.language = language
        self.mayUpload = mayUpload
    }

    public func prepare(locale: Locale) async throws {}

    public func begin() {
        lock.withLock {
            cancelled = false
            samples = []
        }
    }

    public func append(_ samples: [Float]) {
        lock.withLock {
            guard !cancelled else { return }
            self.samples.append(contentsOf: samples.prefix(max(0, ExternalTranscription.audioLimit / 2 - self.samples.count)))
        }
    }

    public func finish() async throws -> String {
        try Task.checkCancellation()
        let task = try lock.withLock { () throws -> Task<String, Error> in
            guard !cancelled else { throw CancellationError() }
            defer { samples = [] }
            guard !samples.isEmpty else { throw DictationRecognitionError.noSpeech }
            guard DictationClip.wavByteCount(samples: samples.count) <= ExternalTranscription.audioLimit else {
                throw DictationRecognitionError.failed(ExternalTranscriptionError.tooLong.rawValue)
            }
            let task = Task { [configuration, apiKey, language, mayUpload, samples] in
                let request = try configuration.request(wav: DictationClip.wav(samples), apiKey: apiKey, language: language)
                try Task.checkCancellation()
                guard mayUpload() else { throw ExternalTranscriptionError.blocked }
                return try await ExternalTranscription.send(request)
            }
            pending = task
            return task
        }
        defer { lock.withLock { pending = nil } }
        do {
            let text = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            guard !task.isCancelled else { throw CancellationError() }
            guard !text.isEmpty else { throw DictationRecognitionError.noSpeech }
            return text
        } catch let failure as ExternalTranscriptionError {
            throw DictationRecognitionError.failed(failure.rawValue)
        }
    }

    public func cancel() async {
        let task = lock.withLock {
            cancelled = true
            samples = []
            return pending
        }
        task?.cancel()
    }
}
