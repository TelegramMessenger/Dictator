import Foundation
import HarnessCore

struct ExternalDictationProfile: Codable, Equatable, Sendable {
    var id = UUID()
    let configuration: ExternalTranscription
    let key: String?
    let fallback: DictationEngineChoice?

    private static let account = "dictation.external.profile"

    static func load() -> Self? {
        guard case let .value(value) = SecretStore().read(account: account, interactive: false, owned: true) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: Data(value.utf8))
    }

    static func save(_ profile: Self?) throws {
        let store = SecretStore()
        if let profile {
            let value = String(decoding: try JSONEncoder().encode(profile), as: UTF8.self)
            try store.setOwned(account: account, value: value)
        } else {
            try store.removeOwned(account: account)
        }
    }

    func key(for destination: ExternalTranscription) -> String? {
        guard destination.provider == configuration.provider,
              let url = configuration.endpoint, url.absoluteString == destination.endpoint?.absoluteString else { return nil }
        return key
    }

    func matches(_ settings: DictationSettings) -> Bool {
        settings.engine == .external && settings.externalProfileID == id && configuration.isValid && configuration.accepts(apiKey: key)
    }
}
