import AppKit
import Combine
import ServiceManagement

@MainActor
final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard
    /// Called after any setting below changes (not launch at login, which only the system reads).
    var onChange: (@MainActor () -> Void)?

    /// App icon and level meter beside the notch while audio plays. They can cover menu bar items.
    @Published var showEars: Bool { didSet { d.set(showEars, forKey: "showEars"); onChange?() } }
    /// Level meters everywhere. Off also stops the listen-only audio taps that feed them, the
    /// biggest cost while music plays. Volume control is unaffected.
    @Published var showMeters: Bool { didSet { d.set(showMeters, forKey: "showMeters"); onChange?() } }
    /// Appear on full-screen Spaces. Off by default so it never covers full-screen content.
    @Published var showInFullScreen: Bool { didSet { d.set(showInFullScreen, forKey: "showInFullScreen"); onChange?() } }
    /// With the lid shut, move to the external display as a small pill. Off by default: nxtch
    /// belongs on the MacBook's own display, and sleeps while that one is away.
    @Published var showOnExternal: Bool { didSet { d.set(showOnExternal, forKey: "showOnExternal"); onChange?() } }
    @Published var clipboardKeep: ClipboardKeep {
        didSet { d.set(clipboardKeep.rawValue, forKey: "clipboardKeep"); onChange?() }
    }
    var clipboardEnabled: Bool { clipboardKeep != .off }
    @Published var clipboardShortcut: ClipboardShortcut {
        didSet { d.set(clipboardShortcut.rawValue, forKey: "clipboardShortcut"); onChange?() }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch { Log.notch.error("launch at login: \(String(describing: error), privacy: .public)") }
        }
    }

    init() {
        d.register(defaults: ["showEars": true, "showMeters": true, "showInFullScreen": false, "showOnExternal": false, "clipboardEnabled": true])
        showEars = d.bool(forKey: "showEars")
        showMeters = d.bool(forKey: "showMeters")
        showInFullScreen = d.bool(forKey: "showInFullScreen")
        showOnExternal = d.bool(forKey: "showOnExternal")
        clipboardKeep = .saved
        clipboardShortcut = ClipboardShortcut(rawValue: d.string(forKey: "clipboardShortcut") ?? "") ?? .controlOptionV
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
