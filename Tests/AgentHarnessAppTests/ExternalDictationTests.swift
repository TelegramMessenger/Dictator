import AppKit
import HarnessCore
import SwiftUI
import XCTest
@testable import AgentHarnessApp

@MainActor
final class ExternalDictationTests: XCTestCase {
    private func makeStore() throws -> DictationSettingsStore {
        try SettingsPagesTests.prepareAssets()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return DictationSettingsStore(url: dir.appendingPathComponent("settings.json"), vocabularyURL: dir.appendingPathComponent("vocabulary.json"))
    }

    private let profile = ExternalDictationProfile(configuration: ExternalTranscription(provider: .groq), key: "synthetic-marker", fallback: .whisper)

    func testKeyStaysBoundToItsOriginalProviderAndEndpoint() {
        XCTAssertEqual(profile.key(for: profile.configuration), profile.key)
        XCTAssertNil(profile.key(for: ExternalTranscription(provider: .openAI)))
        XCTAssertNil(profile.key(for: ExternalTranscription(provider: .custom, baseURL: profile.configuration.baseURL)))
        let custom = ExternalDictationProfile(configuration: ExternalTranscription(provider: .custom, baseURL: "https://example.org/v1"), key: "private", fallback: nil)
        XCTAssertNil(custom.key(for: ExternalTranscription(provider: .custom, baseURL: "https://example.org/other")))
        XCTAssertNil(custom.key(for: ExternalTranscription(provider: .custom, baseURL: "https://example.net/v1")))
    }

    func testProfileStaysOutOfSettingsAndLoomAndCanBeRemoved() throws {
        let store = try makeStore()
        var saved: ExternalDictationProfile?
        store.saveExternalProfile = { saved = $0 }
        let controller = HarnessController.preview()
        let page = DictationLoomPage(controller: controller, store: store, invalidate: {})
        let view = try DictatorLoomPageView(page: page)
        XCTAssertEqual(page.makeState()["external"], .bool(false))
        try store.configureExternal(profile)
        view.syncState()
        XCTAssertEqual(page.makeState()["external"], .bool(true))
        XCTAssertEqual(saved, profile)
        XCTAssertTrue(profile.matches(DictationSettings.load(from: store.url)))
        let data = try String(contentsOf: store.url, encoding: .utf8)
        for marker in [profile.key!, profile.configuration.baseURL, profile.configuration.model] {
            XCTAssertFalse(data.contains(marker))
            XCTAssertFalse(String(describing: page.makeState()).contains(marker))
        }
        let sheet = ExternalDictationSheet(store: store, controller: controller, saved: saved, dismiss: {})
        let host = NSHostingController(rootView: sheet)
        XCTAssertGreaterThan(host.view.fittingSize.height, 100)
        store.update { $0.engine = .apple }
        XCTAssertNil(store.settings.externalProfileID)
        store.update { $0.engine = .external }
        XCTAssertFalse(profile.matches(store.settings))
        try store.configureExternal(nil)
        XCTAssertNil(saved)
        XCTAssertEqual(store.settings.engine, .automatic)
    }

    func testBusyOrFailedSaveDoesNotActivateExternalDictation() throws {
        let store = try makeStore()
        let previous = store.settings
        store.saveExternalProfile = { _ in throw ExternalTranscriptionError.configuration }
        XCTAssertThrowsError(try store.configureExternal(profile))
        XCTAssertEqual(store.settings, previous)
        XCTAssertEqual(DictationSettings.load(from: store.url), previous)
        XCTAssertNil(store.externalProfile)
        store.providers.isDictating = { true }
        store.saveExternalProfile = { _ in XCTFail("unexpected write") }
        XCTAssertThrowsError(try store.configureExternal(profile))
        XCTAssertEqual(store.settings, previous)
    }
}
