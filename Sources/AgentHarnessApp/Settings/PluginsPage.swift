import AppKit
import HarnessCore

final class PluginsPageState {
    enum Tab: Int, CaseIterable {
        case forYou
        case apps
        case services
        case addOns
    }

    var tab: Tab = .apps
    var filter = 0
    var query = ""
    var adding = false
    var address = ""
    var name = ""
    var secrets = ""

    var secretNames: [String] {
        secrets.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
    }

    var showAllApps = false
    var expandedApps: Set<String> = []
    var expandedServices: Set<String> = []
    var gmailAppPassword = false
    var testNumber = ""
    var copiedCode = false
    var showsLog = false
    var ticks = false
}

enum PluginsSettingsPage {
    static let connectedTitle = L10n.tr("homePage.connected")
    static let onlineTitle = L10n.tr("pluginsPage.online.apps")
    static let localTitle = L10n.tr("pluginsPage.on.this.mac")
    static let claudeColor = NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1)

    static func addOnColor(_ id: String) -> NSColor {
        switch id {
        case HarnessPlugins.desktopId: return SettingsColors.accent
        case "whisper": return NSColor(red: 0.93, green: 0.40, blue: 0.62, alpha: 1)
        case HarnessPlugins.speechId: return SettingsColors.rose
        case HarnessPlugins.officeId: return NSColor(red: 0.16, green: 0.45, blue: 0.85, alpha: 1)
        case HarnessPlugins.devkitId: return NSColor(red: 0.35, green: 0.40, blue: 0.50, alpha: 1)
        case HarnessPlugins.browserId: return SettingsColors.amber
        case HarnessPlugins.searchId: return SettingsColors.mint
        default: return SettingsColors.violet
        }
    }

    static func identifier(_ name: String, taken: [String]) -> String {
        let base = String(name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }).trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(24)
        var id = base.isEmpty ? "server" : String(base)
        let stem = id
        var index = 2
        while taken.contains(id) {
            id = "\(stem)-\(index)"
            index += 1
        }
        return id
    }

    static func gmailStatus(account: String?, configured: Bool, signingIn: Bool, summary: String) -> String {
        if let account {
            return L10n.tr("pluginsPage.connected.as.with.google.sending.always.asks.you", L10n.argument(account))
        }
        if signingIn {
            return L10n.tr("pluginsPage.finish.signing.in.with.google.in.your.browser")
        }
        if !configured {
            return L10n.tr("pluginsPage.sign.in.with.google.needs.a.google.oauth")
        }
        return summary
    }

    static func elapsed(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded(.down))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    @MainActor
    static func refresh(_ controller: HarnessController, _ tab: PluginsPageState.Tab) {
        controller.refreshSecrets()
        controller.refreshIntegrations()
        controller.refreshMacCalendar()
        switch tab {
        case .apps:
            controller.refreshGoogle()
            controller.refreshClaudeCode()
        case .services:
            controller.refreshMCP()
            controller.refreshGoogle()
            controller.refreshPhone()
        case .forYou, .addOns:
            controller.refreshMCP()
        }
    }
}

enum PhoneService {
    static let id = "phone"
    static let integration = HarnessIntegration(id: id, name: L10n.tr("plugins.phone.name"), summary: L10n.tr("pluginsPage.calls.a.number.for.you.with.an.ai"), secrets: [], setup: "", guide: "", custom: false)
}

struct ServiceStyle {
    let symbol: String
    let color: NSColor
    let category: Category

    enum Category: String, CaseIterable {
        case everyday = "Everyday"
        case productivity = "Work and productivity"
        case social = "Social networks"
        case developer = "Build and deploy"
        case custom = "Made by the agent"

        var title: String {
            switch self {
            case .everyday: return L10n.tr("pluginsPage.everyday")
            case .productivity: return L10n.tr("pluginsPage.work.and.productivity")
            case .social: return L10n.tr("pluginsPage.social.networks")
            case .developer: return L10n.tr("pluginsPage.build.and.deploy")
            case .custom: return L10n.tr("pluginsPage.made.by.the.agent")
            }
        }
    }

    static func of(_ plugin: HarnessIntegration) -> ServiceStyle {
        if plugin.custom {
            return ServiceStyle(symbol: "wand.and.stars", color: SettingsColors.mint, category: .custom)
        }
        switch plugin.id {
        case "weather": return ServiceStyle(symbol: "cloud.sun.fill", color: NSColor(red: 0.25, green: 0.70, blue: 0.95, alpha: 1), category: .everyday)
        case "phone": return ServiceStyle(symbol: "phone.fill", color: NSColor(red: 0.20, green: 0.78, blue: 0.35, alpha: 1), category: .everyday)
        case "pdf": return ServiceStyle(symbol: "doc.richtext.fill", color: SettingsColors.rose, category: .everyday)
        case "macnotes": return ServiceStyle(symbol: "note.text", color: .systemYellow, category: .productivity)
        case "maccontacts": return ServiceStyle(symbol: "person.crop.rectangle.stack", color: .systemBrown, category: .productivity)
        case "macreminders": return ServiceStyle(symbol: "checklist", color: .systemOrange, category: .productivity)
        case "calendar", "maccalendar", "googlecalendar": return ServiceStyle(symbol: "calendar", color: NSColor(red: 0.26, green: 0.52, blue: 0.96, alpha: 1), category: .productivity)
        case "gmail": return ServiceStyle(symbol: "envelope.fill", color: NSColor(red: 0.92, green: 0.30, blue: 0.24, alpha: 1), category: .productivity)
        case "notion": return ServiceStyle(symbol: "doc.text.fill", color: NSColor(white: 0.45, alpha: 1), category: .productivity)
        case "todoist": return ServiceStyle(symbol: "checklist", color: NSColor(red: 0.89, green: 0.27, blue: 0.20, alpha: 1), category: .productivity)
        case "linear": return ServiceStyle(symbol: "circle.lefthalf.filled", color: NSColor(red: 0.37, green: 0.42, blue: 0.82, alpha: 1), category: .productivity)
        case "slack": return ServiceStyle(symbol: "number", color: NSColor(red: 0.29, green: 0.08, blue: 0.29, alpha: 1), category: .productivity)
        case "github": return ServiceStyle(symbol: "chevron.left.forwardslash.chevron.right", color: NSColor(white: 0.25, alpha: 1), category: .developer)
        case "vercel": return ServiceStyle(symbol: "triangle.fill", color: NSColor(white: 0.1, alpha: 1), category: .developer)
        case "render": return ServiceStyle(symbol: "server.rack", color: NSColor(red: 0.27, green: 0.35, blue: 0.95, alpha: 1), category: .developer)
        case "railway": return ServiceStyle(symbol: "tram.fill", color: NSColor(red: 0.52, green: 0.30, blue: 0.85, alpha: 1), category: .developer)
        case "fly": return ServiceStyle(symbol: "paperplane.fill", color: NSColor(red: 0.49, green: 0.36, blue: 0.98, alpha: 1), category: .developer)
        case "supabase": return ServiceStyle(symbol: "cylinder.split.1x2.fill", color: NSColor(red: 0.24, green: 0.73, blue: 0.48, alpha: 1), category: .developer)
        case "tunnel": return ServiceStyle(symbol: "network", color: NSColor(red: 0.96, green: 0.51, blue: 0.13, alpha: 1), category: .developer)
        case "x": return ServiceStyle(symbol: "xmark", color: NSColor(white: 0.08, alpha: 1), category: .social)
        case "bluesky": return ServiceStyle(symbol: "bird.fill", color: NSColor(red: 0.07, green: 0.52, blue: 1.0, alpha: 1), category: .social)
        case "mastodon": return ServiceStyle(symbol: "bubble.left.and.text.bubble.right.fill", color: NSColor(red: 0.39, green: 0.39, blue: 1.0, alpha: 1), category: .social)
        case "reddit": return ServiceStyle(symbol: "text.bubble.fill", color: NSColor(red: 1.0, green: 0.27, blue: 0.0, alpha: 1), category: .social)
        case "youtube": return ServiceStyle(symbol: "play.rectangle.fill", color: NSColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1), category: .social)
        case "discord": return ServiceStyle(symbol: "gamecontroller.fill", color: NSColor(red: 0.35, green: 0.40, blue: 0.95, alpha: 1), category: .social)
        case "hackernews": return ServiceStyle(symbol: "y.square.fill", color: NSColor(red: 1.0, green: 0.40, blue: 0.0, alpha: 1), category: .social)
        default: return ServiceStyle(symbol: "puzzlepiece.extension.fill", color: SettingsColors.accent, category: .everyday)
        }
    }
}

struct AppStyle {
    let symbol: String
    let color: NSColor

    static func of(_ id: String) -> AppStyle {
        switch id {
        case "notion": return AppStyle(symbol: "doc.text.fill", color: NSColor(white: 0.35, alpha: 1))
        case "linear": return AppStyle(symbol: "circle.lefthalf.filled", color: NSColor(red: 0.37, green: 0.42, blue: 0.82, alpha: 1))
        case "todoist": return AppStyle(symbol: "checklist", color: NSColor(red: 0.89, green: 0.27, blue: 0.20, alpha: 1))
        case "airtable": return AppStyle(symbol: "tablecells.fill", color: NSColor(red: 0.99, green: 0.70, blue: 0.0, alpha: 1))
        case "monday": return AppStyle(symbol: "square.grid.3x1.below.line.grid.1x2.fill", color: NSColor(red: 1.0, green: 0.24, blue: 0.40, alpha: 1))
        case "atlassian": return AppStyle(symbol: "ticket.fill", color: NSColor(red: 0.0, green: 0.32, blue: 0.80, alpha: 1))
        case "granola": return AppStyle(symbol: "waveform.and.mic", color: NSColor(red: 0.42, green: 0.62, blue: 0.25, alpha: 1))
        case "canva": return AppStyle(symbol: "paintpalette.fill", color: NSColor(red: 0.0, green: 0.77, blue: 0.80, alpha: 1))
        case "figma": return AppStyle(symbol: "pencil.and.outline", color: NSColor(red: 0.95, green: 0.31, blue: 0.11, alpha: 1))
        case "intercom": return AppStyle(symbol: "bubble.left.and.bubble.right.fill", color: NSColor(red: 0.12, green: 0.45, blue: 0.95, alpha: 1))
        case "stripe": return AppStyle(symbol: "creditcard.fill", color: NSColor(red: 0.39, green: 0.36, blue: 1.0, alpha: 1))
        case "paypal": return AppStyle(symbol: "dollarsign.circle.fill", color: NSColor(red: 0.0, green: 0.19, blue: 0.53, alpha: 1))
        case "vercel": return AppStyle(symbol: "triangle.fill", color: NSColor(white: 0.12, alpha: 1))
        case "supabase": return AppStyle(symbol: "cylinder.split.1x2.fill", color: NSColor(red: 0.24, green: 0.73, blue: 0.48, alpha: 1))
        case "sentry": return AppStyle(symbol: "ant.fill", color: NSColor(red: 0.21, green: 0.16, blue: 0.33, alpha: 1))
        case "cloudflare": return AppStyle(symbol: "cloud.fill", color: NSColor(red: 0.96, green: 0.51, blue: 0.13, alpha: 1))
        case "webflow": return AppStyle(symbol: "globe", color: NSColor(red: 0.26, green: 0.33, blue: 0.98, alpha: 1))
        case "huggingface": return AppStyle(symbol: "face.smiling.inverse", color: NSColor(red: 1.0, green: 0.76, blue: 0.0, alpha: 1))
        case "speko": return AppStyle(symbol: "phone.and.waveform.fill", color: NSColor(white: 0.12, alpha: 1))
        case "blender": return AppStyle(symbol: "cube.transparent.fill", color: NSColor(red: 0.92, green: 0.46, blue: 0.0, alpha: 1))
        case "files": return AppStyle(symbol: "folder.fill", color: NSColor(red: 0.25, green: 0.60, blue: 0.98, alpha: 1))
        case "playwright": return AppStyle(symbol: "safari.fill", color: NSColor(red: 0.18, green: 0.68, blue: 0.40, alpha: 1))
        default: return AppStyle(symbol: "app.connected.to.app.below.fill", color: SettingsColors.violet)
        }
    }
}

enum AddonItem: Swift.Identifiable {
    case vm(HarnessPlugin)
    case service(HarnessIntegration)
    case app(MacMCPServer)

    var id: String {
        switch self {
        case let .vm(plugin): return plugin.id
        case let .service(plugin): return plugin.id
        case let .app(server): return server.id
        }
    }

    var name: String {
        switch self {
        case let .vm(plugin): return plugin.localizedName
        case let .service(plugin): return plugin.localizedName
        case let .app(server): return server.localizedName
        }
    }

    var summary: String {
        switch self {
        case let .vm(plugin): return plugin.localizedSummary
        case let .service(plugin): return plugin.localizedSummary
        case let .app(server):
            let hint = server.localizedSetupHint
            var first = ""
            hint.enumerateSubstrings(in: hint.startIndex..<hint.endIndex, options: .bySentences) { sentence, _, _, stop in
                first = sentence?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                stop = true
            }
            return first.isEmpty ? server.commandLine : first
        }
    }

    var place: (title: String, symbol: String) {
        switch self {
        case let .service(plugin) where MacAppPlugin(rawValue: plugin.id) != nil || plugin.id == "maccalendar": return (L10n.tr("pluginsPage.on.this.mac"), "laptopcomputer")
        case let .service(plugin) where plugin.id == "googlecalendar": return (L10n.tr("pluginsPage.online"), "globe")
        case .vm, .service: return (L10n.tr("pluginsPage.in.the.vm"), "shippingbox.fill")
        case let .app(server): return server.isRemote && !server.isInLocalApp ? (L10n.tr("pluginsPage.online"), "globe") : (L10n.tr("pluginsPage.on.this.mac"), "laptopcomputer")
        }
    }

    var style: (symbol: String, color: NSColor) {
        switch self {
        case let .vm(plugin): return (plugin.symbol, SettingsColors.violet)
        case let .service(plugin):
            let style = ServiceStyle.of(plugin)
            return (style.symbol, style.color)
        case let .app(server):
            if server.id == "xcode" {
                return ("hammer.fill", NSColor(red: 0.13, green: 0.47, blue: 0.95, alpha: 1))
            }
            let style = AppStyle.of(server.id)
            return (style.symbol, style.color)
        }
    }
}

enum AddonPreferences {
    static let profilesKey = "addonProfiles"
    static let hiddenKey = "addonRecommendationsHidden"

    static func decode(_ value: String) -> [String] {
        return value.split(separator: ",").map(String.init).filter { AddonProfiles.profile($0) != nil }
    }
}

@MainActor
extension HarnessController {
    func addonItem(_ id: String) -> AddonItem? {
        if let server = mcpPresets.first(where: { $0.id == id }) {
            return .app(server)
        }
        if let plugin = HarnessPlugins.plugin(id: id) {
            return .vm(plugin)
        }
        if let plugin = integrations.first(where: { $0.id == id }) {
            return .service(plugin)
        }
        return nil
    }

    func isAddonInstalled(_ item: AddonItem) -> Bool {
        switch item {
        case let .vm(plugin): return installedPlugins.contains(plugin.id)
        case let .service(plugin):
            if let app = MacAppPlugin(rawValue: plugin.id) { return macAppStatuses[app] == .connected }
            switch plugin.id {
            case "maccalendar": return macCalendarStatus.connected
            case "googlecalendar": return calendarAccount != nil
            default: return installedIntegrations[plugin.id] != nil
            }
        case let .app(server): return mcpServers.contains { $0.id == server.id && $0.enabled && mcpErrors[$0.id] == nil }
        }
    }

    func isAddonBusy(_ item: AddonItem) -> Bool {
        switch item {
        case let .vm(plugin): return installingPlugin == plugin.id || waitingToInstall == plugin.id || queuedAddons.contains(plugin.id)
        case let .service(plugin): return installingIntegrations.contains(plugin.id)
        case let .app(server): return mcpLoading.contains(server.id) || mcpSigningIn.contains(server.id)
        }
    }

    func addonNeedsSetup(_ item: AddonItem) -> Bool {
        guard case let .service(plugin) = item else { return false }
        return plugin.secrets.contains { !secretNames.contains($0.name) }
    }

    func addonBlocked(_ item: AddonItem) -> String? {
        switch item {
        case .vm:
            return isProvisioned ? nil : L10n.tr("pluginsPage.set.up.the.vm.first")
        case let .service(plugin) where MacAppPlugin(rawValue: plugin.id) != nil || ["maccalendar", "googlecalendar"].contains(plugin.id):
            return nil
        case .service:
            return isRunning ? nil : L10n.tr("pluginsPage.start.the.agent.first")
        case .app:
            return nil
        }
    }

    func installAddon(_ item: AddonItem) {
        switch item {
        case let .vm(plugin):
            guard !installedPlugins.contains(plugin.id), !queuedAddons.contains(plugin.id) else { return }
            if installingPlugin == nil && waitingToInstall == nil {
                install(plugin)
                return
            }
            queuedAddons.append(plugin.id)
            Task { @MainActor in
                while self.installingPlugin != nil || self.waitingToInstall != nil {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
                self.queuedAddons.removeAll { $0 == plugin.id }
                guard !self.installedPlugins.contains(plugin.id) else { return }
                self.install(plugin)
            }
        case let .service(plugin):
            if let app = MacAppPlugin(rawValue: plugin.id) { connectMacApp(app); return }
            switch plugin.id {
            case "maccalendar": connectMacCalendar()
            case "googlecalendar": connectCalendar()
            default: installIntegration(plugin)
            }
        case let .app(server):
            connectApp(server)
        }
    }
}

extension HarnessController {
    func installProgress(for id: String) -> PluginInstallProgress? {
        guard let progress = pluginProgress, progress.plugin == id, progress.stage != .done else {
            return nil
        }
        return progress
    }
}
