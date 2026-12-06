import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var nowPlaying: NowPlayingMonitor?
    private var notch: NotchController?
    private var watchdog: MemoryWatchdog?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = MixerModel(), nowPlaying = NowPlayingMonitor(), settings = AppSettings()
        let shelf = ShelfStore(), clipboard = ClipboardStore()
        model.isNowPlayingOwner = { [weak nowPlaying] app in
            MainActor.assumeIsolated { nowPlaying?.info?.belongs(to: app.id) ?? false }
        }
        nowPlaying.ownerChanged = { [weak model] in model?.nowPlayingOwnerChanged() }
        self.nowPlaying = nowPlaying
        // Update checks are opt-in. This only reads the switch: with it off (the default) nothing
        // goes online, and with it on the daily check picks up where it left off.
        _ = UpdateChecker.shared
        let notch = NotchController(model: model, nowPlaying: nowPlaying, settings: settings, shelf: shelf, clipboard: clipboard)
        self.notch = notch
        // The now-playing helper runs only while an app plays or the notch is open.
        let helper = { [weak model, weak nowPlaying, weak notch] in
            guard let model, let nowPlaying, let notch else { return }
            nowPlaying.setNeeded(model.anyPlaying || notch.isOpen)
        }
        model.appsChanged = helper
        notch.openChanged = helper
        helper()
        watchdog = MemoryWatchdog()
        AudioPermission.ask { [weak model] in model?.audioPermissionAnswered() }
    }

    func applicationWillTerminate(_ notification: Notification) { nowPlaying?.stop() }
}

// `build.sh --uninstall` runs this before it removes the app.
if CommandLine.arguments.contains("--unregister-login-item") {
    try? SMAppService.mainApp.unregister()
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

// MARK: Settings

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
            } catch { NSLog("nxtch: launch at login: \(error)") }
        }
    }

    init() {
        d.register(defaults: ["showEars": true, "showMeters": true, "showInFullScreen": false, "clipboardEnabled": true])
        showEars = d.bool(forKey: "showEars")
        showMeters = d.bool(forKey: "showMeters")
        showInFullScreen = d.bool(forKey: "showInFullScreen")
        clipboardKeep = .saved
        clipboardShortcut = ClipboardShortcut(rawValue: d.string(forKey: "clipboardShortcut") ?? "") ?? .controlOptionV
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
