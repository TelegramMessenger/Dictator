import AppKit
import HarnessCore
import LoomCore

@MainActor
final class MacLoomPage: DictatorLoomPage {
    let screenID = "mac"

    private let controller: HarnessController
    private let invalidate: () -> Void

    init(controller: HarnessController, invalidate: @escaping () -> Void) {
        self.controller = controller
        self.invalidate = invalidate
    }

    func makeState() -> [String: Value] {
        let mac = controller.mac
        let trusted = controller.accessibility
        let accessibilitySubtitle = trusted
            ? L10n.tr("permissionPages.accessibility.is.on.so.mac.apps.can.look")
            : L10n.tr("permissionPages.needs.turned.on.in.privacy.security.accessibility", L10n.argument(AppName.listed()))

        let cursorServer = controller.mcpServers.first { MacMCPServers.accessibilityServers.contains($0.id) }
        let hasCursorServer = cursorServer != nil
        let cursorEnabled = cursorServer.map { MacControl.cursorEnabled($0.env) } ?? true

        let scripts: [Value] = MacScripts.all.map { script in
            let rule = mac.scripts[script.name] ?? "deny"
            let selected = TelegramSettingsPage.rules.firstIndex(of: rule) ?? 2
            return .record([
                "id": .string(script.name),
                "title": .string(script.title),
                "subtitle": .string(script.localizedDescription),
                "selected": .int(selected)
            ])
        }

        lazy var alwaysAllowed = L10n.tr("permissionPages.always.allowed")
        lazy var neverAllowed = L10n.tr("permissionPages.never.allowed")
        let remembered: [Value] = controller.rememberedAnswers.prefix(100).map { answer in
            let prefix = answer.allowed ? alwaysAllowed : neverAllowed
            let subtitle = prefix + " · " + answer.at.formatted(.relative(presentation: .named))
            let icon = answer.allowed ? "icon:checkmark.circle.fill:mint" : "icon:xmark.circle.fill:rose"
            return .record([
                "id": .string(answer.key),
                "icon": .string(icon),
                "title": .string(answer.title),
                "subtitle": .string(subtitle)
            ])
        }

        return [
            "macEnabled": .bool(mac.enabled),
            "trusted": .bool(trusted),
            "accessibilitySubtitle": .string(accessibilitySubtitle),
            "turnOnTitle": .string(L10n.tr("permissionPages.turn.on")),
            "hasCursorServer": .bool(hasCursorServer),
            "cursorEnabled": .bool(cursorEnabled),
            "ruleTitles": .list(TelegramSettingsPage.ruleTitles.map(Value.string)),
            "scripts": .list(scripts),
            "remembered": .list(remembered),
            "forgetTitle": .string(L10n.tr("permissionPages.forget"))
        ]
    }

    func handle(event: String, args: [Value]) {
        switch event {
        case "setMacEnabled":
            guard case let .bool(enabled)? = args.first else { return }
            updateMac { $0.enabled = enabled }

        case "openAccessibility":
            MacAccess.prompt()
            NSWorkspace.shared.open(MacAccess.settingsURL)

        case "setCursorEnabled":
            guard case let .bool(enabled)? = args.first,
                  let index = controller.mcpServers.firstIndex(where: { MacMCPServers.accessibilityServers.contains($0.id) }) else {
                return
            }
            let server = controller.mcpServers[index]
            if controller.paths != nil {
                controller.setAgentCursor(enabled, server: server)
            } else {
                controller.mcpServers[index].env[MacControl.cursorEnvironment] = enabled ? "1" : "0"
            }
            invalidate()

        case "setScriptRule":
            guard args.count >= 2,
                  case let .string(name) = args[0],
                  MacScripts.all.contains(where: { $0.name == name }),
                  let choice = Self.intArg(args[1]),
                  TelegramSettingsPage.rules.indices.contains(choice) else {
                return
            }
            let rule = TelegramSettingsPage.rules[choice]
            updateMac { $0.scripts[name] = rule }

        case "forgetRemembered":
            guard case let .string(key)? = args.first else { return }
            if controller.paths != nil {
                controller.forgetRememberedAnswer(key)
            } else {
                controller.rememberedAnswers.removeAll { $0.key == key }
            }
            invalidate()

        default:
            break
        }
    }

    private func updateMac(_ body: (inout MacPermissions) -> Void) {
        if controller.paths != nil {
            controller.changeMac(body)
        } else {
            body(&controller.mac)
        }
        invalidate()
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
}
