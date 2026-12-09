import UIKit

struct TimingPoint {
    var time: Double
    var beatLength: Double      // negative values are slider velocity multipliers
    var sampleSet: Int
    var sampleIndex: Int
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
    var edgeSounds: [Int] = []
    var normalBank = 0, additionBank = 0, sampleIndex = 0
    var sampleVolume: Float = 0
    var stackHeight = 0

    var isSpinner: Bool { if case .spinner = kind { return true }; return false }
    var isSlider: Bool { if case .slider = kind { return true }; return false }

    var endTime: Double {
        switch kind {
        case .circle: return time
        case let .slider(_, spans, spanDuration, _): return time + Double(spans) * spanDuration
        case let .spinner(end): return end
        }
    }

    var endPosition: CGPoint {
        if case let .slider(path, spans, _, _) = kind, spans % 2 == 1 { return path.points.last ?? position }
        return position
    }
}

struct Beatmap {
    var url: URL
    var formatVersion = 14
    var audioFile = ""
    var background: String?
    var videoFile: String?
    var videoOffset: Double = 0
    var title = "", artist = "", titleUnicode = "", artistUnicode = "", creator = "", version = "", tags = ""
    var setID = 0
    var previewTime: Double = -1
    var defaultSampleSet = 1
    var stackLeniency = 0.7
    var hp: Float = 5, cs: Float = 5, od: Float = 5, ar: Float = -1
    var sliderMultiplier = 1.4, tickRate = 1.0
    var timing: [TimingPoint] = []
    var colors: [UIColor] = []
    var breaks: [(start: Double, end: Double)] = []
    var objects: [HitObject] = []

    var folder: URL { url.deletingLastPathComponent() }

    var bpm: Double {
        let beat = timing.first(where: \.uninherited)?.beatLength ?? 500
        return beat > 0 ? 60000 / beat : 120
    }

    var length: Double { (objects.last?.endTime ?? 0) - (objects.first?.time ?? 0) }

    /// Combo the player can reach: circles and spinners count once, sliders count head, ticks, repeats and end.
    var maxCombo: Int {
        objects.reduce(0) { total, o in
            if case let .slider(_, spans, spanDuration, tickInterval) = o.kind {
                let ticks = tickInterval > 1 ? max(0, Int((spanDuration - 10) / tickInterval + 0.9999) - 1) : 0
                return total + 1 + spans * (ticks + 1)
            }
            return total + 1
        }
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
        guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { throw ParseError.unreadable }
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
                if key == "PreviewTime" { map.previewTime = Double(value) ?? -1 }
                if key == "StackLeniency" { map.stackLeniency = Double(value) ?? 0.7 }
            case "[Metadata]":
                if key == "Title" { map.title = value }
                if key == "TitleUnicode" { map.titleUnicode = value }
                if key == "Artist" { map.artist = value }
                if key == "ArtistUnicode" { map.artistUnicode = value }
                if key == "Creator" { map.creator = value }
                if key == "Version" { map.version = value }
                if key == "Tags" { map.tags = value }
                if key == "BeatmapSetID" { map.setID = Int(value) ?? 0 }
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
                if map.background == nil, let name = BeatmapFiles.backgroundName(fromEventLine: line),
                   !["mp4", "avi", "flv", "mov", "wmv", "m4v", "webm"].contains((name as NSString).pathExtension.lowercased()) {
                    map.background = name
                }
                if map.videoFile == nil, parts.count >= 3 {
                    let eventType = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
                    if eventType == "video" || eventType == "1" {
                        let start = Double(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
                        let raw = parts[2].trimmingCharacters(in: .whitespaces)
                            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                            .replacingOccurrences(of: "\\", with: "/")
                        if !raw.isEmpty {
                            map.videoFile = raw
                            map.videoOffset = start
                        }
                    }
                }
                if parts.count >= 3, parts[0] == "2" || parts[0] == "Break",
                   let s = Double(parts[1]), let e = Double(parts[2]) {
                    map.breaks.append((s, e))
                }
            case "[TimingPoints]":
                guard parts.count >= 2, let t = Double(parts[0]), let beat = Double(parts[1]) else { continue }
                map.timing.append(TimingPoint(
                    time: t, beatLength: beat,
                    sampleSet: parts.count > 3 ? Int(parts[3]) ?? 0 : 0,
                    sampleIndex: parts.count > 4 ? Int(parts[4]) ?? 0 : 0,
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
        map.applyStacking()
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
            var extras: String?
            var edgeSounds: [Int] = []
            if type & 8 != 0 {
                guard p.count > 5, let end = Double(p[5]) else { continue }
                kind = .spinner(endTime: end + offset)
                extras = p.count > 6 ? p[6] : nil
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
                if p.count > 8 { edgeSounds = p[8].split(separator: "|").compactMap { Int($0) } }
                extras = p.count > 10 ? p[10] : nil
            } else {
                kind = .circle
                extras = p.count > 5 ? p[5] : nil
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
            var object = HitObject(position: CGPoint(x: x, y: y), time: time, kind: kind,
                                   comboNumber: number, comboColor: color, endsCombo: false,
                                   hitSound: Int(p[4]) ?? 0)
            object.edgeSounds = edgeSounds
            if let extras {
                let e = extras.split(separator: ":", omittingEmptySubsequences: false).compactMap { Int($0) }
                if e.count >= 3 { object.normalBank = e[0]; object.additionBank = e[1]; object.sampleIndex = e[2] }
                if e.count >= 4 { object.sampleVolume = Float(e[3]) / 100 }
            }
            objects.append(object)
        }
        if !objects.isEmpty { objects[objects.count - 1].endsCombo = true }
    }

    /// Circles at (almost) the same place shortly after each other are drawn slightly offset.
    private mutating func applyStacking() {
        let preempt = Difficulty(map: self, mods: Mods()).preempt
        let threshold = preempt * stackLeniency
        guard objects.count > 1 else { return }
        for i in stride(from: objects.count - 1, to: 0, by: -1) {
            guard objects[i].stackHeight == 0, !objects[i].isSpinner else { continue }
            var current = i
            var n = i - 1
            while n >= 0 {
                if objects[n].isSpinner { n -= 1; continue }
                if objects[current].time - objects[n].endTime > threshold { break }
                let a = objects[n].endPosition, b = objects[current].position
                if hypot(a.x - b.x, a.y - b.y) < 3 {
                    objects[n].stackHeight = objects[current].stackHeight + 1
                    current = n
                }
                n -= 1
            }
        }
    }

    // MARK: rough difficulty estimate

    /// A strain-based estimate, NOT the official osu!droid star rating.
    func estimatedStars() -> Double {
        let radius = 54.4 - 4.48 * Double(cs - 5)
        let scaling = 50 / radius
        func skill(_ values: [(Double, Double)], decay: Double, multiplier: Double) -> Double {
            guard let first = values.first else { return 0 }
            var current = 0.0, previous = first.0, sectionStart = first.0
            var section: [Double] = [], peaks: [Double] = []
            for (time, value) in values {
                current = current * pow(decay, (time - previous) / 1000) + value * multiplier
                previous = time
                section.append(current)
                if time - sectionStart >= 400 {
                    peaks.append(section.max() ?? 0)
                    section = [current]
                    sectionStart = time
                }
            }
            peaks.append(section.max() ?? 0)
            var weight = 1.0, total = 0.0
            for p in peaks.sorted(by: >) { total += p * weight; weight *= 0.9 }
            return total.squareRoot() * 0.0675
        }
        var aim: [(Double, Double)] = [], speed: [(Double, Double)] = []
        for i in 1..<max(1, objects.count) {
            let a = objects[i - 1], b = objects[i]
            if b.isSpinner || a.isSpinner { continue }
            let dt = max(50, b.time - a.time)
            let dist = hypot(b.position.x - a.endPosition.x, b.position.y - a.endPosition.y) * scaling
            aim.append((b.time, dist / dt))
            speed.append((b.time, 1000 / dt / 100))
        }
        let a = skill(aim, decay: 0.15, multiplier: 26.25)
        let s = skill(speed, decay: 0.3, multiplier: 1.4)
        return max(0, 1.7 * a + 2.5 * s)
    }
}

extension Beatmap {
    var titleDisplay: String { !Settings.shared.romanized && !titleUnicode.isEmpty ? titleUnicode : title }
    var artistDisplay: String { !Settings.shared.romanized && !artistUnicode.isEmpty ? artistUnicode : artist }
}

extension Beatmap {
    /// A map with only difficulty values, used to preview mod-adjusted stats in the song list.
    static func stub(cs: Float, ar: Float, od: Float, hp: Float) -> Beatmap {
        var map = Beatmap(url: URL(fileURLWithPath: "/"))
        map.cs = cs; map.ar = ar; map.od = od; map.hp = hp
        return map
    }
}
