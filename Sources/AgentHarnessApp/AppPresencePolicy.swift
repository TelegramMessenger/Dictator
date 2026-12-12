import AppKit

struct AppPresencePolicy {
    let menuBarOnly: Bool

    var activationPolicy: NSApplication.ActivationPolicy {
        menuBarOnly ? .accessory : .regular
    }

    func opensWindowAtLaunch(launchedAtLogin: Bool, setupDone: Bool) -> Bool {
        !menuBarOnly && !(launchedAtLogin && setupDone)
    }
}
