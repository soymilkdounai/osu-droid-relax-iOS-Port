import UIKit
import SpriteKit
import AVFoundation

/// Gameplay with Relax always on: no tapping, just aim.
final class GameScene: SKScene {
    private let map: Beatmap
    private let hitWindow: HitWindow
    private var score: Score
    private let input = CursorInput()
    private var player: AVAudioPlayer?

    private var nextObject = 0
    private var active: [ObjectNode] = []
    private var startHostTime: CFTimeInterval = 0
    private var leadIn: Double = 1500
    private var audioStarted = false
    private var finished = false
    private var pausedByUser = false
    private var pausedAt: CFTimeInterval = 0

    private let scoreLabel = SKLabelNode(fontNamed: "Menlo-Bold")
    private let comboLabel = SKLabelNode(fontNamed: "Menlo-Bold")
    private let accuracyLabel = SKLabelNode(fontNamed: "Menlo-Bold")
    private var cursorNodes: [SKSpriteNode] = []

    // Playfield: 80% of screen height, 4:3, centred.
    private var fieldScale: CGFloat { size.height * 0.8 / 384 }
    private var objectScale: CGFloat { CGFloat(droidScale(cs: map.cs)) * fieldScale }
    private var radius: CGFloat { 64 * objectScale }

    init(size: CGSize, map: Beatmap) {
        self.map = map
        hitWindow = HitWindow(od: Double(map.od))
        score = Score(map: map)
        super.init(size: size)
        scaleMode = .aspectFit
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func toScreen(_ p: CGPoint) -> CGPoint {
        CGPoint(x: size.width / 2 + (p.x - 256) * fieldScale, y: size.height / 2 - (p.y - 192) * fieldScale)
    }

    override func didMove(to view: SKView) {
        backgroundColor = .black
        if let name = map.background,
           let image = UIImage(contentsOfFile: map.url.deletingLastPathComponent().appendingPathComponent(name).path) {
            let bg = SKSpriteNode(texture: SKTexture(image: image))
            let s = max(size.width / image.size.width, size.height / image.size.height)
            bg.size = CGSize(width: image.size.width * s, height: image.size.height * s)
            bg.position = CGPoint(x: size.width / 2, y: size.height / 2)
            bg.alpha = 0.25
            bg.zPosition = -100
            addChild(bg)
        }
        addLabel(scoreLabel, x: size.width - 20, y: size.height - 50, size: 40, align: .right)
        addLabel(accuracyLabel, x: size.width - 20, y: size.height - 90, size: 24, align: .right)
        addLabel(comboLabel, x: 20, y: 20, size: 40, align: .left)
        let pause = SKLabelNode(fontNamed: "Menlo-Bold")
        pause.text = "II"
        pause.name = "pause"
        pause.fontSize = 36
        pause.position = CGPoint(x: 40, y: size.height - 50)
        pause.zPosition = 500
        addChild(pause)

        let audio = map.url.deletingLastPathComponent().appendingPathComponent(map.audioFile)
        player = try? AVAudioPlayer(contentsOf: audio)
        guard player?.prepareToPlay() == true else {
            finish(message: "This song's audio format can't be played yet.")
            return
        }
        Sounds.shared.preload(["normal-hitnormal", "soft-hitnormal", "drum-hitnormal", "combobreak"])
        leadIn = max(1500, map.preempt - (map.objects.first?.time ?? 0) + 500)
        startHostTime = CACurrentMediaTime()
        updateHUD()
        NotificationCenter.default.addObserver(self, selector: #selector(pauseGame),
                                               name: UIApplication.willResignActiveNotification, object: nil)
    }

    private func addLabel(_ label: SKLabelNode, x: CGFloat, y: CGFloat, size: CGFloat,
                          align: SKLabelHorizontalAlignmentMode) {
        label.position = CGPoint(x: x, y: y)
        label.horizontalAlignmentMode = align
        label.fontSize = size
        label.zPosition = 500
        addChild(label)
    }

    override func willMove(from view: SKView) {
        player?.stop()
        NotificationCenter.default.removeObserver(self)
    }

    /// Song time in milliseconds. Negative during the lead-in.
    private var songTime: Double {
        if audioStarted, let player { return player.currentTime * 1000 }
        return (CACurrentMediaTime() - startHostTime) * 1000 - leadIn
    }

    override func update(_ currentTime: TimeInterval) {
        guard !finished, !pausedByUser, let player else { return }
        if !audioStarted, songTime >= 0 {
            player.play()
            audioStarted = true
        }
        // currentTime resets to 0 when the song ends, so handle that case first.
        if audioStarted, !player.isPlaying {
            active.forEach { complete($0, result: 0) }
            active.removeAll()
            finish()
            return
        }
        let now = songTime

        while nextObject < map.objects.count, map.objects[nextObject].time - map.preempt <= now {
            let object = map.objects[nextObject]
            let fallback: [UIColor] = [.orange, .green, .systemBlue, .red]
            let palette = map.colors.isEmpty ? fallback : map.colors
            let node = ObjectNode(object: object, color: palette[object.comboColor % palette.count],
                                  scale: objectScale, convert: { self.toScreen($0) })
            node.zPosition = 100 - CGFloat(nextObject % 5000) * 0.01
            node.alpha = 0
            addChild(node)
            active.append(node)
            nextObject += 1
        }

        active.removeAll { node in
            let done = step(node, now: now)
            if done { node.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()])) }
            return done
        }

        updateCursors()
        if nextObject == map.objects.count, active.isEmpty,
           now > (map.objects.last?.time ?? 0) + 3000 { finish() }
    }

    /// Advances one object. Returns true when it is finished.
    private func step(_ node: ObjectNode, now: Double) -> Bool {
        let object = node.object
        let untilHit = object.time - now
        node.alpha = CGFloat(min(1, max(0, (map.preempt - untilHit) / min(400, map.preempt))))
        node.approach.setScale(objectScale * (1 + 2 * CGFloat(max(0, untilHit) / map.preempt)))

        switch object.kind {
        case .circle:
            // Relax: judged as soon as a cursor is on the circle at or after its time.
            if now >= object.time, cursor(over: node.head.position, radius: radius) {
                complete(node, result: hitWindow.result(for: now - object.time))
                return true
            }
            if now - object.time > hitWindow.meh {
                complete(node, result: 0)
                return true
            }

        case let .slider(path, spans, spanDuration, _):
            if !node.headJudged, now >= object.time {
                if cursor(over: node.head.position, radius: radius) {
                    node.headJudged = true
                    if now - object.time <= hitWindow.meh {
                        node.hits += 1
                        score.sliderPoint(30)
                        playHit(object)
                    } else { score.breakCombo() }
                    node.head.isHidden = true
                    node.approach.isHidden = true
                    updateHUD()
                } else if now - object.time > min(hitWindow.meh, spanDuration) {
                    node.headJudged = true
                    node.head.isHidden = true
                    node.approach.isHidden = true
                    score.breakCombo()
                    updateHUD()
                }
            }
            if now >= object.time {
                let elapsed = min(now - object.time, Double(spans) * spanDuration)
                let span = min(spans - 1, Int(elapsed / spanDuration))
                var progress = elapsed / spanDuration - Double(span)
                if span % 2 == 1 { progress = 1 - progress }
                let position = toScreen(path.position(at: progress))
                // The follow circle doubles the allowed distance once tracking.
                let reach = node.tracking ? radius * 2 : radius
                node.tracking = node.headJudged && input.all.contains {
                    $0.isDown && hypot($0.position.x - position.x, $0.position.y - position.y) <= reach
                }
                node.ball?.isHidden = false
                node.ball?.position = position
                node.follow?.isHidden = !node.tracking
                node.follow?.position = position

                while node.headJudged, node.nextEvent < node.events.count, node.events[node.nextEvent].time <= now {
                    if node.tracking {
                        node.hits += 1
                        score.sliderPoint(node.events[node.nextEvent].value)
                        playHit(object)
                    } else { score.breakCombo() }
                    node.nextEvent += 1
                    updateHUD()
                }
                if node.headJudged, node.nextEvent == node.events.count {
                    let ratio = Double(node.hits) / Double(node.total)
                    complete(node, result: ratio >= 1 ? 300 : ratio >= 0.5 ? 100 : ratio > 0 ? 50 : 0)
                    return true
                }
            }

        case let .spinner(end):
            if now >= object.time {
                let center = node.head.position
                for (id, c) in input.cursors where c.isDown {
                    let angle = atan2(c.position.y - center.y, c.position.x - center.x)
                    if let last = node.lastAngle[id] {
                        var delta = angle - last
                        if delta > .pi { delta -= 2 * .pi }
                        if delta < -.pi { delta += 2 * .pi }
                        node.spin += abs(delta)
                        node.head.zRotation += delta
                    }
                    node.lastAngle[id] = angle
                }
                if !input.all.contains(where: \.isDown) { node.lastAngle.removeAll() }
            }
            if now >= end {
                // Simplified requirement; the Android spinner formula is not yet ported.
                let needed = CGFloat((end - object.time) / 1000 * (2 + 0.2 * Double(map.od))) * 2 * .pi
                let ratio = needed > 0 ? node.spin / needed : 1
                complete(node, result: ratio >= 1 ? 300 : ratio >= 0.9 ? 100 : ratio >= 0.7 ? 50 : 0)
                return true
            }
        }
        return false
    }

    private func cursor(over p: CGPoint, radius: CGFloat) -> Bool {
        input.all.contains { hypot($0.position.x - p.x, $0.position.y - p.y) <= radius }
    }

    private func complete(_ node: ObjectNode, result: Int) {
        let hadCombo = score.combo
        var isSlider = false
        if case .slider = node.object.kind { isSlider = true }
        score.judge(result, addsCombo: !isSlider)
        if result == 0 {
            if hadCombo > 20 { Sounds.shared.play("combobreak") }
        } else if case .circle = node.object.kind {
            playHit(node.object)
        }
        let image = Assets.sprite("hit\(result)")
        image.position = node.ball?.position ?? node.head.position
        image.zPosition = 300
        image.setScale(objectScale)
        addChild(image)
        image.run(.sequence([.wait(forDuration: 0.4), .fadeOut(withDuration: 0.3), .removeFromParent()]))
        updateHUD()
    }

    private func playHit(_ object: HitObject) {
        let point = map.timingPoint(at: object.time + 5)
        var set = point?.sampleSet ?? 0
        if set == 0 { set = map.defaultSampleSet }
        let bank = set == 2 ? "soft" : set == 3 ? "drum" : "normal"
        let volume = point?.volume ?? 1
        Sounds.shared.play("\(bank)-hitnormal", volume: volume)
        for (bit, name) in [(2, "hitwhistle"), (4, "hitfinish"), (8, "hitclap")] where object.hitSound & bit != 0 {
            Sounds.shared.play("\(bank)-\(name)", volume: volume)
        }
    }

    private func updateHUD() {
        scoreLabel.text = String(format: "%08d", score.total)
        comboLabel.text = "\(score.combo)x"
        accuracyLabel.text = String(format: "%.2f%%", score.accuracy * 100)
    }

    private func updateCursors() {
        let down = input.all.filter(\.isDown)
        while cursorNodes.count < down.count {
            let node = Assets.sprite("cursor")
            node.zPosition = 400
            addChild(node)
            cursorNodes.append(node)
        }
        for (i, node) in cursorNodes.enumerated() {
            node.isHidden = i >= down.count
            if i < down.count { node.position = down[i].position }
        }
    }

    @objc private func pauseGame() {
        guard !finished, !pausedByUser else { return }
        pausedByUser = true
        player?.pause()
        pausedAt = CACurrentMediaTime()
        let overlay = SKNode()
        overlay.name = "overlay"
        overlay.zPosition = 600
        for (name, y) in [("pause-continue", 120.0), ("pause-retry", -20.0), ("pause-back", -160.0)] {
            let button = Assets.sprite(name)
            button.name = name
            button.position = CGPoint(x: size.width / 2, y: size.height / 2 + y)
            overlay.addChild(button)
        }
        addChild(overlay)
    }

    private func resume() {
        childNode(withName: "overlay")?.removeFromParent()
        if !audioStarted { startHostTime += CACurrentMediaTime() - pausedAt }
        if audioStarted { player?.play() }
        pausedByUser = false
    }

    private func finish(message: String? = nil) {
        guard !finished else { return }
        finished = true
        player?.stop()
        removeAllChildren()
        let lines = message.map { [$0] } ?? [
            "\(map.title) [\(map.version)]",
            "Score \(score.total)",
            String(format: "Accuracy %.2f%%   Max combo %dx", score.accuracy * 100, score.maxCombo),
            "300: \(score.n300)   100: \(score.n100)   50: \(score.n50)   Miss: \(score.misses)"]
        for (i, text) in (lines + ["Tap to go back"]).enumerated() {
            let label = SKLabelNode(fontNamed: "Menlo-Bold")
            label.text = text
            label.fontSize = 30
            label.position = CGPoint(x: size.width / 2, y: size.height * 0.75 - CGFloat(i) * 60)
            addChild(label)
        }
    }

    private func leave() {
        view?.presentScene(MainMenuScene(size: size), transition: .fade(withDuration: 0.3))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if finished { leave(); return }
        if let touch = touches.first {
            let names = nodes(at: touch.location(in: self)).compactMap(\.name)
            if pausedByUser {
                if names.contains("pause-continue") { resume() }
                else if names.contains("pause-retry") {
                    view?.presentScene(GameScene(size: size, map: map))
                } else if names.contains("pause-back") { leave() }
                return
            }
            if names.contains("pause") { pauseGame(); return }
        }
        input.began(touches, in: self)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        input.update(touches, in: self, down: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        input.update(touches, in: self, down: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        input.update(touches, in: self, down: false)
    }
}
