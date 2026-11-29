import Foundation

/// Port of DroidHitWindow.kt (milliseconds).
struct HitWindow {
    let od: Double
    var great: Double { 75 + 5 * (5 - od) }
    var ok: Double { 150 + 10 * (5 - od) }
    var meh: Double { 250 + 10 * (5 - od) }
    static let miss: Double = 400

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
    private(set) var total = 0
    private(set) var combo = 0
    private(set) var maxCombo = 0
    private(set) var n300 = 0, n100 = 0, n50 = 0, misses = 0

    init(map: Beatmap) {
        difficultyMultiplier = 1 + min(map.od, 10) / 10 + min(map.hp, 10) / 10 + (min(map.cs, 17.62) - 3) / 4
    }

    var accuracy: Double {
        let n = n300 + n100 + n50 + misses
        return n == 0 ? 1 : Double(n300 * 6 + n100 * 2 + n50) / Double(6 * n)
    }

    /// A judged circle, slider or spinner.
    /// Sliders pass addsCombo: false because their points already counted.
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

    mutating func breakCombo() { combo = 0 }

    private mutating func increment() {
        combo += 1
        maxCombo = max(maxCombo, combo)
    }

    private mutating func add(_ value: Int, scaled: Bool) {
        let bonus = scaled ? Int(Float(value * combo) * difficultyMultiplier / 25) : 0
        if value + bonus > 0 { total += value + bonus }
    }
}
