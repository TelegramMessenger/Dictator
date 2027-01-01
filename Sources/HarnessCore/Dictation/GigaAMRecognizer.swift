import Foundation

public final class GigaAMRecognizer: DictationRecognizer, @unchecked Sendable {
    public static let maximumSamples = 120 * Int(DictationAudioFormat.sampleRate)

    public let kind = DictationEngineKind.gigaam

    private let executable: URL
    private let model: URL
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "gigaam.transcribe")
    private var samples: [Float] = []
    private var cancelled = false
    private var generation = 0
    private var process: Process?

    public init() {
        executable = Self.bundledExecutable
        model = Self.bundledModel
    }

    init(executable: URL, model: URL) {
        self.executable = executable
        self.model = model
    }

    public static var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: bundledExecutable.path) && FileManager.default.isReadableFile(atPath: bundledModel.path)
    }

    private static var bundledExecutable: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/transcribe-cli")
    }

    private static var bundledModel: URL {
        Bundle.main.resourceURL?.appendingPathComponent("GigaAM-Dev-Q8_0.gguf") ?? URL(fileURLWithPath: "/.GigaAM-Dev-Q8_0.gguf")
    }

    public func prepare(locale: Locale) async throws {
        guard FileManager.default.isExecutableFile(atPath: executable.path), FileManager.default.isReadableFile(atPath: model.path) else {
            throw DictationRecognitionError.failed(DictationEnginePlan.gigaamUnavailable)
        }
    }

    public func begin() {
        let running = lock.withLock { () -> Process? in
            generation += 1
            samples = []
            cancelled = false
            let running = process
            process = nil
            return running
        }
        running?.terminate()
    }

    public func append(_ samples: [Float]) {
        lock.withLock {
            guard !self.cancelled else {
                return
            }
            let remaining = Self.maximumSamples + 1 - self.samples.count
            guard remaining > 0 else {
                return
            }
            self.samples += samples.prefix(remaining)
        }
    }

    public func finish() async throws -> String {
        let (generation, samples) = try lock.withLock { () -> (Int, [Float]) in
            guard !cancelled else {
                throw CancellationError()
            }
            return (self.generation, self.samples)
        }
        guard !samples.isEmpty else {
            throw DictationRecognitionError.noSpeech
        }
        guard samples.count <= Self.maximumSamples else {
            throw DictationRecognitionError.failed("The dictation is too long for GigaAM-Dev.")
        }
        guard DictationLevels.loudestWindowDBFS(samples) >= DictationLevels.voicedMinimumDBFS else {
            throw DictationRecognitionError.noSpeech
        }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let wav = directory.appendingPathComponent("DictationClip.wav")
        let output = directory.appendingPathComponent("transcript.txt")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        try DictationClip.wav(samples).write(to: wav)
        let text = try await transcribe(wav: wav, output: output, generation: generation)
        let stale = lock.withLock { cancelled || generation != self.generation }
        if stale {
            throw CancellationError()
        }
        let cleaned = DictationText.clean(text)
        guard !cleaned.isEmpty else {
            throw DictationRecognitionError.noSpeech
        }
        return cleaned
    }

    public func cancel() async {
        let running = lock.withLock { () -> Process? in
            samples = []
            cancelled = true
            let running = process
            process = nil
            return running
        }
        running?.terminate()
    }

    private func terminateActive(ifCurrent generation: Int) {
        let running = lock.withLock { () -> Process? in
            guard self.generation == generation else {
                return nil
            }
            cancelled = true
            let running = process
            process = nil
            return running
        }
        running?.terminate()
    }

    private func transcribe(wav: URL, output: URL, generation: Int) async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                queue.async {
                    let stale = self.lock.withLock { self.cancelled || self.generation != generation }
                    if stale {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    let process = Process()
                    process.executableURL = self.executable
                    process.arguments = ["-q", "--backend", "cpu", "--threads", "4", "-m", self.model.path, "-o", output.path, wav.path]
                    process.environment = ["PATH": "/usr/bin:/bin", "VECLIB_MAXIMUM_THREADS": "4"]
                    process.standardOutput = FileHandle.nullDevice
                    process.standardError = FileHandle.nullDevice
                    do {
                        try process.run()
                    } catch {
                        continuation.resume(throwing: DictationRecognitionError.failed("GigaAM could not start."))
                        return
                    }
                    let lost = self.lock.withLock { () -> Bool in
                        guard !self.cancelled, self.generation == generation else {
                            return true
                        }
                        self.process = process
                        return false
                    }
                    if lost {
                        process.terminate()
                        process.waitUntilExit()
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    process.waitUntilExit()
                    self.lock.withLock {
                        if self.process === process {
                            self.process = nil
                        }
                    }
                    var text: String?
                    var failure: Error?
                    if process.terminationStatus == 0 {
                        text = try? String(contentsOf: output, encoding: .utf8)
                        if text == nil {
                            failure = DictationRecognitionError.failed("GigaAM produced no text.")
                        }
                    } else {
                        failure = DictationRecognitionError.failed("GigaAM failed.")
                    }
                    if let failure {
                        continuation.resume(throwing: failure)
                    } else {
                        continuation.resume(returning: text ?? "")
                    }
                }
            }
        } onCancel: {
            self.terminateActive(ifCurrent: generation)
        }
    }
}
