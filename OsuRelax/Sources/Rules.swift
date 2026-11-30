import Foundation

/// Port of DroidHitWindow.kt (milliseconds).
struct HitWindow {
    let od: Double
    var great: Double { 75 + 5 * (5 - od) }
    var ok: Double { 150 + 10 * (5 - od) }
    var meh: Double { 250 + 10 * (5 - od) }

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

/// Score, combo and accuracy, following StatisticV2.java (score v1).
struct Score {
    let difficultyMultiplier: Float
    let modMultiplier: Float
    private(set) var total = 0
    private(set) var combo = 0
    private(set) var maxCombo = 0
    private(set) var n300 = 0, n100 = 0, n50 = 0, misses = 0

    init(difficulty: Difficulty, mods: Mods) {
        difficultyMultiplier = 1 + min(difficulty.od, 10) / 10 + min(difficulty.hp, 10) / 10
            + (min(difficulty.cs, 17.62) - 3) / 4
        modMultiplier = Float(mods.multiplier)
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
            return
        }
        add(result, scaled: true)
        if addsCombo { increment() }
    }

    /// Slider head, tick and repeat points (flat value, adds combo).
    mutating func sliderPoint(_ value: Int) {
        add(value, scaled: false)
        increment()
    }

    mutating func bonus(_ value: Int) { total += value }

    mutating func breakCombo() { combo = 0 }

    private mutating func increment() {
        combo += 1
        maxCombo = max(maxCombo, combo)
    }

    private mutating func add(_ value: Int, scaled: Bool) {
        let bonus = scaled ? Int(Float(value * combo) * difficultyMultiplier * modMultiplier / 25) : 0
        if value + bonus > 0 { total += value + bonus }
    }
}

/// Health bar: drains while playing, refills on hits.
struct Health {
    var value = 1.0
    private let drainPerSecond: Double
    private let missLoss: Double

    init(hp: Float) {
        drainPerSecond = 0.010 + 0.003 * Double(hp)
        missLoss = 0.04 + 0.008 * Double(hp)
    }

    mutating func drain(ms: Double) { value = max(0, value - drainPerSecond * ms / 1000) }
    mutating func add(_ amount: Double) { value = min(1, max(0, value + amount)) }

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
