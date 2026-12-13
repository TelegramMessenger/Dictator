import Foundation
import HarnessCore
import LoomCore
import LoomUI

@MainActor
final class SecretsLoomPage: DictatorLoomPage {
    let screenID = "secrets"

    private let controller: HarnessController
    private let invalidate: () -> Void
    private let confirmRemove: @MainActor (String, HarnessController) -> Void

    private weak var view: LoomView?
    private var restoredNewName: String?
    private var restoredNewValue: String?

    init(
        controller: HarnessController,
        invalidate: @escaping () -> Void,
        confirmRemove: @MainActor @escaping (String, HarnessController) -> Void = SecretsSettingsPage.confirmRemove
    ) {
        self.controller = controller
        self.invalidate = invalidate
        self.confirmRemove = confirmRemove
    }

    func bind(to view: LoomView) {
        self.view = view
    }

    func makeState() -> [String: Value] {
        let requests: [Value] = controller.secretRequests.map { request in
            .record([
                "name": .string(request.name),
                "detail": .string(Self.requestDetail(for: request))
            ])
        }

        let stored: [Value] = controller.secretNames.map { name in
            .record([
                "name": .string(name)
            ])
        }

        var state: [String: Value] = [
            "requests": .list(requests),
            "stored": .list(stored)
        ]

        if let restoredNewName {
            state["newName"] = .string(restoredNewName)
            self.restoredNewName = nil
        }
        if let restoredNewValue {
            state["newValue"] = .string(restoredNewValue)
            self.restoredNewValue = nil
        }

        return state
    }

    func handle(event: String, args: [Value]) {
        switch event {
        case "saveRequest":
            guard let name = args.first?.asString, let field = requestField(name) else { return }
            let value = field.text
            guard !value.isEmpty else { return }
            if controller.saveSecret(name: name, value: value) {
                field.clear()
            }
            invalidate()

        case "declineRequest":
            guard let name = args.first?.asString, !name.isEmpty else { return }
            requestField(name)?.clear()
            controller.dismissSecretRequest(name)
            invalidate()

        case "removeSecret":
            guard let name = args.first?.asString, !name.isEmpty else { return }
            confirmRemove(name, controller)

        case "addSecret":
            guard let rawName = args.first?.asString,
                  let value = args.dropFirst().first?.asString else { return }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !value.isEmpty else { return }
            if !controller.saveSecret(name: name, value: value) {
                restoredNewName = name
                restoredNewValue = value
            }
            invalidate()

        default:
            break
        }
    }

    private func requestField(_ name: String) -> LoomSecretField? {
        guard controller.secretRequests.contains(where: { $0.name == name }) else { return nil }
        return view?.secretField("req-input-\(name)")
    }

    private static func requestDetail(for request: SecretRequest) -> String {
        [request.reason, request.requestedAt.formatted(.relative(presentation: .named))]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}
