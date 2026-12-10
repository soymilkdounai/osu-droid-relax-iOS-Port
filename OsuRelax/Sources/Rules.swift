import Foundation

/// Port of DroidHitWindow.kt and PreciseDroidHitWindow.kt (milliseconds).
struct HitWindow {
    let od: Double
    let precise: Bool

    init(od: Double, precise: Bool = false) {
        self.od = od
        self.precise = precise
    }

    var great: Double { precise ? max(10, 55 + 6 * (5 - od)) : max(10, 75 + 5 * (5 - od)) }
    var ok: Double { precise ? max(20, 120 + 8 * (5 - od)) : max(20, 150 + 10 * (5 - od)) }
    var meh: Double { precise ? max(30, 180 + 10 * (5 - od)) : max(30, 250 + 10 * (5 - od)) }

    func result(for offset: Double) -> Int {
        let e = abs(offset)
        return e <= great ? 300 : e <= ok ? 100 : e <= meh ? 50 : 0
    }
}

/// Port of CircleSizeCalculator.droidCSToDroidScale.
func droidScale(cs: Float) -> Float {
    let standardCS = cs - 6.855634
    return max(0.001, (1 - 0.7 * (standardCS - 5) / 5) / 2 * 1.00041)
}

/// Score, combo and accuracy, supporting Score V1 (StatisticV2.java) and Score V2 (1,000,000 cap).
struct Score {
    let difficultyMultiplier: Float
    let modMultiplier: Float
    let scoreV2: Bool
    private let v2MaxCombo: Double
    private var v2ComboAccum = 0.0
    private var v2BonusTotal = 0

    private(set) var total = 0
    private(set) var combo = 0
    private(set) var maxCombo = 0
    private(set) var n300 = 0, n100 = 0, n50 = 0, misses = 0

    init(difficulty: Difficulty, mods: Mods, maxCombo: Int = 1,
         baseDifficulty: (cs: Float, ar: Float, od: Float, hp: Float)? = nil) {
        difficultyMultiplier = 1 + min(difficulty.od, 10) / 10 + min(difficulty.hp, 10) / 10
            + (min(difficulty.cs, 17.62) - 3) / 4
        modMultiplier = Float(mods.scoreMultiplier(baseDifficulty: baseDifficulty))
        scoreV2 = mods.has(.scoreV2)
        let mc = max(1, maxCombo)
        // Sum of 1..mc used for Score V2 combo portion weighting.
        v2MaxCombo = Double(mc * (mc + 1)) / 2.0
    }

    var notesJudged: Int { n300 + n100 + n50 + misses }

    var accuracy: Double {
        let n = notesJudged
        return n == 0 ? 1 : Double(n300 * 6 + n100 * 2 + n50) / Double(6 * n)
    }

    /// Port of StatisticV2.getMark.
    func mark(hiddenLike: Bool) -> String {
        let n = Float(max(1, notesJudged))
        if n100 == 0 && n50 == 0 && misses == 0 { return hiddenLike ? "XH" : "X" }
        let r300 = Float(n300) / n, r50 = Float(n50) / n
        if r300 > 0.9 && misses == 0 && r50 < 0.01 { return hiddenLike ? "SH" : "S" }
        if r300 > 0.8 && misses == 0 || r300 > 0.9 { return "A" }
        if r300 > 0.7 && misses == 0 || r300 > 0.8 { return "B" }
        if r300 > 0.6 { return "C" }
        return "D"
    }

    /// A judged circle, slider or spinner. Sliders pass addsCombo: false because their points already counted.
    mutating func judge(_ result: Int, addsCombo: Bool = true) {
        switch result {
        case 300: n300 += 1
        case 100: n100 += 1
        case 50: n50 += 1
        default:
            misses += 1
            if addsCombo { breakCombo() }
            if scoreV2 { recomputeV2() }
            return
        }
        if !scoreV2 {
            add(result, scaled: true)
        }
        if addsCombo {
            increment()
            if scoreV2 {
                let weight = result == 300 ? 1.0 : result == 100 ? (1.0 / 3.0) : (1.0 / 6.0)
                v2ComboAccum += Double(combo) * weight
            }
        }
        if scoreV2 { recomputeV2() }
    }

    /// Slider head, tick and repeat points (flat value, adds combo).
    mutating func sliderPoint(_ value: Int) {
        if !scoreV2 { add(value, scaled: false) }
        increment()
        if scoreV2 {
            v2ComboAccum += Double(combo)
            recomputeV2()
        }
    }

    mutating func bonus(_ value: Int) {
        if scoreV2 {
            v2BonusTotal += value
            recomputeV2()
        } else {
            total += value
        }
    }

    mutating func breakCombo() { combo = 0 }

    private mutating func increment() {
        combo += 1
        maxCombo = max(maxCombo, combo)
    }

    private mutating func add(_ value: Int, scaled: Bool) {
        let bonus = scaled ? Int(Float(value * combo) * difficultyMultiplier * modMultiplier / 25) : 0
        if value + bonus > 0 { total += value + bonus }
    }

    private mutating func recomputeV2() {
        let comboPortion = 700_000.0 * min(1.0, v2ComboAccum / max(1.0, v2MaxCombo))
        let accPortion = 300_000.0 * pow(accuracy, 10.0) * min(1.0, Double(notesJudged) / max(1.0, sqrt(v2MaxCombo)))
        let raw = (comboPortion + accPortion) * Double(modMultiplier) + Double(v2BonusTotal)
        total = max(0, Int(raw.rounded()))
    }
}

/// Health bar: drains while playing, refills on hits. Easy mod grants 2 extra lives (3 lives total).
struct Health {
    var value = 1.0
    private(set) var extraLives: Int
    private let drainPerSecond: Double
    private let missLoss: Double

    init(hp: Float, extraLives: Int = 0) {
        self.extraLives = max(0, extraLives)
        drainPerSecond = 0.010 + 0.003 * Double(hp)
        missLoss = 0.04 + 0.008 * Double(hp)
    }

    mutating func drain(ms: Double) { value = max(0, value - drainPerSecond * ms / 1000) }
    mutating func add(_ amount: Double) { value = min(1, max(0, value + amount)) }

    /// Consumes an Easy-mod extra life and refills health if available.
    mutating func tryRevive() -> Bool {
        guard extraLives > 0 else { return false }
        extraLives -= 1
        value = 1.0
        return true
    }

    mutating func judge(_ result: Int) {
        switch result {
        case 300: add(0.045)
        case 100: add(0.02)
        case 50: add(0.008)
        default: add(-missLoss)
        }
    }

    mutating func sliderPoint(hit: Bool, value points: Int) {
        if hit { add(points >= 30 ? 0.02 : 0.01) } else { add(points >= 30 ? -0.03 : -0.02) }
    }
}
