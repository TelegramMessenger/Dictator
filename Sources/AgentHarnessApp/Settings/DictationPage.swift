import Foundation
import HarnessCore

@MainActor
final class DictationPageState {
    var moreOptions = false
    var showsLog = false
    var ticks = false
    var vocabularyDraft: String?
    var vocabularyRejected: [(line: String, reason: DictationVocabulary.Rejection)] = []
    var vocabularyPending: DispatchWorkItem?
    var importCandidates: [DictationImportCandidate]?
    var importError: String?
    var importReading = false
    var harvestFiles: [DictationHarvestFile]?
    var harvestUnrecognized = 0
    var harvestRejected: Set<String> = []
    var harvestReading = false
    var harvestCancel: DictationHarvestCancel?
    var harvestResult: DictationHarvestResult?
    var harvestSkipped: [URL] = []
    var refineOn = false
    var refining = false
    var refineRun = 0
    var refineVerdicts: [String: DictationHarvestVerdict] = [:]
    var refineNote: String?
    let shortcut = ShortcutRecorderModel(role: .dictation)
    let cancel = ShortcutRecorderModel(role: .cancel)
}

struct DictationHarvestFile {
    var url: URL
    var info: DictationHarvestFileInfo?
    var size: Int
    var chosen: Bool
    var checked: Bool
    var author: String? = nil
}

struct DictationHarvestFileInfo: Sendable {
    var format: DictationHarvestFormat?
    var empty: Bool = false
    var own: String? = nil
    var authors: [DictationHarvestAuthor] = []
    var failure: HarnessFailure? = nil

    var ready: Bool {
        guard let format, failure == nil else { return false }
        switch format {
        case .telegram: return own != nil
        case .telegramChat: return false
        default: return true
        }
    }
}

final class DictationHarvestCancel: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}
