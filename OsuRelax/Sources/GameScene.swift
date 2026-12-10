import UIKit
import SpriteKit
import AVFoundation
import CoreMedia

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
    var stars: Double? = nil
    var pp: Double? = nil
    var fcPP: Double? = nil
    var bpRank: Int? = nil
    var date: Double? = nil
    var replayFile: String? = nil
    var isReplay = false
    var isHistorical = false
    var returnToMenu = false
}

/// Reusable sprite-glyph row so HUD updates never tear down and reallocate SpriteKit nodes on every hit.
private final class SpriteNumberRow: SKNode {
    private let align: SKLabelHorizontalAlignmentMode
    private var glyphs: [Character: (SKTexture, CGSize)] = [:]
    private var pool: [SKSpriteNode] = []

    init(prefix: String, scale: CGFloat, align: SKLabelHorizontalAlignmentMode) {
        self.align = align
        super.init()
        for c in "0123456789.,%x" {
            if let spec = Assets.glyphSpec(c, prefix: prefix, fallbackPrefix: "score") {
                glyphs[c] = (spec.0, CGSize(width: spec.1.width * scale, height: spec.1.height * scale))
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setText(_ text: String) {
        var used = 0
        var x: CGFloat = 0
        for c in text {
            guard let spec = glyphs[c] else { continue }
            let node: SKSpriteNode
            if used < pool.count {
                node = pool[used]
                if node.texture !== spec.0 { node.texture = spec.0 }
                if node.size != spec.1 { node.size = spec.1 }
                if node.isHidden { node.isHidden = false }
            } else {
                node = SKSpriteNode(texture: spec.0, size: spec.1)
                addChild(node)
                pool.append(node)
            }
            let w = spec.1.width
            node.position.x = x + w / 2
            x += w
            used += 1
        }
        for i in used..<pool.count where !pool[i].isHidden {
            pool[i].isHidden = true
        }
        let shift: CGFloat = align == .left ? 0 : align == .right ? -x : -x / 2
        if shift != 0 {
            for i in 0..<used {
                pool[i].position.x += shift
            }
        }
    }
}

/// Gameplay. Relax (on by default) hits circles for you when the cursor is on them; without it you tap.
/// Unified gameplay music player:
/// - Uses AVAudioPlayer for standard pitch-preserving playback (NM / DT / HT / CS).
/// - Uses AVAudioEngine + AVAudioUnitVarispeed when Nightcore (NC) is active so speed and pitch scale together.
private final class SongTrackPlayer {
    private let avPlayer: AVAudioPlayer?
    private let engine: AVAudioEngine?
    private let playerNode: AVAudioPlayerNode?
    private let varispeed: AVAudioUnitVarispeed?
    private let audioFile: AVAudioFile?
    private let sampleRate: Double
    private let totalFrames: AVAudioFramePosition

    private var startFrame: AVAudioFramePosition = 0
    private var pausedFrame: AVAudioFramePosition = 0
    private var nodePlaying = false
    private var hasScheduled = false
    private var scheduleToken = 0
    private var configObserver: NSObjectProtocol?

    init?(url: URL, nightcorePitch: Bool) {
        if nightcorePitch, let file = try? AVAudioFile(forReading: url), file.length > 0 {
            let eng = AVAudioEngine()
            let node = AVAudioPlayerNode()
            let speedUnit = AVAudioUnitVarispeed()
            let fmt = file.processingFormat

            eng.attach(node)
            eng.attach(speedUnit)
            eng.connect(node, to: speedUnit, format: fmt)
            eng.connect(speedUnit, to: eng.mainMixerNode, format: fmt)
            eng.prepare()

            self.avPlayer = nil
            self.engine = eng
            self.playerNode = node
            self.varispeed = speedUnit
            self.audioFile = file
            self.sampleRate = max(1.0, fmt.sampleRate)
            self.totalFrames = file.length

            self.configObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: eng,
                queue: .main
            ) { [weak self] _ in
                self?.handleEngineConfigChange()
            }
        } else {
            guard let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
            p.enableRate = true
            self.avPlayer = p
            self.engine = nil
            self.playerNode = nil
            self.varispeed = nil
            self.audioFile = nil
            self.sampleRate = 44100.0
            self.totalFrames = 0
        }
    }

    deinit {
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
        }
        stop()
    }

    var rate: Float {
        get {
            if let avPlayer { return avPlayer.rate }
            return varispeed?.rate ?? 1.0
        }
        set {
            let clamped = max(0.25, min(4.0, newValue))
            if let avPlayer {
                avPlayer.rate = clamped
            } else {
                varispeed?.rate = clamped
            }
        }
    }

    var volume: Float {
        get {
            if let avPlayer { return avPlayer.volume }
            return playerNode?.volume ?? 1.0
        }
        set {
            if let avPlayer {
                avPlayer.volume = newValue
            } else {
                playerNode?.volume = newValue
            }
        }
    }

    var isPlaying: Bool {
        if let avPlayer { return avPlayer.isPlaying }
        return nodePlaying
    }

    var currentTime: Double {
        get {
            if let avPlayer { return avPlayer.currentTime }
            if nodePlaying, let node = playerNode,
               let nodeTime = node.lastRenderTime, nodeTime.isSampleTimeValid,
               let pTime = node.playerTime(forNodeTime: nodeTime), pTime.sampleTime >= 0 {
                let frame = min(totalFrames, startFrame + pTime.sampleTime)
                pausedFrame = frame
                return Double(frame) / sampleRate
            }
            return Double(pausedFrame) / sampleRate
        }
        set {
            if let avPlayer {
                avPlayer.currentTime = newValue
                return
            }
            let targetFrame = AVAudioFramePosition(max(0.0, (newValue * sampleRate).rounded()))
            if targetFrame >= totalFrames {
                scheduleToken &+= 1
                playerNode?.stop()
                hasScheduled = false
                pausedFrame = totalFrames
                nodePlaying = false
                return
            }
            let wasPlaying = nodePlaying
            scheduleToken &+= 1
            playerNode?.stop()
            playerNode?.reset()
            hasScheduled = false
            pausedFrame = targetFrame
            scheduleFrom(frame: targetFrame)
            if wasPlaying {
                if let engine, !engine.isRunning {
                    try? engine.start()
                }
                playerNode?.play()
                nodePlaying = true
            }
        }
    }

    func prepareToPlay() {
        if let avPlayer {
            avPlayer.prepareToPlay()
            return
        }
        guard let engine else { return }
        if !engine.isRunning {
            try? engine.start()
        }
        if !hasScheduled {
            scheduleFrom(frame: pausedFrame)
        }
    }

    func play() {
        if let avPlayer {
            avPlayer.play()
            return
        }
        guard let engine, let playerNode else { return }
        if pausedFrame >= totalFrames {
            nodePlaying = false
            return
        }
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                nodePlaying = false
                return
            }
        }
        if !hasScheduled {
            scheduleFrom(frame: pausedFrame)
        }
        playerNode.play()
        nodePlaying = true
    }

    func pause() {
        if let avPlayer {
            avPlayer.pause()
            return
        }
        _ = currentTime
        nodePlaying = false
        playerNode?.pause()
        engine?.pause()
    }

    func stop() {
        if let avPlayer {
            avPlayer.stop()
            return
        }
        scheduleToken &+= 1
        nodePlaying = false
        hasScheduled = false
        playerNode?.stop()
        engine?.stop()
    }

    private func scheduleFrom(frame: AVAudioFramePosition) {
        guard let playerNode, let audioFile, frame < totalFrames else { return }
        let remaining = AVAudioFrameCount(totalFrames - frame)
        startFrame = frame
        pausedFrame = frame
        hasScheduled = true
        scheduleToken &+= 1
        let token = scheduleToken

        playerNode.scheduleSegment(
            audioFile,
            startingFrame: frame,
            frameCount: remaining,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.scheduleToken == token, self.nodePlaying else { return }
                self.nodePlaying = false
                self.hasScheduled = false
                self.pausedFrame = self.totalFrames
            }
        }
    }

    private func handleEngineConfigChange() {
        let wasPlaying = nodePlaying
        hasScheduled = false
        guard let engine, let playerNode else { return }
        if wasPlaying {
            do {
                try engine.start()
                scheduleFrom(frame: pausedFrame)
                playerNode.play()
            } catch {
                nodePlaying = false
            }
        }
    }
}

final class GameScene: SKScene {
    private enum State { case loading, playing, paused, failing, failed, finished }

    let map: Beatmap
    let mods: Mods
    private let replay: ReplayData?
    private let replayFile: String?
    private let returnToMenuAfterReplay: Bool
    private var isReplay: Bool { replay != nil }
    private let diff: Difficulty
    private let cfg = GameSettings()
    private let hitWindow: HitWindow
    private var score: Score
    private var health: Health
    private let input = CursorInput()
    private var state = State.loading

    // Timing
    private var player: SongTrackPlayer?
    private var startHost: CFTimeInterval = 0
    private var leadIn: Double = 1500
    private var audioStarted = false
    private var lastAudio: Double = -1, lastHost: CFTimeInterval = 0
    private var lastNow: Double = -10_000
    private var latency: Double = 0
    private var pausedAt: CFTimeInterval = 0
    private var failStart: CFTimeInterval = 0

    // Objects
    private let objectsLayer = SKNode()
    private var nextObject = 0
    private var nextPrebake = 0
    private var spawnZ: CGFloat = 580
    private var active: [ObjectNode] = []
    private let memProfile = RenderMemoryProfile.current
    private let sliderPrebaker = SliderPrebaker(profile: RenderMemoryProfile.current)
    private var sliderBreaks = 0
    private var autoIndex = 0
    private var lastCursor = CGPoint.zero

    // Cached layout & session config (eliminates per-frame UserDefaults / Skin lookups)
    private var fieldScale: CGFloat = 1
    private var objectScale: CGFloat = 1
    private var radius: CGFloat = 64
    private var stackScale: CGFloat = 0.5
    private var followSpacing: CGFloat = 18
    private var comboPalette: [UIColor] = []
    private var objectResources: ObjectResources?
    private var cachedDim: CGFloat = 0.5
    private var cachedShowCursor = true
    private var cachedCursorScale: CGFloat = 1
    private var cachedCursorTrail = false
    private var cachedHasCursorMiddle = false
    private var cachedHasCursorRipple = false
    private var cachedHasComboBurst = false
    private var cachedLighting = false
    private var cachedComboAnim = false
    private var cachedShowStats = false
    private var cachedVibrateCircle = false
    private var cachedVibrateSlider = false
    private var cachedVibrateSpinner = false
    private var cachedVibrateIntensity: CGFloat = 1
    private var particleSpecs: [Int: (SKTexture, CGSize)] = [:]
    private var lightingSpec: (SKTexture, CGSize)?
    private var followPointSpec: (SKTexture, CGSize)?
    private var judgementSpecs: [String: (SKTexture, CGSize)] = [:]
    private var judgementPool: [SKSpriteNode] = []
    private var judgementCursor = 0
    private var particlePool: [SKSpriteNode] = []
    private var particleCursor = 0

    // Cached actions
    private lazy var trailFadeAction: SKAction = .sequence([.fadeOut(withDuration: 0.25), .hide()])
    private lazy var lightingFadeAction: SKAction = .sequence([.fadeOut(withDuration: 0.25), .removeFromParent()])
    private lazy var comboPopAction: SKAction = .scale(to: 1, duration: 0.12)
    private lazy var hitGoodAction: SKAction = .sequence([
        .scale(to: objectScale * 0.85, duration: 0.12),
        .wait(forDuration: 0.35),
        .fadeOut(withDuration: 0.25),
        .hide()
    ])
    private lazy var hitMissAction: SKAction = .sequence([
        .group([.scale(to: objectScale * 0.9, duration: 0.15), .moveBy(x: 0, y: -radius * 0.4, duration: 0.6)]),
        .fadeOut(withDuration: 0.2),
        .hide()
    ])
    private lazy var particleFadeAction: SKAction = .sequence([.fadeOut(withDuration: 0.4), .hide()])

    // HUD
    private let hud = SKNode()
    private var scoreRow: SpriteNumberRow!
    private var accuracyRow: SpriteNumberRow!
    private var comboRow: SpriteNumberRow!
    private var healthFill = SKSpriteNode()
    private var healthFillBaseTexture: SKTexture?
    private var healthMarker = SKSpriteNode()
    private var healthOrigin = CGPoint.zero
    private var healthFillSize = CGSize.zero
    private var healthNewStyle = false
    private var shownHealth: CGFloat = 1
    private var lastRenderedHealth: CGFloat = -1
    private var lastHealthTier = -1
    private var kiNormalTex: SKTexture?
    private var kiDangerTex: SKTexture?
    private var kiDanger2Tex: SKTexture?
    private let progressBar = SKSpriteNode(color: UIColor(white: 1, alpha: 0.6), size: CGSize(width: 1, height: 4))
    private let fpsLabel = SKLabelNode(fontNamed: "Menlo-Bold")
    private let statsLabel = SKLabelNode(fontNamed: "Menlo-Bold")
    private let loadingLabel = SKLabelNode(fontNamed: "HelveticaNeue-Light")
    private var skipButton: SKSpriteNode?
    private var pauseButton: SKLabelNode?
    private var displayedScore = -1, displayedCombo = -1, displayedAccuracy = -1.0
    private var cursorNodes: [SKSpriteNode] = []
    private var trailPool: [SKSpriteNode] = []
    private var trailCursor = 0
    private var lastTrail: [Int: CGPoint] = [:]
    private var frames = 0
    private var fpsClock: CFTimeInterval = 0
    private var breakIndex = 0
    private var inBreak = false
    private var backgroundNode: SKSpriteNode?
    // Background video playback (PC osu!-style)
    private var videoPlayer: AVPlayer?
    private var videoNode: SKVideoNode?
    private var videoTempURL: URL?
    private var videoDuration: Double = 0
    private var videoStarted = false
    private var videoEnded = false
    private var videoReady = false
    private var videoShowing = false
    private var videoSeeking = false
    private var currentBgAlpha: CGFloat = 0.5
    private var lastVideoSyncHost: CFTimeInterval = 0
    private var haptics: UIImpactFeedbackGenerator?

    // Expanded osu!droid mods runtime state
    private var activeRate: Double = 1.0
    private var lastRateUpdateHost: CFTimeInterval = 0
    private var mapFirstTime: Double = 0
    private var mapLastTime: Double = 1000
    private var comboStartTimes: [Double] = []
    private var flashlightNode: SKSpriteNode?
    private var flashlightPos: CGPoint = .zero
    private var flashlightLastHost: CFTimeInterval = 0
    private var lastFlashlightScale: CGFloat = -1
    private var lastMetronomeBeat = Int.min
    private var lastMutedVolume: Float = -1

    private struct FollowPair {
        let from: CGPoint, to: CGPoint, start: Double, duration: Double, count: Int
        var dots: [SKSpriteNode] = []
        var made = false
    }
    private var followPairs: [FollowPair] = []
    private var followNext = 0
    private var activeFollowIndices: [Int] = []

    // Replay recording & playback state
    private var recordedFrames: [ReplayFrame] = []
    private var recordedTaps: [ReplayTap] = []
    private var fingerSlotMap: [ObjectIdentifier: Int] = [:]
    private var nextFingerSlot = 0
    private var lastRecordedFrameTime: Double = -1e9
    private var lastRecordedCursors: [ReplayCursor] = []
    private var replayFrameIndex = 0
    private var replayTapIndex = 0
    private let replayTokens: [NSObject] = (0..<16).map { _ in NSObject() }

    init(size: CGSize, map: Beatmap, mods: Mods, replay: ReplayData? = nil,
         replayFile: String? = nil, returnToMenu: Bool = false) {
        var resolvedMods = mods
        let effectiveMap: Beatmap
        if resolvedMods.has(.random) {
            let seed = resolvedMods.settings.randomSeed ?? Int.random(in: 1...999_999)
            resolvedMods.settings.randomSeed = seed
            effectiveMap = map.applyingRandomMod(seed: seed, angleSharpness: resolvedMods.settings.randomAngleSharpness)
        } else {
            effectiveMap = map
        }
        self.map = effectiveMap
        self.mods = resolvedMods
        self.replay = replay
        self.replayFile = replayFile
        self.returnToMenuAfterReplay = returnToMenu
        self.mapFirstTime = effectiveMap.objects.first?.time ?? 0
        self.mapLastTime = max(self.mapFirstTime + 1, effectiveMap.objects.last?.endTime ?? 1000)
        self.activeRate = resolvedMods.rate(at: self.mapFirstTime, firstTime: self.mapFirstTime, lastTime: self.mapLastTime)
        diff = Difficulty(map: effectiveMap, mods: resolvedMods)
        hitWindow = HitWindow(od: Double(diff.od), precise: resolvedMods.has(.precise))
        score = Score(difficulty: diff, mods: resolvedMods, maxCombo: effectiveMap.maxCombo,
                      baseDifficulty: (effectiveMap.cs, effectiveMap.ar, effectiveMap.od, effectiveMap.hp))
        health = Health(hp: diff.hp, extraLives: resolvedMods.has(.easy) ? 2 : 0)
        super.init(size: size)
        scaleMode = .aspectFit
        input.palmRejection = cfg.palmRejection
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: setup

    override func didMove(to view: SKView) {
        backgroundColor = .black
        view.isMultipleTouchEnabled = true
        // Enable SpriteKit draw-call batching and 120Hz ProMotion frame pacing.
        view.ignoresSiblingOrder = true
        view.shouldCullNonVisibleNodes = true
        let maxFPS = view.window?.windowScene?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond
        view.preferredFramesPerSecond = max(60, maxFPS)

        Assets.beatmapFolder = Settings.shared.bool("beatmapSkin") ? map.folder : nil
        Sounds.shared.beatmapFolder = Settings.shared.bool("beatmapSkin") ? map.folder : nil
        MusicPlayer.shared.halt()

        // Cache layout constants & settings once per gameplay session.
        let playfield = cfg.playfield
        fieldScale = size.height * 0.8 / 384 * playfield
        objectScale = CGFloat(droidScale(cs: diff.cs)) * fieldScale
        radius = 64 * objectScale
        stackScale = (1 - 0.7 * (CGFloat(diff.cs) - 5) / 5) / 2
        followSpacing = 18 * fieldScale

        cachedDim = cfg.dim
        currentBgAlpha = 1 - cachedDim
        cachedShowCursor = cfg.showCursor
        cachedCursorScale = cfg.cursorScale
        cachedCursorTrail = Settings.shared.bool("cursortrail") && Assets.hasCustom("cursortrail")
        cachedHasCursorMiddle = Assets.hasCustom("cursormiddle")
        cachedHasCursorRipple = Assets.hasCustom("cursor-ripple")
        cachedHasComboBurst = Assets.hasCustom("comboburst")
        cachedLighting = cfg.lighting
        cachedComboAnim = cfg.comboAnim
        cachedShowStats = cfg.showStats
        cachedVibrateCircle = cfg.vibrateCircle
        cachedVibrateSlider = cfg.vibrateSlider
        cachedVibrateSpinner = cfg.vibrateSpinner
        cachedVibrateIntensity = cfg.vibrateIntensity

        comboPalette = cfg.customColors
            ?? (!map.colors.isEmpty ? map.colors : (!Skin.config.comboColors.isEmpty ? Skin.config.comboColors
                : [UIColor(red: 0, green: 0.79, blue: 0, alpha: 1), UIColor(red: 0.07, green: 0.49, blue: 1, alpha: 1),
                   UIColor(red: 0.95, green: 0.09, blue: 0.22, alpha: 1), UIColor(red: 1, green: 0.75, blue: 0, alpha: 1)]))

        if cachedVibrateCircle || cachedVibrateSlider || cachedVibrateSpinner {
            haptics = UIImpactFeedbackGenerator(style: .light)
            haptics?.prepare()
        }

        if let url = BeatmapFiles.background(map.background, in: map.folder),
           let image = BeatmapFiles.image(at: url) {
            let bg = SKSpriteNode(texture: SKTexture(image: image))
            let sx = size.width / image.size.width, sy = size.height / image.size.height
            let s = cfg.keepAspect ? min(sx, sy) : max(sx, sy)
            bg.size = CGSize(width: image.size.width * s, height: image.size.height * s)
            bg.position = CGPoint(x: size.width / 2, y: size.height / 2)
            currentBgAlpha = 1 - cachedDim
            bg.alpha = currentBgAlpha
            bg.zPosition = -100
            addChild(bg)
            backgroundNode = bg
        }
        if cfg.border {
            // 4 batched sprite strips instead of an unbatched SKShapeNode.
            let w = size.width * playfield, h = size.height * playfield
            let thickness = max(2, 5 * playfield)
            let brightness = 1 - cachedDim
            let borderColor = UIColor(white: 1, alpha: 0.2 + 0.6 * brightness)
            let cx = size.width / 2, cy = size.height / 2
            let edges: [(CGSize, CGPoint)] = [
                (CGSize(width: w + thickness, height: thickness), CGPoint(x: cx, y: cy + h / 2)),
                (CGSize(width: w + thickness, height: thickness), CGPoint(x: cx, y: cy - h / 2)),
                (CGSize(width: thickness, height: h), CGPoint(x: cx - w / 2, y: cy)),
                (CGSize(width: thickness, height: h), CGPoint(x: cx + w / 2, y: cy))
            ]
            for (edgeSize, pos) in edges {
                let edge = SKSpriteNode(color: borderColor, size: edgeSize)
                edge.position = pos
                edge.zPosition = -50
                addChild(edge)
            }
        }
        objectsLayer.zPosition = 0
        addChild(objectsLayer)
        buildHUD()

        loadingLabel.text = L10n.t("加载中...", "Loading...")
        loadingLabel.fontSize = 36
        loadingLabel.position = CGPoint(x: size.width / 2, y: size.height / 2)
        loadingLabel.zPosition = 1900
        addChild(loadingLabel)

        let audio = BeatmapFiles.audio(map.audioFile, in: map.folder) ?? map.folder.appendingPathComponent(map.audioFile)
        Task { [weak self] in
            let url = await AudioLoader.playable(audio)
            guard let self else { return }
            await self.begin(audioURL: url)
        }
    }

    @MainActor
    private func begin(audioURL: URL?) async {
        guard state == .loading else { return }
        guard let audioURL, let p = SongTrackPlayer(url: audioURL, nightcorePitch: mods.has(.nightCore)) else {
            loadingLabel.text = L10n.t("无法播放此歌曲音频。\n点击屏幕返回。", "This song's audio could not be played.\nTap to go back.")
            loadingLabel.numberOfLines = 0
            loadingLabel.preferredMaxLayoutWidth = size.width * 0.8
            state = .finished
            return
        }
        let initialMusicVol = Settings.shared.musicVolume * mods.mutedVolume(at: 0)
        p.volume = initialMusicVol
        lastMutedVolume = mods.mutedVolume(at: 0)
        p.rate = Float(activeRate)
        p.prepareToPlay()
        player = p

        // Precompute combo start timestamps for ModFreezeFrame.
        if mods.has(.freezeFrame) {
            var starts: [Double] = []
            starts.reserveCapacity(map.objects.count)
            var currentStart = map.objects.first?.time ?? 0
            for obj in map.objects {
                if obj.comboNumber == 1 && !obj.isSpinner { currentStart = obj.time }
                starts.append(currentStart)
            }
            comboStartTimes = starts
        }

        if mods.has(.flashlight) {
            setupFlashlight()
        }

        // Pre-resolve shared textures and sprite specs before gameplay starts.
        objectResources = ObjectResources.build(cfg: cfg)
        leadIn = max(1500, diff.preempt - (map.objects.first?.time ?? 0) + 500)
        // Kick off opening slider prebaking immediately so background cores bake while textures/audio/video load.
        prebakeUpcomingSliders(now: -leadIn, maxSchedule: 12)

        followPointSpec = Assets.textureAndSize("followpoint")
        if cachedLighting { lightingSpec = Assets.textureAndSize("lighting") }
        for result in [50, 100, 300] {
            let name = "particle\(result)"
            if Assets.hasCustom(name) {
                particleSpecs[result] = (Assets.texture(name), Assets.nativeSize(name))
            }
        }

        for jName in ["hit300", "hit300g", "hit300k", "hit100", "hit100k", "hit50", "hit0"] where Assets.exists(jName) {
            judgementSpecs[jName] = Assets.textureAndSize(jName)
        }
        let defaultJSpec = judgementSpecs["hit300"] ?? Assets.textureAndSize("hit300")
        let jPoolCount = memProfile.judgementPoolSize
        judgementPool.reserveCapacity(jPoolCount)
        for _ in 0..<jPoolCount {
            let sprite = SKSpriteNode(texture: defaultJSpec.0, size: defaultJSpec.1)
            sprite.zPosition = 1260
            sprite.isHidden = true
            addChild(sprite)
            judgementPool.append(sprite)
        }

        let defaultPSpec = particleSpecs[300] ?? particleSpecs[100] ?? particleSpecs[50] ?? Assets.textureAndSize("particle300")
        let pPoolCount = memProfile.particlePoolSize
        particlePool.reserveCapacity(pPoolCount)
        for _ in 0..<pPoolCount {
            let dot = SKSpriteNode(texture: defaultPSpec.0, size: defaultPSpec.1)
            dot.zPosition = 1230
            dot.isHidden = true
            addChild(dot)
            particlePool.append(dot)
        }

        // Pre-allocate cursor trail ring buffer so 120Hz cursor movement allocates zero nodes.
        if cachedCursorTrail {
            let spec = Assets.textureAndSize("cursortrail")
            let tPoolCount = memProfile.trailPoolSize
            trailPool.reserveCapacity(tPoolCount)
            for _ in 0..<tPoolCount {
                let dot = SKSpriteNode(texture: spec.0, size: spec.1)
                dot.setScale(cachedCursorScale)
                dot.zPosition = 1780
                dot.isHidden = true
                addChild(dot)
                trailPool.append(dot)
            }
        }

        var names = ["hitcircle", "hitcircleoverlay", "sliderstartcircle", "sliderstartcircleoverlay",
                     "approachcircle", "sliderfollowcircle", "sliderendcircle", "sliderendcircleoverlay",
                     "sliderscorepoint", "reversearrow", "cursor", "cursormiddle", "cursortrail", "cursor-ripple",
                     "hit300", "hit300g", "hit300k", "hit100", "hit100k", "hit50", "hit0",
                     "lighting", "followpoint", "particle300", "particle100", "particle50",
                     "comboburst", "play-skip", "play-warningarrow", "section-pass", "section-fail"]
            + Assets.frameNames("sliderb")
        names += (0...9).flatMap {
            ["\(Skin.config.hitCirclePrefix)-\($0)", "default-\($0)", "\(Skin.config.scorePrefix)-\($0)", "score-\($0)"]
        }
        names += ["\(Skin.config.scorePrefix)-dot", "\(Skin.config.scorePrefix)-percent", "\(Skin.config.scorePrefix)-x",
                  "score-dot", "score-percent", "score-x"]
        let texturesToPreload = names.filter(Assets.exists).map(Assets.texture)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            if texturesToPreload.isEmpty { cont.resume(); return }
            SKTexture.preload(texturesToPreload) { cont.resume() }
        }

        // Pre-build follow pairs before frame 1 so the first frame never hitches.
        buildFollowPairs()

        // Pre-decode all hit sounds used by this beatmap into RAM buffers before gameplay starts.
        Sounds.shared.preload(collectBeatmapSounds())

        // Prepare beatmap background video (if present and playable on iOS).
        await prepareBackgroundVideo()

        loadingLabel.removeFromParent()

        let setOffset = Double(Library.sets.first { $0.folder == map.folder.lastPathComponent }?.offset ?? 0)
        latency = AVAudioSession.sharedInstance().outputLatency * 1000 + cfg.offset + setOffset
        leadIn = max(1500, diff.preempt - (map.objects.first?.time ?? 0) + 500)
        startHost = CACurrentMediaTime()
        fpsClock = startHost
        state = .playing

        NotificationCenter.default.addObserver(self, selector: #selector(pauseGame),
                                               name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(pauseGame),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleMemoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    private func collectBeatmapSounds() -> [String] {
        var set: Set<String> = [
            "combobreak", "failsound", "sectionpass", "sectionfail", "spinnerbonus", "comboburst",
            "hit300g", "hit300k", "hit100k"
        ]
        for bank in ["normal", "soft", "drum"] {
            for what in ["hitnormal", "hitwhistle", "hitfinish", "hitclap", "slidertick", "sliderslide"] {
                set.insert("\(bank)-\(what)")
            }
        }
        for object in map.objects {
            let tp = map.timingPoint(at: object.time + 5)
            var normal = object.normalBank
            if normal == 0 { normal = tp?.sampleSet ?? 0 }
            if normal == 0 { normal = map.defaultSampleSet }
            var addition = object.additionBank
            if addition == 0 { addition = normal }
            let index = object.sampleIndex > 0 ? object.sampleIndex : (tp?.sampleIndex ?? 0)
            guard index > 1 else { continue }
            set.insert("\(bankName(normal))-hitnormal\(index)")
            let sounds = object.edgeSounds.isEmpty ? [object.hitSound] : object.edgeSounds
            for s in sounds {
                if s & 2 != 0 { set.insert("\(bankName(addition))-hitwhistle\(index)") }
                if s & 4 != 0 { set.insert("\(bankName(addition))-hitfinish\(index)") }
                if s & 8 != 0 { set.insert("\(bankName(addition))-hitclap\(index)") }
            }
        }
        return Array(set)
    }

    override func willMove(from view: SKView) {
        player?.stop()
        sliderPrebaker.cancelAll()
        cleanupBackgroundVideo()
        Sounds.shared.stopLoop()
        NotificationCenter.default.removeObserver(self)
        Assets.beatmapFolder = nil
        Sounds.shared.beatmapFolder = nil
    }

    // MARK: background video

    private func resolveVideoURL(named rawName: String, in folder: URL) -> URL? {
        let direct = folder.appendingPathComponent(rawName)
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        let target = rawName.lowercased()
        let targetLast = (rawName as NSString).lastPathComponent.lowercased()
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        let basePath = folder.standardizedFileURL.path
        var fallbackMatch: URL?
        for case let fileURL as URL in enumerator {
            let stdPath = fileURL.standardizedFileURL.path
            let rel = stdPath.hasPrefix(basePath + "/")
                ? String(stdPath.dropFirst(basePath.count + 1)).lowercased()
                : fileURL.lastPathComponent.lowercased()
            if rel == target { return fileURL }
            if fallbackMatch == nil && fileURL.lastPathComponent.lowercased() == targetLast {
                fallbackMatch = fileURL
            }
        }
        return fallbackMatch
    }

    /// Many osu! beatmaps name H.264 MP4 videos with an ".avi" extension.
    /// iOS AVURLAsset resolves symlinks back to ".avi" and refuses to open them, so use a
    /// zero-copy APFS hard link with an ".mp4" extension (falling back to a temp copy).
    private func playableVideoURL(from sourceURL: URL) -> (url: URL, tempURL: URL?) {
        let ext = sourceURL.pathExtension.lowercased()
        if ["mp4", "m4v", "mov"].contains(ext) {
            return (sourceURL, nil)
        }
        guard let handle = try? FileHandle(forReadingFrom: sourceURL) else {
            return (sourceURL, nil)
        }
        let header = handle.readData(ofLength: 16)
        handle.closeFile()
        let bytes = [UInt8](header)
        if bytes.count >= 8,
           bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 {
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("osurelax_vid_\(UUID().uuidString).mp4")
            try? FileManager.default.removeItem(at: tmp)
            do {
                try FileManager.default.linkItem(at: sourceURL, to: tmp)
                return (tmp, tmp)
            } catch {
                do {
                    try FileManager.default.copyItem(at: sourceURL, to: tmp)
                    return (tmp, tmp)
                } catch {
                    return (sourceURL, nil)
                }
            }
        }
        return (sourceURL, nil)
    }

    @MainActor
    private func prepareBackgroundVideo() async {
        let enabled = UserDefaults.standard.object(forKey: "backgroundVideo") as? Bool ?? true
        guard enabled, cachedDim < 0.99, let videoName = map.videoFile,
              let sourceURL = resolveVideoURL(named: videoName, in: map.folder) else { return }

        let resolved = playableVideoURL(from: sourceURL)
        let asset = AVURLAsset(url: resolved.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])

        let playable: Bool
        let durSec: Double
        let naturalSize: CGSize

        if #available(iOS 15.0, *) {
            do {
                let (isPlayable, duration, tracks) = try await asset.load(.isPlayable, .duration, .tracks)
                playable = isPlayable
                durSec = CMTimeGetSeconds(duration)
                if let track = tracks.first(where: { $0.mediaType == .video }) {
                    let (rawSize, transform) = try await track.load(.naturalSize, .preferredTransform)
                    let rect = rawSize.applying(transform)
                    naturalSize = CGSize(width: max(1, abs(rect.width)), height: max(1, abs(rect.height)))
                } else {
                    naturalSize = .zero
                }
            } catch {
                if let tmp = resolved.tempURL { try? FileManager.default.removeItem(at: tmp) }
                return
            }
        } else {
            playable = asset.isPlayable
            durSec = CMTimeGetSeconds(asset.duration)
            if let track = asset.tracks(withMediaType: .video).first {
                let rect = track.naturalSize.applying(track.preferredTransform)
                naturalSize = CGSize(width: max(1, abs(rect.width)), height: max(1, abs(rect.height)))
            } else {
                naturalSize = .zero
            }
        }

        guard playable, durSec.isFinite, durSec > 0.1, naturalSize.width > 1, naturalSize.height > 1 else {
            if let tmp = resolved.tempURL { try? FileManager.default.removeItem(at: tmp) }
            return
        }

        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = memProfile.videoForwardBufferSeconds
        for playerTrack in item.tracks where playerTrack.assetTrack?.mediaType == .audio {
            playerTrack.isEnabled = false
        }
        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.isMuted = true
        avPlayer.volume = 0
        avPlayer.actionAtItemEnd = .pause
        avPlayer.automaticallyWaitsToMinimizeStalling = false

        let node = SKVideoNode(avPlayer: avPlayer)
        let sx = size.width / naturalSize.width
        let sy = size.height / naturalSize.height
        let s = cfg.keepAspect ? min(sx, sy) : max(sx, sy)
        node.size = CGSize(width: naturalSize.width * s, height: naturalSize.height * s)
        node.position = CGPoint(x: size.width / 2, y: size.height / 2)
        node.zPosition = -95
        node.alpha = 0
        addChild(node)

        videoTempURL = resolved.tempURL
        videoPlayer = avPlayer
        videoNode = node
        videoDuration = durSec
        videoReady = true
    }

    private func setVideoVisible(_ visible: Bool) {
        videoShowing = visible
        videoNode?.alpha = visible ? currentBgAlpha : 0
        backgroundNode?.isHidden = visible
        if !visible {
            backgroundNode?.alpha = currentBgAlpha
        }
    }

    private func updateBackgroundVideo(now: Double, forceSeek: Bool = false) {
        guard videoReady, let vp = videoPlayer, let vn = videoNode else { return }
        let targetSec = (now - map.videoOffset) / 1000.0
        if targetSec < 0 {
            if videoStarted {
                vn.pause()
                vp.pause()
                videoStarted = false
                videoSeeking = false
            }
            if videoShowing || vn.alpha > 0 { setVideoVisible(false) }
            return
        }
        if targetSec >= videoDuration - 0.05 {
            if !videoEnded {
                videoEnded = true
                videoStarted = false
                videoSeeking = false
                vn.pause()
                vp.pause()
                setVideoVisible(false)
            }
            return
        }
        videoEnded = false
        let desiredRate = Float(activeRate)
        let host = CACurrentMediaTime()
        if !videoStarted || forceSeek {
            videoStarted = true
            videoSeeking = true
            lastVideoSyncHost = host
            let target = CMTimeMakeWithSeconds(targetSec, preferredTimescale: 600)
            let tol = CMTimeMakeWithSeconds(0.05, preferredTimescale: 600)
            vp.seek(to: target, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.videoSeeking = false
                    guard self.state == .playing, self.videoStarted, !self.videoEnded else { return }
                    self.videoNode?.play()
                    self.videoPlayer?.playImmediately(atRate: Float(self.activeRate))
                    self.setVideoVisible(true)
                }
            }
            return
        }
        if !videoSeeking {
            if !videoShowing {
                setVideoVisible(true)
            } else if abs(vn.alpha - currentBgAlpha) > 0.005 {
                vn.alpha = currentBgAlpha
            }
            if host - lastVideoSyncHost >= 0.5 {
                lastVideoSyncHost = host
                let currentSec = CMTimeGetSeconds(vp.currentTime())
                if currentSec.isFinite, abs(currentSec - targetSec) > 0.25 {
                    videoSeeking = true
                    let target = CMTimeMakeWithSeconds(targetSec, preferredTimescale: 600)
                    let tol = CMTimeMakeWithSeconds(0.08, preferredTimescale: 600)
                    vp.seek(to: target, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
                        DispatchQueue.main.async {
                            guard let self else { return }
                            self.videoSeeking = false
                            guard self.state == .playing, self.videoStarted, !self.videoEnded else { return }
                            self.videoPlayer?.playImmediately(atRate: Float(self.activeRate))
                        }
                    }
                } else if abs(vp.rate - desiredRate) > 0.01 {
                    vp.playImmediately(atRate: desiredRate)
                }
            }
        }
    }

    private func cleanupBackgroundVideo() {
        videoNode?.pause()
        videoPlayer?.pause()
        videoPlayer?.replaceCurrentItem(with: nil)
        videoPlayer = nil
        videoNode?.removeFromParent()
        videoNode = nil
        videoReady = false
        videoStarted = false
        videoEnded = false
        videoSeeking = false
        setVideoVisible(false)
        if let tmp = videoTempURL {
            try? FileManager.default.removeItem(at: tmp)
            videoTempURL = nil
        }
    }

    private func buildHUD() {
        hud.zPosition = 1500
        addChild(hud)
        buildHealthBar()

        let prefix = Skin.config.scorePrefix
        scoreRow = SpriteNumberRow(prefix: prefix, scale: 0.85, align: .right)
        scoreRow.position = CGPoint(x: size.width - 14, y: size.height - 36)
        scoreRow.zPosition = 1

        accuracyRow = SpriteNumberRow(prefix: prefix, scale: 0.55, align: .right)
        accuracyRow.position = CGPoint(x: size.width - 14, y: size.height - 80)
        accuracyRow.zPosition = 1

        comboRow = SpriteNumberRow(prefix: prefix, scale: 1.1, align: .left)
        comboRow.position = CGPoint(x: 14, y: 40)
        comboRow.zPosition = 1

        [scoreRow!, accuracyRow!, comboRow!].forEach { hud.addChild($0) }

        progressBar.anchorPoint = CGPoint(x: 0, y: 1)
        progressBar.position = CGPoint(x: 0, y: size.height)
        progressBar.size.width = 1
        progressBar.zPosition = 1
        hud.addChild(progressBar)

        for label in [fpsLabel, statsLabel] {
            label.fontSize = 18
            label.fontColor = UIColor(white: 1, alpha: 0.8)
            label.zPosition = 1
            hud.addChild(label)
        }
        fpsLabel.horizontalAlignmentMode = .left
        fpsLabel.position = CGPoint(x: 14, y: size.height - 86)
        fpsLabel.isHidden = !cfg.showFPS
        statsLabel.horizontalAlignmentMode = .right
        statsLabel.position = CGPoint(x: size.width - 14, y: size.height - 108)
        statsLabel.isHidden = !cachedShowStats

        let pause = SKLabelNode(fontNamed: "Menlo-Bold")
        pause.text = "II"
        pause.name = "pause"
        pause.fontSize = 30
        pause.position = CGPoint(x: size.width / 2, y: size.height - 40)
        pause.alpha = 0.5
        pause.zPosition = 2
        hud.addChild(pause)
        pauseButton = pause

        if isReplay {
            let badge = SKLabelNode(fontNamed: "Menlo-Bold")
            badge.text = "REPLAY"
            badge.fontSize = 16
            badge.fontColor = UIColor(red: 0.45, green: 0.88, blue: 1.0, alpha: 0.9)
            badge.position = CGPoint(x: size.width / 2, y: size.height - 64)
            badge.zPosition = 2
            hud.addChild(badge)
        }

        // "Hide in-game UI" hides everything except the pause button, so you can still pause.
        if cfg.hideUI {
            for child in hud.children where child !== pause { child.isHidden = true }
        }
        refreshHUD(force: true)
    }

    /// Health bar placed like HUDHealthBar.kt: cropped via UV sub-rect (no SKCropNode offscreen pass).
    private func buildHealthBar() {
        let bg = Assets.nativeSprite("scorebar-bg")
        bg.anchorPoint = CGPoint(x: 0, y: 1)
        bg.position = CGPoint(x: 0, y: size.height)
        bg.zPosition = 0
        hud.addChild(bg)
        healthBackground = bg

        healthNewStyle = Assets.hasCustom("scorebar-marker")
        let name = Assets.frameNames("scorebar-colour", separator: "-").first
            ?? Assets.frameNames("scorebar-colour").first ?? "scorebar-colour"
        let baseTex = Assets.texture(name)
        healthFillBaseTexture = baseTex
        healthFillSize = Assets.nativeSize(name)
        healthOrigin = healthNewStyle ? CGPoint(x: 12, y: -12.48) : CGPoint(x: 4.8, y: -16)

        healthFill = SKSpriteNode(texture: baseTex, size: healthFillSize)
        healthFill.anchorPoint = CGPoint(x: 0, y: 1)
        healthFill.position = healthOrigin
        healthFill.zPosition = 0.1
        bg.addChild(healthFill)

        if !healthNewStyle {
            if Assets.exists("scorebar-ki") { kiNormalTex = Assets.texture("scorebar-ki") }
            if Assets.exists("scorebar-kidanger") { kiDangerTex = Assets.texture("scorebar-kidanger") }
            if Assets.exists("scorebar-kidanger2") { kiDanger2Tex = Assets.texture("scorebar-kidanger2") }
        }

        healthMarker = Assets.nativeSprite(healthNewStyle ? "scorebar-marker" : "scorebar-ki")
        healthMarker.zPosition = 0.2
        if healthNewStyle { healthMarker.blendMode = .add }
        bg.addChild(healthMarker)
        updateHealthBar(immediately: true)
    }

    private func updateHealthBar(immediately: Bool = false) {
        let target = CGFloat(max(0, min(1, health.value)))
        shownHealth = immediately ? target : shownHealth + (target - shownHealth) * 0.25
        if immediately || abs(shownHealth - lastRenderedHealth) > 0.001 {
            lastRenderedHealth = shownHealth
            let clamped = max(0.001, min(1, shownHealth))
            if let base = healthFillBaseTexture {
                healthFill.texture = SKTexture(rect: CGRect(x: 0, y: 0, width: clamped, height: 1), in: base)
            }
            healthFill.size = CGSize(width: healthFillSize.width * clamped, height: healthFillSize.height)
            healthMarker.position = CGPoint(x: healthOrigin.x + healthFillSize.width * shownHealth,
                                            y: healthOrigin.y - healthFillSize.height / 2)
        }
        if !healthNewStyle {
            let tier = health.value < 0.2 ? 2 : health.value < 0.5 ? 1 : 0
            if tier != lastHealthTier {
                lastHealthTier = tier
                let tex = tier == 2 ? (kiDanger2Tex ?? kiNormalTex)
                        : tier == 1 ? (kiDangerTex ?? kiNormalTex) : kiNormalTex
                if let tex { healthMarker.texture = tex }
            }
        }
    }

    // MARK: coordinates

    private var flipsHorizontally: Bool {
        mods.has(.mirror) && (mods.settings.mirrorAxis == .horizontal || mods.settings.mirrorAxis == .both)
    }

    private var flipsVertically: Bool {
        mods.has(.hardRock) || (mods.has(.mirror) && (mods.settings.mirrorAxis == .vertical || mods.settings.mirrorAxis == .both))
    }

    private func toScreen(_ p: CGPoint) -> CGPoint {
        let x = flipsHorizontally ? 512 - p.x : p.x
        let y = flipsVertically ? 384 - p.y : p.y
        return CGPoint(x: size.width / 2 + (x - 256) * fieldScale, y: size.height / 2 - (y - 192) * fieldScale)
    }

    private func converter(for object: HitObject) -> (CGPoint) -> CGPoint {
        let offset = CGFloat(object.stackHeight) * -6.4 * stackScale
        let flipX = flipsHorizontally
        let flipY = flipsVertically
        let fScale = fieldScale
        let halfW = size.width / 2, halfH = size.height / 2
        return { p in
            let sx = p.x + offset
            let sy = p.y + offset
            let px = flipX ? 512 - sx : sx
            let py = flipY ? 384 - sy : sy
            return CGPoint(x: halfW + (px - 256) * fScale, y: halfH - (py - 192) * fScale)
        }
    }

    // MARK: time

    private func songTime() -> Double {
        let host = CACurrentMediaTime()
        if audioStarted, let p = player {
            let audio = p.currentTime * 1000
            if audio != lastAudio { lastAudio = audio; lastHost = host }
            var estimate = lastAudio + (host - lastHost) * 1000 * activeRate
            if abs(estimate - audio) > 40 { estimate = audio }
            return estimate - latency
        }
        return (host - startHost) * 1000 * activeRate - leadIn - latency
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
        if !audioStarted, (CACurrentMediaTime() - startHost) * 1000 * activeRate >= leadIn {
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

        updateTimeRamp(now)
        updateMutedAudio(now)
        spawn(now)
        prebakeUpcomingSliders(now: now)
        updateFollowPoints(now)
        updateComboBurst()
        processBreaks(now)
        updateBackgroundVideo(now: now)

        if !inBreak, now > (map.objects.first?.time ?? 0) - 500 { health.drain(ms: dt) }

        let positions: [CGPoint]
        let downs: [CGPoint]
        let activeDownCursors: [(ObjectIdentifier, CGPoint)]
        let relax = mods.relaxLike

        if let replay {
            _ = input.consumeTaps()
            while replayTapIndex < replay.taps.count, replay.taps[replayTapIndex].t <= now {
                let tap = replay.taps[replayTapIndex]
                replayTapIndex += 1
                if !relax { manualTap(fromReplayCoord(tap.x, tap.y), now: tap.t) }
            }
            let sample = sampleReplayCursors(replay, at: now)
            positions = sample.map(\.position)
            var dPos: [CGPoint] = []
            var dCursors: [(ObjectIdentifier, CGPoint)] = []
            dPos.reserveCapacity(sample.count)
            dCursors.reserveCapacity(sample.count)
            for item in sample where item.isDown {
                dPos.append(item.position)
                dCursors.append((item.id, item.position))
            }
            downs = dPos
            activeDownCursors = dCursors
        } else {
            let virtual = mods.usesAutoCursor ? autoCursor(now) : nil
            let taps = input.consumeTaps()
            if !mods.has(.auto) {
                for tap in taps {
                    let (rx, ry) = toReplayCoord(tap.position)
                    recordedTaps.append(ReplayTap(t: now, x: rx, y: ry))
                }
                recordReplayFrameIfNeeded(now: now)
            }
            for tap in taps where !relax { manualTap(tap.position, now: now) }

            // Snapshot cursor positions once per frame instead of allocating per active object.
            positions = cursorPositions(virtual)
            // For Autopilot, cursor moves automatically but only counts as "down" for sliders when player holds a finger.
            if mods.has(.autopilot), let v = virtual {
                downs = input.all.contains(where: \.isDown) ? [v] : []
            } else {
                downs = downPositions(virtual)
            }
            activeDownCursors = input.cursors.compactMap { $0.value.isDown ? ($0.key, $0.value.position) : nil }
        }

        var i = 0
        var earlierUnjudged = false
        while i < active.count {
            let node = active[i]
            if step(node, now: now, positions: positions, downs: downs,
                    activeDownCursors: activeDownCursors, relax: relax, isUnlocked: !earlierUnjudged) {
                node.finish(hit: node.hits > 0 || node.headJudged)
                active.remove(at: i)
            } else {
                if !node.headJudged && !node.object.isSpinner { earlierUnjudged = true }
                node.refresh(now: now)
                i += 1
            }
        }
        updateSlideSound()
        updateCursors(mods.has(.autopilot) ? positions : downs)
        updateFlashlight(target: positions.first ?? downs.first)
        refreshHUD()
        if fails() {
            if !mods.has(.suddenDeath), !mods.has(.perfect), health.tryRevive() {
                triggerEasyReviveFeedback()
            } else {
                startFail()
                return
            }
        }
        updateSkip(now)

        let first = map.objects.first?.time ?? 0
        let last = map.objects.last?.endTime ?? 0
        progressBar.size.width = size.width * CGFloat(min(1, max(0, (now - first) / max(1, last - first))))
        if nextObject == map.objects.count, active.isEmpty, now > last + 1000 { finishPlay() }
    }

    private func objectColor(for object: HitObject) -> UIColor {
        if mods.has(.synesthesia) {
            return ModSynesthesiaPalette.color(for: map.beatDivisor(at: object.time))
        }
        let palette = comboPalette
        return palette[object.comboColor % max(1, palette.count)]
    }

    private func spawnPreempt(for index: Int, object: HitObject) -> Double {
        let base = diff.preempt
        if mods.has(.freezeFrame), !object.isSpinner, index < comboStartTimes.count {
            return base + max(0, object.time - comboStartTimes[index])
        }
        return base
    }

    private func spawn(_ now: Double) {
        let basePreempt = diff.preempt
        let hidden = mods.has(.hidden)
        let hdOnlyAC = mods.settings.hdOnlyFadeApproachCircles
        let traceable = mods.has(.traceable)
        let adScale: CGFloat = mods.has(.approachDifferent) ? CGFloat(mods.settings.adInitialScale) : 3.0
        let adStyle: ApproachStyle = mods.has(.approachDifferent) ? mods.settings.adStyle : .linear
        let res = objectResources

        while nextObject < map.objects.count {
            let object = map.objects[nextObject]
            let objPreempt = spawnPreempt(for: nextObject, object: object)
            guard object.time - objPreempt <= now else { break }

            let prebaked = (object.isSlider && !traceable) ? sliderPrebaker.take(index: nextObject) : nil
            let node = ObjectNode(object: object, color: objectColor(for: object),
                                  scale: objectScale, preempt: objPreempt, basePreempt: basePreempt,
                                  hiddenMod: hidden, hdOnlyFadeApproachCircles: hdOnlyAC,
                                  traceableMod: traceable, approachInitialScale: adScale, approachStyle: adStyle,
                                  firstObject: nextObject == 0, cfg: cfg, fieldHeight: size.height,
                                  convert: converter(for: object), resources: res,
                                  prebakedBody: prebaked)
            node.zPosition = allocateObjectZ()
            node.alpha = 0
            objectsLayer.addChild(node)
            active.append(node)
            nextObject += 1
        }
    }

    /// Pre-bakes and GPU-preloads full slider textures on an Efficiency-core queue ahead of screen arrival.
    private func prebakeUpcomingSliders(now: Double, maxSchedule: Int? = nil) {
        guard let res = objectResources, !mods.has(.traceable) else { return }
        if nextPrebake < nextObject {
            nextPrebake = nextObject
            sliderPrebaker.pruneBefore(nextObject)
        }
        let horizon = now + diff.preempt + memProfile.prebakeHorizonMs
        let maxIndex = min(map.objects.count, nextObject + memProfile.prebakeMaxLookaheadObjects)
        let limit = maxSchedule ?? memProfile.prebakeMaxPerFrame
        var scheduled = 0
        let borderSize = 116 * objectScale
        let trackSize = 101 * objectScale
        let borderCG = res.sliderBorder.withAlphaComponent(1.0).cgColor
        let overrideTrackCG = res.sliderTrackOverride?.withAlphaComponent(0.68).cgColor
        let fullMaxPixel = memProfile.sliderFullMaxPixelSide

        while scheduled < limit, nextPrebake < maxIndex, map.objects[nextPrebake].time <= horizon {
            if !sliderPrebaker.hasBudget { break }
            let idx = nextPrebake
            nextPrebake += 1
            let obj = map.objects[idx]
            guard case let .slider(path, _, _, _) = obj.kind else { continue }
            scheduled += 1
            let trackCG: CGColor
            if let overrideTrackCG {
                trackCG = overrideTrackCG
            } else {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                objectColor(for: obj).getRed(&r, green: &g, blue: &b, alpha: &a)
                trackCG = UIColor(red: r * 0.35 + 0.04, green: g * 0.35 + 0.04, blue: b * 0.35 + 0.04, alpha: 0.68).cgColor
            }
            sliderPrebaker.schedule(
                index: idx,
                rawPoints: path.points,
                convert: converter(for: obj),
                borderSize: borderSize,
                trackSize: trackSize,
                borderColor: borderCG,
                trackColor: trackCG,
                renderScale: res.sliderRenderScale,
                maxPixelSide: fullMaxPixel
            )
        }
    }

    @objc private func handleMemoryWarning() {
        sliderPrebaker.trimForMemoryWarning()
        nextPrebake = nextObject
    }

    /// Assigns strictly decreasing integer zPositions (step = 2.0) inside [100, 580] so earlier objects
    /// always render above later ones with zero SpriteKit float/depth quantization collisions.
    private func allocateObjectZ() -> CGFloat {
        if spawnZ < 102 {
            var maxAlive: CGFloat = spawnZ
            for case let obj as ObjectNode in objectsLayer.children {
                if obj.zPosition > maxAlive { maxAlive = obj.zPosition }
            }
            let shift = 580 - maxAlive
            if shift > 0 {
                for case let obj as ObjectNode in objectsLayer.children {
                    obj.zPosition += shift
                }
                spawnZ += shift
            }
        }
        let z = spawnZ
        spawnZ -= 2
        return z
    }

    // MARK: expanded mods (TimeRamp, Muted, Flashlight, Easy revive)

    private func updateTimeRamp(_ now: Double) {
        guard mods.isTimeRampActive else { return }
        let host = CACurrentMediaTime()
        guard host - lastRateUpdateHost >= 0.04 else { return }
        lastRateUpdateHost = host
        let nextRate = mods.rate(at: now, firstTime: mapFirstTime, lastTime: mapLastTime)
        if abs(nextRate - activeRate) > 0.002 {
            activeRate = nextRate
            if audioStarted { player?.rate = Float(nextRate) }
            if videoStarted && !videoSeeking { videoPlayer?.rate = Float(nextRate) }
        }
    }

    private func updateMutedAudio(_ now: Double) {
        guard mods.has(.muted) else { return }
        let volFactor = mods.mutedVolume(at: score.combo)
        if abs(volFactor - lastMutedVolume) > 0.005 {
            lastMutedVolume = volFactor
            player?.volume = Settings.shared.musicVolume * volFactor
        }
        if mods.settings.mutedEnableMetronome, audioStarted, !inBreak, now >= mapFirstTime - 1000 {
            if let tp = map.timingPoint(at: now), tp.beatLength > 20 {
                // Use the latest uninherited timing point for beat grid
                var baseTP = tp
                if !baseTP.uninherited {
                    baseTP = map.timing.last { $0.uninherited && $0.time <= now + 2 } ?? baseTP
                }
                if baseTP.beatLength > 20 {
                    let beatIndex = Int(floor((now - baseTP.time) / baseTP.beatLength))
                    if beatIndex > lastMetronomeBeat {
                        lastMetronomeBeat = beatIndex
                        let isDownbeat = beatIndex % 4 == 0
                        Sounds.shared.play(isDownbeat ? "normal-hitclap" : "normal-hitnormal",
                                           volume: isDownbeat ? 0.55 : 0.35)
                    }
                }
            }
        }
    }

    private func setupFlashlight() {
        let tex = Self.makeFlashlightTexture(side: 1024)
        let dim = max(size.width, size.height) * 2.6
        let node = SKSpriteNode(texture: tex, size: CGSize(width: dim, height: dim))
        node.position = CGPoint(x: size.width / 2, y: size.height / 2)
        node.zPosition = 1400
        node.alpha = 0.96
        addChild(node)
        flashlightNode = node
        flashlightPos = node.position
        flashlightLastHost = CACurrentMediaTime()
    }

    private static func makeFlashlightTexture(side: Int) -> SKTexture {
        let w = side, h = side
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return SKTexture()
        }
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setBlendMode(.copy)
        let colors = [
            UIColor(red: 0, green: 0, blue: 0, alpha: 0).cgColor,
            UIColor(red: 0, green: 0, blue: 0, alpha: 0.08).cgColor,
            UIColor(red: 0, green: 0, blue: 0, alpha: 0.72).cgColor,
            UIColor(red: 0, green: 0, blue: 0, alpha: 1.0).cgColor
        ] as CFArray
        let locs: [CGFloat] = [0.0, 0.42, 0.72, 1.0]
        if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: locs) {
            let center = CGPoint(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
            let radius = CGFloat(w) * 0.145
            ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation])
        }
        guard let img = ctx.makeImage() else { return SKTexture() }
        let tex = SKTexture(cgImage: img)
        tex.filteringMode = .linear
        return tex
    }

    private func updateFlashlight(target: CGPoint?) {
        guard let fl = flashlightNode else { return }
        let host = CACurrentMediaTime()
        let dt = max(0, min(0.1, host - flashlightLastHost))
        flashlightLastHost = host

        if let target {
            let delay = max(0.015, mods.settings.flFollowDelay)
            let factor = CGFloat(1.0 - exp(-dt / delay))
            flashlightPos.x += (target.x - flashlightPos.x) * factor
            flashlightPos.y += (target.y - flashlightPos.y) * factor
        }
        fl.position = flashlightPos

        let comboFactor: CGFloat
        if mods.settings.flComboBasedSize {
            comboFactor = score.combo >= 200 ? 0.65 : score.combo >= 100 ? 0.80 : 1.0
        } else {
            comboFactor = 1.0
        }
        let targetScale = CGFloat(mods.settings.flSizeMultiplier) * comboFactor * (inBreak ? 1.55 : 1.0)
        if lastFlashlightScale < 0 {
            lastFlashlightScale = targetScale
        } else {
            lastFlashlightScale += (targetScale - lastFlashlightScale) * CGFloat(min(1.0, dt * 8.0))
        }
        fl.setScale(lastFlashlightScale)
        fl.alpha = inBreak ? 0.55 : 0.98
    }

    private func triggerEasyReviveFeedback() {
        Sounds.shared.play("sectionpass")
        let flash = SKSpriteNode(color: UIColor(red: 0.45, green: 0.95, blue: 0.55, alpha: 0.28), size: size)
        flash.position = CGPoint(x: size.width / 2, y: size.height / 2)
        flash.zPosition = 1480
        addChild(flash)
        flash.run(.sequence([.fadeOut(withDuration: 0.35), .removeFromParent()]))
    }

    // MARK: follow points

    /// Dots between consecutive objects of the same combo (never after a new combo or a spinner), skipped when the
    /// two objects touch. Timing follows the usual rule: each dot fades in 800 ms before the moment the player passes it.
    private func buildFollowPairs() {
        let objects = map.objects
        guard objects.count > 1 else { followNext = Int.max; return }
        followPairs.removeAll(keepingCapacity: true)
        followPairs.reserveCapacity(objects.count - 1)
        let spacing = followSpacing
        let spec = followPointSpec ?? Assets.textureAndSize("followpoint")
        for i in 0..<(objects.count - 1) {
            let a = objects[i], b = objects[i + 1]
            if a.isSpinner || b.isSpinner || b.comboNumber == 1 {
                followPairs.append(FollowPair(from: .zero, to: .zero, start: 0, duration: 0, count: 0))
                continue
            }
            let from = converter(for: a)(a.endPosition), to = converter(for: b)(b.position)
            let distance = hypot(to.x - from.x, to.y - from.y)
            let usable = distance - 2 * radius
            let count = max(0, distance <= 2 * radius ? 0 : Int(usable / spacing))
            var dots: [SKSpriteNode] = []
            if count > 0 {
                let dx = to.x - from.x, dy = to.y - from.y
                let ux = dx / distance, uy = dy / distance
                let lead = radius + (distance - 2 * radius - CGFloat(count - 1) * spacing) / 2
                let angle = atan2(dy, dx)
                dots.reserveCapacity(count)
                for k in 0..<count {
                    let dot = SKSpriteNode(texture: spec.0, size: spec.1)
                    dot.setScale(1.6)
                    let d = lead + CGFloat(k) * spacing
                    dot.position = CGPoint(x: from.x + ux * d, y: from.y + uy * d)
                    dot.zRotation = angle
                    dot.zPosition = 50
                    dot.alpha = 0
                    dot.isHidden = true
                    addChild(dot)
                    dots.append(dot)
                }
            }
            followPairs.append(FollowPair(from: from, to: to, start: a.endTime, duration: max(1, b.time - a.endTime), count: count, dots: dots))
        }
    }

    private func updateFollowPoints(_ now: Double) {
        if followNext == Int.max { return }
        while followNext < followPairs.count, followPairs[followNext].start - 800 <= now {
            if followPairs[followNext].count > 0 {
                activeFollowIndices.append(followNext)
            }
            followPairs[followNext].made = true
            followNext += 1
        }
        var idx = 0
        while idx < activeFollowIndices.count {
            let pairIndex = activeFollowIndices[idx]
            let pair = followPairs[pairIndex]
            var alive = false
            for (k, dot) in pair.dots.enumerated() {
                let fraction = Double(k + 1) / Double(pair.count + 1)
                let out = pair.start + fraction * pair.duration
                let t = now - (out - 800)
                if now > out + 200 {
                    if !dot.isHidden { dot.isHidden = true; dot.alpha = 0 }
                    continue
                }
                alive = true
                let a = CGFloat(t < 0 ? 0 : t < 400 ? t / 400 : now < out ? 1 : 1 - (now - out) / 200)
                if a <= 0.001 {
                    if !dot.isHidden { dot.isHidden = true }
                } else {
                    if dot.isHidden { dot.isHidden = false }
                    dot.alpha = a
                }
            }
            if !alive {
                for dot in pair.dots where !dot.isHidden {
                    dot.isHidden = true
                    dot.alpha = 0
                }
                activeFollowIndices.remove(at: idx)
            } else {
                idx += 1
            }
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
            currentBgAlpha = 1 - cachedDim
            backgroundNode?.alpha = currentBgAlpha
            if videoShowing { videoNode?.alpha = currentBgAlpha }
        }
        guard breakIndex < map.breaks.count else { return }
        let b = map.breaks[breakIndex]
        guard now >= b.start, now <= b.end else { return }
        inBreak = true
        let length = b.end - b.start
        // The health bar is hidden for the whole break and returns when play resumes.
        healthBackground?.alpha = 0
        let base = 1 - cachedDim
        let bright = min(1, base + 0.3)
        // Brighten when the break starts, then ease back to the set brightness before play resumes.
        let fadeIn = min(500, length / 3), fadeOut = min(1000, length / 2)
        var level: CGFloat
        if now < b.start + fadeIn { level = CGFloat((now - b.start) / max(1, fadeIn)) }
        else if now > b.end - fadeOut { level = CGFloat((b.end - now) / max(1, fadeOut)) }
        else { level = 1 }
        level = max(0, min(1, level))
        currentBgAlpha = base + (bright - base) * level
        backgroundNode?.alpha = currentBgAlpha
        if videoShowing { videoNode?.alpha = currentBgAlpha }

        if length > 2000, !breakIconShown, now >= b.start + length / 2 {
            breakIconShown = true
            let pass = health.value >= 0.5
            let icon = Assets.sprite(pass ? "section-pass" : "section-fail")
            icon.position = CGPoint(x: size.width / 2, y: size.height / 2)
            icon.zPosition = 1350
            icon.alpha = 0
            addChild(icon)
            icon.run(.sequence([.fadeIn(withDuration: 0.3), .wait(forDuration: 1.0), .fadeOut(withDuration: 0.3), .removeFromParent()]))
            Sounds.shared.play(pass ? "sectionpass" : "sectionfail")
        }
        // Warning arrows flash during the last second so the player knows play is about to resume.
        if length >= 1500, now >= b.end - 1000 {
            if arrowNodes.isEmpty {
                for side in [-1, 1] {
                    for row in [0.2, 0.8] {
                        let arrow = Assets.nativeSprite("play-warningarrow")
                        let fit = min(1, size.width * 0.12 / max(1, arrow.size.width))
                        arrow.setScale(fit)
                        arrow.xScale = (side < 0 ? 1 : -1) * abs(arrow.xScale)
                        arrow.position = CGPoint(x: size.width / 2 + CGFloat(side) * size.width * 0.385, y: size.height * CGFloat(row))
                        arrow.zPosition = 1300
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
        virtual.map { [$0] } ?? input.all.filter(\.isDown).map(\.position)
    }

    private func isOver(_ p: CGPoint, radius: CGFloat, positions: [CGPoint]) -> Bool {
        let r2 = radius * radius
        for c in positions {
            let dx = c.x - p.x, dy = c.y - p.y
            if dx * dx + dy * dy <= r2 { return true }
        }
        return false
    }

    private func updateCursors(_ down: [CGPoint]) {
        guard cachedShowCursor else { return }
        while cursorNodes.count < down.count {
            let node = Assets.sprite("cursor")
            node.setScale(cachedCursorScale)
            node.zPosition = 1800
            if cachedHasCursorMiddle {
                let middle = Assets.sprite("cursormiddle")
                middle.zPosition = 0.5
                node.addChild(middle)
            }
            addChild(node)
            cursorNodes.append(node)
        }
        for (i, node) in cursorNodes.enumerated() {
            let shouldHide = i >= down.count
            if node.isHidden != shouldHide { node.isHidden = shouldHide }
            guard i < down.count else { lastTrail[i] = nil; continue }
            let target = down[i]
            if lastTrail[i] == nil, cachedHasCursorRipple {
                let ripple = Assets.sprite("cursor-ripple")
                ripple.position = target
                ripple.zPosition = 1790
                ripple.setScale(cachedCursorScale * 0.5)
                ripple.alpha = 0.8
                addChild(ripple)
                ripple.run(.sequence([.group([.scale(to: cachedCursorScale * 1.4, duration: 0.3),
                                              .fadeOut(withDuration: 0.3)]), .removeFromParent()]))
            }
            if cachedCursorTrail, !trailPool.isEmpty {
                let from = lastTrail[i] ?? target
                let distance = hypot(target.x - from.x, target.y - from.y)
                if distance > 12 {
                    let steps = min(4, Int(distance / 12))
                    for k in 1...steps {
                        let t = CGFloat(k) / CGFloat(steps)
                        let dot = trailPool[trailCursor]
                        trailCursor = (trailCursor + 1) % trailPool.count
                        dot.removeAllActions()
                        dot.position = CGPoint(x: from.x + (target.x - from.x) * t, y: from.y + (target.y - from.y) * t)
                        dot.alpha = 1
                        dot.isHidden = false
                        dot.run(trailFadeAction)
                    }
                    lastTrail[i] = target
                } else if lastTrail[i] == nil {
                    lastTrail[i] = target
                }
            } else {
                lastTrail[i] = target
            }
            node.position = target
        }
    }

    // MARK: replay recording & sampling

    private func toReplayCoord(_ screenPoint: CGPoint) -> (Float, Float) {
        let s = max(0.001, fieldScale)
        return (Float((screenPoint.x - size.width / 2) / s),
                Float((screenPoint.y - size.height / 2) / s))
    }

    private func fromReplayCoord(_ rx: Float, _ ry: Float) -> CGPoint {
        CGPoint(x: size.width / 2 + CGFloat(rx) * fieldScale,
                y: size.height / 2 + CGFloat(ry) * fieldScale)
    }

    private func recordReplayFrameIfNeeded(now: Double) {
        let cursorCount = input.cursors.count
        if cursorCount == 0 && lastRecordedCursors.isEmpty { return }
        if fingerSlotMap.count > 64 {
            for key in fingerSlotMap.keys where input.cursors[key] == nil {
                fingerSlotMap.removeValue(forKey: key)
            }
        }
        var current: [ReplayCursor] = []
        current.reserveCapacity(cursorCount)
        let s = max(0.001, fieldScale)
        let halfW = size.width / 2, halfH = size.height / 2
        for (oid, cursor) in input.cursors {
            let slot: Int
            if let existing = fingerSlotMap[oid] {
                slot = existing
            } else {
                slot = nextFingerSlot
                nextFingerSlot += 1
                fingerSlotMap[oid] = slot
            }
            let rx = Float((cursor.position.x - halfW) / s)
            let ry = Float((cursor.position.y - halfH) / s)
            current.append(ReplayCursor(id: slot, x: rx, y: ry, down: cursor.isDown))
        }
        if current.count > 1 {
            current.sort { $0.id < $1.id }
        }

        var shouldRecord = false
        if current.count != lastRecordedCursors.count {
            shouldRecord = true
        } else if !current.isEmpty {
            for (a, b) in zip(current, lastRecordedCursors) {
                if a.id != b.id || a.down != b.down {
                    shouldRecord = true
                    break
                }
                let dx = a.x - b.x, dy = a.y - b.y
                if dx * dx + dy * dy >= 2.25 {
                    shouldRecord = true
                    break
                }
            }
            if !shouldRecord && (now - lastRecordedFrameTime >= 16) {
                shouldRecord = true
            }
        }
        guard shouldRecord else { return }
        recordedFrames.append(ReplayFrame(t: now, cursors: current))
        lastRecordedCursors = current
        lastRecordedFrameTime = now
    }

    private func sampleReplayCursors(_ replay: ReplayData, at now: Double) -> [(id: ObjectIdentifier, position: CGPoint, isDown: Bool)] {
        let frames = replay.frames
        guard !frames.isEmpty, now >= frames[0].t else { return [] }
        while replayFrameIndex + 1 < frames.count, frames[replayFrameIndex + 1].t <= now {
            replayFrameIndex += 1
        }
        let curr = frames[replayFrameIndex]
        let next = (replayFrameIndex + 1 < frames.count) ? frames[replayFrameIndex + 1] : nil
        let interpAlpha: Float
        if let next {
            let gap = next.t - curr.t
            interpAlpha = (gap > 0.5 && gap < 120) ? Float(max(0, min(1, (now - curr.t) / gap))) : 0
        } else {
            interpAlpha = 0
        }
        var out: [(ObjectIdentifier, CGPoint, Bool)] = []
        out.reserveCapacity(curr.cursors.count)
        for c in curr.cursors {
            var x = c.x, y = c.y
            if interpAlpha > 0, let n = next?.cursors.first(where: { $0.id == c.id }) {
                x += (n.x - x) * interpAlpha
                y += (n.y - y) * interpAlpha
            }
            let token = replayTokens[abs(c.id) % replayTokens.count]
            out.append((ObjectIdentifier(token), fromReplayCoord(x, y), c.down))
        }
        return out
    }

    // MARK: hit logic

    private func manualTap(_ p: CGPoint, now: Double) {
        let r2 = radius * radius
        let autopilot = mods.has(.autopilot)
        for node in active where !node.object.isSpinner && !node.headJudged {
            let dx = node.headPosition.x - p.x, dy = node.headPosition.y - p.y
            if autopilot || (dx * dx + dy * dy <= r2) {
                let offset = now - node.object.time
                guard abs(offset) <= hitWindow.meh else { return }
                node.pendingResult = hitWindow.result(for: offset)
                return
            }
            // Note lock: first unjudged non-spinner object blocks taps on later objects.
            return
        }
    }

    /// Advances one object. Returns true when it is finished and should be removed.
    private func step(_ node: ObjectNode, now: Double, positions: [CGPoint], downs: [CGPoint],
                      activeDownCursors: [(ObjectIdentifier, CGPoint)],
                      relax: Bool, isUnlocked: Bool) -> Bool {
        let object = node.object

        switch object.kind {
        case .circle:
            var result: Int?
            if relax {
                if now >= object.time, isUnlocked,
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
                    if now >= object.time, isUnlocked, isOver(node.headPosition, radius: radius, positions: positions) {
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
                        vibrate(cachedVibrateSlider)
                        showJudgement(300, at: node.headPosition, small: true)
                    } else {
                        score.breakCombo()
                        sliderBreaks += 1
                        health.sliderPoint(hit: false, value: 30)
                        node.headMissed()
                    }
                }
            }
            if now >= object.time {
                let totalDuration = Double(spans) * spanDuration
                let elapsed = min(now - object.time, totalDuration)
                let span = min(spans - 1, Int(elapsed / spanDuration))
                var progress = elapsed / spanDuration - Double(span)
                if span % 2 == 1 { progress = 1 - progress }
                let position = node.convert(path.position(at: progress))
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
                            let tickMute: Float = (mods.has(.muted) && mods.settings.mutedAffectsHitSounds) ? mods.mutedVolume(at: score.combo) : 1.0
                            if tickMute > 0.005 { Sounds.shared.play(sliderSound("slidertick", object), volume: tickMute) }
                        } else if e.kind == .repeatPoint {
                            playHit(object, edge: e.edge)
                        } else {
                            // Keep 36ms lenient tail judgement while deferring completion & tail hitsound to object.endTime
                            node.tailHit = true
                        }
                        vibrate(cachedVibrateSlider)
                    } else {
                        score.breakCombo()
                        sliderBreaks += 1
                        health.sliderPoint(hit: false, value: e.value)
                    }
                    node.eventHandled(node.nextEvent, hit: node.tracking)
                    node.nextEvent += 1
                }
                if node.headJudged, node.nextEvent == node.events.count, now >= object.endTime {
                    // Let the slider ball travel all the way to object.endTime so it lands flush on the slider tail like osu!stable.
                    let endProgress: Double = (spans % 2 == 1) ? 1.0 : 0.0
                    let endPos = node.convert(path.position(at: endProgress))
                    node.placeBall(at: endPos)
                    if node.tailHit {
                        playHit(object, edge: spans)
                    }
                    node.tracking = false
                    let ratio = Double(node.hits) / Double(max(1, node.total))
                    let result = ratio >= 1 ? 300 : ratio >= 0.5 ? 100 : ratio > 0 ? 50 : 0
                    complete(node, result: result, at: endPos)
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
            if mods.has(.auto) || (mods.has(.autopilot) && !activeDownCursors.isEmpty) {
                delta = 0.5
            } else {
                for (id, pos) in activeDownCursors {
                    let angle = atan2(pos.y - center.y, pos.x - center.x)
                    if let last = node.lastAngle[id] {
                        var d = angle - last
                        if d > .pi { d -= 2 * .pi }
                        if d < -.pi { d += 2 * .pi }
                        delta += d
                    }
                    node.lastAngle[id] = angle
                }
                if activeDownCursors.isEmpty { node.lastAngle.removeAll() }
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
            if delta != 0 { vibrate(cachedVibrateSpinner, throttle: true) }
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
                vibrate(cachedVibrateCircle)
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
        if object.endsCombo { comboResults.removeAll(keepingCapacity: true) }
        showJudgement(result, at: at, sprite: variant)
        if result > 0 { burstParticles(result, at: at) }
        if cachedLighting, result > 0, let spec = lightingSpec {
            let light = SKSpriteNode(texture: spec.0, size: spec.1)
            light.blendMode = .add
            light.position = at
            light.setScale(objectScale * 2.5)
            light.zPosition = 1200
            addChild(light)
            light.run(lightingFadeAction)
        }
    }

    private var comboResults: [Int] = []
    private var lastBurstCombo = 0

    /// Skins can ship particle50/100/300 (a little spray on each hit).
    private func burstParticles(_ result: Int, at p: CGPoint) {
        guard let spec = particleSpecs[result], !particlePool.isEmpty else { return }
        for i in 0..<6 {
            let dot = particlePool[particleCursor]
            particleCursor = (particleCursor + 1) % particlePool.count
            dot.removeAllActions()
            dot.texture = spec.0
            dot.size = spec.1
            dot.position = p
            dot.alpha = 1
            dot.isHidden = false
            let angle = CGFloat(i) / 6 * .pi * 2 + CGFloat.random(in: 0...0.5)
            let distance = radius * CGFloat.random(in: 0.7...1.3)
            let move = SKAction.moveBy(x: cos(angle) * distance, y: sin(angle) * distance, duration: 0.4)
            dot.run(SKAction.group([move, particleFadeAction]))
        }
    }

    /// Skins can ship comboburst: it slides in at the bottom left every 30 combo.
    private func updateComboBurst() {
        let combo = score.combo
        defer { lastBurstCombo = combo }
        guard combo > lastBurstCombo, combo / 30 > lastBurstCombo / 30, combo >= 30,
              cachedHasComboBurst else { return }
        let burst = Assets.nativeSprite("comboburst")
        burst.anchorPoint = CGPoint(x: 0, y: 0)
        burst.position = CGPoint(x: -burst.size.width, y: 0)
        // Below hit-object z-band (50..100) so it never splits hit-object draw batching.
        burst.zPosition = 20
        addChild(burst)
        burst.run(.sequence([.moveTo(x: 0, duration: 0.25), .wait(forDuration: 0.6),
                             .group([.fadeOut(withDuration: 0.4), .moveTo(x: -burst.size.width, duration: 0.4)]),
                             .removeFromParent()]))
        Sounds.shared.play("comboburst")
    }

    private func showJudgement(_ result: Int, at p: CGPoint, small: Bool = false, sprite name: String? = nil) {
        if small || judgementPool.isEmpty { return }
        let key = name ?? "hit\(result)"
        let spec = judgementSpecs[key] ?? Assets.textureAndSize(key)
        let sprite = judgementPool[judgementCursor]
        judgementCursor = (judgementCursor + 1) % judgementPool.count
        sprite.removeAllActions()
        sprite.texture = spec.0
        sprite.size = spec.1
        sprite.position = CGPoint(x: p.x, y: p.y - radius * 0.1)
        sprite.setScale(objectScale * 0.5)
        sprite.alpha = 1
        sprite.isHidden = false
        sprite.run(result == 0 ? hitMissAction : hitGoodAction)
    }

    private func vibrate(_ enabled: Bool, throttle: Bool = false) {
        guard enabled, let haptics else { return }
        if throttle, frames % 6 != 0 { return }
        haptics.impactOccurred(intensity: cachedVibrateIntensity)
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
        let rawVol = object.sampleVolume > 0 ? object.sampleVolume : (tp?.volume ?? 1)
        let muteMult: Float = (mods.has(.muted) && mods.settings.mutedAffectsHitSounds) ? mods.mutedVolume(at: score.combo) : 1.0
        let volume = rawVol * muteMult
        if volume <= 0.005 { return }
        let index = object.sampleIndex > 0 ? object.sampleIndex : (tp?.sampleIndex ?? 0)
        let sound = edge < object.edgeSounds.count ? object.edgeSounds[edge] : object.hitSound

        func play(_ bank: Int, _ what: String) {
            let base = "\(bankName(bank))-\(what)"
            if index > 1 { Sounds.shared.play("\(base)\(index)", fallback: base, volume: volume) }
            else { Sounds.shared.play(base, volume: volume) }
        }
        play(normal, "hitnormal")
        if sound & 2 != 0 { play(addition, "hitwhistle") }
        if sound & 4 != 0 { play(addition, "hitfinish") }
        if sound & 8 != 0 { play(addition, "hitclap") }
    }

    private func updateSlideSound() {
        let muteMult: Float = (mods.has(.muted) && mods.settings.mutedAffectsHitSounds) ? mods.mutedVolume(at: score.combo) : 1.0
        if muteMult > 0.01, let node = active.first(where: { $0.tracking }) {
            Sounds.shared.startLoop(sliderSound("sliderslide", node.object), volume: 0.8 * muteMult)
        } else {
            Sounds.shared.stopLoop()
        }
    }

    // MARK: HUD

    private func refreshHUD(force: Bool = false) {
        var statsChanged = force
        if force || score.total != displayedScore {
            displayedScore = score.total
            scoreRow.setText(String(format: "%08d", score.total))
            statsChanged = true
        }
        if force || abs(score.accuracy - displayedAccuracy) > 0.00001 {
            displayedAccuracy = score.accuracy
            accuracyRow.setText(String(format: "%.2f%%", score.accuracy * 100))
            statsChanged = true
        }
        if force || score.combo != displayedCombo {
            let grew = score.combo > displayedCombo
            displayedCombo = score.combo
            comboRow.setText("\(score.combo)x")
            if cachedComboAnim, grew {
                comboRow.removeAllActions()
                comboRow.setScale(1.25)
                comboRow.run(comboPopAction)
            }
            statsChanged = true
        }
        updateHealthBar()
        if cachedShowStats, statsChanged {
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
            skip.zPosition = 1600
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
        player?.currentTime = max(0, first - 2500 + latency) / 1000
        lastAudio = -1
        let skippedNow = songTime()
        prebakeUpcomingSliders(now: skippedNow)
        updateBackgroundVideo(now: skippedNow, forceSeek: true)
        skipButton?.removeFromParent()
        skipButton = nil
    }

    // MARK: fail

    private func fails() -> Bool {
        if mods.has(.auto) || isReplay { return false }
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
        overlay.zPosition = 1700
        overlay.name = "failOverlay"
        addChild(overlay)
        overlay.run(.fadeAlpha(to: 0.5, duration: 1.2))
    }

    private func failAnimation() {
        let t = CACurrentMediaTime() - failStart
        let slowed = Float(max(0.3, activeRate * (1 - t / 1.4)))
        player?.rate = slowed
        if videoStarted { videoPlayer?.rate = slowed }
        player?.volume = Settings.shared.musicVolume * Float(max(0, 1 - t / 1.8))
        if t > 1.5, state == .failing {
            player?.stop()
            videoPlayer?.pause()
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
        videoNode?.pause()
        videoPlayer?.pause()
        Sounds.shared.stopLoop()
        Sounds.shared.startLoop("pause-loop", volume: 0.8)
        showMenu(title: nil, canContinue: true)
    }

    private func showMenu(title: String?, canContinue: Bool) {
        let overlay = SKNode()
        overlay.name = "overlay"
        overlay.zPosition = 2000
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
        if videoStarted { updateBackgroundVideo(now: songTime(), forceSeek: true) }
        state = .playing
    }

    // MARK: finishing

    private func finishPlay() {
        guard state == .playing else { return }
        state = .finished
        player?.stop()
        videoPlayer?.pause()
        Sounds.shared.stopLoop()
        let hiddenLike = mods.has(.hidden) || mods.has(.flashlight) || mods.has(.traceable)
        let akatsuki = Profile.performance(
            map: map, mods: mods,
            n300: score.n300, n100: score.n100, n50: score.n50,
            misses: score.misses, maxCombo: score.maxCombo, accuracy: score.accuracy
        )
        let resolvedStars: Double? = akatsuki.stars
        let actualPP = akatsuki.pp
        let fcPP = Profile.fcPerformance(
            map: map, mods: mods,
            n300: score.n300, n100: score.n100, n50: score.n50,
            misses: score.misses, accuracy: score.accuracy
        )
        let key = "\(map.folder.lastPathComponent)/\(map.url.lastPathComponent)"
        let isFC = score.misses == 0 && sliderBreaks == 0
        let timestamp = replay?.date ?? Date().timeIntervalSince1970
        var data = ResultData(map: map, mods: mods, score: score.total, accuracy: score.accuracy,
                              maxCombo: score.maxCombo, n300: score.n300, n100: score.n100, n50: score.n50,
                              misses: score.misses, mark: score.mark(hiddenLike: hiddenLike),
                              fullCombo: isFC, failed: false,
                              stars: resolvedStars, pp: actualPP, fcPP: fcPP,
                              date: timestamp,
                              replayFile: replayFile, isReplay: isReplay,
                              returnToMenu: returnToMenuAfterReplay)
        if !isReplay, !mods.has(.auto) {
            let savedReplay = ReplayStore.save(ReplayData(
                mapKey: key, mods: mods, date: timestamp,
                frames: recordedFrames, taps: recordedTaps
            ))
            data.replayFile = savedReplay
            let displayTitle = "\(map.artistDisplay) - \(map.titleDisplay) [\(map.version)]"
            data.newBest = ScoreStore.add(ScoreRecord(
                map: key, score: data.score, accuracy: data.accuracy, maxCombo: data.maxCombo, mark: data.mark,
                mods: mods, date: timestamp,
                n300: data.n300, n100: data.n100, n50: data.n50, misses: data.misses,
                stars: resolvedStars, pp: actualPP, title: displayTitle,
                fullCombo: isFC, replayFile: savedReplay))
            data.bpRank = Profile.bpRank(forMapKey: key)
        }
        Router.shared.showResults(data)
    }

    // MARK: touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if state == .finished {
            if returnToMenuAfterReplay { Router.shared.showMenu() } else { Router.shared.showSongSelect() }
            return
        }
        if let touch = touches.first {
            let loc = touch.location(in: self)
            if state == .paused || state == .failed {
                let names = nodes(at: loc).compactMap(\.name)
                if names.contains("pause-continue") { resume() }
                else if names.contains("pause-retry") {
                    if let replay {
                        Router.shared.playReplay(map: map, mods: mods, replay: replay,
                                                 replayFile: replayFile, returnToMenu: returnToMenuAfterReplay)
                    } else {
                        Router.shared.play(map: map, mods: mods)
                    }
                }
                else if names.contains("pause-back") {
                    if returnToMenuAfterReplay { Router.shared.showMenu() } else { Router.shared.showSongSelect() }
                }
                return
            }
            if state == .playing {
                if let pause = pauseButton, pause.frame.insetBy(dx: -18, dy: -16).contains(loc) {
                    pauseGame()
                    return
                }
                if let skip = skipButton, skip.frame.contains(loc) {
                    skipIntro()
                    return
                }
            }
        }
        guard !isReplay else { return }
        input.began(touches, in: self)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !isReplay else { return }
        input.moved(touches, in: self)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !isReplay else { return }
        input.ended(touches, in: self)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !isReplay else { return }
        input.ended(touches, in: self)
    }
}
