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

    /// Folder of the active skin (handles archives that wrap everything in one extra folder).
    static var activeURL: URL? {
        let name = Settings.shared.string("skinPath")
        guard !name.isEmpty else { return nil }
        let top = directory.appendingPathComponent(name, isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: top.path) else { return nil }
        if fm.fileExists(atPath: top.appendingPathComponent("skin.ini").path) { return top }
        let inner = (try? fm.contentsOfDirectory(at: top, includingPropertiesForKeys: nil)) ?? []
        return inner.first { fm.fileExists(atPath: $0.appendingPathComponent("skin.ini").path) } ?? top
    }

    static func importArchive(_ archive: URL) throws -> String {
        let name = archive.deletingPathExtension().lastPathComponent
        try Zip.extract(archive, to: directory.appendingPathComponent(name, isDirectory: true))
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
        if let url = activeURL?.appendingPathComponent("skin.ini"),
           let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) {
            for raw in text.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard let colon = line.firstIndex(of: ":") else { continue }
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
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
        Assets.resetCache()
        Sounds.shared.reset()
    }
}
