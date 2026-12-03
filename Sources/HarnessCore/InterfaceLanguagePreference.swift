import Foundation

/// The running interface keeps one language. Changing the preference affects the next launch.
public final class InterfaceLanguagePreference {
    public static let shared = InterfaceLanguagePreference(defaults: .standard)
    private static let key = "DictatorInterfaceLanguage"

    private let defaults: UserDefaults
    public let active: String?

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        self.active = Self.stored(in: defaults)
    }

    public var selection: String? { Self.stored(in: defaults) }

    public func select(_ language: String?) {
        if let language {
            guard CoreL10n.languages.contains(language) else { return }
            defaults.set(language, forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
    }

    private static func stored(in defaults: UserDefaults) -> String? {
        guard let value = defaults.string(forKey: key), CoreL10n.languages.contains(value) else { return nil }
        return value
    }
}
