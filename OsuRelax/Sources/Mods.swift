import Foundation

enum ModKind: String, CaseIterable {
    case relax, auto, noFail, easy, hardRock, hidden, doubleTime, nightCore, halfTime, suddenDeath, perfect

    var title: String {
        switch self {
        case .relax: return "Relax"
        case .auto: return "Autoplay"
        case .noFail: return "No Fail"
        case .easy: return "Easy"
        case .hardRock: return "Hard Rock"
        case .hidden: return "Hidden"
        case .doubleTime: return "Double Time"
        case .nightCore: return "Nightcore"
        case .halfTime: return "Half Time"
        case .suddenDeath: return "Sudden Death"
        case .perfect: return "Perfect"
        }
    }

    var acronym: String {
        switch self {
        case .relax: return "RX"
        case .auto: return "AT"
        case .noFail: return "NF"
        case .easy: return "EZ"
        case .hardRock: return "HR"
        case .hidden: return "HD"
        case .doubleTime: return "DT"
        case .nightCore: return "NC"
        case .halfTime: return "HT"
        case .suddenDeath: return "SD"
        case .perfect: return "PF"
        }
    }

    var icon: String {
        switch self {
        case .relax: return "selection-mod-relax"
        case .auto: return "selection-mod-autoplay"
        case .noFail: return "selection-mod-nofail"
        case .easy: return "selection-mod-easy"
        case .hardRock: return "selection-mod-hardrock"
        case .hidden: return "selection-mod-hidden"
        case .doubleTime: return "selection-mod-doubletime"
        case .nightCore: return "selection-mod-nightcore"
        case .halfTime: return "selection-mod-halftime"
        case .suddenDeath: return "selection-mod-suddendeath"
        case .perfect: return "selection-mod-perfect"
        }
    }

    /// Score multiplier. Relax and Autoplay deliberately do not change the score.
    var multiplier: Double {
        switch self {
        case .noFail, .easy: return 0.5
        case .halfTime: return 0.3
        case .hardRock, .hidden: return 1.06
        case .doubleTime, .nightCore: return 1.12
        case .relax, .auto, .suddenDeath, .perfect: return 1
        }
    }
}

struct Mods: Codable, Equatable {
    var active: Set<String> = [ModKind.relax.rawValue]

    func has(_ kind: ModKind) -> Bool { active.contains(kind.rawValue) }

    /// Mods that cannot be combined with the given one.
    private static func conflicts(_ kind: ModKind) -> [ModKind] {
        switch kind {
        case .easy: return [.hardRock]
        case .hardRock: return [.easy]
        case .doubleTime: return [.halfTime, .nightCore]
        case .nightCore: return [.halfTime, .doubleTime]
        case .halfTime: return [.doubleTime, .nightCore]
        case .suddenDeath: return [.perfect, .noFail]
        case .perfect: return [.suddenDeath, .noFail]
        case .noFail: return [.suddenDeath, .perfect]
        case .auto, .relax, .hidden: return []
        }
    }

    mutating func toggle(_ kind: ModKind) {
        if has(kind) {
            active.remove(kind.rawValue)
        } else {
            active.insert(kind.rawValue)
            Self.conflicts(kind).forEach { active.remove($0.rawValue) }
        }
    }

    var rate: Double {
        if has(.doubleTime) || has(.nightCore) { return 1.5 }
        if has(.halfTime) { return 0.75 }
        return 1
    }

    var multiplier: Double { ModKind.allCases.filter(has).reduce(1) { $0 * $1.multiplier } }

    /// Relax logic also drives Autoplay.
    var relaxLike: Bool { has(.relax) || has(.auto) }

    var list: [ModKind] { ModKind.allCases.filter(has) }

    // Remembered selection
    static var saved: Mods {
        get {
            guard let data = UserDefaults.standard.data(forKey: "mods"),
                  let mods = try? JSONDecoder().decode(Mods.self, from: data) else { return Mods() }
            return mods
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "mods")
        }
    }
}

struct Difficulty {
    var cs: Float, ar: Float, od: Float, hp: Float

    init(map: Beatmap, mods: Mods) {
        cs = map.cs; ar = map.ar; od = map.od; hp = map.hp
        if mods.has(.easy) { cs *= 0.5; ar *= 0.5; od *= 0.5; hp *= 0.5 }
        if mods.has(.hardRock) {
            cs = min(10, cs * 1.3)
            ar = min(10, ar * 1.4)
            od = min(10, od * 1.4)
            hp = min(10, hp * 1.4)
        }
    }

    /// Milliseconds an object is visible before its hit time.
    var preempt: Double {
        let a = Double(ar)
        return a < 5 ? 1200 + 600 * (5 - a) / 5 : 1200 - 750 * (a - 5) / 5
    }
}
