import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os

// Keys: where V sits on this keyboard layout, the global shortcuts, and the ⌘V that pastes.

// MARK: Global shortcut

/// Where a letter sits on the keyboard layout in use. Shortcuts are registered by key position,
/// and "V" is not in the same place on every layout: on Dvorak it is where QWERTY has the period.
enum KeyLayout {
    /// The key code that types `letter`, or nil if the layout has no such key. `command` asks
    /// which key gives it with ⌘ held, which differs on layouts like "Dvorak - QWERTY ⌘".
    /// `layoutID` picks a layout by id (for tests); nil is the current one, or the Latin one
    /// beside it when the current layout has no Latin letters.
    static func code(for letter: Character, command: Bool = false, layoutID: String? = nil) -> Int? {
        let source: TISInputSource?
        if let layoutID {
            let filter = [kTISPropertyInputSourceID as String: layoutID] as CFDictionary
            source = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first
        } else {
            source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        }
        guard let source, let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        let want = String(letter).lowercased()
        return data.withUnsafeBytes { bytes -> Int? in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            for code in 0..<128 {
                var dead: UInt32 = 0, length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), command ? UInt32(cmdKey >> 8) : 0,
                                            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
                if status == noErr, length == 1, String(utf16CodeUnits: chars, count: 1).lowercased() == want { return code }
            }
            return nil
        }
    }

    /// The V key for shortcuts, and for ⌘V. Falls back to its QWERTY position.
    static var v: Int { code(for: "v") ?? kVK_ANSI_V }
    static var pasteV: Int { code(for: "v", command: true) ?? v }
}

/// The shortcut that opens clipboard history. A short list rather than a recorder: each one is
/// free in the apps most people use (not ⇧⌘V, paste and match style, or ⌥⌘V, Finder's move).
enum ClipboardShortcut: String, CaseIterable, Identifiable {
    case controlOptionV, controlCommandV, controlShiftV, off

    var id: Self { self }

    var title: String {
        switch self {
        case .controlOptionV: return "⌃⌥V"
        case .controlCommandV: return "⌃⌘V"
        case .controlShiftV: return "⌃⇧V"
        case .off: return "Off"
        }
    }

    /// Carbon key code and modifiers, or nil when off.
    var keys: (code: Int, modifiers: Int)? {
        switch self {
        case .controlOptionV: return (KeyLayout.v, controlKey | optionKey)
        // With ⌘ held, layouts like "Dvorak - QWERTY ⌘" switch to QWERTY: V is where ⌘ puts it.
        case .controlCommandV: return (KeyLayout.pasteV, controlKey | cmdKey)
        case .controlShiftV: return (KeyLayout.v, controlKey | shiftKey)
        case .off: return nil
        }
    }
}

/// A system-wide shortcut through Carbon's RegisterEventHotKey (needs no permission). One event
/// handler serves every shortcut and tells them apart by id; changing a shortcut only swaps its
/// registration.
final class Hotkey {
    private let id: UInt32
    private var ref: EventHotKeyRef?
    private static var handlers: [UInt32: () -> Void] = [:]

    init(id: UInt32, _ handler: @escaping () -> Void) {
        self.id = id
        let first = Self.handlers.isEmpty
        Self.handlers[id] = handler
        guard first else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let id = pressed.id
            DispatchQueue.main.async { Hotkey.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Registers the key, replacing the previous one. nil just unregisters.
    func set(code: Int?, modifiers: Int = 0) {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        guard let code else { return }
        let hotkey = EventHotKeyID(signature: OSType(0x6E787463) /* 'nxtc' */, id: id)
        let status = RegisterEventHotKey(UInt32(code), UInt32(modifiers), hotkey, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { Log.notch.error("hotkey \(self.id, privacy: .public) not registered (\(status)); another app may own it") }
    }

    func set(_ shortcut: ClipboardShortcut) { set(code: shortcut.keys?.code, modifiers: shortcut.keys?.modifiers ?? 0) }

    deinit { if let ref { UnregisterEventHotKey(ref) } }
}

// MARK: Synthesized ⌘V

/// Presses ⌘V, but only if `pid` is the frontmost app: if focus didn't come back to the app you
/// were in, the item stays on the clipboard instead of landing somewhere else.
/// Needs Accessibility; without it, does nothing and asks once.
enum Keystroke {
    private static var asked = false

    @discardableResult
    static func paste(into pid: pid_t) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            Log.clipboard.notice("paste skipped: target app is no longer frontmost")
            return false
        }
        guard AXIsProcessTrusted() || CGPreflightPostEventAccess() else {
            if !asked {
                asked = true
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            }
            return false
        }
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(KeyLayout.pasteV), keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
        return true
    }
}
