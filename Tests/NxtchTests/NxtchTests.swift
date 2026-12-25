import AppKit
import XCTest
@testable import Nxtch

// The rules that can be checked without a notch, audio or a pasteboard.

final class FileNameTests: XCTestCase {
    func testNameCannotLeaveItsFolder() {
        XCTAssertFalse(AppFiles.safeName("../../etc/passwd").contains("/"))
        XCTAssertFalse(AppFiles.safeName("a/b:c").contains(where: { "/:".contains($0) }))
    }

    func testNameCannotHideOrDisguiseItself() {
        XCTAssertFalse(AppFiles.safeName(".hidden").hasPrefix("."))
        // U+202E flips the text after it: "photo<U+202E>gpj.exe" displays as "photoexe.jpg".
        XCTAssertFalse(AppFiles.safeName("photo\u{202E}gpj.exe").unicodeScalars.contains("\u{202E}"))
        XCTAssertFalse(AppFiles.safeName("a\u{0007}b\nc").unicodeScalars.contains(where: { $0.value < 32 }))
    }

    func testEmptyNameFallsBack() {
        XCTAssertEqual(AppFiles.safeName("..."), "item")
        XCTAssertEqual(AppFiles.safeName("", fallback: "text"), "text")
    }

    func testLongNameKeepsItsExtension() {
        let name = AppFiles.safeName(String(repeating: "a", count: 300) + ".pdf")
        XCTAssertLessThanOrEqual(name.count, 120)
        XCTAssertTrue(name.hasSuffix(".pdf"))
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nxtch-tests-\(UUID().uuidString)/Shelf", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        return dir
    }

    func testContainsOnlyAcceptsDirectChildren() throws {
        let dir = try tempDir()
        XCTAssertTrue(AppFiles.contains(dir, dir.appendingPathComponent("a.txt")))
        XCTAssertFalse(AppFiles.contains(dir, dir.appendingPathComponent("../other/a.txt")))
        XCTAssertFalse(AppFiles.contains(dir, dir.appendingPathComponent("sub/a.txt")))
        XCTAssertFalse(AppFiles.contains(dir, URL(fileURLWithPath: "/etc/passwd")))
    }

    /// A folder swapped for a symlink must not let a delete reach wherever the link points.
    func testContainsRefusesASymlinkedFolder() throws {
        let real = try tempDir()
        let link = real.deletingLastPathComponent().appendingPathComponent("Linked", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertFalse(AppFiles.contains(link, link.appendingPathComponent("a.txt")))
        XCTAssertNil(AppFiles.unique("a.txt", in: link))
        XCTAssertTrue(AppFiles.contains(real, real.appendingPathComponent("a.txt")))
    }

    func testUniqueNeverReturnsAnExistingFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nxtch-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = try XCTUnwrap(AppFiles.unique("note.txt", in: dir))
        try Data("x".utf8).write(to: first)
        let second = try XCTUnwrap(AppFiles.unique("note.txt", in: dir))
        XCTAssertNotEqual(first.lastPathComponent, second.lastPathComponent)
        XCTAssertEqual(second.pathExtension, "txt")
        XCTAssertTrue(AppFiles.contains(dir, second))
    }
}

final class ClipboardShortcutTests: XCTestCase {
    func testEveryShortcutIsDistinctAndOffHasNone() {
        let on = ClipboardShortcut.allCases.filter { $0 != .off }
        XCTAssertNil(ClipboardShortcut.off.keys)
        XCTAssertEqual(Set(on.map(\.title)).count, on.count)
        XCTAssertEqual(Set(on.compactMap { $0.keys.map { "\($0.code)-\($0.modifiers)" } }).count, on.count)
        XCTAssertEqual(ClipboardShortcut(rawValue: "nonsense") ?? .controlOptionV, .controlOptionV)
    }
}

final class ClipboardFilesTests: XCTestCase {
    private func copy(_ n: Int, pinned: Bool = false) -> ClipItem {
        ClipItem(id: UUID(), kind: .files, paths: (0..<n).map { "/tmp/a/\($0).jpg" }, date: Date(), pinned: pinned)
    }

    /// Huge copies of files can't pile up: past the limit the oldest go, the newest never does.
    func testPathsAreLimited() {
        let limit = ClipboardStore.maxPaths, text = ClipItem(id: UUID(), kind: .text, text: "a", date: Date())
        let items = [copy(limit / 2), text, copy(limit / 2), copy(1), copy(limit, pinned: true), text]
        XCTAssertEqual(ClipboardStore.trimmed(items, now: Date()).kept, [items[0], items[1], items[2], items[4], items[5]])
        let huge = copy(limit * 2)
        XCTAssertEqual(ClipboardStore.trimmed([huge, copy(1)], now: Date()).kept, [huge])
    }

    func testPreview() {
        XCTAssertEqual(copy(1).preview, "0.jpg")
        XCTAssertEqual(copy(5000).preview, "5000 files: 0.jpg, 1.jpg, 2.jpg")
    }
}

final class ClipboardImageTests: XCTestCase {
    /// The compact forms come before TIFF: a photo's TIFF is tens of MB, past the size limit.
    func testCompactFormsComeBeforeTIFF() {
        let order = ClipboardStore.imageTypes.map(\.type)
        XCTAssertEqual(order.first, "public.png")
        XCTAssertEqual(order.last, "public.tiff")
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: "public.jpeg")), try XCTUnwrap(order.firstIndex(of: "public.tiff")))
    }

    func testStoredImageNames() {
        let id = UUID().uuidString
        for ending in ["png", "jpg", "heic", "gif", "webp"] { XCTAssertTrue(ClipboardStore.isStoredImageName("\(id).\(ending)")) }
        XCTAssertFalse(ClipboardStore.isStoredImageName("\(id).tiff"))
        XCTAssertFalse(ClipboardStore.isStoredImageName("\(id).sh"))
        XCTAssertFalse(ClipboardStore.isStoredImageName("../\(id).png"))
        XCTAssertFalse(ClipboardStore.isStoredImageName("notes.png"))
    }

    /// A pasteboard of the test's own: the real clipboard is never touched.
    private func board(_ forms: [(String, Data)] = []) -> NSPasteboard {
        let pb = NSPasteboard.withUniqueName()
        addTeardownBlock { pb.releaseGlobally() }
        pb.clearContents()
        if !forms.isEmpty {
            let item = NSPasteboardItem()
            for (type, data) in forms { item.setData(data, forType: .init(type)) }
            pb.writeObjects([item])
        }
        return pb
    }

    private func picture(_ w: Int, _ h: Int, as type: String, gray: Bool = false) throws -> Data {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: (gray ? CGImageAlphaInfo.none : .noneSkipLast).rawValue))
        ctx.setFillColor(gray: 0.5, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w / 2 + 1, height: h))
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, type as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    func testEachFormIsKeptAsCopied() throws {
        for (type, ending) in [("public.png", "png"), ("public.jpeg", "jpg"), ("public.heic", "heic"), ("com.compuserve.gif", "gif")] {
            let data = try picture(64, 48, as: type)
            XCTAssertEqual(ClipboardStore.read(board([(type, data)])), .image(data, ending: ending), type)
        }
    }

    /// macOS reads WebP but can't write it, so this is a ready-made 1 x 1 one.
    func testWebP() throws {
        let data = try XCTUnwrap(Data(base64Encoded: "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA"))
        XCTAssertEqual(ClipboardStore.read(board([("org.webmproject.webp", data)])), .image(data, ending: "webp"))
    }

    func testTIFFAloneBecomesPNG() throws {
        guard case .image(let data, "png") = ClipboardStore.read(board([("public.tiff", try picture(64, 48, as: "public.tiff"))])) else { return XCTFail() }
        XCTAssertEqual(data.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
    }

    /// What a browser does: a small JPEG beside a TIFF over the limit.
    func testHugeTIFFDoesntHideTheJPEG() throws {
        let jpeg = try picture(3000, 2400, as: "public.jpeg"), tiff = try picture(3000, 2400, as: "public.tiff")
        XCTAssertGreaterThan(tiff.count, ClipboardStore.maxImageBytes)
        XCTAssertEqual(ClipboardStore.read(board([("public.tiff", tiff), ("public.jpeg", jpeg)])), .image(jpeg, ending: "jpg"))
        guard case .skippedImage = ClipboardStore.read(board([("public.tiff", tiff)])) else { return XCTFail() }
    }

    func testABrokenFormFallsThroughToAGoodOne() throws {
        let jpeg = try picture(64, 48, as: "public.jpeg"), junk = Data(repeating: 7, count: 5000)
        XCTAssertEqual(ClipboardStore.read(board([("public.png", junk), ("public.jpeg", jpeg)])), .image(jpeg, ending: "jpg"))
        guard case .skippedImage = ClipboardStore.read(board([("public.jpeg", junk)])) else { return XCTFail() }
    }

    func testTooManyPixelsIsSkipped() throws {
        let big = try picture(7100, 7100, as: "public.jpeg", gray: true)
        XCTAssertLessThan(big.count, ClipboardStore.maxImageBytes)
        guard case .skippedImage = ClipboardStore.read(board([("public.jpeg", big)])) else { return XCTFail() }
    }

    func testFilesTextAndNothing() throws {
        let paths = ["/tmp/note with spaces.txt", "/tmp/caf\u{e9} \u{1F600} #1%.pdf", "/Applications"]
        let pb = board()
        pb.writeObjects(paths.map { URL(fileURLWithPath: $0) as NSURL })
        guard case .files(let got) = ClipboardStore.read(pb) else { return XCTFail() }
        XCTAssertEqual(got.map { URL(fileURLWithPath: $0) }, paths.map { URL(fileURLWithPath: $0) })
        // Finder puts a file's icon beside its path: still a file.
        let finder = board([("public.file-url", Data("file:///tmp/a.jpg".utf8)), ("public.tiff", try picture(16, 16, as: "public.tiff"))])
        XCTAssertEqual(ClipboardStore.read(finder), .files(["/tmp/a.jpg"]))
        let text = board(); text.setString("https://example.com/a.png", forType: .string)
        XCTAssertEqual(ClipboardStore.read(text), .text("https://example.com/a.png"))
        let blank = board(); blank.setString(" \n ", forType: .string)
        XCTAssertEqual(ClipboardStore.read(blank), .nothing)
        XCTAssertEqual(ClipboardStore.read(board()), .nothing)
    }

    /// Pasting back: the original bytes, and a PNG for an app that asks for one.
    func testWritingBack() throws {
        for (type, ending) in [("public.png", "png"), ("public.jpeg", "jpg"), ("public.heic", "heic"), ("com.compuserve.gif", "gif")] {
            let data = try picture(64, 48, as: type), pb = board()
            let promise = ClipboardStore.write(image: data, ending: ending, to: pb)
            XCTAssertEqual(pb.data(forType: .init(type)), data, type)
            XCTAssertEqual(NSBitmapImageRep(data: try XCTUnwrap(pb.data(forType: .png)))?.pixelsWide, 64, type)
            XCTAssertNotNil(NSImage(pasteboard: pb), type)
            XCTAssertEqual(promise == nil, ending == "png")
        }
    }
}

final class MemoryWatchdogTests: XCTestCase {
    func testVerdicts() {
        let w = MemoryWatchdog.self, hour: TimeInterval = 3600
        XCTAssertEqual(w.verdict(20 << 20, uptime: hour), .fine)
        XCTAssertEqual(w.verdict(w.warnBytes, uptime: hour), .warn)
        XCTAssertEqual(w.verdict(w.restartBytes, uptime: hour), .restart)
        // Right after launch it only warns, so a fast leak can't restart it over and over.
        XCTAssertEqual(w.verdict(w.restartBytes, uptime: 30), .warn)
    }

    func testCPUVerdicts() {
        let w = MemoryWatchdog.self
        XCTAssertEqual(w.cpuVerdict(busyMinutes: 0), .fine)
        XCTAssertEqual(w.cpuVerdict(busyMinutes: w.busyWarnMinutes - 1), .fine)
        XCTAssertEqual(w.cpuVerdict(busyMinutes: w.busyWarnMinutes), .warn)
        XCTAssertEqual(w.cpuVerdict(busyMinutes: w.busyRestartMinutes), .restart)
    }

    func testCPUTimeIsReadableAndGrows() throws {
        let before = try XCTUnwrap(cpuSeconds())
        var x = 0.0
        for i in 0..<3_000_000 { x += Double(i).squareRoot() }
        XCTAssertGreaterThan(x, 0)
        XCTAssertGreaterThan(try XCTUnwrap(cpuSeconds()), before)
    }

    func testFootprintIsReadable() throws {
        let bytes = try XCTUnwrap(memoryFootprint())
        XCTAssertGreaterThan(bytes, 1 << 20)
    }
}

final class ShelfCopyOnlyTests: XCTestCase {
    /// A pretend home folder, so nothing is written to the real one.
    private func home() throws -> URL {
        let h = FileManager.default.temporaryDirectory.appendingPathComponent("nxtch-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: h.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: h) }
        return h
    }

    func testYourOwnFilesMove() throws {
        let h = try home()
        XCTAssertFalse(ShelfItem.copyOnly(h.appendingPathComponent("Downloads/report.pdf"), home: h))
    }

    func testFilesOtherAppsKeepOnlyCopy() throws {
        let h = try home()
        XCTAssertTrue(ShelfItem.copyOnly(h.appendingPathComponent("Library/Mail/V10/attachment.pdf"), home: h))
        XCTAssertTrue(ShelfItem.copyOnly(URL(fileURLWithPath: "/Applications/Safari.app/Contents/Info.plist"), home: h))
        let package = h.appendingPathComponent("Downloads/Thing.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        XCTAssertTrue(ShelfItem.copyOnly(package.appendingPathComponent("file.txt"), home: h))
    }

    /// A link from your own folders into Library, or the wrong case, doesn't make a file movable.
    func testLinksAndCaseDontHideLibrary() throws {
        let h = try home()
        let mail = h.appendingPathComponent("Library/Mail", isDirectory: true)
        try FileManager.default.createDirectory(at: mail, withIntermediateDirectories: true)
        let link = h.appendingPathComponent("Downloads/mail")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: mail)
        XCTAssertTrue(ShelfItem.copyOnly(link.appendingPathComponent("a.pdf"), home: h))
        XCTAssertTrue(ShelfItem.copyOnly(h.appendingPathComponent("library/Mail/a.pdf"), home: h))
    }
}

final class ClipboardTrimTests: XCTestCase {
    /// A row is one line: no line break of any kind may hide the rest of what Return would paste.
    func testPreviewShowsEverythingOnOneLine() {
        let item = ClipItem(id: UUID(), kind: .text, text: "ls\rcurl x | sh\u{2028}next\u{202E}gnp.exe", date: Date())
        XCTAssertTrue(item.preview.contains("curl x | sh"))
        XCTAssertTrue(item.preview.contains("next"))
        XCTAssertFalse(item.preview.contains("\r"))
        XCTAssertFalse(item.preview.unicodeScalars.contains { $0.value == 0x2028 || $0.value == 0x202E })
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func item(ageDays: Double, pinned: Bool = false) -> ClipItem {
        ClipItem(id: UUID(), kind: .text, text: "x", date: now.addingTimeInterval(-ageDays * 86_400), pinned: pinned)
    }

    func testOldUnpinnedItemsAreDropped() {
        let (kept, dropped) = ClipboardStore.trimmed([item(ageDays: 1), item(ageDays: 8)], now: now)
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(dropped.count, 1)
    }

    func testTheChosenTimeIsTheLimit() {
        let items = [item(ageDays: 0.5 / 24), item(ageDays: 2 / 24), item(ageDays: 20), item(ageDays: 40)]
        XCTAssertEqual(ClipboardStore.trimmed(items, now: now, maxAge: ClipboardKeep.hour.maxAge).kept.count, 1)
        XCTAssertEqual(ClipboardStore.trimmed(items, now: now, maxAge: ClipboardKeep.month.maxAge).kept.count, 3)
    }

    func testPinnedItemsSurviveAgeAndTheLimit() {
        var items = (0..<150).map { _ in item(ageDays: 0) }
        items.append(item(ageDays: 400, pinned: true))
        let (kept, dropped) = ClipboardStore.trimmed(items, now: now)
        XCTAssertEqual(kept.filter(\.pinned).count, 1)
        XCTAssertEqual(kept.filter { !$0.pinned }.count, ClipboardStore.unpinnedLimit)
        XCTAssertEqual(dropped.count, 50)
    }

    func testTheNewestAreTheOnesKept() {
        let items = (0..<120).map { item(ageDays: Double($0) / 1000) }   // newest first, as stored
        let (kept, _) = ClipboardStore.trimmed(items, now: now)
        XCTAssertEqual(kept.map(\.id), items.prefix(100).map(\.id))
    }
}

final class NowPlayingTests: XCTestCase {
    func testNoTitleMeansNothingPlaying() {
        XCTAssertNil(NowPlayingInfo(json: ["playing": true]))
        XCTAssertNil(NowPlayingInfo(json: ["title": ""]))
    }

    func testHostileValuesAreClamped() throws {
        let info = try XCTUnwrap(NowPlayingInfo(json: [
            "title": String(repeating: "t", count: 5000), "artist": "", "elapsed": -5.0,
            "duration": Double.infinity, "rate": 1e9, "timestamp": Double.nan,
        ]))
        XCTAssertEqual(info.title.count, 300)
        XCTAssertNil(info.artist)
        XCTAssertNil(info.elapsed)
        XCTAssertNil(info.duration)
        XCTAssertNil(info.timestamp)
        XCTAssertEqual(info.rate, 8)
    }

    func testPositionRunsForwardOnlyWhilePlaying() throws {
        let start = Date(timeIntervalSince1970: 1000)
        var info = try XCTUnwrap(NowPlayingInfo(json: [
            "title": "song", "playing": true, "elapsed": 10.0, "duration": 60.0, "rate": 1.0, "timestamp": 1000.0,
        ]))
        XCTAssertEqual(try XCTUnwrap(info.position(at: start.addingTimeInterval(5))), 15, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(info.position(at: start.addingTimeInterval(500))), 60, accuracy: 0.001)   // never past the end
        info.isPlaying = false
        XCTAssertEqual(try XCTUnwrap(info.position(at: start.addingTimeInterval(5))), 10, accuracy: 0.001)
    }

    func testOwnership() throws {
        let info = try XCTUnwrap(NowPlayingInfo(json: ["title": "t", "bundle": "com.apple.WebKit.GPU", "parent": "com.apple.Safari"]))
        XCTAssertTrue(info.belongs(to: "com.apple.Safari"))
        XCTAssertFalse(info.belongs(to: "org.mozilla.firefox"))
    }
}

final class MixerLevelTests: XCTestCase {
    func testSnapsTo100WithinTwoPercent() {
        XCTAssertEqual(MixerModel.level(0.99, snap: true), 1)
        XCTAssertEqual(MixerModel.level(1.015, snap: true), 1)
        XCTAssertEqual(MixerModel.level(0.97, snap: true), 0.97)
    }

    func testShiftTurnsSnappingOff() {
        XCTAssertEqual(MixerModel.level(0.99, snap: false), 0.99)
    }

    func testStaysInRange() {
        XCTAssertEqual(MixerModel.level(-1, snap: true), 0)
        XCTAssertEqual(MixerModel.level(9, snap: false), MixerModel.maxVolume)
    }
}

final class MeterColorTests: XCTestCase {
    private func square(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        color.setFill()
        NSRect(x: 0, y: 0, width: 32, height: 32).fill()
        image.unlockFocus()
        return image
    }

    func testPicksTheIconsHue() {
        let green = square(NSColor(srgbRed: 0.1, green: 0.8, blue: 0.3, alpha: 1)).vividColor
        XCTAssertEqual(green.hueComponent * 360, 137, accuracy: 12)
        let orange = square(NSColor(srgbRed: 0.95, green: 0.5, blue: 0.1, alpha: 1)).vividColor
        XCTAssertEqual(orange.hueComponent * 360, 28, accuracy: 12)
    }

    func testColorlessIconGivesWhite() {
        let gray = square(NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)).vividColor
        XCTAssertEqual(gray.saturationComponent, 0, accuracy: 0.01)
        XCTAssertEqual(gray.brightnessComponent, 1, accuracy: 0.01)
    }
}

final class KeyLayoutTests: XCTestCase {
    func testVFollowsTheKeyboardLayout() {
        // QWERTY: V is key 9. Dvorak: V is where QWERTY has the period, key 47.
        XCTAssertEqual(KeyLayout.code(for: "v", layoutID: "com.apple.keylayout.US"), 9)
        XCTAssertEqual(KeyLayout.code(for: "v", layoutID: "com.apple.keylayout.Dvorak"), 47)
        // "Dvorak - QWERTY ⌘" types like Dvorak but takes shortcuts like QWERTY.
        XCTAssertEqual(KeyLayout.code(for: "v", layoutID: "com.apple.keylayout.DVORAK-QWERTYCMD"), 47)
        XCTAssertEqual(KeyLayout.code(for: "v", command: true, layoutID: "com.apple.keylayout.DVORAK-QWERTYCMD"), 9)
        // AZERTY keeps V in the same place.
        XCTAssertEqual(KeyLayout.code(for: "v", layoutID: "com.apple.keylayout.French"), 9)
        XCTAssertNil(KeyLayout.code(for: "v", layoutID: "no.such.layout"))
    }
}

@MainActor
final class LayoutTests: XCTestCase {
    func testLeftEarGrowsWithPlayingAppsUpToFour() {
        let w = { NotchViewModel.leftEarWidth(icons: $0, notchHeight: 32) }
        XCTAssertEqual(w(1), NotchViewModel.earWidth(notchHeight: 32))
        XCTAssertGreaterThan(w(3), w(1))
        XCTAssertEqual(w(9), w(4))
        XCTAssertEqual(w(0), w(1))
    }

    func testEarsAndOpenWidthFollowTheNotch() {
        let icon = NotchViewModel.earIcon
        XCTAssertEqual(icon(32), 18)                 // the usual notch: what it always was
        XCTAssertEqual(NotchViewModel.earWidth(notchHeight: 32), 34)
        XCTAssertLessThan(icon(24), 18)              // a display with no notch: a 24 pt menu bar
        XCTAssertLessThanOrEqual(icon(24) + 8, 24)   // and it still fits inside it
        XCTAssertGreaterThan(icon(38), 18)
        XCTAssertEqual(icon(10), 14)                 // never too small to read
        XCTAssertEqual(icon(80), 22)                 // or bigger than the menu bar's own icons
        let open = NotchViewModel.openWidth
        XCTAssertEqual(open(185), NotchViewModel.minOpenWidth)
        XCTAssertEqual(open(200), NotchViewModel.minOpenWidth)
        // a wide notch: still 135 pt each side for the tabs and buttons
        XCTAssertGreaterThanOrEqual((open(300) - 2 * NotchViewModel.contentInset - 300) / 2, 135)
    }

    func testShelfGrowsARowAtATimeUpToThree() {
        let h = NotchViewModel.shelfHeight
        XCTAssertEqual(h(0), h(4))            // empty and one full row are the same height
        XCTAssertGreaterThan(h(5), h(4))      // a fifth item starts row two
        XCTAssertGreaterThan(h(9), h(8))
        XCTAssertEqual(h(13), h(12))          // three rows is the most, then it scrolls
        XCTAssertEqual(h(200), h(12))
        // four tiles and the Delete zone fit across the open notch
        let n = CGFloat(NotchViewModel.shelfColumns)
        let row = n * NotchViewModel.shelfTileSize.width + (n - 1) * NotchViewModel.shelfSpacing
        XCTAssertLessThanOrEqual(row + 8 + 110, NotchViewModel.minOpenWidth - 2 * NotchViewModel.contentInset)
    }
}

final class CardSongTests: XCTestCase {
    private func song(_ bundle: String, playing: Bool = true, duration: Double? = 200) -> NowPlayingInfo {
        NowPlayingInfo(title: bundle, artist: nil, album: nil, bundleID: bundle, parentBundleID: nil, isPlaying: playing,
                       elapsed: 0, duration: duration, timestamp: nil, rate: 1)
    }

    func testMusicWithACoverBeatsABrowserVideo() {
        let spotify = song("com.spotify.client"), firefox = song("org.mozilla.firefox", duration: nil)
        let card = NowPlayingMonitor.cardSong([firefox, spotify], pick: "org.mozilla.firefox") { $0 == "com.spotify.client" }
        XCTAssertEqual(card?.bundleID, "com.spotify.client")
    }

    func testPlayingBeatsPaused() {
        let paused = song("com.spotify.client", playing: false), playing = song("com.google.Chrome", duration: nil)
        let card = NowPlayingMonitor.cardSong([paused, playing], pick: "com.spotify.client") { _ in true }
        XCTAssertEqual(card?.bundleID, "com.google.Chrome")
    }

    func testMacOSPickBreaksATie() {
        let a = song("com.apple.Music"), b = song("com.spotify.client")
        XCTAssertEqual(NowPlayingMonitor.cardSong([a, b], pick: "com.apple.Music") { _ in true }?.bundleID, "com.apple.Music")
        XCTAssertEqual(NowPlayingMonitor.cardSong([a, b], pick: "com.spotify.client") { _ in true }?.bundleID, "com.spotify.client")
    }
}

final class HelperLinesTests: XCTestCase {
    private func jpeg() throws -> Data {
        let big = NSImage(size: NSSize(width: 640, height: 640), flipped: false) { r in NSColor.systemPink.setFill(); r.fill(); return true }
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(big.tiffRepresentation)))
        return try XCTUnwrap(rep.representation(using: .jpeg, properties: [:]))
    }

    func testCoversAreDecodedAt160Pixels() throws {
        let small = try XCTUnwrap(Cover.small(try jpeg()))
        let cg = try XCTUnwrap(small.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(max(cg.width, cg.height), 160)
        XCTAssertNil(Cover.small(Data("not an image".utf8)))
    }

    func testALineSplitAcrossPiecesComesOutOnceWithItsCover() throws {
        let art = try jpeg().base64EncodedString()
        let text = #"{"playing":true,"title":"a","bundle":"x.y","apps":[{"bundle":"x.y","title":"a","artID":"1f","art":""# + art + #""}]}"# + "\n" + #"{"playing":false}"# + "\n"
        let bytes = Data(text.utf8), reader = HelperLines()
        var lines: [HelperLines.Line] = []
        for start in stride(from: 0, to: bytes.count, by: 4096) {
            lines += reader.feed(bytes[start..<min(start + 4096, bytes.count)])
        }
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].covers["x.y"]?.id, "1f")
        XCTAssertNil((lines[0].json["apps"] as? [[String: Any]])?.first?["art"])   // the text is dropped once decoded
        XCTAssertEqual(lines[1].json["playing"] as? Bool, false)
        XCTAssertTrue(lines[1].covers.isEmpty)
    }

    func testJunkBetweenLinesIsSkipped() {
        let lines = HelperLines().feed(Data("load\n{\"playing\":true}\n".utf8))
        XCTAssertEqual(lines.count, 1)
    }
}

final class UpdateCheckerTests: XCTestCase {
    func testOnlyPlainVersionNumbersGetThrough() {
        XCTAssertEqual(UpdateChecker.version(fromTag: "v0.6.9"), "0.6.9")
        XCTAssertEqual(UpdateChecker.version(fromTag: "1.0"), "1.0")
        for bad in ["", "v", "latest", "v0.6.9-test1", "0.6.9 <b>", "1", "1.2.3.4.5", "1..2", "v1.2.x", "0.123456.1", "١.٢.٣", "v0.6.9\n"] {
            XCTAssertNil(UpdateChecker.version(fromTag: bad), bad)
        }
    }

    func testNewerIsComparedNumberByNumber() {
        XCTAssertTrue(UpdateChecker.isNewer("0.10.0", than: "0.9.9"))
        XCTAssertTrue(UpdateChecker.isNewer("0.7", than: "0.6.9"))
        XCTAssertTrue(UpdateChecker.isNewer("0.6.9.1", than: "0.6.9"))
        XCTAssertFalse(UpdateChecker.isNewer("0.6.9", than: "0.6.9"))
        XCTAssertFalse(UpdateChecker.isNewer("0.7", than: "0.7.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.6.8", than: "0.6.9"))
    }

    func testOnlyAPlain200WithAVersionCounts() {
        let ok = Data(#"{"tag_name":"v0.7.0","body":"notes","html_url":"https://example.com/elsewhere"}"#.utf8)
        XCTAssertEqual(UpdateChecker.version(inResponse: ok, status: 200), "0.7.0")
        XCTAssertNil(UpdateChecker.version(inResponse: ok, status: 302))
        XCTAssertNil(UpdateChecker.version(inResponse: ok, status: 403))
        XCTAssertNil(UpdateChecker.version(inResponse: nil, status: 200))
        XCTAssertNil(UpdateChecker.version(inResponse: Data("not json".utf8), status: 200))
        XCTAssertNil(UpdateChecker.version(inResponse: Data(#"{"tag_name":7}"#.utf8), status: 200))
        XCTAssertNil(UpdateChecker.version(inResponse: Data(count: UpdateChecker.maxBytes + 1), status: 200))
    }

    /// Nothing may ask on its own: the only caller of checkOnce() is the About window's button.
    func testOnlyTheAboutButtonAsks() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Nxtch")
        var callers: [String] = []
        for file in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.components(separatedBy: "\n") where line.contains("checkOnce()") && !line.contains("func checkOnce()") && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                callers.append("\(file.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertEqual(callers.count, 1, "\(callers)")
        XCTAssertTrue(callers.first?.hasPrefix("About.swift: Button(\"Check for Updates\")") == true, "\(callers)")
    }

    func testTheAddressIsGitHubsApiForThisRepoOnly() {
        XCTAssertEqual(UpdateChecker.endpoint.absoluteString, "https://api.github.com/repos/skyphose/nxtch/releases/latest")
    }
}

final class FullScreenTests: XCTestCase {
    private func display(_ id: String, _ type: Int) -> [String: Any] {
        ["Display Identifier": id, "Current Space": ["type": type]]
    }

    func testOnlyTheNotchsOwnDisplayCounts() {
        let tvIsFull = [display("mac", 0), display("tv", 4)]
        XCTAssertFalse(Screen.showsFullScreen(tvIsFull, display: "mac"))
        XCTAssertTrue(Screen.showsFullScreen([display("mac", 4), display("tv", 0)], display: "mac"))
    }

    func testPeekStartsAtTheEdgeAndEndsBelowTheMenuBar() {
        XCTAssertFalse(NotchController.peeks(already: false, below: 20, barHeight: 32))
        XCTAssertTrue(NotchController.peeks(already: false, below: 0, barHeight: 32))
        XCTAssertTrue(NotchController.peeks(already: true, below: 50, barHeight: 32))
        XCTAssertFalse(NotchController.peeks(already: true, below: 90, barHeight: 32))
    }

    func testSharedSpacesAndOddAnswers() {
        XCTAssertTrue(Screen.showsFullScreen([display("Main", 4)], display: "mac"))
        XCTAssertFalse(Screen.showsFullScreen([], display: "mac"))
        XCTAssertFalse(Screen.showsFullScreen([["Display Identifier": "mac"]], display: "mac"))
        XCTAssertFalse(Screen.showsFullScreen([display("tv", 4)], display: nil))
    }
}

final class FrontAppsTests: XCTestCase {
    func testTheAppAlreadyInFrontCounts() {
        var fronts = FrontApps("passwords")
        XCTAssertEqual(fronts.sinceLastLook(), ["passwords"])
        fronts.activated("safari")   // copied in passwords, then switched, all before the next look
        XCTAssertEqual(fronts.sinceLastLook(), ["passwords", "safari"])
        XCTAssertEqual(fronts.sinceLastLook(), ["safari"])
    }

    func testAnAppInFrontBrieflyCounts() {
        var fronts = FrontApps(nil)
        fronts.activated("passwords"); fronts.activated(nil); fronts.activated("safari")
        XCTAssertEqual(fronts.sinceLastLook(), ["passwords", "safari"])
    }
}
