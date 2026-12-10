import UIKit
import UniformTypeIdentifiers

private func starColour(_ stars: Double) -> UIColor {
    let t = CGFloat(min(1, max(0, stars / 8)))
    return UIColor(hue: 0.6 - 0.6 * t, saturation: 0.75, brightness: 0.95, alpha: 1)
}

private func formatLength(_ ms: Double) -> String {
    let s = Int(ms / 1000)
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// Beatmap selection: search, sort, sets with difficulties, per-beatmap options, mods, scores, live background.
final class SongSelectController: UIViewController, UITableViewDataSource, UITableViewDelegate,
                                  UISearchBarDelegate, UIDocumentPickerDelegate {
    private enum Row { case set(SetInfo), diff(SetInfo, DiffInfo) }

    private var visible: [SetInfo] = []
    private var rows: [Row] = []
    private var selectedSet: SetInfo?
    private var selectedDiff: DiffInfo?
    private var query = ""

    private let background = UIImageView()
    private let nextBackground = UIImageView()
    private let table = UITableView(frame: .zero, style: .plain)
    private let search = UISearchBar()
    private let infoTitle = UILabel(), infoArtist = UILabel(), infoMapper = UILabel(), infoDiff = UILabel()
    private let infoStats = UILabel(), infoScores = UILabel()
    private let modsButton = UIButton(type: .system)
    private var shownBackground: String?

    private let sorts: [(String, String)] = [("title", "Title"), ("artist", "Artist"), ("creator", "Mapper"),
                                             ("date", "Date added"), ("difficulty", "Difficulty"),
                                             ("bpm", "BPM"), ("length", "Length")]

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }

    // MARK: setup

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        for iv in [background, nextBackground] {
            iv.contentMode = .scaleAspectFill
            iv.clipsToBounds = true
            iv.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(iv)
            NSLayoutConstraint.activate([iv.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                                         iv.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                                         iv.topAnchor.constraint(equalTo: view.topAnchor),
                                         iv.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        }
        nextBackground.alpha = 0
        let dim = UIView()
        dim.backgroundColor = UIColor(white: 0, alpha: 0.55)
        dim.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(dim)
        NSLayoutConstraint.activate([dim.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                                     dim.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                                     dim.topAnchor.constraint(equalTo: view.topAnchor),
                                     dim.bottomAnchor.constraint(equalTo: view.bottomAnchor)])

        // Top bar
        let back = bar("chevron.left", "Back") { Router.shared.showMenu() }
        let modsIcon = UIButton(type: .system)
        modsIcon.setImage(UIImage(named: "selection-mods")?.withRenderingMode(.alwaysOriginal), for: .normal)
        modsIcon.addAction(UIAction { [weak self] _ in self?.showMods() }, for: .touchUpInside)
        let random = UIButton(type: .system)
        random.setImage(UIImage(named: "selection-random")?.withRenderingMode(.alwaysOriginal), for: .normal)
        random.addAction(UIAction { [weak self] _ in self?.pickRandom() }, for: .touchUpInside)
        let options = UIButton(type: .system)
        options.setImage(UIImage(named: "selection-options")?.withRenderingMode(.alwaysOriginal), for: .normal)
        options.addAction(UIAction { [weak self] _ in self?.showOptions() }, for: .touchUpInside)
        modsButton.setTitleColor(.white, for: .normal)
        modsButton.titleLabel?.font = .systemFont(ofSize: 12, weight: .bold)
        let sort = bar("arrow.up.arrow.down", "Sort") { }
        sort.menu = sortMenu(); sort.showsMenuAsPrimaryAction = true
        let fav = bar(Settings.shared.bool("favoritesOnly") ? "star.fill" : "star", nil) { }
        fav.addAction(UIAction { [weak self, weak fav] _ in
            let on = !Settings.shared.bool("favoritesOnly")
            Settings.shared.set(on, "favoritesOnly")
            fav?.setImage(UIImage(systemName: on ? "star.fill" : "star"), for: .normal)
            self?.reload()
        }, for: .touchUpInside)
        let imp = bar("square.and.arrow.down", "Import") { [weak self] in self?.importFile() }
        let dl = bar("icloud.and.arrow.down", "Download") { Router.shared.showDownloader() }
        let set = bar("gearshape", nil) { Router.shared.showSettings() }

        search.placeholder = "Search title, artist, mapper, tags, difficulty"
        search.searchBarStyle = .minimal
        search.autocapitalizationType = .none
        search.delegate = self
        search.searchTextField.textColor = .white

        let top = UIStackView(arrangedSubviews: [back, search, sort, fav, imp, dl, set])
        top.spacing = 8
        top.alignment = .center
        top.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(top)

        // Left: info panel
        let left = UIStackView()
        left.axis = .vertical
        left.spacing = 6
        left.translatesAutoresizingMaskIntoConstraints = false
        infoTitle.font = .systemFont(ofSize: 24, weight: .bold)
        infoArtist.font = .systemFont(ofSize: 17, weight: .medium)
        infoMapper.font = .systemFont(ofSize: 13)
        infoDiff.font = .systemFont(ofSize: 17, weight: .semibold)
        infoStats.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        infoScores.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        for l in [infoTitle, infoArtist, infoMapper, infoDiff, infoStats, infoScores] {
            l.textColor = .white
            l.numberOfLines = 0
        }
        infoMapper.textColor = UIColor(white: 1, alpha: 0.7)
        infoScores.textColor = UIColor(white: 1, alpha: 0.85)

        let play = UIButton(type: .system)
        play.setTitle("Play", for: .normal)
        play.titleLabel?.font = .systemFont(ofSize: 22, weight: .bold)
        play.setTitleColor(.white, for: .normal)
        play.backgroundColor = UIColor(red: 1, green: 0.4, blue: 0.67, alpha: 1)
        play.layer.cornerRadius = 12
        play.heightAnchor.constraint(equalToConstant: 52).isActive = true
        play.addAction(UIAction { [weak self] _ in self?.startPlay() }, for: .touchUpInside)

        let buttons = UIStackView(arrangedSubviews: [modsIcon, modsButton, random, options])
        buttons.spacing = 10
        buttons.alignment = .center
        for b in [modsIcon, random, options] {
            b.widthAnchor.constraint(equalToConstant: 56).isActive = true
            b.heightAnchor.constraint(equalToConstant: 56).isActive = true
            b.imageView?.contentMode = .scaleAspectFit
        }
        [infoTitle, infoArtist, infoMapper, infoDiff, infoStats, infoScores, buttons, play].forEach { left.addArrangedSubview($0) }
        left.setCustomSpacing(14, after: infoMapper)
        left.setCustomSpacing(14, after: infoStats)
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(left)
        view.addSubview(scroll)

        table.dataSource = self
        table.delegate = self
        table.backgroundColor = .clear
        table.separatorStyle = .none
        table.rowHeight = UITableView.automaticDimension
        table.estimatedRowHeight = 64
        table.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(table)

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            top.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 16),
            scroll.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8),
            scroll.widthAnchor.constraint(equalTo: g.widthAnchor, multiplier: 0.38),
            left.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            left.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            left.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            left.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            table.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 4),
            table.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: 12),
            table.trailingAnchor.constraint(equalTo: g.trailingAnchor),
            table.bottomAnchor.constraint(equalTo: g.bottomAnchor)])
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true

        updateModsLabel()
        MusicPlayer.shared.onChange = { [weak self] in self?.musicChanged() }
        Library.ensureLoaded { [weak self] in self?.loaded() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MusicPlayer.shared.onChange = { [weak self] in self?.musicChanged() }
    }

    private func bar(_ symbol: String, _ title: String?, _ action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: symbol)
        config.title = title
        config.imagePadding = 4
        config.baseForegroundColor = .white
        let b = UIButton(configuration: config)
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        b.setContentHuggingPriority(.required, for: .horizontal)
        return b
    }

    private func sortMenu() -> UIMenu {
        UIMenu(title: "Sort by", children: sorts.map { key, title in
            UIAction(title: title, state: Settings.shared.string("sortKey") == key ? .on : .off) { [weak self] _ in
                Settings.shared.set(key, "sortKey")
                self?.reload()
                if let sort = self?.view.subviews.compactMap({ $0 as? UIStackView }).first?.arrangedSubviews[2] as? UIButton {
                    sort.menu = self?.sortMenu()
                }
            }
        })
    }

    // MARK: data

    private func loaded() {
        // Restore the song that is playing, otherwise the last selection.
        let music = MusicPlayer.shared
        let folder = music.set?.folder ?? UserDefaults.standard.string(forKey: "lastSet")
        reload()
        if let folder, let set = Library.sets.first(where: { $0.folder == folder }) {
            let name = music.diff?.file ?? UserDefaults.standard.string(forKey: "lastDiff")
            select(set, set.diffs.first { $0.file == name } ?? set.diffs.first, playMusic: music.set == nil)
        } else if let first = visible.first {
            select(first, first.diffs.first, playMusic: true)
        } else {
            infoTitle.text = "No beatmaps yet"
            infoArtist.text = "Use Import or Download to add some."
        }
    }

    private func reload() {
        let favourites = Settings.shared.bool("favoritesOnly")
        let words = query.lowercased().split(separator: " ").map(String.init)
        var list = Library.sets.filter { set in
            if favourites && !set.isFavorite { return false }
            if words.isEmpty { return true }
            let hay = ([set.title, set.artist, set.titleUnicode, set.artistUnicode, set.creator, set.tags]
                       + set.diffs.map(\.version)).joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
        switch Settings.shared.string("sortKey") {
        case "artist": list.sort { $0.displayArtist().localizedCaseInsensitiveCompare($1.displayArtist()) == .orderedAscending }
        case "creator": list.sort { $0.creator.localizedCaseInsensitiveCompare($1.creator) == .orderedAscending }
        case "date": list.sort { $0.added > $1.added }
        case "difficulty": list.sort { $0.maxStars < $1.maxStars }
        case "bpm": list.sort { ($0.diffs.first?.bpm ?? 0) < ($1.diffs.first?.bpm ?? 0) }
        case "length": list.sort { ($0.diffs.first?.length ?? 0) < ($1.diffs.first?.length ?? 0) }
        default: list.sort { $0.displayTitle().localizedCaseInsensitiveCompare($1.displayTitle()) == .orderedAscending }
        }
        visible = list
        rebuildRows()
    }

    private func rebuildRows() {
        rows = []
        for set in visible {
            rows.append(.set(set))
            if set.folder == selectedSet?.folder {
                set.diffs.sorted { $0.stars < $1.stars }.forEach { rows.append(.diff(set, $0)) }
            }
        }
        table.reloadData()
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange text: String) { query = text; reload() }
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }

    // MARK: selection

    private func select(_ set: SetInfo, _ diff: DiffInfo?, playMusic: Bool = true) {
        let setChanged = set.folder != selectedSet?.folder
        selectedSet = set
        selectedDiff = diff
        UserDefaults.standard.set(set.folder, forKey: "lastSet")
        UserDefaults.standard.set(diff?.file, forKey: "lastDiff")
        if playMusic, let diff { MusicPlayer.shared.play(set: set, diff: diff) }
        updateInfo()
        setBackground(diff.flatMap { set.backgroundURL($0) })
        rebuildRows()
        if setChanged, let index = rows.firstIndex(where: { if case let .set(s) = $0 { return s.folder == set.folder } else { return false } }) {
            table.scrollToRow(at: IndexPath(row: index, section: 0), at: .middle, animated: true)
        }
    }

    private func musicChanged() {
        // Music moved on to another song (auto-advance or the menu controls): follow it.
        let music = MusicPlayer.shared
        guard let set = music.set, set.folder != selectedSet?.folder,
              let current = Library.sets.first(where: { $0.folder == set.folder }) else { return }
        select(current, music.diff.flatMap { d in current.diffs.first { $0.file == d.file } } ?? current.diffs.first, playMusic: false)
    }

    private func setBackground(_ url: URL?) {
        let key = url?.path ?? ""
        guard key != shownBackground else { return }
        shownBackground = key
        nextBackground.image = url.flatMap { UIImage(contentsOfFile: $0.path) } ?? UIImage(named: "menu-background")
        UIView.animate(withDuration: 0.45, animations: { self.nextBackground.alpha = 1 }) { _ in
            self.background.image = self.nextBackground.image
            self.nextBackground.alpha = 0
        }
    }

    private func updateInfo() {
        guard let set = selectedSet else { return }
        infoTitle.text = set.displayTitle()
        infoArtist.text = set.displayArtist()
        infoMapper.text = "Mapped by \(set.creator)"
        guard let d = selectedDiff else { return }
        let mods = Mods.saved
        let preview = Difficulty(map: Beatmap.stub(cs: d.cs, ar: d.ar, od: d.od, hp: d.hp), mods: mods)
        let mark = d.estimated ? "~" : ""
        infoDiff.text = "\(d.version)   \(mark)\(String(format: "%.2f", d.stars))\u{2605}"
        infoDiff.textColor = starColour(d.stars)
        let rate = mods.rate
        infoStats.text = String(format: "CS %.1f  AR %.1f  OD %.1f  HP %.1f\nBPM %.0f   Length %@\nCircles %d  Sliders %d  Spinners %d",
                                preview.cs, preview.ar, preview.od, preview.hp, d.bpm * rate,
                                formatLength(d.length / rate), d.circles, d.sliders, d.spinners)
        let scores = ScoreStore.scores(for: "\(set.folder)/\(d.file)")
        if scores.isEmpty {
            infoScores.text = "No local scores yet."
        } else {
            infoScores.text = "Local scores\n" + scores.prefix(5).enumerated().map { i, s in
                "\(i + 1). \(s.mark.padding(toLength: 2, withPad: " ", startingAt: 0)) \(String(format: "%8d", s.score))  \(String(format: "%.2f%%", s.accuracy * 100))  \(s.maxCombo)x \(s.mods.list.map(\.acronym).joined())"
            }.joined(separator: "\n")
        }
    }

    private func updateModsLabel() {
        let list = Mods.saved.summaryText
        modsButton.setTitle(list.isEmpty ? "No mods" : list, for: .normal)
    }

    // MARK: table

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.backgroundColor = .clear
        var content = UIListContentConfiguration.subtitleCell()
        let card = UIView()
        card.layer.cornerRadius = 10
        switch rows[indexPath.row] {
        case let .set(set):
            let selected = set.folder == selectedSet?.folder
            content.text = (set.isFavorite ? "\u{2605} " : "") + set.displayTitle()
            content.secondaryText = "\(set.displayArtist())  //  \(set.creator)"
            content.textProperties.color = .white
            content.textProperties.font = .systemFont(ofSize: 18, weight: .semibold)
            content.secondaryTextProperties.color = UIColor(white: 1, alpha: 0.75)
            card.backgroundColor = selected ? UIColor(red: 0.25, green: 0.3, blue: 0.45, alpha: 0.9) : UIColor(white: 0.1, alpha: 0.7)
        case let .diff(_, diff):
            let selected = diff.file == selectedDiff?.file
            content.text = diff.version
            content.secondaryText = "\(diff.estimated ? "~" : "")\(String(format: "%.2f", diff.stars))\u{2605}   CS\(String(format: "%.1f", diff.cs)) AR\(String(format: "%.1f", diff.ar)) OD\(String(format: "%.1f", diff.od))"
            content.textProperties.color = .white
            content.secondaryTextProperties.color = starColour(diff.stars)
            content.directionalLayoutMargins.leading = 40
            card.backgroundColor = selected ? UIColor(red: 0.55, green: 0.3, blue: 0.5, alpha: 0.9) : UIColor(white: 0.15, alpha: 0.7)
        }
        cell.contentConfiguration = content
        cell.backgroundView = card
        cell.selectionStyle = .none
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        switch rows[indexPath.row] {
        case let .set(set):
            guard set.folder != selectedSet?.folder else { return }
            let remembered = UserDefaults.standard.string(forKey: "diff.\(set.folder)")
            select(set, set.diffs.first { $0.file == remembered } ?? set.diffs.sorted { $0.stars < $1.stars }.first)
        case let .diff(set, diff):
            if diff.file == selectedDiff?.file { startPlay(); return }
            UserDefaults.standard.set(diff.file, forKey: "diff.\(set.folder)")
            select(set, diff)
        }
    }

    // MARK: actions

    private func startPlay() {
        guard let set = selectedSet, let diff = selectedDiff else { return }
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
        if let set = selectedSet, let d = selectedDiff {
            picker.previewContext = ModPreviewContext(
                mapKey: "\(set.folder)/\(d.file)",
                cs: d.cs, ar: d.ar, od: d.od, hp: d.hp,
                bpm: d.bpm, baseStars: d.shown
            )
        }
        picker.onChange = { [weak self] in self?.updateModsLabel(); self?.updateInfo() }
        present(picker, animated: true)
    }

    private func showOptions() {
        guard let set = selectedSet else { return }
        let sheet = UIAlertController(title: set.displayTitle(), message: "Beatmap options", preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: set.isFavorite ? "Remove from favourites" : "Add to favourites", style: .default) { [weak self] _ in
            set.isFavorite.toggle()
            self?.reload()
        })
        sheet.addAction(UIAlertAction(title: "Audio offset (now \(set.offset) ms)", style: .default) { [weak self] _ in
            let alert = UIAlertController(title: "Offset for this beatmap", message: "Milliseconds. Positive means notes appear later.", preferredStyle: .alert)
            alert.addTextField { $0.text = "\(set.offset)"; $0.keyboardType = .numbersAndPunctuation }
            alert.addAction(UIAlertAction(title: "Save", style: .default) { _ in
                set.offset = max(-500, min(500, Int(alert.textFields?.first?.text ?? "") ?? 0))
            })
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            self?.present(alert, animated: true)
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
            self?.present(confirm, animated: true)
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: 160, y: view.bounds.height - 120, width: 1, height: 1)
        present(sheet, animated: true)
    }

    private func importFile() {
        let types = [UTType(filenameExtension: "osz") ?? .zip, .zip]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        present(picker, animated: true)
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

/// Mod selection sheet.
final class ModPickerController: UIViewController {
    var onChange: () -> Void = {}
    private var mods = Mods.saved
    private var buttons: [ModKind: UIButton] = [:]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.08, alpha: 1)
        let title = UILabel()
        title.text = "Mods"
        title.font = .systemFont(ofSize: 22, weight: .bold)
        title.textColor = .white
        let note = UILabel()
        note.text = "Relax is on by default. Turn it off to tap the circles yourself. Relax and Autoplay never change the score multiplier."
        note.font = .systemFont(ofSize: 13)
        note.numberOfLines = 0
        note.textColor = UIColor(white: 1, alpha: 0.65)
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 12
        let kinds = ModKind.allCases
        for chunk in stride(from: 0, to: kinds.count, by: 4).map({ Array(kinds[$0..<min($0 + 4, kinds.count)]) }) {
            let row = UIStackView()
            row.distribution = .fillEqually
            row.spacing = 12
            for kind in chunk {
                let b = UIButton(type: .system)
                var config = UIButton.Configuration.plain()
                config.image = UIImage(named: kind.icon)?.withRenderingMode(.alwaysOriginal)
                config.title = kind.title
                config.imagePlacement = .top
                config.baseForegroundColor = .white
                config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .systemFont(ofSize: 12); return a }
                b.configuration = config
                b.layer.cornerRadius = 12
                b.heightAnchor.constraint(equalToConstant: 96).isActive = true
                b.addAction(UIAction { [weak self] _ in self?.toggle(kind) }, for: .touchUpInside)
                buttons[kind] = b
                row.addArrangedSubview(b)
            }
            while row.arrangedSubviews.count < 4 { row.addArrangedSubview(UIView()) }
            grid.addArrangedSubview(row)
        }
        let done = UIButton(type: .system)
        done.setTitle("Done", for: .normal)
        done.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        let multiplier = UILabel()
        multiplier.tag = 7
        multiplier.textColor = .white
        multiplier.font = .monospacedSystemFont(ofSize: 15, weight: .semibold)
        let stack = UIStackView(arrangedSubviews: [title, note, grid, multiplier, done])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 24),
                                     stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
                                     stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)])
        refresh()
    }

    private func toggle(_ kind: ModKind) {
        mods.toggle(kind)
        Mods.saved = mods
        refresh()
        onChange()
    }

    private func refresh() {
        for (kind, b) in buttons {
            b.backgroundColor = mods.has(kind) ? UIColor(red: 1, green: 0.4, blue: 0.67, alpha: 0.85) : UIColor(white: 0.18, alpha: 1)
        }
        // Relax and Autoplay are multiplier 1, so toggling them never moves the score multiplier.
        (view.viewWithTag(7) as? UILabel)?.text = String(format: "Score multiplier: x%.2f", mods.multiplier)
    }
}
