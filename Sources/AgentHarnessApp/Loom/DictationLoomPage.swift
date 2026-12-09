import AppKit
import Foundation
import HarnessCore
import LoomCore

@MainActor
final class DictationLoomPage: DictatorLoomPage {
    let screenID = "dictation"

    private static let modifierSides: [ModifierSide] = [.left, .either, .right]
    static let handyURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.pais.handy/settings_store.json")
    static let wisprURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Wispr Flow/flow.sqlite")

    private static let engineChoices: [DictationEngineChoice] = [.automatic, .apple, .whisper, .tinyasr]

    private let controller: HarnessController
    let state: DictationPageState
    private let store: DictationSettingsStore
    private let invalidate: () -> Void

    var isListenerFailed: @MainActor () -> Bool
    var readPermissions: @MainActor () -> DictationPermissionStatus
    var readInstallProgress: @MainActor (String) -> PluginInstallProgress?
    var onDeviceAIStatus: @MainActor () -> String

    var setEnabled: @MainActor (Bool) -> Void
    var showOnboarding: @MainActor () -> Void
    var reopenDictation: @MainActor () -> Void
    var allowPermission: @MainActor (DictationPermissionKind) -> Void
    var cancelInstall: @MainActor () -> Void
    var presentMenu: @MainActor ([DictatorLoomMenuItem]) -> Void
    var readImport: @MainActor (@escaping @MainActor @Sendable ([DictationImportCandidate], String?) -> Void) -> Void
    var findHarvestFiles: @MainActor () -> [URL]
    var chooseHarvestFiles: @MainActor (@escaping @MainActor ([URL]) -> Void) -> Void
    var inspectHarvest: @MainActor ([URL], @escaping @MainActor @Sendable ([DictationHarvestFileInfo]) -> Void) -> Void
    var readHarvest: @MainActor ([DictationHarvestSource], [DictationTerm], DictationHarvestCancel, @escaping @MainActor @Sendable (DictationHarvestResult?) -> Void) -> Void
    var refineHarvest: @MainActor ([String], [String: String], @escaping @MainActor @Sendable (Result<[String: DictationHarvestVerdict], HarnessFailure>) -> Void) -> Void
    var journal: @MainActor (String) -> Void
    var presentLanguagePicker: @MainActor (
        String,
        [PickerLoomPanel.Option],
        String,
        PickerLoomPanel.Copy,
        @escaping (String) -> Void
    ) -> Void

    init(
        controller: HarnessController,
        state: DictationPageState? = nil,
        store: DictationSettingsStore? = nil,
        dictation: DictationController? = nil,
        invalidate: @escaping () -> Void
    ) {
        let state = state ?? DictationPageState()
        let store = store ?? DictationSettingsStore.shared
        let dictation = dictation ?? DictationController.shared
        self.controller = controller
        self.state = state
        self.store = store
        self.invalidate = invalidate

        self.isListenerFailed = { [weak dictation] in dictation?.listenerFailed ?? false }
        self.readPermissions = { [weak store] in
            store?.permissions ?? DictationPermissionStatus(microphone: .ready, accessibility: .ready)
        }
        self.readInstallProgress = { [weak controller] id in
            guard let progress = controller?.pluginProgress, progress.plugin == id, progress.stage != .done else {
                return nil
            }
            return progress
        }
        self.onDeviceAIStatus = { OnDeviceAI.modelStatus }

        self.setEnabled = { [weak dictation] in dictation?.setEnabled($0) }
        self.showOnboarding = { DictationOnboardingState.shared.show() }
        self.reopenDictation = { [weak dictation] in dictation?.reopen() }
        self.allowPermission = { [weak store] in store?.allow($0) }
        self.cancelInstall = { [weak controller] in controller?.cancelInstall() }
        self.presentMenu = { DictatorLoomMenu.present(items: $0) }
        self.readImport = { done in
            DispatchQueue.global().async {
                let result = DictationLoomPage.readImportSources(handy: DictationLoomPage.handyURL, wispr: DictationLoomPage.wisprURL)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        done(result.found, result.error)
                    }
                }
            }
        }
        self.findHarvestFiles = { Self.harvestFiles(home: FileManager.default.homeDirectoryForCurrentUser) }
        self.chooseHarvestFiles = { done in
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = true
            panel.showsHiddenFiles = true
            guard panel.runModal() == .OK else { return }
            done(panel.urls)
        }
        self.inspectHarvest = { urls, done in
            DispatchQueue.global().async {
                let infos = urls.map { url -> DictationHarvestFileInfo in
                    let format = DictationHarvest.format(of: url)
                    guard format != nil else { return DictationHarvestFileInfo(format: nil, empty: DictationHarvest.empty(url)) }
                    guard format == .telegram || format == .telegramChat else { return DictationHarvestFileInfo(format: format) }
                    switch DictationHarvest.telegramAuthors(url) {
                    case let .success(found): return DictationHarvestFileInfo(format: format, own: found.own, authors: found.authors)
                    case let .failure(failure): return DictationHarvestFileInfo(format: format, failure: failure)
                    }
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        done(infos)
                    }
                }
            }
        }
        self.readHarvest = { sources, existing, cancel, done in
            DispatchQueue.global().async {
                let result = DictationHarvest.collect(sources, existing: existing, cancelled: { cancel.isCancelled })
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        done(result)
                    }
                }
            }
        }
        self.refineHarvest = { [weak controller] terms, phrases, done in
            let harness = controller?.harness
            DispatchQueue.global().async {
                let result = harness?.refineHarvest(terms, phrases: phrases) ?? .failure(DictationHarvest.agentNotRunning)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        done(result)
                    }
                }
            }
        }
        self.journal = { [weak controller] in controller?.harness?.journal.log("dictation", $0) }
        self.presentLanguagePicker = { title, options, selected, copy, choose in
            PickerLoomPanel.present(
                title: title,
                options: options,
                selectedID: selected,
                copy: copy,
                in: SettingsWindow.present(),
                choose: choose
            )
        }
    }

    func makeState() -> [String: Value] {
        if controller.focusTarget?.hasPrefix("dictation.microphone") == true {
            state.moreOptions = true
        }

        if store.vocabulary.reload() {
            state.vocabularyPending?.cancel()
            state.vocabularyPending = nil
            state.vocabularyDraft = nil
            state.vocabularyRejected = []
        }
        let vocabulary = store.vocabulary.current
        let vocabularyText = state.vocabularyDraft ?? DictationVocabulary.render(store.vocabulary.entries)
        let vocabularySubtitle = Self.vocabularySubtitle(draftRejected: state.vocabularyRejected, vocabulary: vocabulary)
        let importRows = makeImportRows()
        let importSubtitle = makeImportSubtitle()
        let harvestRows = makeHarvestRows()
        let harvestUnrecognized = harvestStepOpen && state.harvestUnrecognized > 0
            ? L10n.tr("dictationPage.vocabulary.harvest.unrecognized", state.harvestUnrecognized)
            : ""
        let harvestSourceCount = state.harvestFiles?.compactMap(Self.harvestSource).count ?? 0
        let harvestHasSource = harvestSourceCount > 0
        let harvestCanCollect = harvestStepOpen && harvestIdle && harvestHasSource
        let harvestTitle = state.harvestCancel != nil
            ? L10n.tr("dictationPage.vocabulary.harvest.title.reading")
            : harvestHasSource
            ? L10n.tr("dictationPage.vocabulary.harvest.title.checked", harvestSourceCount)
            : L10n.tr("dictationPage.vocabulary.harvest.title.empty")

        let settings = store.settings
        let permissions = makePermissionRecords()

        let shortcutWarnings = ShortcutValidation.warnings(for: settings.shortcut, systemShortcuts: store.systemShortcuts)
        let shortcutRecorder = Self.recorderPresentation(
            subtitle: L10n.tr("dictationPage.works.in.every.app"),
            model: state.shortcut,
            binding: settings.shortcut,
            warnings: shortcutWarnings
        )

        let standaloneSide = settings.shortcut.standaloneSide
        let showsShortcutSide = standaloneSide != nil && standaloneSide != .both
        let shortcutSideIndex = standaloneSide.flatMap { Self.modifierSides.firstIndex(of: $0) } ?? 1
        let shortcutSideTitles: [Value] = [
            .string(L10n.tr("shortcutRecorder.left")),
            .string(L10n.tr("shortcutRecorder.either")),
            .string(L10n.tr("shortcutRecorder.right"))
        ]
        let shortcutSideSubtitle = L10n.tr(
            "dictationPage.which.key.starts.dictation",
            L10n.argument(settings.shortcut.display)
        )

        let shortcutModeSubtitle = settings.mode.unavailableReason(for: settings.shortcut) ?? settings.mode.caption
        let showsCancelShortcut = settings.effectiveMode.toggle
        let cancelRecorder = Self.recorderPresentation(
            subtitle: L10n.tr("dictationPage.discards.the.recording"),
            model: state.cancel,
            binding: settings.cancel,
            warnings: []
        )
        let showsCancelDefault = showsCancelShortcut && settings.cancel != .cancelDefault

        let engineSubtitle = Self.engineStatus(store)
        let engineTitle = Self.engineTitle(settings.engine)
        let languageTitle = Self.selectedLanguageTitle(store)

        let whisper = makeWhisperPresentation()
        let tiny = makeTinyPresentation()
        let installs = makeInstallRecords()

        let cleanUpSubtitle = L10n.tr("dictationPage.a.model.fixes.grammar.punctuation.and.misheard.words")
            + cleanUpRoute()

        let microphoneTitle = Self.selectedMicrophoneTitle(store)
        let positions = Self.hudPositions()
        let hudPositionTitle = positions.first { $0.0 == settings.hudPosition }?.1
            ?? positions.first?.1
            ?? ""
        let showsHudPlacement = settings.hudPosition == .top
        let placements = Self.hudPlacements(notched: store.status.notched, current: settings.hudPlacement)
        let hudPlacementTitle = placements.first { $0.0 == settings.hudPlacement }?.1
            ?? placements.first?.1
            ?? ""
        let looks = Self.processingLooks()
        let processingLookTitle = looks.first { $0.0 == settings.processingLook }?.1
            ?? looks.first?.1
            ?? ""

        return [
            "enabled": .bool(settings.enabled),
            "showsSetup": .bool(!settings.onboarding.complete),
            "showsReopen": .bool(isListenerFailed()),
            "permissions": .list(permissions),
            "shortcutSubtitle": .string(shortcutRecorder.subtitle),
            "shortcutCapsText": .string(shortcutRecorder.capsText),
            "shortcutButtonTitle": .string(shortcutRecorder.buttonTitle),
            "shortcutButtonEnabled": .bool(shortcutRecorder.enabled),
            "shortcutRecording": .bool(shortcutRecorder.recording),
            "showsShortcutSide": .bool(showsShortcutSide),
            "shortcutSideSubtitle": .string(shortcutSideSubtitle),
            "shortcutSideTitles": .list(shortcutSideTitles),
            "shortcutSideIndex": .int(shortcutSideIndex),
            "shortcutModeSubtitle": .string(shortcutModeSubtitle),
            "shortcutModeTitle": .string(settings.mode.title),
            "showsCancelShortcut": .bool(showsCancelShortcut),
            "cancelSubtitle": .string(cancelRecorder.subtitle),
            "cancelCapsText": .string(cancelRecorder.capsText),
            "cancelButtonTitle": .string(cancelRecorder.buttonTitle),
            "cancelButtonEnabled": .bool(cancelRecorder.enabled),
            "cancelRecording": .bool(cancelRecorder.recording),
            "showsCancelDefault": .bool(showsCancelDefault),
            "engineSubtitle": .string(engineSubtitle),
            "engineTitle": .string(engineTitle),
            "languageTitle": .string(languageTitle),
            "whisperSubtitle": .string(whisper.subtitle),
            "whisperMode": .string(whisper.mode),
            "whisperButtonTitle": .string(whisper.buttonTitle),
            "whisperButtonEnabled": .bool(whisper.buttonEnabled),
            "tinySubtitle": .string(tiny.subtitle),
            "tinyMode": .string(tiny.mode),
            "tinyButtonTitle": .string(tiny.buttonTitle),
            "tinyButtonEnabled": .bool(tiny.buttonEnabled),
            "installs": .list(installs),
            "showsLog": .bool(state.showsLog),
            "cleanUp": .bool(settings.cleanUp),
            "cleanUpSubtitle": .string(cleanUpSubtitle),
            "vocabulary": .string(vocabularyText),
            "vocabularySubtitle": .string(vocabularySubtitle),
            "showsImport": .bool(state.importCandidates != nil),
            "importRows": .list(importRows),
            "importSubtitle": .string(importSubtitle),
            "importCanAdd": .bool(state.importCandidates?.contains(where: \.checked) ?? false),
            "refineShown": .bool(state.harvestResult != nil),
            "refineOn": .bool(state.refineOn),
            "refineEnabled": .bool(state.refineOn && !state.refining && state.importCandidates?.contains(where: \.checked) == true),
            "refineNote": .string(state.refineNote ?? ""),
            "showsHarvest": .bool(harvestStepOpen),
            "harvestRows": .list(harvestRows),
            "harvestUnrecognized": .string(harvestUnrecognized),
            "harvestCanCollect": .bool(harvestCanCollect),
            "harvestTitle": .string(harvestTitle),
            "harvestStartEnabled": .bool(!state.harvestReading),
            "harvestAddEnabled": .bool(harvestIdle),
            "harvestBusy": .bool(harvestStepOpen && (state.harvestCancel != nil || state.harvestFiles?.contains { $0.info == nil } == true)),
            "harvestNote": .string(makeHarvestNote()),
            "moreOptions": .bool(state.moreOptions),
            "microphoneTitle": .string(microphoneTitle),
            "avoidBluetoothMicrophone": .bool(settings.avoidBluetoothMicrophone),
            "releaseMicrophoneWhileIdle": .bool(settings.releaseMicrophoneWhileIdle),
            "sounds": .bool(settings.sounds),
            "soundVolume": .double(settings.soundVolume),
            "muteOtherAudio": .bool(settings.muteOtherAudio),
            "hudPositionTitle": .string(hudPositionTitle),
            "showsHudPlacement": .bool(showsHudPlacement),
            "hudPlacementTitle": .string(hudPlacementTitle),
            "processingLookTitle": .string(processingLookTitle),
            "typeAsYouSpeak": .bool(settings.typesAsYouSpeak),
            "restoreClipboard": .bool(settings.restoreClipboard),
            "copyOnly": .bool(settings.copyOnly)
        ]
    }

    func flushVocabulary() {
        guard let work = state.vocabularyPending else { return }
        work.perform()
        work.cancel()
        state.vocabularyPending = nil
    }

    private static func saveVocabulary(state: DictationPageState, store: DictationSettingsStore) {
        let text = state.vocabularyDraft ?? ""
        let parsed = DictationVocabulary.parseDetailed(text, now: Date())
        let saved = store.vocabulary.update { DictationVocabulary.merged(parsed.entries, into: $0) }
        state.vocabularyRejected = parsed.rejected
        if !saved {
            state.vocabularyDraft = nil
        }
        state.vocabularyPending = nil
    }

    nonisolated static func readImportSources(handy: URL, wispr: URL) -> (found: [DictationImportCandidate], error: String?) {
        let now = Date()
        var found: [DictationImportCandidate] = []
        var errors: [String] = []
        if FileManager.default.fileExists(atPath: handy.path) {
            if let data = try? Data(contentsOf: handy), let rows = DictationVocabularyImport.handy(data, now: now) {
                found += rows
            } else {
                errors.append(HarnessMessage.text(DictationVocabularyImport.handyUnreadable()))
            }
        }
        if FileManager.default.fileExists(atPath: wispr.path) {
            switch DictationVocabularyImport.wisprRows(wispr) {
            case let .success(rows): found += DictationVocabularyImport.wispr(rows, now: now)
            case let .failure(error): errors.append(HarnessMessage.text(error))
            }
        }
        return (found, errors.isEmpty ? nil : errors.joined(separator: "\n"))
    }

    nonisolated static func harvestFiles(home: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        let folders = [".claude"] + names.filter { $0.hasPrefix(".claude") }.sorted()
        let projects = ((try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent(".gemini/tmp").path)) ?? []).sorted()
        let paths = folders.map { "\($0)/history.jsonl" } + [".codex/history.jsonl", ".gemini/antigravity-cli/history.jsonl"] + projects.map { ".gemini/tmp/\($0)/logs.json" }
        var seen = Set<String>()
        return paths.map { home.appendingPathComponent($0) }.filter { url in
            FileManager.default.fileExists(atPath: url.path) && seen.insert(url.resolvingSymlinksInPath().path).inserted
        }
    }

    private func addHarvestFiles(_ urls: [URL], chosen: Bool) {
        guard state.harvestFiles != nil else { return }
        var present = Set(state.harvestFiles?.map { $0.url.resolvingSymlinksInPath().path } ?? []).union(state.harvestRejected)
        let added = urls.filter { !DictationHarvest.forbidden($0) }.filter { present.insert($0.resolvingSymlinksInPath().path).inserted }
        guard !added.isEmpty else { return }
        state.harvestFiles? += added.map { url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return DictationHarvestFile(url: url, info: nil, size: size, chosen: chosen, checked: false)
        }
        inspectHarvest(added) { [weak self, state] infos in
            guard state.harvestFiles != nil else { return }
            for (url, info) in zip(added, infos) {
                guard let index = state.harvestFiles?.firstIndex(where: { $0.url == url && $0.info == nil }) else { continue }
                if info.format == nil {
                    state.harvestFiles?.remove(at: index)
                    if state.harvestRejected.insert(url.resolvingSymlinksInPath().path).inserted, !info.empty {
                        state.harvestUnrecognized += 1
                    }
                } else {
                    let chosen = state.harvestFiles?[index].chosen ?? false
                    state.harvestFiles?[index].info = info
                    state.harvestFiles?[index].checked = chosen && info.ready
                }
            }
            self?.invalidate()
        }
    }

    private func makeHarvestRows() -> [Value] {
        guard let files = state.harvestFiles else { return [] }
        let sizes = ByteCountFormatter()
        sizes.countStyle = .file
        return files.enumerated().flatMap { index, file -> [Value] in
            var subtitle = "\((file.url.path as NSString).abbreviatingWithTildeInPath) · \(sizes.string(fromByteCount: Int64(file.size)))"
            if let reason = Self.harvestReason(file) {
                subtitle += "\n" + reason
            }
            let row = Value.record([
                "id": .string(String(index)),
                "file": .string(String(index)),
                "author": .string(""),
                "title": .string(file.info?.format?.title ?? file.url.lastPathComponent),
                "subtitle": .string(subtitle),
                "checked": .bool(file.info?.format == .telegramChat ? file.author != nil : file.checked),
                "ready": .bool(file.info?.ready == true)
            ])
            guard file.info?.format == .telegramChat, file.info?.failure == nil else { return [row] }
            return [row] + (file.info?.authors ?? []).map { author in
                .record([
                    "id": .string("\(index)-\(author.id)"),
                    "file": .string(String(index)),
                    "author": .string(author.id),
                    "title": .string(L10n.tr("dictationPage.vocabulary.harvest.author", author.name, author.messages)),
                    "subtitle": .string(""),
                    "checked": .bool(file.author == author.id),
                    "ready": .bool(true)
                ])
            }
        }
    }

    private var harvestIdle: Bool {
        !state.harvestReading && state.harvestFiles?.allSatisfy { $0.info != nil } != false
    }

    private var harvestStepOpen: Bool {
        state.harvestFiles != nil && state.harvestResult == nil
    }

    private func closeHarvest() {
        state.harvestCancel?.cancel()
        state.harvestCancel = nil
        state.harvestFiles = nil
        state.harvestUnrecognized = 0
        state.harvestRejected = []
        state.harvestSkipped = []
    }

    private static func harvestReason(_ file: DictationHarvestFile) -> String? {
        guard let info = file.info else { return nil }
        if let failure = info.failure {
            return HarnessMessage.text(failure)
        }
        switch info.format {
        case .telegram where info.own == nil: return L10n.tr("dictationPage.vocabulary.harvest.no.account")
        case .telegramChat where file.author == nil: return L10n.tr("dictationPage.vocabulary.harvest.choose.self")
        default: return nil
        }
    }

    private static func harvestSource(_ file: DictationHarvestFile) -> DictationHarvestSource? {
        guard let info = file.info, let format = info.format, info.failure == nil else { return nil }
        if format == .telegramChat {
            return file.author.map { DictationHarvestSource(url: file.url, format: format, author: $0) }
        }
        return file.checked && info.ready ? DictationHarvestSource(url: file.url, format: format) : nil
    }

    private func makeImportRows() -> [Value] {
        guard let candidates = state.importCandidates else { return [] }
        return candidates.enumerated().compactMap { index, candidate in
            guard DictationVocabularyImport.visible([candidate]).count == 1 else { return nil }
            let term = candidate.term
            let text = term.heard.isEmpty ? term.written : term.heard.map { "\($0) → \(term.written)" }.joined(separator: ", ")
            let verdict = state.refineVerdicts[term.written].map { " · " + Self.refineLabel($0) } ?? ""
            let phrase = state.refineOn && candidate.checked ? state.harvestResult?.phrases(for: [term.written]).values.first : nil
            return .record([
                "id": .string(String(index)),
                "text": .string(text),
                "origin": .string(candidate.origin + verdict),
                "reason": .string(Self.importReason(candidate.reason)),
                "checked": .bool(candidate.checked),
                "phrase": .string(phrase ?? "")
            ])
        }
    }

    private func makeImportSubtitle() -> String {
        guard let candidates = state.importCandidates else { return "" }
        let summary = DictationVocabularyImport.summary(candidates)
        var lines = [L10n.tr("dictationPage.vocabulary.import.summary", summary.adding, summary.total)]
        if summary.existing > 0 || summary.unfit > 0 {
            lines.append(L10n.tr("dictationPage.vocabulary.import.skipped", summary.existing, summary.unfit))
        }
        if let result = state.harvestResult {
            lines.append(L10n.tr("dictationPage.vocabulary.harvest.summary", result.candidates.count, result.total, result.secrets, result.common))
        }
        if let error = state.importError {
            lines.append(error)
        }
        return lines.joined(separator: "\n")
    }

    private func makeHarvestNote() -> String {
        guard let result = state.harvestResult else { return "" }
        var lines = result.candidates.isEmpty ? [L10n.tr("dictationPage.vocabulary.harvest.nothing")] : []
        lines += state.harvestSkipped.map { L10n.tr("dictationPage.vocabulary.harvest.skipped.self", $0.lastPathComponent) }
        lines += result.unreadable
            .sorted { $0.key.path < $1.key.path }
            .map { "\($0.key.lastPathComponent): \(HarnessMessage.text($0.value))" }
        return lines.joined(separator: "\n")
    }

    private func collectHarvest() {
        guard harvestStepOpen, harvestIdle, let files = state.harvestFiles else { return }
        let sources = files.compactMap(Self.harvestSource)
        guard !sources.isEmpty else { return }
        let skipped = files.filter { $0.info?.format == .telegramChat && $0.info?.failure == nil && $0.author == nil }.map(\.url)
        flushVocabulary()
        let existing = store.vocabulary.entries
        let cancel = DictationHarvestCancel()
        state.harvestReading = true
        state.harvestCancel = cancel
        invalidate()
        let journal = journal
        readHarvest(sources, existing, cancel) { [weak self, state] result in
            state.harvestReading = false
            if state.harvestCancel === cancel {
                state.harvestCancel = nil
            }
            guard !cancel.isCancelled, state.harvestFiles != nil, let result else {
                self?.invalidate()
                return
            }
            state.harvestSkipped = skipped
            state.harvestResult = result
            state.importCandidates = result.candidates
            state.importError = nil
            journal(Self.harvestJournal(result))
            self?.invalidate()
        }
    }

    private func refineChecked() {
        guard state.refineOn, !state.refining, let result = state.harvestResult, let candidates = state.importCandidates else { return }
        let terms = candidates.filter(\.checked).map(\.term.written)
        guard !terms.isEmpty else { return }
        let phrases = result.phrases(for: terms)
        state.refineRun += 1
        let run = state.refineRun
        state.refining = true
        invalidate()
        let journal = journal
        refineHarvest(terms, phrases) { [weak self, state] answer in
            guard state.refineRun == run else { return }
            state.refining = false
            var verdicts: [String: DictationHarvestVerdict] = [:]
            switch answer {
            case let .success(found) where found.isEmpty:
                state.refineNote = L10n.tr("dictationPage.vocabulary.refine.unclear")
            case let .success(found):
                verdicts = found
                terms.forEach { state.refineVerdicts[$0] = nil }
                state.refineVerdicts.merge(found) { _, new in new }
                state.refineNote = nil
            case let .failure(failure):
                state.refineNote = HarnessMessage.text(failure)
            }
            journal(Self.refineJournal(sent: terms.count, phrases: phrases.count, verdicts: verdicts))
            self?.invalidate()
        }
    }

    nonisolated static func harvestJournal(_ result: DictationHarvestResult) -> String {
        "harvest: candidates \(result.candidates.count), total \(result.total), secrets \(result.secrets), common \(result.common), unreadable \(result.unreadable.count)"
    }

    nonisolated static func refineJournal(sent: Int, phrases: Int, verdicts: [String: DictationHarvestVerdict]) -> String {
        let terms = verdicts.values.filter { $0 == .term }.count
        return "harvest refine: sent \(sent), with phrase \(phrases), term \(terms), common \(verdicts.count - terms)"
    }

    private static func refineLabel(_ verdict: DictationHarvestVerdict) -> String {
        switch verdict {
        case .term: return L10n.tr("dictationPage.vocabulary.refine.term")
        case .common: return L10n.tr("dictationPage.vocabulary.refine.common")
        }
    }

    private static func importReason(_ code: String?) -> String {
        switch code {
        case DictationVocabularyImport.learned: return L10n.tr("dictationPage.vocabulary.import.learned")
        case DictationVocabularyImport.team: return L10n.tr("dictationPage.vocabulary.import.team")
        case DictationVocabularyImport.conflict: return L10n.tr("dictationPage.vocabulary.import.conflict")
        case DictationVocabularyImport.notTerm: return L10n.tr("dictationPage.vocabulary.import.not.a.term")
        default: return ""
        }
    }

    private func closeImport() {
        state.importCandidates = nil
        state.importError = nil
        state.harvestResult = nil
        state.harvestSkipped = []
        state.refineOn = false
        state.refining = false
        state.refineRun += 1
        state.refineVerdicts = [:]
        state.refineNote = nil
    }

    private func addImport() {
        flushVocabulary()
        let chosen = state.importCandidates ?? []
        let source = state.harvestResult == nil ? DictationTerm.imported : DictationTerm.harvested
        var saved = store.vocabulary.update { DictationVocabularyImport.adding(chosen, to: $0, source: source) }
        if !saved {
            saved = store.vocabulary.update { DictationVocabularyImport.adding(chosen, to: $0, source: source) }
        }
        if saved {
            closeImport()
            closeHarvest()
            let kept = state.vocabularyRejected.map(\.line)
            let text = ([DictationVocabulary.render(store.vocabulary.entries)] + kept).filter { !$0.isEmpty }.joined(separator: "\n")
            state.vocabularyDraft = kept.isEmpty ? nil : text
        }
        invalidate()
    }

    private static func rejectionReason(_ reason: DictationVocabulary.Rejection) -> String {
        switch reason {
        case .lines: return L10n.tr("dictationPage.vocabulary.reason.lines")
        case .length: return L10n.tr("dictationPage.vocabulary.reason.length")
        case .words: return L10n.tr("dictationPage.vocabulary.reason.words")
        case .empty: return L10n.tr("dictationPage.vocabulary.reason.empty")
        case .duplicate: return L10n.tr("dictationPage.vocabulary.reason.duplicate")
        case .chain: return L10n.tr("dictationPage.vocabulary.reason.chain")
        case .nested: return L10n.tr("dictationPage.vocabulary.reason.nested")
        case .overlap: return L10n.tr("dictationPage.vocabulary.reason.overlap")
        case .conflict: return L10n.tr("dictationPage.vocabulary.reason.conflict")
        case .arrows: return L10n.tr("dictationPage.vocabulary.reason.arrows")
        }
    }

    private static func vocabularySubtitle(draftRejected: [(line: String, reason: DictationVocabulary.Rejection)], vocabulary: DictationVocabulary) -> String {
        var lines = [L10n.tr("dictationPage.vocabulary.format")]
        let rejected = (draftRejected + zip(vocabulary.rejected, vocabulary.rejectedReasons).map { (line: $0, reason: $1) })
            .map { "\($0.line) – \(rejectionReason($0.reason))" }
        if !rejected.isEmpty {
            let shown = rejected.prefix(3).joined(separator: "; ")
            let more = rejected.count > 3 ? " +\(rejected.count - 3)" : ""
            lines.append(L10n.tr("dictationPage.vocabulary.rejected", shown + more))
        }
        if vocabulary.hidden > 0 {
            lines.append(L10n.tr("dictationPage.vocabulary.hidden", vocabulary.hidden))
        }
        return lines.joined(separator: "\n")
    }

    func handle(event: String, args: [Value]) {
        switch event {
        case "setEnabled":
            guard let enabled = Self.boolArg(args.first) else { return }
            setEnabled(enabled)
            invalidate()

        case "showOnboarding":
            showOnboarding()

        case "reopen":
            reopenDictation()

        case "allowPermission":
            guard let id = args.first?.asString else { return }
            switch id {
            case "microphone":
                allowPermission(.microphone)
            case "accessibility":
                allowPermission(.accessibility)
            case "speechRecognition":
                allowPermission(.speechRecognition)
            default:
                return
            }
            invalidate()

        case "toggleShortcutRecorder":
            guard state.shortcut.phase != .saved else { return }
            state.shortcut.toggle(
                others: { [weak store] in
                    guard let store else { return [] }
                    return store.settings.mode.toggle ? [store.settings.cancel] : []
                },
                save: { [weak store] binding in
                    store?.update { $0.shortcut = binding }
                },
                setActive: store.setRecorderActive
            )
            invalidate()

        case "setShortcutSide":
            guard let index = Self.intArg(args.first), Self.modifierSides.indices.contains(index) else { return }
            store.update { $0.shortcut.setStandaloneSide(Self.modifierSides[index]) }
            invalidate()

        case "openShortcutModeMenu":
            let modes = DictationShortcutMode.allCases
            let current = store.settings.mode
            presentMenu(modes.map { mode in
                DictatorLoomMenuItem(mode.title, selected: mode == current) { [weak self] in
                    self?.selectShortcutMode(mode)
                }
            })

        case "selectShortcutMode":
            let modes = DictationShortcutMode.allCases
            guard let index = Self.intArg(args.first), modes.indices.contains(index) else { return }
            selectShortcutMode(modes[index])

        case "toggleCancelRecorder":
            guard state.cancel.phase != .saved else { return }
            state.cancel.toggle(
                others: { [weak store] in
                    guard let store else { return [] }
                    return [store.settings.shortcut]
                },
                save: { [weak store] binding in
                    store?.update { $0.cancel = binding }
                },
                setActive: store.setRecorderActive
            )
            invalidate()

        case "restoreCancelDefault":
            store.update { $0.cancel = .cancelDefault }
            invalidate()

        case "openEngineMenu":
            let current = store.settings.engine
            presentMenu(Self.engineChoices.map { choice in
                DictatorLoomMenuItem(Self.engineTitle(choice), selected: choice == current) { [weak self] in
                    self?.selectEngine(choice)
                }
            })

        case "selectEngine":
            guard let index = Self.intArg(args.first), Self.engineChoices.indices.contains(index) else { return }
            selectEngine(Self.engineChoices[index])

        case "pickLanguage":
            let selected = store.settings.locale ?? ""
            let automatic = L10n.tr("dictationOnboardingView.automatic")
            let options = [PickerLoomPanel.Option(id: "", title: automatic)]
                + store.status.languages.map { PickerLoomPanel.Option(id: $0.id, title: $0.title) }
            let title = L10n.tr("dictationOnboardingView.language")
            let copy = PickerLoomPanel.Copy(
                searchPlaceholder: L10n.tr("dictationPage.search.languages"),
                emptyTitle: L10n.tr("dictationPage.no.languages.found"),
                emptySubtitle: L10n.tr("dictationPage.try.a.language.name.or.a.code.like")
            )
            presentLanguagePicker(title, options, selected, copy) { [weak self] id in
                self?.selectLanguage(id)
            }

        case "selectLanguage":
            guard let id = args.first?.asString else { return }
            selectLanguage(id)

        case "whisperAction":
            handleWhisperAction()

        case "tinyAction":
            handleTinyAction()

        case "cancelInstall":
            cancelInstall()
            invalidate()

        case "retryInstall":
            guard let id = args.first?.asString else { return }
            if id == "whisper" {
                store.providers.installWhisper()
                invalidate()
            } else if id == HarnessPlugins.tinyasrId {
                store.providers.retryTiny()
                invalidate()
            }

        case "toggleInstallLog":
            state.showsLog.toggle()
            invalidate()

        case "setCleanUp":
            guard let value = Self.boolArg(args.first) else { return }
            store.update { $0.cleanUp = value }
            invalidate()

        case "setVocabulary":
            state.vocabularyDraft = args.first?.asString ?? ""
            state.vocabularyPending?.cancel()
            let work = DispatchWorkItem { [state, store, invalidate] in
                MainActor.assumeIsolated {
                    Self.saveVocabulary(state: state, store: store)
                    invalidate()
                }
            }
            state.vocabularyPending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
            invalidate()

        case "startImport":
            guard !state.importReading, state.harvestFiles == nil, !state.harvestReading else { return }
            state.importReading = true
            readImport { [weak self, state] found, error in
                state.importReading = false
                guard let self else { return }
                self.flushVocabulary()
                self.state.importCandidates = DictationVocabularyImport.candidates(found, existing: self.store.vocabulary.entries)
                self.state.importError = error
                self.invalidate()
            }

        case "setImportRow":
            guard let index = args.first?.asString.flatMap(Int.init),
                  let candidates = state.importCandidates,
                  let value = Self.boolArg(args.dropFirst().first),
                  candidates.indices.contains(index) else { return }
            if value, !candidates[index].checked, !DictationVocabularyImport.canCheck(index, in: candidates, existing: store.vocabulary.entries) {
                invalidate()
                return
            }
            state.importCandidates?[index].checked = value
            invalidate()

        case "addImport":
            guard state.importCandidates?.contains(where: \.checked) == true else { return }
            addImport()

        case "cancelImport":
            closeImport()
            invalidate()

        case "setRefine":
            guard let value = Self.boolArg(args.first) else { return }
            state.refineOn = value
            if !value {
                state.refineRun += 1
                state.refining = false
                state.refineNote = nil
            }
            invalidate()

        case "refineChecked":
            refineChecked()

        case "startHarvest":
            guard !state.harvestReading, !state.importReading, state.harvestFiles == nil, state.importCandidates == nil else { return }
            state.harvestFiles = []
            state.harvestUnrecognized = 0
            state.harvestRejected = []
            addHarvestFiles(findHarvestFiles(), chosen: false)
            invalidate()

        case "addHarvestFile":
            guard harvestStepOpen, harvestIdle else { return }
            chooseHarvestFiles { [weak self] urls in
                self?.addHarvestFiles(urls, chosen: true)
                self?.invalidate()
            }

        case "setHarvestSource":
            guard let index = args.first?.asString.flatMap(Int.init),
                  let value = Self.boolArg(args.dropFirst().first),
                  harvestStepOpen,
                  let files = state.harvestFiles,
                  files.indices.contains(index),
                  files[index].info?.ready == true else { return }
            state.harvestFiles?[index].checked = value
            invalidate()

        case "setHarvestAuthor":
            guard let index = args.first?.asString.flatMap(Int.init),
                  let author = args.dropFirst().first?.asString,
                  let value = Self.boolArg(args.dropFirst(2).first),
                  harvestStepOpen,
                  let files = state.harvestFiles,
                  files.indices.contains(index),
                  let info = files[index].info,
                  info.format == .telegramChat,
                  info.failure == nil,
                  info.authors.contains(where: { $0.id == author }) else { return }
            if value {
                state.harvestFiles?[index].author = author
            } else if files[index].author == author {
                state.harvestFiles?[index].author = nil
            }
            invalidate()

        case "collectHarvest":
            collectHarvest()

        case "cancelHarvest":
            guard harvestStepOpen else { return }
            if state.harvestReading {
                state.harvestCancel?.cancel()
                state.harvestCancel = nil
            } else {
                closeHarvest()
            }
            invalidate()

        case "toggleMoreOptions":
            state.moreOptions.toggle()
            invalidate()

        case "openMicrophoneMenu":
            let devices = store.status.microphones
            let ids: [String?] = [nil] + devices.map { Optional($0.id) }
            let titles = [L10n.tr("dictationPage.system.default")] + devices.map(\.title)
            let selected = ids.firstIndex(of: store.settings.microphone) ?? 0
            presentMenu(titles.enumerated().map { index, title in
                DictatorLoomMenuItem(title, selected: index == selected) { [weak self] in
                    self?.selectMicrophone(at: index)
                }
            })

        case "selectMicrophone":
            guard let index = Self.intArg(args.first) else { return }
            selectMicrophone(at: index)

        case "setAvoidBluetoothMicrophone":
            guard let value = Self.boolArg(args.first) else { return }
            store.update { $0.avoidBluetoothMicrophone = value }
            invalidate()

        case "openMicrophoneUseMenu":
            let release = store.settings.releaseMicrophoneWhileIdle
            let titles = [
                L10n.tr("dictationPage.only.while.dictating"),
                L10n.tr("dictationPage.always")
            ]
            let selected = release ? 0 : 1
            presentMenu(titles.enumerated().map { index, title in
                DictatorLoomMenuItem(title, selected: index == selected) { [weak self] in
                    self?.selectMicrophoneUse(at: index)
                }
            })

        case "selectMicrophoneUse":
            guard let index = Self.intArg(args.first), index == 0 || index == 1 else { return }
            selectMicrophoneUse(at: index)

        case "setSounds":
            guard let value = Self.boolArg(args.first) else { return }
            store.update { $0.sounds = value }
            invalidate()

        case "setSoundVolume":
            guard store.settings.sounds, let value = Self.doubleArg(args.first) else { return }
            let clamped = min(max(value, 0), 1)
            store.update { $0.soundVolume = clamped }
            invalidate()

        case "setMuteOtherAudio":
            guard let value = Self.boolArg(args.first) else { return }
            store.update { $0.muteOtherAudio = value }
            invalidate()

        case "openHudPositionMenu":
            let positions = Self.hudPositions()
            let current = store.settings.hudPosition
            presentMenu(positions.map { position, title in
                DictatorLoomMenuItem(title, selected: position == current) { [weak self] in
                    self?.selectHudPosition(position)
                }
            })

        case "selectHudPosition":
            let positions = Self.hudPositions()
            guard let index = Self.intArg(args.first), positions.indices.contains(index) else { return }
            selectHudPosition(positions[index].0)

        case "openHudPlacementMenu":
            let placements = Self.hudPlacements(notched: store.status.notched, current: store.settings.hudPlacement)
            let current = store.settings.hudPlacement
            presentMenu(placements.map { placement, title in
                DictatorLoomMenuItem(title, selected: placement == current) { [weak self] in
                    self?.selectHudPlacement(placement)
                }
            })

        case "selectHudPlacement":
            let placements = Self.hudPlacements(notched: store.status.notched, current: store.settings.hudPlacement)
            guard let index = Self.intArg(args.first), placements.indices.contains(index) else { return }
            selectHudPlacement(placements[index].0)

        case "openProcessingLookMenu":
            let looks = Self.processingLooks()
            let current = store.settings.processingLook
            presentMenu(looks.map { look, title in
                DictatorLoomMenuItem(title, selected: look == current) { [weak self] in
                    self?.selectProcessingLook(look)
                }
            })

        case "selectProcessingLook":
            let looks = Self.processingLooks()
            guard let index = Self.intArg(args.first), looks.indices.contains(index) else { return }
            selectProcessingLook(looks[index].0)

        case "setTypeAsYouSpeak":
            guard let value = Self.boolArg(args.first) else { return }
            store.update { $0.typeAsYouSpeak = value }
            invalidate()

        case "setRestoreClipboard":
            guard let value = Self.boolArg(args.first) else { return }
            store.update { $0.restoreClipboard = value }
            invalidate()

        case "setCopyOnly":
            guard let value = Self.boolArg(args.first) else { return }
            store.update { $0.copyOnly = value }
            invalidate()

        default:
            break
        }
    }

    func reveal(_ focus: String) {
        if focus.hasPrefix("dictation.microphone") {
            state.moreOptions = true
        }
    }

    // MARK: - Selection helpers

    private func selectShortcutMode(_ mode: DictationShortcutMode) {
        store.update { $0.mode = mode }
        invalidate()
    }

    private func selectEngine(_ choice: DictationEngineChoice) {
        store.update { $0.engine = choice }
        invalidate()
    }

    private func selectLanguage(_ id: String) {
        guard id.isEmpty || store.status.languages.contains(where: { $0.id == id }) else { return }
        store.update { $0.locale = id.isEmpty ? nil : id }
        invalidate()
    }

    private func selectMicrophone(at index: Int) {
        let ids: [String?] = [nil] + store.status.microphones.map { Optional($0.id) }
        guard ids.indices.contains(index) else { return }
        store.update { $0.microphone = ids[index] }
        invalidate()
    }

    private func selectMicrophoneUse(at index: Int) {
        store.update { $0.releaseMicrophoneWhileIdle = (index == 0) }
        invalidate()
    }

    private func selectHudPosition(_ position: DictationHUDPosition) {
        store.update { $0.hudPosition = position }
        invalidate()
    }

    private func selectHudPlacement(_ placement: DictationHUDPlacement) {
        store.update { $0.hudPlacement = placement }
        invalidate()
    }

    private func selectProcessingLook(_ look: DictationProcessingLook) {
        store.update { $0.processingLook = look }
        invalidate()
    }

    private func handleWhisperAction() {
        let installing = installProgress(for: "whisper")?.isActive == true
        let starting = store.status.whisper == .agentStopped && controller.phase == .starting
        guard !installing, !starting else { return }
        switch store.status.whisper {
        case .notInstalled:
            guard controller.isProvisioned,
                  controller.installingPlugin == nil,
                  controller.waitingToInstall == nil else { return }
            store.providers.installWhisper()
            invalidate()
        case .agentStopped:
            store.providers.startAgent()
            invalidate()
        case .installed, .unknown:
            break
        }
    }

    private func handleTinyAction() {
        let installing = installProgress(for: HarnessPlugins.tinyasrId)?.isActive == true
        let busy = controller.installingPlugin != nil || controller.waitingToInstall != nil
        guard !installing else { return }
        switch store.status.tiny {
        case .ready:
            guard !busy else { return }
            store.providers.installTiny(true)
            invalidate()
        case .unavailable:
            guard !busy else { return }
            store.providers.installTiny(false)
            invalidate()
        case .notInstalled:
            guard controller.isProvisioned, !busy else { return }
            store.providers.installTiny(false)
            invalidate()
        case .agentStopped:
            store.providers.startAgent()
            invalidate()
        case .starting, .unknown:
            break
        }
    }

    // MARK: - State builders

    private func makePermissionRecords() -> [Value] {
        let permissions = readPermissions()
        var items: [Value] = []
        if permissions.microphone != .ready {
            items.append(Self.permissionRecord(
                id: "microphone",
                title: L10n.tr("dictationOnboardingView.microphone"),
                symbol: "mic.fill",
                subtitle: L10n.tr("dictationPage.dictator.can.t.record.dictation.until.microphone.access"),
                state: permissions.microphone,
                guided: false,
                stale: false
            ))
        }
        if permissions.accessibility != .ready {
            items.append(Self.permissionRecord(
                id: "accessibility",
                title: L10n.tr("dictationOnboardingView.accessibility"),
                symbol: "accessibility",
                subtitle: store.accessibilityStale
                    ? L10n.tr("dictationPage.an.older.entry.for.this.app.can.keep")
                    : L10n.tr("dictationPage.dictator.can.t.notice.the.dictation.shortcut.or"),
                state: permissions.accessibility,
                guided: true,
                stale: store.accessibilityStale
            ))
        }
        if let speech = permissions.speechRecognition, speech != .ready {
            items.append(Self.permissionRecord(
                id: "speechRecognition",
                title: L10n.tr("dictationOnboardingView.speech.recognition"),
                symbol: "text.bubble.fill",
                subtitle: L10n.tr("dictationPage.turns.your.speech.into.text.on.this.mac"),
                state: speech,
                guided: false,
                stale: false
            ))
        }
        return items
    }

    private static func permissionRecord(
        id: String,
        title: String,
        symbol: String,
        subtitle: String,
        state: DictationPermissionState,
        guided: Bool,
        stale: Bool
    ) -> Value {
        if state == .needsRestart {
            return .record([
                "id": .string(id),
                "icon": .string("icon:\(symbol):amber"),
                "title": .string(title),
                "subtitle": .string(subtitle + L10n.tr("dictationPage.needs.a.restart")),
                "buttonTitle": .string("")
            ])
        }
        let buttonTitle: String
        if stale {
            buttonTitle = L10n.tr("dictationOnboardingView.still.grey.fix.it")
        } else if state == .needsRequest || guided {
            buttonTitle = L10n.tr("dictationOnboardingView.allow")
        } else {
            buttonTitle = L10n.tr("dictationPage.open.system.settings")
        }
        return .record([
            "id": .string(id),
            "icon": .string("icon:\(symbol):amber"),
            "title": .string(title),
            "subtitle": .string(subtitle),
            "buttonTitle": .string(buttonTitle)
        ])
    }

    private struct RecorderPresentation {
        let subtitle: String
        let capsText: String
        let buttonTitle: String
        let enabled: Bool
        let recording: Bool
    }

    private static func recorderPresentation(
        subtitle: String,
        model: ShortcutRecorderModel,
        binding: ShortcutBinding,
        warnings: [String]
    ) -> RecorderPresentation {
        let recording = model.phase == .recording
        let caps = recording ? (model.held?.keycaps ?? []) : Keycaps.caps(binding)
        let note = model.error ?? (recording || warnings.isEmpty ? nil : warnings.joined(separator: "\n"))
        let text = [subtitle, note].compactMap { $0 }.joined(separator: "\n")
        return RecorderPresentation(
            subtitle: text,
            capsText: caps.joined(separator: " "),
            buttonTitle: model.buttonTitle,
            enabled: model.phase != .saved,
            recording: recording
        )
    }

    private struct EngineAddonPresentation {
        let subtitle: String
        let mode: String
        let buttonTitle: String
        let buttonEnabled: Bool
    }

    private func makeWhisperPresentation() -> EngineAddonPresentation {
        let installing = installProgress(for: "whisper")?.isActive == true
        let starting = store.status.whisper == .agentStopped && controller.phase == .starting
        if installing {
            return EngineAddonPresentation(
                subtitle: L10n.tr("dictationOnboardingView.installing.whisper.in.the.agent.s.vm"),
                mode: "spinner",
                buttonTitle: "",
                buttonEnabled: false
            )
        }
        if starting {
            return EngineAddonPresentation(
                subtitle: L10n.tr("dictationOnboardingView.installed.starting.the.agent"),
                mode: "spinner",
                buttonTitle: "",
                buttonEnabled: false
            )
        }
        switch store.status.whisper {
        case .installed:
            return EngineAddonPresentation(
                subtitle: L10n.tr("dictationOnboardingView.installed"),
                mode: "mark",
                buttonTitle: "",
                buttonEnabled: false
            )
        case .notInstalled:
            let subtitle: String
            if !controller.isProvisioned {
                subtitle = L10n.tr("dictationOnboardingView.set.up.the.agent.s.vm.in.computer")
            } else if let other = controller.installingPlugin ?? controller.waitingToInstall, other != "whisper" {
                subtitle = L10n.tr("dictationOnboardingView.waiting.for.another.plugin.to.finish.installing")
            } else {
                subtitle = L10n.tr("dictationOnboardingView.transcribes.languages.this.mac.can.t.in.the")
            }
            return EngineAddonPresentation(
                subtitle: subtitle,
                mode: "button",
                buttonTitle: L10n.tr("dictationOnboardingView.install.whisper"),
                buttonEnabled: controller.isProvisioned && controller.installingPlugin == nil && controller.waitingToInstall == nil
            )
        case .agentStopped:
            return EngineAddonPresentation(
                subtitle: L10n.tr("dictationOnboardingView.start.the.agent.to.use.whisper"),
                mode: "button",
                buttonTitle: L10n.tr("dictationOnboardingView.start.agent"),
                buttonEnabled: true
            )
        case .unknown:
            return EngineAddonPresentation(
                subtitle: L10n.tr("dictationOnboardingView.checking"),
                mode: "none",
                buttonTitle: "",
                buttonEnabled: false
            )
        }
    }

    private func makeTinyPresentation() -> EngineAddonPresentation {
        let installing = installProgress(for: HarnessPlugins.tinyasrId)?.isActive == true
        let busy = controller.installingPlugin != nil || controller.waitingToInstall != nil
        if installing {
            return EngineAddonPresentation(
                subtitle: L10n.tr("dictationPage.building.tinyasr.in.the.agent.s.vm"),
                mode: "spinner",
                buttonTitle: "",
                buttonEnabled: false
            )
        }
        switch store.status.tiny {
        case .ready(let commit):
            return EngineAddonPresentation(
                subtitle: L10n.tr(
                    "dictationPage.installed.version.automatic.uses.it.for.russian.and",
                    L10n.argument(commit.prefix(7))
                ),
                mode: "button",
                buttonTitle: L10n.tr("dictationPage.update.to.latest"),
                buttonEnabled: !busy
            )
        case .starting:
            return EngineAddonPresentation(
                subtitle: L10n.tr("dictationPage.installed.starting"),
                mode: "spinner",
                buttonTitle: "",
                buttonEnabled: false
            )
        case .unavailable:
            return EngineAddonPresentation(
                subtitle: L10n.tr("dictationPage.installed.but.it.doesn.t.answer"),
                mode: "button",
                buttonTitle: L10n.tr("dictationPage.reinstall"),
                buttonEnabled: !busy
            )
        case .notInstalled:
            let subtitle: String
            if !controller.isProvisioned {
                subtitle = L10n.tr("dictationOnboardingView.set.up.the.agent.s.vm.in.computer")
            } else if busy {
                subtitle = L10n.tr("dictationOnboardingView.waiting.for.another.plugin.to.finish.installing")
            } else {
                subtitle = L10n.tr(
                    "dictationPage.sharper.dictation.in.russian.and.ukrainian.built.from",
                    L10n.argument(HarnessPlugins.tinyasr().downloadMB)
                )
            }
            return EngineAddonPresentation(
                subtitle: subtitle,
                mode: "button",
                buttonTitle: L10n.tr("dictationPage.install.tinyasr"),
                buttonEnabled: controller.isProvisioned && !busy
            )
        case .agentStopped:
            return EngineAddonPresentation(
                subtitle: L10n.tr("dictationPage.start.the.agent.to.use.tinyasr"),
                mode: "button",
                buttonTitle: L10n.tr("dictationOnboardingView.start.agent"),
                buttonEnabled: true
            )
        case .unknown:
            return EngineAddonPresentation(
                subtitle: L10n.tr("dictationOnboardingView.checking"),
                mode: "none",
                buttonTitle: "",
                buttonEnabled: false
            )
        }
    }

    private func makeInstallRecords() -> [Value] {
        state.ticks = false
        let ids = ["whisper", HarnessPlugins.tinyasrId]
        var records: [Value] = []
        for id in ids {
            guard let progress = installProgress(for: id) else { continue }
            state.ticks = state.ticks || progress.isActive
            let keptNote: String
            if id == HarnessPlugins.tinyasrId, case .ready = store.status.tiny {
                keptNote = L10n.tr("dictationPage.the.version.you.have.keeps.working")
            } else {
                keptNote = ""
            }
            if progress.isActive {
                records.append(.record([
                    "id": .string(id),
                    "mode": .string("active"),
                    "hasFraction": .bool(progress.fraction != nil),
                    "fraction": .double(progress.fraction ?? 0),
                    "elapsed": .string(Self.formatElapsed(progress.elapsed())),
                    "label": .string(progress.label),
                    "step": .string(progress.step ?? ""),
                    "canCancel": .bool(progress.canCancel),
                    "failureNote": .string(""),
                    "hasLog": .bool(false),
                    "logText": .string("")
                ]))
            } else if progress.stage == .failed {
                records.append(.record([
                    "id": .string(id),
                    "mode": .string("failed"),
                    "hasFraction": .bool(false),
                    "fraction": .double(0),
                    "elapsed": .string(""),
                    "label": .string(progress.label),
                    "step": .string(""),
                    "canCancel": .bool(false),
                    "failureNote": .string(keptNote),
                    "hasLog": .bool(!progress.log.isEmpty),
                    "logText": .string(state.showsLog ? progress.log.joined(separator: "\n") : "")
                ]))
            } else if progress.stage == .cancelled {
                records.append(.record([
                    "id": .string(id),
                    "mode": .string("cancelled"),
                    "hasFraction": .bool(false),
                    "fraction": .double(0),
                    "elapsed": .string(""),
                    "label": .string(progress.label),
                    "step": .string(""),
                    "canCancel": .bool(false),
                    "failureNote": .string(""),
                    "hasLog": .bool(false),
                    "logText": .string("")
                ]))
            }
        }
        return records
    }

    private func installProgress(for id: String) -> PluginInstallProgress? {
        readInstallProgress(id)
    }

    private func cleanUpRoute() -> String {
        let fast = controller.fastModel.isEmpty ? controller.model : controller.fastModel
        let cloud = fast.isEmpty ? L10n.tr("dictationPage.the.agent.s.model") : fast
        if onDeviceAIStatus() == "available" {
            return L10n.tr(
                "dictationPage.it.tries.this.mac.first.when.apple.intelligence",
                L10n.argument(cloud)
            )
        }
        return L10n.tr(
            "dictationPage.the.text.goes.to.so.the.agent.has",
            L10n.argument(cloud)
        )
    }

    private static func engineStatus(_ store: DictationSettingsStore) -> String {
        switch store.status.engine {
        case .checking:
            return L10n.tr("dictationOnboardingView.checking")
        case .ready:
            return store.status.engineLanguages ?? L10n.tr("dictationOnboardingView.ready")
        case .downloading(let progress):
            return L10n.tr("dictationPage.downloading", L10n.argument(Int((progress * 100).rounded())))
        case .unsupported(let language):
            return L10n.tr(
                "dictationPage.this.mac.can.t.transcribe",
                L10n.argument(language.isEmpty ? L10n.tr("common.yourLanguage") : language)
            )
        case .unavailable(let reason):
            return DictationRecognitionError.localizedReason(reason)
        case .whisperOnly:
            return L10n.tr("dictationOnboardingView.whisper.in.the.agent.s.vm")
        }
    }

    private static func engineTitle(_ choice: DictationEngineChoice) -> String {
        switch choice {
        case .automatic:
            return L10n.tr("dictationOnboardingView.automatic")
        case .apple:
            return L10n.tr("dictationPage.apple.on.this.mac")
        case .whisper:
            return L10n.tr("dictationOnboardingView.whisper.in.the.agent.s.vm")
        case .tinyasr:
            return L10n.tr("dictationPage.tinyasr.in.the.agent.s.vm")
        }
    }

    private static func selectedLanguageTitle(_ store: DictationSettingsStore) -> String {
        let selected = store.settings.locale ?? ""
        let automatic = L10n.tr("dictationOnboardingView.automatic")
        if selected.isEmpty {
            return automatic
        }
        return store.status.languages.first { $0.id == selected }?.title ?? automatic
    }

    private static func selectedMicrophoneTitle(_ store: DictationSettingsStore) -> String {
        let devices = store.status.microphones
        if let selected = store.settings.microphone,
           let device = devices.first(where: { $0.id == selected }) {
            return device.title
        }
        return L10n.tr("dictationPage.system.default")
    }

    private static func hudPositions() -> [(DictationHUDPosition, String)] {
        [
            (.top, L10n.tr("dictationPage.top")),
            (.bottom, L10n.tr("dictationPage.bottom")),
            (.hidden, L10n.tr("dictationPage.off"))
        ]
    }

    private static func hudPlacements(notched: Bool, current: DictationHUDPlacement) -> [(DictationHUDPlacement, String)] {
        let base: [(DictationHUDPlacement, String)] = [
            (.below, L10n.tr("dictationPage.below.the.menu.bar")),
            (.menuBar, L10n.tr("dictationPage.in.the.menu.bar"))
        ]
        return notched || current == .notch
            ? base + [(.notch, L10n.tr("dictationPage.from.the.notch"))]
            : base
    }

    private static func processingLooks() -> [(DictationProcessingLook, String)] {
        [
            (.flow, L10n.tr("dictationPage.flow")),
            (.pulse, L10n.tr("dictationPage.pulse")),
            (.sweep, L10n.tr("dictationPage.sweep"))
        ]
    }

    private static func formatElapsed(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded(.down))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private static func boolArg(_ value: Value?) -> Bool? {
        if case let .bool(flag) = value {
            return flag
        }
        return nil
    }

    private static func intArg(_ value: Value?) -> Int? {
        switch value {
        case let .int(index):
            return index
        case let .double(number):
            return Int(number)
        default:
            return nil
        }
    }

    private static func doubleArg(_ value: Value?) -> Double? {
        switch value {
        case let .double(number):
            return number
        case let .int(number):
            return Double(number)
        default:
            return nil
        }
    }
}
