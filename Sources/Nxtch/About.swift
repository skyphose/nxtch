import AppKit
import SwiftUI

/// The About window: the icon, the installed version, the way to updates, and who made it.
/// Update checks are opt-in and off until turned on here or in the gear menu (see Updates.swift,
/// the only file that goes online). Off, this window is a reminder and a link that opens the
/// releases page in your browser.
@MainActor
enum About {
    static let repo = URL(string: "https://github.com/skyphose/nxtch")!
    static let releases = URL(string: "https://github.com/skyphose/nxtch/releases/latest")!
    static let author = URL(string: "https://skyphose.com")!

    /// "0.6.2 (10)" from the app's Info.plist.
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "About nxtch"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.isMovableByWindowBackground = true
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentView = NSHostingView(rootView: AboutView())
            w.setContentSize(w.contentView?.fittingSize ?? NSSize(width: 300, height: 360))
            window = w
        }
        window?.center()
        // nxtch has no Dock icon and is never the active app, so bring the window forward by hand.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct AboutView: View {
    @ObservedObject var updates = UpdateChecker.shared

    /// One line on where the check stands.
    private var statusLine: String {
        func at(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .shortened) }
        switch updates.status {
        case .off: return "nxtch doesn't go online unless you turn this on."
        case .notYet: return "On. Not checked yet."
        case .checking: return "Checking…"
        case .upToDate(let d): return "You have the latest version. Checked \(at(d))."
        case .available(let v, let d): return "Version \(v) is out. Checked \(at(d))."
        case .failed(let d): return "Couldn't reach GitHub at \(at(d)). It tries again within the hour."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: 96, height: 96)
                .padding(.top, 34)
            Text("nxtch").font(.system(size: 22, weight: .semibold)).padding(.top, 10)
            Text("Version \(About.version)")
                .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.top, 2)
            Text("Per-app volume, now playing, a file shelf and clipboard history, in the notch.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)

            // Opt-in: off until this switch is turned on. The small print says exactly what on does.
            VStack(spacing: 6) {
                Toggle("Check for updates", isOn: $updates.enabled)
                    .toggleStyle(.switch).controlSize(.small)
                    .font(.system(size: 12))
                Text(statusLine)
                    .font(.system(size: 11)).foregroundStyle(updates.available != nil ? .primary : .secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    if updates.enabled {
                        Button("Check Now") { updates.check() }
                            .buttonStyle(.link).disabled(updates.status == .checking)
                    }
                    Button(updates.available != nil ? "Get it on GitHub" : "Latest release on GitHub") { NSWorkspace.shared.open(About.releases) }
                        .buttonStyle(.link)
                }
                .font(.system(size: 12))
                Text("Off by default. On, nxtch asks api.github.com for the latest version number once a day: no cookies, no identifiers. It never downloads or installs anything.")
                    .font(.system(size: 10)).foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            .frame(minHeight: 124, alignment: .top)
            .padding(.top, 18)

            Divider().padding(.vertical, 16)

            HStack(spacing: 4) {
                Text("Made by")
                Button("skyphose") { NSWorkspace.shared.open(About.author) }
                    .buttonStyle(.link)
                Text("·")
                Button("Source") { NSWorkspace.shared.open(About.repo) }
                    .buttonStyle(.link)
                Text("·  MIT license")
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.bottom, 20)
        }
        .padding(.horizontal, 28)
        .frame(width: 300)
    }
}
