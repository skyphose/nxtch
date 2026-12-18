import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var nowPlaying: NowPlayingMonitor?
    private var notch: NotchController?
    private var watchdog: MemoryWatchdog?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.notch.notice("nxtch \(About.version, privacy: .public) started")
        let model = MixerModel(), nowPlaying = NowPlayingMonitor(), settings = AppSettings()
        let shelf = ShelfStore(), clipboard = ClipboardStore()
        model.isNowPlayingOwner = { [weak nowPlaying] app in
            MainActor.assumeIsolated { nowPlaying?.info?.belongs(to: app.id) ?? false }
        }
        self.nowPlaying = nowPlaying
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
