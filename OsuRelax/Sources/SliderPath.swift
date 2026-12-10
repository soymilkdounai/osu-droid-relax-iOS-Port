import UIKit

/// Slider curve flattened to a polyline and trimmed or extended to the beatmap's pixel length.
struct SliderPath {
    private(set) var points: [CGPoint] = []
    private var distances: [CGFloat] = []

    init(type: String, points control: [CGPoint], length: Double) {
        var raw: [CGPoint]
        switch type {
        case "L": raw = control
        case "P" where control.count == 3: raw = Self.arc(control) ?? Self.bezier(control)
        case "C": raw = Self.catmull(control)
        default:
            // A repeated control point starts a new Bezier segment.
            raw = []
            var segment: [CGPoint] = []
            for (i, p) in control.enumerated() {
                segment.append(p)
                if i == control.count - 1 || control[i + 1] == p {
                    raw += Self.bezier(segment)
                    segment = []
                }
            }
        }
        if raw.isEmpty { raw = control }

        let target = CGFloat(length)
        var total: CGFloat = 0
        points = [raw[0]]
        distances = [0]
        for p in raw.dropFirst() {
            let last = points[points.count - 1]
            let d = hypot(p.x - last.x, p.y - last.y)
            if d == 0 { continue }
            if total + d >= target {
                let f = (target - total) / d
                points.append(CGPoint(x: last.x + (p.x - last.x) * f, y: last.y + (p.y - last.y) * f))
                distances.append(target)
                return
            }
            total += d
            points.append(p)
            distances.append(total)
        }
        if points.count > 1, total < target {
            let a = points[points.count - 2], b = points[points.count - 1]
            let d = hypot(b.x - a.x, b.y - a.y)
            let f = (target - total) / d
            points[points.count - 1] = CGPoint(x: b.x + (b.x - a.x) * f, y: b.y + (b.y - a.y) * f)
            distances[distances.count - 1] = target
        }
    }

    /// Position at progress 0...1 along the path.
    func position(at progress: Double) -> CGPoint {
        guard points.count > 1, let total = distances.last else { return points.first ?? .zero }
        let d = CGFloat(min(1, max(0, progress))) * total
        var low = 0, high = distances.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if distances[mid] < d { low = mid } else { high = mid }
        }
        let f = (d - distances[low]) / max(0.0001, distances[high] - distances[low])
        return CGPoint(x: points[low].x + (points[high].x - points[low].x) * f,
                       y: points[low].y + (points[high].y - points[low].y) * f)
    }

    /// Polyline between two progress values (0...1), for snaking in and out.
    func points(from start: Double, to end: Double) -> [CGPoint] {
        guard points.count > 1, let total = distances.last, end > start else { return [] }
        let a = CGFloat(start) * total, b = CGFloat(end) * total
        var result = [position(at: start)]
        for i in 0..<points.count where distances[i] > a && distances[i] < b { result.append(points[i]) }
        result.append(position(at: end))
        return result
    }

    private static func bezier(_ c: [CGPoint]) -> [CGPoint] {
        guard c.count > 1 else { return c }
        let steps = min(500, max(20, c.count * 20))
        return (0...steps).map { i in
            let t = CGFloat(i) / CGFloat(steps)
            var p = c
            for n in stride(from: p.count - 1, to: 0, by: -1) {
                for j in 0..<n {
                    p[j] = CGPoint(x: p[j].x + (p[j + 1].x - p[j].x) * t, y: p[j].y + (p[j + 1].y - p[j].y) * t)
                }
            }
            return p[0]
        }
    }

    private static func arc(_ c: [CGPoint]) -> [CGPoint]? {
        let (a, b, e) = (c[0], c[1], c[2])
        let d = 2 * (a.x * (b.y - e.y) + b.x * (e.y - a.y) + e.x * (a.y - b.y))
        if abs(d) < 0.001 { return nil }
        let a2 = a.x * a.x + a.y * a.y, b2 = b.x * b.x + b.y * b.y, e2 = e.x * e.x + e.y * e.y
        let sumX: CGFloat = a2 * (b.y - e.y) + b2 * (e.y - a.y) + e2 * (a.y - b.y)
        let sumY: CGFloat = a2 * (e.x - b.x) + b2 * (a.x - e.x) + e2 * (b.x - a.x)
        let center = CGPoint(x: sumX / d, y: sumY / d)
        let r = hypot(a.x - center.x, a.y - center.y)
        let start = atan2(a.y - center.y, a.x - center.x)
        var end = atan2(e.y - center.y, e.x - center.x)
        let clockwise = (b.x - a.x) * (e.y - a.y) - (b.y - a.y) * (e.x - a.x) < 0
        if clockwise { while end > start { end -= 2 * .pi } } else { while end < start { end += 2 * .pi } }
        let steps = max(10, Int(abs(end - start) * r / 4))
        return (0...steps).map { i in
            let angle = start + (end - start) * CGFloat(i) / CGFloat(steps)
            return CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        }
    }

    private static func catmull(_ c: [CGPoint]) -> [CGPoint] {
        guard c.count > 1 else { return c }
        var out: [CGPoint] = []
        for i in 0..<(c.count - 1) {
            let p1 = c[i], p2 = c[i + 1]
            let p0 = i > 0 ? c[i - 1] : p1
            let p3 = i + 2 < c.count ? c[i + 2] : CGPoint(x: 2 * p2.x - p1.x, y: 2 * p2.y - p1.y)
            for s in 0...50 {
                let t = CGFloat(s) / 50, t2 = t * t, t3 = t2 * t
                func f(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                    let linear: CGFloat = (c - a) * t
                    let square: CGFloat = (2 * a - 5 * b + 4 * c - d) * t2
                    let cube: CGFloat = (3 * b - a - 3 * c + d) * t3
                    return 0.5 * (2 * b + linear + square + cube)
                }
                out.append(CGPoint(x: f(p0.x, p1.x, p2.x, p3.x), y: f(p0.y, p1.y, p2.y, p3.y)))
            }
        }
        return out
    }

    /// Returns a transformed copy of this slider path (used by ModRandom for repositioning and horizontal flipping).
    func transformed(_ transform: (CGPoint) -> CGPoint) -> SliderPath {
        var copy = self
        copy.points = points.map(transform)
        return copy
    }
}
