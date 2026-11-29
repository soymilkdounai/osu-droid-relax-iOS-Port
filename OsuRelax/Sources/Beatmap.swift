import UIKit

struct TimingPoint {
    var time: Double
    var beatLength: Double      // negative values are slider velocity multipliers
    var sampleSet: Int
    var volume: Float
    var uninherited: Bool
}

struct HitObject {
    enum Kind {
        case circle
        case slider(path: SliderPath, spans: Int, spanDuration: Double, tickInterval: Double)
        case spinner(endTime: Double)
    }
    var position: CGPoint       // osu! pixels, 512 x 384, y down
    var time: Double            // milliseconds
    var kind: Kind
    var comboNumber: Int
    var comboColor: Int
    var endsCombo: Bool
    var hitSound: Int
}

struct Beatmap {
    var url: URL
    var formatVersion = 14
    var audioFile = ""
    var background: String?
    var title = "", artist = "", creator = "", version = ""
    var defaultSampleSet = 1
    var hp: Float = 5, cs: Float = 5, od: Float = 5, ar: Float = -1
    var sliderMultiplier = 1.4, tickRate = 1.0
    var timing: [TimingPoint] = []
    var colors: [UIColor] = []
    var objects: [HitObject] = []

    /// Milliseconds an object is visible before its hit time.
    var preempt: Double {
        let a = Double(ar)
        return a < 5 ? 1200 + 600 * (5 - a) / 5 : 1200 - 750 * (a - 5) / 5
    }

    func timingPoint(at time: Double) -> TimingPoint? {
        timing.last(where: { $0.time <= time }) ?? timing.first
    }

    enum ParseError: LocalizedError {
        case unreadable, unsupportedMode
        var errorDescription: String? {
            self == .unreadable ? "The beatmap could not be read." : "Only osu!standard beatmaps are supported."
        }
    }

    static func load(_ url: URL) throws -> Beatmap {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw ParseError.unreadable }
        var map = Beatmap(url: url)
        var section = ""
        var rawObjects: [[String]] = []

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("//") { continue }
            if line.hasPrefix("[") { section = line; continue }
            if let r = line.range(of: "osu file format v") {
                map.formatVersion = Int(line[r.upperBound...]) ?? 14
                continue
            }
            let parts = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            var key = "", value = ""
            if let colon = line.firstIndex(of: ":") {
                key = line[..<colon].trimmingCharacters(in: .whitespaces)
                value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            switch section {
            case "[General]":
                if key == "AudioFilename" { map.audioFile = value }
                if key == "Mode", value != "0" { throw ParseError.unsupportedMode }
                if key == "SampleSet" { map.defaultSampleSet = value == "Soft" ? 2 : value == "Drum" ? 3 : 1 }
            case "[Metadata]":
                if key == "Title" { map.title = value }
                if key == "Artist" { map.artist = value }
                if key == "Creator" { map.creator = value }
                if key == "Version" { map.version = value }
            case "[Difficulty]":
                let v = Float(value) ?? 5
                switch key {
                case "HPDrainRate": map.hp = v
                case "CircleSize": map.cs = v
                case "OverallDifficulty": map.od = v
                case "ApproachRate": map.ar = v
                case "SliderMultiplier": map.sliderMultiplier = Double(value) ?? 1.4
                case "SliderTickRate": map.tickRate = Double(value) ?? 1
                default: break
                }
            case "[Events]":
                if parts.count >= 3, parts[0] == "0" {
                    map.background = parts[2].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                }
            case "[TimingPoints]":
                guard parts.count >= 2, let t = Double(parts[0]), let beat = Double(parts[1]) else { continue }
                map.timing.append(TimingPoint(
                    time: t, beatLength: beat,
                    sampleSet: parts.count > 3 ? Int(parts[3]) ?? 0 : 0,
                    volume: parts.count > 5 ? (Float(parts[5]) ?? 100) / 100 : 1,
                    uninherited: parts.count > 6 ? parts[6] != "0" : beat > 0))
            case "[Colours]":
                let rgb = value.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                if key.hasPrefix("Combo"), rgb.count >= 3 {
                    map.colors.append(UIColor(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255, alpha: 1))
                }
            case "[HitObjects]":
                rawObjects.append(parts)
            default: break
            }
        }
        if map.ar < 0 { map.ar = map.od }
        // Stable sort: at equal times the uninherited point stays first.
        map.timing = map.timing.enumerated()
            .sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
        map.parseObjects(rawObjects)
        guard !map.objects.isEmpty, !map.audioFile.isEmpty else { throw ParseError.unreadable }
        return map
    }

    private mutating func parseObjects(_ raw: [[String]]) {
        let offset: Double = formatVersion < 5 ? 24 : 0
        var number = 0, color = 0, forceNewCombo = true
        for p in raw {
            guard p.count >= 5, let x = Double(p[0]), let y = Double(p[1]),
                  let t = Double(p[2]), let type = Int(p[3]) else { continue }
            let time = t + offset
            let kind: HitObject.Kind
            if type & 8 != 0 {
                guard p.count > 5, let end = Double(p[5]) else { continue }
                kind = .spinner(endTime: end + offset)
            } else if type & 2 != 0 {
                guard p.count >= 8, let spans = Int(p[6]), let length = Double(p[7]), length > 0 else { continue }
                let tokens = p[5].split(separator: "|").map(String.init)
                var points = [CGPoint(x: x, y: y)]
                for token in tokens.dropFirst() {
                    let c = token.split(separator: ":").compactMap { Double($0) }
                    if c.count == 2 { points.append(CGPoint(x: c[0], y: c[1])) }
                }
                var beat = timing.first(where: \.uninherited)?.beatLength ?? 500
                var velocity = 1.0
                for tp in timing where tp.time <= time + 1 {
                    if tp.uninherited { beat = tp.beatLength; velocity = 1 }
                    else if tp.beatLength < 0 { velocity = min(10, max(0.1, -100 / tp.beatLength)) }
                }
                let pixelsPerBeat = 100 * sliderMultiplier * velocity
                let spanDuration = length / pixelsPerBeat * beat
                let tickDistance = (formatVersion < 8 ? 100 * sliderMultiplier : pixelsPerBeat) / tickRate
                kind = .slider(path: SliderPath(type: tokens.first ?? "B", points: points, length: length),
                               spans: max(1, spans), spanDuration: spanDuration,
                               tickInterval: spanDuration * tickDistance / length)
            } else {
                kind = .circle
            }

            let isSpinner = type & 8 != 0
            if forceNewCombo || (type & 4 != 0 && !isSpinner) {
                if !objects.isEmpty {
                    objects[objects.count - 1].endsCombo = true
                    color += 1 + (type >> 4 & 7)
                }
                number = 0
            }
            forceNewCombo = isSpinner
            number += 1
            objects.append(HitObject(position: CGPoint(x: x, y: y), time: time, kind: kind,
                                     comboNumber: number, comboColor: color, endsCombo: false,
                                     hitSound: Int(p[4]) ?? 0))
        }
        if !objects.isEmpty { objects[objects.count - 1].endsCombo = true }
    }
}
