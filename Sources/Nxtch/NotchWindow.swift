import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Borderless, non-activating panel that sits over the notch (same setup boring.notch uses).
/// It only becomes key when a text field needs it (clipboard search) and never activates the app,
/// so the app you're using stays frontmost.
final class NotchPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel, .utilityWindow, .hudWindow],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        isReleasedWhenClosed = false
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// An invisible window the size of the hardware notch. It tells nxtch the moment the cursor
/// arrives, so the cursor check doesn't have to run 3 times a second all day waiting for it.
final class NotchSensor: NSPanel {
    var entered: (@MainActor () -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)   // just under the panel
        let view = NSView()
        view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                            owner: self, userInfo: nil))
        contentView = view
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func mouseEntered(with event: NSEvent) { entered?() }
}

/// Owns the panel, tracks the mouse and opens/closes the notch.
///
/// Rules that keep it from blocking anything:
/// - Closed: the panel ignores all mouse events (clicks always reach the menu bar).
/// - Opening by hover: only by resting on the hardware notch itself (where no UI can be) for a
///   moment, and never while a mouse button is held.
/// - Opening by drag: dragging content (files, text, images) over the notch opens the shelf.
/// - Open: mouse events are accepted only inside the visible black shape; the transparent rest of
///   the window passes clicks through.
/// - Keyboard: the panel only takes key focus when you click its search field or press ⌃⌥V, and
///   gives it back when it closes.
/// - Hidden on full-screen Spaces unless enabled in settings.
@MainActor
final class NotchController {
    private let panel: NotchPanel
    private let sensor = NotchSensor()
    private let model: MixerModel
    private let nowPlaying: NowPlayingMonitor
    private let settings: AppSettings
    private let shelf: ShelfStore
    private let clipboard: ClipboardStore
    private let vm: NotchViewModel
    private var monitors: [Any] = []
    private var closeWork: DispatchWorkItem?
    private var openWork: DispatchWorkItem?
    private var menuTracking = false
    /// Opened with the keyboard shortcut: stays open until Esc, a click outside, or the shortcut again.
    private var pinnedOpen = false
    private var pollTimer: Timer?
    private var hotkey: Hotkey?
    private var escape: Hotkey?

    // Drag detection: a drag is in progress when a mouse button is down and the drag pasteboard
    // has changed since the button went down.
    private var buttonWasDown = false
    private var dragBaseline = NSPasteboard(name: .drag).changeCount
    private var contentDragActive = false

    /// Room for the open shape, its flared corners and its shadow.
    private var panelSize: CGSize { CGSize(width: vm.openWidth + 120, height: 520) }
    private static let openDwell: TimeInterval = 0.15
    private static let closeDelay: TimeInterval = 0.3

    init(model: MixerModel, nowPlaying: NowPlayingMonitor, settings: AppSettings,
         shelf: ShelfStore, clipboard: ClipboardStore) {
        self.model = model
        self.nowPlaying = nowPlaying
        self.settings = settings
        self.shelf = shelf
        self.clipboard = clipboard
        let geo = NotchGeometry.current()?.1 ?? NotchGeometry(notchSize: NotchGeometry.fallbackNotch, screenFrame: .zero)
        vm = NotchViewModel(geometry: geo)
        panel = NotchPanel(contentRect: .zero)
        let host = NSHostingView(rootView: NotchView(vm: vm, model: model, nowPlaying: nowPlaying, settings: settings,
                                                     shelf: shelf, clipboard: clipboard))
        host.sizingOptions = []
        panel.contentView = host
        position()
        panel.orderFrontRegardless()
        panel.ignoresMouseEvents = true
        sensor.entered = { [weak self] in self?.setPollInterval(Self.fastPoll); self?.trackMouse() }
        sensor.orderFrontRegardless()

        observeSettings()
        observeSystem()
        installInput()
    }

    /// Settings and the tab change how the panel behaves. Meter taps follow what's on screen.
    private func observeSettings() {
        settings.onChange = { [weak self] in self?.applySettings() }
        vm.tabChanged = { [weak self] in self?.updateMeterScopeSoon() }
        applySettings()
    }

    private func applySettings() {
        // Allowed on full-screen Spaces always, since it comes in there with the menu bar.
        // `checkHidden` keeps it out of sight the rest of the time.
        let b: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        if panel.collectionBehavior != b {
            panel.collectionBehavior = b
            panel.orderFrontRegardless()
            sensor.collectionBehavior = b
            sensor.orderFrontRegardless()
        }
        clipboard.enabled = settings.clipboardEnabled
        if clipboard.maxAge != settings.clipboardKeep.maxAge {
            clipboard.maxAge = settings.clipboardKeep.maxAge
            clipboard.expire()   // a shorter time takes effect now, not at the next copy
        }
        if let hotkey, settings.clipboardShortcut != appliedShortcut {
            hotkey.set(settings.clipboardShortcut)
            appliedShortcut = settings.clipboardShortcut
        }
        checkHidden()
        updateMeterScope()
    }

    /// Screen changes, menus opening, and a paste asking the panel to close.
    private func observeSystem() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.position(); self?.checkHiddenTwice() }
        }
        // Keep the panel open while one of its menus (settings, context menus) is showing.
        nc.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.menuTracking = true; self?.closeWork?.cancel(); self?.closeWork = nil
                self?.escape?.set(code: nil)   // Esc belongs to the menu while one is showing
            }
        }
        nc.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.menuTracking = false
                if self.vm.isOpen { self.escape?.set(code: kVK_Escape) }
                self.trackMouse()
            }
        }
        // Displays can come back from sleep rearranged without a screen-change notice.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.position(); self?.checkHiddenTwice() }
        }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkHiddenTwice() }
            }
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkHiddenTwice() }
            }
        }
        nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHidden() }
        }
        clipboard.requestClose = { [weak self] in self?.setOpen(false) }
        // A new keyboard layout can move the V key, so the shortcut is registered again.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { self.hotkey?.set(self.settings.clipboardShortcut) } }
        }
    }

    /// Everything that listens for input: clicks elsewhere, Esc, the cursor check and the shortcut.
    private func installInput() {
        // Esc closes when the panel has keyboard focus.
        if let k = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == UInt16(kVK_Escape) {
                MainActor.assumeIsolated { self?.setOpen(false) }
                return nil
            }
            return e
        }) { monitors.append(k) }
        // A two-finger swipe sideways flips tabs.
        if let s = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            nonisolated(unsafe) let event = e   // monitors run on the main thread
            return MainActor.assumeIsolated { self?.swipe(event) ?? false } ? nil : e
        }) { monitors.append(s) }

        // Hover and drag detection: reading the cursor position is trivial, and unlike event
        // monitors it also works while another app's menu is open or during a drag.
        setPollInterval(Self.fastPoll)

        // ⌃⌥V by default: open the clipboard from anywhere. The gear menu changes or turns it off.
        hotkey = Hotkey(id: 1) { [weak self] in
            MainActor.assumeIsolated { self?.toggleClipboard() }
        }
        // Esc closes the open notch from any app. Its only registered while the notch is open,
        // so the rest of the time Esc is nobody's business but the app you're in.
        escape = Hotkey(id: 2) { [weak self] in
            MainActor.assumeIsolated { self?.setOpen(false) }
        }
        hotkey?.set(settings.clipboardShortcut)
        appliedShortcut = settings.clipboardShortcut
    }

    private var appliedShortcut: ClipboardShortcut?

    /// Moving the meters' audio taps takes 10 to 160 ms of the main thread (measured: usually
    /// about 20, sometimes far more), and opening, closing or switching tabs is exactly when
    /// the notch starts to animate. So the animation goes first and the taps follow once it has
    /// settled. Until then the meters that just appeared sit flat. Volume taps aren't touched.
    private var scopeWork: DispatchWorkItem?
    private func updateMeterScopeSoon() {
        scopeWork?.cancel()
        scopeWork = after(0.35) { [weak self] in self?.scopeWork = nil; self?.updateMeterScope() }
    }

    /// Nobody can see the closed notch, so its meter's tap stops. Volume taps go on, the sound
    /// still needs them.
    private var notchHidden = false
    /// Hidden for good reason, not just covered: nothing about the closed notch runs, the pointer
    /// check included. The clipboard shortcut still opens it.
    private var asleep = false
    /// In a full-screen Space where the closed notch stays out of sight.
    private var inFullScreen = false
    /// The pointer went to the top edge in full screen, which is also what brings in the menu
    /// bar. nxtch comes in with it, and leaves when the pointer does.
    private var peeking = false
    private var shown = true

    /// Whether to peek, given how far the pointer is below the top edge. It starts at the very
    /// edge and lasts until the pointer is well below the menu bar, so aiming at something in it
    /// doesn't make nxtch flicker.
    nonisolated static func peeks(already: Bool, below: CGFloat, barHeight: CGFloat) -> Bool {
        below <= 2 || (already && below <= barHeight + 40)
    }

    private func updatePeek(_ p: NSPoint) {
        let f = vm.geometry.screenFrame
        let onScreen = p.x >= f.minX && p.x <= f.maxX
        let peek = inFullScreen && (menuTracking && peeking
            || onScreen && Self.peeks(already: peeking, below: f.maxY - p.y, barHeight: vm.geometry.notchSize.height))
        guard peek != peeking else { return }
        peeking = peek
        checkHidden()
    }

    /// Looks at how things are rather than trusting a notice, and the routine cursor check looks
    /// again (once a second awake, every 5 s asleep), so a missed notice can't leave it stuck.
    private func checkHidden() {
        let screen = NotchGeometry.current()?.0
        // Leaving full screen to the window's collection behavior isn't enough: macOS 27 shows
        // the notch there anyway.
        inFullScreen = !settings.showInFullScreen && screen.map(Screen.inFullScreen) == true
        if !inFullScreen { peeking = false }
        let fullScreen = inFullScreen && !peeking
        let elsewhere = !settings.showOnExternal && screen.map(Screen.isExternal) == true
        let dark = Screen.offOrLocked
        if dark, vm.isOpen { setOpen(false); return }   // comes back here once closed
        // See-through rather than taken down, so the clipboard shortcut can still show it.
        let show = vm.isOpen || !(fullScreen || elsewhere)
        if show != shown {
            shown = show
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = show ? 1 : 0 }
        }
        clipboard.paused = dark

        let sleeping = !vm.isOpen && (fullScreen || elsewhere || dark)
        if sleeping != asleep {
            asleep = sleeping
            if sleeping {
                openWork?.cancel(); openWork = nil
                setPollInterval(Self.sleepPoll)
            } else {
                setPollInterval(Self.fastPoll)   // settles to the slow one by itself
                // Drags made while asleep weren't followed. Without this a plain click would look
                // like one of them and open the shelf.
                dragBaseline = NSPasteboard(name: .drag).changeCount
            }
        }
        // In full screen the sensor waits along the whole top edge. It costs nothing until the
        // pointer gets there. Asleep for any other reason there is nothing to wait for.
        placeSensor()
        let sense = !sleeping || (inFullScreen && !elsewhere && !dark)
        if sense != sensor.isVisible { if sense { sensor.orderFrontRegardless() } else { sensor.orderOut(nil) } }
        let hidden = sleeping || (!vm.isOpen && !panel.occlusionState.contains(.visible))
        guard hidden != notchHidden else { return }
        notchHidden = hidden
        let why = fullScreen ? "full screen" : elsewhere ? "external display" : dark ? "screen off or locked" : "covered"
        Log.notch.notice("notch \(hidden ? "hidden: " + why : "visible", privacy: .public)")
        updateMeterScopeSoon()
    }

    /// The screen, the lock or the Space changed. Some answers settle a moment after the notice.
    private func checkHiddenTwice() {
        checkHidden()
        after(0.7) { [weak self] in self?.checkHidden() }
    }

    private func updateMeterScope() {
        if !settings.showMeters || notchHidden {
            model.meterScope = .none
        } else if vm.isOpen {
            model.meterScope = vm.tab == .media ? .all : .none
        } else {
            model.meterScope = settings.showEars ? .primary : .none
        }
    }

    /// Only touch the window when the value actually changes (this runs on every cursor check).
    private func setIgnoresMouse(_ ignore: Bool) {
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
    }

    private func position() {
        guard let (screen, geo) = NotchGeometry.current() else { return }
        vm.geometry = geo
        let f = screen.frame
        let s = panelSize
        panel.setFrame(NSRect(x: f.midX - s.width / 2, y: f.maxY - s.height, width: s.width, height: s.height), display: true)
        placeSensor()
    }

    // MARK: Geometry

    /// The closed shape: the hardware notch and the icons and meter beside it.
    private var closedShapeRect: NSRect {
        let f = vm.geometry.screenFrame, n = vm.geometry.notchSize
        let ears = vm.ears(settings: settings, model: model, shelf: shelf)
        return NSRect(x: f.midX - n.width / 2 - ears.left, y: f.maxY - n.height, width: n.width + ears.left + ears.right, height: n.height)
    }

    /// Resting anywhere on the closed shape (plus a hair of slack) opens the notch.
    private var notchTriggerRect: NSRect { closedShapeRect.insetBy(dx: -4, dy: 0) }

    /// The sensor covers the closed shape, so it follows the ears as they come and go.
    private func placeSensor() {
        let f = vm.geometry.screenFrame, h = vm.geometry.notchSize.height
        let r = asleep && inFullScreen ? NSRect(x: f.minX, y: f.maxY - h, width: f.width, height: h) : closedShapeRect
        if sensor.frame != r { sensor.setFrame(r, display: false) }
    }

    /// While dragging content, a more generous target around the notch.
    private var dragTriggerRect: NSRect {
        let f = vm.geometry.screenFrame, n = vm.geometry.notchSize
        return NSRect(x: f.midX - n.width / 2 - 60, y: f.maxY - n.height - 30, width: n.width + 120, height: n.height + 30)
    }

    /// The visible black shape while open, in screen coordinates.
    private var openShapeRect: NSRect {
        let f = vm.geometry.screenFrame
        let s = vm.openSize(rows: model.apps.count, nowPlaying: nowPlaying.info != nil, shelfItems: shelf.items.count)
        let w = s.width + 2 * NotchViewModel.openTopRadius
        return NSRect(x: f.midX - w / 2, y: f.maxY - s.height, width: w, height: s.height)
    }

    /// Like `NSRect.contains`, but counts the top screen edge as inside. When the cursor is pushed
    /// against the top of the screen, `NSEvent.mouseLocation.y == screenFrame.maxY` exactly, which
    /// `contains` rejects. That made "nudging" up into the notch fail.
    private func hits(_ r: NSRect, _ p: NSPoint) -> Bool {
        p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY && p.y <= r.maxY + 1
    }

    // MARK: Mouse

    /// Mouse button state from the combined session (real and synthesized input).
    private var mouseButtonDown: Bool {
        CGEventSource.buttonState(.combinedSessionState, button: .left)
            || CGEventSource.buttonState(.combinedSessionState, button: .right)
    }

    private func updateDragState(buttonDown: Bool) {
        // Reading a pasteboard is a cross-process call, so do it while a button is held, and once
        // per slow check while none is: the slow check can first see a button a second after it
        // went down, when the drag has already started, so the baseline has to be from before.
        if buttonDown {
            let count = NSPasteboard(name: .drag).changeCount
            if count != dragBaseline, !contentDragActive {
                contentDragActive = true
                Log.notch.info("content drag detected")
            }
        } else {
            contentDragActive = false
            if pollInterval == Self.slowPoll || buttonWasDown { dragBaseline = NSPasteboard(name: .drag).changeCount }
        }
        buttonWasDown = buttonDown
    }

    /// The cursor check runs 10 times a second on the notch, while it's open, or while a button
    /// is held (a drag may be on its way), and once a second otherwise. The sensor window starts
    /// the fast check the moment the cursor reaches the notch. The slow one is there for held
    /// buttons, and for a hover the sensor misses (macOS sends it nothing while a menu is open).
    private static let fastPoll: TimeInterval = 0.1
    private static let slowPoll: TimeInterval = 1
    /// While asleep: only there in case the notice that should wake it never came.
    private static let sleepPoll: TimeInterval = 5
    private var pollInterval: TimeInterval = 0

    private func setPollInterval(_ interval: TimeInterval) {
        guard interval != pollInterval else { return }
        pollInterval = interval
        pollTimer?.invalidate()
        pollTimer = .repeating(interval, tolerance: interval == Self.fastPoll ? 0.03 : interval / 2) { [weak self] in self?.trackMouse() }
    }

    private func trackMouse() {
        if notchHidden || pollInterval == Self.slowPoll { checkHidden() }
        let p = NSEvent.mouseLocation
        if inFullScreen { updatePeek(p) }
        if asleep {
            // Near the top edge in full screen it may be on its way there: keep looking.
            setPollInterval(inFullScreen && hits(sensor.frame, p) ? Self.fastPoll : Self.sleepPoll)
            return
        }
        let buttonDown = mouseButtonDown
        updateDragState(buttonDown: buttonDown)
        let near = vm.isOpen || peeking || buttonDown || openWork != nil || hits(notchTriggerRect.insetBy(dx: -12, dy: -12), p)
        setPollInterval(near ? Self.fastPoll : Self.slowPoll)
        placeSensor()

        if vm.isOpen {
            let overShape = hits(openShapeRect, p)
            // Only the visible shape takes clicks; the rest of the window is click-through.
            setIgnoresMouse(!overShape)
            if pinnedOpen { return }
            // A little slack before closing so small overshoots don't snap it shut.
            if overShape || hits(openShapeRect.insetBy(dx: -10, dy: -10), p) || menuTracking {
                closeWork?.cancel(); closeWork = nil
            } else if closeWork == nil, !buttonDown {
                closeWork = after(Self.closeDelay) { [weak self] in self?.closeWork = nil; self?.setOpen(false) }
            }
            return
        }

        setIgnoresMouse(true)

        // Dragging something over the notch opens the shelf immediately.
        if contentDragActive, hits(dragTriggerRect, p) {
            openWork?.cancel(); openWork = nil
            vm.tab = .shelf
            setOpen(true, reason: "drag")
            return
        }

        if hits(notchTriggerRect, p), !buttonDown {
            guard openWork == nil else { return }
            openWork = after(Self.openDwell) { [weak self] in
                guard let self else { return }
                openWork = nil
                // Still resting on the notch and not dragging? Then open.
                if hits(notchTriggerRect, NSEvent.mouseLocation), !mouseButtonDown { setOpen(true, reason: "hover") }
            }
        } else {
            openWork?.cancel(); openWork = nil
        }
    }

    // MARK: Swipe between tabs

    private var swipeX: CGFloat = 0, swipeY: CGFloat = 0, swiped = false

    /// Two fingers sideways on the open notch: left for the next tab, right for the previous one,
    /// once per gesture. Mostly-vertical scrolling is left to the lists. Returns whether it took
    /// the event.
    private func swipe(_ e: NSEvent) -> Bool {
        guard vm.isOpen, e.window === panel, e.hasPreciseScrollingDeltas else { return false }
        if e.phase == .began { swipeX = 0; swipeY = 0; swiped = false }
        if swiped { return true }   // the rest of this gesture, momentum included
        guard e.phase == .began || e.phase == .changed else { return false }
        swipeX += e.scrollingDeltaX
        swipeY += e.scrollingDeltaY
        guard abs(swipeX) > 40, abs(swipeX) > 2 * abs(swipeY) else { return false }
        swiped = true
        // With natural scrolling the deltas follow the fingers; without it they are reversed.
        let fingersLeft = (e.isDirectionInvertedFromDevice ? swipeX : -swipeX) < 0
        let tabs = NotchTab.allCases
        let next = (tabs.firstIndex(of: vm.tab) ?? 0) + (fingersLeft ? 1 : -1)
        guard tabs.indices.contains(next) else { return true }
        vm.tab = tabs[next]
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        return true
    }

    /// A click in another app closes nxtch. That's all nxtch watches system-wide, and only while
    /// open: closed, a click anywhere doesn't wake it. Hover and drags come from the cursor check,
    /// since watching every mouse move woke nxtch 60-120 times a second.
    private var clickMonitor: Any?

    private func watchClicks(_ on: Bool) {
        if on, clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.clickedOutside() }
            }
        } else if !on, let m = clickMonitor {
            NSEvent.removeMonitor(m)
            clickMonitor = nil
        }
    }

    private func clickedOutside() {
        guard vm.isOpen, !menuTracking, !hits(openShapeRect, NSEvent.mouseLocation) else { return }
        setOpen(false)
    }

    // MARK: Open / close

    private func toggleClipboard() {
        if vm.isOpen && pinnedOpen && vm.tab == .clipboard { setOpen(false); return }
        vm.tab = .clipboard
        pinnedOpen = true
        if !vm.isOpen { setOpen(true, reason: "hotkey") }
        // Take keyboard focus (without activating nxtch) so you can type to search right away.
        panel.makeKey()
        focusSearch()
    }

    /// Puts the cursor in the clipboard search field. SwiftUI can build the tab a moment after it
    /// is picked, so this looks again for up to half a second.
    private func focusSearch(tries: Int = 10) {
        if let field = panel.contentView.flatMap(Self.textField) { panel.makeFirstResponder(field); return }
        if tries > 0 { after(0.05) { [weak self] in self?.focusSearch(tries: tries - 1) } }
    }

    private static func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap(textField).first
    }

    private func setOpen(_ open: Bool, reason: String = "") {
        closeWork?.cancel(); closeWork = nil
        guard open != vm.isOpen else { return }
        Log.notch.info("\(open ? "opened" : "closed", privacy: .public) reason=\(reason, privacy: .public) tab=\(self.vm.tab.rawValue, privacy: .public) key=\(self.panel.isKeyWindow, privacy: .public)")
        if open {
            shelf.prune()
            clipboard.expire()
            clipboard.selecting = false
            clipboard.hovered = nil
            clipboard.pasteTarget = NSWorkspace.shared.frontmostApplication?.processIdentifier
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        } else {
            pinnedOpen = false
            vm.isDropTargeted = false
            // Hand keyboard focus back to the app you were using.
            if panel.isKeyWindow {
                panel.orderOut(nil)
                panel.orderFrontRegardless()
            }
        }
        withAnimation(.notch(opening: open)) {
            vm.isOpen = open
        }
        setIgnoresMouse(!(open && hits(openShapeRect, NSEvent.mouseLocation)))
        // Closing somewhere it hides again: let the closing animation play first.
        if open { checkHidden() } else { after(0.35) { [weak self] in self?.checkHidden() } }
        watchClicks(open)
        escape?.set(code: open ? kVK_Escape : nil)
        updateMeterScopeSoon()
        // On one Mac the panel drew a state behind: shut while open, open after closing. Not
        // reproduced, so this is a guess: push the change to the screen now and once it settles.
        redraw()
        after(0.4) { [weak self] in self?.redraw() }
    }

    private func redraw() {
        guard let view = panel.contentView else { return }
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        view.needsDisplay = true
        panel.displayIfNeeded()
        CATransaction.flush()
    }
}
