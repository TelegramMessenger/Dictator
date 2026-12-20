import Foundation
import HarnessCore

@MainActor
final class DictationPageState {
    var moreOptions = false
    var whisperSelection: WhisperModel?
    var showsLog = false
    var ticks = false
    var vocabularyDraft: String?
    var vocabularySaveFailed = false
    var vocabularyRejected: [(line: String, reason: DictationVocabulary.Rejection)] = []
    var vocabularyPending: DispatchWorkItem?
    var importCandidates: [DictationImportCandidate]?
    var importError: String?
    var importReading = false
    let shortcut = ShortcutRecorderModel(role: .dictation)
    let cancel = ShortcutRecorderModel(role: .cancel)
}
