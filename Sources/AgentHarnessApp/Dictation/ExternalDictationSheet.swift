import AppKit
import HarnessCore
import SwiftUI

extension ExternalTranscriptionProvider {
    var title: String {
        switch self {
        case .openAI: return "OpenAI"
        case .groq: return "Groq"
        case .elevenLabs: return "ElevenLabs"
        case .custom: return L10n.tr("external.custom")
        }
    }
}

@MainActor
struct ExternalDictationSheet: View {
    let store: DictationSettingsStore
    let controller: HarnessController
    let saved: ExternalDictationProfile?
    let dismiss: () -> Void
    @State private var configuration: ExternalTranscription
    @State private var fallback: DictationEngineChoice?
    @State private var key = ""
    @State private var status = ""
    @State private var test: Task<Void, Never>?

    static func present(store: DictationSettingsStore, controller: HarnessController, finished: @escaping () -> Void) {
        let parent = SettingsWindow.present()
        guard parent.attachedSheet == nil else { return }
        let sheet = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        let view = ExternalDictationSheet(store: store, controller: controller, saved: ExternalDictationProfile.load()) { [weak sheet] in
            if let sheet { sheet.sheetParent?.endSheet(sheet) }
        }
        sheet.contentViewController = NSHostingController(rootView: view)
        parent.beginSheet(sheet) { _ in finished() }
    }

    init(store: DictationSettingsStore, controller: HarnessController, saved: ExternalDictationProfile?, dismiss: @escaping () -> Void) {
        self.store = store
        self.controller = controller
        self.saved = saved
        self.dismiss = dismiss
        _configuration = State(initialValue: saved?.configuration ?? ExternalTranscription())
        _fallback = State(initialValue: saved?.fallback)
    }

    private var savedKey: String? { saved?.key(for: configuration) }

    private var profile: ExternalDictationProfile {
        let input = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return ExternalDictationProfile(configuration: configuration, key: input.isEmpty ? savedKey : input, fallback: fallback)
    }

    private var valid: Bool {
        configuration.isValid && configuration.accepts(apiKey: profile.key)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.tr("external.title")).font(.title2.bold())
            Text(L10n.tr("external.notice")).fixedSize(horizontal: false, vertical: true)
            Form {
                Picker(L10n.tr("external.provider"), selection: $configuration.provider) {
                    ForEach(ExternalTranscriptionProvider.allCases, id: \.self) { provider in
                        Text(provider.title).tag(provider)
                    }
                }.onChange(of: configuration.provider) { _, provider in
                    configuration = ExternalTranscription(provider: provider)
                    key = ""
                }
                if configuration.provider == .custom {
                    TextField(L10n.tr("external.base"), text: $configuration.baseURL)
                        .onChange(of: configuration.baseURL) { _, _ in key = "" }
                }
                TextField(L10n.tr("homePage.model"), text: $configuration.model)
                SecureField(savedKey == nil ? L10n.tr("external.key") : L10n.tr("modelPage.api.key.empty.keeps.the.saved.one"), text: $key)
                Picker(L10n.tr("external.backup"), selection: $fallback) {
                    Text(L10n.tr("dictationPage.off")).tag(DictationEngineChoice?.none)
                    Text("Whisper").tag(DictationEngineChoice?.some(.whisper))
                    Text("tinyasr").tag(DictationEngineChoice?.some(.tinyasr))
                }
            }
            .disabled(test != nil)
            .onChange(of: configuration) { _, _ in status = "" }
            .onChange(of: key) { _, _ in status = "" }
            Text(configuration.endpoint?.absoluteString ?? ExternalTranscriptionError.configuration.localizedMessage)
                .font(.caption.monospaced()).lineLimit(3).truncationMode(.tail)
            Text(L10n.tr("external.testNote")).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !status.isEmpty { Text(status).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if saved != nil {
                    Button(L10n.tr("modelPage.remove"), role: .destructive) { save(nil) }
                        .disabled(test != nil)
                }
                Spacer()
                if test != nil { ProgressView().controlSize(.small) }
                Button(L10n.tr("external.test"), action: check).disabled(!valid || test != nil || controller.lockdown)
                Button(L10n.tr("hUDLabView.cancel")) { test?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.tr("external.enable")) { save(profile) }
                    .buttonStyle(.borderedProminent).disabled(!valid || test != nil || controller.lockdown)
            }
            if controller.lockdown { Text(ExternalTranscriptionError.blocked.localizedMessage) }
        }
        .padding(24)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear { test?.cancel() }
    }

    private func save(_ value: ExternalDictationProfile?) {
        guard value == nil || controller.harness?.isLockdown == false else { return }
        do {
            try store.configureExternal(value)
            dismiss()
        } catch let error as ExternalTranscriptionError {
            status = error.localizedMessage
        } catch {
            status = L10n.tr("external.saveError")
        }
    }

    private func check() {
        guard controller.harness?.isLockdown == false, test == nil else { return }
        let candidate = profile
        status = ""
        test = Task {
            defer { test = nil }
            do {
                try await candidate.configuration.testConnection(apiKey: candidate.key)
                status = L10n.tr("external.success")
            } catch let error as ExternalTranscriptionError {
                status = error.localizedMessage
            } catch {
                if !Task.isCancelled { status = ExternalTranscriptionError.connection.localizedMessage }
            }
        }
    }
}
