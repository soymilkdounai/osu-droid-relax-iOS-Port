import Foundation

struct ScoreRecord: Codable {
    var map: String            // "<set folder>/<.osu file>"
    var score: Int
    var accuracy: Double
    var maxCombo: Int
    var mark: String
    var mods: Mods
    var date: Double
    var n300: Int, n100: Int, n50: Int, misses: Int
    var stars: Double? = nil
    var pp: Double? = nil
    var title: String? = nil
    var fullCombo: Bool? = nil
    var replayFile: String? = nil
}

// MARK: - Local Replay Data & Storage

struct ReplayCursor: Codable, Equatable {
    var id: Int
    var x: Float               // playfield-relative: (screenX - sceneW / 2) / fieldScale
    var y: Float               // playfield-relative: (screenY - sceneH / 2) / fieldScale
    var down: Bool
}

struct ReplayFrame: Codable {
    var t: Double              // song time in ms
    var cursors: [ReplayCursor]
}

struct ReplayTap: Codable {
    var t: Double              // song time in ms
    var x: Float
    var y: Float
}

struct ReplayData: Codable {
    var version: Int = 1
    var mapKey: String
    var mods: Mods
    var date: Double
    var frames: [ReplayFrame]
    var taps: [ReplayTap]
}

enum ReplayStore {
    private static var directory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Replays", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func fileURL(for filename: String) -> URL {
        directory.appendingPathComponent(filename)
    }

    static func exists(_ filename: String?) -> Bool {
        guard let filename, !filename.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: fileURL(for: filename).path)
    }

    @discardableResult
    static func save(_ replay: ReplayData) -> String? {
        guard !replay.frames.isEmpty || !replay.taps.isEmpty else { return nil }
        let stamp = Int64(replay.date * 1000)
        let filename = "replay_\(stamp)_\(Int.random(in: 1000...9999)).osrplay"
        let url = fileURL(for: filename)
        guard let raw = try? JSONEncoder().encode(replay) else { return nil }
        let payload = ((try? (raw as NSData).compressed(using: .zlib)) as Data?) ?? raw
        do {
            try payload.write(to: url, options: .atomic)
            return filename
        } catch {
            return nil
        }
    }

    static func load(_ filename: String?) -> ReplayData? {
        guard let filename, !filename.isEmpty else { return nil }
        let url = fileURL(for: filename)
        guard let raw = try? Data(contentsOf: url) else { return nil }
        if let decompressed = (try? (raw as NSData).decompressed(using: .zlib)) as Data?,
           let decoded = try? JSONDecoder().decode(ReplayData.self, from: decompressed) {
            return decoded
        }
        return try? JSONDecoder().decode(ReplayData.self, from: raw)
    }

    static func delete(_ filename: String?) {
        guard let filename, !filename.isEmpty else { return }
        try? FileManager.default.removeItem(at: fileURL(for: filename))
    }
}

/// Local score history (best 30 per beatmap difficulty) + persistent per-map peak PP cache.
enum ScoreStore {
    private static var supportDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var file: URL {
        supportDir.appendingPathComponent("scores.json")
    }

    private static var peakFile: URL {
        supportDir.appendingPathComponent("bp_peaks.json")
    }

    private static var all: [ScoreRecord] = {
        (try? JSONDecoder().decode([ScoreRecord].self, from: Data(contentsOf: file))) ?? []
    }()

    /// Stores each beatmap's all-time highest-PP record so deleting score rows/replays never lowers total PP.
    private static var peaks: [String: ScoreRecord] = {
        var loaded = (try? JSONDecoder().decode([String: ScoreRecord].self, from: Data(contentsOf: peakFile))) ?? [:]
        var changed = false
        for r in all {
            if isBetterPP(r, than: loaded[r.map]) {
                loaded[r.map] = r
                changed = true
            }
        }
        if changed {
            try? JSONEncoder().encode(loaded).write(to: peakFile)
        }
        return loaded
    }()

    private static func isBetterPP(_ candidate: ScoreRecord, than existing: ScoreRecord?) -> Bool {
        guard let existing else { return true }
        let newPP = Profile.performance(candidate)
        let oldPP = Profile.performance(existing)
        if abs(newPP - oldPP) > 1e-6 { return newPP > oldPP }
        return candidate.score > existing.score
    }

    private static func saveAll() {
        try? JSONEncoder().encode(all).write(to: file)
    }

    private static func savePeaks() {
        try? JSONEncoder().encode(peaks).write(to: peakFile)
    }

    static var count: Int { max(all.count, peaks.count) }
    static var allRecords: [ScoreRecord] { all }

    /// Highest-scoring record of each beatmap difficulty.
    static func bestPerMap() -> [ScoreRecord] {
        var best: [String: ScoreRecord] = [:]
        for r in all where r.score > (best[r.map]?.score ?? -1) { best[r.map] = r }
        return Array(best.values)
    }

    /// Highest-PP record of each beatmap difficulty (including preserved peaks), sorted strongest first (BP order).
    static func bestByPPPerMap() -> [ScoreRecord] {
        var best = peaks
        for r in all where isBetterPP(r, than: best[r.map]) {
            best[r.map] = r
        }
        return best.values
            .sorted { a, b in
                let pa = Profile.performance(a), pb = Profile.performance(b)
                if abs(pa - pb) > 1e-6 { return pa > pb }
                return a.score > b.score
            }
    }

    static func scores(for map: String) -> [ScoreRecord] {
        all.filter { $0.map == map }.sorted { $0.score > $1.score }
    }

    /// Scores for a single difficulty ordered by PP descending (then score descending).
    static func scoresByPP(for map: String) -> [ScoreRecord] {
        all.filter { $0.map == map }.sorted { a, b in
            let pa = Profile.performance(a), pb = Profile.performance(b)
            if abs(pa - pb) > 1e-6 { return pa > pb }
            return a.score > b.score
        }
    }

    /// Returns true when this is the best score so far on the map.
    @discardableResult
    static func add(_ record: ScoreRecord) -> Bool {
        let best = scores(for: record.map).first?.score ?? 0
        all.append(record)
        if isBetterPP(record, than: peaks[record.map]) {
            peaks[record.map] = record
            savePeaks()
        }
        let mine = scores(for: record.map)
        if mine.count > 30 {
            var keep = Set(mine.prefix(30).map(\.date))
            if let bestPP = mine.max(by: { Profile.performance($0) < Profile.performance($1) }) {
                keep.insert(bestPP.date)
            }
            let evicted = all.filter { $0.map == record.map && !keep.contains($0.date) }
            for e in evicted { ReplayStore.delete(e.replayFile) }
            all.removeAll { $0.map == record.map && !keep.contains($0.date) }
        }
        saveAll()
        return record.score > best
    }

    /// Deletes a local score row and its replay file.
    /// When `keepPeak` is true (default), the beatmap's historical peak PP record is retained for total PP & BP calculation.
    static func delete(_ record: ScoreRecord, keepPeak: Bool = true) {
        if let idx = all.firstIndex(where: {
            $0.map == record.map &&
            abs($0.date - record.date) < 0.001 &&
            $0.score == record.score
        }) {
            let removed = all.remove(at: idx)
            ReplayStore.delete(removed.replayFile)
            saveAll()
        } else {
            ReplayStore.delete(record.replayFile)
        }

        if !keepPeak {
            peaks.removeValue(forKey: record.map)
            for r in all where r.map == record.map && isBetterPP(r, than: peaks[record.map]) {
                peaks[record.map] = r
            }
            savePeaks()
        }
        NotificationCenter.default.post(name: .scoresChanged, object: nil)
    }

    static func clear() {
        for r in all { ReplayStore.delete(r.replayFile) }
        for r in peaks.values { ReplayStore.delete(r.replayFile) }
        all = []
        peaks = [:]
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: peakFile)
        NotificationCenter.default.post(name: .scoresChanged, object: nil)
    }
}

extension Notification.Name {
    static let scoresChanged = Notification.Name("scoresChanged")
}
