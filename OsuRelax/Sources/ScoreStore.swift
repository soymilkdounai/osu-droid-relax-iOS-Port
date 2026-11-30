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

    /// Highest-scoring record of each beatmap difficulty.
    static func bestPerMap() -> [ScoreRecord] {
        var best: [String: ScoreRecord] = [:]
        for r in all where r.score > (best[r.map]?.score ?? -1) { best[r.map] = r }
        return Array(best.values)
    }

    static func scores(for map: String) -> [ScoreRecord] {
        all.filter { $0.map == map }.sorted { $0.score > $1.score }
    }

    /// Returns true when this is the best score so far on the map.
    @discardableResult
    static func add(_ record: ScoreRecord) -> Bool {
        let best = scores(for: record.map).first?.score ?? 0
        all.append(record)
        let mine = scores(for: record.map)
        if mine.count > 30 { let keep = Set(mine.prefix(30).map(\.date)); all.removeAll { $0.map == record.map && !keep.contains($0.date) } }
        try? JSONEncoder().encode(all).write(to: file)
        return record.score > best
    }

    static func clear() {
        all = []
        try? FileManager.default.removeItem(at: file)
    }
}
