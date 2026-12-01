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
    private var query = ""

    // Layout
    private var itemW: CGFloat { size.width * 0.60 }
    private var itemH: CGFloat { itemW * 127 / 724 }
    private var pitch: CGFloat { itemH * 0.94 }
    private var scroll: CGFloat = 0
    private var scrollTarget: CGFloat?
    private var velocity: CGFloat = 0
    private var lastTime: TimeInterval = 0

    // Nodes
    private let list = SKNode()
    private var rowNodes: [Int: SKNode] = [:]
    private var background = SKSpriteNode()
    private var shownBackground: String?
    private let infoLabels = (0..<5).map { _ in SKLabelNode(fontNamed: "HelveticaNeue") }
    private let modsLabel = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
    private let scoreNode = SKNode()
    private let searchLabel = SKLabelNode(fontNamed: "HelveticaNeue")
    private var favouriteIcon = SKSpriteNode()

    // Touch
    private var touchStart: CGPoint?
    private var lastTouch: CGPoint = .zero
    private var lastTouchTime: TimeInterval = 0
    private var dragging = false
    private var startedOnList = false

    private let sorts: [(String, String)] = [("title", "Title"), ("artist", "Artist"), ("creator", "Mapper"),
                                             ("date", "Date added"), ("difficulty", "Difficulty"),
                                             ("bpm", "BPM"), ("length", "Length")]

    // MARK: setup

    override func didMove(to view: SKView) {
        guard children.isEmpty else { return }
        scaleMode = .aspectFit
        backgroundColor = .black

        background = Assets.sprite("menu-background")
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
        buildToolbar()

        MusicPlayer.shared.onChange = { [weak self] in self?.musicChanged() }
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
        MusicPlayer.shared.onChange = nil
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

        scoreNode.position = CGPoint(x: x + 14 * k, y: 0)
        scoreNode.zPosition = 30
        addChild(scoreNode)
        updateModsLabel()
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
        if let url, let image = UIImage(contentsOfFile: url.path) {
            next = SKSpriteNode(texture: SKTexture(image: image))
        } else {
            next = Assets.sprite("menu-background")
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
        infoLabels[0].text = "\(set.displayArtist()) - \(set.displayTitle()) [\(d.version)]"
        infoLabels[1].text = "Beatmap by \(set.creator)"
        infoLabels[2].text = String(format: "Length: %02d:%02d BPM: %.0f Combo: %d", length / 60, length % 60, d.bpm * rate, combo)
        infoLabels[3].text = "Circles: \(d.circles) Sliders: \(d.sliders) Spinners: \(d.spinners)"
        infoLabels[4].text = String(format: "AR: %.1f OD: %.1f CS: %.1f HP: %.1f Stars: %@%.2f",
                                    preview.ar, preview.od, preview.cs, preview.hp, d.estimated || Settings.shared.string("starMode") == "droid" ? "~" : "", d.shown)
        updateScores()
    }

    private func updateScores() {
        scoreNode.removeAllChildren()
        guard let set = selectedSet, let d = selectedDiff else { return }
        let k = size.width / 1280
        let scores = ScoreStore.scores(for: "\(set.folder)/\(d.file)")
        let width = size.width * 0.34 / max(0.01, 1)
        let panel = SKShapeNode(rect: CGRect(x: 0, y: 0, width: width, height: 118 * k), cornerRadius: 6)
        panel.zPosition = 0
        panel.fillColor = UIColor(white: 0.12, alpha: 0.85)
        panel.strokeColor = UIColor(white: 1, alpha: 0.15)
        scoreNode.addChild(panel)
        if scores.isEmpty {
            let none = SKLabelNode(fontNamed: "HelveticaNeue")
            none.text = "No local scores yet"
            none.fontSize = 17
            none.fontColor = UIColor(white: 1, alpha: 0.7)
            none.position = CGPoint(x: width / 2, y: 50 * k)
            none.zPosition = 1
            scoreNode.addChild(none)
            return
        }
        for (i, s) in scores.prefix(3).enumerated() {
            let y = (118 * k) - 20 * k - CGFloat(i) * 36 * k
            let mark = Assets.sprite("ranking-\(s.mark)-small")
            mark.position = CGPoint(x: 26, y: y)
            mark.setScale(0.8)
            mark.zPosition = 1
            scoreNode.addChild(mark)
            let line = SKLabelNode(fontNamed: "HelveticaNeue-Medium")
            line.text = String(format: "%d   %.2f%%   %dx   %@", s.score, s.accuracy * 100, s.maxCombo,
                               s.mods.list.map(\.acronym).joined(separator: " "))
            line.fontSize = 16
            line.horizontalAlignmentMode = .left
            line.verticalAlignmentMode = .center
            line.position = CGPoint(x: 52, y: y)
            line.zPosition = 1
            scoreNode.addChild(line)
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
        }
        clampScroll()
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
        scrollTarget = nil
        startedOnList = p.x > size.width * 0.30 && p.y < size.height - 70
        for name in ["selection-mods", "selection-options", "selection-random"] {
            if let b = childNode(withName: name) as? SKSpriteNode, b.contains(p), let over = b.userData?["over"] as? String {
                b.texture = Assets.texture(over)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, let start = touchStart else { return }
        let p = t.location(in: self)
        if !dragging, startedOnList, abs(p.y - start.y) > 14 { dragging = true }
        if dragging {
            scroll += p.y - lastTouch.y
            let dt = max(0.001, t.timestamp - lastTouchTime)
            velocity = (p.y - lastTouch.y) / CGFloat(dt)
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
        defer { touchStart = nil; dragging = false }
        if dragging {
            if t.timestamp - lastTouchTime > 0.08 { velocity = 0 }
            velocity = max(-4000, min(4000, velocity))
            return
        }
        tap(at: t.location(in: self))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchStart = nil
        dragging = false
    }

    private func tap(at p: CGPoint) {
        let hit = nodes(at: p).compactMap(\.name)
        if let name = hit.first(where: { !$0.hasPrefix("row") }) {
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
        picker.modalPresentationStyle = .formSheet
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
        let droid = Settings.shared.string("starMode") == "droid"
        sheet.addAction(UIAlertAction(title: "Star rating: \(droid ? "osu!droid" : "osu!standard") (tap to switch)", style: .default) { [weak self] _ in
            let other = droid ? "standard" : "droid"
            let pick = UIAlertController(title: "Star rating", message: "osu!standard uses the mirror's rating when available. osu!droid is converted from the standard rating with a curve fitted to real osu!droid values, so it is approximate.", preferredStyle: .alert)
            pick.addAction(UIAlertAction(title: "osu!standard", style: .default) { _ in Settings.shared.set("standard", "starMode"); self?.refreshStars() })
            pick.addAction(UIAlertAction(title: "osu!droid", style: .default) { _ in Settings.shared.set("droid", "starMode"); self?.refreshStars() })
            _ = other
            pick.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            self?.host?.present(pick, animated: true)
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
