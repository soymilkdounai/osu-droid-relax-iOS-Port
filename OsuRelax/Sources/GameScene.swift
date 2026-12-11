import UIKit
import SpriteKit
import AVFoundation

struct ResultData {
    var map: Beatmap
    var mods: Mods
    var score: Int
    var accuracy: Double
    var maxCombo: Int
    var n300: Int, n100: Int, n50: Int, misses: Int
    var mark: String
    var fullCombo: Bool
    var failed: Bool
    var newBest = false
}

/// Gameplay. Relax (on by default) hits circles for you when the cursor is on them; without it you tap.
final class GameScene: SKScene {
    private enum State { case loading, playing, paused, failing, failed, finished }

    let map: Beatmap
    let mods: Mods
    private let diff: Difficulty
    private let cfg = GameSettings()
    private let hitWindow: HitWindow
    private var score: Score
    private var health: Health
    private let input = CursorInput()
    private var state = State.loading

    // Timing
    private var player: AVAudioPlayer?
    private var startHost: CFTimeInterval = 0
    private var leadIn: Double = 1500
    private var audioStarted = false
    private var lastAudio: Double = -1, lastHost: CFTimeInterval = 0
    private var lastNow: Double = -10_000
    private var latency: Double = 0
    private var pausedAt: CFTimeInterval = 0
    private var failStart: CFTimeInterval = 0
    /// File time x audioScale = song time (1.5 when the pitched Nightcore copy of the song is playing).
    private var audioScale = 1.0
    // Nightcore drum beat: kick and clap on the beats, hat between them, crash every 4 bars.
    private var ncBeats: [(time: Double, names: [String])] = []
    private var ncNext = 0

    // Objects
    private var nextObject = 0
    private var active: [ObjectNode] = []
    private var sliderBreaks = 0
    private var autoIndex = 0
    private var lastCursor = CGPoint.zero

    // Layout
    private var fieldScale: CGFloat { size.height * 0.8 / 384 * cfg.playfield }
    private var objectScale: CGFloat { CGFloat(droidScale(cs: diff.cs)) * fieldScale }
    private var radius: CGFloat { 64 * objectScale }
    private var stackScale: CGFloat { (1 - 0.7 * (CGFloat(diff.cs) - 5) / 5) / 2 }

    // HUD
    private let hud = SKNode()
    private let scoreNode = SKNode(), accuracyNode = SKNode(), comboNode = SKNode()
    private var healthMask = SKSpriteNode()
    private var healthMarker = SKSpriteNode()
    private var healthOrigin = CGPoint.zero
    private var healthFillSize = CGSize.zero
    private var healthNewStyle = false
    private var shownHealth: CGFloat = 1
    private let progressBar = SKSpriteNode(color: UIColor(white: 1, alpha: 0.6), size: CGSize(width: 1, height: 4))
    private let fpsLabel = SKLabelNode(fontNamed: "Menlo-Bold")
    private let statsLabel = SKLabelNode(fontNamed: "Menlo-Bold")
    private let loadingLabel = SKLabelNode(fontNamed: "HelveticaNeue-Light")
    private var skipButton: SKSpriteNode?
    private var displayedScore = -1, displayedCombo = -1, displayedAccuracy = -1.0
    private var cursorNodes: [SKSpriteNode] = []
    private var lastTrail: [Int: CGPoint] = [:]
    private var frames = 0
    private var fpsClock: CFTimeInterval = 0
    private var breakIndex = 0
    private var inBreak = false
    private var backgroundNode: SKSpriteNode?
    private var haptics: UIImpactFeedbackGenerator?

    private struct FollowPair {
        let from: CGPoint, to: CGPoint, start: Double, duration: Double, count: Int
        var dots: [SKSpriteNode] = []
        var made = false
    }
    private var followPairs: [FollowPair] = []
    private var followNext = 0
    /// Gap between follow-point dots (osu! px on screen); small enough to read as a dotted line.
    private var followSpacing: CGFloat { 18 * fieldScale }

    init(size: CGSize, map: Beatmap, mods: Mods) {
        self.map = map
        self.mods = mods
        diff = Difficulty(map: map, mods: mods)
        hitWindow = HitWindow(od: Double(diff.od))
        score = Score(difficulty: diff, mods: mods)
        health = Health(hp: diff.hp)
        super.init(size: size)
        scaleMode = .aspectFit
        input.palmRejection = cfg.palmRejection
        configureEdgeKeys()
    }

    /// Without Relax the strips beside the 4:3 playfield work as two keys. On wide screens that is the whole margin;
    /// on screens close to 4:3 the strips never get thinner than 12% of the width.
    private func configureEdgeKeys() {
        guard !mods.relaxLike else { return }
        let margin = (size.width - 512 * fieldScale) / 2
        input.sceneWidth = size.width
        input.keyZoneWidth = max(margin, size.width * 0.12)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: setup

    override func didMove(to view: SKView) {
        backgroundColor = .black
        view.isMultipleTouchEnabled = true
        Assets.beatmapFolder = Settings.shared.bool("beatmapSkin") ? map.folder : nil
        Sounds.shared.beatmapFolder = Settings.shared.bool("beatmapSkin") ? map.folder : nil
        MusicPlayer.shared.halt()
        if cfg.vibrateCircle || cfg.vibrateSlider || cfg.vibrateSpinner {
            haptics = UIImpactFeedbackGenerator(style: .light)
        }

        if let url = BeatmapFiles.background(map.background, in: map.folder),
           let image = BeatmapFiles.image(at: url) {
            let bg = SKSpriteNode(texture: SKTexture(image: image))
            let sx = size.width / image.size.width, sy = size.height / image.size.height
            let s = cfg.keepAspect ? min(sx, sy) : max(sx, sy)
            bg.size = CGSize(width: image.size.width * s, height: image.size.height * s)
            bg.position = CGPoint(x: size.width / 2, y: size.height / 2)
            bg.alpha = 1 - cfg.dim
            bg.zPosition = -100
            addChild(bg)
            backgroundNode = bg
        }
        if cfg.border {
            // Like the Android client: the whole screen frame, scaled down by the playfield size.
            let w = size.width * cfg.playfield, h = size.height * cfg.playfield
            let rect = CGRect(x: size.width / 2 - w / 2, y: size.height / 2 - h / 2, width: w, height: h)
            let border = SKShapeNode(rect: rect)
            let brightness = 1 - cfg.dim
            border.strokeColor = UIColor(white: 1, alpha: 0.2 + 0.6 * brightness)
            border.lineWidth = max(2, 5 * cfg.playfield)
            border.zPosition = -50
            addChild(border)
        }
        buildHUD()

        loadingLabel.text = "Loading..."
        loadingLabel.fontSize = 36
        loadingLabel.position = CGPoint(x: size.width / 2, y: size.height / 2)
        loadingLabel.zPosition = 900
        addChild(loadingLabel)

        let audio = BeatmapFiles.audio(map.audioFile, in: map.folder) ?? map.folder.appendingPathComponent(map.audioFile)
        let wantsNightcore = mods.has(.nightCore)
        let rate = mods.rate
        Task { [weak self] in
            let url = await AudioLoader.playable(audio)
            // Nightcore needs the pitch raised too, which only a re-labelled copy of the song can do.
            var pitched: URL?
            if wantsNightcore, let url { pitched = await AudioLoader.nightcore(url, factor: rate) }
            guard let self else { return }
            self.begin(audioURL: pitched ?? url, audioScale: pitched == nil ? 1 : rate)
        }
    }

    /// `audioScale` is how much faster the audio file itself already runs than the original song (1.5 for the
    /// pitched Nightcore copy, otherwise 1), so file time can be turned back into song time.
    private func begin(audioURL: URL?, audioScale: Double) {
        guard state == .loading else { return }
        self.audioScale = audioScale
        guard let audioURL, let p = try? AVAudioPlayer(contentsOf: audioURL) else {
            loadingLabel.text = "This song's audio could not be played.\nTap to go back."
            loadingLabel.numberOfLines = 0
            loadingLabel.preferredMaxLayoutWidth = size.width * 0.8
            state = .finished
            return
        }
        p.enableRate = true
        p.volume = Settings.shared.musicVolume
        p.prepareToPlay()
        p.rate = Float(mods.rate / audioScale)
        player = p
        if mods.has(.nightCore) { ncBeats = nightcoreBeats(songLength: p.duration * 1000 * audioScale) }
        loadingLabel.removeFromParent()

        var names = ["hitcircle", "hitcircleoverlay", "approachcircle", "sliderfollowcircle", "sliderendcircle",
                     "sliderendcircleoverlay", "sliderscorepoint", "reversearrow", "cursor",
                     "hit300", "hit100", "hit50", "hit0", "lighting", "followpoint"] + Assets.frameNames("sliderb")
        names += (0...9).flatMap { ["\(Skin.config.hitCirclePrefix)-\($0)", "\(Skin.config.scorePrefix)-\($0)"] }
        SKTexture.preload(names.filter(Assets.exists).map(Assets.texture)) {}

        let setOffset = Double(Library.sets.first { $0.folder == map.folder.lastPathComponent }?.offset ?? 0)
        latency = AVAudioSession.sharedInstance().outputLatency * 1000 + cfg.offset + setOffset
        leadIn = max(1500, Difficulty(map: map, mods: mods).preempt - (map.objects.first?.time ?? 0) + 500)
        startHost = CACurrentMediaTime()
        fpsClock = startHost
        state = .playing
        Sounds.shared.preload(["normal-hitnormal", "soft-hitnormal", "drum-hitnormal", "combobreak",
                               "normal-slidertick", "normal-sliderslide", "failsound", "sectionpass", "sectionfail"]
                              + (mods.has(.nightCore) ? ["nightcore-kick", "nightcore-clap", "nightcore-hat", "nightcore-finish"] : []))
        NotificationCenter.default.addObserver(self, selector: #selector(pauseGame),
                                               name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(pauseGame),
                                               name: AVAudioSession.interruptionNotification, object: nil)
    }

    override func willMove(from view: SKView) {
        player?.stop()
        Sounds.shared.stopLoop()
        // The fail sample keeps playing after Retry / Back unless it is cut here.
        Sounds.shared.stop(["failsound", "nightcore-finish"])
        NotificationCenter.default.removeObserver(self)
        Assets.beatmapFolder = nil
        Sounds.shared.beatmapFolder = nil
    }

    private func buildHUD() {
        hud.zPosition = 500
        addChild(hud)
        buildHealthBar()

        scoreNode.position = CGPoint(x: size.width - 14, y: size.height - 36)
        accuracyNode.position = CGPoint(x: size.width - 14, y: size.height - 80)
        comboNode.position = CGPoint(x: 14, y: 40)
        [scoreNode, accuracyNode, comboNode].forEach { hud.addChild($0) }

        progressBar.anchorPoint = CGPoint(x: 0, y: 1)
        progressBar.position = CGPoint(x: 0, y: size.height)
        progressBar.size.width = 1
        hud.addChild(progressBar)

        for label in [fpsLabel, statsLabel] {
            label.fontSize = 18
            label.fontColor = UIColor(white: 1, alpha: 0.8)
            hud.addChild(label)
        }
        fpsLabel.horizontalAlignmentMode = .left
        fpsLabel.position = CGPoint(x: 14, y: size.height - 86)
        fpsLabel.isHidden = !cfg.showFPS
        statsLabel.horizontalAlignmentMode = .right
        statsLabel.position = CGPoint(x: size.width - 14, y: size.height - 108)
        statsLabel.isHidden = !cfg.showStats

        let pause = SKLabelNode(fontNamed: "Menlo-Bold")
        pause.text = "II"
        pause.name = "pause"
        pause.fontSize = 30
        pause.position = CGPoint(x: size.width / 2, y: size.height - 40)
        pause.alpha = 0.5
        hud.addChild(pause)

        // "Hide in-game UI" hides everything except the pause button, so you can still pause.
        for child in hud.children where child !== pause { child.isHidden = cfg.hideUI }
        refreshHUD(force: true)
    }

    /// Health bar placed like HUDHealthBar.kt: fill inset in the background, cropped from the right.
    private func buildHealthBar() {
        let bg = Assets.nativeSprite("scorebar-bg")
        bg.anchorPoint = CGPoint(x: 0, y: 1)
        bg.position = CGPoint(x: 0, y: size.height)
        hud.addChild(bg)
        healthBackground = bg

        healthNewStyle = Assets.hasCustom("scorebar-marker")
        let name = Assets.frameNames("scorebar-colour", separator: "-").first
            ?? Assets.frameNames("scorebar-colour").first ?? "scorebar-colour"
        let fill = Assets.nativeSprite(name)
        fill.anchorPoint = CGPoint(x: 0, y: 1)
        healthFillSize = fill.size
        healthOrigin = healthNewStyle ? CGPoint(x: 12, y: -12.48) : CGPoint(x: 4.8, y: -16)

        let crop = SKCropNode()
        crop.position = healthOrigin
        crop.zPosition = 0.1
        healthMask = SKSpriteNode(color: .white, size: fill.size)
        healthMask.anchorPoint = CGPoint(x: 0, y: 1)
        crop.maskNode = healthMask
        crop.addChild(fill)
        bg.addChild(crop)

        healthMarker = Assets.nativeSprite(healthNewStyle ? "scorebar-marker" : "scorebar-ki")
        healthMarker.zPosition = 0.2
        if healthNewStyle { healthMarker.blendMode = .add }
        bg.addChild(healthMarker)
        updateHealthBar(immediately: true)
    }

    private func updateHealthBar(immediately: Bool = false) {
        let target = CGFloat(max(0, min(1, health.value)))
        shownHealth = immediately ? target : shownHealth + (target - shownHealth) * 0.25
        healthMask.size.width = max(0.01, healthFillSize.width * shownHealth)
        healthMarker.position = CGPoint(x: healthOrigin.x + healthFillSize.width * shownHealth,
                                        y: healthOrigin.y - healthFillSize.height / 2)
        if !healthNewStyle {
            let name = health.value < 0.2 ? "scorebar-kidanger2" : health.value < 0.5 ? "scorebar-kidanger" : "scorebar-ki"
            if Assets.exists(name) { healthMarker.texture = Assets.texture(name) }
        }
    }

    // MARK: coordinates

    private func toScreen(_ p: CGPoint) -> CGPoint {
        let y = mods.has(.hardRock) ? 384 - p.y : p.y
        return CGPoint(x: size.width / 2 + (p.x - 256) * fieldScale, y: size.height / 2 - (y - 192) * fieldScale)
    }

    private func converter(for object: HitObject) -> (CGPoint) -> CGPoint {
        let offset = CGFloat(object.stackHeight) * -6.4 * stackScale
        return { [unowned self] p in self.toScreen(CGPoint(x: p.x + offset, y: p.y + offset)) }
    }

    // MARK: time

    private func songTime() -> Double {
        let host = CACurrentMediaTime()
        if audioStarted, let p = player {
            let audio = p.currentTime * 1000 * audioScale
            if audio != lastAudio { lastAudio = audio; lastHost = host }
            var estimate = lastAudio + (host - lastHost) * 1000 * mods.rate
            if abs(estimate - audio) > 40 { estimate = audio }
            return estimate - latency
        }
        return (host - startHost) * 1000 * mods.rate - leadIn - latency
    }

    // MARK: nightcore beat

    /// 4/4 grid from every red timing line: kick on beats 1 and 3, clap on 2 and 4, hat on the off-beats and a crash
    /// together with the kick at the start of every fourth bar.
    private func nightcoreBeats(songLength: Double) -> [(time: Double, names: [String])] {
        let lines = map.timing.filter { $0.uninherited && $0.beatLength >= 100 }
        var beats: [(time: Double, names: [String])] = []
        for (i, line) in lines.enumerated() {
            let end = i + 1 < lines.count ? lines[i + 1].time : songLength
            // The first line also fills the time before it, so the beat starts with the song.
            var k = i == 0 ? -Int(max(0, line.time) / line.beatLength) : 0
            var t = line.time + Double(k) * line.beatLength
            while t < end - 1, beats.count < 200_000 {
                let inBar = ((k % 4) + 4) % 4
                var names = [inBar % 2 == 0 ? "nightcore-kick" : "nightcore-clap"]
                if ((k % 16) + 16) % 16 == 0 { names.append("nightcore-finish") }
                if t >= 0 { beats.append((t, names)) }
                let half = t + line.beatLength / 2
                if half < end - 1, half >= 0 { beats.append((half, ["nightcore-hat"])) }
                k += 1
                t = line.time + Double(k) * line.beatLength
            }
        }
        return beats.sorted { $0.time < $1.time }
    }

    private func playNightcoreBeats(_ now: Double) {
        guard mods.has(.nightCore) else { return }
        while ncNext < ncBeats.count, ncBeats[ncNext].time <= now {
            let beat = ncBeats[ncNext]
            ncNext += 1
            // Beats skipped by the intro skip or a lag spike stay silent instead of piling up.
            guard now - beat.time < 120 else { continue }
            for name in beat.names { Sounds.shared.play(name, volume: name == "nightcore-hat" ? 0.5 : 0.9) }
        }
    }

    // MARK: frame

    override func update(_ currentTime: TimeInterval) {
        frames += 1
        let host = CACurrentMediaTime()
        if host - fpsClock >= 0.5, state != .loading {
            fpsLabel.text = "\(Int(Double(frames) / (host - fpsClock))) fps"
            frames = 0
            fpsClock = host
        }
        switch state {
        case .playing: play()
        case .failing: failAnimation()
        default: break
        }
    }

    private func play() {
        guard let player else { return }
        if !audioStarted, (CACurrentMediaTime() - startHost) * 1000 * mods.rate >= leadIn {
            player.play()
            audioStarted = true
        }
        if audioStarted, !player.isPlaying {
            finishPlay()
            return
        }
        let now = songTime()
        let dt = lastNow < -9000 ? 0 : max(0, now - lastNow)
        lastNow = now
        playNightcoreBeats(now)

        spawn(now)
        updateFollowPoints(now)
        updateComboBurst()
        processBreaks(now)

        if !inBreak, now > (map.objects.first?.time ?? 0) - 500 { health.drain(ms: dt) }

        let virtual = mods.has(.auto) ? autoCursor(now) : nil
        for tap in input.consumeTaps() where !mods.relaxLike { manualTap(tap.position, now: now) }

        var i = 0
        while i < active.count {
            let node = active[i]
            if step(node, now: now, virtual: virtual) {
                node.finish(hit: node.hits > 0 || node.headJudged)
                active.remove(at: i)
            } else {
                node.refresh(now: now)
                i += 1
            }
        }
        updateSlideSound()
        updateCursors(virtual)
        refreshHUD()
        if fails() { startFail(); return }
        updateSkip(now)

        let first = map.objects.first?.time ?? 0
        let last = map.objects.last?.endTime ?? 0
        progressBar.size.width = size.width * CGFloat(min(1, max(0, (now - first) / max(1, last - first))))
        if nextObject == map.objects.count, active.isEmpty, now > last + 1000 { finishPlay() }
    }

    private func spawn(_ now: Double) {
        let preempt = diff.preempt
        while nextObject < map.objects.count, map.objects[nextObject].time - preempt <= now {
            let object = map.objects[nextObject]
            let palette: [UIColor] = cfg.customColors
                ?? (!map.colors.isEmpty ? map.colors : (!Skin.config.comboColors.isEmpty ? Skin.config.comboColors
                    : [UIColor(red: 0, green: 0.79, blue: 0, alpha: 1), UIColor(red: 0.07, green: 0.49, blue: 1, alpha: 1),
                       UIColor(red: 0.95, green: 0.09, blue: 0.22, alpha: 1), UIColor(red: 1, green: 0.75, blue: 0, alpha: 1)]))
            let node = ObjectNode(object: object, color: palette[object.comboColor % palette.count],
                                  scale: objectScale, preempt: preempt, hiddenMod: mods.has(.hidden),
                                  firstObject: nextObject == 0, cfg: cfg, fieldHeight: size.height,
                                  convert: converter(for: object))
            node.zPosition = 100 - CGFloat(nextObject % 5000) * 0.01
            node.alpha = 0
            addChild(node)
            active.append(node)
            nextObject += 1
        }
    }

    // MARK: follow points

    /// Dots between consecutive objects of the same combo (never after a new combo or a spinner), skipped when the
    /// two objects touch. Timing follows the usual rule: each dot fades in 800 ms before the moment the player passes it.
    private func buildFollowPairs() {
        let objects = map.objects
        guard objects.count > 1 else { return }
        let spacing = followSpacing
        for i in 0..<(objects.count - 1) {
            let a = objects[i], b = objects[i + 1]
            if a.isSpinner || b.isSpinner || b.comboNumber == 1 { followPairs.append(FollowPair(from: .zero, to: .zero, start: 0, duration: 0, count: 0)); continue }
            let from = converter(for: a)(a.endPosition), to = converter(for: b)(b.position)
            let distance = hypot(to.x - from.x, to.y - from.y)
            let lead = radius
            let usable = distance - 2 * lead
            let count = distance <= 2 * radius ? 0 : Int(usable / spacing)
            followPairs.append(FollowPair(from: from, to: to, start: a.endTime, duration: max(1, b.time - a.endTime), count: max(0, count)))
        }
    }

    private func updateFollowPoints(_ now: Double) {
        if followPairs.isEmpty && followNext == 0 { buildFollowPairs(); if followPairs.isEmpty { followNext = Int.max; return } }
        // Create pairs whose first dot is about to appear.
        while followNext < followPairs.count, followPairs[followNext].start - 800 <= now {
            var pair = followPairs[followNext]
            if pair.count > 0 {
                let dx = pair.to.x - pair.from.x, dy = pair.to.y - pair.from.y
                let distance = hypot(dx, dy)
                let ux = dx / distance, uy = dy / distance
                let spacing = followSpacing
                let lead = radius + (distance - 2 * radius - CGFloat(pair.count - 1) * spacing) / 2
                for k in 0..<pair.count {
                    let dot = Assets.sprite("followpoint")
                    dot.setScale(dot.xScale * 1.6)
                    let d = lead + CGFloat(k) * spacing
                    dot.position = CGPoint(x: pair.from.x + ux * d, y: pair.from.y + uy * d)
                    dot.zRotation = atan2(dy, dx)
                    dot.zPosition = 50
                    dot.alpha = 0
                    addChild(dot)
                    pair.dots.append(dot)
                }
            }
            pair.made = true
            followPairs[followNext] = pair
            followNext += 1
        }
        // Update live pairs (the few most recent ones).
        var i = max(0, followNext - 12)
        while i < followNext {
            let pair = followPairs[i]
            if pair.made, !pair.dots.isEmpty {
                var alive = false
                for (k, dot) in pair.dots.enumerated() {
                    let fraction = Double(k + 1) / Double(pair.count + 1)
                    let out = pair.start + fraction * pair.duration
                    let t = now - (out - 800)
                    if now > out + 200 { dot.alpha = 0; continue }
                    alive = true
                    dot.alpha = CGFloat(t < 0 ? 0 : t < 400 ? t / 400 : now < out ? 1 : 1 - (now - out) / 200)
                }
                if !alive { pair.dots.forEach { $0.removeFromParent() }; followPairs[i].dots = [] }
            }
            i += 1
        }
    }

    // MARK: breaks

    private var arrowNodes: [SKSpriteNode] = []
    private var healthBackground: SKSpriteNode?
    private var breakIconShown = false

    private func processBreaks(_ now: Double) {
        while breakIndex < map.breaks.count, now > map.breaks[breakIndex].end {
            breakIndex += 1; inBreak = false; breakIconShown = false
            hideArrows()
            healthBackground?.alpha = 1
            backgroundNode?.alpha = 1 - cfg.dim
        }
        guard breakIndex < map.breaks.count else { return }
        let b = map.breaks[breakIndex]
        guard now >= b.start, now <= b.end else { return }
        inBreak = true
        let length = b.end - b.start
        // The health bar is hidden for the whole break and returns when play resumes.
        healthBackground?.alpha = 0
        let base = 1 - cfg.dim
        let bright = min(1, base + 0.3)
        // Brighten when the break starts, then ease back to the set brightness before play resumes.
        let fadeIn = min(500, length / 3), fadeOut = min(1000, length / 2)
        var level: CGFloat
        if now < b.start + fadeIn { level = CGFloat((now - b.start) / max(1, fadeIn)) }
        else if now > b.end - fadeOut { level = CGFloat((b.end - now) / max(1, fadeOut)) }
        else { level = 1 }
        level = max(0, min(1, level))
        backgroundNode?.alpha = base + (bright - base) * level

        if length > 2000, !breakIconShown, now >= b.start + length / 2 {
            breakIconShown = true
            let pass = health.value >= 0.5
            let icon = Assets.sprite(pass ? "section-pass" : "section-fail")
            icon.position = CGPoint(x: size.width / 2, y: size.height / 2)
            icon.zPosition = 400
            icon.alpha = 0
            addChild(icon)
            icon.run(.sequence([.fadeIn(withDuration: 0.3), .wait(forDuration: 1.0), .fadeOut(withDuration: 0.3), .removeFromParent()]))
            Sounds.shared.play(pass ? "sectionpass" : "sectionfail")
        }
        // Warning arrows flash during the last second so the player knows play is about to resume.
        if length >= 1500, now >= b.end - 1000 {
            if arrowNodes.isEmpty {
                // Four arrows, one in each corner, all pointing in toward the playfield.
                for side in [-1, 1] {
                    for row in [0.2, 0.8] {
                        let arrow = Assets.nativeSprite("play-warningarrow")
                        let fit = min(1, size.width * 0.12 / arrow.size.width)
                        arrow.setScale(fit)
                        arrow.xScale = (side < 0 ? 1 : -1) * abs(arrow.xScale)
                        arrow.position = CGPoint(x: size.width / 2 + CGFloat(side) * size.width * 0.385, y: size.height * CGFloat(row))
                        arrow.zPosition = 350
                        arrow.alpha = 0
                        addChild(arrow)
                        arrowNodes.append(arrow)
                    }
                }
            }
            let phase = Int((now - (b.end - 1000)) / 125) % 2
            for arrow in arrowNodes { arrow.alpha = phase == 0 ? 1 : 0.25 }
        }
    }

    private func hideArrows() {
        arrowNodes.forEach { $0.removeFromParent() }
        arrowNodes.removeAll()
    }

    // MARK: cursor

    /// Autoplay cursor: glides between objects and follows sliders and spinners.
    private func autoCursor(_ now: Double) -> CGPoint {
        let objects = map.objects
        while autoIndex < objects.count - 1, objects[autoIndex].endTime < now { autoIndex += 1 }
        let o = objects[autoIndex]
        func screen(_ p: CGPoint) -> CGPoint { converter(for: o)(p) }
        if now >= o.time {
            switch o.kind {
            case .circle: return screen(o.position)
            case let .slider(path, spans, spanDuration, _):
                let elapsed = min(now - o.time, Double(spans) * spanDuration)
                let span = min(spans - 1, Int(elapsed / spanDuration))
                var p = elapsed / spanDuration - Double(span)
                if span % 2 == 1 { p = 1 - p }
                return screen(path.position(at: p))
            case .spinner:
                let center = toScreen(CGPoint(x: 256, y: 192))
                let a = CGFloat(now) * 0.03
                return CGPoint(x: center.x + cos(a) * 80, y: center.y + sin(a) * 80)
            }
        }
        let from: CGPoint, start: Double
        if autoIndex > 0 {
            let prev = objects[autoIndex - 1]
            from = converter(for: prev)(prev.endPosition)
            start = prev.endTime
        } else {
            from = toScreen(CGPoint(x: 256, y: 192))
            start = o.time - 1000
        }
        let t = CGFloat(min(1, max(0, (now - start) / max(1, o.time - start))))
        let eased = t * t * (3 - 2 * t)
        let to = screen(o.position)
        return CGPoint(x: from.x + (to.x - from.x) * eased, y: from.y + (to.y - from.y) * eased)
    }

    private func cursorPositions(_ virtual: CGPoint?) -> [CGPoint] {
        virtual.map { [$0] } ?? input.all.map(\.position)
    }

    private func downPositions(_ virtual: CGPoint?) -> [CGPoint] {
        if let virtual { return [virtual] }
        let down = input.all.filter(\.isDown).map(\.position)
        // An edge key held with no finger on the screen still follows sliders at the last aim position.
        if down.isEmpty, input.keyHeld, let aim = input.aimPosition { return [aim] }
        return down
    }

    private func isOver(_ p: CGPoint, radius: CGFloat, positions: [CGPoint]) -> Bool {
        positions.contains { hypot($0.x - p.x, $0.y - p.y) <= radius }
    }

    private func updateCursors(_ virtual: CGPoint?) {
        guard cfg.showCursor else { return }
        let down = downPositions(virtual)
        while cursorNodes.count < down.count {
            let node = Assets.sprite("cursor")
            node.setScale(cfg.cursorScale)
            node.zPosition = 800
            if Assets.hasCustom("cursormiddle") {
                let middle = Assets.sprite("cursormiddle")
                middle.zPosition = 0.01
                node.addChild(middle)
            }
            addChild(node)
            cursorNodes.append(node)
        }
        for (i, node) in cursorNodes.enumerated() {
            node.isHidden = i >= down.count
            guard i < down.count else { lastTrail[i] = nil; continue }
            let target = down[i]
            if lastTrail[i] == nil, Assets.hasCustom("cursor-ripple") {
                let ripple = Assets.sprite("cursor-ripple")
                ripple.position = target
                ripple.zPosition = 790
                ripple.setScale(cfg.cursorScale * 0.5)
                ripple.alpha = 0.8
                addChild(ripple)
                ripple.run(.sequence([.group([.scale(to: cfg.cursorScale * 1.4, duration: 0.3),
                                              .fadeOut(withDuration: 0.3)]), .removeFromParent()]))
            }
            if Settings.shared.bool("cursortrail"), Assets.hasCustom("cursortrail") {
                let from = lastTrail[i] ?? target
                let distance = hypot(target.x - from.x, target.y - from.y)
                if distance > 10 {
                    let steps = min(6, Int(distance / 10))
                    for k in 1...steps {
                        let t = CGFloat(k) / CGFloat(steps)
                        let dot = Assets.sprite("cursortrail")
                        dot.position = CGPoint(x: from.x + (target.x - from.x) * t, y: from.y + (target.y - from.y) * t)
                        dot.setScale(cfg.cursorScale)
                        dot.zPosition = 780
                        addChild(dot)
                        dot.run(.sequence([.fadeOut(withDuration: 0.25), .removeFromParent()]))
                    }
                    lastTrail[i] = target
                } else if lastTrail[i] == nil { lastTrail[i] = target }
            } else {
                lastTrail[i] = target
            }
            node.position = target
        }
    }

    // MARK: hit logic

    /// True when every earlier object has had its head judged, so this one may be hit (note lock).
    private func unlocked(_ node: ObjectNode) -> Bool {
        for other in active {
            if other === node { return true }
            if !other.headJudged && !other.object.isSpinner { return false }
        }
        return true
    }

    private func manualTap(_ p: CGPoint, now: Double) {
        for node in active where !node.object.isSpinner && !node.headJudged {
            guard unlocked(node) else { return }
            guard hypot(node.headPosition.x - p.x, node.headPosition.y - p.y) <= radius else { continue }
            let offset = now - node.object.time
            guard abs(offset) <= hitWindow.meh else { return }
            node.pendingResult = hitWindow.result(for: offset)
            return
        }
    }

    /// Advances one object. Returns true when it is finished and should be removed.
    private func step(_ node: ObjectNode, now: Double, virtual: CGPoint?) -> Bool {
        let object = node.object
        let positions = cursorPositions(virtual)
        let downs = downPositions(virtual)
        let relax = mods.relaxLike

        switch object.kind {
        case .circle:
            var result: Int?
            if relax {
                if now >= object.time, unlocked(node),
                   isOver(node.headPosition, radius: radius, positions: positions) {
                    result = hitWindow.result(for: now - object.time)
                }
            } else {
                result = node.pendingResult
            }
            if result == nil, now - object.time > hitWindow.meh { result = 0 }
            if let result {
                node.headJudged = true
                complete(node, result: result)
                return true
            }

        case let .slider(path, spans, spanDuration, _):
            if !node.headJudged {
                var hit: Bool?
                if relax {
                    if now >= object.time, unlocked(node), isOver(node.headPosition, radius: radius, positions: positions) {
                        hit = now - object.time <= hitWindow.meh
                    }
                } else if let result = node.pendingResult {
                    hit = result > 0
                }
                if hit == nil, now - object.time > min(hitWindow.meh, max(40, spanDuration)) { hit = false }
                if let hit {
                    node.headJudged = true
                    if hit {
                        node.hits += 1
                        score.sliderPoint(30)
                        health.sliderPoint(hit: true, value: 30)
                        playHit(object, edge: 0)
                        node.headHit()
                        vibrate(cfg.vibrateSlider)
                        showJudgement(300, at: node.headPosition, small: true)
                    } else {
                        score.breakCombo()
                        sliderBreaks += 1
                        health.sliderPoint(hit: false, value: 30)
                        node.headMissed()
                    }
                    refreshHUD()
                }
            }
            if now >= object.time {
                let elapsed = min(now - object.time, Double(spans) * spanDuration)
                let span = min(spans - 1, Int(elapsed / spanDuration))
                var progress = elapsed / spanDuration - Double(span)
                if span % 2 == 1 { progress = 1 - progress }
                let position = converter(for: object)(path.position(at: progress))
                let reach = node.tracking ? radius * 2 : radius
                node.tracking = node.headJudged && isOver(position, radius: reach, positions: downs)
                node.placeBall(at: position)

                while node.headJudged, node.nextEvent < node.events.count, node.events[node.nextEvent].time <= now {
                    let e = node.events[node.nextEvent]
                    if node.tracking {
                        node.hits += 1
                        score.sliderPoint(e.value)
                        health.sliderPoint(hit: true, value: e.value)
                        if e.kind == .tick {
                            Sounds.shared.play(sliderSound("slidertick", object), volume: 1)
                        } else {
                            playHit(object, edge: e.edge)
                        }
                        vibrate(cfg.vibrateSlider)
                    } else {
                        score.breakCombo()
                        sliderBreaks += 1
                        health.sliderPoint(hit: false, value: e.value)
                    }
                    node.eventHandled(node.nextEvent, hit: node.tracking)
                    node.nextEvent += 1
                    refreshHUD()
                }
                if node.headJudged, node.nextEvent == node.events.count {
                    node.tracking = false
                    let ratio = Double(node.hits) / Double(max(1, node.total))
                    let result = ratio >= 1 ? 300 : ratio >= 0.5 ? 100 : ratio > 0 ? 50 : 0
                    complete(node, result: result, at: position)
                    return true
                }
            }

        case let .spinner(end):
            guard now >= object.time, let view = node.spinner else { break }
            let center = node.headPosition
            let seconds = (end - object.time) / 1000
            let rate = spinsPerSecond()
            let needed = max(1, CGFloat(seconds * rate).rounded(.down))
            var delta: CGFloat = 0
            if mods.has(.auto) {
                delta = 0.5
            } else {
                // With edge keys (Relax off) a spinner needs both: a finger circling the center and a key held.
                let spinning = input.keyZoneWidth == 0 || input.keyHeld
                if spinning {
                    for (id, c) in input.cursors where c.isDown {
                        let angle = atan2(c.position.y - center.y, c.position.x - center.x)
                        if let last = node.lastAngle[id] {
                            var d = angle - last
                            if d > .pi { d -= 2 * .pi }
                            if d < -.pi { d += 2 * .pi }
                            delta += d
                        }
                        node.lastAngle[id] = angle
                    }
                }
                // Forget old angles when the key or finger lets go, so pressing again does not jump.
                if !spinning || !input.anyDown { node.lastAngle.removeAll() }
            }
            node.spin += abs(delta)
            let rotations = node.spin / (2 * .pi)
            let extra = Int(rotations - needed)
            if extra > node.bonusSpins {
                node.bonusSpins = extra
                score.bonus(1000)
                Sounds.shared.play("spinnerbonus")
            }
            view.update(rotation: delta, progress: rotations / needed, cleared: rotations >= needed)
            if delta != 0 { vibrate(cfg.vibrateSpinner, throttle: true) }
            if now >= end {
                let ratio = rotations / needed
                complete(node, result: ratio >= 1 ? 300 : ratio >= 0.9 ? 100 : ratio >= 0.75 ? 50 : 0)
                return true
            }
        }
        return false
    }

    /// Lazer's DifficultyRange(OD, 1.5, 2.5, 3.75).
    private func spinsPerSecond() -> Double {
        let od = Double(diff.od)
        return od > 5 ? 2.5 + (3.75 - 2.5) * (od - 5) / 5 : 2.5 - (2.5 - 1.5) * (5 - od) / 5
    }

    private func complete(_ node: ObjectNode, result: Int, at position: CGPoint? = nil) {
        let object = node.object
        let hadCombo = score.combo
        score.judge(result, addsCombo: !object.isSlider)
        if !object.isSlider {
            health.judge(result)
            if result == 0 { sliderBreaks += 1 }
        }
        if result == 0 {
            if hadCombo > 20 { Sounds.shared.play("combobreak") }
            if object.isSlider { node.headMissed() }
        } else if !object.isSpinner {
            if !object.isSlider {
                playHit(object, edge: 0)
                node.headHit()
                vibrate(cfg.vibrateCircle)
            }
        }
        let at = position ?? node.headPosition
        // End-of-combo variants: all 300s = geki (300g); no 50s or misses = katu (300k / 100k).
        comboResults.append(result)
        var variant = "hit\(result)"
        if object.endsCombo, result > 0 {
            let clean = !comboResults.contains { $0 < 100 }
            let all300 = !comboResults.contains { $0 != 300 }
            if result == 300 { variant = all300 ? "hit300g" : clean ? "hit300k" : "hit300" }
            else if result == 100, clean { variant = "hit100k" }
            if variant != "hit\(result)" { Sounds.shared.play(variant) }
        }
        if object.endsCombo { comboResults.removeAll() }
        showJudgement(result, at: at, sprite: variant)
        if result > 0 { burstParticles(result, at: at) }
        if cfg.lighting, result > 0 {
            let light = Assets.sprite("lighting")
            light.blendMode = .add
            light.position = at
            light.setScale(objectScale * 2.5)
            light.zPosition = 250
            addChild(light)
            light.run(.sequence([.fadeOut(withDuration: 0.25), .removeFromParent()]))
        }
        refreshHUD()
    }

    private var comboResults: [Int] = []
    private var lastBurstCombo = 0

    /// Skins can ship particle50/100/300 (a little spray on each hit).
    private func burstParticles(_ result: Int, at p: CGPoint) {
        let name = "particle\(result)"
        guard Assets.hasCustom(name) else { return }
        for i in 0..<6 {
            let dot = Assets.nativeSprite(name)
            dot.position = p
            dot.zPosition = 280
            addChild(dot)
            let angle = CGFloat(i) / 6 * .pi * 2 + CGFloat.random(in: 0...0.5)
            let distance = radius * CGFloat.random(in: 0.7...1.3)
            dot.run(.sequence([.group([.moveBy(x: cos(angle) * distance, y: sin(angle) * distance, duration: 0.4),
                                       .fadeOut(withDuration: 0.4)]), .removeFromParent()]))
        }
    }

    /// Skins can ship comboburst: it slides in at the bottom left every 30 combo.
    private func updateComboBurst() {
        let combo = score.combo
        defer { lastBurstCombo = combo }
        guard combo > lastBurstCombo, combo / 30 > lastBurstCombo / 30, combo >= 30,
              Assets.hasCustom("comboburst") else { return }
        let burst = Assets.nativeSprite("comboburst")
        burst.anchorPoint = CGPoint(x: 0, y: 0)
        burst.position = CGPoint(x: -burst.size.width, y: 0)
        burst.zPosition = 90
        addChild(burst)
        burst.run(.sequence([.moveTo(x: 0, duration: 0.25), .wait(forDuration: 0.6),
                             .group([.fadeOut(withDuration: 0.4), .moveTo(x: -burst.size.width, duration: 0.4)]),
                             .removeFromParent()]))
        Sounds.shared.play("comboburst")
    }

    private func showJudgement(_ result: Int, at p: CGPoint, small: Bool = false, sprite name: String? = nil) {
        if small { return }
        let sprite = Assets.sprite(name ?? "hit\(result)")
        sprite.position = CGPoint(x: p.x, y: p.y - radius * 0.1)
        sprite.zPosition = 300
        sprite.setScale(objectScale * 0.5)
        addChild(sprite)
        if result == 0 {
            sprite.run(.sequence([.group([.scale(to: objectScale * 0.9, duration: 0.15),
                                          .moveBy(x: 0, y: -radius * 0.4, duration: 0.6)]),
                                  .fadeOut(withDuration: 0.2), .removeFromParent()]))
        } else {
            sprite.run(.sequence([.scale(to: objectScale * 0.85, duration: 0.12),
                                  .wait(forDuration: 0.35), .fadeOut(withDuration: 0.25), .removeFromParent()]))
        }
    }

    private func vibrate(_ enabled: Bool, throttle: Bool = false) {
        guard enabled, let haptics else { return }
        if throttle, frames % 6 != 0 { return }
        haptics.impactOccurred(intensity: cfg.vibrateIntensity)
    }

    // MARK: sound

    private func bankName(_ id: Int) -> String { id == 2 ? "soft" : id == 3 ? "drum" : "normal" }

    private func sliderSound(_ what: String, _ object: HitObject) -> String {
        let tp = map.timingPoint(at: object.time + 5)
        var bank = object.normalBank
        if bank == 0 { bank = tp?.sampleSet ?? 0 }
        if bank == 0 { bank = map.defaultSampleSet }
        return "\(bankName(bank))-\(what)"
    }

    private func playHit(_ object: HitObject, edge: Int) {
        let tp = map.timingPoint(at: object.time + 5)
        var normal = object.normalBank
        if normal == 0 { normal = tp?.sampleSet ?? 0 }
        if normal == 0 { normal = map.defaultSampleSet }
        var addition = object.additionBank
        if addition == 0 { addition = normal }
        let volume = object.sampleVolume > 0 ? object.sampleVolume : (tp?.volume ?? 1)
        let index = object.sampleIndex > 0 ? object.sampleIndex : (tp?.sampleIndex ?? 0)
        let sound = edge < object.edgeSounds.count ? object.edgeSounds[edge] : object.hitSound

        func play(_ bank: Int, _ what: String) {
            let base = "\(bankName(bank))-\(what)"
            if index > 1 { Sounds.shared.play("\(base)\(index)", fallback: base, volume: volume) }
            else { Sounds.shared.play(base, volume: volume) }
        }
        play(normal, "hitnormal")
        for (bit, what) in [(2, "hitwhistle"), (4, "hitfinish"), (8, "hitclap")] where sound & bit != 0 {
            play(addition, what)
        }
    }

    private func updateSlideSound() {
        if let node = active.first(where: { $0.tracking }) {
            Sounds.shared.startLoop(sliderSound("sliderslide", node.object), volume: 0.8)
        } else {
            Sounds.shared.stopLoop()
        }
    }

    // MARK: HUD

    private func refreshHUD(force: Bool = false) {
        if force || score.total != displayedScore {
            displayedScore = score.total
            scoreNode.removeAllChildren()
            scoreNode.addChild(Assets.number(String(format: "%08d", score.total), prefix: Skin.config.scorePrefix,
                                             scale: 0.85, align: .right))
        }
        if force || abs(score.accuracy - displayedAccuracy) > 0.00001 {
            displayedAccuracy = score.accuracy
            accuracyNode.removeAllChildren()
            accuracyNode.addChild(Assets.number(String(format: "%.2f%%", score.accuracy * 100),
                                                prefix: Skin.config.scorePrefix, scale: 0.55, align: .right))
        }
        if force || score.combo != displayedCombo {
            let grew = score.combo > displayedCombo
            displayedCombo = score.combo
            comboNode.removeAllChildren()
            let number = Assets.number("\(score.combo)x", prefix: Skin.config.scorePrefix, scale: 1.1, align: .left)
            comboNode.addChild(number)
            if cfg.comboAnim, grew {
                number.setScale(1.25)
                number.run(.scale(to: 1, duration: 0.12))
            }
        }
        updateHealthBar()
        if cfg.showStats {
            statsLabel.text = "300:\(score.n300)  100:\(score.n100)  50:\(score.n50)  X:\(score.misses)"
        }
    }

    // MARK: skip

    private func updateSkip(_ now: Double) {
        let first = map.objects.first?.time ?? 0
        let show = audioStarted && now < first - 5000
        if show, skipButton == nil {
            let skip = Assets.sprite("play-skip")
            skip.name = "skip"
            skip.anchorPoint = CGPoint(x: 1, y: 0)
            skip.position = CGPoint(x: size.width - 10, y: 10)
            skip.zPosition = 600
            skip.setScale(0.8)
            addChild(skip)
            skipButton = skip
        } else if !show, let skip = skipButton {
            skip.removeFromParent()
            skipButton = nil
        }
    }

    private func skipIntro() {
        let first = map.objects.first?.time ?? 0
        player?.currentTime = max(0, first - 2500 + latency) / 1000 / audioScale
        lastAudio = -1
        skipButton?.removeFromParent()
        skipButton = nil
    }

    // MARK: fail

    private func fails() -> Bool {
        if mods.has(.auto) { return false }
        if mods.has(.suddenDeath) && score.misses > 0 { return true }
        if mods.has(.perfect) && (score.misses > 0 || score.n100 + score.n50 > 0 || sliderBreaks > 0) { return true }
        return health.value <= 0 && !mods.has(.noFail)
    }

    private func startFail() {
        state = .failing
        failStart = CACurrentMediaTime()
        Sounds.shared.stopLoop()
        Sounds.shared.play("failsound")
        cursorNodes.forEach { $0.isHidden = true }
        let overlay = SKSpriteNode(color: UIColor(red: 0.5, green: 0, blue: 0, alpha: 1), size: size)
        overlay.position = CGPoint(x: size.width / 2, y: size.height / 2)
        overlay.alpha = 0
        overlay.zPosition = 700
        overlay.name = "failOverlay"
        addChild(overlay)
        overlay.run(.fadeAlpha(to: 0.5, duration: 1.2))
    }

    private func failAnimation() {
        let t = CACurrentMediaTime() - failStart
        player?.rate = Float(max(0.3, mods.rate / audioScale * (1 - t / 1.4)))
        player?.volume = Settings.shared.musicVolume * Float(max(0, 1 - t / 1.8))
        if t > 1.5, state == .failing {
            player?.stop()
            state = .failed
            showMenu(title: "Failed", canContinue: false)
        }
    }

    // MARK: pause and menus

    @objc private func pauseGame() {
        guard state == .playing else { return }
        state = .paused
        pausedAt = CACurrentMediaTime()
        player?.pause()
        Sounds.shared.stopLoop()
        Sounds.shared.startLoop("pause-loop", volume: 0.8)
        showMenu(title: nil, canContinue: true)
    }

    private func showMenu(title: String?, canContinue: Bool) {
        let overlay = SKNode()
        overlay.name = "overlay"
        overlay.zPosition = 1000
        // Skins can ship pause-overlay / fail-background as full-screen pictures; otherwise the screen is just darkened.
        if let picture = Assets.fullscreen(canContinue ? "pause-overlay" : "fail-background", in: size) {
            picture.zPosition = 0
            overlay.addChild(picture)
        } else {
            let dim = SKSpriteNode(color: .black, size: size)
            dim.alpha = 0.6
            dim.position = CGPoint(x: size.width / 2, y: size.height / 2)
            dim.zPosition = 0
            overlay.addChild(dim)
        }
        var items = canContinue ? ["pause-continue"] : []
        items += ["pause-retry", "pause-back"]
        let gap = min(150, size.height / CGFloat(items.count + 1))
        for (i, name) in items.enumerated() {
            var button = Assets.sprite(name)
            if button.size.width < 8 || button.size.height < 8 || button.texture?.size().width ?? 0 < 2 {
                button = SKSpriteNode(texture: SKTexture(imageNamed: name), size: CGSize(width: 380, height: 113))
            }
            button.name = name
            button.zPosition = 1
            button.position = CGPoint(x: size.width / 2, y: size.height / 2 + gap * (CGFloat(items.count - 1) / 2 - CGFloat(i)))
            overlay.addChild(button)
        }
        addChild(overlay)
    }

    private func resume() {
        Sounds.shared.stopLoop()
        childNode(withName: "overlay")?.removeFromParent()
        if !audioStarted { startHost += CACurrentMediaTime() - pausedAt }
        if audioStarted { player?.play() }
        lastAudio = -1
        state = .playing
    }

    // MARK: finishing

    private func finishPlay() {
        guard state == .playing else { return }
        state = .finished
        player?.stop()
        Sounds.shared.stopLoop()
        let hiddenLike = mods.has(.hidden)
        var data = ResultData(map: map, mods: mods, score: score.total, accuracy: score.accuracy,
                              maxCombo: score.maxCombo, n300: score.n300, n100: score.n100, n50: score.n50,
                              misses: score.misses, mark: score.mark(hiddenLike: hiddenLike),
                              fullCombo: score.misses == 0 && sliderBreaks == 0, failed: false)
        if !mods.has(.auto) {
            let key = "\(map.folder.lastPathComponent)/\(map.url.lastPathComponent)"
            data.newBest = ScoreStore.add(ScoreRecord(
                map: key, score: data.score, accuracy: data.accuracy, maxCombo: data.maxCombo, mark: data.mark,
                mods: mods, date: Date().timeIntervalSince1970,
                n300: data.n300, n100: data.n100, n50: data.n50, misses: data.misses,
                stars: Library.sets.first { $0.folder == map.folder.lastPathComponent }?
                    .diffs.first { $0.file == map.url.lastPathComponent }?.stars))
        }
        Router.shared.showResults(data)
    }

    // MARK: touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if state == .finished { Router.shared.showSongSelect(); return }
        if let touch = touches.first, state == .paused || state == .failed || state == .playing {
            let names = nodes(at: touch.location(in: self)).compactMap(\.name)
            if state != .playing {
                if names.contains("pause-continue") { resume() }
                else if names.contains("pause-retry") { Router.shared.play(map: map, mods: mods) }
                else if names.contains("pause-back") { Router.shared.showSongSelect() }
                return
            }
            if names.contains("pause") { pauseGame(); return }
            if names.contains("skip") { skipIntro(); return }
        }
        input.began(touches, in: self)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { input.moved(touches, in: self) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { input.ended(touches, in: self) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { input.ended(touches, in: self) }
}
