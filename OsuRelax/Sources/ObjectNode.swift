import SpriteKit

/// Visuals for one hit object, plus its judgement state.
final class ObjectNode: SKNode {
    let object: HitObject
    let head = SKNode()
    let approach = Assets.sprite("approachcircle")
    var ball: SKSpriteNode?
    var follow: SKSpriteNode?

    var headJudged = false
    var hits = 0, total = 0
    var nextEvent = 0
    var events: [(time: Double, value: Int)] = []
    var tracking = false
    var spin: CGFloat = 0
    var lastAngle: [ObjectIdentifier: CGFloat] = [:]

    init(object: HitObject, color: UIColor, scale: CGFloat, convert: (CGPoint) -> CGPoint) {
        self.object = object
        super.init()

        if case .spinner = object.kind {
            let circle = Assets.sprite("spinner-circle")
            circle.name = "spinner"
            head.addChild(circle)
            head.position = convert(CGPoint(x: 256, y: 192))
            let fieldHeight = convert(.zero).y - convert(CGPoint(x: 0, y: 384)).y
            head.setScale(min(1, fieldHeight / circle.size.height))
            addChild(head)
            return
        }

        if case let .slider(path, spans, spanDuration, tickInterval) = object.kind {
            let line = CGMutablePath()
            line.addLines(between: path.points.map(convert))
            for (width, stroke, z) in [(128 * scale, UIColor.white, -3.0), (116 * scale, UIColor(white: 0.08, alpha: 1), -2.0)] {
                let shape = SKShapeNode(path: line)
                shape.strokeColor = stroke
                shape.lineWidth = width
                shape.lineCap = .round
                shape.lineJoin = .round
                shape.zPosition = z * 0.001
                addChild(shape)
            }
            for span in 0..<spans {
                let start = object.time + Double(span) * spanDuration
                var t = tickInterval
                var ticks: [(Double, Int)] = []
                while tickInterval > 1, t < spanDuration - 10 {
                    // Ticks on reversed spans are mirrored.
                    ticks.append((start + (span % 2 == 0 ? t : spanDuration - t), 10))
                    t += tickInterval
                }
                events += ticks.sorted { $0.0 < $1.0 }.map { (time: $0.0, value: $0.1) }
                events.append((time: start + spanDuration, value: 30))
            }
            total = events.count + 1

            let ball = Assets.sprite("sliderb0")
            let follow = Assets.sprite("sliderfollowcircle")
            ball.setScale(scale)
            follow.size = CGSize(width: 256 * scale, height: 256 * scale)
            ball.isHidden = true
            follow.isHidden = true
            ball.zPosition = 0.004
            follow.zPosition = 0.003
            addChild(follow)
            addChild(ball)
            self.ball = ball
            self.follow = follow
        }

        let circle = Assets.sprite("hitcircle")
        circle.color = color
        circle.colorBlendFactor = 1
        head.addChild(circle)
        let overlay = Assets.sprite("hitcircleoverlay")
        overlay.zPosition = 0.001
        head.addChild(overlay)

        let digits = String(object.comboNumber).map { Assets.sprite("default-\($0)") }
        var x = -digits.reduce(0) { $0 + $1.size.width } / 2
        for digit in digits {
            digit.position.x = x + digit.size.width / 2
            x += digit.size.width
            digit.zPosition = 0.002
            head.addChild(digit)
        }
        head.position = convert(object.position)
        head.setScale(scale)
        addChild(head)

        approach.color = color
        approach.colorBlendFactor = 1
        approach.position = head.position
        approach.zPosition = 0.005
        approach.setScale(scale * 3)
        addChild(approach)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var endTime: Double {
        switch object.kind {
        case .circle: return object.time
        case let .slider(_, spans, spanDuration, _): return object.time + Double(spans) * spanDuration
        case let .spinner(end): return end
        }
    }
}
