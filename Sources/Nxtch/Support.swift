import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI
import os

// Small shared pieces with no state of their own: timing, animation curves, logging, the global
// shortcut, the synthesized paste, and nxtch's folders on disk.

// MARK: Main-thread timing

/// Runs `body` on the main actor after `delay` seconds. Cancel the returned item to call it off.
@MainActor @discardableResult
func after(_ delay: TimeInterval, _ body: @escaping @MainActor () -> Void) -> DispatchWorkItem {
    let work = DispatchWorkItem { MainActor.assumeIsolated(body) }
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    return work
}

/// Runs `body` on the main thread on its next pass, from whatever thread this is called on.
func onMain(_ body: @escaping @MainActor () -> Void) {
    DispatchQueue.main.async { MainActor.assumeIsolated(body) }
}

extension Timer {
    /// A repeating main-thread timer. The tolerance lets macOS batch wakeups.
    @MainActor
    static func repeating(_ interval: TimeInterval, tolerance: TimeInterval, _ body: @escaping @MainActor () -> Void) -> Timer {
        let t = scheduledTimer(withTimeInterval: interval, repeats: true) { _ in MainActor.assumeIsolated(body) }
        t.tolerance = tolerance
        return t
    }
}

// MARK: Screen

enum Screen {
    /// The main display is asleep, or the Mac is locked.
    static var offOrLocked: Bool {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return true }
        return (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    static func isExternal(_ screen: NSScreen) -> Bool {
        id(screen).map { CGDisplayIsBuiltin($0) == 0 } ?? false
    }

    private static func id(_ screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    /// `screen` is showing a full-screen app's Space. There is no public way to ask: a window's
    /// occlusion state says "visible" there (seen on macOS 27.2). So this asks the window server,
    /// about 0.05 ms a call. If a macOS update drops these calls the answer is just false.
    static func inFullScreen(_ screen: NSScreen) -> Bool {
        guard let connection, let copySpaces, let number = id(screen),
              let displays = copySpaces(connection())?.takeRetainedValue() as? [[String: Any]] else { return false }
        let uuid = CGDisplayCreateUUIDFromDisplayID(number).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        return showsFullScreen(displays, display: uuid)
    }

    /// A display is listed by its id, or as "Main" when all displays share one Space. Type 4 is
    /// a full-screen Space, split view included.
    static func showsFullScreen(_ displays: [[String: Any]], display: String?) -> Bool {
        let mine = displays.first { $0["Display Identifier"] as? String == display }
            ?? displays.first { $0["Display Identifier"] as? String == "Main" }
        return (mine?["Current Space"] as? [String: Any])?["type"] as? Int == 4
    }

    private typealias Connection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let connection = symbol("CGSMainConnectionID").map { unsafeBitCast($0, to: Connection.self) }
    private static let copySpaces = symbol("CGSCopyManagedDisplaySpaces").map { unsafeBitCast($0, to: CopySpaces.self) }
    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
    }
}

// MARK: Animation

extension Animation {
    /// The panel opening, and anything inside it changing size.
    static let notch = Animation.spring(response: 0.3, dampingFraction: 0.86)
    /// The panel closing: quicker, and no bounce on the way out.
    static let notchClose = Animation.spring(response: 0.24, dampingFraction: 1)
    /// Small controls reacting to the pointer, and pressing anything.
    static let control = Animation.spring(response: 0.2, dampingFraction: 0.7)
    /// A clipboard row floating up under the cursor: a little bounce.
    static let lift = Animation.spring(response: 0.22, dampingFraction: 0.6)
    /// A row popping when it's copied: more bounce, so it reads as done.
    static let pop = Animation.spring(response: 0.25, dampingFraction: 0.5)
    /// Shade and image changes: nothing moves, so no spring.
    static let fade = Animation.easeOut(duration: 0.15)

    /// With Reduce Motion on, a short fade replaces the springs.
    static func notch(opening: Bool) -> Animation {
        Motion.reduced ? .fade : (opening ? .notch : .notchClose)
    }
}

enum Motion {
    /// Reduce Motion is on: things fade or change shade, nothing grows, shrinks or bounces.
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// `s`, or 1 with Reduce Motion on.
    static func scale(_ s: CGFloat) -> CGFloat { reduced ? 1 : s }
}

// MARK: Logging

/// State changes only, never per frame, at two levels:
/// - `notice`, `error` and `fault` are saved to disk by macOS for days. These are the events that
///   make a history: launch, the helper starting and stopping, taps moving and how long that
///   took, a cover arriving, an update check, a paste or drop that was refused. Read them with
///     /usr/bin/log show --last 3d --predicate 'subsystem == "dev.nxtch.app"'
/// - `info` is kept in memory for a few minutes only: the chatty ones, like every open and close
///   or each clipboard capture. Watch them live with
///     /usr/bin/log stream --info --predicate 'subsystem == "dev.nxtch.app"'
/// Lines carry app names, bundle ids, counts and timings. Never a song title, a file name or
/// anything from the clipboard.
enum Log {
    static let subsystem = "dev.nxtch.app"
    static let notch = Logger(subsystem: subsystem, category: "notch")
    static let audio = Logger(subsystem: subsystem, category: "audio")
    static let shelf = Logger(subsystem: subsystem, category: "shelf")
    static let clipboard = Logger(subsystem: subsystem, category: "clipboard")
    static let memory = Logger(subsystem: subsystem, category: "memory")
}

// MARK: Files on disk

/// ~/Library/Application Support/nxtch/<name>: readable by this user only, kept out of Time Machine.
enum AppFiles {
    static func dir(_ name: String) -> URL {
        var url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("nxtch/\(name)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Never through a symlink: that would change wherever the link points instead.
        guard isOwnFolder(url) else { return url }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)   // also fixes existing folders
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }

    /// `dir` and the nxtch folder above it are real folders, not symlinks to somewhere else.
    /// Everything nxtch writes or deletes goes through this, so a swapped-in link can't send a
    /// delete into your Documents.
    static func isOwnFolder(_ dir: URL) -> Bool {
        [dir, dir.deletingLastPathComponent()].allSatisfy {
            (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.type] as? FileAttributeType == .typeDirectory
        }
    }

    /// A file name that can't leave its folder or disguise itself: no path separators or "..",
    /// no control or bidi-override characters, not hidden, not absurdly long.
    static func safeName(_ raw: String, fallback: String = "item") -> String {
        let cleaned = raw.withoutInvisibles
        .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        let ext = (cleaned as NSString).pathExtension
        let name = cleaned.count <= 120 || ext.isEmpty || ext.count > 10
            ? String(cleaned.prefix(120))
            : String((cleaned as NSString).deletingPathExtension.prefix(110)) + "." + ext
        return name.isEmpty ? fallback : name
    }

    /// A URL in `dir` for `name` (sanitized) that doesn't exist yet.
    static func unique(_ name: String, in dir: URL) -> URL? {
        let safe = safeName(name)
        let base = (safe as NSString).deletingPathExtension, ext = (safe as NSString).pathExtension
        var url = dir.appendingPathComponent(safe)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return contains(dir, url) ? url : nil
    }

    static func contains(_ dir: URL, _ url: URL) -> Bool {
        url.standardizedFileURL.deletingLastPathComponent().path == dir.standardizedFileURL.path && isOwnFolder(dir)
    }
}

extension String {
    /// Without control and format characters (bidi overrides, zero-width joiners and the like),
    /// which can hide or disguise what a string really says.
    var withoutInvisibles: String {
        String(String.UnicodeScalarView(unicodeScalars.filter {
            $0.properties.generalCategory != .control && $0.properties.generalCategory != .format
        }))
    }
}
