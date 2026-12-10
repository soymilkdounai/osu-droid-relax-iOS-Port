import UIKit
import SpriteKit
import UniformTypeIdentifiers

/// Beatmap selection drawn like the Android song menu. Every image comes from the active skin.
final class SongSelectScene: SKScene, UIDocumentPickerDelegate {
    private enum Row {
        case set(SetInfo)
        case diff(SetInfo, DiffInfo)
    }

    private enum RowKey: Hashable {
        case set(String)
        case diff(String, String)
    }

    private final class RowEntry {
        let key: RowKey
        let node: SKNode
        let bannerSprite: SKSpriteNode?
        let mainSprite: SKSpriteNode
        var bannerPath: String?
        var overlaySig: String = ""
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var targetX: CGFloat = 0
        var targetY: CGFloat = 0
        var currentAlpha: CGFloat = 1
        var targetAlpha: CGFloat = 1
        var pressProgress: CGFloat = 0
        var pressed: Bool = false
        var initialized: Bool = false

        init(key: RowKey, node: SKNode, bannerSprite: SKSpriteNode?, mainSprite: SKSpriteNode) {
            self.key = key
            self.node = node
            self.bannerSprite = bannerSprite
            self.mainSprite = mainSprite
        }
    }

    // Data
    private var visible: [SetInfo] = []
    private var rows: [Row] = []
    private var selectedSet: SetInfo?
    private var selectedDiff: DiffInfo?
    private var currentScores: [ScoreRecord] = []
    private var query = ""

    // Layout & 120Hz Layered Carousel Animation
    private var uiK: CGFloat { size.width / 1280 }
    private var setCardH: CGFloat { 92 * uiK }
    private var diffCardH: CGFloat { 60 * uiK }
    private var shadowPad: CGFloat { 10 * uiK }
    private var collapsedLeftX: CGFloat { size.width * 0.542 }
    private var expandedSetLeftX: CGFloat { size.width * 0.520 }
    private var diffBaseLeftX: CGFloat { size.width * 0.556 }
    private var selectedDiffLeftX: CGFloat { size.width * 0.506 }
    private var cardWidth: CGFloat { size.width - selectedDiffLeftX + 42 * uiK }
    private var rowCenters: [CGFloat] = []
    private var scroll: CGFloat = 0
    private var scrollTarget: CGFloat?
    private var velocity: CGFloat = 0
    private var lastTime: TimeInterval = 0
    private var needsCarouselLayout = true
    private var hasActiveRowAnimations = false
    private var expandingFolder: String?
    private var expandAnchorY: CGFloat = 0
    private var expandProgress: CGFloat = 1

    // Left Score/Replay List Layout & Scroll
    private let scoreCrop = SKCropNode()
    private let scoreContainer = SKNode()
    private var scoreAreaRect: CGRect = .zero
    private var scoreScroll: CGFloat = 0
    private var scoreVelocity: CGFloat = 0
    private var scoreMaxScroll: CGFloat = 0

    // Nodes & Texture Caches (zero per-rebuild re-rasterization)
    private let list = SKNode()
    private var rowEntries: [RowKey: RowEntry] = [:]
    private var visibleRowIndices: [Int: RowKey] = [:]
    private var bannerCache: [String: SKTexture] = [:]
    private var setOverlayCache: [String: SKTexture] = [:]
    private var diffCardCache: [String: SKTexture] = [:]
    private var bannerLoading: Set<String> = []
    private var fallbackBannerTexture: SKTexture?
    private var bestMarkByMap: [String: String] = [:]
    private var background = SKSpriteNode()
    private var shownBackground: String?
    private let infoLabels = (0..<5).map { _ in SKLabelNode(fontNamed: "HelveticaNeue") }
    private let modsLabel = SKLabelNode(fontNamed: "HelveticaNeue-Bold")
    private let profileNode = SKNode()
    private var profileOriginX: CGFloat = 0
    private let searchLabel = SKLabelNode(fontNamed: "HelveticaNeue")
    private var favouriteIcon = SKSpriteNode()

    // Touch & Long-Press
    private var touchStart: CGPoint?
    private var lastTouch: CGPoint = .zero
    private var lastTouchTime: TimeInterval = 0
    private var dragging = false
    private var startedOnList = false
    private var startedOnScores = false
    private var longPressIndex: Int?
    private var longPressRowIndex: Int?
    private var longPressTriggered = false
    private let pressHaptic = UIImpactFeedbackGenerator(style: .medium)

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
                self?.invalidateCardCaches(includeBanners: true)
                Library.reload { self?.loaded() }
            }]), withKey: "rescan")
        }
        scoresObserver = NotificationCenter.default.addObserver(forName: .scoresChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refreshBestMarks()
            self?.diffCardCache.removeAll()
            self?.updateScores(preserveScroll: true)
            self?.buildProfileCard()
            self?.rebuildRows(animated: false)
        }
        langObserver = NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.searchLabel.text = self.query.isEmpty ? "" : "\(L10n.t("搜索", "Search")): \(self.query)"
            self.invalidateCardCaches(includeBanners: false)
            self.buildProfileCard()
            if self.selectedSet != nil && self.selectedDiff != nil {
                self.updateInfo()
            } else {
                self.infoLabels[0].text = L10n.t("暂无本地谱面", "No beatmaps yet")
                self.infoLabels[1].text = L10n.t("点击右上角导入或下载按钮添加谱面。", "Use Import or Download to add some.")
            }
            self.rebuildRows(animated: false)
        }
    }

    private var observer: NSObjectProtocol?
    private var scoresObserver: NSObjectProtocol?
    private var langObserver: NSObjectProtocol?

    override func willMove(from view: SKView) {
        MusicPlayer.shared.stopListening(self)
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let scoresObserver { NotificationCenter.default.removeObserver(scoresObserver) }
        if let langObserver { NotificationCenter.default.removeObserver(langObserver) }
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
        makeLabel(String(format: "\(L10n.t("表现分", "Performance")): %.1fpp", stats.pp), fontSize: 16, y: height * 0.48,
                  color: UIColor(red: 1.0, green: 0.84, blue: 0.38, alpha: 1))
        makeLabel(String(format: "\(L10n.t("准确率", "Accuracy")): %.2f%%", stats.accuracy * 100), fontSize: 16, y: height * 0.22,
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
        // Keep the rightmost Settings button comfortably inside the safe area & clear of rounded corners.
        let rightEdge = size.width - max(74, Router.shared.safeInset + 40)
        var x = rightEdge
        for (symbol, name) in items.reversed() {
            let hitArea = SKSpriteNode(color: .clear, size: CGSize(width: 48, height: 48))
            hitArea.name = name
            hitArea.position = CGPoint(x: x, y: size.height - 28)
            hitArea.zPosition = 25
            let icon = SKSpriteNode(texture: Self.symbol(symbol), size: CGSize(width: 30, height: 30))
            icon.name = name
            hitArea.addChild(icon)
            addChild(hitArea)
            if name == "favourites" { favouriteIcon = icon }
            x -= 52
        }
        searchLabel.fontSize = 17
        searchLabel.horizontalAlignmentMode = .right
        searchLabel.position = CGPoint(x: rightEdge + 14, y: size.height - 62)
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
        refreshBestMarks()
        reload()
        buildProfileCard()
        if let folder, let set = Library.sets.first(where: { $0.folder == folder }) {
            let name = music.diff?.file ?? UserDefaults.standard.string(forKey: "lastDiff")
            select(set, set.diffs.first { $0.file == name } ?? set.diffs.first, playMusic: music.set == nil, jump: true)
        } else if let first = visible.first {
            select(first, first.diffs.first, playMusic: true, jump: true)
        } else {
            infoLabels[0].text = L10n.t("暂无本地谱面", "No beatmaps yet")
            infoLabels[1].text = L10n.t("点击右上角导入或下载按钮添加谱面。", "Use Import or Download to add some.")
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
        searchLabel.text = query.isEmpty ? "" : "\(L10n.t("搜索", "Search")): \(query)"
        rebuildRows()
    }

    private func refreshBestMarks() {
        var marks: [String: String] = [:]
        for record in ScoreStore.bestByPPPerMap() {
            marks[record.map] = record.mark
        }
        bestMarkByMap = marks
    }

    private func rowHeight(for row: Row) -> CGFloat {
        switch row {
        case .set: return setCardH
        case .diff: return diffCardH
        }
    }

    private func gapBetween(_ prev: Row, _ next: Row) -> CGFloat {
        switch (prev, next) {
        case (.set, .diff): return 5 * uiK
        case (.diff, .diff): return 4.5 * uiK
        case (.diff, .set): return 11 * uiK
        case (.set, .set): return 7.5 * uiK
        }
    }

    private func invalidateCardCaches(includeBanners: Bool) {
        if includeBanners {
            bannerCache.removeAll()
            fallbackBannerTexture = nil
        }
        setOverlayCache.removeAll()
        diffCardCache.removeAll()
        if setOverlayCache.count > 180 { setOverlayCache.removeAll() }
    }

    private func rowKey(for row: Row) -> RowKey {
        switch row {
        case let .set(set): return .set(set.folder)
        case let .diff(set, diff): return .diff(set.folder, diff.file)
        }
    }

    private func rebuildRows(animated: Bool = false, newlyExpandedFolder: String? = nil) {
        let prevExpandedFolder = expandingFolder
        rows = []
        for set in visible {
            rows.append(.set(set))
            if set.folder == selectedSet?.folder {
                set.diffs.sorted { $0.shown < $1.shown }.forEach { rows.append(.diff(set, $0)) }
            }
        }
        rowCenters.removeAll(keepingCapacity: true)
        rowCenters.reserveCapacity(rows.count)
        var cursor: CGFloat = 0
        for i in 0..<rows.count {
            if i > 0 {
                let prev = rows[i - 1], curr = rows[i]
                cursor += rowHeight(for: prev) / 2 + gapBetween(prev, curr) + rowHeight(for: curr) / 2
            }
            rowCenters.append(cursor)
        }

        // Remove RowEntries that no longer exist in rows (e.g. collapsed diffs or filtered-out sets)
        var validKeys = Set<RowKey>()
        validKeys.reserveCapacity(rows.count)
        for r in rows { validKeys.insert(rowKey(for: r)) }
        for (k, entry) in rowEntries where !validKeys.contains(k) {
            entry.node.removeFromParent()
            rowEntries.removeValue(forKey: k)
        }
        visibleRowIndices.removeAll(keepingCapacity: true)

        if animated, let folder = newlyExpandedFolder {
            expandingFolder = folder
            expandProgress = 0
            if let setIdx = rowIndex(of: nil, in: SetInfo(folder: folder, title: "", artist: "", titleUnicode: "", artistUnicode: "", creator: "", tags: "", setID: 0, added: 0, diffs: [])),
               let existingSet = rowEntries[.set(folder)], existingSet.initialized {
                expandAnchorY = existingSet.currentY
            } else {
                expandAnchorY = size.height * 0.48
            }
        } else if !animated {
            expandingFolder = nil
            expandProgress = 1
            if prevExpandedFolder != nil {
                for entry in rowEntries.values { entry.initialized = false }
            }
        }

        needsCarouselLayout = true
        hasActiveRowAnimations = animated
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
        let setChanged = (selectedSet?.folder != set.folder)
        selectedSet = set
        selectedDiff = diff
        UserDefaults.standard.set(set.folder, forKey: "lastSet")
        UserDefaults.standard.set(diff?.file, forKey: "lastDiff")
        if playMusic, let diff { MusicPlayer.shared.play(set: set, diff: diff) }
        rebuildRows(animated: !jump, newlyExpandedFolder: (!jump && setChanged) ? set.folder : nil)
        updateInfo()
        setBackground(diff.flatMap { set.backgroundURL($0) })
        if let index = rowIndex(of: diff, in: set) ?? rowIndex(of: nil, in: set), index < rowCenters.count {
            if jump {
                scroll = rowCenters[index]
                needsCarouselLayout = true
            } else {
                scrollTarget = rowCenters[index]
            }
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
        let mapKey = "\(set.folder)/\(d.file)"
        let akAttrs = AkatsukiPP.attributes(forMapKey: mapKey, mods: mods)
        let ssPP = Profile.ssPerformance(forMapKey: mapKey, mods: mods, fallbackStars: d.shown)
        let shownStars = akAttrs?.stars ?? d.shown
        let shownAR = akAttrs?.ar ?? AkatsukiPP.effectiveAR(baseAR: Double(preview.ar), rate: rate)
        let shownOD = akAttrs?.od ?? AkatsukiPP.effectiveOD(baseOD: Double(preview.od), rate: rate)
        infoLabels[0].text = "\(set.displayArtist()) - \(set.displayTitle()) [\(d.version)]"
        infoLabels[1].text = "\(L10n.t("谱师", "Beatmap by")): \(set.creator)"
        let bpmStr: String
        if let range = mods.bpmRange(baseBPM: d.bpm) {
            bpmStr = String(format: "%.0f-%.0f", range.min, range.max)
        } else {
            bpmStr = String(format: "%.0f", d.bpm * rate)
        }
        infoLabels[2].text = String(format: "\(L10n.t("时长", "Length")): %02d:%02d  BPM: %@  \(L10n.t("物件数", "Objects")): %d  SS: %.0fpp",
                                    length / 60, length % 60, bpmStr, combo, ssPP)
        infoLabels[3].text = "\(L10n.t("圆圈", "Circles")): \(d.circles)  \(L10n.t("滑条", "Sliders")): \(d.sliders)  \(L10n.t("转盘", "Spinners")): \(d.spinners)"
        infoLabels[4].text = String(format: "AR: %.1f  OD: %.1f  CS: %.1f  HP: %.1f  \(L10n.t("星级", "Stars")): %@%.2f",
                                    shownAR, shownOD, preview.cs, preview.hp, akAttrs == nil && d.estimated ? "~" : "", shownStars)
        updateScores()
    }

    private func updateScores(preserveScroll: Bool = false) {
        let savedScroll = scoreScroll
        scoreContainer.removeAllChildren()
        if !preserveScroll {
            scoreScroll = 0
            scoreVelocity = 0
            scoreContainer.position = .zero
        }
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
            scoreScroll = 0
            scoreContainer.position = .zero
            let boxH: CGFloat = 76
            let card = SKShapeNode(rect: CGRect(x: scoreAreaRect.minX, y: topY - boxH, width: w, height: boxH), cornerRadius: 8)
            card.fillColor = UIColor(red: 0.06, green: 0.08, blue: 0.13, alpha: 0.72)
            card.strokeColor = UIColor(white: 1, alpha: 0.14)
            let line1 = SKLabelNode(fontNamed: "HelveticaNeue-Medium")
            line1.text = L10n.t("暂无本地成绩", "No local scores yet")
            line1.fontSize = 17
            line1.fontColor = UIColor(white: 1, alpha: 0.78)
            line1.verticalAlignmentMode = .center
            line1.position = CGPoint(x: scoreAreaRect.midX, y: topY - 28)
            let line2 = SKLabelNode(fontNamed: "HelveticaNeue")
            line2.text = L10n.t("完成一局游玩即可在此查看结算与回放", "Finish a play to view results & replays here")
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
            card.userData = ["isTop": i == 0]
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
            let modsText = s.mods.list.isEmpty ? L10n.t("无模组", "NM") : s.mods.list.map(\.acronym).joined(separator: ",")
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
            footNode.text = hasReplay ? L10n.t("▶ 回放", "▶ Replay") : "\(s.score)"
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
        if preserveScroll {
            scoreScroll = max(0, min(savedScroll, scoreMaxScroll))
            scoreContainer.position.y = scoreScroll
        }
    }

    private func highlightScoreCard(at index: Int, highlighted: Bool) {
        let targetName = "scoreRow_\(index)"
        for case let card as SKShapeNode in scoreContainer.children where card.name == targetName {
            let isTop = (card.userData?["isTop"] as? Bool) ?? (index == 0)
            if highlighted {
                card.fillColor = UIColor(red: 0.36, green: 0.12, blue: 0.16, alpha: 0.92)
                card.strokeColor = UIColor(red: 1.0, green: 0.42, blue: 0.45, alpha: 0.85)
            } else {
                card.fillColor = UIColor(red: 0.07, green: 0.09, blue: 0.14, alpha: isTop ? 0.86 : 0.74)
                card.strokeColor = isTop
                    ? UIColor(red: 0.45, green: 0.82, blue: 1.0, alpha: 0.45)
                    : UIColor(white: 1, alpha: 0.14)
            }
        }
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
        modsLabel.text = Mods.saved.summaryText
    }

    // MARK: thumbnail cache & list drawing

    private func backgroundURL(for set: SetInfo) -> URL? {
        let remembered = UserDefaults.standard.string(forKey: "diff.\(set.folder)")
        let rep = set.diffs.first { $0.file == remembered }
            ?? set.diffs.sorted { $0.shown < $1.shown }.first
        return rep.flatMap { set.backgroundURL($0) }
            ?? set.diffs.compactMap { set.backgroundURL($0) }.first
    }

    // MARK: osu!lazer mobile-style star spectrum & card rendering

    private static func lazerStarColor(for stars: Double) -> UIColor {
        let stops: [(Double, CGFloat, CGFloat, CGFloat)] = [
            (0.10, 0.26, 0.56, 0.98),
            (1.25, 0.31, 0.75, 1.00),
            (2.00, 0.31, 0.99, 0.83),
            (2.50, 0.49, 1.00, 0.31),
            (3.30, 0.96, 0.94, 0.36),
            (4.20, 1.00, 0.50, 0.41),
            (4.90, 1.00, 0.31, 0.44),
            (5.80, 0.78, 0.27, 0.72),
            (6.70, 0.40, 0.38, 0.87),
            (7.70, 0.09, 0.08, 0.56),
            (9.00, 0.00, 0.00, 0.00)
        ]
        if stars <= stops[0].0 {
            return UIColor(red: stops[0].1, green: stops[0].2, blue: stops[0].3, alpha: 1)
        }
        for i in 0..<(stops.count - 1) {
            let a = stops[i], b = stops[i + 1]
            if stars <= b.0 {
                let t = CGFloat((stars - a.0) / max(0.001, b.0 - a.0))
                return UIColor(
                    red: a.1 + (b.1 - a.1) * t,
                    green: a.2 + (b.2 - a.2) * t,
                    blue: a.3 + (b.3 - a.3) * t,
                    alpha: 1
                )
            }
        }
        let last = stops[stops.count - 1]
        return UIColor(red: last.1, green: last.2, blue: last.3, alpha: 1)
    }

    private static func blendColor(_ a: UIColor, with b: UIColor, amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = max(0, min(1, amount))
        return UIColor(
            red: r1 + (r2 - r1) * t,
            green: g1 + (g2 - g1) * t,
            blue: b1 + (b2 - b1) * t,
            alpha: a1 + (a2 - a1) * t
        )
    }

    private static func pillTextColor(for stars: Double, bg: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        bg.getRed(&r, green: &g, blue: &b, alpha: &a)
        let lum = 0.299 * r + 0.587 * g + 0.114 * b
        return lum > 0.56 ? UIColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1) : .white
    }

    private static func gradeBadgeStyle(for mark: String) -> (bg: UIColor, fg: UIColor) {
        switch mark {
        case "XH":
            return (UIColor(red: 0.86, green: 0.94, blue: 1.00, alpha: 1), UIColor(red: 0.11, green: 0.16, blue: 0.24, alpha: 1))
        case "X":
            return (UIColor(red: 1.00, green: 0.89, blue: 0.42, alpha: 1), UIColor(red: 0.30, green: 0.21, blue: 0.04, alpha: 1))
        case "SH":
            return (UIColor(red: 0.78, green: 0.89, blue: 0.98, alpha: 1), UIColor(red: 0.11, green: 0.16, blue: 0.24, alpha: 1))
        case "S":
            return (UIColor(red: 1.00, green: 0.84, blue: 0.35, alpha: 1), UIColor(red: 0.30, green: 0.20, blue: 0.04, alpha: 1))
        case "A":
            return (UIColor(red: 0.50, green: 0.91, blue: 0.48, alpha: 1), UIColor(red: 0.09, green: 0.26, blue: 0.09, alpha: 1))
        case "B":
            return (UIColor(red: 0.44, green: 0.76, blue: 1.00, alpha: 1), UIColor(red: 0.07, green: 0.18, blue: 0.32, alpha: 1))
        case "C":
            return (UIColor(red: 1.00, green: 0.62, blue: 0.44, alpha: 1), UIColor(red: 0.32, green: 0.14, blue: 0.07, alpha: 1))
        default:
            return (UIColor(red: 1.00, green: 0.43, blue: 0.45, alpha: 1), UIColor(red: 0.32, green: 0.07, blue: 0.09, alpha: 1))
        }
    }

    private static func roundedLeftPath(in rect: CGRect, radius: CGFloat) -> UIBezierPath {
        UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: [.topLeft, .bottomLeft],
            cornerRadii: CGSize(width: radius, height: radius)
        )
    }

    private static func drawMiniStar(in ctx: CGContext, center: CGPoint, outerR: CGFloat, innerR: CGFloat, color: UIColor) {
        ctx.saveGState()
        ctx.beginPath()
        for k in 0..<10 {
            let ang = CGFloat(k) * .pi / 5.0 - .pi / 2.0
            let rad = (k % 2 == 0) ? outerR : innerR
            let pt = CGPoint(x: center.x + cos(ang) * rad, y: center.y + sin(ang) * rad)
            if k == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
        }
        ctx.closePath()
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawBottomCardShadow(in cg: CGContext, cardRect: CGRect, cornerR: CGFloat, shadowPad: CGFloat) {
        guard shadowPad > 0.5 else { return }
        cg.saveGState()
        let shadowRect = CGRect(x: cardRect.minX + 2, y: cardRect.minY, width: cardRect.width, height: cardRect.height)
        cg.setShadow(offset: CGSize(width: 0, height: shadowPad * 0.52), blur: shadowPad * 0.72,
                     color: UIColor(red: 0.01, green: 0.02, blue: 0.05, alpha: 0.72).cgColor)
        cg.setFillColor(UIColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 0.85).cgColor)
        roundedLeftPath(in: shadowRect, radius: cornerR).fill()
        cg.restoreGState()
    }

    private func defaultBannerTexture() -> SKTexture {
        if let cached = fallbackBannerTexture { return cached }
        let texSize = CGSize(width: cardWidth, height: setCardH + shadowPad)
        let img = Self.renderSetBannerImage(nil, cardHeight: setCardH, totalSize: texSize, cornerRadius: 11 * uiK)
        let tex = SKTexture(image: img)
        fallbackBannerTexture = tex
        return tex
    }

    private func bannerTexture(for url: URL?) -> SKTexture {
        guard let url else { return defaultBannerTexture() }
        let key = url.path
        if let cached = bannerCache[key] { return cached }
        if !bannerLoading.contains(key) {
            bannerLoading.insert(key)
            let cardH = setCardH
            let texSize = CGSize(width: cardWidth, height: cardH + shadowPad)
            let radius = 11 * uiK
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let rawImage = UIImage(contentsOfFile: url.path)
                let rendered = rawImage.map { Self.renderSetBannerImage($0, cardHeight: cardH, totalSize: texSize, cornerRadius: radius) }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.bannerLoading.remove(key)
                    let finalImage = rendered ?? BeatmapFiles.image(at: url).map { Self.renderSetBannerImage($0, cardHeight: cardH, totalSize: texSize, cornerRadius: radius) }
                    guard let finalImage else { return }
                    if self.bannerCache.count > 140 { self.bannerCache.removeAll() }
                    let tex = SKTexture(image: finalImage)
                    self.bannerCache[key] = tex
                    for (_, entry) in self.rowEntries where entry.bannerPath == key {
                        entry.bannerSprite?.texture = tex
                    }
                }
            }
        }
        return defaultBannerTexture()
    }

    private static func renderSetBannerImage(_ image: UIImage?, cardHeight: CGFloat, totalSize: CGSize, cornerRadius: CGFloat) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1.25
        fmt.opaque = false
        let renderer = UIGraphicsImageRenderer(size: totalSize, format: fmt)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(x: 0, y: 0, width: totalSize.width, height: cardHeight)
            let shadowPad = max(0, totalSize.height - cardHeight)

            // Baked soft drop shadow beneath card (zero extra SpriteKit nodes!)
            drawBottomCardShadow(in: cg, cardRect: rect, cornerR: cornerRadius, shadowPad: shadowPad)

            cg.saveGState()
            let clip = roundedLeftPath(in: rect, radius: cornerRadius)
            clip.addClip()

            // Base sleek dark slate fill
            cg.setFillColor(UIColor(red: 0.085, green: 0.095, blue: 0.140, alpha: 0.96).cgColor)
            cg.fill(rect)

            if let image {
                let sx = rect.width / max(1, image.size.width)
                let sy = rect.height / max(1, image.size.height)
                let s = max(sx, sy)
                let w = image.size.width * s
                let h = image.size.height * s
                let drawRect = CGRect(x: (rect.width - w) * 0.5, y: (rect.height - h) * 0.5, width: w, height: h)
                image.draw(in: drawRect)
                cg.setFillColor(UIColor(white: 0, alpha: 0.22).cgColor)
                cg.fill(rect)
            } else {
                let cs = CGColorSpaceCreateDeviceRGB()
                let cols = [
                    UIColor(red: 0.11, green: 0.13, blue: 0.20, alpha: 1).cgColor,
                    UIColor(red: 0.17, green: 0.22, blue: 0.34, alpha: 1).cgColor
                ] as CFArray
                if let g = CGGradient(colorsSpace: cs, colors: cols, locations: [0, 1]) {
                    cg.drawLinearGradient(g, start: .zero, end: CGPoint(x: rect.width, y: rect.height), options: [])
                }
            }

            // Subtle top highlight hairline
            cg.setFillColor(UIColor(white: 1, alpha: 0.12).cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: rect.width, height: 1))
            cg.restoreGState()
        }
    }

    private func renderSetOverlay(set: SetInfo, expanded: Bool, leftEdge: CGFloat) -> SKTexture {
        let sig = "\(set.folder)|\(expanded)|\(set.isFavorite)|\(Settings.shared.romanized)|\(Int(leftEdge.rounded()))"
        if let cached = setOverlayCache[sig] { return cached }

        let totalSize = CGSize(width: cardWidth, height: setCardH + shadowPad)
        let size = CGSize(width: cardWidth, height: setCardH)
        let k = uiK
        let cornerR = 11 * k
        let safeRightX = max(size.width * 0.55, (self.size.width - max(22 * k, Router.shared.safeInset * 0.55)) - leftEdge)

        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1.25
        fmt.opaque = false
        let renderer = UIGraphicsImageRenderer(size: totalSize, format: fmt)

        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let clip = Self.roundedLeftPath(in: rect, radius: cornerR)
            clip.addClip()

            let handleW: CGFloat = expanded ? 22 * k : 0
            if expanded {
                // Signature osu!lazer bright white left handle tab with subtle '>' chevron
                let handleRect = CGRect(x: 0, y: 0, width: handleW, height: size.height)
                cg.setFillColor(UIColor(white: 0.98, alpha: 0.98).cgColor)
                cg.fill(handleRect)

                let cx = handleW * 0.52
                let cy = size.height * 0.5
                let s = 4.2 * k
                cg.setStrokeColor(UIColor(red: 0.14, green: 0.16, blue: 0.22, alpha: 0.95).cgColor)
                cg.setLineWidth(2.0 * k)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                cg.move(to: CGPoint(x: cx - s * 0.55, y: cy - s))
                cg.addLine(to: CGPoint(x: cx + s * 0.45, y: cy))
                cg.addLine(to: CGPoint(x: cx - s * 0.55, y: cy + s))
                cg.strokePath()
            }

            let textLeft = handleW + 14 * k
            let textMaxW = max(120 * k, safeRightX - textLeft - 8 * k)

            let titleStyle = NSMutableParagraphStyle()
            titleStyle.lineBreakMode = .byTruncatingTail
            let shadow = NSShadow()
            shadow.shadowColor = UIColor(white: 0, alpha: 0.92)
            shadow.shadowOffset = CGSize(width: 0, height: 1.5)
            shadow.shadowBlurRadius = 4.5

            // Line 1: Bold Song Title
            let titleStr = (set.isFavorite ? "★ " : "") + set.displayTitle()
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 19.5 * k, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: titleStyle,
                .shadow: shadow
            ]
            NSString(string: titleStr).draw(
                in: CGRect(x: textLeft, y: 10 * k, width: textMaxW, height: 26 * k),
                withAttributes: titleAttrs
            )

            // Line 2: Artist
            let artistStr = set.displayArtist()
            let artistAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 13.5 * k, weight: .medium),
                .foregroundColor: UIColor(white: 0.94, alpha: 0.88),
                .paragraphStyle: titleStyle,
                .shadow: shadow
            ]
            NSString(string: artistStr).draw(
                in: CGRect(x: textLeft, y: 36.5 * k, width: textMaxW, height: 20 * k),
                withAttributes: artistAttrs
            )

            // Line 3: Status Pill + osu! mode ring + colored vertical difficulty spectrum pills (just like osu!lazer!)
            let rowY = 62 * k
            let pillH = 17.5 * k
            let badgeText = set.isFavorite ? L10n.t("收藏", "Fav") : L10n.t("本地", "Local")
            let badgeBg = set.isFavorite
                ? UIColor(red: 1.00, green: 0.44, blue: 0.68, alpha: 1)
                : UIColor(red: 0.68, green: 0.94, blue: 0.42, alpha: 1)
            let badgeFg = UIColor(red: 0.10, green: 0.12, blue: 0.15, alpha: 1)
            let badgeAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 10.5 * k, weight: .heavy),
                .foregroundColor: badgeFg
            ]
            let badgeSize = NSString(string: badgeText).size(withAttributes: badgeAttrs)
            let badgeW = max(36 * k, badgeSize.width + 14 * k)
            let badgeRect = CGRect(x: textLeft, y: rowY, width: badgeW, height: pillH)
            cg.setFillColor(badgeBg.cgColor)
            UIBezierPath(roundedRect: badgeRect, cornerRadius: pillH / 2).fill()
            NSString(string: badgeText).draw(
                at: CGPoint(x: badgeRect.midX - badgeSize.width / 2, y: badgeRect.midY - badgeSize.height / 2),
                withAttributes: badgeAttrs
            )

            // Crisp mini osu! circle icon
            let ringR = 7.2 * k
            let ringCenter = CGPoint(x: badgeRect.maxX + 10 * k + ringR, y: rowY + pillH / 2)
            cg.setStrokeColor(UIColor(white: 1, alpha: 0.92).cgColor)
            cg.setLineWidth(1.6 * k)
            cg.addArc(center: ringCenter, radius: ringR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.strokePath()
            cg.setFillColor(UIColor(white: 1, alpha: 0.92).cgColor)
            cg.addArc(center: ringCenter, radius: 3.0 * k, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.fillPath()

            // Colored vertical difficulty spectrum pills
            let sortedDiffs = set.diffs.sorted { $0.shown < $1.shown }
            let barW = 5.5 * k
            let barH = 13.5 * k
            let barGap = 3.2 * k
            var barX = ringCenter.x + ringR + 8 * k
            let maxBars = min(14, sortedDiffs.count)
            for idx in 0..<maxBars {
                if barX + barW > safeRightX - 10 * k { break }
                let dStars = sortedDiffs[idx].shown
                let col = Self.lazerStarColor(for: dStars)
                let barRect = CGRect(x: barX, y: rowY + (pillH - barH) / 2, width: barW, height: barH)
                let barPath = UIBezierPath(roundedRect: barRect, cornerRadius: barW / 2)
                cg.setFillColor(col.cgColor)
                barPath.fill()
                if dStars >= 8.3 {
                    barPath.lineWidth = 0.8 * k
                    UIColor(white: 1.0, alpha: 0.55).setStroke()
                    barPath.stroke()
                }
                barX += barW + barGap
            }
            if sortedDiffs.count > maxBars {
                let extraStr = "+\(sortedDiffs.count - maxBars)"
                let extraAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 10.5 * k, weight: .bold),
                    .foregroundColor: UIColor(white: 1, alpha: 0.78)
                ]
                NSString(string: extraStr).draw(at: CGPoint(x: barX + 2 * k, y: rowY + 2 * k), withAttributes: extraAttrs)
            }

            // Crisp border (stronger luminous light-blue/white border when expanded)
            let borderInset = expanded ? 1.0 : 0.5
            let borderPath = Self.roundedLeftPath(in: rect.insetBy(dx: borderInset, dy: borderInset), radius: cornerR)
            borderPath.lineWidth = expanded ? 2.0 * k : 1.0 * k
            (expanded
                ? UIColor(red: 0.78, green: 0.92, blue: 1.0, alpha: 0.92)
                : UIColor(white: 1, alpha: 0.16)).setStroke()
            borderPath.stroke()
        }
        let tex = SKTexture(image: img)
        if setOverlayCache.count > 180 { setOverlayCache.removeAll() }
        setOverlayCache[sig] = tex
        return tex
    }

    private func renderDiffCard(set: SetInfo, diff: DiffInfo, selected: Bool, leftEdge: CGFloat) -> SKTexture {
        let mapKey = "\(set.folder)/\(diff.file)"
        let mods = Mods.saved
        let effectiveStars = AkatsukiPP.attributes(forMapKey: mapKey, mods: mods)?.stars ?? diff.shown
        let bestMark = bestMarkByMap[mapKey]
        let starKey = Int((effectiveStars * 100).rounded())
        let sig = "\(mapKey)|\(starKey)|\(selected)|\(bestMark ?? "-")|\(Int(leftEdge.rounded()))"
        if let cached = diffCardCache[sig] { return cached }

        let totalSize = CGSize(width: cardWidth, height: diffCardH + shadowPad)
        let size = CGSize(width: cardWidth, height: diffCardH)
        let k = uiK
        let cornerR = 10 * k
        let safeRightX = max(size.width * 0.55, (self.size.width - max(22 * k, Router.shared.safeInset * 0.55)) - leftEdge)

        let starCol = Self.lazerStarColor(for: effectiveStars)
        let pillFg = Self.pillTextColor(for: effectiveStars, bg: starCol)

        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1.25
        fmt.opaque = false
        let renderer = UIGraphicsImageRenderer(size: totalSize, format: fmt)

        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size)

            // Baked soft drop shadow beneath difficulty card (casts onto the next card in the staircase!)
            Self.drawBottomCardShadow(in: cg, cardRect: rect, cornerR: cornerR,
                                      shadowPad: selected ? shadowPad : shadowPad * 0.72)

            let clip = Self.roundedLeftPath(in: rect, radius: cornerR)
            clip.addClip()

            // Base horizontal color-tinted card gradient
            let darkBase = UIColor(red: 0.115, green: 0.125, blue: 0.175, alpha: 1)
            let leftTint = Self.blendColor(darkBase, with: starCol, amount: selected ? 0.42 : 0.18)
                .withAlphaComponent(selected ? 0.97 : 0.90)
            let rightTint = Self.blendColor(darkBase, with: starCol, amount: selected ? 0.18 : 0.06)
                .withAlphaComponent(selected ? 0.95 : 0.86)
            let cs = CGColorSpaceCreateDeviceRGB()
            if let grad = CGGradient(colorsSpace: cs, colors: [leftTint.cgColor, rightTint.cgColor] as CFArray, locations: [0, 1]) {
                cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: size.height / 2),
                                      end: CGPoint(x: size.width, y: size.height / 2), options: [])
            }

            // Colored left accent cap (thicker & brighter when selected)
            let capW: CGFloat = selected ? 20 * k : 14 * k
            cg.setFillColor(starCol.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: capW, height: size.height))

            if selected {
                // Crisp inner white indicator triangle/bar on the left cap for instant active-row feedback
                let cx = capW * 0.52
                let cy = size.height * 0.5
                let s = 4.2 * k
                cg.setFillColor(pillFg.withAlphaComponent(0.92).cgColor)
                cg.beginPath()
                cg.move(to: CGPoint(x: cx - s * 0.55, y: cy - s))
                cg.addLine(to: CGPoint(x: cx + s * 0.85, y: cy))
                cg.addLine(to: CGPoint(x: cx - s * 0.55, y: cy + s))
                cg.closePath()
                cg.fillPath()

                // Subtle top gloss shimmer across selected card
                cg.setFillColor(UIColor(white: 1, alpha: 0.14).cgColor)
                cg.fill(CGRect(x: capW, y: 0, width: size.width - capW, height: 1.5 * k))
            }

            let contentRightLimit = safeRightX - 8 * k
            var textLeft = capW + 12 * k

            // Far-left osu!lazer style filled grade capsule pill (when local score exists)
            if let mark = bestMark {
                let gradeText = Self.displayMark(mark)
                let style = Self.gradeBadgeStyle(for: mark)
                let gradeAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 14.5 * k, weight: .heavy),
                    .foregroundColor: style.fg
                ]
                let gSize = NSString(string: gradeText).size(withAttributes: gradeAttrs)
                let gH = 26 * k
                let gW = max(42 * k, gSize.width + 18 * k)
                let gRect = CGRect(x: capW + 10 * k, y: (size.height - gH) / 2, width: gW, height: gH)
                cg.setFillColor(style.bg.cgColor)
                UIBezierPath(roundedRect: gRect, cornerRadius: gH / 2).fill()
                NSString(string: gradeText).draw(
                    at: CGPoint(x: gRect.midX - gSize.width / 2, y: gRect.midY - gSize.height / 2),
                    withAttributes: gradeAttrs
                )
                textLeft = gRect.maxX + 10 * k
            }

            let textMaxW = max(100 * k, contentRightLimit - textLeft)

            // Top line: Bold Difficulty Name + muted "谱师：Creator"
            let topY = 8 * k
            let diffFont = UIFont.systemFont(ofSize: 16.5 * k, weight: .bold)
            let mapperFont = UIFont.systemFont(ofSize: 12 * k, weight: .medium)
            let trunc = NSMutableParagraphStyle()
            trunc.lineBreakMode = .byTruncatingTail

            let fullLine = NSMutableAttributedString(
                string: diff.version,
                attributes: [
                    .font: diffFont,
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: trunc
                ]
            )
            let mapperSuffix = "  \(L10n.t("谱师：", "mapped by "))\(set.creator)"
            fullLine.append(NSAttributedString(
                string: mapperSuffix,
                attributes: [
                    .font: mapperFont,
                    .foregroundColor: UIColor(white: 1, alpha: selected ? 0.78 : 0.62),
                    .paragraphStyle: trunc
                ]
            ))
            fullLine.draw(in: CGRect(x: textLeft, y: topY, width: textMaxW, height: 22 * k))

            // Bottom line: Star rating capsule pill ("★ 6.81") + mini star icons row
            let botY = 33.5 * k
            let pillH = 18.5 * k
            let starStr = String(format: "★ %.2f", effectiveStars)
            let starAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 11.5 * k, weight: .heavy),
                .foregroundColor: pillFg
            ]
            let sSize = NSString(string: starStr).size(withAttributes: starAttrs)
            let pillW = max(56 * k, sSize.width + 16 * k)
            let pillRect = CGRect(x: textLeft, y: botY, width: pillW, height: pillH)
            let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2)
            cg.setFillColor(starCol.cgColor)
            pillPath.fill()
            if effectiveStars >= 8.3 {
                pillPath.lineWidth = 0.9 * k
                UIColor(white: 1.0, alpha: 0.42).setStroke()
                pillPath.stroke()
            }
            NSString(string: starStr).draw(
                at: CGPoint(x: pillRect.midX - sSize.width / 2, y: pillRect.midY - sSize.height / 2),
                withAttributes: starAttrs
            )

            // Mini star icons / dots (1..10) right next to the pill
            let miniStarColor = effectiveStars >= 8.3
                ? UIColor(white: 0.94, alpha: 0.92)
                : starCol
            let starCenterY = botY + pillH / 2
            var sx = pillRect.maxX + 12 * k
            let stepX = 12.5 * k
            let fullStars = Int(effectiveStars)
            let fracStar = effectiveStars - Double(fullStars)
            let maxMini = 10
            for m in 0..<maxMini {
                if sx + 6 * k > contentRightLimit { break }
                if m < fullStars {
                    Self.drawMiniStar(in: cg, center: CGPoint(x: sx, y: starCenterY),
                                      outerR: 5.0 * k, innerR: 2.2 * k, color: miniStarColor)
                } else if m == fullStars && fracStar > 0.15 {
                    let fracScale = CGFloat(0.55 + 0.45 * fracStar)
                    Self.drawMiniStar(in: cg, center: CGPoint(x: sx, y: starCenterY),
                                      outerR: 5.0 * k * fracScale, innerR: 2.2 * k * fracScale,
                                      color: miniStarColor.withAlphaComponent(CGFloat(0.45 + 0.55 * fracStar)))
                } else {
                    cg.setFillColor(miniStarColor.withAlphaComponent(selected ? 0.24 : 0.16).cgColor)
                    cg.addArc(center: CGPoint(x: sx, y: starCenterY), radius: 1.6 * k,
                              startAngle: 0, endAngle: .pi * 2, clockwise: false)
                    cg.fillPath()
                }
                sx += stepX
            }

            // Card border (vivid bright rim when selected, subtle tinted rim when unselected)
            let inset: CGFloat = selected ? 1.2 * k : 0.6 * k
            let borderPath = Self.roundedLeftPath(in: rect.insetBy(dx: inset, dy: inset), radius: cornerR)
            borderPath.lineWidth = selected ? 2.4 * k : 1.0 * k
            let borderColor: UIColor
            if effectiveStars >= 8.3 {
                borderColor = selected
                    ? UIColor(white: 1.0, alpha: 0.88)
                    : UIColor(white: 1, alpha: 0.24)
            } else {
                borderColor = selected
                    ? Self.blendColor(starCol, with: .white, amount: 0.45)
                    : starCol.withAlphaComponent(0.36)
            }
            borderColor.setStroke()
            borderPath.stroke()
        }
        let tex = SKTexture(image: img)
        if diffCardCache.count > 220 { diffCardCache.removeAll() }
        diffCardCache[sig] = tex
        return tex
    }

    /// Computes target X position with osu!lazer mobile staircase cascade + parabolic vertical scroll wedge curve.
    private func targetLeftEdge(for index: Int, rankInSet: Int, y: CGFloat) -> CGFloat {
        let focusY = size.height * 0.48
        let normY = max(-1.15, min(1.15, (y - focusY) / max(1, size.height * 0.52)))
        // Gentle parabolic wedge curve: center card juts slightly left, top/bottom edges curve smoothly inward
        let wedgeCurve = (normY * normY) * 20 * uiK
        // Subtle velocity-responsive parallax during fast flick scrolling
        let velShift = max(-8 * uiK, min(8 * uiK, -velocity * 0.0022))

        switch rows[index] {
        case let .set(set):
            let expanded = (set.folder == selectedSet?.folder)
            let base = expanded ? expandedSetLeftX : collapsedLeftX
            return base + (expanded ? wedgeCurve * 0.45 : wedgeCurve) + velShift
        case let .diff(_, diff):
            let selected = (diff.file == selectedDiff?.file)
            if selected {
                return selectedDiffLeftX + wedgeCurve * 0.30 + velShift * 0.5
            }
            // Diagonal staircase cascade down the difficulty stack (like osu!lazer WedgeCarousel)
            let stairOffset = CGFloat(min(6, max(0, rankInSet))) * 7.5 * uiK
            return diffBaseLeftX + stairOffset + wedgeCurve * 0.55 + velShift
        }
    }

    private func obtainRowEntry(at index: Int, rankInSet: Int, targetLeftEdge: CGFloat) -> RowEntry {
        let row = rows[index]
        let key = rowKey(for: row)
        let rowName = "row\(index)"

        if let entry = rowEntries[key] {
            entry.bannerSprite?.name = rowName
            entry.mainSprite.name = rowName
            switch row {
            case let .set(set):
                let expanded = (set.folder == selectedSet?.folder)
                entry.node.zPosition = expanded ? 2.5 : (1.5 - CGFloat(index) * 0.0005)
                let sig = "\(set.folder)|\(expanded)|\(set.isFavorite)|\(Settings.shared.romanized)|\(Int(targetLeftEdge.rounded()))"
                if entry.overlaySig != sig {
                    entry.overlaySig = sig
                    entry.mainSprite.texture = renderSetOverlay(set: set, expanded: expanded, leftEdge: targetLeftEdge)
                }
            case let .diff(set, diff):
                let selected = (diff.file == selectedDiff?.file)
                entry.node.zPosition = selected ? 3.2 : (2.2 - CGFloat(index) * 0.0005)
                let mapKey = "\(set.folder)/\(diff.file)"
                let effectiveStars = AkatsukiPP.attributes(forMapKey: mapKey, mods: Mods.saved)?.stars ?? diff.shown
                let starKey = Int((effectiveStars * 100).rounded())
                let sig = "\(mapKey)|\(starKey)|\(selected)|\(bestMarkByMap[mapKey] ?? "-")|\(Int(targetLeftEdge.rounded()))"
                if entry.overlaySig != sig {
                    entry.overlaySig = sig
                    entry.mainSprite.texture = renderDiffCard(set: set, diff: diff, selected: selected, leftEdge: targetLeftEdge)
                }
            }
            return entry
        }

        let node = SKNode()
        let entry: RowEntry
        switch row {
        case let .set(set):
            let expanded = (set.folder == selectedSet?.folder)
            node.zPosition = expanded ? 2.5 : (1.5 - CGFloat(index) * 0.0005)
            let bgURL = backgroundURL(for: set)
            let totalH = setCardH + shadowPad
            let bannerSprite = SKSpriteNode(texture: bannerTexture(for: bgURL), size: CGSize(width: cardWidth, height: totalH))
            bannerSprite.name = rowName
            bannerSprite.position = CGPoint(x: 0, y: -shadowPad * 0.5)
            bannerSprite.zPosition = 0
            node.addChild(bannerSprite)

            let overlayTex = renderSetOverlay(set: set, expanded: expanded, leftEdge: targetLeftEdge)
            let overlaySprite = SKSpriteNode(texture: overlayTex, size: CGSize(width: cardWidth, height: totalH))
            overlaySprite.name = rowName
            overlaySprite.position = CGPoint(x: 0, y: -shadowPad * 0.5)
            overlaySprite.zPosition = 0.5
            node.addChild(overlaySprite)

            entry = RowEntry(key: key, node: node, bannerSprite: bannerSprite, mainSprite: overlaySprite)
            entry.bannerPath = bgURL?.path
            entry.overlaySig = "\(set.folder)|\(expanded)|\(set.isFavorite)|\(Settings.shared.romanized)|\(Int(targetLeftEdge.rounded()))"

        case let .diff(set, diff):
            let selected = (diff.file == selectedDiff?.file)
            node.zPosition = selected ? 3.2 : (2.2 - CGFloat(index) * 0.0005)
            let totalH = diffCardH + shadowPad
            let cardTex = renderDiffCard(set: set, diff: diff, selected: selected, leftEdge: targetLeftEdge)
            let cardSprite = SKSpriteNode(texture: cardTex, size: CGSize(width: cardWidth, height: totalH))
            cardSprite.name = rowName
            cardSprite.position = CGPoint(x: 0, y: -shadowPad * 0.5)
            cardSprite.zPosition = 0
            node.addChild(cardSprite)

            entry = RowEntry(key: key, node: node, bannerSprite: nil, mainSprite: cardSprite)
            let mapKey = "\(set.folder)/\(diff.file)"
            let effectiveStars = AkatsukiPP.attributes(forMapKey: mapKey, mods: Mods.saved)?.stars ?? diff.shown
            let starKey = Int((effectiveStars * 100).rounded())
            entry.overlaySig = "\(mapKey)|\(starKey)|\(selected)|\(bestMarkByMap[mapKey] ?? "-")|\(Int(targetLeftEdge.rounded()))"
        }

        list.addChild(node)
        rowEntries[key] = entry
        return entry
    }

    private func firstVisibleRow(minCenter: CGFloat) -> Int {
        var lo = 0, hi = rowCenters.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if rowCenters[mid] < minCenter { lo = mid + 1 } else { hi = mid }
        }
        return max(0, lo - 1)
    }

    private func lastVisibleRow(maxCenter: CGFloat) -> Int {
        var lo = 0, hi = rowCenters.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if rowCenters[mid] > maxCenter { hi = mid - 1 } else { lo = mid }
        }
        return min(rowCenters.count - 1, lo + 1)
    }

    private func layoutRows(dt: CGFloat = 0) {
        guard !rows.isEmpty, rowCenters.count == rows.count else {
            hasActiveRowAnimations = false
            return
        }
        let focusY = size.height * 0.48
        let margin = setCardH + 45
        let minCenter = focusY + scroll - (size.height + margin)
        let maxCenter = focusY + scroll + margin
        let first = firstVisibleRow(minCenter: minCenter)
        let last = lastVisibleRow(maxCenter: maxCenter)

        var activeKeys = Set<RowKey>()
        if first <= last {
            activeKeys.reserveCapacity(last - first + 1)
            for i in first...last { activeKeys.insert(rowKey(for: rows[i])) }
        }
        for (k, entry) in rowEntries where !activeKeys.contains(k) {
            entry.node.removeFromParent()
            rowEntries.removeValue(forKey: k)
        }
        visibleRowIndices.removeAll(keepingCapacity: true)

        guard first <= last else {
            hasActiveRowAnimations = false
            return
        }

        // Advance accordion expand progress smoothly at 120Hz
        var stillAnimating = false
        if let _ = expandingFolder, expandProgress < 1 {
            if dt > 0 {
                expandProgress = min(1, expandProgress + dt / 0.24)
            }
            if expandProgress >= 1 {
                expandingFolder = nil
            } else {
                stillAnimating = true
            }
        }
        // Cubic ease-out curve for crisp osu!lazer accordion unfolding
        let invE = 1 - expandProgress
        let easedExpand = 1 - invE * invE * invE
        let springAlpha = dt > 0 ? min(1, dt * 18) : 1

        // Find rank of each difficulty within its parent song set for staircase cascade
        var diffRankStart = first
        while diffRankStart > 0 {
            if case .diff = rows[diffRankStart] { diffRankStart -= 1 } else { break }
        }
        var currentDiffRank = 0
        for j in diffRankStart..<first {
            if case .diff = rows[j] { currentDiffRank += 1 } else { currentDiffRank = 0 }
        }

        for i in first...last {
            if case .diff = rows[i] {
                currentDiffRank += 1
            } else {
                currentDiffRank = 0
            }

            let targetY = focusY + scroll - rowCenters[i]
            let leftEdge = targetLeftEdge(for: i, rankInSet: currentDiffRank - 1, y: targetY)
            let targetX = leftEdge + cardWidth / 2
            let entry = obtainRowEntry(at: i, rankInSet: currentDiffRank - 1, targetLeftEdge: leftEdge)
            visibleRowIndices[i] = entry.key

            if !entry.initialized {
                entry.initialized = true
                if let folder = expandingFolder, case let .diff(s, _) = rows[i], s.folder == folder, easedExpand < 0.999 {
                    // Accordion unfold: newly expanded difficulties emerge from behind the song card & slide left
                    let stagger = max(0, min(1, (easedExpand - CGFloat(min(5, currentDiffRank - 1)) * 0.045) / 0.78))
                    entry.currentX = targetX + (1 - stagger) * 52 * uiK
                    entry.currentY = expandAnchorY + (targetY - expandAnchorY) * stagger
                    entry.currentAlpha = 0.15 + 0.85 * stagger
                } else {
                    entry.currentX = targetX
                    entry.currentY = targetY
                    entry.currentAlpha = 1
                }
            } else if dt > 0 {
                // Smooth horizontal spring slide & vertical accordion follow
                let dx = targetX - entry.currentX
                let dy = targetY - entry.currentY
                if abs(dx) > 0.25 {
                    entry.currentX += dx * springAlpha
                    stillAnimating = true
                } else {
                    entry.currentX = targetX
                }
                if abs(dy) > 0.25 && expandingFolder != nil {
                    entry.currentY += dy * springAlpha
                    stillAnimating = true
                } else {
                    entry.currentY = targetY
                }
                if entry.currentAlpha < 0.995 {
                    entry.currentAlpha = min(1, entry.currentAlpha + dt * 6.5)
                    stillAnimating = true
                } else {
                    entry.currentAlpha = 1
                }
            } else {
                entry.currentX = targetX
                entry.currentY = targetY
                entry.currentAlpha = 1
            }

            // Touch-press tactile indent & subtle scale feedback
            let pressTarget: CGFloat = entry.pressed ? 1 : 0
            if abs(pressTarget - entry.pressProgress) > 0.01 {
                entry.pressProgress += (pressTarget - entry.pressProgress) * (dt > 0 ? min(1, dt * 24) : 1)
                stillAnimating = true
            } else {
                entry.pressProgress = pressTarget
            }

            let pressShiftX = entry.pressProgress * 7 * uiK
            let pressScale = 1.0 - entry.pressProgress * 0.014
            entry.node.position = CGPoint(x: entry.currentX + pressShiftX, y: entry.currentY)
            if abs(entry.node.xScale - pressScale) > 0.0005 {
                entry.node.setScale(pressScale)
            }
            if abs(entry.node.alpha - entry.currentAlpha) > 0.005 {
                entry.node.alpha = entry.currentAlpha
            }
        }

        hasActiveRowAnimations = stillAnimating
    }

    private func clampScroll() {
        scroll = max(0, min(scroll, rowCenters.last ?? 0))
    }

    private func clampScoreScroll() {
        scoreScroll = max(0, min(scoreScroll, scoreMaxScroll))
        scoreContainer.position.y = scoreScroll
    }

    override func update(_ currentTime: TimeInterval) {
        let dt = lastTime == 0 ? 0 : min(0.05, currentTime - lastTime)
        lastTime = currentTime
        var listMoved = dragging && startedOnList

        if !dragging {
            if let target = scrollTarget {
                let prev = scroll
                scroll += (target - scroll) * min(1, CGFloat(dt) * 11)
                if abs(target - scroll) < 0.4 { scroll = target; scrollTarget = nil }
                if abs(scroll - prev) > 0.05 { listMoved = true }
            } else if abs(velocity) > 3 {
                scroll += velocity * CGFloat(dt)
                velocity *= 0.94
                listMoved = true
            } else if velocity != 0 {
                velocity = 0
                listMoved = true
            }
            if abs(scoreVelocity) > 5 {
                scoreScroll += scoreVelocity * CGFloat(dt)
                scoreVelocity *= 0.92
            }
        }
        clampScroll()
        clampScoreScroll()

        // Idle sleep gate: skip per-frame carousel math when completely at rest (0% idle CPU/GPU overhead)
        if listMoved || needsCarouselLayout || hasActiveRowAnimations {
            needsCarouselLayout = false
            layoutRows(dt: CGFloat(dt))
        }
    }

    // MARK: touches & long-press deletion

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
        longPressTriggered = false
        longPressIndex = nil
        longPressRowIndex = nil
        removeAction(forKey: "scoreLongPress")
        removeAction(forKey: "rowLongPress")

        startedOnScores = scoreAreaRect.contains(p) && !currentScores.isEmpty
        startedOnList = !startedOnScores && p.x > scoreAreaRect.maxX && p.y < size.height - 70

        if startedOnScores {
            let hit = nodes(at: p).compactMap(\.name)
            if let scoreName = hit.first(where: { $0.hasPrefix("scoreRow_") }),
               let idx = Int(scoreName.dropFirst("scoreRow_".count)),
               idx >= 0, idx < currentScores.count {
                longPressIndex = idx
                pressHaptic.prepare()
                highlightScoreCard(at: idx, highlighted: true)
                run(.sequence([
                    .wait(forDuration: 0.45),
                    .run { [weak self] in self?.handleScoreLongPress() }
                ]), withKey: "scoreLongPress")
            }
        } else if startedOnList {
            let hit = nodes(at: p).compactMap(\.name)
            let isButton = hit.contains { !$0.hasPrefix("row") && !$0.hasPrefix("scoreRow_") }
            if !isButton {
                let candidates = hit.compactMap { name -> (Int, CGFloat)? in
                    guard name.hasPrefix("row"), let i = Int(name.dropFirst(3)),
                          let key = visibleRowIndices[i], let entry = rowEntries[key] else { return nil }
                    return (i, abs(entry.node.position.y - p.y))
                }
                if let idx = candidates.min(by: { $0.1 < $1.1 })?.0, idx >= 0, idx < rows.count {
                    longPressRowIndex = idx
                    pressHaptic.prepare()
                    if let key = visibleRowIndices[idx], let entry = rowEntries[key] {
                        entry.pressed = true
                        hasActiveRowAnimations = true
                    }
                    run(.sequence([
                        .wait(forDuration: 0.45),
                        .run { [weak self] in self?.handleRowLongPress() }
                    ]), withKey: "rowLongPress")
                }
            }
        }

        for name in ["selection-mods", "selection-options", "selection-random"] {
            if let b = childNode(withName: name) as? SKSpriteNode, b.contains(p), let over = b.userData?["over"] as? String {
                b.texture = Assets.texture(over)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, let start = touchStart else { return }
        let p = t.location(in: self)
        if hypot(p.x - start.x, p.y - start.y) > 28 {
            cancelScoreLongPress()
        }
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
        cancelScoreLongPress()
        guard let t = touches.first else { return }
        let wasScores = startedOnScores
        let wasLongPress = longPressTriggered
        defer {
            touchStart = nil
            dragging = false
            startedOnScores = false
            startedOnList = false
            longPressTriggered = false
        }
        if wasLongPress { return }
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
        cancelScoreLongPress()
        touchStart = nil
        dragging = false
        startedOnScores = false
        startedOnList = false
        longPressTriggered = false
    }

    private func cancelScoreLongPress() {
        removeAction(forKey: "scoreLongPress")
        removeAction(forKey: "rowLongPress")
        if let rowIdx = longPressRowIndex {
            if let key = visibleRowIndices[rowIdx], let entry = rowEntries[key] {
                entry.pressed = false
                hasActiveRowAnimations = true
            }
            longPressRowIndex = nil
        }
        if let idx = longPressIndex {
            highlightScoreCard(at: idx, highlighted: false)
            longPressIndex = nil
        }
    }

    private func handleRowLongPress() {
        guard let idx = longPressRowIndex, idx >= 0, idx < rows.count, !dragging else { return }
        longPressTriggered = true
        if let key = visibleRowIndices[idx], let entry = rowEntries[key] {
            entry.pressed = false
            hasActiveRowAnimations = true
        }
        longPressRowIndex = nil
        pressHaptic.impactOccurred()
        Sounds.shared.play("menuclick")
        showRowDeleteSheet(for: rows[idx])
    }

    private func showRowDeleteSheet(for row: Row) {
        let titleText: String
        let targetSet: SetInfo
        let targetDiff: DiffInfo?
        switch row {
        case let .set(set):
            targetSet = set
            targetDiff = (selectedSet?.folder == set.folder) ? selectedDiff : nil
            titleText = set.displayTitle()
        case let .diff(set, diff):
            targetSet = set
            targetDiff = diff
            titleText = "\(set.displayTitle()) [\(diff.version)]"
        }

        let sheet = UIAlertController(title: titleText, message: nil, preferredStyle: .actionSheet)

        if let diff = targetDiff {
            sheet.addAction(UIAlertAction(
                title: L10n.t("只删除谱面 [\(diff.version)]", "Delete Difficulty Only [\(diff.version)]"),
                style: .destructive
            ) { [weak self] _ in
                self?.confirmDeleteDifficulty(diff, in: targetSet)
            })
        }

        sheet.addAction(UIAlertAction(
            title: L10n.t("删除歌曲", "Delete Song"),
            style: .destructive
        ) { [weak self] _ in
            self?.confirmDeleteSong(targetSet)
        })

        sheet.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = host?.view
        sheet.popoverPresentationController?.sourceRect = CGRect(
            x: (host?.view.bounds.width ?? 600) * 0.7,
            y: (host?.view.bounds.height ?? 400) * 0.5,
            width: 1, height: 1
        )
        host?.present(sheet, animated: true)
    }

    private func confirmDeleteSong(_ set: SetInfo) {
        let confirm = UIAlertController(
            title: L10n.t("删除歌曲「\(set.displayTitle())」？", "Delete Song \(set.displayTitle())?"),
            message: L10n.t("此操作将从设备中移除整首歌曲及其所有难度谱面。", "This removes the entire song and all its difficulties from your device."),
            preferredStyle: .alert
        )
        confirm.addAction(UIAlertAction(title: L10n.t("删除歌曲", "Delete Song"), style: .destructive) { [weak self] _ in
            if MusicPlayer.shared.set?.folder == set.folder { MusicPlayer.shared.stop() }
            Library.delete(set)
            if self?.selectedSet?.folder == set.folder {
                self?.selectedSet = nil
                self?.selectedDiff = nil
            }
            self?.loaded()
        })
        confirm.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        host?.present(confirm, animated: true)
    }

    private func confirmDeleteDifficulty(_ diff: DiffInfo, in set: SetInfo) {
        let isLast = set.diffs.count <= 1
        let msg = isLast
            ? L10n.t("这是该歌曲的最后一个难度，删除后将同时移除整首歌曲。", "This is the last difficulty in this song. Deleting it will remove the entire song.")
            : L10n.t("仅删除难度「\(diff.version)」，保留歌曲与其它难度。", "Only removes difficulty [\(diff.version)] and keeps the song and other difficulties.")
        let confirm = UIAlertController(
            title: L10n.t("只删除谱面「\(diff.version)」？", "Delete Difficulty [\(diff.version)]?"),
            message: msg,
            preferredStyle: .alert
        )
        confirm.addAction(UIAlertAction(title: L10n.t("删除", "Delete"), style: .destructive) { [weak self] _ in
            if isLast {
                if MusicPlayer.shared.set?.folder == set.folder { MusicPlayer.shared.stop() }
                Library.delete(set)
                if self?.selectedSet?.folder == set.folder {
                    self?.selectedSet = nil
                    self?.selectedDiff = nil
                }
                self?.loaded()
            } else {
                try? FileManager.default.removeItem(at: set.fileURL(diff))
                if self?.selectedDiff?.file == diff.file {
                    self?.selectedDiff = nil
                }
                Library.reload { [weak self] in
                    self?.loaded()
                }
            }
        })
        confirm.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        host?.present(confirm, animated: true)
    }

    private func handleScoreLongPress() {
        guard let idx = longPressIndex, idx >= 0, idx < currentScores.count, !dragging else { return }
        longPressTriggered = true
        highlightScoreCard(at: idx, highlighted: false)
        longPressIndex = nil
        pressHaptic.impactOccurred()
        Sounds.shared.play("menuclick")
        confirmDeleteScore(currentScores[idx], rank: idx + 1)
    }

    private func confirmDeleteScore(_ record: ScoreRecord, rank: Int) {
        let pp = Profile.performance(record)
        let modsText = record.mods.list.isEmpty ? L10n.t("无模组", "No Mod") : record.mods.list.map(\.acronym).joined(separator: " ")
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let dateText = f.string(from: Date(timeIntervalSince1970: record.date))
        let replayNote = ReplayStore.exists(record.replayFile)
            ? L10n.t("及关联的回放文件", " & replay file")
            : ""
        let message = L10n.t("""
        #\(rank)  •  评级 \(Self.displayMark(record.mark))  •  \(String(format: "%.1f pp", pp))
        准确率: \(String(format: "%.2f%%", record.accuracy * 100))  •  连击: \(record.maxCombo)x
        模组: \(modsText)  •  \(dateText)

        将删除此成绩条\(replayNote)，该谱面的历史最高 PP 仍会保留用于计算总 PP。
        """, """
        #\(rank)  •  Rank \(Self.displayMark(record.mark))  •  \(String(format: "%.1f pp", pp))
        Accuracy: \(String(format: "%.2f%%", record.accuracy * 100))  •  Combo: \(record.maxCombo)x
        Mods: \(modsText)  •  \(dateText)

        Removes this score row\(replayNote). Your highest PP on this beatmap will still be kept for total PP.
        """)
        let alert = UIAlertController(title: L10n.t("删除本地成绩与回放？", "Delete Score & Replay?"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.t("删除", "Delete"), style: .destructive) { [weak self] _ in
            ScoreStore.delete(record)
            Sounds.shared.play("menuhit")
            self?.updateScores(preserveScroll: true)
            self?.buildProfileCard()
        })
        alert.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        host?.present(alert, animated: true)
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
            guard name.hasPrefix("row"), let i = Int(name.dropFirst(3)),
                  let key = visibleRowIndices[i], let entry = rowEntries[key] else { return nil }
            return (i, abs(entry.node.position.y - p.y))
        }
        guard let index = candidates.min(by: { $0.1 < $1.1 })?.0 else { return }
        switch rows[index] {
        case let .set(set):
            if set.folder == selectedSet?.folder { if index < rowCenters.count { scrollTarget = rowCenters[index] }; return }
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

    private func localizedSortTitle(_ key: String, fallback: String) -> String {
        switch key {
        case "title": return L10n.t("标题", "Title")
        case "artist": return L10n.t("艺术家", "Artist")
        case "creator": return L10n.t("谱师", "Mapper")
        case "date": return L10n.t("添加日期", "Date added")
        case "difficulty": return L10n.t("难度", "Difficulty")
        case "bpm": return "BPM"
        case "length": return L10n.t("时长", "Length")
        default: return fallback
        }
    }

    private func startPlay() {
        guard let set = selectedSet, let diff = selectedDiff else { return }
        Sounds.shared.play("menuhit")
        do {
            let map = try Beatmap.load(set.fileURL(diff))
            Router.shared.play(map: map, mods: Mods.saved)
        } catch {
            Router.shared.alert(L10n.t("无法加载此难度：\(error.localizedDescription)", "This difficulty can't be loaded: \(error.localizedDescription)"))
        }
    }

    private func pickRandom() {
        guard let set = visible.randomElement() else { return }
        select(set, set.diffs.randomElement())
    }

    private func showMods() {
        let picker = ModsSheetController()
        if let set = selectedSet, let d = selectedDiff {
            picker.previewContext = ModPreviewContext(
                mapKey: "\(set.folder)/\(d.file)",
                cs: d.cs, ar: d.ar, od: d.od, hp: d.hp,
                bpm: d.bpm, baseStars: d.shown
            )
        }
        picker.onChange = { [weak self] in self?.updateModsLabel(); self?.updateInfo(); self?.rebuildRows() }
        host?.present(picker, animated: true)
    }

    private func askSearch() {
        let alert = UIAlertController(
            title: L10n.t("搜索谱面", "Search"),
            message: L10n.t("输入曲名、艺术家、谱师、标签或难度名", "Title, artist, mapper, tags or difficulty name"),
            preferredStyle: .alert
        )
        alert.addTextField { [query = self.query] in
            $0.text = query
            $0.autocapitalizationType = .none
            $0.clearButtonMode = .whileEditing
            $0.returnKeyType = .search
        }
        alert.addAction(UIAlertAction(title: L10n.t("搜索", "Search"), style: .default) { [weak self, weak alert] _ in
            self?.query = alert?.textFields?.first?.text ?? ""
            self?.reload()
            if let first = self?.visible.first, self?.visible.contains(where: { $0.folder == self?.selectedSet?.folder }) == false {
                self?.select(first, first.diffs.first)
            }
        })
        alert.addAction(UIAlertAction(title: L10n.t("清除", "Clear"), style: .destructive) { [weak self] _ in
            self?.query = ""
            self?.reload()
        })
        alert.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        host?.present(alert, animated: true)
    }

    private func askSort() {
        let sheet = UIAlertController(title: L10n.t("排序方式", "Sort by"), message: nil, preferredStyle: .actionSheet)
        let current = Settings.shared.string("sortKey")
        for (key, title) in sorts {
            let label = localizedSortTitle(key, fallback: title)
            sheet.addAction(UIAlertAction(title: (key == current ? "\u{2713} " : "") + label, style: .default) { [weak self] _ in
                Settings.shared.set(key, "sortKey")
                self?.reload()
            })
        }
        sheet.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = host?.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: (host?.view.bounds.width ?? 800) - 150, y: 40, width: 1, height: 1)
        host?.present(sheet, animated: true)
    }

    private func showOptions() {
        guard let set = selectedSet else { return }
        let sheet = UIAlertController(title: set.displayTitle(), message: L10n.t("谱面选项", "Beatmap options"), preferredStyle: .actionSheet)
        let favTitle = set.isFavorite
            ? L10n.t("移出收藏夹", "Remove from favourites")
            : L10n.t("添加到收藏夹", "Add to favourites")
        sheet.addAction(UIAlertAction(title: favTitle, style: .default) { [weak self] _ in
            set.isFavorite.toggle()
            self?.reload()
            if let s = self?.selectedSet { self?.select(s, self?.selectedDiff, playMusic: false) }
        })
        let offsetTitle = L10n.t("音频偏移（当前 \(set.offset) ms）", "Audio offset (now \(set.offset) ms)")
        sheet.addAction(UIAlertAction(title: offsetTitle, style: .default) { [weak self] _ in
            let alert = UIAlertController(
                title: L10n.t("此谱面音频偏移", "Offset for this beatmap"),
                message: L10n.t("单位为毫秒（ms），正数表示物件延后出现。", "Milliseconds. Positive means notes appear later."),
                preferredStyle: .alert
            )
            alert.addTextField { $0.text = "\(set.offset)"; $0.keyboardType = .numbersAndPunctuation }
            alert.addAction(UIAlertAction(title: L10n.t("保存", "Save"), style: .default) { _ in
                set.offset = max(-500, min(500, Int(alert.textFields?.first?.text ?? "") ?? 0))
            })
            alert.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
            self?.host?.present(alert, animated: true)
        })
        sheet.addAction(UIAlertAction(title: L10n.t("删除谱面", "Delete beatmap"), style: .destructive) { [weak self] _ in
            let confirm = UIAlertController(
                title: L10n.t("删除「\(set.displayTitle())」？", "Delete \(set.displayTitle())?"),
                message: L10n.t("此操作将从设备中移除该谱面。", "This removes it from your device."),
                preferredStyle: .alert
            )
            confirm.addAction(UIAlertAction(title: L10n.t("删除", "Delete"), style: .destructive) { _ in
                if MusicPlayer.shared.set?.folder == set.folder { MusicPlayer.shared.stop() }
                Library.delete(set)
                self?.selectedSet = nil
                self?.selectedDiff = nil
                self?.loaded()
            })
            confirm.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
            self?.host?.present(confirm, animated: true)
        })
        sheet.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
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
            Router.shared.alert(L10n.t("导入失败：\(error.localizedDescription)", "Import failed: \(error.localizedDescription)"))
        }
    }
}
