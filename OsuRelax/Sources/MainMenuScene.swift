import UIKit
import SpriteKit

/// Main menu laid out as in MainScene.java and MainMenu.kt, with the welcome intro, library music and background.
final class MainMenuScene: SKScene {
    var playIntro = false
    var showsMenu = true

    private let logo = Assets.sprite("logo")
    private let buttons = (0..<3).map { _ in SKSpriteNode() }
    private var expanded = false
    private var secondMenu = false
    private var background = SKSpriteNode()
    private let nowPlaying = SKLabelNode(fontNamed: "HelveticaNeue-Medium")
    private var musicButtons: [String: SKSpriteNode] = [:]
    private var shownBackground: String?
    private var introDone = false
    private var idle: TimeInterval = 0
    private var lastUpdate: TimeInterval = 0

    override func didMove(to view: SKView) {
        guard children.isEmpty else { return }
        scaleMode = .aspectFit
        backgroundColor = .black
        guard showsMenu else { return }

        background = Assets.sprite("menu-background")
        fill(background)
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        background.zPosition = -10
        addChild(background)

        logo.position = CGPoint(x: size.width / 2, y: size.height / 2)
        logo.zPosition = 10
        addChild(logo)

        let scale = size.width / 1024
        let spacing = 92 + 40 * scale
        for (i, button) in buttons.enumerated() {
            button.position = CGPoint(x: buttonX - 100, y: size.height / 2 + spacing * CGFloat(1 - i))
            button.size = CGSize(width: 586 * scale, height: 92 * scale)
            button.alpha = 0
            addChild(button)
        }
        applyTextures()
        addDownloadTab()
        addMusicControls()
        addProfilePanel()
        addCredit()
        Sounds.shared.preload(["menuhit", "welcome", "welcome_piano", "seeya"])

        watchPreviewSetting()
        MusicPlayer.shared.listen(self) { [weak self] in self?.musicChanged() }
        observer = NotificationCenter.default.addObserver(forName: .libraryChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.introDone else { return }
            self.removeAction(forKey: "rescan")
            self.run(.sequence([.wait(forDuration: 0.6), .run { [weak self] in
                Library.reload { self?.startMusic() }
            }]), withKey: "rescan")
        }
        langObserver = NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in
            self?.rebuildLocalizedNodes()
        }
        if playIntro {
            runIntro()
        } else {
            introDone = true
            startMusic()
        }
    }

    private var observer: NSObjectProtocol?
    private var langObserver: NSObjectProtocol?

    private var defaultsObserver: NSObjectProtocol?
    private var lastPreviewSetting = Settings.shared.bool("musicpreview")

    /// Reacts at once when "Play song preview in the menu" is flipped in Settings.
    private func watchPreviewSetting() {
        lastPreviewSetting = Settings.shared.bool("musicpreview")
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.introDone else { return }
            let now = Settings.shared.bool("musicpreview")
            guard now != self.lastPreviewSetting else { return }
            self.lastPreviewSetting = now
            let music = MusicPlayer.shared
            if now {
                music.userStopped = false
                if music.set == nil { music.playRandom(avoiding: false) } else { music.restore() }
            } else {
                music.silence()
            }
            self.musicChanged()
        }
    }

    override func willMove(from view: SKView) {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        MusicPlayer.shared.stopListening(self)
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let langObserver { NotificationCenter.default.removeObserver(langObserver) }
    }

    private func rebuildLocalizedNodes() {
        childNode(withName: "profile")?.removeFromParent()
        childNode(withName: "downloader")?.removeFromParent()
        addProfilePanel()
        addDownloadTab()
    }

    private func fill(_ sprite: SKSpriteNode) {
        guard let t = sprite.texture else { return }
        let s = max(size.width / t.size().width, size.height / t.size().height)
        sprite.size = CGSize(width: t.size().width * s, height: t.size().height * s)
    }

    // MARK: intro

    private func runIntro() {
        let cover = SKSpriteNode(color: .black, size: size)
        cover.position = CGPoint(x: size.width / 2, y: size.height / 2)
        cover.zPosition = 1000
        cover.name = "intro"
        addChild(cover)
        let welcome = Assets.sprite("welcome")
        let ws = min(1.6, size.width * 0.5 / welcome.size.width)
        welcome.position = .zero
        welcome.alpha = 0
        welcome.setScale(ws * 0.7)
        cover.addChild(welcome)
        Sounds.shared.play("welcome")
        welcome.run(.sequence([
            .group([.fadeIn(withDuration: 1.0), .scale(to: ws, duration: 2.0)]),
            .wait(forDuration: 0.6),
            .fadeOut(withDuration: 0.5)]))
        cover.run(.sequence([.wait(forDuration: 3.1), .fadeOut(withDuration: 0.7), .removeFromParent()])) { [weak self] in
            self?.introDone = true
            Sounds.shared.play("welcome_piano")
            self?.startMusic()
            self?.logo.run(.sequence([.scale(to: 1.08, duration: 0.15), .scale(to: 1, duration: 0.25)]))
        }
    }

    // MARK: music and background

    private func startMusic() {
        Library.ensureLoaded { [weak self] in
            guard let self else { return }
            let music = MusicPlayer.shared
            music.listen(self) { [weak self] in self?.musicChanged() }
            music.songSelectActive = false
            if !Settings.shared.bool("musicpreview") { music.silence(); self.musicChanged(); return }
            if music.set == nil, !music.userStopped { music.playRandom(avoiding: false) } else { music.restore() }
            self.musicChanged()
        }
    }

    private func musicChanged() {
        let music = MusicPlayer.shared
        if Settings.shared.bool("musicpreview"), let set = music.set, let diff = music.diff {
            nowPlaying.text = "\(set.displayArtist()) - \(set.displayTitle())"
            setBackground(set.backgroundURL(diff))
            pulse(bpm: diff.bpm)
        } else {
            setBackground(nil)
            nowPlaying.text = ""
        }
        musicButtons["music_play"]?.isHidden = music.isPlaying
        musicButtons["music_pause"]?.isHidden = !music.isPlaying
    }

    private func setBackground(_ url: URL?) {
        let key = url?.path
        guard key != shownBackground else { return }
        shownBackground = key
        let next: SKSpriteNode
        if let url, let image = BeatmapFiles.image(at: url) {
            next = SKSpriteNode(texture: SKTexture(image: image))
        } else {
            next = Assets.sprite("menu-background")
        }
        fill(next)
        next.position = CGPoint(x: size.width / 2, y: size.height / 2)
        next.zPosition = -9
        next.alpha = 0
        addChild(next)
        let old = background
        background = next
        next.run(.sequence([.fadeIn(withDuration: 0.6), .run { old.removeFromParent(); next.zPosition = -10 }]))
    }

    private func pulse(bpm: Double) {
        logo.removeAction(forKey: "pulse")
        guard bpm > 30 else { return }
        let beat = 60 / min(bpm, 300)
        let up = SKAction.scale(to: 1.07, duration: beat * 0.9)
        let down = SKAction.scale(to: 1, duration: beat * 0.07)
        logo.run(.repeatForever(.sequence([up, down, .wait(forDuration: beat * 0.03)])), withKey: "pulse")
    }

    // MARK: layout helpers

    /// Centre x of the open buttons: Android's left edge plus half the sprite, nudged right so the text clears the logo's rim.
    private var buttonX: CGFloat { size.width / 2 + 270 - size.width / 2.5 + 293 + 46 * size.width / 1024 }

    private func applyTextures() {
        let names = secondMenu ? ["solo", "multi", "back"] : ["play", "options", "exit"]
        zip(buttons, names).forEach { $0.texture = Assets.texture($1) }
    }

    private func addCredit() {
        let credit = SKLabelNode(fontNamed: "HelveticaNeue")
        credit.text = "osudroid!relax iOS port v1.0.6 by @soymilksekai on Tiktok & @meisukes on x, original apk by PayToUse on GitHub"
        credit.fontSize = 16
        credit.fontColor = UIColor(white: 1, alpha: 0.7)
        credit.horizontalAlignmentMode = .left
        credit.verticalAlignmentMode = .bottom
        credit.position = CGPoint(x: 14 + Router.shared.safeInset, y: 10)
        credit.zPosition = 20
        addChild(credit)
    }

    /// Top-left profile card: tap to open the Best Performance (BP) list.
    private func addProfilePanel() {
        let stats = Profile.stats()
        let inset = Router.shared.safeInset
        let width: CGFloat = 396
        let height: CGFloat = 112
        let panel = SKShapeNode(rect: CGRect(x: 0, y: -height, width: width, height: height), cornerRadius: 10)
        panel.fillColor = UIColor(white: 0, alpha: 0.55)
        panel.strokeColor = UIColor(white: 1, alpha: 0.2)
        panel.position = CGPoint(x: 10 + inset, y: size.height - 10)
        panel.zPosition = 20
        panel.name = "profile"
        addChild(panel)

        let iconSize: CGFloat = 92
        let texture: SKTexture
        if let image = Profile.icon {
            texture = SKTexture(image: image)
        } else {
            let config = UIImage.SymbolConfiguration(pointSize: 80, weight: .regular)
            let symbol = UIImage(systemName: "person.crop.square.fill", withConfiguration: config)?
                .withTintColor(UIColor(white: 0.85, alpha: 1), renderingMode: .alwaysOriginal) ?? UIImage()
            texture = SKTexture(image: symbol)
        }
        let icon = SKSpriteNode(texture: texture, size: CGSize(width: iconSize, height: iconSize))
        icon.position = CGPoint(x: 10 + iconSize / 2, y: -height / 2)
        icon.name = "profile"
        panel.addChild(icon)

        func label(_ text: String, size: CGFloat, y: CGFloat, bold: Bool = false) {
            let l = SKLabelNode(fontNamed: bold ? "HelveticaNeue-Bold" : "HelveticaNeue")
            l.text = text
            l.fontSize = size
            l.horizontalAlignmentMode = .left
            l.verticalAlignmentMode = .center
            l.position = CGPoint(x: iconSize + 24, y: y)
            l.name = "profile"
            panel.addChild(l)
        }
        label(String(Profile.name.prefix(16)), size: 28, y: -26, bold: true)
        label(String(format: "\(L10n.t("表现分", "Performance")): %.1fpp", stats.pp), size: 20, y: -58)
        label(String(format: "\(L10n.t("准确率", "Accuracy")): %.2f%%", stats.accuracy * 100), size: 20, y: -84)

        let bpTag = SKShapeNode(rectOf: CGSize(width: 58, height: 26), cornerRadius: 6)
        bpTag.fillColor = UIColor(red: 0.20, green: 0.55, blue: 0.90, alpha: 0.45)
        bpTag.strokeColor = UIColor(red: 0.45, green: 0.82, blue: 1.0, alpha: 0.6)
        bpTag.position = CGPoint(x: width - 40, y: -26)
        bpTag.name = "profile"
        let bpText = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
        bpText.text = "BP ›"
        bpText.fontSize = 15
        bpText.fontColor = UIColor(red: 0.72, green: 0.92, blue: 1.0, alpha: 1)
        bpText.verticalAlignmentMode = .center
        bpText.name = "profile"
        bpTag.addChild(bpText)
        panel.addChild(bpTag)
    }

    private func addDownloadTab() {
        let tab = SKShapeNode(rectOf: CGSize(width: 90, height: 280), cornerRadius: 14)
        tab.name = "downloader"
        tab.fillColor = UIColor(white: 0.1, alpha: 0.6)
        tab.strokeColor = UIColor(white: 1, alpha: 0.25)
        tab.position = CGPoint(x: size.width - 31 - Router.shared.safeInset, y: size.height / 2)
        tab.zPosition = 20
        let label = SKLabelNode(text: "\u{2913}  " + L10n.t("下载谱面", "Download Beatmaps"))
        label.fontName = "HelveticaNeue"
        label.fontSize = 24
        label.verticalAlignmentMode = .center
        label.zRotation = -.pi / 2
        label.position.x = -9
        tab.addChild(label)
        addChild(tab)
    }

    private func addMusicControls() {
        var x = size.width - 190 - Router.shared.safeInset
        for name in ["music_prev", "music_play", "music_pause", "music_stop", "music_next"] {
            let b = Assets.sprite(name)
            b.name = name
            b.setScale(0.6)
            b.position = CGPoint(x: x, y: size.height - 40)
            b.zPosition = 20
            addChild(b)
            musicButtons[name] = b
            if name != "music_pause" { x += 44 }
        }
        musicButtons["music_pause"]?.position.x = musicButtons["music_play"]?.position.x ?? 0
        musicButtons["music_pause"]?.isHidden = true
        nowPlaying.fontSize = 20
        nowPlaying.horizontalAlignmentMode = .right
        nowPlaying.verticalAlignmentMode = .center
        nowPlaying.numberOfLines = 1
        nowPlaying.position = CGPoint(x: size.width - 20 - Router.shared.safeInset, y: size.height - 90)
        nowPlaying.zPosition = 21
        addChild(nowPlaying)
    }

    // MARK: input

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard introDone, showsMenu, let p = touches.first?.location(in: self) else { return }
        idle = 0
        let tapped = nodes(at: p).compactMap(\.name)
        if tapped.contains("profile") {
            Sounds.shared.play("menuhit")
            Router.shared.showBestPerformance(fromMenu: true)
            return
        }
        if tapped.contains("downloader") {
            Sounds.shared.play("menuhit")
            Router.shared.showDownloader()
            return
        }
        if let name = tapped.first(where: { $0.hasPrefix("music_") }) {
            let music = MusicPlayer.shared
            switch name {
            case "music_prev": music.previous()
            case "music_next": music.next()
            case "music_stop": music.stop(); music.userStopped = true
            default: music.togglePause()
            }
            return
        }
        if expanded, let index = buttons.firstIndex(where: { $0.contains(p) }), !logo.contains(p) {
            Sounds.shared.play("menuhit")
            switch (index, secondMenu) {
            case (0, false): secondMenu = true; applyTextures()
            case (0, true): Router.shared.showSongSelect()
            case (1, false): Router.shared.showSettings()
            case (1, true): Router.shared.alert(L10n.t("联机模式需要 v4rx.me 服务器授权 iOS 客户端才能开放，当前版本暂不支持。", "sorry bro, online multiplayer needs the v4rx.me to approve an ios client (which i dont plan on getting), so probably it wont ever be here"))
            case (2, false): exitApp()
            default: secondMenu = false; applyTextures()
            }
        } else if hypot(p.x - logo.position.x, p.y - logo.position.y) <= logo.size.width / 2 {
            Sounds.shared.play("menuhit")
            setExpanded(!expanded)
        }
    }

    // MARK: menu animation (timings and easings from MainScene.java)

    private static func expoOut(_ t: Float) -> Float { t >= 1 ? 1 : 1 - powf(2, -10 * t) }

    private static func elasticOut(_ t: Float) -> Float {
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        return powf(2, -10 * t) * sinf((t * 10 - 0.75) * (2 * .pi / 3)) + 1
    }

    private static func bounceOut(_ t: Float) -> Float {
        let n: Float = 7.5625, d: Float = 2.75
        if t < 1 / d { return n * t * t }
        if t < 2 / d { let u = t - 1.5 / d; return n * u * u + 0.75 }
        if t < 2.5 / d { let u = t - 2.25 / d; return n * u * u + 0.9375 }
        let u = t - 2.625 / d
        return n * u * u + 0.984375
    }

    private func setExpanded(_ on: Bool) {
        guard on != expanded else { return }
        expanded = on
        idle = 0
        logo.removeAction(forKey: "move")
        if on {
            let move = SKAction.moveTo(x: size.width / 3, duration: 0.3)
            move.timingFunction = Self.expoOut
            logo.run(move, withKey: "move")
            for button in buttons {
                button.removeAllActions()
                button.position.x = buttonX - 100
                button.alpha = 0
                let slide = SKAction.moveTo(x: buttonX, duration: 0.5)
                slide.timingFunction = Self.elasticOut
                let fade = SKAction.fadeAlpha(to: 0.9, duration: 0.5)
                fade.timingMode = .easeOut
                button.run(.group([slide, fade]))
            }
        } else {
            secondMenu = false
            applyTextures()
            let move = SKAction.moveTo(x: size.width / 2, duration: 1)
            move.timingFunction = Self.bounceOut
            logo.run(move, withKey: "move")
            for button in buttons {
                button.removeAllActions()
                let slide = SKAction.moveTo(x: buttonX - 50, duration: 1)
                slide.timingFunction = Self.expoOut
                let fade = SKAction.fadeOut(withDuration: 1)
                fade.timingFunction = Self.expoOut
                button.run(.group([slide, fade]))
            }
        }
    }

    override func update(_ currentTime: TimeInterval) {
        let dt = lastUpdate == 0 ? 0 : min(0.1, currentTime - lastUpdate)
        lastUpdate = currentTime
        if expanded {
            idle += dt
            if idle > 10 { setExpanded(false) }
        }
    }

    private func exitApp() {
        Sounds.shared.play("seeya")
        MusicPlayer.shared.halt()
        let cover = SKSpriteNode(color: .black, size: size)
        cover.position = CGPoint(x: size.width / 2, y: size.height / 2)
        cover.zPosition = 2000
        cover.alpha = 0
        addChild(cover)
        cover.run(.sequence([.fadeIn(withDuration: 1.2), .wait(forDuration: 0.6), .run { exit(0) }]))
    }
}
