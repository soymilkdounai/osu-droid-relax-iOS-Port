import SpriteKit

private func darkened(_ c: UIColor, _ f: CGFloat) -> UIColor {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    c.getRed(&r, green: &g, blue: &b, alpha: &a)
    return UIColor(red: r * f + 0.04, green: g * f + 0.04, blue: b * f + 0.04, alpha: 1)
}

struct SliderEvent {
    enum Kind { case tick, repeatPoint, end }
    var time: Double
    var kind: Kind
    var value: Int
    var edge: Int
    var progress: Double        // position along the path (0 = start, 1 = end)
}

/// Pre-resolved textures, sizes, and settings shared across all hit objects in a play session.
/// Avoids repeated UserDefaults, Skin.config, and Assets dictionary lookups whenever circles spawn.
struct ObjectResources {
    let hitCircle: (SKTexture, CGSize)
    let hitCircleOverlay: (SKTexture, CGSize)
    let sliderStartCircle: (SKTexture, CGSize)
    let sliderStartOverlay: (SKTexture, CGSize)
    let approachCircle: (SKTexture, CGSize)
    let sliderEndCircle: (SKTexture, CGSize)
    let sliderEndOverlay: (SKTexture, CGSize)
    let sliderScorePoint: (SKTexture, CGSize)
    let reverseArrow: (SKTexture, CGSize)
    let sliderFollowTexture: SKTexture
    let sliderBallFrames: [SKTexture]
    let sliderBallSize: CGSize
    let digits: [(SKTexture, CGSize)?]
    let sliderBorder: UIColor
    let sliderTrackOverride: UIColor?
    let comboAnim: Bool
    let firstApproach: Bool
    let snakeIn: Bool
    let snakeOut: Bool
    let followAnim: Bool
    let discTexture: SKTexture

    static func build(cfg: GameSettings) -> ObjectResources {
        let skin = Skin.config
        let hitCircle = Assets.textureAndSize("hitcircle")
        let hitCircleOverlay = Assets.textureAndSize("hitcircleoverlay")
        let hasSliderStart = Assets.hasCustom("sliderstartcircle")
        let sliderStartCircle = hasSliderStart ? Assets.textureAndSize("sliderstartcircle") : hitCircle
        let sliderStartOverlay = (hasSliderStart && Assets.hasCustom("sliderstartcircleoverlay"))
            ? Assets.textureAndSize("sliderstartcircleoverlay") : hitCircleOverlay

        let ballFrames = Assets.frames("sliderb")
        let baseW = Assets.size("sliderb0").width
        let ratio = (ballFrames.first.map { $0.size().height / max(1, $0.size().width) }) ?? 1
        let ballSize = CGSize(width: baseW, height: baseW * ratio)

        var digits: [(SKTexture, CGSize)?] = []
        digits.reserveCapacity(10)
        for d in 0...9 {
            digits.append(Assets.glyphSpec(Character(String(d)), prefix: skin.hitCirclePrefix, fallbackPrefix: "default"))
        }

        return ObjectResources(
            hitCircle: hitCircle,
            hitCircleOverlay: hitCircleOverlay,
            sliderStartCircle: sliderStartCircle,
            sliderStartOverlay: sliderStartOverlay,
            approachCircle: Assets.textureAndSize("approachcircle"),
            sliderEndCircle: Assets.textureAndSize("sliderendcircle"),
            sliderEndOverlay: Assets.textureAndSize("sliderendcircleoverlay"),
            sliderScorePoint: Assets.textureAndSize("sliderscorepoint"),
            reverseArrow: Assets.textureAndSize("reversearrow"),
            sliderFollowTexture: Assets.texture("sliderfollowcircle"),
            sliderBallFrames: ballFrames,
            sliderBallSize: ballSize,
            digits: digits,
            sliderBorder: skin.sliderBorder ?? .white,
            sliderTrackOverride: skin.sliderTrack,
            comboAnim: cfg.comboAnim,
            firstApproach: cfg.firstApproach,
            snakeIn: cfg.snakeIn,
            snakeOut: cfg.snakeOut,
            followAnim: cfg.followAnim,
            discTexture: ObjectNode.preloadDiscTexture()
        )
    }
}

/// Visuals and per-object state for one hit object.
final class ObjectNode: SKNode {
    let object: HitObject
    let preempt: Double
    let scale: CGFloat
    let hiddenMod: Bool
    let cfg: GameSettings
    let convert: (CGPoint) -> CGPoint

    let head = SKNode()
    let approach: SKSpriteNode
    var headPosition: CGPoint { head.position }

    private let snakeIn: Bool
    private let snakeOut: Bool
    private let followAnim: Bool
    private let fadeInDuration: Double
    private var lastAlpha: CGFloat = -1
    private var lastHeadAlpha: CGFloat = -1
    private var lastBodyAlpha: CGFloat = -1
    private var lastApproachScale: CGFloat = -1
    private var approachActive: Bool

    // Slider
    private(set) var events: [SliderEvent] = []
    private var path: SliderPath?
    private var spans = 1
    private let body = SKNode()
    private var borderStamps: [SKSpriteNode] = []
    private var trackStamps: [SKSpriteNode] = []
    private var visibleStamps: ClosedRange<Int>?
    private var drawnRange: (Double, Double) = (-1, -1)
    private var ball: SKSpriteNode?
    private var follow: SKSpriteNode?
    private var tickNodes: [Int: SKSpriteNode] = [:]
    private var arrowNodes: [Int: SKSpriteNode] = [:]
    private var followVisible = false

    var headJudged = false
    /// Result of a manual tap on the head, waiting to be processed.
    var pendingResult: Int?
    var hits = 0
    var total = 0
    var nextEvent = 0
    var tracking = false { didSet { if tracking != oldValue { followChanged() } } }

    // Spinner
    private(set) var spinner: SpinnerView?
    var spin: CGFloat = 0
    var lastAngle: [ObjectIdentifier: CGFloat] = [:]
    var bonusSpins = 0

    private static let finishHitAction = SKAction.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()])
    private static let finishMissAction = SKAction.sequence([.fadeOut(withDuration: 0.12), .removeFromParent()])
    private static let headMissAction = SKAction.fadeOut(withDuration: 0.1)
    private static let eventMissAction = SKAction.fadeOut(withDuration: 0.15)
    private static let followInAction = SKAction.group([.scale(to: 1, duration: 0.15), .fadeIn(withDuration: 0.15)])
    private static let followOutAction = SKAction.sequence([
        .group([.scale(to: 0.8, duration: 0.1), .fadeOut(withDuration: 0.1)]),
        .hide()
    ])

    init(object: HitObject, color: UIColor, scale: CGFloat, preempt: Double, hiddenMod: Bool, firstObject: Bool,
         cfg: GameSettings, fieldHeight: CGFloat, convert: @escaping (CGPoint) -> CGPoint,
         resources: ObjectResources? = nil) {
        let res = resources ?? ObjectResources.build(cfg: cfg)
        self.object = object
        self.scale = scale
        self.preempt = preempt
        self.hiddenMod = hiddenMod
        self.cfg = cfg
        self.convert = convert
        self.snakeIn = res.snakeIn
        self.snakeOut = res.snakeOut
        self.followAnim = res.followAnim
        self.fadeInDuration = hiddenMod ? preempt * 0.4 : min(400, preempt * 0.66)
        self.approach = SKSpriteNode(texture: res.approachCircle.0, size: res.approachCircle.1)
        let hideApproach = hiddenMod && !(firstObject && res.firstApproach)
        self.approachActive = !hideApproach
        super.init()

        if case let .spinner(end) = object.kind {
            let view = SpinnerView(duration: end - object.time, fieldHeight: fieldHeight)
            view.position = convert(CGPoint(x: 256, y: 192))
            addChild(view)
            spinner = view
            head.position = view.position
            approachActive = false
            return
        }

        if case let .slider(path, spans, spanDuration, tickInterval) = object.kind {
            self.path = path
            self.spans = spans
            let polyline = path.points.map(convert)
            let borderSize = 122 * scale, trackSize = 112 * scale
            let borderColor = res.sliderBorder
            let trackColor = res.sliderTrackOverride ?? darkened(color, 0.35)
            let disc = res.discTexture
            let points = Self.resample(polyline, spacing: max(3, borderSize * 0.22))
            let startHidden = snakeIn || snakeOut

            borderStamps.reserveCapacity(points.count)
            trackStamps.reserveCapacity(points.count)
            let bSize = CGSize(width: borderSize, height: borderSize)
            let tSize = CGSize(width: trackSize, height: trackSize)

            // Add border stamps first then track stamps so SpriteKit batches each layer in one draw call.
            for point in points {
                let border = SKSpriteNode(texture: disc, size: bSize)
                border.color = borderColor
                border.colorBlendFactor = 1
                border.position = point
                border.zPosition = 0
                border.isHidden = startHidden
                body.addChild(border)
                borderStamps.append(border)
            }
            for point in points {
                let track = SKSpriteNode(texture: disc, size: tSize)
                track.color = trackColor
                track.colorBlendFactor = 1
                track.position = point
                track.zPosition = 0.0005
                track.isHidden = startHidden
                body.addChild(track)
                trackStamps.append(track)
            }
            if !startHidden, !points.isEmpty {
                visibleStamps = 0...(points.count - 1)
                drawnRange = (0, 1)
            } else {
                drawnRange = (-1, -1)
            }
            addChild(body)
            buildEvents(path: path, spans: spans, spanDuration: spanDuration, tickInterval: tickInterval,
                        color: color, res: res)
        }

        let circleSpec = object.isSlider ? res.sliderStartCircle : res.hitCircle
        let overlaySpec = object.isSlider ? res.sliderStartOverlay : res.hitCircleOverlay

        let circle = SKSpriteNode(texture: circleSpec.0, size: circleSpec.1)
        circle.color = color
        circle.colorBlendFactor = 1
        head.addChild(circle)

        let overlay = SKSpriteNode(texture: overlaySpec.0, size: overlaySpec.1)
        overlay.zPosition = 0.0001
        head.addChild(overlay)

        let digits = Self.makeComboDigits(object.comboNumber, digits: res.digits)
        digits.zPosition = 0.0002
        if res.comboAnim {
            digits.setScale(1.3)
            digits.run(.scale(to: 1, duration: min(0.3, preempt / 3)))
        }
        head.addChild(digits)
        head.position = convert(object.position)
        head.setScale(scale)
        head.zPosition = 0.002
        addChild(head)

        approach.color = color
        approach.colorBlendFactor = 1
        approach.position = head.position
        // Place all approach circles in a dedicated z-band above hit circles (160..210) so Metal batches them together.
        approach.zPosition = 110
        approach.setScale(scale * 3)
        approach.isHidden = hideApproach
        addChild(approach)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private static func makeComboDigits(_ number: Int, digits: [(SKTexture, CGSize)?]) -> SKNode {
        let node = SKNode()
        if number >= 0, number < 10 {
            if let spec = digits[number] {
                node.addChild(SKSpriteNode(texture: spec.0, size: spec.1))
            }
            return node
        }
        var n = max(0, number)
        var list: [Int] = []
        list.reserveCapacity(4)
        repeat {
            list.append(n % 10)
            n /= 10
        } while n > 0
        var x: CGFloat = 0
        for d in list.reversed() {
            guard let spec = digits[d] else { continue }
            let g = SKSpriteNode(texture: spec.0, size: spec.1)
            g.position.x = x + spec.1.width / 2
            x += spec.1.width
            node.addChild(g)
        }
        let shift = -x / 2
        for child in node.children { child.position.x += shift }
        return node
    }

    private func buildEvents(path: SliderPath, spans: Int, spanDuration: Double, tickInterval: Double,
                             color: UIColor, res: ObjectResources) {
        for span in 0..<spans {
            let start = object.time + Double(span) * spanDuration
            var t = tickInterval
            var spanEvents: [SliderEvent] = []
            while tickInterval > 1, t < spanDuration - 10 {
                let fraction = t / spanDuration
                spanEvents.append(SliderEvent(time: start + t, kind: .tick, value: 10, edge: 0,
                                              progress: span % 2 == 0 ? fraction : 1 - fraction))
                t += tickInterval
            }
            events += spanEvents.sorted { $0.time < $1.time }
            let last = span == spans - 1
            let endTime = start + spanDuration
            events.append(SliderEvent(time: last ? max(start, endTime - 36) : endTime,
                                      kind: last ? .end : .repeatPoint, value: 30, edge: span + 1,
                                      progress: span % 2 == 0 ? 1 : 0))
        }
        total = events.count + 1

        let pulseAction = SKAction.repeatForever(.sequence([
            .scale(to: scale * 1.15, duration: 0.15),
            .scale(to: scale, duration: 0.15)
        ]))

        for (i, e) in events.enumerated() {
            switch e.kind {
            case .tick:
                let tick = SKSpriteNode(texture: res.sliderScorePoint.0, size: res.sliderScorePoint.1)
                tick.position = convert(path.position(at: e.progress))
                tick.setScale(scale)
                tick.zPosition = 0.0015
                addChild(tick)
                tickNodes[i] = tick
            case .repeatPoint:
                let arrow = SKSpriteNode(texture: res.reverseArrow.0, size: res.reverseArrow.1)
                let end = path.position(at: e.progress)
                let inner = path.position(at: e.progress == 1 ? 0.97 : 0.03)
                arrow.position = convert(end)
                let a = convert(inner), b = arrow.position
                arrow.zRotation = atan2(a.y - b.y, a.x - b.x)
                arrow.setScale(scale)
                arrow.zPosition = 0.0018
                arrow.run(pulseAction)
                addChild(arrow)
                arrowNodes[i] = arrow
            case .end:
                let endCircle = SKSpriteNode(texture: res.sliderEndCircle.0, size: res.sliderEndCircle.1)
                endCircle.color = color
                endCircle.colorBlendFactor = 1
                endCircle.position = convert(path.position(at: e.progress))
                endCircle.setScale(scale)
                endCircle.zPosition = 0.001
                let overlay = SKSpriteNode(texture: res.sliderEndOverlay.0, size: res.sliderEndOverlay.1)
                overlay.zPosition = 0.0001
                endCircle.addChild(overlay)
                addChild(endCircle)
            }
        }

        let frames = res.sliderBallFrames
        let ball = SKSpriteNode(texture: frames.first, size: res.sliderBallSize)
        if frames.count > 1 { ball.run(.repeatForever(.animate(with: frames, timePerFrame: 0.05))) }
        ball.setScale(scale)
        ball.isHidden = true
        ball.zPosition = 0.0035
        addChild(ball)
        self.ball = ball

        let follow = SKSpriteNode(texture: res.sliderFollowTexture, size: CGSize(width: 256 * scale, height: 256 * scale))
        follow.isHidden = true
        follow.zPosition = 0.003
        addChild(follow)
        self.follow = follow
    }

    // MARK: per-frame

    func refresh(now: Double) {
        let t = now - (object.time - preempt)
        let newAlpha = CGFloat(min(1, max(0, t / fadeInDuration)))
        if abs(newAlpha - lastAlpha) > 0.002 {
            alpha = newAlpha
            lastAlpha = newAlpha
        }

        if hiddenMod, !object.isSpinner {
            let fadeOut = preempt * 0.3
            let factor = CGFloat(t < fadeInDuration ? 1 : max(0, 1 - (t - fadeInDuration) / fadeOut))
            if abs(factor - lastHeadAlpha) > 0.002 {
                head.alpha = factor
                lastHeadAlpha = factor
            }
        }

        if approachActive {
            let untilHit = object.time - now
            if untilHit < 0 {
                approach.isHidden = true
                approachActive = false
            } else {
                let newScale = scale * (1 + 2 * CGFloat(untilHit / preempt))
                if abs(newScale - lastApproachScale) > 0.001 {
                    approach.setScale(newScale)
                    lastApproachScale = newScale
                }
            }
        }

        if path != nil, !trackStamps.isEmpty {
            if snakeIn || snakeOut {
                var from = 0.0, to = 1.0
                if snakeIn {
                    to = min(1, max(0, t / (preempt * 0.5)))
                }
                if snakeOut, now >= object.time, case let .slider(_, spans, spanDuration, _) = object.kind {
                    let elapsed = min(now - object.time, Double(spans) * spanDuration)
                    let span = min(spans - 1, Int(elapsed / spanDuration))
                    if span == spans - 1 {
                        var progress = elapsed / spanDuration - Double(span)
                        if span % 2 == 1 { progress = 1 - progress }
                        if span % 2 == 0 { from = progress } else { to = progress }
                    }
                }
                if abs(from - drawnRange.0) > 0.003 || abs(to - drawnRange.1) > 0.003 {
                    drawnRange = (from, to)
                    let last = Double(trackStamps.count - 1)
                    setStamps(Int((from * last).rounded(.down)), Int((to * last).rounded(.up)))
                }
            }
            if hiddenMod, now > object.time {
                let bAlpha = CGFloat(max(0, 1 - (now - object.time) / max(1, object.endTime - object.time)))
                if abs(bAlpha - lastBodyAlpha) > 0.002 {
                    body.alpha = bAlpha
                    lastBodyAlpha = bAlpha
                }
            }
        }
        spinner?.refresh(now: now, start: object.time, end: object.endTime)
    }

    private func setStamps(_ lo: Int, _ hi: Int) {
        let old = visibleStamps
        let new = lo <= hi ? lo...hi : nil
        let from = min(old?.lowerBound ?? lo, lo), to = max(old?.upperBound ?? hi, hi)
        guard from <= to else { return }
        let start = max(0, from), end = min(trackStamps.count - 1, to)
        guard start <= end else { return }
        for i in start...end {
            let hidden = !(new?.contains(i) ?? false)
            if borderStamps[i].isHidden != hidden {
                borderStamps[i].isHidden = hidden
                trackStamps[i].isHidden = hidden
            }
        }
        visibleStamps = new
    }

    /// 128x128 @1x disc texture (instead of 768x768 @3x on ProMotion iPhones) to cut GPU bandwidth by 36x.
    private static let discTexture: SKTexture = {
        let d: CGFloat = 128
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: d, height: d), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: d - 2, height: d - 2))
        }
        let tex = SKTexture(image: image)
        tex.filteringMode = .linear
        return tex
    }()

    static func preloadDiscTexture() -> SKTexture { discTexture }

    private static func resample(_ points: [CGPoint], spacing: CGFloat) -> [CGPoint] {
        guard var last = points.first else { return [] }
        var result = [last]
        var carried: CGFloat = 0
        for next in points.dropFirst() {
            var segment = hypot(next.x - last.x, next.y - last.y)
            guard segment > 0 else { continue }
            let dx = (next.x - last.x) / segment, dy = (next.y - last.y) / segment
            var start = last
            var need = spacing - carried
            while segment >= need {
                start = CGPoint(x: start.x + dx * need, y: start.y + dy * need)
                result.append(start)
                segment -= need
                need = spacing
                carried = 0
            }
            carried += segment
            last = next
        }
        if let end = points.last, let tail = result.last, hypot(end.x - tail.x, end.y - tail.y) > 1 { result.append(end) }
        return result
    }

    func placeBall(at position: CGPoint) {
        if ball?.isHidden == true { ball?.isHidden = false }
        ball?.position = position
        follow?.position = position
    }

    private func followChanged() {
        guard let follow else { return }
        follow.removeAllActions()
        if tracking {
            follow.isHidden = false
            if followAnim {
                follow.setScale(0.5)
                follow.alpha = 0.3
                follow.run(Self.followInAction)
            } else {
                follow.setScale(1)
                follow.alpha = 1
            }
        } else if followAnim {
            follow.run(Self.followOutAction)
        } else {
            follow.isHidden = true
        }
    }

    func headHit() {
        head.run(.group([.scale(to: scale * 1.4, duration: 0.15), .fadeOut(withDuration: 0.15)]))
        approach.isHidden = true
        approachActive = false
    }

    func headMissed() {
        head.run(Self.headMissAction)
        approach.isHidden = true
        approachActive = false
    }

    func eventHandled(_ index: Int, hit: Bool) {
        if let node = tickNodes[index] {
            node.removeAllActions()
            node.run(hit ? .group([.scale(to: scale * 1.4, duration: 0.1), .fadeOut(withDuration: 0.1)])
                         : Self.eventMissAction)
        }
        if let node = arrowNodes[index] {
            node.removeAllActions()
            node.run(hit ? .group([.scale(to: scale * 1.4, duration: 0.1), .fadeOut(withDuration: 0.1)])
                         : Self.eventMissAction)
        }
    }

    /// Plays the exit animation, then removes the node.
    func finish(hit: Bool) {
        if object.kind.isCircleOnly {
            if hit { head.run(.scale(to: scale * 1.4, duration: 0.2)) }
            approach.isHidden = true
            approachActive = false
        }
        followVisible = false
        run(hit ? Self.finishHitAction : Self.finishMissAction)
    }
}

extension HitObject.Kind {
    var isCircleOnly: Bool { if case .circle = self { return true }; return false }
    var isCircleLike: Bool { if case .spinner = self { return false }; return true }
}

/// Spinner graphics: rotating disc, shrinking approach ring, progress meter and text.
final class SpinnerView: SKNode {
    private let disc = Assets.sprite("spinner-circle")
    private let ring = Assets.sprite("spinner-approachcircle")
    private let spinText = Assets.sprite("spinner-spin")
    private let clearText = Assets.sprite("spinner-clear")
    private let meter = Assets.sprite("spinner-metre")
    private let meterBaseTexture: SKTexture?
    private let meterFullSize: CGSize
    private let usesClassicMeter: Bool
    private var lastMeterProgress: CGFloat = -1
    private let unit: CGFloat
    private var spinTop: SKSpriteNode?, middle: SKSpriteNode?, middle2: SKSpriteNode?, glow: SKSpriteNode?

    init(duration: Double, fieldHeight: CGFloat) {
        unit = min(1, fieldHeight * 0.9 / max(1, Assets.size("spinner-circle").height))
        meterBaseTexture = meter.texture
        meterFullSize = meter.size
        let isNewStyle = Assets.hasCustom("spinner-top") || Assets.hasCustom("spinner-bottom")
        usesClassicMeter = !isNewStyle
        super.init()

        let background = Assets.sprite("spinner-background")
        background.setScale(unit)
        background.alpha = 0.6
        background.zPosition = -0.001
        addChild(background)

        // Direct UV sub-rect cropping instead of SKCropNode avoids offscreen stencil render passes.
        meter.anchorPoint = CGPoint(x: 0.5, y: 0)
        meter.position = CGPoint(x: 0, y: -meterFullSize.height * unit / 2)
        meter.setScale(unit)
        meter.zPosition = 0
        meter.isHidden = true
        addChild(meter)

        disc.setScale(unit)
        disc.zPosition = 0.0005
        addChild(disc)

        // Newer-style spinner skins: bottom / top (spins) / middle layers, a glow, plus the osu! and rpm pieces.
        if isNewStyle {
            disc.isHidden = true
            func layer(_ name: String, z: CGFloat) -> SKSpriteNode? {
                guard Assets.exists(name) else { return nil }
                let node = Assets.sprite(name)
                node.setScale(unit)
                node.zPosition = z
                addChild(node)
                return node
            }
            _ = layer("spinner-bottom", z: 0.0004)
            spinTop = layer("spinner-top", z: 0.0006)
            middle = layer("spinner-middle", z: 0.0007)
            middle2 = layer("spinner-middle2", z: 0.0008)
            middle2?.isHidden = true
            glow = layer("spinner-glow", z: 0.0009)
            glow?.blendMode = .add
            glow?.alpha = 0
            if let osu = layer("spinner-osu", z: 0.0012) { osu.position = CGPoint(x: 0, y: fieldHeight * 0.3) }
            if let rpm = layer("spinner-rpm", z: 0.0012) { rpm.position = CGPoint(x: 0, y: -fieldHeight * 0.42) }
        }
        ring.setScale(unit * 1.7)
        ring.zPosition = 0.001
        addChild(ring)

        spinText.position = CGPoint(x: 0, y: -fieldHeight * 0.38)
        spinText.setScale(unit)
        spinText.zPosition = 0.002
        addChild(spinText)
        clearText.position = CGPoint(x: 0, y: fieldHeight * 0.3)
        clearText.setScale(unit)
        clearText.alpha = 0
        clearText.zPosition = 0.002
        addChild(clearText)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private(set) var progress: CGFloat = 0

    func refresh(now: Double, start: Double, end: Double) {
        let p = CGFloat(min(1, max(0, (now - start) / max(1, end - start))))
        ring.setScale(unit * (1.7 * (1 - p) + 0.1))
        alpha = CGFloat(min(1, max(0, (now - start + 300) / 300)))
    }

    func update(rotation delta: CGFloat, progress: CGFloat, cleared: Bool) {
        disc.zRotation += delta
        spinTop?.zRotation += delta
        glow?.alpha = min(1, progress)
        if cleared { middle2?.isHidden = false; middle?.isHidden = middle2 == nil }
        if usesClassicMeter {
            let p = min(1, max(0, progress))
            if p <= 0.001 {
                meter.isHidden = true
            } else if abs(p - lastMeterProgress) > 0.002 {
                lastMeterProgress = p
                meter.isHidden = false
                if let base = meterBaseTexture {
                    meter.texture = SKTexture(rect: CGRect(x: 0, y: 0, width: 1, height: p), in: base)
                    meter.size = CGSize(width: meterFullSize.width, height: meterFullSize.height * p)
                }
            }
        }
        if delta != 0 { spinText.alpha = 0 }
        clearText.alpha = cleared ? 1 : 0
    }
}
