import AppKit
import Foundation
import HarnessCore
import LoomCore

@MainActor
final class DictationLoomPage: DictatorLoomPage {
    let screenID = "dictation"

    private static let modifierSides: [ModifierSide] = [.left, .either, .right]
    nonisolated static let handyURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.pais.handy/settings_store.json")

    private static let engineChoices: [DictationEngineChoice] = [.automatic, .apple, .whisper, .tinyasr] + (GigaAMRecognizer.isAvailable ? [.gigaam] : [])

    private let controller: HarnessController
    let state: DictationPageState
    private let store: DictationSettingsStore
    private let history: DictationHistory
    private var expandedEntry: String?
    private var showingHistory = false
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
        history: DictationHistory? = nil,
        invalidate: @escaping () -> Void
    ) {
        let state = state ?? DictationPageState()
        let store = store ?? DictationSettingsStore.shared
        let dictation = dictation ?? DictationController.shared
        self.history = history ?? .shared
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
                let result = DictationLoomPage.readImportSource(handy: DictationLoomPage.handyURL)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        done(result.found, result.error)
                    }
                }
            }
        }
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
            state.vocabularySaveFailed = false
            state.vocabularyRejected = []
        }
        let vocabulary = store.vocabulary.current
        let vocabularyText = state.vocabularyDraft ?? DictationVocabulary.render(store.vocabulary.entries)
        let vocabularySubtitle = Self.vocabularySubtitle(draftRejected: state.vocabularyRejected, vocabulary: vocabulary)
        let importRows = makeImportRows()
        let importSubtitle = makeImportSubtitle()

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
        let whisperLanguages = settings.engine == .whisper ? WhisperVMRecognizer.languages(settings: settings, planned: []) : []
        let canAddLanguage = !whisperLanguages.isEmpty && store.status.languages.contains { item in
            guard let code = WhisperVMRecognizer.languageCode(item.id) else { return false }
            return !whisperLanguages.contains(code)
        }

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
            "showWhisperLanguages": .bool(!whisperLanguages.isEmpty),
            "canAddWhisperLanguage": .bool(canAddLanguage),
            "whisperLanguages": .list(whisperLanguages.dropFirst().map { code in
                .record(["id": .string(code), "title": .string(Self.languageName(code))])
            }),
            "languageTitle": .string(languageTitle),
            "whisperModelTitle": .string(whisperSelection.rawValue),
            "whisperModelDetail": .string(whisperModelDetail),
            "whisperModelEnabled": .bool(canChooseWhisperModel),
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
            "vocabularySaveFailed": .bool(state.vocabularySaveFailed),
            "showsImport": .bool(state.importCandidates != nil),
            "importRows": .list(importRows),
            "importSubtitle": .string(importSubtitle),
            "importCanAdd": .bool(state.importCandidates?.contains(where: \.checked) ?? false),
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
            "copyOnly": .bool(settings.copyOnly),
            "historyLimit": .string(Self.limitTitle(settings.historyLimit)),
            "hasHistory": .bool(!history.entries.isEmpty),
            "showingHistory": .bool(showingHistory && !history.entries.isEmpty),
            "historyRows": .list(showingHistory ? history.entries.map { entry in
                .record([
                    "id": .string(entry.id),
                    "time": .string(entry.time),
                    "text": .string(entry.text),
                    "expanded": .bool(expandedEntry == entry.id)
                ])
            } : [])
        ]
    }

    private static func limitTitle(_ limit: DictationHistoryLimit) -> String {
        switch limit {
        case .off: return L10n.tr("dictationPage.off")
        case .last: return L10n.tr("dictationHistory.last")
        case .five, .ten: return L10n.tr("dictationHistory.count", L10n.argument(limit.rawValue))
        }
    }

    func flushVocabulary() {
        if let work = state.vocabularyPending {
            work.perform()
            work.cancel()
            state.vocabularyPending = nil
        } else if state.vocabularySaveFailed {
            Self.saveVocabulary(state: state, store: store)
            invalidate()
        }
    }

    private static func saveVocabulary(state: DictationPageState, store: DictationSettingsStore) {
        let text = state.vocabularyDraft ?? ""
        let parsed = DictationVocabulary.parseDetailed(text, now: Date())
        let result = store.vocabulary.updateResult { DictationVocabulary.merged(parsed.entries, into: $0) }
        state.vocabularySaveFailed = result == .failed
        state.vocabularyRejected = result == .reloaded ? [] : parsed.rejected
        if result == .reloaded {
            state.vocabularyDraft = nil
        }
        state.vocabularyPending = nil
    }

    nonisolated static func readImportSource(handy: URL) -> (found: [DictationImportCandidate], error: String?) {
        guard FileManager.default.fileExists(atPath: handy.path) else {
            return ([], nil)
        }
        guard let data = try? Data(contentsOf: handy), let rows = DictationVocabularyImport.handy(data, now: Date()) else {
            return ([], HarnessMessage.text(DictationVocabularyImport.handyUnreadable()))
        }
        return (rows, nil)
    }

    private func makeImportRows() -> [Value] {
        guard let candidates = state.importCandidates else { return [] }
        return candidates.enumerated().compactMap { index, candidate in
            guard DictationVocabularyImport.visible([candidate]).count == 1 else { return nil }
            let term = candidate.term
            let text = term.heard.isEmpty ? term.written : term.heard.map { "\($0) → \(term.written)" }.joined(separator: ", ")
            return .record([
                "id": .string(String(index)),
                "text": .string(text),
                "origin": .string(candidate.origin),
                "reason": .string(Self.importReason(candidate.reason)),
                "checked": .bool(candidate.checked)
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
        if let error = state.importError {
            lines.insert(error, at: 0)
        }
        return lines.joined(separator: "\n")
    }

    private static func importReason(_ code: String?) -> String {
        switch code {
        case DictationVocabularyImport.conflict: return L10n.tr("dictationPage.vocabulary.import.conflict")
        case DictationVocabularyImport.notTerm: return L10n.tr("dictationPage.vocabulary.import.not.a.term")
        default: return ""
        }
    }

    private func closeImport() {
        state.importCandidates = nil
        state.importError = nil
    }

    private func addImport() {
        flushVocabulary()
        guard !state.vocabularySaveFailed else { return }
        let chosen = state.importCandidates ?? []
        var needsReview = false
        func add(to entries: [DictationTerm]) -> [DictationTerm] {
            guard let updated = DictationVocabularyImport.validatedAddition(chosen, to: entries) else {
                needsReview = true
                return entries
            }
            return updated
        }
        var result = store.vocabulary.updateResult(add)
        if result == .reloaded {
            result = store.vocabulary.updateResult(add)
        }
        if result == .failed {
            state.importError = L10n.tr("dictationPage.vocabulary.save.failed")
        } else if needsReview || result == .reloaded {
            state.importError = nil
            state.importCandidates = DictationVocabularyImport.candidates(chosen, existing: store.vocabulary.entries)
        } else {
            closeImport()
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
        let format = L10n.tr("dictationPage.vocabulary.format")
        let count = draftRejected.count + min(vocabulary.rejected.count, vocabulary.rejectedReasons.count)
        guard count > 0 else { return format }

        let limit = 3
        let draft = draftRejected.prefix(limit)
        let stored = zip(vocabulary.rejected, vocabulary.rejectedReasons).prefix(limit - draft.count)
            .map { (line: $0, reason: $1) }
        let shown = (Array(draft) + stored).map { "\($0.line) – \(rejectionReason($0.reason))" }.joined(separator: "; ")
        let more = count > limit ? " +\(count - limit)" : ""
        return format + "\n" + L10n.tr("dictationPage.vocabulary.rejected", shown + more)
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
                let conflict = shortcutConflict(for: mode)
                let title = conflict.map { "\(mode.title) (\(store.settings.shortcut.display) — \($0))" } ?? mode.title
                return DictatorLoomMenuItem(title, selected: mode == current, enabled: conflict == nil) { [weak self] in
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

        case "pickLanguage", "addWhisperLanguage":
            let adding = event == "addWhisperLanguage"
            var options: [PickerLoomPanel.Option]
            if adding {
                guard store.settings.engine == .whisper, store.settings.locale?.isEmpty == false else { return }
                options = whisperOptions()
                guard !options.isEmpty else { return }
            } else {
                options = [PickerLoomPanel.Option(id: "", title: L10n.tr("dictationOnboardingView.automatic"))]
                    + store.status.languages.map { PickerLoomPanel.Option(id: $0.id, title: $0.title) }
            }
            let selected = adding ? "" : store.settings.locale ?? ""
            if !selected.isEmpty, !options.contains(where: { $0.id == selected }) {
                options.insert(PickerLoomPanel.Option(id: selected, title: Self.selectedLanguageTitle(store)), at: 1)
            }
            let title = adding ? L10n.tr("dictationPage.whisper.languages") : L10n.tr("dictationOnboardingView.language")
            let copy = PickerLoomPanel.Copy(
                searchPlaceholder: L10n.tr("dictationPage.search.languages"),
                emptyTitle: L10n.tr("dictationPage.no.languages.found"),
                emptySubtitle: L10n.tr("dictationPage.try.a.language.name.or.a.code.like")
            )
            presentLanguagePicker(title, options, selected, copy) { [weak self] id in
                if adding {
                    self?.addWhisperLanguage(id)
                } else {
                    self?.selectLanguage(id)
                }
            }

        case "removeWhisperLanguage":
            guard let code = args.first?.asString, store.settings.engine == .whisper else { return }
            store.update { $0.whisperLanguages.removeAll { WhisperVMRecognizer.languageCode($0) == code } }
            invalidate()

        case "selectLanguage":
            guard let id = args.first?.asString else { return }
            selectLanguage(id)

        case "openWhisperModelMenu":
            guard canChooseWhisperModel else { return }
            let available = HarnessResources.limits.memoryMB
            presentMenu(WhisperModel.allCases.map { model in
                let title = "\(model.rawValue) · \(Self.whisperSize(model))"
                let fits = model.fits(memoryMB: available)
                return DictatorLoomMenuItem(title, selected: model == whisperSelection, enabled: fits) { [weak self] in
                    guard let self, fits, canChooseWhisperModel else { return }
                    state.whisperSelection = model
                    invalidate()
                }
            })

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
                guard canChooseWhisperModel else { return }
                store.providers.installWhisper(controller.requestedWhisperModel ?? whisperSelection)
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

        case "retryVocabulary":
            guard state.vocabularySaveFailed else { return }
            flushVocabulary()

        case "startImport":
            guard !state.importReading else { return }
            state.importReading = true
            readImport { [weak self, state] found, error in
                state.importReading = false
                guard let self else { return }
                self.flushVocabulary()
                guard !state.vocabularySaveFailed else { return }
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

        case "openHistoryMenu":
            presentMenu(DictationHistoryLimit.allCases.map { limit in
                DictatorLoomMenuItem(Self.limitTitle(limit), selected: store.settings.historyLimit == limit) { [weak self] in
                    guard let self else { return }
                    store.update { $0.historyLimit = limit }
                    history.limit = limit
                    if limit == .off { showingHistory = false }
                    invalidate()
                }
            })

        case "toggleHistory":
            showingHistory.toggle()
            expandedEntry = nil
            invalidate()

        case "expandEntry":
            guard let id = args.first?.asString else { return }
            expandedEntry = expandedEntry == id ? nil : id
            invalidate()

        case "copyEntry":
            guard let id = args.first?.asString else { return }
            history.copyEntry(id: id)

        case "removeEntry":
            guard let id = args.first?.asString else { return }
            history.remove(id: id)
            if history.entries.isEmpty { showingHistory = false }
            invalidate()

        case "clearHistory":
            history.clear()
            showingHistory = false
            expandedEntry = nil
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
        if focus == "dictation.history" {
            showingHistory = !history.entries.isEmpty
        }
        if focus.hasPrefix("dictation.microphone") {
            state.moreOptions = true
        }
    }

    // MARK: - Selection helpers

    private func shortcutConflict(for mode: DictationShortcutMode) -> String? {
        guard mode.toggle else { return nil }
        return ShortcutValidation.error(for: store.settings.shortcut, role: .dictation, others: [store.settings.cancel])
    }

    private func selectShortcutMode(_ mode: DictationShortcutMode) {
        guard shortcutConflict(for: mode) == nil else { return }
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

    private static func languageName(_ code: String) -> String {
        DictationLanguageCandidates.title([code])
    }

    private func whisperOptions() -> [PickerLoomPanel.Option] {
        let selected = WhisperVMRecognizer.languages(settings: store.settings, planned: [])
        let available = WhisperVMRecognizer.languages(locale: nil, extra: store.status.languages.map(\.id))
        return available.filter { !selected.contains($0) }.map { PickerLoomPanel.Option(id: $0, title: Self.languageName($0)) }
    }

    private func addWhisperLanguage(_ code: String) {
        guard store.settings.engine == .whisper, store.settings.locale?.isEmpty == false,
              whisperOptions().contains(where: { $0.id == code }) else { return }
        store.update { $0.whisperLanguages.append(code) }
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

    private var whisperSelection: WhisperModel {
        state.whisperSelection ?? controller.installedWhisperModel
    }

    private var canChooseWhisperModel: Bool {
        store.status.whisper != .unknown && controller.isProvisioned && !controller.isRemote &&
        !controller.isBusy && !controller.stopping && controller.installingPlugin == nil &&
        controller.waitingToInstall == nil && installProgress(for: "whisper")?.isActive != true &&
        !store.providers.isDictating()
    }

    private static func whisperSize(_ model: WhisperModel) -> String {
        L10n.tr("dictationPage.whisper.size", L10n.argument(model.modelMB), L10n.argument(model.minimumMemoryMB / 1024))
    }

    private var whisperModelDetail: String {
        let size = Self.whisperSize(whisperSelection)
        if store.status.whisper == .notInstalled || controller.installedWhisperModel != whisperSelection {
            return L10n.tr("dictationPage.whisper.change", L10n.argument(size))
        }
        return L10n.tr("dictationPage.whisper.shared", L10n.argument(size))
    }

    private func handleWhisperAction() {
        let installing = installProgress(for: "whisper")?.isActive == true
        let starting = store.status.whisper == .agentStopped && controller.phase == .starting
        guard !installing, !starting else { return }
        if store.status.whisper == .notInstalled || whisperSelection != controller.installedWhisperModel {
            guard canChooseWhisperModel else { return }
            store.providers.installWhisper(whisperSelection)
            invalidate()
        } else if store.status.whisper == .agentStopped {
            store.providers.startAgent()
            invalidate()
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
        if whisperSelection != controller.installedWhisperModel, store.status.whisper != .notInstalled {
            return EngineAddonPresentation(
                subtitle: L10n.tr("dictationPage.whisper.current", L10n.argument(controller.installedWhisperModel.rawValue)),
                mode: "button",
                buttonTitle: L10n.tr("computerPage.install"),
                buttonEnabled: canChooseWhisperModel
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
                buttonEnabled: canChooseWhisperModel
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
        case .gigaam:
            return DictationEngineKind.gigaam.title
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
        return store.status.languages.first { $0.id == selected }?.title
            ?? Locale.current.localizedString(forIdentifier: selected) ?? selected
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
