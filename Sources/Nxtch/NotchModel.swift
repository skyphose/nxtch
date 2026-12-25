import AppKit
import SwiftUI

// What the notch is and where: its measurements on this screen, its tabs, and the state the
// views draw from. The window and everything that moves it are in NotchWindow.swift.

/// Geometry of the physical notch on the screen we live on.
struct NotchGeometry: Equatable {
    var notchSize: CGSize
    var screenFrame: CGRect

    /// A "fake notch" for displays without one.
    static let fallbackNotch = CGSize(width: 200, height: 32)

    /// The MacBook's own screen. Without one (a desktop Mac, or a laptop with its lid shut), the
    /// screen that holds the menu bar. Not `NSScreen.main`: that one follows keyboard focus, so
    /// with two displays the notch would be worked out for whichever was last clicked.
    static func current() -> (NSScreen, NotchGeometry)? {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.screens.first(where: { !Screen.isExternal($0) }) ?? NSScreen.screens.first else { return nil }
        var size = fallbackNotch
        if screen.safeAreaInsets.top > 0 {
            size.height = screen.safeAreaInsets.top
        } else {
            // No notch: as tall as the menu bar, so the fake one doesn't hang below it.
            let bar = screen.frame.maxY - screen.visibleFrame.maxY
            if bar > 0 { size.height = min(bar, fallbackNotch.height) }
        }
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            size.width = screen.frame.width - l.width - r.width
        }
        return (screen, NotchGeometry(notchSize: size, screenFrame: screen.frame))
    }
}

enum NotchTab: String, CaseIterable {
    case media, shelf, clipboard

    var symbol: String {
        switch self {
        case .media: return "waveform"
        case .shelf: return "tray.full.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        }
    }

    var title: String { rawValue.capitalized }
}

@MainActor
final class NotchViewModel: ObservableObject {
    @Published var isOpen = false
    @Published var isDropTargeted = false
    @Published var geometry: NotchGeometry
    @Published var tab: NotchTab {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "tab"); tabChanged?() }
    }
    var tabChanged: (@MainActor () -> Void)?

    /// Corner radii of the open shape. The top corners flare out past the body, so the open
    /// shape is `2 * openTopRadius` wider than its content, and content sits `contentInset` in.
    static let openTopRadius: CGFloat = 19
    static let contentInset: CGFloat = openTopRadius + 12

    /// The open notch is 560 wide, more when the hardware notch is wide enough (a scaled display
    /// mode) that the tabs and buttons beside it would run short of room.
    static let minOpenWidth: CGFloat = 560
    static func openWidth(notchWidth: CGFloat) -> CGFloat {
        max(minOpenWidth, notchWidth + 2 * (contentInset + 135))
    }
    var openWidth: CGFloat { Self.openWidth(notchWidth: geometry.notchSize.width) }
    static let rowHeight: CGFloat = 46
    static let maxMixerRows = 4
    static let nowPlayingHeight: CGFloat = 76
    static let sectionLabelHeight: CGFloat = 22
    /// Shelf tiles: 4 a row leaves room for the Delete zone beside them while you drag. The shelf
    /// grows a row at a time, up to 3, then scrolls.
    static let shelfColumns = 4
    static let shelfMaxRows = 3
    static let shelfTileSize = CGSize(width: 90, height: 97)
    static let shelfSpacing: CGFloat = 6

    static func shelfHeight(items: Int) -> CGFloat {
        let rows = CGFloat(min(max(1, (items + shelfColumns - 1) / shelfColumns), shelfMaxRows))
        return 16 + rows * shelfTileSize.height + (rows - 1) * shelfSpacing + 3
    }
    static let clipRowHeight: CGFloat = 28
    static let clipVisibleRows = 6

    init(geometry: NotchGeometry) {
        self.geometry = geometry
        tab = NotchTab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .media
    }

    /// The icons and meter beside the notch follow its height: 18 pt in the usual 32 pt notch,
    /// smaller in a short one (the 24 pt bar of a display without a notch), larger in a tall one.
    static func earIcon(notchHeight: CGFloat) -> CGFloat { min(22, max(14, (notchHeight * 0.5625).rounded())) }
    static func earWidth(notchHeight: CGFloat) -> CGFloat { earIcon(notchHeight: notchHeight) + 16 }
    var earIcon: CGFloat { Self.earIcon(notchHeight: geometry.notchSize.height) }
    var earWidth: CGFloat { Self.earWidth(notchHeight: geometry.notchSize.height) }
    static let earIconGap: CGFloat = 3
    static let maxEarIcons = 4

    /// The left ear grows with the number of playing apps (up to `maxEarIcons`).
    static func leftEarWidth(icons: Int, notchHeight: CGFloat) -> CGFloat {
        earWidth(notchHeight: notchHeight)
            + CGFloat(max(0, min(icons, maxEarIcons) - 1)) * (earIcon(notchHeight: notchHeight) + earIconGap)
    }

    /// Widths of the two ears. The left holds an icon per playing app, the right one meter (the
    /// shelf count when nothing plays), so with meters off and audio playing there's no right ear.
    func ears(settings: AppSettings, model: MixerModel, shelf: ShelfStore) -> (left: CGFloat, right: CGFloat) {
        guard settings.showEars, model.anyPlaying || !shelf.isEmpty else { return (0, 0) }
        return (Self.leftEarWidth(icons: model.playingApps.count, notchHeight: geometry.notchSize.height),
                settings.showMeters || model.primaryApp == nil ? earWidth : 0)
    }

    func closedSize(leftEar: CGFloat, rightEar: CGFloat) -> CGSize {
        CGSize(width: geometry.notchSize.width + leftEar + rightEar, height: geometry.notchSize.height)
    }

    func openSize(rows: Int, nowPlaying: Bool, shelfItems: Int) -> CGSize {
        let body: CGFloat
        switch tab {
        case .media:
            body = (nowPlaying ? Self.nowPlayingHeight : 0) + Self.sectionLabelHeight
                + CGFloat(max(1, min(rows, Self.maxMixerRows))) * Self.rowHeight
        case .shelf:
            body = Self.shelfHeight(items: shelfItems)
        case .clipboard:
            body = 28 + CGFloat(Self.clipVisibleRows) * (Self.clipRowHeight + 1)
        }
        return CGSize(width: openWidth, height: geometry.notchSize.height + body + 10)
    }
}
