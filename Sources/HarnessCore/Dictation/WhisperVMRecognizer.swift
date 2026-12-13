import Foundation

public final class WhisperVMRecognizer: DictationRecognizer, @unchecked Sendable {
    public typealias Transcribe = (Data, [String], [String], TimeInterval) -> Result<HarnessTranscript, HarnessFailure>

    public static let maximumBytes = 25 * 1024 * 1024
    public static let minimumTimeout: TimeInterval = 20

    public let kind = DictationEngineKind.whisper
    public let languages: [String]
    public let hints: [String]
    private let model: WhisperModel
    private let transcribe: Transcribe
    private let lock = NSLock()
    private var samples: [Float] = []
    private var cancelled = false

    public init(languages: [String], hints: [String] = [], model: WhisperModel = .base, transcribe: @escaping Transcribe) {
        self.model = model
        self.languages = languages
        self.hints = hints
        self.transcribe = transcribe
    }

    public static func languageCode(_ id: String) -> String? {
        guard let code = Locale(identifier: id).language.languageCode?.identifier,
              (2...3).contains(code.count), code.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        switch code {
        case "nb": return "no"
        case "fil": return "tl"
        case "jv": return "jw"
        default: return code
        }
    }

    public static func languages(locale: String?, extra: [String]) -> [String] {
        var seen = Set<String>()
        return ((locale.map { [$0] } ?? []) + extra).compactMap(languageCode).filter { seen.insert($0).inserted }
    }

    public static func languages(settings: DictationSettings, planned: [String]) -> [String] {
        if let locale = settings.locale, !locale.isEmpty {
            return languages(locale: locale, extra: settings.engine == .whisper ? settings.whisperLanguages : [])
        }
        guard settings.engine == .automatic else { return [] }
        let candidates = languages(locale: nil, extra: planned)
        return candidates.count > 1 ? candidates : []
    }

    public static func timeout(samples: Int, model: WhisperModel = .base) -> TimeInterval {
        let base = max(minimumTimeout, 0.5 * Double(samples) / DictationAudioFormat.sampleRate)
        switch model {
        case .tiny, .base: return base
        case .small: return base * 2
        case .medium, .turbo: return base * 3
        case .large: return base * 4
        }
    }

    public func prepare(locale: Locale) async throws {
    }

    public func begin() {
        lock.withLock {
            samples = []
            cancelled = false
        }
    }

    public func append(_ samples: [Float]) {
        lock.withLock {
            self.samples += samples
        }
    }

    public func finish() async throws -> String {
        let clip = lock.withLock { samples }
        guard DictationClip.wavByteCount(samples: clip.count) <= Self.maximumBytes else {
            throw DictationRecognitionError.failed("The dictation is too long for Whisper.")
        }
        let wav = DictationClip.wav(clip)
        let languages = languages
        let transcribe = transcribe
        let hints = hints
        let timeout = Self.timeout(samples: clip.count, model: model)
        let result = await Task.detached(priority: .userInitiated) {
            transcribe(wav, languages, hints, timeout)
        }.value
        if lock.withLock({ cancelled }) {
            throw CancellationError()
        }
        switch result {
        case .success(let transcript):
            return DictationText.clean(transcript.text)
        case .failure(let failure):
            throw DictationRecognitionError.failed(failure.message)
        }
    }

    public func cancel() async {
        lock.withLock {
            cancelled = true
            samples = []
        }
    }
}
