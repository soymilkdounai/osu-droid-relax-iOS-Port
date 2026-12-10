import UIKit
import SpriteKit

/// Results screen laid out like the original ranking panel; every image comes from the active skin.
final class ResultsScene: SKScene {
    let data: ResultData

    init(size: CGSize, data: ResultData) {
        self.data = data
        super.init(size: size)
        scaleMode = .aspectFit
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func didMove(to view: SKView) {
        backgroundColor = .black
        Assets.beatmapFolder = Settings.shared.bool("beatmapSkin") ? data.map.folder : nil
        Sounds.shared.beatmapFolder = Assets.beatmapFolder

        if let url = BeatmapFiles.background(data.map.background, in: data.map.folder),
           let image = BeatmapFiles.image(at: url) {
            let bg = SKSpriteNode(texture: SKTexture(image: image))
            let s = max(size.width / image.size.width, size.height / image.size.height)
            bg.size = CGSize(width: image.size.width * s, height: image.size.height * s)
            bg.position = CGPoint(x: size.width / 2, y: size.height / 2)
            bg.alpha = 0.3
            bg.zPosition = -10
            addChild(bg)
        }

        let k = min(1, size.height / 640)   // keep the panel on screen on small windows
        let root = SKNode()
        root.setScale(k)
        root.position = CGPoint(x: 0, y: 0)
        addChild(root)

        let title = Assets.sprite("ranking-title")
        title.anchorPoint = CGPoint(x: 1, y: 1)
        title.position = CGPoint(x: size.width - 20, y: size.height - 8)
        title.setScale(k)
        addChild(title)

        let info = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
        info.text = "\(data.map.artistDisplay) - \(data.map.titleDisplay) [\(data.map.version)]"
        info.fontSize = 26 * k
        info.horizontalAlignmentMode = .left
        info.position = CGPoint(x: 20, y: size.height - 40 * k)
        addChild(info)
        let sub = SKLabelNode(fontNamed: "HelveticaNeue")
        sub.text = data.failed ? "Failed" : (data.mods.list.isEmpty ? "Played locally" : "Played with \(data.mods.list.map(\.acronym).joined(separator: " "))")
        sub.fontSize = 18 * k
        sub.horizontalAlignmentMode = .left
        sub.fontColor = UIColor(white: 1, alpha: 0.7)
        sub.position = CGPoint(x: 20, y: size.height - 64 * k)
        addChild(sub)

        // Panel on the left
        let panel = Assets.sprite("ranking-panel")
        panel.anchorPoint = CGPoint(x: 0, y: 0.5)
        let panelScale = min(1, (size.height - 130 * k) / panel.size.height)
        panel.setScale(panelScale)
        panel.position = CGPoint(x: 30, y: size.height / 2 - 10)
        panel.alpha = 0
        addChild(panel)
        panel.run(.fadeAlpha(to: 0.9, duration: 0.4))

        let pw = panel.size.width * panelScale, ph = panel.size.height * panelScale
        let left = panel.position.x, top = panel.position.y + ph / 2

        // Score
        let scoreDigits = Assets.number(String(format: "%08d", data.score), prefix: Skin.config.scorePrefix,
                                        scale: 1.0 * panelScale, align: .left)
        scoreDigits.position = CGPoint(x: left + pw * 0.2, y: top - ph * 0.12)
        scoreDigits.zPosition = 2
        addChild(scoreDigits)

        // Hit counts, laid out in the two panel columns
        let cells: [(String, Int, CGFloat, CGFloat)] = [
            ("hit300", data.n300, 0.22, 0.33), ("hit100", data.n100, 0.22, 0.46), ("hit50", data.n50, 0.22, 0.59),
            ("hit0", data.misses, 0.62, 0.59)]
        for (i, cell) in cells.enumerated() {
            let (name, count, fx, fy) = cell
            let icon = Assets.sprite(name)
            icon.setScale(panelScale * 0.8)
            icon.position = CGPoint(x: left + pw * fx, y: top - ph * fy)
            icon.zPosition = 2
            icon.alpha = 0
            addChild(icon)
            let number = Assets.number("\(count)x", prefix: Skin.config.scorePrefix, scale: 0.7 * panelScale, align: .left)
            number.position = CGPoint(x: icon.position.x + icon.size.width / 2 + 10, y: icon.position.y)
            number.zPosition = 2
            number.alpha = 0
            addChild(number)
            let delay = 0.5 + Double(i) * 0.15
            icon.run(.sequence([.wait(forDuration: delay), .fadeIn(withDuration: 0.2)]))
            number.run(.sequence([.wait(forDuration: delay), .fadeIn(withDuration: 0.2)]))
        }

        // Combo and accuracy along the bottom of the panel
        let combo = Assets.number("\(data.maxCombo)x", prefix: Skin.config.scorePrefix, scale: 0.9 * panelScale, align: .left)
        combo.position = CGPoint(x: left + pw * 0.08, y: top - ph * 0.78)
        combo.zPosition = 2
        addChild(combo)
        let comboLabel = Assets.sprite("ranking-maxcombo")
        comboLabel.anchorPoint = CGPoint(x: 0, y: 0.5)
        comboLabel.setScale(panelScale)
        comboLabel.position = CGPoint(x: left + pw * 0.08, y: top - ph * 0.7)
        comboLabel.zPosition = 2
        addChild(comboLabel)
        let acc = Assets.number(String(format: "%.2f%%", data.accuracy * 100), prefix: Skin.config.scorePrefix,
                                scale: 0.9 * panelScale, align: .left)
        acc.position = CGPoint(x: left + pw * 0.5, y: top - ph * 0.78)
        acc.zPosition = 2
        addChild(acc)
        let accLabel = Assets.sprite("ranking-accuracy")
        accLabel.anchorPoint = CGPoint(x: 0, y: 0.5)
        accLabel.setScale(panelScale)
        accLabel.position = CGPoint(x: left + pw * 0.5, y: top - ph * 0.7)
        accLabel.zPosition = 2
        addChild(accLabel)

        if data.fullCombo && !data.failed {
            let perfect = Assets.sprite("ranking-perfect")
            perfect.setScale(panelScale)
            perfect.position = CGPoint(x: left + pw / 2, y: top - ph * 0.93)
            perfect.zPosition = 2
            addChild(perfect)
        }

        // Rank letter on the right
        let rank = Assets.sprite("ranking-\(data.failed ? "D" : data.mark)")
        let rs = min(1, (size.height * 0.55) / max(1, rank.size.height))
        rank.setScale(rs * 1.6)
        rank.alpha = 0
        rank.position = CGPoint(x: size.width - 40 - rank.size.width * rs / 2 * 1.0, y: size.height * 0.62)
        rank.zPosition = 3
        addChild(rank)
        rank.run(.sequence([.wait(forDuration: 0.9),
                            .group([.fadeIn(withDuration: 0.35), .scale(to: rs, duration: 0.35)])]))

        if data.newBest {
            let best = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
            best.text = "NEW BEST"
            best.fontSize = 26 * k
            best.fontColor = UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1)
            best.position = CGPoint(x: size.width - 40 - rank.size.width * rs / 2, y: size.height * 0.62 - rank.size.height * rs / 2 - 30)
            best.zPosition = 3
            best.alpha = 0
            addChild(best)
            best.run(.sequence([.wait(forDuration: 1.3), .fadeIn(withDuration: 0.3)]))
        }

        // Mods row
        for (i, mod) in data.mods.list.enumerated() {
            let icon = Assets.sprite(mod.icon)
            icon.setScale(0.6 * k)
            icon.position = CGPoint(x: size.width - 60 - CGFloat(i) * 46 * k, y: 60 * k)
            icon.zPosition = 3
            addChild(icon)
        }

        // Buttons
        var x = size.width - 20
        for name in ["ranking-back", "ranking-retry"] {
            let button = Assets.sprite(name)
            button.name = name
            button.anchorPoint = CGPoint(x: 1, y: 0)
            button.setScale(0.7 * k)
            button.position = CGPoint(x: x, y: 8)
            button.zPosition = 4
            addChild(button)
            x -= button.size.width + 12
        }

        if data.failed { Sounds.shared.play("failsound") } else if data.mark != "D" { Sounds.shared.play("applause") }
    }

    override func willMove(from view: SKView) {
        // The applause / fail sample is long; without this it keeps playing over song select or the next play.
        Sounds.shared.stop(["applause", "failsound"])
        Assets.beatmapFolder = nil
        Sounds.shared.beatmapFolder = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let p = touches.first?.location(in: self) else { return }
        let names = nodes(at: p).compactMap(\.name)
        if names.contains("ranking-retry") { Router.shared.play(map: data.map, mods: data.mods) }
        else if names.contains("ranking-back") { Router.shared.showSongSelect() }
    }
}
