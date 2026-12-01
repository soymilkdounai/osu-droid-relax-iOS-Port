import Foundation

// Port of the osu!droid star rating (com.rian.osu.difficulty.* in the osu!droid client, DroidDifficultyCalculator and
// its Droid* skills / evaluators), for a beatmap played with no mods. Only what the final star rating needs is ported:
// aim (with sliders), rhythm (feeds tap and visual), tap (with cheesability) and visual (with sliders).
// Flashlight only counts with the Flashlight mod, so it is not needed for the no-mod rating shown in the song list.
//
// Kotlin "index" of a difficulty object is its position in the beatmap minus one; this file uses the plain
// position (`ci`) everywhere and converts where the Kotlin code compares against `index`.

/// osu!droid star rating of `map` with no mods, or nil when it cannot be computed.
func droidStarRating(for map: Beatmap) -> Double? {
    let rating = DroidDifficultyCalculator.starRating(of: map)
    return rating.isFinite ? rating : nil
}

// MARK: - helpers

private struct V2 {
    var x: Double
    var y: Double

    init(x: Double, y: Double) { self.x = x; self.y = y }
    init(_ p: CGPoint) { x = Double(p.x); y = Double(p.y) }

    static func + (a: V2, b: V2) -> V2 { V2(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: V2, b: V2) -> V2 { V2(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: V2, f: Double) -> V2 { V2(x: a.x * f, y: a.y * f) }

    var length: Double { (x * x + y * y).squareRoot() }
    func distance(to other: V2) -> Double { (self - other).length }
}

private func reverseLinear(_ x: Double, _ start: Double, _ end: Double) -> Double {
    let t = (x - start) / (end - start)
    return min(1.0, max(0.0, t))
}

private func smoothstep(_ x: Double, _ start: Double, _ end: Double) -> Double {
    let t = reverseLinear(x, start, end)
    return t * t * (3 - 2 * t)
}

private func smootherstep(_ x: Double, _ start: Double, _ end: Double) -> Double {
    let t = reverseLinear(x, start, end)
    return t * t * t * (t * (t * 6 - 15) + 10)
}

private func logistic(_ x: Double, _ midpoint: Double, _ multiplier: Double, _ maxValue: Double) -> Double {
    maxValue / (1 + exp(-multiplier * (x - midpoint)))
}

private func millisecondsToBPM(_ ms: Double, _ delimiter: Double) -> Double {
    60000 / (ms * delimiter)
}

private func radians(_ degrees: Double) -> Double { degrees * Double.pi / 180 }

private let hitObjectRadius = 64.0
private let normalizedRadius = 50.0
private let normalizedDiameter = 100.0
private let minDeltaTime = 25.0

// MARK: - difficulty objects

private struct NestedObject {
    let startTime: Double
    let position: V2        // stacked position
    let isRepeat: Bool
}

private final class DObj {
    let ci: Int                         // position in the beatmap
    var isSlider = false
    var isSpinner = false
    var isCircle = false

    var rawStart = 0.0                  // ms, not clock adjusted
    var rawEnd = 0.0
    var startTime = 0.0                 // clock adjusted
    var endTime = 0.0
    var deltaTime = 0.0
    var strainTime = 0.0
    var rawPreempt = 600.0
    var rawFadeIn = 400.0
    var timePreempt = 600.0             // clock adjusted
    var radius = 0.0                    // difficultyRadius
    var stackedPosition = V2(x: 0, y: 0)
    var stackedEndPosition = V2(x: 0, y: 0)
    var stackOffset = V2(x: 0, y: 0)
    var fullGreatWindow = 0.0

    // sliders
    var path: SliderPath?
    var spanCount = 1
    var spanDuration = 0.0
    var nested: [NestedObject] = []

    // computed in computeProperties
    var lazyJumpDistance = 0.0
    var minimumJumpDistance = 0.0
    var minimumJumpTime = minDeltaTime
    var travelDistance = 0.0
    var travelTime = minDeltaTime
    var lazyEndPosition: V2?
    var lazyTravelDistance = 0.0
    var lazyTravelTime = 0.0
    var angle: Double?
    var rhythmMultiplier = 1.0
    var noteDensity = 1.0
    var overlappingFactor = 0.0

    init(ci: Int) { self.ci = ci }
}

private struct DroidContext {
    let clockRate: Double
    let radius: Double
    let preempt: Double
    let fadeIn: Double
    let greatWindow: Double
    let stackMultiplier: Double
    let scale: Double
}

// MARK: - calculator

private enum DroidDifficultyCalculator {
    static func starRating(of map: Beatmap) -> Double {
        let objects = makeObjects(map)
        guard !objects.isEmpty else { return 0 }

        for o in objects { computeProperties(o, objects) }

        let aim = AimSkill()
        let rhythm = RhythmSkill()
        let tap = TapSkill()
        let visual = VisualSkill()

        // Kotlin's DroidStrainSkill ignores the very first object (index -1).
        for o in objects where o.ci > 0 {
            aim.process(o, objects)
            rhythm.process(o, objects)     // sets rhythmMultiplier, which tap and visual read
            tap.process(o, objects)
            visual.process(o, objects)
        }

        let difficultyMultiplier = 0.18
        let aimDifficulty = sqrt(aim.difficultyValue()) * difficultyMultiplier
        let tapDifficulty = sqrt(tap.difficultyValue()) * difficultyMultiplier
        let visualDifficulty = sqrt(visual.difficultyValue()) * difficultyMultiplier

        let baseAim = pow(5 * max(1.0, pow(aimDifficulty, 0.8) / 0.0675) - 4, 3) / 100000
        let baseTap = pow(5 * max(1.0, tapDifficulty / 0.0675) - 4, 3) / 100000
        let baseFlashlight = 0.0
        let baseVisual = pow(visualDifficulty, 1.6) * 22.5

        let basePerformance = pow(
            pow(baseAim, 1.1) + pow(baseTap, 1.1) + pow(baseFlashlight, 1.1) + pow(baseVisual, 1.1),
            1 / 1.1)

        if basePerformance > 1e-5 {
            return 0.027 * (cbrt(100000 / pow(2.0, 1 / 1.1) * basePerformance) + 4)
        }
        return 0
    }

    // MARK: building objects

    static func makeObjects(_ map: Beatmap) -> [DObj] {
        // Stable ordering by start time, like Kotlin's sortBy.
        let sorted = map.objects.enumerated()
            .sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
            .map { $0.element }
        guard !sorted.isEmpty else { return [] }

        let cs = Double(map.cs)
        let od = Double(map.od)
        let ar = Double(map.ar < 0 ? map.od : map.ar)

        // CircleSizeCalculator.droidCSToDroidScale
        let standardCS = cs - 6.855634
        let scale = max(1e-3, (1 - 0.7 * (standardCS - 5) / 5) / 2 * 1.00041)

        // BeatmapDifficulty.difficultyRange(ar, 1800, 1200, 450)
        let preempt: Double
        if ar > 5 { preempt = 1200 + (450 - 1200) * (ar - 5) / 5 }
        else if ar < 5 { preempt = 1200 + (1200 - 1800) * (ar - 5) / 5 }
        else { preempt = 1200 }

        let ctx = DroidContext(
            clockRate: 1.0,
            radius: hitObjectRadius * scale,
            preempt: preempt,
            fadeIn: 400 * min(1.0, preempt / 450),
            greatWindow: 75 + 5 * (5 - od),
            stackMultiplier: -4,
            scale: scale)

        var result: [DObj] = []
        result.reserveCapacity(sorted.count)
        for (i, o) in sorted.enumerated() {
            let d = DObj(ci: i)
            configure(d, o, previousStart: i > 0 ? sorted[i - 1].time : nil, ctx: ctx)
            result.append(d)
        }
        return result
    }

    private static func configure(_ d: DObj, _ o: HitObject, previousStart: Double?, ctx: DroidContext) {
        d.rawStart = o.time
        d.rawEnd = o.endTime
        d.startTime = o.time / ctx.clockRate
        d.endTime = o.endTime / ctx.clockRate
        if let previousStart {
            d.deltaTime = (o.time - previousStart) / ctx.clockRate
            d.strainTime = max(d.deltaTime, minDeltaTime)
        }
        d.rawPreempt = ctx.preempt
        d.rawFadeIn = ctx.fadeIn
        d.timePreempt = ctx.preempt / ctx.clockRate
        d.radius = ctx.radius

        let offsetValue = Double(o.stackHeight) * ctx.scale * ctx.stackMultiplier
        d.stackOffset = V2(x: offsetValue, y: offsetValue)

        let position = V2(o.position)
        switch o.kind {
        case .circle:
            d.isCircle = true
            d.stackedPosition = position + d.stackOffset
            d.stackedEndPosition = d.stackedPosition
            d.fullGreatWindow = ctx.greatWindow * 2 / ctx.clockRate

        case .spinner:
            d.isSpinner = true
            d.stackedPosition = V2(x: 256, y: 192)
            d.stackedEndPosition = d.stackedPosition
            d.fullGreatWindow = 0          // EmptyHitWindow

        case let .slider(path, spans, spanDuration, tickInterval):
            d.isSlider = true
            d.path = path
            d.spanCount = max(1, spans)
            d.spanDuration = spanDuration
            d.stackedPosition = position + d.stackOffset
            d.fullGreatWindow = ctx.greatWindow * 2 / ctx.clockRate   // the slider head's window

            // Slider.endPosition: the end of the path after an odd number of spans, otherwise the start.
            let endRaw = (d.spanCount % 2 == 1) ? V2(path.points.last ?? o.position) : position
            d.stackedEndPosition = endRaw + d.stackOffset

            var list: [NestedObject] = [NestedObject(startTime: o.time, position: d.stackedPosition, isRepeat: false)]
            for span in 0..<d.spanCount {
                let spanStart = o.time + Double(span) * spanDuration
                let reversed = span % 2 == 1
                var ticks: [NestedObject] = []
                if tickInterval > 1 && spanDuration > 0 {
                    var k = 1
                    while Double(k) * tickInterval < spanDuration - 10 && k <= 5000 {
                        let progress = Double(k) * tickInterval / spanDuration
                        let tickRaw = V2(path.position(at: progress))
                        let timeProgress = reversed ? 1 - progress : progress
                        ticks.append(NestedObject(startTime: spanStart + timeProgress * spanDuration,
                                                  position: tickRaw + d.stackOffset, isRepeat: false))
                        k += 1
                    }
                }
                if reversed { ticks.reverse() }
                list.append(contentsOf: ticks)

                if span < d.spanCount - 1 {
                    // SliderEndCircle: spanIndex % 2 == 0 uses slider.endPosition, otherwise slider.position.
                    let repeatRaw = (span % 2 == 0) ? endRaw : position
                    list.append(NestedObject(startTime: o.time + Double(span + 1) * spanDuration,
                                             position: repeatRaw + d.stackOffset, isRepeat: true))
                }
            }
            let tailRaw = ((d.spanCount - 1) % 2 == 0) ? endRaw : position
            list.append(NestedObject(startTime: d.rawEnd, position: tailRaw + d.stackOffset, isRepeat: false))
            d.nested = list
        }
    }

    // MARK: DifficultyHitObject.computeProperties

    static func prev(_ all: [DObj], _ o: DObj, _ k: Int) -> DObj? {
        let i = o.ci - 1 - k
        return i >= 0 ? all[i] : nil
    }

    static func next(_ all: [DObj], _ o: DObj, _ k: Int) -> DObj? {
        let i = o.ci + 1 + k
        return i < all.count ? all[i] : nil
    }

    private static func scalingFactor(_ o: DObj) -> Double {
        var factor = normalizedRadius / o.radius
        if o.radius < 70 {
            let bonus = (70 - o.radius) / 50
            factor *= 1 + bonus * bonus
        }
        return factor
    }

    private static func endCursorPosition(_ o: DObj) -> V2 { o.lazyEndPosition ?? o.stackedPosition }

    static func computeProperties(_ o: DObj, _ all: [DObj]) {
        computeSliderCursorPosition(o)
        setDistances(o, all)
        setVisuals(o, all)
    }

    private static func computeSliderCursorPosition(_ o: DObj) {
        guard o.isSlider, o.lazyEndPosition == nil, let path = o.path else { return }

        let trackingEndTime = o.rawEnd
        // Temporary lazy end position until a real result can be derived.
        o.lazyEndPosition = o.stackedPosition

        // Very short sliders can be completed without movement.
        if abs(o.rawStart - o.rawEnd) <= 1e-7 { return }

        o.lazyTravelTime = trackingEndTime - o.rawStart

        var endTimeMin = o.lazyTravelTime / o.spanDuration
        if endTimeMin.truncatingRemainder(dividingBy: 2) >= 1 {
            endTimeMin = 1 - endTimeMin.truncatingRemainder(dividingBy: 1)
        } else {
            endTimeMin = endTimeMin.truncatingRemainder(dividingBy: 1)
        }

        o.lazyEndPosition = V2(path.position(at: endTimeMin)) + o.stackOffset

        var cursor = o.stackedPosition
        let scaling = normalizedRadius / o.radius
        let assumedSliderRadius = normalizedRadius * 1.8
        let count = o.nested.count

        if count > 1 {
            for i in 1..<count {
                let item = o.nested[i]
                var movement = item.position - cursor
                var movementLength = scaling * movement.length
                var requiredMovement = assumedSliderRadius

                if i == count - 1 {
                    let lazyMovement = (o.lazyEndPosition ?? cursor) - cursor
                    if lazyMovement.length < movement.length { movement = lazyMovement }
                    movementLength = scaling * movement.length
                } else if item.isRepeat {
                    requiredMovement = normalizedRadius
                }

                if movementLength > requiredMovement {
                    let ratio = (movementLength - requiredMovement) / movementLength
                    cursor = cursor + movement * ratio
                    movementLength *= ratio
                    o.lazyTravelDistance += movementLength
                }

                if i == count - 1 { o.lazyEndPosition = cursor }
            }
        }
    }

    private static func setDistances(_ o: DObj, _ all: [DObj]) {
        let clockRate = 1.0
        if o.isSlider {
            let repeatCount = Double(o.spanCount - 1)
            o.travelDistance = o.lazyTravelDistance * pow(1 + repeatCount / 4.0, 1 / 4.0)
            o.travelTime = max(o.lazyTravelTime / clockRate, minDeltaTime)
        }

        guard let last = prev(all, o, 0), !o.isSpinner, !last.isSpinner else { return }

        let lastCursor = endCursorPosition(last)
        let factor = scalingFactor(o)

        o.lazyJumpDistance = (o.stackedPosition * factor - lastCursor * factor).length
        o.minimumJumpTime = o.strainTime
        o.minimumJumpDistance = o.lazyJumpDistance

        if last.isSlider {
            let lastTravelTime = max(last.lazyTravelTime / clockRate, minDeltaTime)
            o.minimumJumpTime = max(o.strainTime - lastTravelTime, minDeltaTime)

            let maximumSliderRadius = normalizedRadius * 2          // droid
            let assumedSliderRadius = normalizedRadius * 1.8
            let tail = last.nested.last?.position ?? last.stackedEndPosition
            let tailJumpDistance = (tail - o.stackedPosition).length * factor

            o.minimumJumpDistance = max(0.0, min(
                o.lazyJumpDistance - (maximumSliderRadius - assumedSliderRadius),
                tailJumpDistance - maximumSliderRadius))
        }

        if let lastLast = prev(all, o, 1), !lastLast.isSpinner {
            let lastLastCursor = endCursorPosition(lastLast)
            let v1 = lastLastCursor - last.stackedPosition
            let v2 = o.stackedPosition - lastCursor
            let dot = v1.x * v2.x + v1.y * v2.y
            let det = v1.x * v2.y - v1.y * v2.x
            o.angle = abs(atan2(det, dot))
        }
    }

    // MARK: DroidDifficultyHitObject.setVisuals

    private static func applyToOverlappingFactor(_ o: DObj, distance: Double, deltaTime: Double) {
        let closeness = max(0.0, 1 - distance / (2.5 * o.radius))
        o.overlappingFactor += closeness * 7.5 / (1 + exp(0.15 * (max(deltaTime, minDeltaTime) - 75)))
    }

    private static func setVisuals(_ o: DObj, _ all: [DObj]) {
        let clockRate = 1.0
        var previousVisible: [DObj] = []
        var nextVisible: [DObj] = []

        var i = o.ci + 1
        while i < all.count {
            let other = all[i]
            i += 1
            if other.isSpinner { continue }
            if other.rawStart > o.rawEnd + o.rawPreempt { break }
            nextVisible.append(other)
        }

        // Kotlin walks previous(0) ... previous(index - 1), i.e. beatmap positions ci-1 down to 1.
        var j = o.ci - 1
        while j >= 1 {
            let p = all[j]
            j -= 1
            if p.isSpinner { continue }
            if p.rawStart >= o.rawStart { continue }
            if p.rawStart < o.rawStart - o.rawPreempt { break }
            previousVisible.append(p)
        }

        for p in previousVisible {
            let distance = o.stackedPosition.distance(to: p.stackedEndPosition)
            let delta = o.startTime - p.rawEnd / clockRate
            applyToOverlappingFactor(o, distance: distance, deltaTime: delta)
        }

        for n in nextVisible {
            let distance = n.stackedPosition.distance(to: o.stackedEndPosition)
            let delta = n.rawStart - o.rawEnd
            if delta >= 0 { o.noteDensity += 1 - delta / o.rawPreempt }
            applyToOverlappingFactor(o, distance: distance, deltaTime: delta / clockRate)
        }
    }

    // MARK: shared helpers used by skills

    /// DroidDifficultyHitObject.isOverlapping
    static func isOverlapping(_ o: DObj, _ all: [DObj], considerDistance: Bool) -> Bool {
        if o.isSpinner { return false }
        guard let previous = prev(all, o, 0), !previous.isSpinner else { return false }
        if o.deltaTime >= 5 { return false }

        if considerDistance {
            var distance = previous.stackedEndPosition.distance(to: o.stackedPosition)
            if let lazy = previous.lazyEndPosition {
                distance = min(distance, lazy.distance(to: o.stackedPosition))
            }
            return distance <= 2 * o.radius
        }
        return true
    }

    /// DifficultyHitObject.doubletapness
    static func doubletapness(_ o: DObj, _ all: [DObj]) -> Double {
        guard let following = next(all, o, 0) else { return 1.0 }
        let currentDelta = max(1.0, o.deltaTime)
        let nextDelta = max(1.0, following.deltaTime)
        let difference = abs(nextDelta - currentDelta)
        let speedRatio = currentDelta / max(currentDelta, difference)
        let windowRatio = pow(min(1.0, currentDelta / o.fullGreatWindow), 2)
        return 1 - pow(speedRatio, 1 - windowRatio)
    }

    /// DifficultyHitObject.opacityAt with no mods.
    static func opacity(of o: DObj, at time: Double) -> Double {
        if time > o.rawStart { return 0 }
        let fadeInStart = o.rawStart - o.rawPreempt
        let value = (time - fadeInStart) / o.rawFadeIn
        return min(1.0, max(0.0, value))
    }
}

// MARK: - strain skills

private final class StrainTracker {
    private var peaks: [Double] = []
    private var currentPeak = 0.0
    private var sectionEnd = 0.0
    private let sectionLength = 400.0

    /// Starts new sections until the object fits; `initial` gives the carried-over strain at a section start.
    func advance(to o: DObj, first: Bool, initial: (Double) -> Double) {
        if first { sectionEnd = o.startTime }
        while o.startTime > sectionEnd {
            peaks.append(currentPeak)
            currentPeak = initial(sectionEnd)
            sectionEnd += sectionLength
        }
    }

    func record(_ value: Double) { currentPeak = max(value, currentPeak) }

    func difficultyValue(starsPerDouble: Double, reducedSectionCount: Int, reducedSectionBaseline: Double) -> Double {
        var all = peaks
        all.append(currentPeak)
        reduceHighest(&all, count: reducedSectionCount, baseline: reducedSectionBaseline)

        let log2Value = log2(starsPerDouble)
        var sum = 0.0
        for strain in all { sum += pow(strain, 1 / log2Value) }
        return pow(sum, log2Value)
    }

    private func reduceHighest(_ strains: inout [Double], count: Int, baseline: Double) {
        let size = min(strains.count, count)
        if size == 0 { return }
        var indices = [Int](repeating: -1, count: size)

        for i in 0..<strains.count {
            let strain = strains[i]
            let lowestIndex = indices[size - 1]
            let lowest = lowestIndex > -1 ? strains[lowestIndex] : 0.0
            if strain <= lowest { continue }

            var insertion = -1
            for (slot, index) in indices.enumerated() {
                let existing = index > -1 ? strains[index] : 0.0
                if strain > existing { insertion = slot; break }
            }
            if insertion < 0 { continue }

            var j = size - 1
            while j >= insertion + 1 {
                indices[j] = indices[j - 1]
                j -= 1
            }
            indices[insertion] = i
        }

        for slot in 0..<size {
            let index = indices[slot]
            if index == -1 { continue }
            let amount = Double(slot) / Double(count)
            let scale = log10(1.0 + 9.0 * amount)                       // Interpolation.linear(1, 10, amount)
            strains[index] *= baseline + (1.0 - baseline) * scale       // Interpolation.linear(baseline, 1, scale)
        }
    }
}

private func strainDecay(_ base: Double, _ ms: Double) -> Double { pow(base, ms / 1000) }

private final class AimSkill {
    private let tracker = StrainTracker()
    private var currentStrain = 0.0
    private let skillMultiplier = 26.5
    private let decayBase = 0.15

    func process(_ o: DObj, _ all: [DObj]) {
        tracker.advance(to: o, first: o.ci == 1) { time in
            let previous = DroidDifficultyCalculator.prev(all, o, 0)
            return self.currentStrain * strainDecay(self.decayBase, time - (previous?.startTime ?? 0))
        }
        currentStrain *= strainDecay(decayBase, o.deltaTime)
        currentStrain += evaluate(o, all) * skillMultiplier
        tracker.record(currentStrain)
    }

    func difficultyValue() -> Double {
        tracker.difficultyValue(starsPerDouble: 1.05, reducedSectionCount: 10, reducedSectionBaseline: 0.75)
    }

    // DroidAimEvaluator
    private func evaluate(_ current: DObj, _ all: [DObj]) -> Double {
        if current.isSpinner || DroidDifficultyCalculator.isOverlapping(current, all, considerDistance: true) { return 0 }
        return snapAimStrain(current, all) + flowAimStrain(current, all)
    }

    private func wideAngleBonus(_ angle: Double) -> Double { smoothstep(angle, radians(40), radians(140)) }
    private func acuteAngleBonus(_ angle: Double) -> Double { smoothstep(angle, radians(140), radians(40)) }

    private func snapAimStrain(_ current: DObj, _ all: [DObj]) -> Double {
        // Kotlin: current.index <= 1, i.e. the first three objects.
        guard current.ci > 2,
              let last = DroidDifficultyCalculator.prev(all, current, 0), !last.isSpinner,
              let lastLast = DroidDifficultyCalculator.prev(all, current, 1), !current.isSpinner else { return 0 }

        let radius = normalizedRadius
        let diameter = normalizedDiameter

        var currentVelocity = current.lazyJumpDistance / current.strainTime

        if last.isSlider {
            let travelVelocity = last.travelDistance / last.travelTime
            let movementVelocity = current.minimumJumpDistance / current.minimumJumpTime
            currentVelocity = max(currentVelocity, movementVelocity + travelVelocity)
        }

        var prevVelocity = last.lazyJumpDistance / last.strainTime

        if lastLast.isSlider {
            let travelVelocity = lastLast.travelDistance / lastLast.travelTime
            let movementVelocity = last.minimumJumpDistance / last.minimumJumpTime
            prevVelocity = max(prevVelocity, movementVelocity + travelVelocity)
        }

        var wideBonus = 0.0
        var acuteBonus = 0.0
        var sliderBonus = 0.0
        var velocityChangeBonus = 0.0
        var wiggleBonus = 0.0

        var strain = currentVelocity

        if max(current.strainTime, last.strainTime) < 1.25 * min(current.strainTime, last.strainTime),
           let currentAngle = current.angle, let lastAngle = last.angle {
            let angleBonus = min(currentVelocity, prevVelocity)
            wideBonus = wideAngleBonus(currentAngle)
            acuteBonus = acuteAngleBonus(currentAngle)

            wideBonus *= 1 - min(wideBonus, pow(wideAngleBonus(lastAngle), 3))
            acuteBonus *= 0.08 + 0.92 * (1 - min(acuteBonus, pow(acuteAngleBonus(lastAngle), 3)))

            wideBonus *= angleBonus * smootherstep(current.lazyJumpDistance, 0.0, diameter)

            acuteBonus *= angleBonus
                * smootherstep(millisecondsToBPM(current.strainTime, 2), 300.0, 400.0)
                * smootherstep(current.lazyJumpDistance, diameter, diameter * 2.0)

            wiggleBonus = angleBonus
                * smootherstep(current.lazyJumpDistance, radius, diameter)
                * pow(reverseLinear(current.lazyJumpDistance, diameter * 3.0, diameter), 1.8)
                * smootherstep(currentAngle, radians(110), radians(60))
                * smootherstep(last.lazyJumpDistance, radius, diameter)
                * pow(reverseLinear(last.lazyJumpDistance, diameter * 3.0, diameter), 1.8)
                * smootherstep(lastAngle, radians(110), radians(60))
        }

        if max(prevVelocity, currentVelocity) != 0.0 {
            prevVelocity = (last.lazyJumpDistance + lastLast.travelDistance) / last.strainTime
            currentVelocity = (current.lazyJumpDistance + last.travelDistance) / current.strainTime

            let ratioBase = sin(Double.pi / 2 * abs(prevVelocity - currentVelocity) / max(prevVelocity, currentVelocity))
            let distanceRatio = pow(ratioBase, 2.0)

            let overlapVelocityBuff = min(125 / min(current.strainTime, last.strainTime), abs(prevVelocity - currentVelocity))

            velocityChangeBonus = overlapVelocityBuff * distanceRatio
            velocityChangeBonus *= pow(min(current.strainTime, last.strainTime) / max(current.strainTime, last.strainTime), 2.0)
        }

        if last.isSlider {
            sliderBonus = last.travelDistance / last.travelTime
        }

        strain += wiggleBonus * 1.02
        strain += max(acuteBonus * 2.6, wideBonus * 1.5 + velocityChangeBonus * 0.75)
        strain += pow(1 + sliderBonus * 1.35, 1.25) - 1       // withSliders

        return strain
    }

    private func flowAimStrain(_ current: DObj, _ all: [DObj]) -> Double {
        let minSpeedBonus = 75.0
        var speedBonus = 1.0
        if current.strainTime < minSpeedBonus {
            let t = (minSpeedBonus - current.strainTime) / 40
            speedBonus += 0.75 * t * t
        }

        let travelDistance = DroidDifficultyCalculator.prev(all, current, 0)?.travelDistance ?? 0.0
        let singleSpacing = 100.0
        let shortDistancePenalty = pow(min(singleSpacing, travelDistance + current.minimumJumpDistance) / singleSpacing, 3.5)

        return 200 * speedBonus * shortDistancePenalty / current.strainTime
    }
}

private struct IslandKey: Hashable {
    let delta: Int
    let count: Int
}

/// Rhythm island (see Island.kt). Equality is approximate, hashing is exact, as in the Kotlin class.
private struct Island {
    var delta = Int.max
    var deltaCount = 0
    let epsilon: Double

    init(epsilon: Double) { self.epsilon = epsilon }

    init(delta: Int, epsilon: Double) {
        self.epsilon = epsilon
        self.delta = max(delta, Int(minDeltaTime))
        self.deltaCount = 1
    }

    mutating func addDelta(_ value: Int) {
        if delta == Int.max { delta = max(value, Int(minDeltaTime)) }
        deltaCount += 1
    }

    func isSimilarPolarity(_ other: Island) -> Bool { deltaCount % 2 == other.deltaCount % 2 }

    func equals(_ other: Island) -> Bool {
        abs(Double(delta) - Double(other.delta)) < epsilon && deltaCount == other.deltaCount
    }

    var key: IslandKey { IslandKey(delta: delta, count: deltaCount) }
}

private final class RhythmSkill {
    func process(_ o: DObj, _ all: [DObj]) {
        o.rhythmMultiplier = evaluate(o, all)
    }

    // DroidRhythmEvaluator (useSliderAccuracy = false: no ScoreV2 mod)
    private func evaluate(_ current: DObj, _ all: [DObj]) -> Double {
        let historyTimeMax = 5.0 * 1000
        let historyObjectsMax = 32
        let overallMultiplier = 0.95
        let ratioMultiplier = 12.0

        if current.isSpinner || DroidDifficultyCalculator.isOverlapping(current, all, considerDistance: false) { return 1.0 }

        let epsilon = current.fullGreatWindow * 0.3
        var rhythmComplexitySum = 0.0

        var island = Island(epsilon: epsilon)
        var previousIsland = Island(epsilon: epsilon)
        var islandCounts: [IslandKey: Int] = [:]

        var startRatio = 0.0
        var firstDeltaSwitch = false
        var rhythmStart = 0

        let historicalNoteCount = min(current.ci - 1, historyObjectsMax)

        var validPrevious: [DObj] = []
        if historicalNoteCount > 0 {
            for i in 0..<historicalNoteCount {
                guard let p = DroidDifficultyCalculator.prev(all, current, i) else { break }
                if !DroidDifficultyCalculator.isOverlapping(p, all, considerDistance: false) {
                    validPrevious.append(p)
                }
            }
        }

        while rhythmStart < validPrevious.count - 2
                && current.startTime - validPrevious[rhythmStart].startTime < historyTimeMax {
            rhythmStart += 1
        }

        var i = rhythmStart
        while i >= 1 {
            defer { i -= 1 }
            guard let currentObject = DroidDifficultyCalculator.prev(all, current, i - 1),
                  let prevObject = DroidDifficultyCalculator.prev(all, current, i),
                  let lastObject = DroidDifficultyCalculator.prev(all, current, i + 1) else { continue }

            let timeDecay = (historyTimeMax - (current.startTime - currentObject.startTime)) / historyTimeMax
            let noteDecay = Double(historicalNoteCount - i) / Double(historicalNoteCount)
            let currentHistoricalDecay = min(noteDecay, timeDecay)

            let currentDelta = currentObject.strainTime
            let prevDelta = prevObject.strainTime
            let lastDelta = lastObject.strainTime

            let deltaDifferenceRatio = min(prevDelta, currentDelta) / max(prevDelta, currentDelta)
            let currentRatio = 1 + ratioMultiplier * min(0.5, pow(sin(Double.pi / deltaDifferenceRatio), 2))

            let fraction = max(prevDelta / currentDelta, currentDelta / prevDelta)
            let fractionMultiplier = min(1.0, max(0.0, 2 - fraction / 8))

            let windowPenalty = min(1.0, max(0.0, (abs(prevDelta - currentDelta) - epsilon) / epsilon))

            var effectiveRatio = windowPenalty * currentRatio * fractionMultiplier

            if firstDeltaSwitch {
                if abs(prevDelta - currentDelta) < epsilon {
                    island.addDelta(Int(currentDelta))
                } else {
                    // BPM change into a slider is an easy accuracy window.
                    if currentObject.isSlider { effectiveRatio /= 8 }
                    // BPM change out of a slider is easier than circle -> circle.
                    if prevObject.isSlider { effectiveRatio *= 0.3 }

                    // Repeated island polarity (2 -> 4, 3 -> 5).
                    if island.isSimilarPolarity(previousIsland) { effectiveRatio /= 2 }

                    if lastDelta > prevDelta + epsilon && prevDelta > currentDelta + epsilon { effectiveRatio /= 8 }

                    // Repeated island size (triplet -> triplet).
                    if previousIsland.deltaCount == island.deltaCount { effectiveRatio /= 2 }

                    let key = island.key
                    if let known = islandCounts[key] {
                        var count = known
                        // Only count islands that go one after another.
                        if previousIsland.equals(island) {
                            count += 1
                            islandCounts[key] = count
                        }
                        let exponent = logistic(Double(island.delta), 58.33, 0.24, 2.75)
                        effectiveRatio *= min(3.0 / Double(count), pow(1.0 / Double(count), exponent))
                    } else {
                        islandCounts[key] = 1
                    }

                    // Scale down the difficulty if the object is doubletappable.
                    effectiveRatio *= 1 - DroidDifficultyCalculator.doubletapness(prevObject, all) * 0.75

                    rhythmComplexitySum += sqrt(effectiveRatio * startRatio) * currentHistoricalDecay

                    startRatio = effectiveRatio
                    previousIsland = island

                    if prevDelta + epsilon < currentDelta {
                        // Slowing down: stop counting. If speeding up, keep counting the island.
                        firstDeltaSwitch = false
                    }

                    island = Island(delta: Int(currentDelta), epsilon: epsilon)
                }
            } else if prevDelta > currentDelta + epsilon {
                // Speeding up: begin counting an island until the speed changes again.
                firstDeltaSwitch = true

                if currentObject.isSlider { effectiveRatio *= 0.6 }
                if prevObject.isSlider { effectiveRatio *= 0.6 }

                startRatio = effectiveRatio
                island = Island(delta: Int(currentDelta), epsilon: epsilon)
            }
        }

        return sqrt(4 + rhythmComplexitySum * overallMultiplier) / 2
    }
}

private final class TapSkill {
    private let tracker = StrainTracker()
    private var currentStrain = 0.0
    private var currentRhythm = 0.0
    private let skillMultiplier = 1.375
    private let decayBase = 0.3

    func process(_ o: DObj, _ all: [DObj]) {
        tracker.advance(to: o, first: o.ci == 1) { time in
            let previous = DroidDifficultyCalculator.prev(all, o, 0)
            return self.currentStrain * self.currentRhythm * strainDecay(self.decayBase, time - (previous?.startTime ?? 0))
        }
        currentStrain *= strainDecay(decayBase, o.strainTime)
        currentStrain += evaluate(o, all) * skillMultiplier
        currentRhythm = o.rhythmMultiplier
        tracker.record(currentStrain * currentRhythm)
    }

    func difficultyValue() -> Double {
        tracker.difficultyValue(starsPerDouble: 1.1, reducedSectionCount: 10, reducedSectionBaseline: 0.75)
    }

    // DroidTapEvaluator (considerCheesability = true, no strain time cap)
    private func evaluate(_ current: DObj, _ all: [DObj]) -> Double {
        if current.isSpinner || DroidDifficultyCalculator.isOverlapping(current, all, considerDistance: false) { return 0 }

        let doubletapness = 1 - DroidDifficultyCalculator.doubletapness(current, all)

        let minSpeedBonus = 75.0
        var speedBonus = 1.0
        if current.strainTime < minSpeedBonus {
            let e = erf((minSpeedBonus - current.strainTime) / 40)
            speedBonus += 0.75 * e * e
        }

        return speedBonus * pow(doubletapness, 1.5) * 1000 / current.strainTime
    }
}

private final class VisualSkill {
    private let tracker = StrainTracker()
    private var currentStrain = 0.0
    private var currentRhythm = 0.0
    private let skillMultiplier = 11.2
    private let decayBase = 0.1

    func process(_ o: DObj, _ all: [DObj]) {
        tracker.advance(to: o, first: o.ci == 1) { time in
            let previous = DroidDifficultyCalculator.prev(all, o, 0)
            return self.currentStrain * self.currentRhythm * strainDecay(self.decayBase, time - (previous?.startTime ?? 0))
        }
        currentStrain *= strainDecay(decayBase, o.deltaTime)
        currentStrain += evaluate(o, all) * skillMultiplier
        currentRhythm = o.rhythmMultiplier
        tracker.record(currentStrain * currentRhythm)
    }

    func difficultyValue() -> Double {
        tracker.difficultyValue(starsPerDouble: 1.025, reducedSectionCount: 10, reducedSectionBaseline: 0.75)
    }

    // DroidVisualEvaluator (no mods, withSliders = true)
    private func evaluate(_ current: DObj, _ all: [DObj]) -> Double {
        if current.isSpinner
            || DroidDifficultyCalculator.isOverlapping(current, all, considerDistance: true)
            || current.ci == 1 { return 0 }

        var strain = min(20.0, pow(current.noteDensity, 2))

        let history = min(current.ci - 1, 10)
        if history > 0 {
            for i in 0..<history {
                guard let previous = DroidDifficultyCalculator.prev(all, current, i) else { break }
                if previous.isSpinner || DroidDifficultyCalculator.isOverlapping(previous, all, considerDistance: true) { continue }
                if current.startTime - previous.endTime > current.timePreempt { break }
                strain += (1 - DroidDifficultyCalculator.opacity(of: current, at: previous.rawStart)) / 4
            }
        }

        if current.timePreempt < 400 {
            strain += pow(400 - current.timePreempt, 1.35) / 100
        }

        strain /= 10 * (1 + current.overlappingFactor)

        if current.isSlider {
            let scalingFactor = 50 / current.radius
            let pixelTravelDistance = current.lazyTravelDistance / scalingFactor
            let currentVelocity = pixelTravelDistance / current.travelTime
            let spanTravelDistance = pixelTravelDistance / Double(current.spanCount)

            strain += min(6.0, currentVelocity * 1.5) * (spanTravelDistance / 100)

            var cumulativeStrainTime = 0.0
            let sliderHistory = min(current.ci - 1, 4)
            if sliderHistory > 0 {
                for i in 0..<sliderHistory {
                    guard let last = DroidDifficultyCalculator.prev(all, current, i) else { break }
                    cumulativeStrainTime += last.strainTime

                    if !last.isSlider || DroidDifficultyCalculator.isOverlapping(last, all, considerDistance: true) { continue }

                    let lastPixelTravelDistance = last.lazyTravelDistance / scalingFactor
                    let lastVelocity = lastPixelTravelDistance / last.travelTime
                    let lastSpanTravelDistance = lastPixelTravelDistance / Double(last.spanCount)

                    strain += min(10.0, 2.5 * abs(currentVelocity - lastVelocity))
                        * (lastSpanTravelDistance / 125)
                        * min(1.0, 300 / cumulativeStrainTime)
                }
            }
        }

        return strain
    }
}
