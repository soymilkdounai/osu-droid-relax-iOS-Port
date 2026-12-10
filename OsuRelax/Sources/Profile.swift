import UIKit

// MARK: - Akatsuki RX PP Engine (osu_2019 port)

enum AkatsukiPP {
    struct Attributes: Codable {
        let stars: Double
        let aimStrain: Double
        let speedStrain: Double
        let ar: Double
        let od: Double
        let maxCombo: Int
        let nCircles: Int
        let nSliders: Int
        let nSpinners: Int

        var totalObjects: Int { nCircles + nSliders + nSpinners }
    }

    struct Result {
        let stars: Double
        let pp: Double
        let aimPP: Double
        let speedPP: Double
        let accPP: Double
    }

    private struct DiffObject {
        let time: Double
        let pos: CGPoint
        let lazyEndPos: CGPoint
        let isSpinner: Bool
        var travelDist: Double
        var jumpDist: Double = 0
        var deltaTime: Double = 0
        var strainTime: Double = 50
        var angle: Double? = nil
    }

    private static let lock = NSLock()
    private static let ioQueue = DispatchQueue(label: "akatsuki.pp.cache.io", qos: .utility)
    private static var cache: [String: Attributes] = loadDiskCache()
    private static var dirtyCount = 0

    private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("akatsuki_rx_cache.json")
    }

    private static func loadDiskCache() -> [String: Attributes] {
        (try? JSONDecoder().decode([String: Attributes].self, from: Data(contentsOf: cacheURL))) ?? [:]
    }

    private static func scheduleDiskSaveLocked(force: Bool = false) {
        guard force || dirtyCount >= 8 else { return }
        dirtyCount = 0
        let snapshot = cache
        let url = cacheURL
        ioQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private static func diffModSignature(_ mods: Mods) -> String {
        var bits = 0
        if mods.has(.easy) { bits |= 1 }
        if mods.has(.hardRock) { bits |= 2 }
        if mods.has(.doubleTime) || mods.has(.nightCore) { bits |= 4 }
        if mods.has(.halfTime) { bits |= 8 }
        if mods.has(.smallCircle) { bits |= 16 }
        if mods.has(.reallyEasy) { bits |= 32 }
        if mods.has(.precise) { bits |= 64 }
        var extra = ""
        if mods.has(.customSpeed) || mods.isTimeRampActive {
            extra += String(format: "|r%.3f", mods.rate)
        }
        if mods.has(.difficultyAdjust) {
            let s = mods.settings
            extra += "|da:\(s.daCS.map { String(format: "%.1f", $0) } ?? "-"),\(s.daAR.map { String(format: "%.1f", $0) } ?? "-"),\(s.daOD.map { String(format: "%.1f", $0) } ?? "-"),\(s.daHP.map { String(format: "%.1f", $0) } ?? "-")"
        }
        return "\(bits)\(extra)"
    }

    /// Computes and caches Akatsuki osu_2019 difficulty attributes from a parsed Beatmap.
    static func attributes(for map: Beatmap, mods: Mods, mapKey: String? = nil) -> Attributes {
        let key = (mapKey ?? "\(map.folder.lastPathComponent)/\(map.url.lastPathComponent)") + "|" + diffModSignature(mods)
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let attrs = calculateAttributes(map: map, mods: mods)

        lock.lock()
        cache[key] = attrs
        dirtyCount += 1
        scheduleDiskSaveLocked(force: true)
        lock.unlock()
        return attrs
    }

    /// Looks up cached attributes or parses the local .osu file once for a given mapKey + mods.
    static func attributes(forMapKey mapKey: String, mods: Mods) -> Attributes? {
        let key = mapKey + "|" + diffModSignature(mods)
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let url = beatmapURL(forMapKey: mapKey),
              let map = try? Beatmap.load(url) else { return nil }
        let attrs = calculateAttributes(map: map, mods: mods)

        lock.lock()
        cache[key] = attrs
        dirtyCount += 1
        scheduleDiskSaveLocked(force: false)
        lock.unlock()
        return attrs
    }

    private static func beatmapURL(forMapKey key: String) -> URL? {
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let set = Library.sets.first(where: { $0.folder == parts[0] }),
              let diff = set.diffs.first(where: { $0.file == parts[1] }) else { return nil }
        return set.fileURL(diff)
    }

    // MARK: - osu_2019 Star & Strain Calculation

    static func effectiveAR(baseAR: Double, rate: Double) -> Double {
        let preempt = baseAR < 5.0 ? 1200.0 + 600.0 * (5.0 - baseAR) / 5.0
                                   : 1200.0 - 750.0 * (baseAR - 5.0) / 5.0
        let scaled = preempt / max(0.5, rate)
        return scaled > 1200.0 ? (1800.0 - scaled) / 120.0
                               : (1200.0 - scaled) / 150.0 + 5.0
    }

    static func effectiveOD(baseOD: Double, rate: Double) -> Double {
        let hw300 = 79.5 - 6.0 * baseOD
        let scaled = hw300 / max(0.5, rate)
        return (79.5 - scaled) / 6.0
    }

    private static func calculateAttributes(map: Beatmap, mods: Mods) -> Attributes {
        let diff = Difficulty(map: map, mods: mods)
        let rate = max(0.5, mods.rate)
        let cs = Double(diff.cs)
        let ar = effectiveAR(baseAR: Double(diff.ar), rate: rate)
        let od = effectiveOD(baseOD: Double(diff.od), rate: rate)
        let hardRock = mods.has(.hardRock)

        var nCircles = 0
        var nSliders = 0
        var nSpinners = 0
        for obj in map.objects {
            switch obj.kind {
            case .circle: nCircles += 1
            case .slider: nSliders += 1
            case .spinner: nSpinners += 1
            }
        }

        let maxCombo = max(1, map.maxCombo)
        guard map.objects.count >= 2 else {
            return Attributes(stars: 0, aimStrain: 0, speedStrain: 0, ar: ar, od: od,
                              maxCombo: maxCombo, nCircles: nCircles, nSliders: nSliders, nSpinners: nSpinners)
        }

        let radius = max(1.0, 64.0 * (1.0 - 0.7 * (cs - 5.0) / 5.0) / 2.0)
        var scalingFactor = 50.0 / radius
        if radius < 30.0 {
            let smallCircleBonus = min(30.0 - radius, 5.0) / 50.0
            scalingFactor *= 1.0 + smallCircleBonus
        }

        let stackScale = (1.0 - 0.7 * (cs - 5.0) / 5.0) / 2.0
        let followRadius = radius * 2.4

        func transform(_ p: CGPoint, stackOffset: Double) -> CGPoint {
            let x = Double(p.x) + stackOffset
            let y = (hardRock ? 384.0 - Double(p.y) : Double(p.y)) + stackOffset
            return CGPoint(x: x, y: y)
        }

        var diffObjects: [DiffObject] = []
        diffObjects.reserveCapacity(map.objects.count)

        for obj in map.objects {
            let stackOffset = Double(obj.stackHeight) * -6.4 * stackScale
            let startPos = transform(obj.position, stackOffset: stackOffset)
            var lazyEnd = startPos
            var travelDist = 0.0

            if case let .slider(path, spans, _, _) = obj.kind {
                var cursor = startPos
                let stepsPerSpan = 8
                let clampedSpans = min(max(1, spans), 16)
                for span in 0..<clampedSpans {
                    let reverse = (span % 2 == 1)
                    for step in 1...stepsPerSpan {
                        let rawT = Double(step) / Double(stepsPerSpan)
                        let t = reverse ? (1.0 - rawT) : rawT
                        let sample = transform(path.position(at: t), stackOffset: stackOffset)
                        let dx = Double(sample.x - cursor.x)
                        let dy = Double(sample.y - cursor.y)
                        let dist = hypot(dx, dy)
                        if dist > followRadius {
                            let move = dist - followRadius
                            let ux = dx / dist
                            let uy = dy / dist
                            cursor = CGPoint(x: Double(cursor.x) + ux * move,
                                             y: Double(cursor.y) + uy * move)
                            travelDist += move
                        }
                    }
                }
                lazyEnd = cursor
                travelDist *= scalingFactor
            }

            diffObjects.append(DiffObject(
                time: obj.time,
                pos: startPos,
                lazyEndPos: lazyEnd,
                isSpinner: obj.isSpinner,
                travelDist: travelDist
            ))
        }

        for i in 1..<diffObjects.count {
            let curr = diffObjects[i]
            let prev = diffObjects[i - 1]
            let dt = max(1.0, (curr.time - prev.time) / rate)
            diffObjects[i].deltaTime = dt
            diffObjects[i].strainTime = max(50.0, dt)

            if !curr.isSpinner && !prev.isSpinner {
                let dx = Double(curr.pos.x - prev.lazyEndPos.x)
                let dy = Double(curr.pos.y - prev.lazyEndPos.y)
                diffObjects[i].jumpDist = hypot(dx, dy) * scalingFactor

                if i >= 2 && !diffObjects[i - 2].isSpinner {
                    let prevPrev = diffObjects[i - 2]
                    let v1x = Double(prevPrev.lazyEndPos.x - prev.pos.x)
                    let v1y = Double(prevPrev.lazyEndPos.y - prev.pos.y)
                    let v2x = Double(curr.pos.x - prev.lazyEndPos.x)
                    let v2y = Double(curr.pos.y - prev.lazyEndPos.y)
                    let len1 = hypot(v1x, v1y)
                    let len2 = hypot(v2x, v2y)
                    if len1 > 1e-4 && len2 > 1e-4 {
                        let cosA = max(-1.0, min(1.0, (v1x * v2x + v1y * v2y) / (len1 * len2)))
                        diffObjects[i].angle = acos(cosA)
                    }
                }
            }
        }

        let sectionLength = 400.0 * rate
        let aimValue = computeSkillDifficulty(
            objects: diffObjects,
            rate: rate,
            sectionLength: sectionLength,
            decayBase: 0.15,
            skillMultiplier: 26.25,
            evaluator: aimStrainOf
        )
        let speedValue = computeSkillDifficulty(
            objects: diffObjects,
            rate: rate,
            sectionLength: sectionLength,
            decayBase: 0.30,
            skillMultiplier: 1400.0,
            evaluator: speedStrainOf
        )

        let difficultyMultiplier = 0.0675
        let aimStrain = sqrt(max(0.0, aimValue)) * difficultyMultiplier
        let speedStrain = sqrt(max(0.0, speedValue)) * difficultyMultiplier
        let stars = aimStrain + speedStrain + abs(aimStrain - speedStrain) / 2.0

        return Attributes(
            stars: stars,
            aimStrain: aimStrain,
            speedStrain: speedStrain,
            ar: ar,
            od: od,
            maxCombo: maxCombo,
            nCircles: nCircles,
            nSliders: nSliders,
            nSpinners: nSpinners
        )
    }

    private static func aimStrainOf(_ objects: [DiffObject], _ i: Int) -> Double {
        let curr = objects[i]
        let prev = objects[i - 1]
        if curr.isSpinner || prev.isSpinner { return 0 }

        let angleBonusBegin = Double.pi / 3.0
        let timingThreshold = 107.0
        var result = 0.0

        if let angle = curr.angle, i >= 2, !objects[i - 2].isSpinner, angle > angleBonusBegin {
            let prevDist = prev.jumpDist
            let currDist = curr.jumpDist
            let sinTerm = sin(min(angle, 2.0 * Double.pi / 3.0) - angleBonusBegin)
            let angleBonus = sqrt(max(0.0, prevDist - 90.0)) * sqrt(max(0.0, currDist - 90.0)) * sinTerm * sinTerm
            result = 1.5 * pow(max(0.0, angleBonus), 0.99) / max(timingThreshold, prev.strainTime)
        }

        let jumpExp = pow(max(0.0, curr.jumpDist), 0.99)
        let travelExp = pow(max(0.0, prev.travelDist), 0.99)
        return max(
            result + jumpExp / max(curr.strainTime, timingThreshold),
            (sqrt(travelExp * jumpExp) + jumpExp + travelExp) / curr.strainTime
        )
    }

    private static func speedStrainOf(_ objects: [DiffObject], _ i: Int) -> Double {
        let curr = objects[i]
        let prev = objects[i - 1]
        if curr.isSpinner || prev.isSpinner { return 0 }

        let singleSpacing = 125.0
        let minSpeedBonus = 75.0
        let maxSpeedBonus = 45.0
        let speedBalancing = 40.0

        let distance = min(singleSpacing, prev.travelDist + curr.jumpDist)
        let deltaTime = max(maxSpeedBonus, curr.deltaTime)

        var speedBonus = 1.0
        if deltaTime < minSpeedBonus {
            let ratio = (minSpeedBonus - deltaTime) / speedBalancing
            speedBonus += ratio * ratio
        }

        var angleBonus = 1.0
        if let angle = curr.angle, angle < Double.pi / 2.0 {
            let s = sin(1.5 * (Double.pi / 2.0 - angle))
            angleBonus = 1.0 + (s * s) / 3.57
            if angle < Double.pi / 3.0 {
                let extra = sin(1.5 * (Double.pi / 3.0 - angle))
                angleBonus += (extra * extra) / 3.57
            }
        }

        return (1.0 + (speedBonus - 1.0) * 0.75)
            * angleBonus
            * (0.95 + speedBonus * pow(distance / singleSpacing, 3.5))
            / curr.strainTime
    }

    private static func computeSkillDifficulty(
        objects: [DiffObject],
        rate: Double,
        sectionLength: Double,
        decayBase: Double,
        skillMultiplier: Double,
        evaluator: ([DiffObject], Int) -> Double
    ) -> Double {
        guard objects.count >= 2 else { return 0 }

        var peaks: [Double] = []
        var currentStrain = 0.0
        var currentPeak = 0.0
        var currentSectionEnd = ceil(objects[0].time / sectionLength) * sectionLength
        var prevTime = objects[0].time

        for i in 1..<objects.count {
            let obj = objects[i]
            while obj.time > currentSectionEnd {
                peaks.append(currentPeak)
                let decayTime = max(0.0, (currentSectionEnd - prevTime) / 1000.0 / rate)
                currentPeak = currentStrain * pow(decayBase, decayTime)
                currentSectionEnd += sectionLength
            }

            let dtSec = max(0.0, (obj.time - prevTime) / 1000.0 / rate)
            currentStrain = currentStrain * pow(decayBase, dtSec) + evaluator(objects, i) * skillMultiplier
            if currentStrain > currentPeak {
                currentPeak = currentStrain
            }
            prevTime = obj.time
        }
        peaks.append(currentPeak)

        peaks.sort(by: >)
        var difficulty = 0.0
        var weight = 1.0
        for p in peaks {
            difficulty += p * weight
            weight *= 0.9
        }
        return difficulty
    }

    // MARK: - Akatsuki RX Performance Calculation

    static func calculatePP(
        attrs: Attributes,
        mods: Mods,
        accuracy: Double,
        n300: Int?,
        n100: Int?,
        n50: Int?,
        misses: Int,
        maxCombo: Int?
    ) -> Result {
        let hasHitCounts = (n300 != nil || n100 != nil || n50 != nil)
        let suppliedHits = hasHitCounts ? ((n300 ?? 0) + (n100 ?? 0) + (n50 ?? 0) + max(0, misses)) : 0
        let totalHitsInt = max(1, suppliedHits > 0 ? suppliedHits : max(1, attrs.totalObjects))
        let totalHits = Double(totalHitsInt)
        let acc = max(0.0, min(1.0, accuracy))
        let missCount = max(0, misses)
        let combo = max(0, maxCombo ?? attrs.maxCombo)

        let count50 = max(0, n50 ?? 0)
        let count100 = max(0, n100 ?? 0)
        let count300 = max(0, n300 ?? max(0, totalHitsInt - count100 - count50 - missCount))

        // Effective miss count (includes sliderbreak estimation from combo)
        var comboBasedMissCount = 0.0
        if attrs.nSliders > 0 && attrs.maxCombo > 0 {
            let fcThreshold = Double(attrs.maxCombo) - 0.1 * Double(attrs.nSliders)
            if Double(combo) < fcThreshold {
                comboBasedMissCount = fcThreshold / max(1.0, Double(combo))
            }
        }
        comboBasedMissCount = min(comboBasedMissCount, Double(count100 + count50 + missCount))
        let effectiveMissCount = min(totalHits, max(Double(missCount), floor(comboBasedMissCount)))

        // Length bonus (Akatsuki osu_2019)
        let lenBonus = 0.88
            + 0.4 * min(1.0, totalHits / 2000.0)
            + (totalHits > 2000.0 ? 0.5 * log10(totalHits / 2000.0) : 0.0)

        // Miss penalty (Akatsuki osu_2019)
        let missPenalty: Double
        if effectiveMissCount > 0 {
            let missRatio = min(1.0, effectiveMissCount / totalHits)
            missPenalty = 0.97 * pow(max(0.0, 1.0 - sqrt(missRatio)), 1.0 + effectiveMissCount / 1.5)
        } else {
            missPenalty = 1.0
        }

        let ar = attrs.ar
        let od = attrs.od
        let isRelax = mods.relaxLike

        // --- Aim value ---
        var aimValue = pow(5.0 * max(1.0, attrs.aimStrain / 0.0675) - 4.0, 3.0) / 100_000.0
        aimValue *= lenBonus
        aimValue *= missPenalty

        var arFactor = 0.0
        if ar > 10.33 {
            arFactor = 0.3 * (ar - 10.33)
        } else if ar < 8.0 {
            arFactor = 0.01 * (8.0 - ar)
        }
        aimValue *= 1.0 + min(arFactor, arFactor * (totalHits / 1000.0))

        if mods.has(.hidden) {
            aimValue *= 1.0 + 0.05 * max(0.0, 11.0 - ar)
        }

        aimValue *= 0.5 + acc / 2.0
        aimValue *= 0.98 + (od * od) / 2500.0

        // --- Speed value ---
        var speedValue = pow(5.0 * max(1.0, attrs.speedStrain / 0.0675) - 4.0, 3.0) / 100_000.0
        speedValue *= lenBonus
        speedValue *= missPenalty

        if ar > 10.33 {
            let speedAR = 0.3 * (ar - 10.33)
            speedValue *= 1.0 + min(speedAR, speedAR * (totalHits / 1000.0))
        }
        if mods.has(.hidden) {
            speedValue *= 1.0 + 0.04 * max(0.0, 12.0 - ar)
        }

        speedValue *= (0.95 + (od * od) / 750.0) * pow(acc, (14.5 - max(od, 8.0)) / 2.0)
        speedValue *= pow(0.98, max(0.0, Double(count50) - totalHits / 500.0))

        // Akatsuki Relax streams nerf & speed scaling
        if isRelax {
            let streamsNerf = attrs.aimStrain / max(0.01, attrs.speedStrain)
            if streamsNerf < 1.09 {
                let accFactor = abs(1.0 - acc)
                let accDepression = max(0.0, 0.86 - accFactor)
                speedValue *= accDepression * 0.55
            } else {
                speedValue *= 0.45
            }
        }

        // --- Accuracy value ---
        let nCircles = min(attrs.nCircles, totalHitsInt)
        let betterAcc: Double
        if hasHitCounts && attrs.nCircles > 0 && attrs.nCircles <= totalHitsInt && totalHitsInt <= attrs.totalObjects {
            let num = Double((count300 - (totalHitsInt - nCircles)) * 6 + count100 * 2 + count50)
            betterAcc = max(0.0, min(1.0, num / Double(nCircles * 6)))
        } else {
            betterAcc = acc
        }

        var accValue = pow(1.52163, od) * pow(betterAcc, 24.0) * 2.83
        accValue *= min(1.15, pow(Double(max(1, nCircles)) / 1000.0, 0.3))
        if mods.has(.hidden) {
            accValue *= 1.08
        }

        // --- Total PP ---
        var multiplier = 1.12
        if mods.has(.noFail) {
            multiplier *= max(0.90, 1.0 - 0.02 * effectiveMissCount)
        }

        let total = pow(
            pow(max(0.0, aimValue), 1.1) + pow(max(0.0, speedValue), 1.1) + pow(max(0.0, accValue), 1.1),
            1.0 / 1.1
        ) * multiplier

        return Result(
            stars: attrs.stars,
            pp: total.isFinite ? max(0.0, total) : 0.0,
            aimPP: aimValue,
            speedPP: speedValue,
            accPP: accValue
        )
    }

    /// Fallback when the .osu file is unavailable (e.g., deleted beatmap in BP history).
    static func fallbackAttributes(stars: Double, mods: Mods) -> Attributes {
        var scaledStars = max(0.0, stars) * pow(max(0.5, mods.rate), 0.42)
        if mods.has(.hardRock) { scaledStars *= 1.06 }
        if mods.has(.easy) { scaledStars *= 0.85 }
        if mods.has(.reallyEasy) { scaledStars *= 0.78 }
        if mods.has(.smallCircle) { scaledStars *= 1.15 }
        let aim = scaledStars * 0.54
        let speed = scaledStars * 0.373
        let baseAR = min(10.0, max(5.0, 7.5 + (scaledStars - 3.0) * 0.5))
        let baseOD = min(10.0, max(5.0, 7.0 + (scaledStars - 3.0) * 0.5))
        return Attributes(
            stars: scaledStars,
            aimStrain: aim,
            speedStrain: speed,
            ar: effectiveAR(baseAR: mods.has(.hardRock) ? min(10.0, baseAR * 1.4) : baseAR, rate: mods.rate),
            od: effectiveOD(baseOD: mods.has(.hardRock) ? min(10.0, baseOD * 1.4) : baseOD, rate: mods.rate),
            maxCombo: 800,
            nCircles: 550,
            nSliders: 245,
            nSpinners: 5
        )
    }

    /// Akatsuki Bonus PP: 416.6667 * (1 - 0.995^score_count)
    static func bonusPP(scoreCount: Int) -> Double {
        guard scoreCount > 0 else { return 0 }
        return 416.6667 * (1.0 - pow(0.995, Double(scoreCount)))
    }
}

/// Local "fake profile" shown on the main menu: a name, a square icon, and stats worked out from your own plays.
enum Profile {
    static var name: String {
        get { let n = Settings.shared.string("profileName"); return n.isEmpty ? "Player" : n }
        set { Settings.shared.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), "profileName") }
    }

    private static var iconURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("profile-icon.png")
    }

    static var icon: UIImage? { UIImage(contentsOfFile: iconURL.path) }

    /// Stores a square icon (already cropped by the picker), downsized to 256 px.
    static func setIcon(_ image: UIImage?) {
        guard let image else { try? FileManager.default.removeItem(at: iconURL); return }
        let side = min(image.size.width, image.size.height)
        let crop = CGRect(x: (image.size.width - side) / 2, y: (image.size.height - side) / 2, width: side, height: side)
        let target = CGSize(width: 256, height: 256)
        let renderer = UIGraphicsImageRenderer(size: target)
        let square = renderer.image { _ in
            image.draw(in: CGRect(x: -crop.minX * 256 / side, y: -crop.minY * 256 / side,
                                  width: image.size.width * 256 / side, height: image.size.height * 256 / side))
        }
        try? square.pngData()?.write(to: iconURL)
    }

    struct Stats { var pp: Double; var accuracy: Double; var plays: Int }

    struct BPEntry {
        let rank: Int
        let record: ScoreRecord
        let stars: Double
        let rawPP: Double
        let fcPP: Double
        let ssPP: Double
        let weight: Double
        let weightedPP: Double
        let displayTitle: String
        let diffName: String
    }

    /// Akatsuki total PP: top 100 maps weighted by 0.95^index + bonus PP.
    static func stats() -> Stats {
        let ranked = ScoreStore.bestByPPPerMap()
        guard !ranked.isEmpty else { return Stats(pp: 0, accuracy: 1, plays: 0) }
        var pp = 0.0, acc = 0.0, weights = 0.0
        for (i, record) in ranked.prefix(100).enumerated() {
            let w = pow(0.95, Double(i))
            pp += performance(record) * w
            acc += record.accuracy * w
            weights += w
        }
        pp += AkatsukiPP.bonusPP(scoreCount: ranked.count)
        return Stats(pp: pp, accuracy: acc / max(1e-9, weights), plays: ScoreStore.count)
    }

    /// Looks up cached star rating from Library when an older record did not store one.
    static func resolvedStars(forMapKey key: String) -> Double? {
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return Library.sets.first { $0.folder == parts[0] }?
            .diffs.first { $0.file == parts[1] }?.stars
    }

    /// Kept for compatibility with existing callers.
    static func modMultiplier(_ mods: Mods) -> Double {
        var m = pow(max(0.5, mods.rate), 1.5)
        if mods.has(.hardRock) { m *= 1.12 }
        if mods.has(.hidden) { m *= 1.06 }
        if mods.has(.noFail) { m *= 0.90 }
        return m
    }

    /// Exact Akatsuki RX PP calculation directly from a loaded Beatmap.
    static func performance(map: Beatmap, mods: Mods, n300: Int, n100: Int, n50: Int,
                            misses: Int, maxCombo: Int, accuracy: Double) -> (stars: Double, pp: Double) {
        let attrs = AkatsukiPP.attributes(for: map, mods: mods)
        let res = AkatsukiPP.calculatePP(
            attrs: attrs, mods: mods, accuracy: accuracy,
            n300: n300, n100: n100, n50: n50, misses: misses, maxCombo: maxCombo
        )
        return (res.stars, res.pp)
    }

    /// Exact Akatsuki RX FC PP calculation directly from a loaded Beatmap.
    static func fcPerformance(map: Beatmap, mods: Mods, n300: Int, n100: Int, n50: Int,
                              misses: Int, accuracy: Double) -> Double {
        let attrs = AkatsukiPP.attributes(for: map, mods: mods)
        let fcAcc = fcAccuracy(n300: n300, n100: n100, n50: n50, misses: misses, fallback: accuracy)
        return AkatsukiPP.calculatePP(
            attrs: attrs, mods: mods, accuracy: fcAcc,
            n300: n300 + misses, n100: n100, n50: n50, misses: 0, maxCombo: attrs.maxCombo
        ).pp
    }

    /// Exact Akatsuki RX SS PP for Song Select preview (uses .osu cache when available).
    static func ssPerformance(forMapKey key: String, mods: Mods, fallbackStars: Double) -> Double {
        let attrs = AkatsukiPP.attributes(forMapKey: key, mods: mods)
            ?? AkatsukiPP.fallbackAttributes(stars: fallbackStars, mods: mods)
        return AkatsukiPP.calculatePP(
            attrs: attrs, mods: mods, accuracy: 1.0,
            n300: attrs.totalObjects, n100: 0, n50: 0, misses: 0, maxCombo: attrs.maxCombo
        ).pp
    }

    /// Fallback Akatsuki RX PP when only star rating / accuracy / misses / mods are supplied.
    static func performance(stars: Double, accuracy: Double, misses: Int, mods: Mods) -> Double {
        let attrs = AkatsukiPP.fallbackAttributes(stars: stars, mods: mods)
        return AkatsukiPP.calculatePP(
            attrs: attrs, mods: mods, accuracy: accuracy,
            n300: nil, n100: nil, n50: nil, misses: misses, maxCombo: attrs.maxCombo
        ).pp
    }

    /// Full Akatsuki RX PP for a saved ScoreRecord (parses/caches .osu attributes automatically).
    static func performance(_ r: ScoreRecord) -> Double {
        if let attrs = AkatsukiPP.attributes(forMapKey: r.map, mods: r.mods) {
            return AkatsukiPP.calculatePP(
                attrs: attrs, mods: r.mods, accuracy: r.accuracy,
                n300: r.n300, n100: r.n100, n50: r.n50, misses: r.misses, maxCombo: r.maxCombo
            ).pp
        }
        let fallbackStars = r.stars ?? resolvedStars(forMapKey: r.map) ?? 3
        let attrs = AkatsukiPP.fallbackAttributes(stars: fallbackStars, mods: r.mods)
        return AkatsukiPP.calculatePP(
            attrs: attrs, mods: r.mods, accuracy: r.accuracy,
            n300: r.n300, n100: r.n100, n50: r.n50, misses: r.misses, maxCombo: r.maxCombo
        ).pp
    }

    /// Accuracy if every miss had been hit as a 300.
    static func fcAccuracy(n300: Int, n100: Int, n50: Int, misses: Int, fallback: Double = 1.0) -> Double {
        let total = n300 + n100 + n50 + misses
        guard total > 0 else { return max(0, min(1, fallback)) }
        let fc300 = n300 + misses
        return Double(300 * fc300 + 100 * n100 + 50 * n50) / Double(300 * total)
    }

    /// Estimated PP if the play had been a Full Combo (all misses converted to 300s).
    static func fcPerformance(stars: Double, n300: Int, n100: Int, n50: Int, misses: Int,
                              accuracy: Double, mods: Mods) -> Double {
        let fcAcc = fcAccuracy(n300: n300, n100: n100, n50: n50, misses: misses, fallback: accuracy)
        let attrs = AkatsukiPP.fallbackAttributes(stars: stars, mods: mods)
        return AkatsukiPP.calculatePP(
            attrs: attrs, mods: mods, accuracy: fcAcc,
            n300: n300 + misses, n100: n100, n50: n50, misses: 0, maxCombo: attrs.maxCombo
        ).pp
    }

    static func fcPerformance(_ r: ScoreRecord) -> Double {
        let fcAcc = fcAccuracy(n300: r.n300, n100: r.n100, n50: r.n50, misses: r.misses, fallback: r.accuracy)
        let attrs = AkatsukiPP.attributes(forMapKey: r.map, mods: r.mods)
            ?? AkatsukiPP.fallbackAttributes(stars: r.stars ?? resolvedStars(forMapKey: r.map) ?? 3, mods: r.mods)
        return AkatsukiPP.calculatePP(
            attrs: attrs, mods: r.mods, accuracy: fcAcc,
            n300: r.n300 + r.misses, n100: r.n100, n50: r.n50, misses: 0, maxCombo: attrs.maxCombo
        ).pp
    }

    static func ssPerformance(stars: Double, mods: Mods) -> Double {
        performance(stars: stars, accuracy: 1.0, misses: 0, mods: mods)
    }

    /// Ranked BP list (one best-PP score per beatmap difficulty, strongest first).
    static func bestPerformances() -> [BPEntry] {
        let ranked = ScoreStore.bestByPPPerMap()
        return ranked.enumerated().map { index, r in
            let attrs = AkatsukiPP.attributes(forMapKey: r.map, mods: r.mods)
            let stars = attrs?.stars ?? r.stars ?? resolvedStars(forMapKey: r.map) ?? 3
            let raw = performance(r)
            let fc = fcPerformance(r)
            let ss = ssPerformance(forMapKey: r.map, mods: r.mods, fallbackStars: stars)
            let w = index < 100 ? pow(0.95, Double(index)) : 0
            let (title, diff) = resolveTitleAndDiff(for: r)
            return BPEntry(
                rank: index + 1,
                record: r,
                stars: stars,
                rawPP: raw,
                fcPP: fc,
                ssPP: ss,
                weight: w,
                weightedPP: raw * w,
                displayTitle: title,
                diffName: diff
            )
        }
    }

    /// 1-based BP rank of the beatmap key if present in the BP list.
    static func bpRank(forMapKey key: String) -> Int? {
        let ranked = ScoreStore.bestByPPPerMap()
        guard let idx = ranked.firstIndex(where: { $0.map == key }) else { return nil }
        return idx + 1
    }

    private static func resolveTitleAndDiff(for record: ScoreRecord) -> (String, String) {
        let parts = record.map.split(separator: "/", maxSplits: 1).map(String.init)
        let folder = parts.first ?? ""
        let file = parts.count > 1 ? parts[1] : record.map
        let parsedDiff = extractBracketedDiff(from: file)

        if let set = Library.sets.first(where: { $0.folder == folder }) {
            let song = "\(set.displayArtist()) - \(set.displayTitle())"
            return (song, parsedDiff ?? file.replacingOccurrences(of: ".osu", with: ""))
        }

        if let saved = record.title, !saved.isEmpty {
            if let open = saved.lastIndex(of: "["), let close = saved.lastIndex(of: "]"), open < close {
                let song = String(saved[..<open]).trimmingCharacters(in: .whitespaces)
                let diff = String(saved[saved.index(after: open)..<close])
                if !song.isEmpty { return (song, diff) }
            }
            return (saved, parsedDiff ?? "")
        }

        let base = file.replacingOccurrences(of: ".osu", with: "")
        if let diff = parsedDiff, let open = base.lastIndex(of: "[") {
            let song = String(base[..<open]).trimmingCharacters(in: .whitespaces)
            return (song.isEmpty ? base : song, diff)
        }
        return (base, "")
    }

    private static func extractBracketedDiff(from filename: String) -> String? {
        let base = filename.replacingOccurrences(of: ".osu", with: "")
        guard let open = base.lastIndex(of: "["), let close = base.lastIndex(of: "]"), open < close else { return nil }
        let inside = String(base[base.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
        return inside.isEmpty ? nil : inside
    }
}

// MARK: - Best Performance (BP) List UI

final class BestPerformanceController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let fromMenu: Bool
    private let tableView = UITableView(frame: .zero, style: .plain)
    private var entries: [Profile.BPEntry] = []
    private let emptyLabel = UILabel()

    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    init(fromMenu: Bool = true) {
        self.fromMenu = fromMenu
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.t("BP 排行榜", "Best Performance (BP)")
        view.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1)

        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = UIColor(red: 0.09, green: 0.10, blue: 0.15, alpha: 1)
        navAppearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        navigationController?.navigationBar.standardAppearance = navAppearance
        navigationController?.navigationBar.scrollEdgeAppearance = navAppearance
        navigationController?.navigationBar.tintColor = UIColor(red: 0.45, green: 0.80, blue: 1.0, alpha: 1)

        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(closeTapped))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: L10n.t("设置", "Settings"), style: .plain, target: self, action: #selector(settingsTapped))

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.separatorColor = UIColor(white: 1, alpha: 0.08)
        tableView.rowHeight = 78
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(BPCell.self, forCellReuseIdentifier: BPCell.reuseID)
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.text = L10n.t("暂无本地游玩记录\n完成一局谱面后即可在此查看 BP 排行", "No local plays yet.\nFinish a beatmap to see your BP list here.")
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.font = .systemFont(ofSize: 16, weight: .medium)
        emptyLabel.textColor = UIColor(white: 1, alpha: 0.55)
        view.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 30),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32)
        ])

        reloadData()
        Library.ensureLoaded { [weak self] in
            self?.reloadData()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let header = tableView.tableHeaderView, header.frame.width != tableView.bounds.width {
            header.frame = CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 108)
            tableView.tableHeaderView = header
        }
    }

    private func reloadData() {
        entries = Profile.bestPerformances()
        emptyLabel.isHidden = !entries.isEmpty
        tableView.tableHeaderView = makeHeaderView()
        tableView.reloadData()
    }

    private func makeHeaderView() -> UIView {
        let stats = Profile.stats()
        let container = UIView(frame: CGRect(x: 0, y: 0, width: max(320, tableView.bounds.width), height: 108))
        container.backgroundColor = .clear

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UIColor(red: 0.12, green: 0.14, blue: 0.21, alpha: 1)
        card.layer.cornerRadius = 12
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor(white: 1, alpha: 0.12).cgColor
        container.addSubview(card)

        let avatar = UIImageView()
        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.layer.cornerRadius = 10
        if let img = Profile.icon {
            avatar.image = img
        } else {
            let cfg = UIImage.SymbolConfiguration(pointSize: 44, weight: .regular)
            avatar.image = UIImage(systemName: "person.crop.square.fill", withConfiguration: cfg)
            avatar.tintColor = UIColor(white: 0.85, alpha: 1)
        }
        card.addSubview(avatar)

        let nameLabel = UILabel()
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.text = Profile.name
        nameLabel.font = .systemFont(ofSize: 21, weight: .bold)
        nameLabel.textColor = .white

        let subLabel = UILabel()
        subLabel.translatesAutoresizingMaskIntoConstraints = false
        subLabel.text = String(format: "\(L10n.t("加权准度", "Weighted Acc")): %.2f%%   •   \(L10n.t("谱面数", "Maps")): %d   •   \(L10n.t("总游玩", "Total Plays")): %d",
                               stats.accuracy * 100, entries.count, stats.plays)
        subLabel.font = .systemFont(ofSize: 13, weight: .medium)
        subLabel.textColor = UIColor(white: 1, alpha: 0.72)

        let ppLabel = UILabel()
        ppLabel.translatesAutoresizingMaskIntoConstraints = false
        ppLabel.text = String(format: "%.1f pp", stats.pp)
        ppLabel.font = .monospacedDigitSystemFont(ofSize: 26, weight: .heavy)
        ppLabel.textColor = UIColor(red: 1.0, green: 0.82, blue: 0.35, alpha: 1)
        ppLabel.textAlignment = .right

        let ppCaption = UILabel()
        ppCaption.translatesAutoresizingMaskIntoConstraints = false
        ppCaption.text = L10n.t("Akatsuki RX 总 PP", "Akatsuki RX Total PP")
        ppCaption.font = .systemFont(ofSize: 11, weight: .semibold)
        ppCaption.textColor = UIColor(white: 1, alpha: 0.55)
        ppCaption.textAlignment = .right

        card.addSubview(nameLabel)
        card.addSubview(subLabel)
        card.addSubview(ppLabel)
        card.addSubview(ppCaption)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            card.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            card.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            card.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),

            avatar.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            avatar.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 64),
            avatar.heightAnchor.constraint(equalToConstant: 64),

            ppLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            ppLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),

            ppCaption.trailingAnchor.constraint(equalTo: ppLabel.trailingAnchor),
            ppCaption.topAnchor.constraint(equalTo: ppLabel.bottomAnchor, constant: 2),

            nameLabel.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 14),
            nameLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: ppLabel.leadingAnchor, constant: -12),

            subLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            subLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 6),
            subLabel.trailingAnchor.constraint(lessThanOrEqualTo: ppLabel.leadingAnchor, constant: -12)
        ])

        return container
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    @objc private func settingsTapped() {
        dismiss(animated: true) {
            Router.shared.showSettings()
        }
    }

    // MARK: UITableViewDataSource

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        entries.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: BPCell.reuseID, for: indexPath) as? BPCell else {
            return UITableViewCell()
        }
        cell.configure(with: entries[indexPath.row])
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let e = entries[indexPath.row]
        if Router.shared.canOpenHistoricalResult(for: e.record) {
            Sounds.shared.play("menuhit")
            Router.shared.showHistoricalResult(for: e.record, returnToMenu: fromMenu)
            return
        }
        let r = e.record
        let modsText = r.mods.list.isEmpty ? "No Mod" : r.mods.list.map(\.acronym).joined(separator: " ")
        let dateText = dateFormatter.string(from: Date(timeIntervalSince1970: r.date))
        let fcLine = r.misses > 0
            ? String(format: "If FC: %.1f pp   (SS: %.1f pp)", e.fcPP, e.ssPP)
            : String(format: "0 Miss  •  SS (100%%): %.1f pp", e.ssPP)
        let titleText = e.diffName.isEmpty ? e.displayTitle : "\(e.displayTitle) [\(e.diffName)]"
        let message = """
        BP #\(e.rank)  •  Rank \(r.mark)  •  \(String(format: "%.2f★", e.stars))
        PP: \(String(format: "%.1f pp", e.rawPP))  (weighted \(String(format: "%.1f pp", e.weightedPP)), \(Int((e.weight * 100).rounded()))%)
        \(fcLine)

        Score: \(r.score)   |   Combo: \(r.maxCombo)x
        Accuracy: \(String(format: "%.2f%%", r.accuracy * 100))
        300: \(r.n300)   100: \(r.n100)   50: \(r.n50)   Miss: \(r.misses)
        Mods: \(modsText)
        Date: \(dateText)
        (Beatmap file not found on device)
        """
        let alert = UIAlertController(title: titleText, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

private final class BPCell: UITableViewCell {
    static let reuseID = "BPCell"

    private let rankLabel = UILabel()
    private let markLabel = UILabel()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let ppLabel = UILabel()
    private let weightLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        let selectedBg = UIView()
        selectedBg.backgroundColor = UIColor(white: 1, alpha: 0.08)
        selectedBackgroundView = selectedBg

        rankLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .bold)
        rankLabel.textAlignment = .center

        markLabel.font = .systemFont(ofSize: 18, weight: .heavy)
        markLabel.textAlignment = .center

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail

        detailLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        detailLabel.textColor = UIColor(white: 1, alpha: 0.68)
        detailLabel.lineBreakMode = .byTruncatingTail

        ppLabel.font = .monospacedDigitSystemFont(ofSize: 18, weight: .bold)
        ppLabel.textColor = UIColor(red: 0.45, green: 0.85, blue: 1.0, alpha: 1)
        ppLabel.textAlignment = .right

        weightLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        weightLabel.textColor = UIColor(white: 1, alpha: 0.55)
        weightLabel.textAlignment = .right

        for v in [rankLabel, markLabel, titleLabel, detailLabel, ppLabel, weightLabel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(v)
        }

        NSLayoutConstraint.activate([
            rankLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            rankLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            rankLabel.widthAnchor.constraint(equalToConstant: 44),

            markLabel.leadingAnchor.constraint(equalTo: rankLabel.trailingAnchor, constant: 4),
            markLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            markLabel.widthAnchor.constraint(equalToConstant: 38),

            ppLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            ppLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            ppLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),

            weightLabel.trailingAnchor.constraint(equalTo: ppLabel.trailingAnchor),
            weightLabel.topAnchor.constraint(equalTo: ppLabel.bottomAnchor, constant: 4),

            titleLabel.leadingAnchor.constraint(equalTo: markLabel.trailingAnchor, constant: 10),
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: ppLabel.leadingAnchor, constant: -12),

            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            detailLabel.trailingAnchor.constraint(lessThanOrEqualTo: weightLabel.leadingAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(with entry: Profile.BPEntry) {
        let r = entry.record
        rankLabel.text = "#\(entry.rank)"
        switch entry.rank {
        case 1: rankLabel.textColor = UIColor(red: 1.0, green: 0.84, blue: 0.25, alpha: 1)
        case 2: rankLabel.textColor = UIColor(red: 0.82, green: 0.86, blue: 0.92, alpha: 1)
        case 3: rankLabel.textColor = UIColor(red: 0.86, green: 0.56, blue: 0.34, alpha: 1)
        default: rankLabel.textColor = UIColor(white: 1, alpha: 0.65)
        }

        markLabel.text = displayMark(r.mark)
        markLabel.textColor = markColor(r.mark)

        titleLabel.text = entry.diffName.isEmpty ? entry.displayTitle : "\(entry.displayTitle) [\(entry.diffName)]"

        let mods = r.mods.list.isEmpty ? "NM" : r.mods.list.map(\.acronym).joined(separator: "")
        let missPart = r.misses > 0 ? "\(r.misses)x miss" : "0 miss"
        let fcPart = r.misses > 0 ? String(format: "  •  FC: %.1fpp", entry.fcPP) : ""
        let replayPart = ReplayStore.exists(r.replayFile) ? L10n.t("  •  ▶ 回放", "  •  ▶ Replay") : ""
        detailLabel.text = String(format: "%.2f%%  •  %dx  •  %@  •  %.2f★  •  %@%@%@",
                                  r.accuracy * 100, r.maxCombo, missPart, entry.stars, mods, fcPart, replayPart)

        ppLabel.text = String(format: "%.1f pp", entry.rawPP)
        weightLabel.text = String(format: "\(L10n.t("加权", "weighted")) %.1f pp (%d%%)", entry.weightedPP, Int((entry.weight * 100).rounded()))
    }

    private func displayMark(_ mark: String) -> String {
        switch mark {
        case "X", "XH": return "SS"
        case "SH": return "S+"
        default: return mark
        }
    }

    private func markColor(_ mark: String) -> UIColor {
        switch mark {
        case "XH", "SH": return UIColor(red: 0.90, green: 0.95, blue: 1.0, alpha: 1)
        case "X", "S": return UIColor(red: 1.0, green: 0.84, blue: 0.30, alpha: 1)
        case "A": return UIColor(red: 0.38, green: 0.92, blue: 0.48, alpha: 1)
        case "B": return UIColor(red: 0.38, green: 0.72, blue: 1.0, alpha: 1)
        case "C": return UIColor(red: 0.85, green: 0.45, blue: 1.0, alpha: 1)
        default: return UIColor(red: 1.0, green: 0.40, blue: 0.40, alpha: 1)
        }
    }
}
