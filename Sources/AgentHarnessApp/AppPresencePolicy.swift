import AppKit

struct AppPresencePolicy {
    let menuBarOnly: Bool

    var activationPolicy: NSApplication.ActivationPolicy {
        menuBarOnly ? .accessory : .regular
    }

    func opensWindowAtLaunch(launchedAtLogin: Bool, setupDone: Bool) -> Bool {
        // An explicit menu bar preference also applies to standalone dictation.
        // Only the automatic login behavior depends on finishing agent setup.
        !menuBarOnly && !(launchedAtLogin && setupDone)
    }
}
