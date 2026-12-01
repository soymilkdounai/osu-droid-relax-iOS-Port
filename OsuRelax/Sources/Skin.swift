import UIKit

/// Skins live in Documents/Skins/<name>. Anything missing from a skin falls back to the built-in art.
enum Skin {
    static var directory: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Skins", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func list() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted()
    }

    private static var activeCache: (name: String, url: URL?)?

    /// Folder of the active skin. Archives often wrap everything in extra folders, and skin.ini may be spelled in any case.
    static var activeURL: URL? {
        let name = Settings.shared.string("skinPath")
        guard !name.isEmpty else { return nil }
        if let activeCache, activeCache.name == name { return activeCache.url }
        let top = directory.appendingPathComponent(name, isDirectory: true)
        var result: URL?
        if FileManager.default.fileExists(atPath: top.path) {
            result = findRoot(top, depth: 0) ?? top
        }
        activeCache = (name, result)
        return result
    }

    private static func findRoot(_ folder: URL, depth: Int) -> URL? {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        if items.contains(where: { $0.lastPathComponent.lowercased() == "skin.ini" }) { return folder }
        guard depth < 3 else { return nil }
        for item in items where (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if item.lastPathComponent == "__MACOSX" { continue }
            if let found = findRoot(item, depth: depth + 1) { return found }
        }
        return nil
    }

    /// Every file under `folder`, keyed by lower-cased relative path with "/" separators, so lookups ignore case.
    private static var indexes: [String: [String: URL]] = [:]

    static func index(of folder: URL, fresh: Bool = false) -> [String: URL] {
        if !fresh, let known = indexes[folder.path] { return known }
        var result: [String: URL] = [:]
        let base = folder.standardizedFileURL.path + "/"
        if let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) {
            for case let url as URL in walker {
                let path = url.standardizedFileURL.path
                guard path.hasPrefix(base) else { continue }
                result[String(path.dropFirst(base.count)).lowercased()] = url
            }
        }
        if !fresh { indexes[folder.path] = result }
        return result
    }

    /// Finds `name` plus one of the extensions, ignoring case and a leading "./" or backslashes.
    static func find(_ name: String, extensions: [String], in folder: URL) -> URL? {
        let table = index(of: folder)
        let clean = name.replacingOccurrences(of: "\\", with: "/").lowercased()
        for ext in extensions {
            if let url = table[clean + ext] { return url }
        }
        return nil
    }

    static func importArchive(_ archive: URL) throws -> String {
        let name = archive.deletingPathExtension().lastPathComponent
        let target = directory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.removeItem(at: target)   // re-importing replaces the old copy
        try Zip.extract(archive, to: target, lenient: true)
        invalidate()
        return name
    }

    static func delete(_ name: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        if Settings.shared.string("skinPath") == name { Settings.shared.set("", "skinPath") }
    }

    // MARK: skin.ini

    struct Config {
        var comboColors: [UIColor] = []
        var hitCirclePrefix = "default"
        var scorePrefix = "score"
        var sliderBorder: UIColor?
        var sliderTrack: UIColor?
    }

    private static var cached: (name: String, config: Config)?

    static var config: Config {
        let name = Settings.shared.string("skinPath")
        if let cached, cached.name == name { return cached.config }
        var config = Config()
        if let root = activeURL, let url = find("skin", extensions: [".ini"], in: root),
           let data = try? Data(contentsOf: url),
           let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
                ?? String(data: data, encoding: .isoLatin1) {
            for raw in text.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("//") { continue }
                guard let colon = line.firstIndex(of: ":") else { continue }
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                var value = String(line[line.index(after: colon)...])
                if let comment = value.range(of: "//") { value = String(value[..<comment.lowerBound]) }
                value = value.trimmingCharacters(in: .whitespaces)
                if key.hasPrefix("combo"), let rgb = Optional(value.split(separator: ",").compactMap {
                    Double($0.trimmingCharacters(in: .whitespaces))
                }), rgb.count >= 3 {
                    config.comboColors.append(UIColor(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255, alpha: 1))
                } else if key == "sliderborder" || key == "slidertrackoverride", let rgb = Optional(value.split(separator: ",").compactMap {
                    Double($0.trimmingCharacters(in: .whitespaces))
                }), rgb.count >= 3 {
                    let c = UIColor(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255, alpha: 1)
                    if key == "sliderborder" { config.sliderBorder = c } else { config.sliderTrack = c }
                } else if key == "hitcircleprefix" {
                    config.hitCirclePrefix = value.replacingOccurrences(of: "\\", with: "/")
                } else if key == "scoreprefix" {
                    config.scorePrefix = value.replacingOccurrences(of: "\\", with: "/")
                }
            }
        }
        cached = (name, config)
        return config
    }

    static func invalidate() {
        cached = nil
        activeCache = nil
        indexes.removeAll()
        Assets.resetCache()
        Sounds.shared.reset()
    }
}
