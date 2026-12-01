import Foundation
import Compression

struct DiffInfo: Codable {
    var file: String
    var version: String
    var cs: Float, ar: Float, od: Float, hp: Float
    var bpm: Double
    var length: Double
    var circles: Int, sliders: Int, spinners: Int
    var stars: Double            // osu!standard rating (mirror value when known, otherwise our estimate)
    var estimated: Bool

    /// osu!droid rating, fitted to real osu!droid values (standard 2.33 / 9.40 / 10.15 shown as 2.96 / 7.35 / 7.72 in the app).
    /// It is a curve through those samples, not the real osu!droid calculator, so treat it as approximate.
    var droidStars: Double { 1.705 * pow(max(stars, 0.01), 0.652) }

    /// Rating shown in the UI according to the "Star rating" option.
    var shown: Double { Settings.shared.string("starMode") == "droid" ? droidStars : stars }
    var audio: String
    var background: String?
    var previewTime: Double
    var modified: Double
}

struct SetInfo: Codable {
    var folder: String
    var title: String, artist: String, titleUnicode: String, artistUnicode: String
    var creator: String, tags: String
    var setID: Int
    var added: Double
    var diffs: [DiffInfo]

    var url: URL { Library.songs.appendingPathComponent(folder, isDirectory: true) }

    func displayTitle(romanized: Bool = Settings.shared.romanized) -> String {
        !romanized && !titleUnicode.isEmpty ? titleUnicode : title
    }

    func displayArtist(romanized: Bool = Settings.shared.romanized) -> String {
        !romanized && !artistUnicode.isEmpty ? artistUnicode : artist
    }

    func fileURL(_ diff: DiffInfo) -> URL { url.appendingPathComponent(diff.file) }
    func audioURL(_ diff: DiffInfo) -> URL { url.appendingPathComponent(diff.audio) }
    func backgroundURL(_ diff: DiffInfo) -> URL? { diff.background.map { url.appendingPathComponent($0) } }

    var maxStars: Double { diffs.map(\.shown).max() ?? 0 }

    // Per-set options
    var isFavorite: Bool {
        get { (UserDefaults.standard.stringArray(forKey: "favorites") ?? []).contains(folder) }
        nonmutating set {
            var all = Set(UserDefaults.standard.stringArray(forKey: "favorites") ?? [])
            if newValue { all.insert(folder) } else { all.remove(folder) }
            UserDefaults.standard.set(Array(all), forKey: "favorites")
        }
    }

    var offset: Int {
        get { UserDefaults.standard.integer(forKey: "offset.\(folder)") }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "offset.\(folder)") }
    }
}

extension Notification.Name {
    static let libraryChanged = Notification.Name("OsuRelaxLibraryChanged")
}

enum Library {
    /// Sets found by the last scan, in no particular order.
    private(set) static var sets: [SetInfo] = []
    private(set) static var loaded = false

    static var songs: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Songs", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var indexFile: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("library-index.json")
    }

    static func clearCache() {
        try? FileManager.default.removeItem(at: indexFile)
        AudioLoader.clearCache()
    }

    /// Rescans in the background and calls `done` on the main thread.
    static func reload(done: (() -> Void)? = nil) {
        Task.detached(priority: .userInitiated) {
            let result = Library.scan()
            await MainActor.run {
                Library.sets = result
                Library.loaded = true
                done?()
            }
        }
    }

    static func ensureLoaded(_ done: @escaping () -> Void) {
        if loaded { done() } else { reload(done: done) }
    }

    static func beatmapURLs() -> [URL] {
        let all = FileManager.default.enumerator(at: songs, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return all.filter { $0.pathExtension.lowercased() == "osu" }
    }

    static func importArchive(_ archive: URL) throws {
        let folder = songs.appendingPathComponent(archive.deletingPathExtension().lastPathComponent, isDirectory: true)
        try Zip.extract(archive, to: folder)
        markChanged()
    }

    /// Forces the next ensureLoaded to rescan, and tells open screens to refresh.
    static func markChanged() {
        DispatchQueue.main.async {
            loaded = false
            NotificationCenter.default.post(name: .libraryChanged, object: nil)
        }
    }

    static func delete(_ set: SetInfo) {
        try? FileManager.default.removeItem(at: set.url)
        sets.removeAll { $0.folder == set.folder }
        try? FileManager.default.removeItem(at: indexFile)
    }

    /// Star ratings fetched from the download mirror, saved next to the beatmaps.
    static func writeStars(folder: String, stars: [String: Double]) {
        let file = songs.appendingPathComponent(folder).appendingPathComponent("odrx-meta.json")
        try? JSONEncoder().encode(stars).write(to: file)
        markChanged()
    }

    private static func scan() -> [SetInfo] {
        let fm = FileManager.default
        let cached: [String: SetInfo] = {
            guard let data = try? Data(contentsOf: indexFile),
                  let list = try? JSONDecoder().decode([SetInfo].self, from: data) else { return [:] }
            return Dictionary(list.map { ($0.folder, $0) }, uniquingKeysWith: { a, _ in a })
        }()

        var result: [SetInfo] = []
        let folders = (try? fm.contentsOfDirectory(at: songs, includingPropertiesForKeys: [.creationDateKey, .isDirectoryKey])) ?? []
        for folder in folders {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            let name = folder.lastPathComponent
            let stars = (try? JSONDecoder().decode([String: Double].self,
                         from: Data(contentsOf: folder.appendingPathComponent("odrx-meta.json")))) ?? [:]
            let files = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.lowercased().hasSuffix(".osu") }
            var diffs: [DiffInfo] = []
            var meta: Beatmap?
            for file in files {
                let url = folder.appendingPathComponent(file)
                let modified = ((try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                if let old = cached[name]?.diffs.first(where: { $0.file == file && $0.modified == modified }) {
                    diffs.append(old)
                    continue
                }
                guard let map = try? Beatmap.load(url) else { continue }
                meta = map
                let known = stars[map.version]
                diffs.append(DiffInfo(
                    file: file, version: map.version, cs: map.cs, ar: map.ar, od: map.od, hp: map.hp,
                    bpm: map.bpm.rounded(), length: map.length,
                    circles: map.objects.filter { !$0.isSlider && !$0.isSpinner }.count,
                    sliders: map.objects.filter(\.isSlider).count, spinners: map.objects.filter(\.isSpinner).count,
                    stars: known ?? map.estimatedStars(), estimated: known == nil,
                    audio: map.audioFile, background: map.background, previewTime: map.previewTime, modified: modified))
            }
            guard !diffs.isEmpty else { continue }
            diffs.sort { $0.shown < $1.shown }
            let created = ((try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()).timeIntervalSince1970
            if let meta {
                result.append(SetInfo(folder: name, title: meta.title, artist: meta.artist,
                                      titleUnicode: meta.titleUnicode, artistUnicode: meta.artistUnicode,
                                      creator: meta.creator, tags: meta.tags, setID: meta.setID,
                                      added: created, diffs: diffs))
            } else if var old = cached[name] {
                old.diffs = diffs
                result.append(old)
            }
        }
        try? JSONEncoder().encode(result).write(to: indexFile)
        return result
    }
}

/// Minimal ZIP reader (stored and deflate entries, no ZIP64 or encryption).
enum Zip {
    struct Failure: LocalizedError {
        let errorDescription: String? = "The archive is damaged or uses an unsupported ZIP feature."
    }

    private static let maxEntrySize = 600 * 1024 * 1024

    static func extract(_ archive: URL, to folder: URL, lenient: Bool = false) throws {
        var extracted = 0
        let data = [UInt8](try Data(contentsOf: archive))
        func u16(_ o: Int) throws -> Int {
            guard o >= 0, o + 2 <= data.count else { throw Failure() }
            return Int(data[o]) | Int(data[o + 1]) << 8
        }
        func u32(_ o: Int) throws -> Int { try u16(o) | u16(o + 2) << 16 }

        guard data.count >= 22 else { throw Failure() }
        var end = data.count - 22
        while end >= 0, try u32(end) != 0x06054b50 { end -= 1 }
        guard end >= 0 else { throw Failure() }

        let count = try u16(end + 10)
        var offset = try u32(end + 16)
        let root = folder.standardizedFileURL.path + "/"

        for _ in 0..<count {
            guard try u32(offset) == 0x02014b50 else { throw Failure() }
            let method = try u16(offset + 10)
            let packed = try u32(offset + 20), size = try u32(offset + 24)
            let nameLength = try u16(offset + 28)
            let skip = try nameLength + u16(offset + 30) + u16(offset + 32)
            let local = try u32(offset + 42)
            guard offset + 46 + nameLength <= data.count else { throw Failure() }
            let nameBytes = data[(offset + 46)..<(offset + 46 + nameLength)]
            // Skins made on Windows often use backslashes in entry names.
            let name = (String(bytes: nameBytes, encoding: .utf8)
                ?? String(bytes: nameBytes, encoding: .isoLatin1) ?? "").replacingOccurrences(of: "\\", with: "/")
            offset += 46 + skip
            if name.isEmpty || name.hasSuffix("/") || name.hasPrefix("__MACOSX/") || name.contains("/.DS_Store") { continue }

            // Reject entries that would escape the destination folder.
            let target = folder.appendingPathComponent(name).standardizedFileURL
            guard target.path.hasPrefix(root), size <= maxEntrySize else {
                if lenient { continue }
                throw Failure()
            }

            let start = try local + 30 + u16(local + 26) + u16(local + 28)
            guard start + packed <= data.count else {
                if lenient { continue }
                throw Failure()
            }
            let input = Array(data[start..<(start + packed)])
            let output: [UInt8]
            if method == 0 {
                output = input
            } else if method == 8 {
                var buffer = [UInt8](repeating: 0, count: size)
                let written = size == 0 ? 0 : compression_decode_buffer(&buffer, size, input, input.count, nil, COMPRESSION_ZLIB)
                guard written == size else {
                    if lenient { continue }
                    throw Failure()
                }
                output = buffer
            } else {
                if lenient { continue }
                throw Failure()
            }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(output).write(to: target)
            extracted += 1
        }
        if lenient && extracted == 0 { throw Failure() }
    }
}
