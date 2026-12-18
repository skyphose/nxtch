import AppKit
import ImageIO
import os

// Reading what the now-playing helper prints: lines of JSON, some carrying a cover.

/// A song's cover, at the size nxtch draws it, with its most vivid color for the meter.
struct Cover {
    let id: String
    let image: NSImage
    let tint: NSColor

    /// Decoded at 160 pixels. Covers come at 300 to 640 pixels and more, about 1.6 MB each once
    /// decoded, while the largest one nxtch draws is 52 points (104 pixels on a Retina screen).
    /// Decoding small also keeps the meter color pick and every redraw cheap.
    static func small(_ data: Data) -> NSImage? {
        let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

/// Turns the helper's output into parsed lines, off the main thread: splits it at line ends,
/// parses the JSON, and decodes any cover a line carries. One per helper process, used only from
/// its pipe's queue.
final class HelperLines {
    struct Line { let json: [String: Any]; let covers: [String: Cover] }

    private var buffer = Data()
    /// How far into `buffer` has been searched for a line end, so a cover line that arrives in
    /// many pieces isn't rescanned from its start each time.
    private var scanned = 0

    func feed(_ data: Data) -> [Line] {
        buffer.append(data)
        // A line is a few hundred bytes, or a few hundred KB when it carries a cover.
        if buffer.count > 16 << 20 { buffer.removeAll(); scanned = 0 }
        var lines: [Line] = []
        while let nl = buffer[(buffer.startIndex + scanned)...].firstIndex(of: 0x0A) {
            if let json = try? JSONSerialization.jsonObject(with: buffer[buffer.startIndex..<nl]) as? [String: Any] {
                lines.append(Self.line(json))
            }
            buffer.removeSubrange(buffer.startIndex...nl)
            scanned = 0
        }
        scanned = buffer.count
        return lines
    }

    /// Decodes each app's cover ("art", base64) and takes the text out of the line: it's only
    /// needed once, and it's the bulk of the line.
    static func line(_ json: [String: Any]) -> Line {
        var json = json
        var covers: [String: Cover] = [:]
        func take(_ e: inout [String: Any]) {
            guard let b64 = e.removeValue(forKey: "art") as? String, b64.count < 12 << 20,
                  let bundle = e["bundle"] as? String, let id = e["artID"] as? String, id.count <= 32,
                  let data = Data(base64Encoded: b64), let image = Cover.small(data) else { return }
            covers[bundle] = Cover(id: id, image: image, tint: image.vividColor)
            Log.audio.notice("cover in: \(bundle, privacy: .public) \(data.count, privacy: .public) bytes")
        }
        if var apps = json["apps"] as? [[String: Any]] {
            for i in apps.indices { take(&apps[i]) }
            json["apps"] = apps
        } else {
            take(&json)
        }
        return Line(json: json, covers: covers)
    }
}
