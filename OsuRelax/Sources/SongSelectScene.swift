import UIKit
import SpriteKit
import UniformTypeIdentifiers

/// Beatmap selection drawn like the Android song menu. Every image comes from the active skin.
final class SongSelectScene: SKScene, UIDocumentPickerDelegate {
    private enum Row {
        case set(SetInfo)
        case diff(SetInfo, DiffInfo)
    }

    // Data
    private var visible: [SetInfo] = []
    private var rows: [Row] = []
    private var selectedSet: SetInfo?
    private var selectedDiff: DiffInfo?
    private var currentScores: [ScoreRecord] = []
    private var query = ""

    // Layout
    private var itemW: CGFloat { size.width * 0.60 }
    private var itemH: CGFloat { itemW * 127 / 724 }
    private var pitch: CGFloat { itemH * 0.94 }
    private var scroll: CGFloat = 0
    private var scrollTarget: CGFloat?
    private var velocity: CGFloat = 0
    private var lastTime: TimeInterval = 0

    // Left Score/Replay List Layout & Scroll
    private let scoreCrop = SKCropNode()
    private let scoreContainer = SKNode()
    private var scoreAreaRect: CGRect = .zero
    private var scoreScroll: CGFloat = 0
    private var scoreVelocity: CGFloat = 0
    private var scoreMaxScroll: CGFloat = 0

    // Nodes
    private let list = SKNode()
    private var rowNodes: [Int: SKNode] = [:]
    private var background = SKSpriteNode()
    private var shownBackground: String?
    private let infoLabels = (0..<5).map { _ in SKLabelNode(fontNamed: "HelveticaNeue") }
    private let modsLabel = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
    private let profileNode = SKNode()
    private var profileOriginX: CGFloat = 0
    private let searchLabel = SKLabelNode(fontNamed: "HelveticaNeue")
    private var favouriteIcon = SKSpriteNode()

    // Touch
    private var touchStart: CGPoint?
    private var lastTouch: CGPoint = .zero
    private var lastTouchTime: TimeInterval = 0
    private var dragging = false
    private var startedOnList = false
    private var startedOnScores = false

    private let sorts: [(String, String)] = [("title", "Title"), ("artist", "Artist"), ("creator", "Mapper"),
                                             ("date", "Date added"), ("difficulty", "Difficulty"),
                                             ("bpm", "BPM"), ("length", "Length")]

    // MARK: setup

    override func didMove(to view: SKView) {
        guard children.isEmpty else { return }
        scaleMode = .aspectFit
        backgroundColor = .black

        background = Assets.sprite(Assets.hasCustom("songselect-background") ? "songselect-background" : "menu-background")
        fit(background)
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        background.zPosition = -20
        addChild(background)
        let dim = SKSpriteNode(color: UIColor(white: 0, alpha: 0.35), size: size)
        dim.position = CGPoint(x: size.width / 2, y: size.height / 2)
        dim.zPosition = -10
        addChild(dim)

        list.zPosition = 5
        addChild(list)
        buildHeader()
        buildBottom()
        buildLeftScoresArea()
        buildToolbar()

        MusicPlayer.shared.songSelectActive = true
        MusicPlayer.shared.listen(self) { [weak self] in self?.musicChanged() }
        Library.ensureLoaded { [weak self] in self?.loaded() }
        observer = NotificationCenter.default.addObserver(forName: .libraryChanged, object: nil, queue: .main) { [weak self] _ in
            // Several notifications can arrive for one download; rescan once shortly after the last.
            self?.removeAction(forKey: "rescan")
            self?.run(.sequence([.wait(forDuration: 0.6), .run {
                Library.reload { self?.loaded() }
            }]), withKey: "rescan")
        }
    }

    private var observer: NSObjectProtocol?

    override func willMove(from view: SKView) {
        MusicPlayer.shared.stopListening(self)
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func fit(_ sprite: SKSpriteNode) {
        guard let t = sprite.texture else { return }
        let s = max(size.width / t.size().width, size.height / t.size().height)
        sprite.size = CGSize(width: t.size().width * s, height: t.size().height * s)
    }

    private func buildHeader() {
        let top = Assets.sprite("songselect-top")
        let k = size.width / max(1, top.size.width)
        top.size = CGSize(width: size.width, height: top.size.height * k)
        top.anchorPoint = CGPoint(x: 0.5, y: 1)
        top.position = CGPoint(x: size.width / 2, y: size.height)
        top.zPosition = 20
        addChild(top)

        let home = SKSpriteNode(texture: Self.symbol("house.fill"), size: CGSize(width: 40, height: 40))
        home.name = "home"
        home.position = CGPoint(x: 38, y: size.height - 42)
        home.zPosition = 25
        addChild(home)

        for (i, label) in infoLabels.enumerated() {
            label.horizontalAlignmentMode = .left
            label.verticalAlignmentMode = .center
            label.fontSize = i == 0 ? 25 : 21
            label.fontColor = .white
            label.position = CGPoint(x: 74, y: size.height - 30 - CGFloat(i) * 30 + (i == 0 ? 0 : -2))
            label.zPosition = 25
            addChild(label)
        }
    }

    private func buildBottom() {
        let k = size.width / 1280
        let back = Assets.sprite("menu-back")
        back.name = "back"
        back.anchorPoint = .zero
        back.setScale(k * 1.1)
        back.position = .zero
        back.zPosition = 30
        addChild(back)

        var x = back.frame.width + 8 * k
        for (name, over) in [("selection-mods", "selection-mods-over"), ("selection-options", "selection-options-over"),
                             ("selection-random", "selection-random-over")] {
            let button = Assets.sprite(name)
            button.name = name
            button.userData = ["over": over, "normal": name]
            button.anchorPoint = .zero
            button.setScale(k * 1.5)
            button.position = CGPoint(x: x, y: 0)
            button.zPosition = 30
            addChild(button)
            x += button.frame.width + 2 * k
        }
        modsLabel.fontSize = 16
        modsLabel.fontColor = UIColor(red: 1, green: 0.6, blue: 0.85, alpha: 1)
        modsLabel.horizontalAlignmentMode = .left
        modsLabel.position = CGPoint(x: back.frame.width + 8 * k, y: 114 * k)
        modsLabel.zPosition = 30
        addChild(modsLabel)

        profileOriginX = x + 14 * k
        profileNode.position = CGPoint(x: profileOriginX, y: 4)
        profileNode.zPosition = 30
        addChild(profileNode)
        buildProfileCard()
        updateModsLabel()
    }

    /// Profile card seated in the bottom bar (to the right of Random); tap to open the BP list.
    private func buildProfileCard() {
        profileNode.removeAllChildren()
        let k = size.width / 1280
        let stats = Profile.stats()
        let rightLimit = size.width - 14 - Router.shared.safeInset
        let width = min(410 * k, max(260, rightLimit - profileOriginX))
        let height: CGFloat = min(108 * k, 114)

        let panel = SKShapeNode(rect: CGRect(x: 0, y: 0, width: width, height: height), cornerRadius: 8)
        panel.fillColor = UIColor(red: 0.06, green: 0.08, blue: 0.13, alpha: 0.86)
        panel.strokeColor = UIColor(white: 1, alpha: 0.22)
        panel.lineWidth = 1.2
        panel.name = "profile"
        profileNode.addChild(panel)

        let iconSize = height - 18
        let texture: SKTexture
        if let image = Profile.icon {
            texture = SKTexture(image: image)
        } else {
            let config = UIImage.SymbolConfiguration(pointSize: 72, weight: .regular)
            let symbol = UIImage(systemName: "person.crop.square.fill", withConfiguration: config)?
                .withTintColor(UIColor(white: 0.85, alpha: 1), renderingMode: .alwaysOriginal) ?? UIImage()
            texture = SKTexture(image: symbol)
        }
        let icon = SKSpriteNode(texture: texture, size: CGSize(width: iconSize, height: iconSize))
        icon.position = CGPoint(x: 9 + iconSize / 2, y: height / 2)
        icon.name = "profile"
        panel.addChild(icon)

        let textX = iconSize + 20
        func makeLabel(_ text: String, fontSize: CGFloat, y: CGFloat, bold: Bool = false, color: UIColor = .white) {
            let l = SKLabelNode(fontNamed: bold ? "HelveticaNeue-Bold" : "HelveticaNeue")
            l.text = text
            l.fontSize = fontSize
            l.fontColor = color
            l.horizontalAlignmentMode = .left
            l.verticalAlignmentMode = .center
            l.position = CGPoint(x: textX, y: y)
            l.name = "profile"
            panel.addChild(l)
        }

        makeLabel(String(Profile.name.prefix(16)), fontSize: 22, y: height * 0.76, bold: true)
        makeLabel(String(format: "Performance: %.1fpp", stats.pp), fontSize: 16, y: height * 0.48,
                  color: UIColor(red: 1.0, green: 0.84, blue: 0.38, alpha: 1))
        makeLabel(String(format: "Accuracy: %.2f%%", stats.accuracy * 100), fontSize: 16, y: height * 0.22,
                  color: UIColor(white: 1, alpha: 0.82))

        let bpTag = SKShapeNode(rectOf: CGSize(width: 52, height: 24), cornerRadius: 6)
        bpTag.fillColor = UIColor(red: 0.20, green: 0.55, blue: 0.90, alpha: 0.5)
        bpTag.strokeColor = UIColor(red: 0.45, green: 0.82, blue: 1.0, alpha: 0.65)
        bpTag.position = CGPoint(x: width - 36, y: height * 0.76)
        bpTag.name = "profile"
        let bpText = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
        bpText.text = "BP ›"
        bpText.fontSize = 14
        bpText.fontColor = UIColor(red: 0.75, green: 0.94, blue: 1.0, alpha: 1)
        bpText.verticalAlignmentMode = .center
        bpText.name = "profile"
        bpTag.addChild(bpText)
        panel.addChild(bpTag)
    }

    /// Left-middle scrollable local scores / replays list (below beatmap header, above bottom bar).
    private func buildLeftScoresArea() {
        let k = size.width / 1280
        let leftX = 14 + Router.shared.safeInset * 0.5
        let maxRight = size.width * 0.360
        let width = min(460, max(280, maxRight - leftX))
        let topY = size.height - 172
        let bottomY = max(136 * k, modsLabel.position.y + 22)
        let height = max(150, topY - bottomY)
        scoreAreaRect = CGRect(x: leftX, y: bottomY, width: width, height: height)

        let mask = SKSpriteNode(color: .white, size: scoreAreaRect.size)
        mask.anchorPoint = .zero
        mask.position = scoreAreaRect.origin
        scoreCrop.maskNode = mask
        scoreCrop.zPosition = 18
        scoreCrop.addChild(scoreContainer)
        addChild(scoreCrop)
    }

    private func buildToolbar() {
        let items: [(String, String)] = [("magnifyingglass", "search"), ("arrow.up.arrow.down", "sort"),
                                         (Settings.shared.bool("favoritesOnly") ? "star.fill" : "star", "favourites"),
                                         ("square.and.arrow.down", "import"), ("icloud.and.arrow.down", "download"),
                                         ("gearshape", "settings")]
        var x = size.width - 34
        for (symbol, name) in items.reversed() {
            let icon = SKSpriteNode(texture: Self.symbol(symbol), size: CGSize(width: 30, height: 30))
            icon.name = name
            icon.position = CGPoint(x: x, y: size.height - 26)
            icon.zPosition = 25
            addChild(icon)
            if name == "favourites" { favouriteIcon = icon }
            x -= 50
        }
        searchLabel.fontSize = 17
        searchLabel.horizontalAlignmentMode = .right
        searchLabel.position = CGPoint(x: size.width - 20, y: size.height - 62)
        searchLabel.zPosition = 25
        addChild(searchLabel)
    }

    private static func symbol(_ name: String) -> SKTexture {
        let config = UIImage.SymbolConfiguration(pointSize: 40, weight: .semibold)
        let image = UIImage(systemName: name, withConfiguration: config)?.withTintColor(.white, renderingMode: .alwaysOriginal)
        let size = image?.size ?? CGSize(width: 40, height: 40)
        let rendered = UIGraphicsImageRenderer(size: size).image { _ in image?.draw(at: .zero) }
        return SKTexture(image: rendered)
    }

    // MARK: data

    private func loaded() {
        let music = MusicPlayer.shared
        let folder = music.set?.folder ?? UserDefaults.standard.string(forKey: "lastSet")
        music.restore()
        reload()
        buildProfileCard()
        if let folder, let set = Library.sets.first(where: { $0.folder == folder }) {
            let name = music.diff?.file ?? UserDefaults.standard.string(forKey: "lastDiff")
            select(set, set.diffs.first { $0.file == name } ?? set.diffs.first, playMusic: music.set == nil, jump: true)
        } else if let first = visible.first {
            select(first, first.diffs.first, playMusic: true, jump: true)
        } else {
            infoLabels[0].text = "No beatmaps yet"
            infoLabels[1].text = "Use Import or Download to add some."
        }
    }

    private func reload() {
        let favourites = Settings.shared.bool("favoritesOnly")
        let words = query.lowercased().split(separator: " ").map(String.init)
        var found = Library.sets.filter { set in
            if favourites && !set.isFavorite { return false }
            if words.isEmpty { return true }
            let hay = ([set.title, set.artist, set.titleUnicode, set.artistUnicode, set.creator, set.tags]
                       + set.diffs.map(\.version)).joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
        switch Settings.shared.string("sortKey") {
        case "artist": found.sort { $0.displayArtist().localizedCaseInsensitiveCompare($1.displayArtist()) == .orderedAscending }
        case "creator": found.sort { $0.creator.localizedCaseInsensitiveCompare($1.creator) == .orderedAscending }
        case "date": found.sort { $0.added > $1.added }
        case "difficulty": found.sort { $0.maxStars < $1.maxStars }
        case "bpm": found.sort { ($0.diffs.first?.bpm ?? 0) < ($1.diffs.first?.bpm ?? 0) }
        case "length": found.sort { ($0.diffs.first?.length ?? 0) < ($1.diffs.first?.length ?? 0) }
        default: found.sort { $0.displayTitle().localizedCaseInsensitiveCompare($1.displayTitle()) == .orderedAscending }
        }
        visible = found
        searchLabel.text = query.isEmpty ? "" : "Search: \(query)"
        rebuildRows()
    }

    private func rebuildRows() {
        rows = []
        for set in visible {
            rows.append(.set(set))
            if set.folder == selectedSet?.folder {
                set.diffs.sorted { $0.shown < $1.shown }.forEach { rows.append(.diff(set, $0)) }
            }
        }
        rowNodes.values.forEach { $0.removeFromParent() }
        rowNodes.removeAll()
        clampScroll()
    }

    private func rowIndex(of diff: DiffInfo?, in set: SetInfo) -> Int? {
        rows.firstIndex {
            switch $0 {
            case let .diff(s, d): return s.folder == set.folder && d.file == diff?.file
            case let .set(s): return diff == nil && s.folder == set.folder
            }
        }
    }

    // MARK: selection

    private func select(_ set: SetInfo, _ diff: DiffInfo?, playMusic: Bool = true, jump: Bool = false) {
        selectedSet = set
        selectedDiff = diff
        UserDefaults.standard.set(set.folder, forKey: "lastSet")
        UserDefaults.standard.set(diff?.file, forKey: "lastDiff")
        if playMusic, let diff { MusicPlayer.shared.play(set: set, diff: diff) }
        rebuildRows()
        updateInfo()
        setBackground(diff.flatMap { set.backgroundURL($0) })
        if let index = rowIndex(of: diff, in: set) ?? rowIndex(of: nil, in: set) {
            if jump { scroll = CGFloat(index) * pitch } else { scrollTarget = CGFloat(index) * pitch }
        }
    }

    private func musicChanged() {
        let music = MusicPlayer.shared
        guard let set = music.set, set.folder != selectedSet?.folder,
              let current = Library.sets.first(where: { $0.folder == set.folder }) else { return }
        select(current, music.diff.flatMap { d in current.diffs.first { $0.file == d.file } } ?? current.diffs.first,
               playMusic: false)
    }

    private func setBackground(_ url: URL?) {
        let key = url?.path ?? ""
        guard key != shownBackground else { return }
        shownBackground = key
        let next: SKSpriteNode
        if let url, let image = BeatmapFiles.image(at: url) {
            next = SKSpriteNode(texture: SKTexture(image: image))
        } else {
            next = Assets.sprite(Assets.hasCustom("songselect-background") ? "songselect-background" : "menu-background")
        }
        fit(next)
        next.position = CGPoint(x: size.width / 2, y: size.height / 2)
        next.zPosition = -19
        next.alpha = 0
        addChild(next)
        let old = background
        background = next
        next.run(.sequence([.fadeIn(withDuration: 0.45), .run { old.removeFromParent(); next.zPosition = -20 }]))
    }

    private func updateInfo() {
        guard let set = selectedSet else { return }
        guard let d = selectedDiff else { return }
        let mods = Mods.saved
        let preview = Difficulty(map: Beatmap.stub(cs: d.cs, ar: d.ar, od: d.od, hp: d.hp), mods: mods)
        let rate = mods.rate
        let length = Int(d.length / rate / 1000)
        let combo = d.circles + d.sliders + d.spinners
        let ssPP = Profile.ssPerformance(stars: d.stars ?? d.shown, mods: mods)
        infoLabels[0].text = "\(set.displayArtist()) - \(set.displayTitle()) [\(d.version)]"
        infoLabels[1].text = "Beatmap by \(set.creator)"
        infoLabels[2].text = String(format: "Length: %02d:%02d  BPM: %.0f  Objects: %d  SS: %.0fpp",
                                    length / 60, length % 60, d.bpm * rate, combo, ssPP)
        infoLabels[3].text = "Circles: \(d.circles)  Sliders: \(d.sliders)  Spinners: \(d.spinners)"
        infoLabels[4].text = String(format: "AR: %.1f  OD: %.1f  CS: %.1f  HP: %.1f  Stars: %@%.2f",
                                    preview.ar, preview.od, preview.cs, preview.hp, d.estimated ? "~" : "", d.shown)
        updateScores()
    }

    private func updateScores() {
        scoreContainer.removeAllChildren()
        scoreScroll = 0
        scoreVelocity = 0
        scoreContainer.position = .zero
        guard let set = selectedSet, let d = selectedDiff else {
            currentScores = []
            scoreMaxScroll = 0
            return
        }
        currentScores = ScoreStore.scoresByPP(for: "\(set.folder)/\(d.file)")
        let w = scoreAreaRect.width
        let topY = scoreAreaRect.maxY

        if currentScores.isEmpty {
            scoreMaxScroll = 0
            let boxH: CGFloat = 76
            let card = SKShapeNode(rect: CGRect(x: scoreAreaRect.minX, y: topY - boxH, width: w, height: boxH), cornerRadius: 8)
            card.fillColor = UIColor(red: 0.06, green: 0.08, blue: 0.13, alpha: 0.72)
            card.strokeColor = UIColor(white: 1, alpha: 0.14)
            let line1 = SKLabelNode(fontNamed: "HelveticaNeue-Medium")
            line1.text = "No local scores yet"
            line1.fontSize = 17
            line1.fontColor = UIColor(white: 1, alpha: 0.78)
            line1.verticalAlignmentMode = .center
            line1.position = CGPoint(x: scoreAreaRect.midX, y: topY - 28)
            let line2 = SKLabelNode(fontNamed: "HelveticaNeue")
            line2.text = "Finish a play to view results & replays here"
            line2.fontSize = 13
            line2.fontColor = UIColor(white: 1, alpha: 0.50)
            line2.verticalAlignmentMode = .center
            line2.position = CGPoint(x: scoreAreaRect.midX, y: topY - 52)
            scoreContainer.addChild(card)
            scoreContainer.addChild(line1)
            scoreContainer.addChild(line2)
            return
        }

        let cardH: CGFloat = 64
        let gap: CGFloat = 6
        let step = cardH + gap
        let playerName = String(Profile.name.prefix(15))

        for (i, s) in currentScores.enumerated() {
            let rowName = "scoreRow_\(i)"
            let cardY = topY - cardH - CGFloat(i) * step
            let card = SKShapeNode(rect: CGRect(x: scoreAreaRect.minX, y: cardY, width: w, height: cardH), cornerRadius: 7)
            card.name = rowName
            card.fillColor = UIColor(red: 0.07, green: 0.09, blue: 0.14, alpha: i == 0 ? 0.86 : 0.74)
            card.strokeColor = i == 0
                ? UIColor(red: 0.45, green: 0.82, blue: 1.0, alpha: 0.45)
                : UIColor(white: 1, alpha: 0.14)
            card.lineWidth = i == 0 ? 1.4 : 1.0
            scoreContainer.addChild(card)

            let midY = cardY + cardH / 2
            let pp = Profile.performance(s)
            let hasReplay = ReplayStore.exists(s.replayFile)

            // Rank letter on the left
            let rank = SKLabelNode(fontNamed: "HelveticaNeue-Heavy")
            rank.name = rowName
            rank.text = Self.displayMark(s.mark)
            rank.fontSize = 26
            rank.fontColor = Self.markColor(s.mark)
            rank.horizontalAlignmentMode = .center
            rank.verticalAlignmentMode = .center
            rank.position = CGPoint(x: scoreAreaRect.minX + 26, y: midY)
            scoreContainer.addChild(rank)

            // Middle column: #rank + player, PP + combo
            let topLine = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
            topLine.name = rowName
            topLine.text = "#\(i + 1) \(playerName)"
            topLine.fontSize = 16
            topLine.fontColor = .white
            topLine.horizontalAlignmentMode = .left
            topLine.verticalAlignmentMode = .center
            topLine.position = CGPoint(x: scoreAreaRect.minX + 54, y: midY + 12)
            scoreContainer.addChild(topLine)

            let bottomLine = SKLabelNode(fontNamed: "HelveticaNeue-Medium")
            bottomLine.name = rowName
            let missSuffix = s.misses > 0 ? " • \(s.misses)x" : ""
            bottomLine.text = String(format: "PP: %.1fpp (%dx)%@", pp, s.maxCombo, missSuffix)
            bottomLine.fontSize = 14
            bottomLine.fontColor = UIColor(white: 1, alpha: 0.85)
            bottomLine.horizontalAlignmentMode = .left
            bottomLine.verticalAlignmentMode = .center
            bottomLine.position = CGPoint(x: scoreAreaRect.minX + 54, y: midY - 12)
            scoreContainer.addChild(bottomLine)

            // Right column: mods, accuracy, replay badge / score
            let rightX = scoreAreaRect.maxX - 10
            let modsText = s.mods.list.isEmpty ? "NM" : s.mods.list.map(\.acronym).joined(separator: ",")
            let modsNode = SKLabelNode(fontNamed: "HelveticaNeue-Medium")
            modsNode.name = rowName
            modsNode.text = modsText
            modsNode.fontSize = 12
            modsNode.fontColor = UIColor(red: 0.78, green: 0.88, blue: 1.0, alpha: 0.92)
            modsNode.horizontalAlignmentMode = .right
            modsNode.verticalAlignmentMode = .center
            modsNode.position = CGPoint(x: rightX, y: midY + 17)
            scoreContainer.addChild(modsNode)

            let accNode = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
            accNode.name = rowName
            accNode.text = String(format: "%.2f%%", s.accuracy * 100)
            accNode.fontSize = 13
            accNode.fontColor = .white
            accNode.horizontalAlignmentMode = .right
            accNode.verticalAlignmentMode = .center
            accNode.position = CGPoint(x: rightX, y: midY)
            scoreContainer.addChild(accNode)

            let footNode = SKLabelNode(fontNamed: hasReplay ? "HelveticaNeue-Bold" : "HelveticaNeue")
            footNode.name = rowName
            footNode.text = hasReplay ? "▶ Replay" : "\(s.score)"
            footNode.fontSize = 12
            footNode.fontColor = hasReplay
                ? UIColor(red: 0.45, green: 0.88, blue: 1.0, alpha: 1)
                : UIColor(white: 1, alpha: 0.58)
            footNode.horizontalAlignmentMode = .right
            footNode.verticalAlignmentMode = .center
            footNode.position = CGPoint(x: rightX, y: midY - 17)
            scoreContainer.addChild(footNode)
        }

        let totalH = CGFloat(currentScores.count) * step - gap
        scoreMaxScroll = max(0, totalH - scoreAreaRect.height)
    }

    private static func displayMark(_ mark: String) -> String {
        switch mark {
        case "X", "XH": return "SS"
        case "SH": return "S+"
        default: return mark
        }
    }

    private static func markColor(_ mark: String) -> UIColor {
        switch mark {
        case "XH", "SH": return UIColor(red: 0.90, green: 0.95, blue: 1.0, alpha: 1)
        case "X", "S": return UIColor(red: 1.0, green: 0.84, blue: 0.30, alpha: 1)
        case "A": return UIColor(red: 0.38, green: 0.92, blue: 0.48, alpha: 1)
        case "B": return UIColor(red: 0.38, green: 0.72, blue: 1.0, alpha: 1)
        case "C": return UIColor(red: 0.85, green: 0.45, blue: 1.0, alpha: 1)
        default: return UIColor(red: 1.0, green: 0.40, blue: 0.40, alpha: 1)
        }
    }

    private func updateModsLabel() {
        modsLabel.text = Mods.saved.list.map(\.acronym).joined(separator: " ")
    }

    // MARK: list drawing

    private func fitted(_ text: String, fontSize: CGFloat) -> String {
        let limit = max(8, Int(itemW * 0.62 / (fontSize * 0.52)))
        return text.count > limit ? String(text.prefix(limit - 1)) + "\u{2026}" : text
    }

    private func makeRow(_ index: Int) -> SKNode {
        let node = SKNode()
        node.zPosition = -CGFloat(index) * 0.01
        let skinned = Assets.hasCustom("menu-button-background")
        let bg = Assets.sprite("menu-button-background")
        bg.size = CGSize(width: itemW, height: itemH)
        bg.name = "row\(index)"
        bg.zPosition = 0
        bg.color = .white
        bg.colorBlendFactor = skinned ? 0 : 1
        node.addChild(bg)

        let left = -itemW / 2 + itemW * 0.055
        var title = "", subtitle = ""
        var textColour = UIColor.white
        var stars: Double?
        switch rows[index] {
        case let .set(set):
            title = (set.isFavorite ? "\u{2605} " : "") + "\(set.displayArtist()) - \(set.displayTitle())"
            subtitle = "Creator: \(set.creator)"
            if !skinned { bg.color = UIColor(red: 0.96, green: 0.58, blue: 0.08, alpha: 1) }
            bg.alpha = set.folder == selectedSet?.folder ? 1 : 0.85
        case let .diff(_, diff):
            title = "\(diff.version) (\(selectedSet?.creator ?? ""))"
            stars = diff.shown
            let selected = diff.file == selectedDiff?.file
            if skinned {
                bg.alpha = selected ? 1 : 0.7
            } else {
                bg.color = selected ? .white : UIColor(red: 0.1, green: 0.1, blue: 0.85, alpha: 1)
                textColour = selected ? .black : .white
            }
        }
        let titleSize = itemH * 0.27
        let titleLabel = SKLabelNode(fontNamed: "HelveticaNeue-Medium")
        titleLabel.text = fitted(title, fontSize: titleSize)
        titleLabel.fontSize = titleSize
        titleLabel.fontColor = textColour
        titleLabel.horizontalAlignmentMode = .left
        titleLabel.verticalAlignmentMode = .center
        titleLabel.position = CGPoint(x: left, y: itemH * 0.17)
        titleLabel.zPosition = 1
        node.addChild(titleLabel)
        if skinned { addShadow(to: titleLabel, in: node) }

        if let stars {
            let full = Int(stars)
            for i in 0..<min(10, full + 1) {
                let star = Assets.sprite("star")
                let fraction = i < full ? 1 : CGFloat(stars - Double(full))
                guard fraction > 0.05 else { continue }
                star.setScale(itemH * 0.0085 * (0.35 + 0.65 * fraction))
                if !skinned {
                    star.colorBlendFactor = 1
                    star.color = textColour == .black ? UIColor(white: 0.3, alpha: 1) : .white
                }
                star.position = CGPoint(x: left + itemH * 0.18 + CGFloat(i) * itemH * 0.33, y: -itemH * 0.2)
                star.zPosition = 1
                node.addChild(star)
            }
        } else {
            let subSize = itemH * 0.22
            let sub = SKLabelNode(fontNamed: "HelveticaNeue")
            sub.text = fitted(subtitle, fontSize: subSize)
            sub.fontSize = subSize
            sub.fontColor = textColour
            sub.horizontalAlignmentMode = .left
            sub.verticalAlignmentMode = .center
            sub.position = CGPoint(x: left, y: -itemH * 0.2)
            sub.zPosition = 1
            node.addChild(sub)
            if skinned { addShadow(to: sub, in: node) }
        }
        list.addChild(node)
        return node
    }

    /// Dark copy behind a label, so text stays readable on busy skin artwork.
    private func addShadow(to label: SKLabelNode, in node: SKNode) {
        let shadow = SKLabelNode(fontNamed: label.fontName)
        shadow.text = label.text
        shadow.fontSize = label.fontSize
        shadow.fontColor = UIColor(white: 0, alpha: 0.8)
        shadow.horizontalAlignmentMode = label.horizontalAlignmentMode
        shadow.verticalAlignmentMode = label.verticalAlignmentMode
        shadow.position = CGPoint(x: label.position.x + 1.5, y: label.position.y - 1.5)
        shadow.zPosition = 0.5
        node.addChild(shadow)
    }

    private func layoutRows() {
        guard !rows.isEmpty else { return }
        let half = size.height / 2
        let first = max(0, Int((scroll - half) / pitch) - 1)
        let last = min(rows.count - 1, Int((scroll + half) / pitch) + 1)
        for (i, node) in rowNodes where i < first || i > last {
            node.removeFromParent()
            rowNodes[i] = nil
        }
        guard first <= last else { return }
        for i in first...last {
            let node = rowNodes[i] ?? { let n = makeRow(i); rowNodes[i] = n; return n }()
            let y = half + scroll - CGFloat(i) * pitch
            let t = min(1, abs(y - half) / half)
            node.position = CGPoint(x: size.width - itemW / 2 + itemW * 0.06 - (1 - t * t) * itemW * 0.1, y: y)
        }
    }

    private func clampScroll() {
        scroll = max(0, min(scroll, CGFloat(max(0, rows.count - 1)) * pitch))
    }

    private func clampScoreScroll() {
        scoreScroll = max(0, min(scoreScroll, scoreMaxScroll))
        scoreContainer.position.y = scoreScroll
    }

    override func update(_ currentTime: TimeInterval) {
        let dt = lastTime == 0 ? 0 : min(0.05, currentTime - lastTime)
        lastTime = currentTime
        if !dragging {
            if let target = scrollTarget {
                scroll += (target - scroll) * min(1, CGFloat(dt) * 10)
                if abs(target - scroll) < 0.5 { scroll = target; scrollTarget = nil }
            } else if abs(velocity) > 5 {
                scroll += velocity * CGFloat(dt)
                velocity *= 0.94
            }
            if abs(scoreVelocity) > 5 {
                scoreScroll += scoreVelocity * CGFloat(dt)
                scoreVelocity *= 0.92
            }
        }
        clampScroll()
        clampScoreScroll()
        layoutRows()
    }

    // MARK: touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        let p = t.location(in: self)
        touchStart = p
        lastTouch = p
        lastTouchTime = t.timestamp
        dragging = false
        velocity = 0
        scoreVelocity = 0
        scrollTarget = nil

        startedOnScores = scoreAreaRect.contains(p) && !currentScores.isEmpty
        startedOnList = !startedOnScores && p.x > scoreAreaRect.maxX && p.y < size.height - 70
        for name in ["selection-mods", "selection-options", "selection-random"] {
            if let b = childNode(withName: name) as? SKSpriteNode, b.contains(p), let over = b.userData?["over"] as? String {
                b.texture = Assets.texture(over)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, let start = touchStart else { return }
        let p = t.location(in: self)
        if !dragging, (startedOnList || startedOnScores), abs(p.y - start.y) > 14 { dragging = true }
        if dragging {
            let dy = p.y - lastTouch.y
            let dt = max(0.001, t.timestamp - lastTouchTime)
            if startedOnScores {
                scoreScroll += dy
                scoreVelocity = dy / CGFloat(dt)
            } else if startedOnList {
                scroll += dy
                velocity = dy / CGFloat(dt)
            }
        }
        lastTouch = p
        lastTouchTime = t.timestamp
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for name in ["selection-mods", "selection-options", "selection-random"] {
            if let b = childNode(withName: name) as? SKSpriteNode, let normal = b.userData?["normal"] as? String {
                b.texture = Assets.texture(normal)
            }
        }
        guard let t = touches.first else { return }
        let wasScores = startedOnScores
        defer { touchStart = nil; dragging = false; startedOnScores = false; startedOnList = false }
        if dragging {
            if t.timestamp - lastTouchTime > 0.08 {
                if wasScores { scoreVelocity = 0 } else { velocity = 0 }
            }
            velocity = max(-4000, min(4000, velocity))
            scoreVelocity = max(-3000, min(3000, scoreVelocity))
            return
        }
        tap(at: t.location(in: self))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchStart = nil
        dragging = false
        startedOnScores = false
        startedOnList = false
    }

    private func tap(at p: CGPoint) {
        let hit = nodes(at: p).compactMap(\.name)

        // Check bottom profile card first (sits above scrolling song list)
        if hit.contains("profile") {
            Sounds.shared.play("menuhit")
            Router.shared.showBestPerformance(fromMenu: false)
            return
        }

        // Check left score/replay list cards (only inside visible clipped rect)
        if scoreAreaRect.contains(p),
           let scoreName = hit.first(where: { $0.hasPrefix("scoreRow_") }),
           let idx = Int(scoreName.dropFirst("scoreRow_".count)),
           idx >= 0, idx < currentScores.count {
            Sounds.shared.play("menuhit")
            Router.shared.showHistoricalResult(for: currentScores[idx], returnToMenu: false)
            return
        }

        if let name = hit.first(where: { !$0.hasPrefix("row") && !$0.hasPrefix("scoreRow_") }) {
            Sounds.shared.play("menuclick")
            switch name {
            case "home", "back": Router.shared.showMenu()
            case "selection-mods": showMods()
            case "selection-options": showOptions()
            case "selection-random": pickRandom()
            case "search": askSearch()
            case "sort": askSort()
            case "favourites":
                let on = !Settings.shared.bool("favoritesOnly")
                Settings.shared.set(on, "favoritesOnly")
                favouriteIcon.texture = Self.symbol(on ? "star.fill" : "star")
                reload()
            case "import": importFile()
            case "download": Router.shared.showDownloader()
            case "settings": Router.shared.showSettings()
            default: break
            }
            return
        }
        // Rows overlap a little: take the one whose centre is closest.
        let candidates = hit.compactMap { name -> (Int, CGFloat)? in
            guard name.hasPrefix("row"), let i = Int(name.dropFirst(3)), let node = rowNodes[i] else { return nil }
            return (i, abs(node.position.y - p.y))
        }
        guard let index = candidates.min(by: { $0.1 < $1.1 })?.0 else { return }
        switch rows[index] {
        case let .set(set):
            if set.folder == selectedSet?.folder { scrollTarget = CGFloat(index) * pitch; return }
            let remembered = UserDefaults.standard.string(forKey: "diff.\(set.folder)")
            Sounds.shared.play("menuhit")
            select(set, set.diffs.first { $0.file == remembered } ?? set.diffs.sorted { $0.shown < $1.shown }.first)
        case let .diff(set, diff):
            if diff.file == selectedDiff?.file { startPlay(); return }
            UserDefaults.standard.set(diff.file, forKey: "diff.\(set.folder)")
            Sounds.shared.play("menuclick")
            select(set, diff)
        }
    }

    // MARK: actions

    private var host: UIViewController? { Router.shared.host?.presentedViewController ?? Router.shared.host }

    private func startPlay() {
        guard let set = selectedSet, let diff = selectedDiff else { return }
        Sounds.shared.play("menuhit")
        do {
            let map = try Beatmap.load(set.fileURL(diff))
            Router.shared.play(map: map, mods: Mods.saved)
        } catch {
            Router.shared.alert("This difficulty can't be loaded: \(error.localizedDescription)")
        }
    }

    private func pickRandom() {
        guard let set = visible.randomElement() else { return }
        select(set, set.diffs.randomElement())
    }

    private func showMods() {
        let picker = ModsSheetController()
        picker.onChange = { [weak self] in self?.updateModsLabel(); self?.updateInfo() }
        host?.present(picker, animated: true)
    }

    private func askSearch() {
        let alert = UIAlertController(title: "Search", message: "Title, artist, mapper, tags or difficulty name", preferredStyle: .alert)
        alert.addTextField { [query = self.query] in
            $0.text = query
            $0.autocapitalizationType = .none
            $0.clearButtonMode = .whileEditing
            $0.returnKeyType = .search
        }
        alert.addAction(UIAlertAction(title: "Search", style: .default) { [weak self, weak alert] _ in
            self?.query = alert?.textFields?.first?.text ?? ""
            self?.reload()
            if let first = self?.visible.first, self?.visible.contains(where: { $0.folder == self?.selectedSet?.folder }) == false {
                self?.select(first, first.diffs.first)
            }
        })
        alert.addAction(UIAlertAction(title: "Clear", style: .destructive) { [weak self] _ in
            self?.query = ""
            self?.reload()
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        host?.present(alert, animated: true)
    }

    private func askSort() {
        let sheet = UIAlertController(title: "Sort by", message: nil, preferredStyle: .actionSheet)
        let current = Settings.shared.string("sortKey")
        for (key, title) in sorts {
            sheet.addAction(UIAlertAction(title: (key == current ? "\u{2713} " : "") + title, style: .default) { [weak self] _ in
                Settings.shared.set(key, "sortKey")
                self?.reload()
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = host?.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: (host?.view.bounds.width ?? 800) - 150, y: 40, width: 1, height: 1)
        host?.present(sheet, animated: true)
    }

    private func showOptions() {
        guard let set = selectedSet else { return }
        let sheet = UIAlertController(title: set.displayTitle(), message: "Beatmap options", preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: set.isFavorite ? "Remove from favourites" : "Add to favourites", style: .default) { [weak self] _ in
            set.isFavorite.toggle()
            self?.reload()
            if let s = self?.selectedSet { self?.select(s, self?.selectedDiff, playMusic: false) }
        })
        sheet.addAction(UIAlertAction(title: "Audio offset (now \(set.offset) ms)", style: .default) { [weak self] _ in
            let alert = UIAlertController(title: "Offset for this beatmap", message: "Milliseconds. Positive means notes appear later.", preferredStyle: .alert)
            alert.addTextField { $0.text = "\(set.offset)"; $0.keyboardType = .numbersAndPunctuation }
            alert.addAction(UIAlertAction(title: "Save", style: .default) { _ in
                set.offset = max(-500, min(500, Int(alert.textFields?.first?.text ?? "") ?? 0))
            })
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            self?.host?.present(alert, animated: true)
        })
        sheet.addAction(UIAlertAction(title: "Delete beatmap", style: .destructive) { [weak self] _ in
            let confirm = UIAlertController(title: "Delete \(set.displayTitle())?", message: "This removes it from your device.", preferredStyle: .alert)
            confirm.addAction(UIAlertAction(title: "Delete", style: .destructive) { _ in
                if MusicPlayer.shared.set?.folder == set.folder { MusicPlayer.shared.stop() }
                Library.delete(set)
                self?.selectedSet = nil
                self?.selectedDiff = nil
                self?.loaded()
            })
            confirm.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            self?.host?.present(confirm, animated: true)
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = host?.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: 260, y: (host?.view.bounds.height ?? 600) - 80, width: 1, height: 1)
        host?.present(sheet, animated: true)
    }

    private func refreshStars() {
        reload()
        if let s = selectedSet { select(s, selectedDiff, playMusic: false) }
    }

    private func importFile() {
        let types = [UTType(filenameExtension: "osz") ?? .zip, .zip]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        host?.present(picker, animated: true)
    }

    func documentPicker(_ picker: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        do {
            try urls.forEach { try Library.importArchive($0) }
            Library.reload { [weak self] in self?.loaded() }
        } catch {
            Router.shared.alert("Import failed: \(error.localizedDescription)")
        }
    }
}
