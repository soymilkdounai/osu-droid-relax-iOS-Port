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

/// Local score history, best 30 per beatmap difficulty.
enum ScoreStore {
    private static var file: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("scores.json")
    }

    private static var all: [ScoreRecord] = {
        (try? JSONDecoder().decode([ScoreRecord].self, from: Data(contentsOf: file))) ?? []
    }()

    static var count: Int { all.count }
    static var allRecords: [ScoreRecord] { all }

    /// Highest-scoring record of each beatmap difficulty.
    static func bestPerMap() -> [ScoreRecord] {
        var best: [String: ScoreRecord] = [:]
        for r in all where r.score > (best[r.map]?.score ?? -1) { best[r.map] = r }
        return Array(best.values)
    }

    /// Highest-PP record of each beatmap difficulty, sorted strongest first (BP order).
    static func bestByPPPerMap() -> [ScoreRecord] {
        var best: [String: (record: ScoreRecord, pp: Double)] = [:]
        for r in all {
            let value = Profile.performance(r)
            if let existing = best[r.map] {
                if value > existing.pp || (abs(value - existing.pp) < 1e-6 && r.score > existing.record.score) {
                    best[r.map] = (r, value)
                }
            } else {
                best[r.map] = (r, value)
            }
        }
        return best.values
            .sorted { a, b in
                if abs(a.pp - b.pp) > 1e-6 { return a.pp > b.pp }
                return a.record.score > b.record.score
            }
            .map(\.record)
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
        let mine = scores(for: record.map)
        if mine.count > 30 {
            var keep = Set(mine.prefix(30).map(\.date))
            // Never evict the map's highest-PP play even if its raw score was lower.
            if let bestPP = mine.max(by: { Profile.performance($0) < Profile.performance($1) }) {
                keep.insert(bestPP.date)
            }
            let evicted = all.filter { $0.map == record.map && !keep.contains($0.date) }
            for e in evicted { ReplayStore.delete(e.replayFile) }
            all.removeAll { $0.map == record.map && !keep.contains($0.date) }
        }
        try? JSONEncoder().encode(all).write(to: file)
        return record.score > best
    }

    static func clear() {
        for r in all { ReplayStore.delete(r.replayFile) }
        all = []
        try? FileManager.default.removeItem(at: file)
    }
}
