import Foundation

public enum HarnessError: Error, CustomStringConvertible, LocalizedError {
    case invalidArgument(String)
    case missingSecret(SecretKind)
    case keychain(OSStatus)
    case notProvisioned
    case provisioning(String)
    case virtualMachine(String)
    case download(String)
    case notAvailableRemote(RemoteOperation)

    public var description: String {
        switch self {
        case let .invalidArgument(message): return message
        case let .missingSecret(kind): return "missing secret \(kind.rawValue); run: agent-harness secret set \(kind.rawValue)"
        case let .keychain(status): return "keychain error \(status): \(SecCopyErrorMessageString(status, nil) as String? ?? "")"
        case .notProvisioned: return "the VM is not provisioned yet; run: agent-harness provision"
        case let .provisioning(message): return "provisioning failed: \(message)"
        case let .virtualMachine(message): return "virtual machine: \(message)"
        case let .download(message): return "download failed: \(message)"
        case let .notAvailableRemote(operation): return "\(operation.english) is not available in remote backend mode"
        }
    }

    public var errorDescription: String? {
        switch self {
        case let .invalidArgument(message): return CoreL10n.diagnostic(message)
        case let .missingSecret(kind): return CoreL10n.tr("harnessError.missingSecret", kind.rawValue, kind.rawValue)
        case let .keychain(status): return CoreL10n.tr("harnessError.keychain", CoreL10n.argument(status), SecCopyErrorMessageString(status, nil) as String? ?? "")
        case .notProvisioned: return CoreL10n.tr("harnessError.notProvisioned")
        case let .provisioning(message): return CoreL10n.tr("harnessError.provisioning", CoreL10n.diagnostic(message))
        case let .virtualMachine(message): return CoreL10n.tr("harnessError.vm", CoreL10n.diagnostic(message))
        case let .download(message): return CoreL10n.tr("harnessError.download", CoreL10n.diagnostic(message))
        case let .notAvailableRemote(operation): return CoreL10n.tr(operation.localizationKey)
        }
    }
}

public enum RemoteOperation: Equatable {
    case vmAction(String)
    case vmSetup
    case guardian
    case deepMemory
    case voice
    case tinyAsr
    case noTunnel
    case plugin(String)
    case pluginsDisk(String)
    case integration(String)
    case memoryReview

    var english: String {
        switch self {
        case let .vmAction(action): return action
        case .vmSetup: return "setting up the agent's VM"
        case .guardian: return "the guardian broker"
        case .deepMemory: return "deep memory"
        case .voice: return "voice transcription"
        case .tinyAsr: return "TinyASR"
        case .noTunnel: return "connecting to a remote agent without an SSH tunnel"
        case let .plugin(name): return "installing \(name)"
        case let .pluginsDisk(names): return "installing \(names) into the agent's disk"
        case let .integration(id): return "installing the \(id) integration"
        case .memoryReview: return "the memory review"
        }
    }

    var localizationKey: String {
        switch self {
        case .vmAction: return "backend.notAvailable"
        case .vmSetup: return "backend.notAvailable.vmSetup"
        case .guardian: return "backend.notAvailable.guardian"
        case .deepMemory: return "backend.notAvailable.deepMemory"
        case .voice: return "backend.notAvailable.voice"
        case .tinyAsr: return "backend.notAvailable.tinyAsr"
        case .noTunnel: return "backend.notAvailable.noTunnel"
        case .plugin: return "backend.notAvailable.plugin"
        case .pluginsDisk: return "backend.notAvailable.pluginsDisk"
        case .integration: return "backend.notAvailable.integration"
        case .memoryReview: return "backend.notAvailable.memoryReview"
        }
    }
}

public enum HarnessMessage {
    public static func diagnostic(_ error: Error) -> String {
        if let failure = error as? HarnessFailure { return failure.message }
        if let clipboard = error as? DictationPasteError { return clipboard.englishDescription ?? "\(clipboard)" }
        if let harness = error as? HarnessError { return harness.description }
        if let link = error as? AgentLinkError { return link.description }
        if let recognition = error as? DictationRecognitionError { return recognition.message }
        return (error as NSError).localizedDescription
    }

    public static func text(_ error: Error) -> String {
        if let failure = error as? HarnessFailure {
            return failure.localizedMessage
        }
        if let harnessError = error as? HarnessError {
            return harnessError.localizedDescription
        }
        if let linkError = error as? AgentLinkError {
            return linkError.localizedDescription
        }
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        let bridged = error as NSError
        if [NSURLErrorDomain, NSCocoaErrorDomain, NSPOSIXErrorDomain].contains(bridged.domain) {
            return bridged.localizedDescription
        }
        return CoreL10n.diagnostic("\(error)")
    }
}
