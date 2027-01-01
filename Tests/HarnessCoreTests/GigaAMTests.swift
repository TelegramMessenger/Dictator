import XCTest
@testable import HarnessCore

final class GigaAMTests: XCTestCase {
    private func makeRecognizer() -> GigaAMRecognizer {
        GigaAMRecognizer(executable: URL(fileURLWithPath: "/nonexistent/transcribe-cli"), model: URL(fileURLWithPath: "/nonexistent/GigaAM-Dev-Q8_0.gguf"))
    }

    func testKindIsGigaam() {
        let recognizer = makeRecognizer()
        XCTAssertEqual(recognizer.kind, .gigaam)
        XCTAssertEqual(DictationEngineKind.gigaam.title, "GigaAM-Dev")
        XCTAssertFalse(DictationEngineKind.gigaam.isLive)
    }

    func testExplicitChoiceRequiresBundledFiles() {
        let plan = DictationEnginePlan.choose(.gigaam, apple: [], whisperEligible: true)
        XCTAssertEqual(plan.primary, GigaAMRecognizer.isAvailable ? .gigaam : nil)
        XCTAssertNotEqual(DictationEnginePlan.choose(.automatic, apple: [], whisperEligible: true).primary, .gigaam)
    }

    func testSilenceThrowsNoSpeech() async {
        let recognizer = makeRecognizer()
        recognizer.begin()
        recognizer.append([Float](repeating: 0, count: 1_600))
        do {
            _ = try await recognizer.finish()
            XCTFail("Expected noSpeech.")
        } catch {
            XCTAssertEqual(error as? DictationRecognitionError, .noSpeech)
        }
    }

    func testEmptyThrowsNoSpeech() async {
        let recognizer = makeRecognizer()
        recognizer.begin()
        do {
            _ = try await recognizer.finish()
            XCTFail("Expected noSpeech.")
        } catch {
            XCTAssertEqual(error as? DictationRecognitionError, .noSpeech)
        }
    }

    func testCancelThrowsCancellation() async {
        let recognizer = makeRecognizer()
        recognizer.begin()
        recognizer.append([0.5, -0.5, 0.5, -0.5, 0.4, -0.4])
        await recognizer.cancel()
        do {
            _ = try await recognizer.finish()
            XCTFail("Expected cancellation.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testMissingModelThrowsFailure() async {
        let recognizer = makeRecognizer()
        do {
            try await recognizer.prepare(locale: Locale(identifier: "ru-RU"))
            XCTFail("Expected failure.")
        } catch {
            XCTAssertEqual(error as? DictationRecognitionError, .failed(DictationEnginePlan.gigaamUnavailable))
        }
    }

    func testLongClipIsRejectedBeforeTranscription() async {
        let recognizer = makeRecognizer()
        recognizer.begin()
        recognizer.append(Array(repeating: 0.1, count: GigaAMRecognizer.maximumSamples + 1))
        do {
            _ = try await recognizer.finish()
            XCTFail("Expected failure.")
        } catch {
            XCTAssertEqual(error as? DictationRecognitionError, .failed("The dictation is too long for GigaAM-Dev."))
        }
    }

    func testIntegrationTranscribeRussian() async throws {
        guard let root = ProcessInfo.processInfo.environment["GIGA_TEST_ROOT"] else {
            throw XCTSkip("GIGA_TEST_ROOT is not set.")
        }
        let directory = URL(fileURLWithPath: root)
        let executable = directory.appendingPathComponent("transcribe-cli")
        let model = directory.appendingPathComponent("GigaAM-Dev-Q8_0.gguf")
        let clip = directory.appendingPathComponent("test/ru.wav")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path))
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: model.path))
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: clip.path))
        let bytes = [UInt8](try Data(contentsOf: clip).dropFirst(44))
        var samples: [Float] = []
        samples.reserveCapacity(bytes.count / 2)
        for index in stride(from: 0, to: bytes.count - 1, by: 2) {
            let raw = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
            samples.append(Float(Int16(bitPattern: raw)) / 32768)
        }
        XCTAssertFalse(samples.isEmpty)
        let recognizer = GigaAMRecognizer(executable: executable, model: model)
        recognizer.begin()
        recognizer.append(samples)
        let first = try await recognizer.finish()
        recognizer.begin()
        recognizer.append(samples)
        let second = try await recognizer.finish()
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.lowercased().contains("провер"))
        recognizer.begin()
        recognizer.append(samples)
        await recognizer.cancel()
        do {
            _ = try await recognizer.finish()
            XCTFail("Expected cancellation.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }
}
