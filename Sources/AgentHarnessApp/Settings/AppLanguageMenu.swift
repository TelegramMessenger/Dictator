import Foundation
import HarnessCore

struct AppLanguageMenu {
    private let preference: InterfaceLanguagePreference

    init(preference: InterfaceLanguagePreference = .shared) {
        self.preference = preference
    }

    var titles: [String] {
        [L10n.tr("interfaceLanguage.system")] + CoreL10n.languages.map { code in
            // Autonyms keep the menu usable when a different language was selected accidentally.
            Locale(identifier: code).localizedString(forIdentifier: code) ?? code
        }
    }

    var selectedIndex: Int {
        guard let selection = preference.selection, let index = CoreL10n.languages.firstIndex(of: selection) else { return 0 }
        return index + 1
    }

    func choose(_ index: Int) {
        if index == 0 {
            preference.select(nil)
        } else if index > 0, index <= CoreL10n.languages.count {
            preference.select(CoreL10n.languages[index - 1])
        }
    }
}
