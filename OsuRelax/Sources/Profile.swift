import UIKit

/// Local "fake profile" shown on the main menu: a name, a square icon, and stats worked out from your own plays.
enum Profile {
    static var name: String {
        get { let n = Settings.shared.string("profileName"); return n.isEmpty ? "Player" : n }
        set { Settings.shared.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), "profileName") }
    }

    private static var iconURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("profile-icon.png")
    }

    static var icon: UIImage? { UIImage(contentsOfFile: iconURL.path) }

    /// Stores a square icon (already cropped by the picker), downsized to 256 px.
    static func setIcon(_ image: UIImage?) {
        guard let image else { try? FileManager.default.removeItem(at: iconURL); return }
        let side = min(image.size.width, image.size.height)
        let crop = CGRect(x: (image.size.width - side) / 2, y: (image.size.height - side) / 2, width: side, height: side)
        let target = CGSize(width: 256, height: 256)
        let renderer = UIGraphicsImageRenderer(size: target)
        let square = renderer.image { _ in
            image.draw(in: CGRect(x: -crop.minX * 256 / side, y: -crop.minY * 256 / side,
                                  width: image.size.width * 256 / side, height: image.size.height * 256 / side))
        }
        try? square.pngData()?.write(to: iconURL)
    }

    struct Stats { var pp: Double; var accuracy: Double; var plays: Int }

    struct BPEntry {
        let rank: Int
        let record: ScoreRecord
        let stars: Double
        let rawPP: Double
        let fcPP: Double
        let ssPP: Double
        let weight: Double
        let weightedPP: Double
        let displayTitle: String
        let diffName: String
    }

    /// Weighted like osu!: each map's best-PP play, strongest first, each worth 95% of the previous.
    static func stats() -> Stats {
        let ranked = ScoreStore.bestByPPPerMap()
        guard !ranked.isEmpty else { return Stats(pp: 0, accuracy: 1, plays: 0) }
        var pp = 0.0, acc = 0.0, weights = 0.0
        for (i, record) in ranked.enumerated() {
            let w = pow(0.95, Double(i))
            pp += performance(record) * w
            acc += record.accuracy * w
            weights += w
        }
        return Stats(pp: pp, accuracy: acc / max(1e-9, weights), plays: ScoreStore.count)
    }

    /// Looks up cached star rating from Library when an older record did not store one.
    static func resolvedStars(forMapKey key: String) -> Double? {
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return Library.sets.first { $0.folder == parts[0] }?
            .diffs.first { $0.file == parts[1] }?.stars
    }

    /// Mod multiplier for local PP estimates (accounts for speed rate, HR, HD, NF).
    static func modMultiplier(_ mods: Mods) -> Double {
        var m = pow(max(0.5, mods.rate), 1.5)
        if mods.has(.hardRock) { m *= 1.12 }
        if mods.has(.hidden) { m *= 1.06 }
        if mods.has(.noFail) { m *= 0.90 }
        return m
    }

    /// Local performance estimate from star rating, accuracy, misses and mods.
    static func performance(stars: Double, accuracy: Double, misses: Int, mods: Mods) -> Double {
        let s = max(0, stars)
        let acc = max(0, min(1, accuracy))
        return 12 * s * s * pow(acc, 6) * pow(0.97, Double(max(0, misses))) * modMultiplier(mods)
    }

    static func performance(_ r: ScoreRecord) -> Double {
        let stars = r.stars ?? resolvedStars(forMapKey: r.map) ?? 3
        return performance(stars: stars, accuracy: r.accuracy, misses: r.misses, mods: r.mods)
    }

    /// Accuracy if every miss had been hit as a 300.
    static func fcAccuracy(n300: Int, n100: Int, n50: Int, misses: Int, fallback: Double = 1.0) -> Double {
        let total = n300 + n100 + n50 + misses
        guard total > 0 else { return max(0, min(1, fallback)) }
        let fc300 = n300 + misses
        return Double(300 * fc300 + 100 * n100 + 50 * n50) / Double(300 * total)
    }

    /// Estimated PP if the play had been a Full Combo (all misses converted to 300s).
    static func fcPerformance(stars: Double, n300: Int, n100: Int, n50: Int, misses: Int,
                              accuracy: Double, mods: Mods) -> Double {
        let fcAcc = fcAccuracy(n300: n300, n100: n100, n50: n50, misses: misses, fallback: accuracy)
        return performance(stars: stars, accuracy: fcAcc, misses: 0, mods: mods)
    }

    static func fcPerformance(_ r: ScoreRecord) -> Double {
        let stars = r.stars ?? resolvedStars(forMapKey: r.map) ?? 3
        return fcPerformance(stars: stars, n300: r.n300, n100: r.n100, n50: r.n50,
                             misses: r.misses, accuracy: r.accuracy, mods: r.mods)
    }

    static func ssPerformance(stars: Double, mods: Mods) -> Double {
        performance(stars: stars, accuracy: 1.0, misses: 0, mods: mods)
    }

    /// Ranked BP list (one best-PP score per beatmap difficulty, strongest first).
    static func bestPerformances() -> [BPEntry] {
        let ranked = ScoreStore.bestByPPPerMap()
        return ranked.enumerated().map { index, r in
            let stars = r.stars ?? resolvedStars(forMapKey: r.map) ?? 3
            let raw = performance(stars: stars, accuracy: r.accuracy, misses: r.misses, mods: r.mods)
            let fc = fcPerformance(stars: stars, n300: r.n300, n100: r.n100, n50: r.n50,
                                   misses: r.misses, accuracy: r.accuracy, mods: r.mods)
            let ss = ssPerformance(stars: stars, mods: r.mods)
            let w = pow(0.95, Double(index))
            let (title, diff) = resolveTitleAndDiff(for: r)
            return BPEntry(
                rank: index + 1,
                record: r,
                stars: stars,
                rawPP: raw,
                fcPP: fc,
                ssPP: ss,
                weight: w,
                weightedPP: raw * w,
                displayTitle: title,
                diffName: diff
            )
        }
    }

    /// 1-based BP rank of the beatmap key if present in the BP list.
    static func bpRank(forMapKey key: String) -> Int? {
        let ranked = ScoreStore.bestByPPPerMap()
        guard let idx = ranked.firstIndex(where: { $0.map == key }) else { return nil }
        return idx + 1
    }

    private static func resolveTitleAndDiff(for record: ScoreRecord) -> (String, String) {
        let parts = record.map.split(separator: "/", maxSplits: 1).map(String.init)
        let folder = parts.first ?? ""
        let file = parts.count > 1 ? parts[1] : record.map
        let parsedDiff = extractBracketedDiff(from: file)

        if let set = Library.sets.first(where: { $0.folder == folder }) {
            let song = "\(set.displayArtist()) - \(set.displayTitle())"
            return (song, parsedDiff ?? file.replacingOccurrences(of: ".osu", with: ""))
        }

        if let saved = record.title, !saved.isEmpty {
            if let open = saved.lastIndex(of: "["), let close = saved.lastIndex(of: "]"), open < close {
                let song = String(saved[..<open]).trimmingCharacters(in: .whitespaces)
                let diff = String(saved[saved.index(after: open)..<close])
                if !song.isEmpty { return (song, diff) }
            }
            return (saved, parsedDiff ?? "")
        }

        let base = file.replacingOccurrences(of: ".osu", with: "")
        if let diff = parsedDiff, let open = base.lastIndex(of: "[") {
            let song = String(base[..<open]).trimmingCharacters(in: .whitespaces)
            return (song.isEmpty ? base : song, diff)
        }
        return (base, "")
    }

    private static func extractBracketedDiff(from filename: String) -> String? {
        let base = filename.replacingOccurrences(of: ".osu", with: "")
        guard let open = base.lastIndex(of: "["), let close = base.lastIndex(of: "]"), open < close else { return nil }
        let inside = String(base[base.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
        return inside.isEmpty ? nil : inside
    }
}

// MARK: - Best Performance (BP) List UI

final class BestPerformanceController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let fromMenu: Bool
    private let tableView = UITableView(frame: .zero, style: .plain)
    private var entries: [Profile.BPEntry] = []
    private let emptyLabel = UILabel()

    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    init(fromMenu: Bool = true) {
        self.fromMenu = fromMenu
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.t("BP 排行榜", "Best Performance (BP)")
        view.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1)

        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = UIColor(red: 0.09, green: 0.10, blue: 0.15, alpha: 1)
        navAppearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        navigationController?.navigationBar.standardAppearance = navAppearance
        navigationController?.navigationBar.scrollEdgeAppearance = navAppearance
        navigationController?.navigationBar.tintColor = UIColor(red: 0.45, green: 0.80, blue: 1.0, alpha: 1)

        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(closeTapped))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: L10n.t("设置", "Settings"), style: .plain, target: self, action: #selector(settingsTapped))

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.separatorColor = UIColor(white: 1, alpha: 0.08)
        tableView.rowHeight = 78
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(BPCell.self, forCellReuseIdentifier: BPCell.reuseID)
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.text = L10n.t("暂无本地游玩记录\n完成一局谱面后即可在此查看 BP 排行", "No local plays yet.\nFinish a beatmap to see your BP list here.")
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.font = .systemFont(ofSize: 16, weight: .medium)
        emptyLabel.textColor = UIColor(white: 1, alpha: 0.55)
        view.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 30),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32)
        ])

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.45
        tableView.addGestureRecognizer(longPress)

        reloadData()
        Library.ensureLoaded { [weak self] in
            self?.reloadData()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let header = tableView.tableHeaderView, header.frame.width != tableView.bounds.width {
            header.frame = CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 108)
            tableView.tableHeaderView = header
        }
    }

    private func reloadData() {
        entries = Profile.bestPerformances()
        emptyLabel.isHidden = !entries.isEmpty
        tableView.tableHeaderView = makeHeaderView()
        tableView.reloadData()
    }

    private func makeHeaderView() -> UIView {
        let stats = Profile.stats()
        let container = UIView(frame: CGRect(x: 0, y: 0, width: max(320, tableView.bounds.width), height: 108))
        container.backgroundColor = .clear

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UIColor(red: 0.12, green: 0.14, blue: 0.21, alpha: 1)
        card.layer.cornerRadius = 12
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor(white: 1, alpha: 0.12).cgColor
        container.addSubview(card)

        let avatar = UIImageView()
        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.layer.cornerRadius = 10
        if let img = Profile.icon {
            avatar.image = img
        } else {
            let cfg = UIImage.SymbolConfiguration(pointSize: 44, weight: .regular)
            avatar.image = UIImage(systemName: "person.crop.square.fill", withConfiguration: cfg)
            avatar.tintColor = UIColor(white: 0.85, alpha: 1)
        }
        card.addSubview(avatar)

        let nameLabel = UILabel()
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.text = Profile.name
        nameLabel.font = .systemFont(ofSize: 21, weight: .bold)
        nameLabel.textColor = .white

        let subLabel = UILabel()
        subLabel.translatesAutoresizingMaskIntoConstraints = false
        subLabel.text = String(format: "\(L10n.t("加权准度", "Weighted Acc")): %.2f%%   •   \(L10n.t("谱面数", "Maps")): %d   •   \(L10n.t("总游玩", "Total Plays")): %d",
                               stats.accuracy * 100, entries.count, stats.plays)
        subLabel.font = .systemFont(ofSize: 13, weight: .medium)
        subLabel.textColor = UIColor(white: 1, alpha: 0.72)

        let ppLabel = UILabel()
        ppLabel.translatesAutoresizingMaskIntoConstraints = false
        ppLabel.text = String(format: "%.1f pp", stats.pp)
        ppLabel.font = .monospacedDigitSystemFont(ofSize: 26, weight: .heavy)
        ppLabel.textColor = UIColor(red: 1.0, green: 0.82, blue: 0.35, alpha: 1)
        ppLabel.textAlignment = .right

        let ppCaption = UILabel()
        ppCaption.translatesAutoresizingMaskIntoConstraints = false
        ppCaption.text = L10n.t("总加权 PP", "Total Weighted PP")
        ppCaption.font = .systemFont(ofSize: 11, weight: .semibold)
        ppCaption.textColor = UIColor(white: 1, alpha: 0.55)
        ppCaption.textAlignment = .right

        card.addSubview(nameLabel)
        card.addSubview(subLabel)
        card.addSubview(ppLabel)
        card.addSubview(ppCaption)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            card.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            card.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            card.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),

            avatar.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            avatar.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 64),
            avatar.heightAnchor.constraint(equalToConstant: 64),

            ppLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            ppLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),

            ppCaption.trailingAnchor.constraint(equalTo: ppLabel.trailingAnchor),
            ppCaption.topAnchor.constraint(equalTo: ppLabel.bottomAnchor, constant: 2),

            nameLabel.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 14),
            nameLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: ppLabel.leadingAnchor, constant: -12),

            subLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            subLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 6),
            subLabel.trailingAnchor.constraint(lessThanOrEqualTo: ppLabel.leadingAnchor, constant: -12)
        ])

        return container
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    @objc private func settingsTapped() {
        dismiss(animated: true) {
            Router.shared.showSettings()
        }
    }

    // MARK: UITableViewDataSource

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        entries.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: BPCell.reuseID, for: indexPath) as? BPCell else {
            return UITableViewCell()
        }
        cell.configure(with: entries[indexPath.row])
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let e = entries[indexPath.row]
        if Router.shared.canOpenHistoricalResult(for: e.record) {
            Sounds.shared.play("menuhit")
            Router.shared.showHistoricalResult(for: e.record, returnToMenu: fromMenu)
            return
        }
        // Fallback when the beatmap file was removed from the device.
        let r = e.record
        let modsText = r.mods.list.isEmpty ? "No Mod" : r.mods.list.map(\.acronym).joined(separator: " ")
        let dateText = dateFormatter.string(from: Date(timeIntervalSince1970: r.date))
        let fcLine = r.misses > 0
            ? String(format: "If FC: %.1f pp   (SS: %.1f pp)", e.fcPP, e.ssPP)
            : String(format: "0 Miss  •  SS (100%%): %.1f pp", e.ssPP)
        let titleText = e.diffName.isEmpty ? e.displayTitle : "\(e.displayTitle) [\(e.diffName)]"
        let message = """
        BP #\(e.rank)  •  Rank \(r.mark)  •  \(String(format: "%.2f★", e.stars))
        PP: \(String(format: "%.1f pp", e.rawPP))  (weighted \(String(format: "%.1f pp", e.weightedPP)), \(Int((e.weight * 100).rounded()))%)
        \(fcLine)

        Score: \(r.score)   |   Combo: \(r.maxCombo)x
        Accuracy: \(String(format: "%.2f%%", r.accuracy * 100))
        300: \(r.n300)   100: \(r.n100)   50: \(r.n50)   Miss: \(r.misses)
        Mods: \(modsText)
        Date: \(dateText)
        (Beatmap file not found on device)
        """
        let alert = UIAlertController(title: titleText, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let entry = entries[indexPath.row]
        let deleteAction = UIContextualAction(style: .destructive, title: L10n.t("移除", "Delete")) { [weak self] _, _, done in
            self?.confirmDelete(entry)
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [deleteAction])
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        let pt = gesture.location(in: tableView)
        guard let indexPath = tableView.indexPathForRow(at: pt),
              indexPath.row < entries.count else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        confirmDelete(entries[indexPath.row])
    }

    private func confirmDelete(_ entry: Profile.BPEntry) {
        let r = entry.record
        let titleText = entry.diffName.isEmpty ? entry.displayTitle : "\(entry.displayTitle) [\(entry.diffName)]"
        let replayNote = ReplayStore.exists(r.replayFile) ? L10n.t("\n关联的回放文件也将一并删除。", "\nThe linked replay file will also be deleted.") : ""
        let msg = String(format: "BP #%d  •  %.1f pp  •  %.2f%%  •  %dx%@\n\(L10n.t("此操作无法撤销。", "This action cannot be undone."))",
                         entry.rank, entry.rawPP, r.accuracy * 100, r.maxCombo, replayNote)
        let alert = UIAlertController(title: L10n.t("从 BP 榜中移除？", "Remove from BP List?"), message: msg, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.t("移除", "Remove"), style: .destructive) { [weak self] _ in
            ScoreStore.delete(r, keepPeak: false)
            Sounds.shared.play("menuhit")
            self?.reloadData()
        })
        alert.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        present(alert, animated: true)
    }
}

private final class BPCell: UITableViewCell {
    static let reuseID = "BPCell"

    private let rankLabel = UILabel()
    private let markLabel = UILabel()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let ppLabel = UILabel()
    private let weightLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        let selectedBg = UIView()
        selectedBg.backgroundColor = UIColor(white: 1, alpha: 0.08)
        selectedBackgroundView = selectedBg

        rankLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .bold)
        rankLabel.textAlignment = .center

        markLabel.font = .systemFont(ofSize: 18, weight: .heavy)
        markLabel.textAlignment = .center

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail

        detailLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        detailLabel.textColor = UIColor(white: 1, alpha: 0.68)
        detailLabel.lineBreakMode = .byTruncatingTail

        ppLabel.font = .monospacedDigitSystemFont(ofSize: 18, weight: .bold)
        ppLabel.textColor = UIColor(red: 0.45, green: 0.85, blue: 1.0, alpha: 1)
        ppLabel.textAlignment = .right

        weightLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        weightLabel.textColor = UIColor(white: 1, alpha: 0.55)
        weightLabel.textAlignment = .right

        for v in [rankLabel, markLabel, titleLabel, detailLabel, ppLabel, weightLabel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(v)
        }

        NSLayoutConstraint.activate([
            rankLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            rankLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            rankLabel.widthAnchor.constraint(equalToConstant: 44),

            markLabel.leadingAnchor.constraint(equalTo: rankLabel.trailingAnchor, constant: 4),
            markLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            markLabel.widthAnchor.constraint(equalToConstant: 38),

            ppLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            ppLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            ppLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),

            weightLabel.trailingAnchor.constraint(equalTo: ppLabel.trailingAnchor),
            weightLabel.topAnchor.constraint(equalTo: ppLabel.bottomAnchor, constant: 4),

            titleLabel.leadingAnchor.constraint(equalTo: markLabel.trailingAnchor, constant: 10),
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: ppLabel.leadingAnchor, constant: -12),

            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            detailLabel.trailingAnchor.constraint(lessThanOrEqualTo: weightLabel.leadingAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(with entry: Profile.BPEntry) {
        let r = entry.record
        rankLabel.text = "#\(entry.rank)"
        switch entry.rank {
        case 1: rankLabel.textColor = UIColor(red: 1.0, green: 0.84, blue: 0.25, alpha: 1)
        case 2: rankLabel.textColor = UIColor(red: 0.82, green: 0.86, blue: 0.92, alpha: 1)
        case 3: rankLabel.textColor = UIColor(red: 0.86, green: 0.56, blue: 0.34, alpha: 1)
        default: rankLabel.textColor = UIColor(white: 1, alpha: 0.65)
        }

        markLabel.text = displayMark(r.mark)
        markLabel.textColor = markColor(r.mark)

        titleLabel.text = entry.diffName.isEmpty ? entry.displayTitle : "\(entry.displayTitle) [\(entry.diffName)]"

        let mods = r.mods.list.isEmpty ? "NM" : r.mods.list.map(\.acronym).joined(separator: "")
        let missPart = r.misses > 0 ? "\(r.misses)x miss" : "0 miss"
        let fcPart = r.misses > 0 ? String(format: "  •  FC: %.1fpp", entry.fcPP) : ""
        let replayPart = ReplayStore.exists(r.replayFile) ? L10n.t("  •  ▶ 回放", "  •  ▶ Replay") : ""
        detailLabel.text = String(format: "%.2f%%  •  %dx  •  %@  •  %.2f★  •  %@%@%@",
                                  r.accuracy * 100, r.maxCombo, missPart, entry.stars, mods, fcPart, replayPart)

        ppLabel.text = String(format: "%.1f pp", entry.rawPP)
        weightLabel.text = String(format: "\(L10n.t("加权", "weighted")) %.1f pp (%d%%)", entry.weightedPP, Int((entry.weight * 100).rounded()))
    }

    private func displayMark(_ mark: String) -> String {
        switch mark {
        case "X", "XH": return "SS"
        case "SH": return "S+"
        default: return mark
        }
    }

    private func markColor(_ mark: String) -> UIColor {
        switch mark {
        case "XH", "SH": return UIColor(red: 0.90, green: 0.95, blue: 1.0, alpha: 1)
        case "X", "S": return UIColor(red: 1.0, green: 0.84, blue: 0.30, alpha: 1)
        case "A": return UIColor(red: 0.38, green: 0.92, blue: 0.48, alpha: 1)
        case "B": return UIColor(red: 0.38, green: 0.72, blue: 1.0, alpha: 1)
        case "C": return UIColor(red: 0.85, green: 0.45, blue: 1.0, alpha: 1)
        default: return UIColor(red: 1.0, green: 0.40, blue: 0.40, alpha: 1)
        }
    }
}
