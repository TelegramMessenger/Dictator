import Foundation

@MainActor
final class DictationPageState {
    var moreOptions = false
    var showsLog = false
    var ticks = false
    var vocabularyDraft: String?
    var vocabularyRejected: [String] = []
    var vocabularyPending: DispatchWorkItem?
    let shortcut = ShortcutRecorderModel(role: .dictation)
    let cancel = ShortcutRecorderModel(role: .cancel)
}
