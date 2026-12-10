import UIKit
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

/// Adaptive rendering cache & texture budget tuned for rock-solid 120Hz frame pacing.
/// Matches exact 1:1 native display pixel density (no wasteful supersampling) and avoids P-core contention.
struct RenderMemoryProfile {
    let sliderFullMaxPixelSide: CGFloat
    let sliderFullRenderScale: CGFloat
    let sliderSnakeNormalMaxPixel: CGFloat
    let sliderSnakeComplexMaxPixel: CGFloat
    let sliderSnakeNormalScale: CGFloat
    let sliderSnakeComplexScale: CGFloat
    let prebakeHorizonMs: Double
    let prebakeMaxLookaheadObjects: Int
    let prebakeMaxPerFrame: Int
    let prebakeCacheBudgetBytes: Int
    let prebakeConcurrency: Int
    let snakeWorkerCount: Int
    let judgementPoolSize: Int
    let particlePoolSize: Int
    let trailPoolSize: Int
    let videoForwardBufferSeconds: TimeInterval

    static let current: RenderMemoryProfile = {
        let bytes = ProcessInfo.processInfo.physicalMemory
        let gb = Double(bytes) / 1_073_741_824.0
        // Scene height is 720pt; compute exact 1:1 physical pixel ratio (e.g. ~1.68 on iPhone 17).
        let nativeShortSide = min(UIScreen.main.nativeBounds.width, UIScreen.main.nativeBounds.height)
        let nativeScale = min(2.0, max(1.5, nativeShortSide / 720.0))

        if gb >= 7.0 {
            // 8 GB+ tier (iPhone 15 Pro / 16 / 17 series, M-series iPads)
            return RenderMemoryProfile(
                sliderFullMaxPixelSide: 1152,
                sliderFullRenderScale: nativeScale,
                sliderSnakeNormalMaxPixel: 512,
                sliderSnakeComplexMaxPixel: 448,
                sliderSnakeNormalScale: 1.0,
                sliderSnakeComplexScale: 0.9,
                prebakeHorizonMs: 5_000,
                prebakeMaxLookaheadObjects: 36,
                prebakeMaxPerFrame: 2,
                prebakeCacheBudgetBytes: 48 * 1024 * 1024,
                prebakeConcurrency: 1,
                snakeWorkerCount: 2,
                judgementPoolSize: 40,
                particlePoolSize: 108,
                trailPoolSize: 64,
                videoForwardBufferSeconds: 2.5
            )
        } else if gb >= 5.0 {
            // 6 GB tier
            return RenderMemoryProfile(
                sliderFullMaxPixelSide: 1024,
                sliderFullRenderScale: min(1.75, nativeScale),
                sliderSnakeNormalMaxPixel: 480,
                sliderSnakeComplexMaxPixel: 416,
                sliderSnakeNormalScale: 0.95,
                sliderSnakeComplexScale: 0.85,
                prebakeHorizonMs: 4_000,
                prebakeMaxLookaheadObjects: 24,
                prebakeMaxPerFrame: 2,
                prebakeCacheBudgetBytes: 32 * 1024 * 1024,
                prebakeConcurrency: 1,
                snakeWorkerCount: 2,
                judgementPoolSize: 36,
                particlePoolSize: 96,
                trailPoolSize: 56,
                videoForwardBufferSeconds: 2.0
            )
        } else {
            // 4 GB and below tier
            return RenderMemoryProfile(
                sliderFullMaxPixelSide: 896,
                sliderFullRenderScale: min(1.5, nativeScale),
                sliderSnakeNormalMaxPixel: 448,
                sliderSnakeComplexMaxPixel: 384,
                sliderSnakeNormalScale: 0.9,
                sliderSnakeComplexScale: 0.8,
                prebakeHorizonMs: 3_000,
                prebakeMaxLookaheadObjects: 16,
                prebakeMaxPerFrame: 1,
                prebakeCacheBudgetBytes: 20 * 1024 * 1024,
                prebakeConcurrency: 1,
                snakeWorkerCount: 1,
                judgementPoolSize: 32,
                particlePoolSize: 90,
                trailPoolSize: 48,
                videoForwardBufferSeconds: 1.5
            )
        }
    }()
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
    let sliderRenderScale: CGFloat
    let memoryProfile: RenderMemoryProfile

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
            sliderRenderScale: RenderMemoryProfile.current.sliderFullRenderScale,
            memoryProfile: RenderMemoryProfile.current
        )
    }
}

struct SliderPrebakedBody {
    let texture: SKTexture
    let rect: CGRect
    let polyline: [CGPoint]
    let estimatedBytes: Int
}

/// Efficiency-core background baker that rasterizes AND pre-uploads slider SKTextures to Metal before spawn,
/// eliminating both CPU rasterization and main-thread GPU upload hitches.
final class SliderPrebaker {
    private let lock = NSLock()
    private var cache: [Int: SliderPrebakedBody] = [:]
    private var inFlight: Set<Int> = []
    private var cachedBytes = 0
    private let budgetBytes: Int
    private var cancelled = false
    private let queues: [DispatchQueue]
    private var nextQueueIndex = 0

    init(profile: RenderMemoryProfile = .current) {
        self.budgetBytes = profile.prebakeCacheBudgetBytes
        let count = max(1, profile.prebakeConcurrency)
        self.queues = (0..<count).map {
            DispatchQueue(label: "osurelax.slider.prebake.\($0)", qos: .utility)
        }
    }

    var hasBudget: Bool {
        lock.lock()
        let ok = cachedBytes < budgetBytes
        lock.unlock()
        return ok
    }

    func schedule(index: Int, rawPoints: [CGPoint], convert: @escaping (CGPoint) -> CGPoint,
                  borderSize: CGFloat, trackSize: CGFloat,
                  borderColor: CGColor, trackColor: CGColor,
                  renderScale: CGFloat, maxPixelSide: CGFloat) {
        lock.lock()
        if cancelled || cache[index] != nil || inFlight.contains(index) || cachedBytes >= budgetBytes {
            lock.unlock()
            return
        }
        inFlight.insert(index)
        let worker = queues[nextQueueIndex % queues.count]
        nextQueueIndex &+= 1
        lock.unlock()

        worker.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stop = self.cancelled
            self.lock.unlock()
            if stop { return }

            let screenPoints = rawPoints.map(convert)
            let polyline = ObjectNode.simplifyPolyline(screenPoints, borderSize: borderSize)
            let rendered = ObjectNode.renderSliderImage(
                points: polyline,
                borderSize: borderSize,
                trackSize: trackSize,
                borderColor: borderColor,
                trackColor: trackColor,
                targetScale: renderScale,
                maxPixelSide: maxPixelSide,
                flatness: 0.45,
                highQuality: true
            )

            guard let rendered else {
                self.lock.lock()
                self.inFlight.remove(index)
                self.lock.unlock()
                return
            }

            let tex = SKTexture(cgImage: rendered.image)
            tex.filteringMode = .linear
            let bytes = rendered.image.bytesPerRow * rendered.image.height

            self.lock.lock()
            self.inFlight.remove(index)
            let stillActive = !self.cancelled
            if stillActive {
                if let old = self.cache[index] {
                    self.cachedBytes = max(0, self.cachedBytes - old.estimatedBytes)
                }
                self.cache[index] = SliderPrebakedBody(
                    texture: tex,
                    rect: rendered.rect,
                    polyline: polyline,
                    estimatedBytes: bytes
                )
                self.cachedBytes += bytes
            }
            self.lock.unlock()

            if stillActive {
                // Trigger asynchronous Metal GPU upload ahead of spawn so main-thread draw never stalls.
                DispatchQueue.main.async {
                    SKTexture.preload([tex]) {}
                }
            }
        }
    }

    func take(index: Int) -> SliderPrebakedBody? {
        lock.lock()
        let result = cache.removeValue(forKey: index)
        if let result {
            cachedBytes = max(0, cachedBytes - result.estimatedBytes)
        }
        lock.unlock()
        return result
    }

    func pruneBefore(_ index: Int) {
        lock.lock()
        if !cache.isEmpty {
            for k in cache.keys where k < index {
                if let removed = cache.removeValue(forKey: k) {
                    cachedBytes = max(0, cachedBytes - removed.estimatedBytes)
                }
            }
        }
        lock.unlock()
    }

    func trimForMemoryWarning() {
        lock.lock()
        cache.removeAll()
        cachedBytes = 0
        lock.unlock()
    }

    func cancelAll() {
        lock.lock()
        cancelled = true
        cache.removeAll()
        inFlight.removeAll()
        cachedBytes = 0
        lock.unlock()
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
    private let headRing = SKNode()
    private var headDigits: SKNode?
    let approach: SKSpriteNode
    var headPosition: CGPoint { head.position }

    private let snakeIn: Bool
    private let snakeOut: Bool
    private let followAnim: Bool
    private let sliderRenderScale: CGFloat
    private let memProfile: RenderMemoryProfile
    private let fadeInDuration: Double
    private var lastAlpha: CGFloat = -1
    private var lastHeadAlpha: CGFloat = -1
    private var lastBodyAlpha: CGFloat = -1
    private var lastApproachScale: CGFloat = -1
    private var approachActive: Bool

    // Slider (rendered as a single anti-aliased vector-stroked sprite so edges stay smooth
    // and alpha fade-in/out never shows overlapping circle rings)
    private(set) var events: [SliderEvent] = []
    private var path: SliderPath?
    private var spans = 1
    private let body = SKNode()
    private var bodySprite: SKSpriteNode?
    private var sliderPolyline: [CGPoint] = []
    private var sliderCumLengths: [CGFloat] = []
    private var sliderTotalLength: CGFloat = 0
    private var sliderBorderSize: CGFloat = 0
    private var sliderTrackSize: CGFloat = 0
    private var sliderBorderCGColor: CGColor = UIColor.white.cgColor
    private var sliderTrackCGColor: CGColor = UIColor.black.cgColor
    private var sliderFullTexture: SKTexture?
    private var sliderFullRect: CGRect = .zero
    private var isComplexSlider = false
    private var drawnRange: (Double, Double) = (-1, -1)
    private var lastSnakeUpdate: Double = -1e9
    private var snakeRenderInFlight = false
    private var fullRenderInFlight = false
    private var pendingSnakeRange: (Double, Double)?
    private var snakeGeneration = 0
    private var isFinished = false

    private static let rgbColorSpace = CGColorSpaceCreateDeviceRGB()
    private static let snakeQueues: [DispatchQueue] = (0..<RenderMemoryProfile.current.snakeWorkerCount).map {
        DispatchQueue(label: "osurelax.slider.snake.\($0)", qos: .userInitiated)
    }
    private static var nextSnakeQueueIndex = 0
    private let renderQueue: DispatchQueue
    private var ball: SKSpriteNode?
    private var follow: SKSpriteNode?
    private var tickNodes: [Int: SKSpriteNode] = [:]
    private var arrowNodes: [Int: SKSpriteNode] = [:]
    private var followVisible = false

    var headJudged = false
    var tailHit = false
    private var headWasHit = false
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

    private static let headRingHitAction: SKAction = {
        let expand = SKAction.scale(to: 1.4, duration: 0.24)
        expand.timingMode = .easeOut
        let fade = SKAction.fadeOut(withDuration: 0.24)
        fade.timingMode = .easeOut
        return .group([expand, fade])
    }()
    private static let headDigitsHitAction = SKAction.fadeOut(withDuration: 0.06)
    private static let finishCircleHitAction = SKAction.sequence([.wait(forDuration: 0.24), .removeFromParent()])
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
         resources: ObjectResources? = nil, prebakedBody: SliderPrebakedBody? = nil) {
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
        self.sliderRenderScale = res.sliderRenderScale
        self.memProfile = res.memoryProfile
        self.fadeInDuration = hiddenMod ? preempt * 0.4 : min(400, preempt * 0.66)
        let qIdx = Self.nextSnakeQueueIndex % Self.snakeQueues.count
        Self.nextSnakeQueueIndex &+= 1
        self.renderQueue = Self.snakeQueues[qIdx]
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
            // osu!stable border ratio (116/101 -> ~12.9% border) flush with hitcircle ring; note size stays unchanged.
            self.sliderBorderSize = 116 * scale
            self.sliderTrackSize = 101 * scale
            self.sliderBorderCGColor = res.sliderBorder.withAlphaComponent(1.0).cgColor
            self.sliderTrackCGColor = (res.sliderTrackOverride ?? darkened(color, 0.35)).withAlphaComponent(0.68).cgColor

            if let prebakedBody {
                self.sliderPolyline = prebakedBody.polyline
                self.sliderFullTexture = prebakedBody.texture
                self.sliderFullRect = prebakedBody.rect
            } else {
                let rawPolyline = path.points.map(convert)
                self.sliderPolyline = Self.simplifyPolyline(rawPolyline, borderSize: sliderBorderSize)
            }
            computeArcLengths()
            let boundsDim = Self.polylineMaxBoundsDim(sliderPolyline, borderSize: sliderBorderSize)
            self.isComplexSlider = sliderPolyline.count > 36 || sliderTotalLength > 520 || boundsDim > 480

            let sprite = SKSpriteNode()
            sprite.zPosition = 0
            body.addChild(sprite)
            self.bodySprite = sprite
            addChild(body)

            if snakeIn {
                sprite.isHidden = true
                drawnRange = (-1, -1)
                if sliderFullTexture == nil {
                    requestFullSliderBodyAsync(applyWhenReady: false)
                }
            } else {
                drawnRange = (0, 1)
                if sliderFullTexture != nil {
                    applyFullSliderBody()
                } else if !isComplexSlider {
                    applyFullSliderBodySync()
                } else {
                    sprite.isHidden = true
                    requestFullSliderBodyAsync(applyWhenReady: true)
                }
            }

            buildEvents(path: path, spans: spans, spanDuration: spanDuration, tickInterval: tickInterval,
                        color: color, res: res)
        }

        let circleSpec = object.isSlider ? res.sliderStartCircle : res.hitCircle
        let overlaySpec = object.isSlider ? res.sliderStartOverlay : res.hitCircleOverlay

        let circle = SKSpriteNode(texture: circleSpec.0, size: circleSpec.1)
        circle.color = color
        circle.colorBlendFactor = 1
        headRing.addChild(circle)

        let overlay = SKSpriteNode(texture: overlaySpec.0, size: overlaySpec.1)
        overlay.zPosition = 0.1
        headRing.addChild(overlay)
        head.addChild(headRing)

        let digits = Self.makeComboDigits(object.comboNumber, digits: res.digits)
        digits.zPosition = 0.2
        headDigits = digits
        head.addChild(digits)
        head.position = convert(object.position)
        head.setScale(scale)
        // osu!stable layering: keep each object's head directly above its own slider body
        // (strictly chronological across objects, with generous 2.0 object z-step and translucent slider tracks).
        head.zPosition = 0.8
        addChild(head)

        approach.color = color
        approach.colorBlendFactor = 1
        approach.position = head.position
        // Dedicated approach circle z-band (650..1130) strictly above all hit objects & sliders (100..582).
        approach.zPosition = 550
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
            // osu!stable legacy 36ms lenient tail judgement window (clamped to the second half of the last span)
            events.append(SliderEvent(time: last ? max(start + spanDuration * 0.5, endTime - 36) : endTime,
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
                tick.zPosition = 0.4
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
                arrow.zPosition = 0.5
                arrow.run(pulseAction)
                addChild(arrow)
                arrowNodes[i] = arrow
            case .end:
                let endCircle = SKSpriteNode(texture: res.sliderEndCircle.0, size: res.sliderEndCircle.1)
                endCircle.color = color
                endCircle.colorBlendFactor = 1
                endCircle.position = convert(path.position(at: e.progress))
                endCircle.setScale(scale)
                endCircle.zPosition = 0.2
                let overlay = SKSpriteNode(texture: res.sliderEndOverlay.0, size: res.sliderEndOverlay.1)
                overlay.zPosition = 0.1
                endCircle.addChild(overlay)
                addChild(endCircle)
            }
        }

        let frames = res.sliderBallFrames
        let ball = SKSpriteNode(texture: frames.first, size: res.sliderBallSize)
        if frames.count > 1 { ball.run(.repeatForever(.animate(with: frames, timePerFrame: 0.05))) }
        ball.setScale(scale)
        ball.isHidden = true
        ball.zPosition = 1.5
        addChild(ball)
        self.ball = ball

        let follow = SKSpriteNode(texture: res.sliderFollowTexture, size: CGSize(width: 256 * scale, height: 256 * scale))
        follow.isHidden = true
        follow.zPosition = 1.3
        addChild(follow)
        self.follow = follow
    }

    // MARK: slider vector rendering

    /// Removes sub-pixel duplicate points while preserving full curve smoothness.
    /// Only applies lossless sub-pixel RDP (0.2pt) on extreme high-vertex sliders (>160 pts) so smooth arcs never facet.
    static func simplifyPolyline(_ raw: [CGPoint], borderSize: CGFloat) -> [CGPoint] {
        guard let first = raw.first else { return [] }
        var dedup: [CGPoint] = [first]
        dedup.reserveCapacity(raw.count)
        for p in raw.dropFirst() {
            if let last = dedup.last, hypot(p.x - last.x, p.y - last.y) >= 0.5 {
                dedup.append(p)
            }
        }
        if let end = raw.last, let last = dedup.last, hypot(end.x - last.x, end.y - last.y) > 0.01 {
            dedup.append(end)
        }
        guard dedup.count > 160 else { return dedup }
        return rdpSimplify(dedup, epsilon: 0.2)
    }

    private static func rdpSimplify(_ pts: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        let n = pts.count
        guard n > 2 else { return pts }
        let eps2 = epsilon * epsilon
        var keep = [Bool](repeating: false, count: n)
        keep[0] = true
        keep[n - 1] = true
        var stack: [(Int, Int)] = [(0, n - 1)]
        stack.reserveCapacity(64)

        while let (s, e) = stack.popLast() {
            if e <= s + 1 { continue }
            let a = pts[s], b = pts[e]
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            var maxD2: CGFloat = -1
            var maxIdx = -1
            for i in (s + 1)..<e {
                let p = pts[i]
                let d2: CGFloat
                if len2 < 1e-6 {
                    let rx = p.x - a.x, ry = p.y - a.y
                    d2 = rx * rx + ry * ry
                } else {
                    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
                    let rx = p.x - (a.x + t * dx), ry = p.y - (a.y + t * dy)
                    d2 = rx * rx + ry * ry
                }
                if d2 > maxD2 {
                    maxD2 = d2
                    maxIdx = i
                }
            }
            if maxD2 > eps2, maxIdx > s, maxIdx < e {
                keep[maxIdx] = true
                stack.append((s, maxIdx))
                stack.append((maxIdx, e))
            }
        }
        var out: [CGPoint] = []
        out.reserveCapacity(n)
        for i in 0..<n where keep[i] { out.append(pts[i]) }
        return out
    }

    private static func polylineMaxBoundsDim(_ pts: [CGPoint], borderSize: CGFloat) -> CGFloat {
        guard let first = pts.first else { return 0 }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in pts.dropFirst() {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        return max(maxX - minX, maxY - minY) + borderSize
    }

    private func computeArcLengths() {
        sliderCumLengths.removeAll(keepingCapacity: true)
        sliderCumLengths.reserveCapacity(sliderPolyline.count)
        guard let first = sliderPolyline.first else {
            sliderTotalLength = 0
            return
        }
        sliderCumLengths.append(0)
        var acc: CGFloat = 0
        var prev = first
        for p in sliderPolyline.dropFirst() {
            acc += hypot(p.x - prev.x, p.y - prev.y)
            sliderCumLengths.append(acc)
            prev = p
        }
        sliderTotalLength = acc
    }

    private func slicePolyline(from: Double, to: Double) -> [CGPoint] {
        guard !sliderPolyline.isEmpty else { return [] }
        if sliderTotalLength <= 0.01 || (from <= 0.001 && to >= 0.999) {
            return sliderPolyline
        }
        let f = CGFloat(max(0, min(1, from)))
        let t = CGFloat(max(f, min(1, to)))
        let startDist = f * sliderTotalLength
        let endDist = t * sliderTotalLength
        if endDist - startDist <= 0.05 {
            return [pointAt(distance: startDist)]
        }

        var result: [CGPoint] = []
        result.reserveCapacity(sliderPolyline.count)
        result.append(pointAt(distance: startDist))

        let count = sliderPolyline.count
        for i in 1..<(count - 1) {
            let d = sliderCumLengths[i]
            if d > startDist && d < endDist {
                result.append(sliderPolyline[i])
            }
        }
        result.append(pointAt(distance: endDist))
        return result
    }

    private func pointAt(distance target: CGFloat) -> CGPoint {
        guard let first = sliderPolyline.first, let last = sliderPolyline.last else { return .zero }
        if target <= 0 { return first }
        if target >= sliderTotalLength { return last }
        var lo = 0, hi = sliderCumLengths.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) >> 1
            if sliderCumLengths[mid] <= target { lo = mid } else { hi = mid }
        }
        let d0 = sliderCumLengths[lo], d1 = sliderCumLengths[hi]
        let span = d1 - d0
        guard span > 0.0001 else { return sliderPolyline[lo] }
        let ratio = (target - d0) / span
        let a = sliderPolyline[lo], b = sliderPolyline[hi]
        return CGPoint(x: a.x + (b.x - a.x) * ratio, y: a.y + (b.y - a.y) * ratio)
    }

    private static func rgbaComponents(_ color: CGColor) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        let converted = color.converted(to: rgbColorSpace, intent: .defaultIntent, options: nil) ?? color
        guard let comps = converted.components else { return (0, 0, 0, color.alpha) }
        if comps.count >= 4 { return (comps[0], comps[1], comps[2], comps[3]) }
        if comps.count == 2 { return (comps[0], comps[0], comps[0], comps[1]) }
        return (0, 0, 0, color.alpha)
    }

    private static func pointToSegmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        if len2 < 1e-6 { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// Detects whether the slider's tail cap overlaps an earlier non-adjacent segment of the same slider.
    private static func tailOverlapsEarlierSegment(_ points: [CGPoint], borderSize: CGFloat) -> Bool {
        let n = points.count
        guard n >= 3 else { return false }
        var cum = [CGFloat](repeating: 0, count: n)
        for i in 1..<n {
            cum[i] = cum[i - 1] + hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
        }
        let total = cum[n - 1]
        let minArcGap = borderSize * 1.05
        guard total > minArcGap else { return false }
        let tail = points[n - 1]
        let threshold = borderSize * 1.02
        for i in 0..<(n - 2) {
            if total - cum[i + 1] < minArcGap { break }
            if pointToSegmentDistance(tail, points[i], points[i + 1]) < threshold {
                return true
            }
        }
        return false
    }

    /// Thread-safe CoreGraphics rasterizer returning a CGImage + world-space rect.
    /// Uses osu!stable-style concentric 3D cylindrical depth shading (outer dark rim -> luminous center spine)
    /// so overlapping slider arms carve a clear dark valley between distinct 3D tubes, plus a clean tail-cap
    /// contour arc whenever a slider folds back over itself and swallows its own tail border.
    static func renderSliderImage(points: [CGPoint], borderSize: CGFloat, trackSize: CGFloat,
                                  borderColor: CGColor, trackColor: CGColor,
                                  targetScale: CGFloat, maxPixelSide: CGFloat,
                                  flatness: CGFloat, highQuality: Bool = true) -> (image: CGImage, rect: CGRect)? {
        guard let first = points.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        let pad = borderSize * 0.5 + 3
        let rect = CGRect(
            x: floor(minX - pad),
            y: floor(minY - pad),
            width: ceil(maxX - minX + pad * 2),
            height: ceil(maxY - minY + pad * 2)
        )
        guard rect.width > 0, rect.height > 0 else { return nil }

        let maxDim = max(rect.width, rect.height)
        let renderScale = min(targetScale, maxPixelSide / max(1, maxDim))
        let pixelW = max(1, Int(ceil(rect.width * renderScale)))
        let pixelH = max(1, Int(ceil(rect.height * renderScale)))

        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: rgbColorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setFlatness(flatness)
        ctx.interpolationQuality = .low
        ctx.scaleBy(x: CGFloat(pixelW) / rect.width, y: CGFloat(pixelH) / rect.height)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)

        let cgPath = CGMutablePath()
        cgPath.move(to: first)
        if points.count == 1 {
            cgPath.addLine(to: CGPoint(x: first.x + 0.01, y: first.y))
        } else {
            for p in points.dropFirst() {
                cgPath.addLine(to: p)
            }
        }

        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // 1. Crisp opaque slider border (matches osu!stable)
        ctx.setBlendMode(.normal)
        ctx.addPath(cgPath)
        ctx.setStrokeColor(borderColor)
        ctx.setLineWidth(borderSize)
        ctx.strokePath()

        // 2. osu!stable 3D cylindrical tube interior: concentric .copy passes from widest (dark outer rim)
        //    to narrowest (luminous center spine). Because each narrower stroke overwrites wider ones,
        //    overlapping arms automatically preserve minimum-distance-to-centerline depth shading
        //    (dark crease valley between arms, bright cylindrical ridge along each arm and tail).
        let (tr, tg, tb, _) = rgbaComponents(trackColor)
        let (br, bg, bb, _) = rgbaComponents(borderColor)

        let r0 = tr * 0.48, g0 = tg * 0.48, b0 = tb * 0.48, a0: CGFloat = 0.78
        let r1 = min(1.0, tr * 1.45 + 0.21 + br * 0.10)
        let g1 = min(1.0, tg * 1.45 + 0.21 + bg * 0.10)
        let b1 = min(1.0, tb * 1.45 + 0.21 + bb * 0.10)
        let a1: CGFloat = 0.66

        let fractions: [CGFloat] = highQuality
            ? [1.00, 0.86, 0.72, 0.58, 0.44, 0.30, 0.16]
            : [1.00, 0.72, 0.44, 0.16]

        ctx.setBlendMode(.copy)
        for frac in fractions {
            let norm = max(0, min(1, (1.0 - frac) / 0.84))
            let u = pow(norm, 1.35)
            let cr = r0 + (r1 - r0) * u
            let cg = g0 + (g1 - g0) * u
            let cb = b0 + (b1 - b0) * u
            let ca = a0 + (a1 - a0) * u
            ctx.addPath(cgPath)
            ctx.setStrokeColor(red: cr, green: cg, blue: cb, alpha: ca)
            ctx.setLineWidth(trackSize * frac)
            ctx.strokePath()
        }

        // 3. When a slider folds back tightly so its tail cap gets swallowed by an earlier arm,
        //    draw a clean rounded tail-cap border arc (facing along the final segment, never cutting
        //    across the slider neck) so the exact tail edge remains unmistakable even on transparent-end skins.
        if points.count >= 3, tailOverlapsEarlierSegment(points, borderSize: borderSize) {
            let tail = points[points.count - 1]
            var prev = points[points.count - 2]
            if hypot(tail.x - prev.x, tail.y - prev.y) < 0.5, points.count >= 4 {
                prev = points[points.count - 3]
            }
            let heading = atan2(tail.y - prev.y, tail.x - prev.x)
            let borderThickness = max(2, (borderSize - trackSize) * 0.5)
            let capRadius = (borderSize + trackSize) * 0.25
            let arcHalf: CGFloat = .pi * 0.57

            ctx.setBlendMode(.normal)
            ctx.setLineCap(.round)

            // Subtle dark drop-shadow rim outside the tail cap for crisp separation from the overlapped arm
            ctx.addArc(center: tail, radius: capRadius + borderThickness * 0.28,
                       startAngle: heading - arcHalf, endAngle: heading + arcHalf, clockwise: false)
            ctx.setStrokeColor(red: 0, green: 0, blue: 0, alpha: 0.48)
            ctx.setLineWidth(borderThickness * 0.55)
            ctx.strokePath()

            // Crisp translucent tail-cap border arc matching the slider's border color
            ctx.addArc(center: tail, radius: capRadius,
                       startAngle: heading - arcHalf, endAngle: heading + arcHalf, clockwise: false)
            ctx.setStrokeColor(red: br, green: bg, blue: bb, alpha: 0.78)
            ctx.setLineWidth(borderThickness * 0.72)
            ctx.strokePath()
        }

        guard let cgImage = ctx.makeImage() else { return nil }
        return (cgImage, rect)
    }

    private func applyFullSliderBody() {
        guard let sprite = bodySprite else { return }
        if let tex = sliderFullTexture {
            sprite.texture = tex
            sprite.size = sliderFullRect.size
            sprite.position = CGPoint(x: sliderFullRect.midX, y: sliderFullRect.midY)
            sprite.isHidden = false
            return
        }
        // Keep any existing snaked frame visible while full-res finishes off the main thread.
        requestFullSliderBodyAsync(applyWhenReady: true)
    }

    private func applyFullSliderBodySync() {
        guard let sprite = bodySprite else { return }
        if sliderFullTexture == nil,
           let rendered = Self.renderSliderImage(
               points: sliderPolyline,
               borderSize: sliderBorderSize,
               trackSize: sliderTrackSize,
               borderColor: sliderBorderCGColor,
               trackColor: sliderTrackCGColor,
               targetScale: sliderRenderScale,
               maxPixelSide: memProfile.sliderFullMaxPixelSide,
               flatness: 0.45,
               highQuality: true
           ) {
            let tex = SKTexture(cgImage: rendered.image)
            tex.filteringMode = .linear
            sliderFullTexture = tex
            sliderFullRect = rendered.rect
        }
        guard let tex = sliderFullTexture else {
            sprite.isHidden = true
            return
        }
        sprite.texture = tex
        sprite.size = sliderFullRect.size
        sprite.position = CGPoint(x: sliderFullRect.midX, y: sliderFullRect.midY)
        sprite.isHidden = false
    }

    private func requestFullSliderBodyAsync(applyWhenReady: Bool) {
        if sliderFullTexture != nil || fullRenderInFlight || isFinished { return }
        fullRenderInFlight = true
        let pts = sliderPolyline
        let borderSize = sliderBorderSize
        let trackSize = sliderTrackSize
        let borderCG = sliderBorderCGColor
        let trackCG = sliderTrackCGColor
        let targetScale = sliderRenderScale
        let fullMaxPixel = memProfile.sliderFullMaxPixelSide

        renderQueue.async { [weak self] in
            let rendered = Self.renderSliderImage(
                points: pts,
                borderSize: borderSize,
                trackSize: trackSize,
                borderColor: borderCG,
                trackColor: trackCG,
                targetScale: targetScale,
                maxPixelSide: fullMaxPixel,
                flatness: 0.45,
                highQuality: true
            )
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.fullRenderInFlight = false
                guard !self.isFinished, let rendered else { return }
                let tex = SKTexture(cgImage: rendered.image)
                tex.filteringMode = .linear
                self.sliderFullTexture = tex
                self.sliderFullRect = rendered.rect
                if applyWhenReady || (self.drawnRange.0 == 0 && self.drawnRange.1 == 1) {
                    if let sprite = self.bodySprite {
                        sprite.texture = tex
                        sprite.size = rendered.rect.size
                        sprite.position = CGPoint(x: rendered.rect.midX, y: rendered.rect.midY)
                        sprite.isHidden = false
                    }
                }
            }
        }
    }

    /// Renders snaked slider frames on a background queue with latest-frame coalescing so the main thread never stalls.
    private func requestSnakedSliderBody(from: Double, to: Double) {
        if isFinished { return }
        if snakeRenderInFlight {
            pendingSnakeRange = (from, to)
            return
        }
        snakeRenderInFlight = true
        let gen = snakeGeneration
        let sliced = slicePolyline(from: from, to: to)
        let borderSize = sliderBorderSize
        let trackSize = sliderTrackSize
        let borderCG = sliderBorderCGColor
        let trackCG = sliderTrackCGColor
        let complex = isComplexSlider
        let targetScale = complex ? memProfile.sliderSnakeComplexScale : memProfile.sliderSnakeNormalScale
        let maxPixelSide: CGFloat = complex ? memProfile.sliderSnakeComplexMaxPixel : memProfile.sliderSnakeNormalMaxPixel
        let flatness: CGFloat = 0.65

        renderQueue.async { [weak self] in
            let rendered = Self.renderSliderImage(
                points: sliced,
                borderSize: borderSize,
                trackSize: trackSize,
                borderColor: borderCG,
                trackColor: trackCG,
                targetScale: targetScale,
                maxPixelSide: maxPixelSide,
                flatness: flatness,
                highQuality: false
            )
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.snakeRenderInFlight = false
                if !self.isFinished, self.snakeGeneration == gen, let rendered, let sprite = self.bodySprite {
                    let tex = SKTexture(cgImage: rendered.image)
                    tex.filteringMode = .linear
                    sprite.texture = tex
                    sprite.size = rendered.rect.size
                    sprite.position = CGPoint(x: rendered.rect.midX, y: rendered.rect.midY)
                    sprite.isHidden = false
                }
                if let pending = self.pendingSnakeRange {
                    self.pendingSnakeRange = nil
                    if !self.isFinished, self.snakeGeneration == gen {
                        self.requestSnakedSliderBody(from: pending.0, to: pending.1)
                    }
                }
            }
        }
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

        if path != nil, bodySprite != nil {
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
                if from <= 0.002 && to >= 0.998 {
                    if drawnRange.0 != 0 || drawnRange.1 != 1 {
                        drawnRange = (0, 1)
                        pendingSnakeRange = nil
                        snakeGeneration &+= 1
                        applyFullSliderBody()
                    }
                } else if newAlpha > 0.01 {
                    let minDelta = isComplexSlider ? 0.02 : 0.014
                    let minInterval = isComplexSlider ? 32.0 : 24.0
                    let firstDraw = drawnRange.0 < 0
                    let deltaChanged = abs(from - drawnRange.0) > minDelta || abs(to - drawnRange.1) > minDelta
                    if firstDraw || (deltaChanged && (now - lastSnakeUpdate >= minInterval)) {
                        drawnRange = (from, to)
                        lastSnakeUpdate = now
                        requestSnakedSliderBody(from: from, to: to)
                    }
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
        headWasHit = true
        headRing.run(Self.headRingHitAction)
        headDigits?.run(Self.headDigitsHitAction)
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
        isFinished = true
        pendingSnakeRange = nil
        snakeGeneration &+= 1
        followVisible = false
        if object.kind.isCircleOnly {
            approach.isHidden = true
            approachActive = false
            if headWasHit {
                // headHit() already animates headRing (240ms expand+fade) and headDigits (60ms fast vanish).
                run(Self.finishCircleHitAction)
            } else {
                run(Self.finishMissAction)
            }
            return
        }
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
    private let meterScaledSize: CGSize
    private let usesClassicMeter: Bool
    private var lastMeterProgress: CGFloat = -1
    private let unit: CGFloat
    private var spinTop: SKSpriteNode?, middle: SKSpriteNode?, middle2: SKSpriteNode?, glow: SKSpriteNode?

    init(duration: Double, fieldHeight: CGFloat) {
        unit = min(1, fieldHeight * 0.9 / max(1, Assets.size("spinner-circle").height))
        meterBaseTexture = meter.texture
        meterScaledSize = CGSize(width: meter.size.width * unit, height: meter.size.height * unit)
        let isNewStyle = Assets.hasCustom("spinner-top") || Assets.hasCustom("spinner-bottom")
        usesClassicMeter = !isNewStyle
        super.init()

        let background = Assets.sprite("spinner-background")
        background.setScale(unit)
        background.alpha = 0.6
        background.zPosition = 0.0
        addChild(background)

        // Direct UV sub-rect cropping instead of SKCropNode avoids offscreen stencil render passes.
        // Keep meter scale at 1.0 and apply unit directly to size so dynamic height updates never drift.
        meter.anchorPoint = CGPoint(x: 0.5, y: 0)
        meter.position = CGPoint(x: 0, y: -meterScaledSize.height / 2)
        meter.size = CGSize(width: meterScaledSize.width, height: 0)
        meter.zPosition = 0.1
        meter.isHidden = true
        addChild(meter)

        disc.setScale(unit)
        disc.zPosition = 0.3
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
            _ = layer("spinner-bottom", z: 0.2)
            spinTop = layer("spinner-top", z: 0.4)
            middle = layer("spinner-middle", z: 0.5)
            middle2 = layer("spinner-middle2", z: 0.6)
            middle2?.isHidden = true
            glow = layer("spinner-glow", z: 0.7)
            glow?.blendMode = .add
            glow?.alpha = 0
            if let osu = layer("spinner-osu", z: 1.0) { osu.position = CGPoint(x: 0, y: fieldHeight * 0.3) }
            if let rpm = layer("spinner-rpm", z: 1.0) { rpm.position = CGPoint(x: 0, y: -fieldHeight * 0.42) }
        }
        ring.setScale(unit * 1.7)
        ring.zPosition = 0.8
        addChild(ring)

        spinText.position = CGPoint(x: 0, y: -fieldHeight * 0.38)
        spinText.setScale(unit)
        spinText.zPosition = 1.1
        addChild(spinText)
        clearText.position = CGPoint(x: 0, y: fieldHeight * 0.3)
        clearText.setScale(unit)
        clearText.alpha = 0
        clearText.zPosition = 1.1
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
                    meter.size = CGSize(width: meterScaledSize.width, height: meterScaledSize.height * p)
                }
            }
        }
        if delta != 0 { spinText.alpha = 0 }
        clearText.alpha = cleared ? 1 : 0
    }
}
