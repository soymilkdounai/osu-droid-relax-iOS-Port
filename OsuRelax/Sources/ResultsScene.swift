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

        let leftMargin: CGFloat = 24
        let info = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
        info.text = "\(data.map.artistDisplay) - \(data.map.titleDisplay) [\(data.map.version)]"
        info.fontSize = 25 * k
        info.horizontalAlignmentMode = .left
        info.position = CGPoint(x: leftMargin, y: size.height - 32 * k)
        addChild(info)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let playedAt = formatter.string(from: Date(timeIntervalSince1970: data.date ?? Date().timeIntervalSince1970))

        let playerMeta = SKLabelNode(fontNamed: "HelveticaNeue-Medium")
        playerMeta.text = "Played by \(Profile.name)  •  \(playedAt)"
        playerMeta.fontSize = 17 * k
        playerMeta.horizontalAlignmentMode = .left
        playerMeta.fontColor = UIColor(red: 0.84, green: 0.92, blue: 1.0, alpha: 0.92)
        playerMeta.position = CGPoint(x: leftMargin, y: size.height - 56 * k)
        addChild(playerMeta)

        let modsText = data.mods.list.isEmpty ? "No Mod" : data.mods.summaryText
        let sub = SKLabelNode(fontNamed: "HelveticaNeue")
        if data.failed {
            sub.text = "Failed"
        } else if data.isReplay {
            sub.text = "Replay  •  \(modsText)"
        } else if data.isHistorical {
            sub.text = "Local Record  •  \(modsText)"
        } else {
            sub.text = data.mods.list.isEmpty ? "Played locally" : "Played with \(modsText)"
        }
        sub.fontSize = 16 * k
        sub.horizontalAlignmentMode = .left
        sub.fontColor = UIColor(white: 1, alpha: 0.68)
        sub.position = CGPoint(x: leftMargin, y: size.height - 78 * k)
        addChild(sub)

        // Panel on the left
        let panel = Assets.sprite("ranking-panel")
        panel.anchorPoint = CGPoint(x: 0, y: 0.5)
        let panelScale = min(1, (size.height - 145 * k) / panel.size.height)
        panel.setScale(panelScale)
        panel.position = CGPoint(x: 30, y: size.height / 2 - 14 * k)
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
            let delay = data.isHistorical ? 0.05 : (0.5 + Double(i) * 0.15)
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
        let rs = min(1, (size.height * 0.50) / max(1, rank.size.height))
        rank.setScale(data.isHistorical ? rs : rs * 1.6)
        rank.alpha = 0
        rank.position = CGPoint(x: size.width - 40 - rank.size.width * rs / 2 * 1.0, y: size.height * 0.65)
        rank.zPosition = 3
        addChild(rank)
        if data.isHistorical {
            rank.run(.fadeIn(withDuration: 0.25))
        } else {
            rank.run(.sequence([.wait(forDuration: 0.9),
                                .group([.fadeIn(withDuration: 0.35), .scale(to: rs, duration: 0.35)])]))
        }

        // PP & If-FC card below the rank letter
        let mapKey = "\(data.map.folder.lastPathComponent)/\(data.map.url.lastPathComponent)"
        let stars = data.stars ?? Profile.resolvedStars(forMapKey: mapKey) ?? droidStarRating(for: data.map) ?? 3
        let actualPP = data.failed ? 0 : (data.pp ?? Profile.performance(stars: stars, accuracy: data.accuracy,
                                                                         misses: data.misses, mods: data.mods))
        let fcPP = data.fcPP ?? Profile.fcPerformance(stars: stars, n300: data.n300, n100: data.n100,
                                                      n50: data.n50, misses: data.misses,
                                                      accuracy: data.accuracy, mods: data.mods)
        let ssPP = Profile.ssPerformance(stars: stars, mods: data.mods)

        let rightSpace = max(240 * k, size.width - (left + pw) - 36)
        let cardW = min(340 * k, rightSpace)
        let cardH = 74 * k
        let cardCenterX = min(size.width - 20 - cardW / 2, max(left + pw + 16 + cardW / 2, rank.position.x))
        let cardCenterY = 160 * k

        let ppCard = SKShapeNode(rectOf: CGSize(width: cardW, height: cardH), cornerRadius: 12 * k)
        ppCard.fillColor = UIColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 0.82)
        ppCard.strokeColor = UIColor(red: 0.45, green: 0.82, blue: 1.0, alpha: 0.45)
        ppCard.lineWidth = 1.5
        ppCard.position = CGPoint(x: cardCenterX, y: cardCenterY)
        ppCard.zPosition = 3
        ppCard.alpha = 0
        addChild(ppCard)

        let mainPP = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
        if data.failed {
            mainPP.text = "0.0 pp (Failed)"
            mainPP.fontColor = UIColor(red: 1.0, green: 0.45, blue: 0.45, alpha: 1)
        } else if data.mods.has(.auto) {
            mainPP.text = String(format: "%.1f pp (Auto)", actualPP)
            mainPP.fontColor = UIColor(white: 0.85, alpha: 1)
        } else if data.isReplay {
            mainPP.text = String(format: "%.1f pp (Replay)", actualPP)
            mainPP.fontColor = UIColor(red: 0.65, green: 0.90, blue: 1.0, alpha: 1)
        } else if let bp = data.bpRank {
            mainPP.text = String(format: "%.1f pp  •  #%d BP", actualPP, bp)
            mainPP.fontColor = UIColor(red: 0.45, green: 0.88, blue: 1.0, alpha: 1)
        } else {
            mainPP.text = String(format: "%.1f pp", actualPP)
            mainPP.fontColor = UIColor(red: 0.45, green: 0.88, blue: 1.0, alpha: 1)
        }
        mainPP.fontSize = 23 * k
        mainPP.verticalAlignmentMode = .center
        mainPP.position = CGPoint(x: 0, y: 14 * k)
        ppCard.addChild(mainPP)

        let subPP = SKLabelNode(fontNamed: "HelveticaNeue-Medium")
        if data.failed || data.misses > 0 {
            subPP.text = String(format: "If FC: %.1f pp  •  %.2f★", fcPP, stars)
        } else if !data.fullCombo {
            subPP.text = String(format: "If FC: %.1f pp  •  SS: %.1f pp", fcPP, ssPP)
        } else if data.accuracy < 0.9999 {
            subPP.text = String(format: "FC  •  SS: %.1f pp  •  %.2f★", ssPP, stars)
        } else {
            subPP.text = String(format: "Perfect SS  •  %.2f★", stars)
        }
        subPP.fontSize = 15 * k
        subPP.fontColor = UIColor(white: 1, alpha: 0.78)
        subPP.verticalAlignmentMode = .center
        subPP.position = CGPoint(x: 0, y: -16 * k)
        ppCard.addChild(subPP)
        ppCard.run(.sequence([.wait(forDuration: data.isHistorical ? 0.1 : 1.0), .fadeIn(withDuration: 0.3)]))

        if data.newBest && !data.isReplay && !data.isHistorical {
            let best = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
            best.text = "NEW BEST"
            best.fontSize = 24 * k
            best.fontColor = UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1)
            let rankBottom = rank.position.y - rank.size.height * rs / 2
            best.position = CGPoint(x: cardCenterX, y: max(cardCenterY + cardH / 2 + 18 * k, rankBottom - 26 * k))
            best.zPosition = 3
            best.alpha = 0
            addChild(best)
            best.run(.sequence([.wait(forDuration: 1.25), .fadeIn(withDuration: 0.3)]))
        }

        // Mods row cleanly seated between bottom buttons and PP card (with crisp acronym badges for new mods)
        for (i, mod) in data.mods.list.enumerated() {
            let pos = CGPoint(x: size.width - 48 - CGFloat(i) * 44 * k, y: 100 * k)
            if Assets.exists(mod.icon) {
                let icon = Assets.sprite(mod.icon)
                icon.setScale(0.55 * k)
                icon.position = pos
                icon.zPosition = 3
                addChild(icon)
            } else {
                let accent = mod.category.accentColor
                let badge = SKShapeNode(rectOf: CGSize(width: 36 * k, height: 30 * k), cornerRadius: 7 * k)
                badge.fillColor = accent.withAlphaComponent(0.28)
                badge.strokeColor = accent.withAlphaComponent(0.88)
                badge.lineWidth = 1.4
                badge.position = pos
                badge.zPosition = 3
                let lbl = SKLabelNode(fontNamed: "HelveticaNeue-Heavy")
                lbl.text = mod.acronym
                lbl.fontSize = 14 * k
                lbl.fontColor = .white
                lbl.verticalAlignmentMode = .center
                badge.addChild(lbl)
                addChild(badge)
            }
        }

        // Buttons: back, retry, and replay (when replay file exists)
        let hasReplay = ReplayStore.exists(data.replayFile)
        var buttonNames = ["ranking-back", "ranking-retry"]
        if hasReplay { buttonNames.append("ranking-replay") }

        var x = size.width - 20
        for name in buttonNames {
            let button = Assets.sprite(name)
            if button.size.width < 8 || button.size.height < 8 {
                let pill = SKShapeNode(rect: CGRect(x: -130 * k, y: 0, width: 130 * k, height: 52 * k), cornerRadius: 10 * k)
                pill.name = name
                pill.fillColor = UIColor(red: 0.16, green: 0.45, blue: 0.78, alpha: 0.9)
                pill.strokeColor = UIColor(white: 1, alpha: 0.45)
                pill.position = CGPoint(x: x, y: 12)
                pill.zPosition = 4
                let lbl = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
                lbl.name = name
                lbl.text = name == "ranking-replay" ? "▶ Replay" : name.replacingOccurrences(of: "ranking-", with: "").capitalized
                lbl.fontSize = 20 * k
                lbl.verticalAlignmentMode = .center
                lbl.position = CGPoint(x: -65 * k, y: 26 * k)
                pill.addChild(lbl)
                addChild(pill)
                x -= 142 * k
            } else {
                button.name = name
                button.anchorPoint = CGPoint(x: 1, y: 0)
                button.setScale(0.68 * k)
                button.position = CGPoint(x: x, y: 8)
                button.zPosition = 4
                addChild(button)
                x -= button.frame.width + 12 * k
            }
        }

        if !data.isHistorical {
            if data.failed { Sounds.shared.play("failsound") }
            else if data.mark != "D" { Sounds.shared.play("applause") }
        }
    }

    override func willMove(from view: SKView) {
        Assets.beatmapFolder = nil
        Sounds.shared.beatmapFolder = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let p = touches.first?.location(in: self) else { return }
        let names = nodes(at: p).compactMap(\.name)
        if names.contains("ranking-replay") {
            Sounds.shared.play("menuhit")
            if let replay = ReplayStore.load(data.replayFile) {
                Router.shared.playReplay(map: data.map, mods: data.mods, replay: replay,
                                         replayFile: data.replayFile, returnToMenu: data.returnToMenu)
            } else {
                Router.shared.alert("Replay file could not be loaded.")
            }
        } else if names.contains("ranking-retry") {
            Sounds.shared.play("menuhit")
            Router.shared.play(map: data.map, mods: data.mods)
        } else if names.contains("ranking-back") {
            Sounds.shared.play("menuclick")
            if data.returnToMenu { Router.shared.showMenu() } else { Router.shared.showSongSelect() }
        }
    }
}
