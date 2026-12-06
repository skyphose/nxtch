import AppKit
import SwiftUI

/// The About window: the icon, the installed version, the way to updates, and who made it.
/// nxtch never checks for updates on its own. The Check for Updates button here asks GitHub
/// once per press and says so (see Updates.swift, the only file that goes online).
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

    /// One line on what the last press found.
    private var statusLine: String {
        switch updates.status {
        case .notAsked: return "nxtch never checks on its own."
        case .checking: return "Asking GitHub…"
        case .upToDate: return "You have the latest version."
        case .available(let v): return "Version \(v) is out."
        case .failed: return "Couldn't reach GitHub. Press again to retry."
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

            // One press, one request. The words under the button say what pressing it does.
            VStack(spacing: 6) {
                Button("Check for Updates") { updates.checkOnce() }
                    .controlSize(.small)
                    .disabled(updates.status == .checking)
                Text(statusLine)
                    .font(.system(size: 11)).foregroundStyle(updates.available != nil ? .primary : .secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(updates.available != nil ? "Get it on GitHub" : "Latest release on GitHub") { NSWorkspace.shared.open(About.releases) }
                    .buttonStyle(.link).font(.system(size: 12))
                Text("Pressing Check for Updates asks api.github.com for the latest version number, once: no cookies, no identifiers. Nothing is downloaded, installed or remembered.")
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
