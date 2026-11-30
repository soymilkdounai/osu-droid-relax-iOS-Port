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
        Sounds.shared.preload(["menuhit", "welcome", "welcome_piano", "seeya"])

        MusicPlayer.shared.onChange = { [weak self] in self?.musicChanged() }
        if playIntro {
            runIntro()
        } else {
            introDone = true
            startMusic()
        }
    }

    override func willMove(from view: SKView) {
        if MusicPlayer.shared.onChange != nil { MusicPlayer.shared.onChange = nil }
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
        welcome.position = CGPoint(x: size.width / 2, y: size.height / 2)
        welcome.alpha = 0
        welcome.setScale(ws * 1.25)
        welcome.yScale = ws * 0.1
        cover.addChild(welcome)
        Sounds.shared.play("welcome")
        welcome.run(.sequence([
            .group([.fadeIn(withDuration: 0.9),
                    .scaleX(to: ws, duration: 0.9), .scaleY(to: ws, duration: 0.9)]),
            .wait(forDuration: 1.7),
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
            music.onChange = { [weak self] in self?.musicChanged() }
            if music.set == nil, !music.userStopped { music.playRandom(avoiding: false) }
            self.musicChanged()
        }
    }

    private func musicChanged() {
        let music = MusicPlayer.shared
        if let set = music.set, let diff = music.diff {
            nowPlaying.text = "\(set.displayArtist()) - \(set.displayTitle())"
            setBackground(set.backgroundURL(diff))
            pulse(bpm: diff.bpm)
        } else {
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
        if let url, let image = UIImage(contentsOfFile: url.path) {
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
        let pulse = SKAction.sequence([.scale(to: 1.03, duration: beat * 0.1),
                                       .scale(to: 1.0, duration: beat * 0.9)])
        logo.run(.repeatForever(pulse), withKey: "pulse")
    }

    // MARK: layout helpers

    private var buttonX: CGFloat { size.width / 2 + 270 - size.width / 2.5 + 293 }

    private func applyTextures() {
        let names = secondMenu ? ["solo", "multi", "back"] : ["play", "options", "exit"]
        zip(buttons, names).forEach { $0.texture = Assets.texture($1) }
    }

    private func addDownloadTab() {
        let tab = SKShapeNode(rectOf: CGSize(width: 90, height: 280), cornerRadius: 14)
        tab.name = "downloader"
        tab.fillColor = UIColor(white: 0.1, alpha: 0.6)
        tab.strokeColor = UIColor(white: 1, alpha: 0.25)
        tab.position = CGPoint(x: size.width - 31, y: size.height / 2)
        tab.zPosition = 20
        let label = SKLabelNode(text: "\u{2913}  Download Beatmaps")
        label.fontName = "HelveticaNeue"
        label.fontSize = 24
        label.verticalAlignmentMode = .center
        label.zRotation = -.pi / 2
        label.position.x = -9
        tab.addChild(label)
        addChild(tab)
    }

    private func addMusicControls() {
        var x = size.width - 190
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
        nowPlaying.position = CGPoint(x: size.width - 20, y: size.height - 86)
        nowPlaying.zPosition = 20
        addChild(nowPlaying)
    }

    // MARK: input

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard introDone, showsMenu, let p = touches.first?.location(in: self) else { return }
        let tapped = nodes(at: p).compactMap(\.name)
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
            case (1, true): Router.shared.alert("Online multiplayer needs the v4rx.me server to approve an iOS client, so it isn't available yet.")
            case (2, false): exitApp()
            default: secondMenu = false; applyTextures()
            }
        } else if hypot(p.x - logo.position.x, p.y - logo.position.y) <= logo.size.width / 2 {
            Sounds.shared.play("menuhit")
            expanded.toggle()
            let move = SKAction.moveTo(x: expanded ? size.width / 3 : size.width / 2, duration: 0.3)
            move.timingMode = .easeOut
            logo.run(move)
            for button in buttons {
                button.removeAllActions()
                if expanded { button.position.x = buttonX - 100 }
                let slide = SKAction.moveTo(x: expanded ? buttonX : buttonX - 50, duration: expanded ? 0.5 : 0.3)
                slide.timingMode = .easeOut
                button.run(.group([slide, .fadeAlpha(to: expanded ? 0.9 : 0, duration: 0.3)]))
            }
            if !expanded { secondMenu = false; applyTextures() }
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
