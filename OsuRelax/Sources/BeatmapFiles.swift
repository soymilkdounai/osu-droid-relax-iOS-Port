import UIKit
import ImageIO

/// Finds and loads the files a beatmap refers to (background, audio), tolerating the usual mapper quirks:
/// different letter case, Windows backslashes, quotes, a wrong extension, or a background that is simply missing.
enum BeatmapFiles {
    static let imageExtensions = ["jpg", "jpeg", "png", "bmp", "gif", "webp", "heic", "tif", "tiff"]
    static let audioExtensions = ["mp3", "ogg", "wav", "m4a", "aac", "flac"]

    private static func clean(_ name: String) -> String {
        var n = name.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        n = n.replacingOccurrences(of: "\\", with: "/")
        while n.hasPrefix("./") { n.removeFirst(2) }
        return n
    }

    /// Resolves `name` inside `folder`: exact, then case-insensitive, then the same name with another extension.
    static func resolve(_ name: String, in folder: URL, extensions: [String]) -> URL? {
        let wanted = clean(name)
        guard !wanted.isEmpty else { return nil }
        let fm = FileManager.default
        let exact = folder.appendingPathComponent(wanted)
        if fm.fileExists(atPath: exact.path) { return exact }

        let table = Skin.index(of: folder, fresh: true)
        let lower = wanted.lowercased()
        if let hit = table[lower] { return hit }
        let stem = (lower as NSString).deletingPathExtension
        for ext in extensions {
            if let hit = table["\(stem).\(ext)"] { return hit }
        }
        // Last resort: same file name anywhere in a sub folder.
        let leaf = (lower as NSString).lastPathComponent
        return table.first { $0.key.hasSuffix("/" + leaf) }?.value
    }

    static func audio(_ name: String, in folder: URL) -> URL? {
        resolve(name, in: folder, extensions: audioExtensions)
    }

    /// The background named by the beatmap. If that file is missing, the largest picture in the folder stands in.
    static func background(_ name: String?, in folder: URL) -> URL? {
        if let name, let url = resolve(name, in: folder, extensions: imageExtensions) { return url }
        let keys: [URLResourceKey] = [.fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        let pictures = files.filter { imageExtensions.contains($0.pathExtension.lowercased()) }
        return pictures.max {
            ((try? $0.resourceValues(forKeys: Set(keys)).fileSize) ?? 0) < ((try? $1.resourceValues(forKeys: Set(keys)).fileSize) ?? 0)
        }
    }

    /// Decodes a picture with ImageIO, capped at 2048 px and with its orientation applied (saves memory on huge backgrounds).
    static func image(at url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return UIImage(contentsOfFile: url.path) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) { return UIImage(cgImage: cg) }
        return UIImage(contentsOfFile: url.path)
    }

    /// Pulls the picture name out of an [Events] line: `0,0,"bg.jpg",0,0` or a storyboard `Sprite,Background,Centre,"bg.jpg",320,240`.
    static func backgroundName(fromEventLine line: String) -> String? {
        let isBackground = line.hasPrefix("0,") || line.lowercased().hasPrefix("background,")
            || (line.hasPrefix("Sprite,") && line.lowercased().hasPrefix("sprite,background,"))
        guard isBackground else { return nil }
        if let open = line.firstIndex(of: "\""), let close = line.lastIndex(of: "\""), open < close {
            return String(line[line.index(after: open)..<close])
        }
        let parts = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.count >= 3 ? parts[2] : nil
    }
}
