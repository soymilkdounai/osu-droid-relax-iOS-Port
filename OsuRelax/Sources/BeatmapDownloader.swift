import UIKit
import AVFoundation

// Port of com.osudroid.beatmaplisting (osu.direct mirror).

struct BeatmapSet: Decodable {
    struct Difficulty: Decodable {
        let id: Int
        let version: String
        let difficultyRating: Double
        let ar, cs, drain, accuracy, bpm: Double?
        let hitLength: Int?
    }
    struct Covers: Decodable { let card: String? }

    let id: Int
    let title: String
    let titleUnicode: String?
    let artist: String
    let artistUnicode: String?
    let creator: String
    let ranked: Int
    let covers: Covers?
    let beatmaps: [Difficulty]
}

extension BeatmapSet {
    /// Reads a set from JSON written with either snake_case or camelCase keys, tolerating missing fields.
    static func lenient(_ d: [String: Any]) -> BeatmapSet? {
        func value(_ dict: [String: Any], _ keys: String...) -> Any? {
            for k in keys { if let v = dict[k], !(v is NSNull) { return v } }
            return nil
        }
        func int(_ v: Any?) -> Int? { (v as? Int) ?? (v as? Double).map(Int.init) ?? (v as? String).flatMap(Int.init) }
        func double(_ v: Any?) -> Double? { (v as? Double) ?? (v as? Int).map(Double.init) ?? (v as? String).flatMap(Double.init) }
        guard let id = int(value(d, "id", "beatmapset_id", "beatmapsetId", "set_id")) else { return nil }
        let rows = (value(d, "beatmaps", "difficulties", "diffs") as? [[String: Any]]) ?? []
        let diffs: [Difficulty] = rows.compactMap { r in
            guard let bid = int(value(r, "id", "beatmap_id", "beatmapId")) else { return nil }
            return Difficulty(id: bid, version: (value(r, "version", "name") as? String) ?? "?",
                              difficultyRating: double(value(r, "difficulty_rating", "difficultyRating", "stars", "star_rating")) ?? 0,
                              ar: double(value(r, "ar")), cs: double(value(r, "cs")),
                              drain: double(value(r, "drain", "hp")), accuracy: double(value(r, "accuracy", "od")),
                              bpm: double(value(r, "bpm")), hitLength: int(value(r, "hit_length", "hitLength", "total_length")))
        }
        let card = ((value(d, "covers") as? [String: Any]).flatMap { value($0, "card", "cover") } as? String)
            ?? "https://assets.ppy.sh/beatmaps/\(id)/covers/card.jpg"
        return BeatmapSet(id: id, title: (value(d, "title") as? String) ?? "Unknown",
                          titleUnicode: value(d, "title_unicode", "titleUnicode") as? String,
                          artist: (value(d, "artist") as? String) ?? "Unknown",
                          artistUnicode: value(d, "artist_unicode", "artistUnicode") as? String,
                          creator: (value(d, "creator", "mapper") as? String) ?? "",
                          ranked: int(value(d, "ranked", "status")) ?? 0,
                          covers: Covers(card: card), beatmaps: diffs)
    }

    /// Accepts a bare array or an object wrapping one (data / beatmapsets / results).
    static func parsePage(_ data: Data) throws -> [BeatmapSet] {
        let json = try JSONSerialization.jsonObject(with: data)
        var array = json as? [[String: Any]]
        if array == nil, let object = json as? [String: Any] {
            for key in ["data", "beatmapsets", "beatmapSets", "results", "sets", "items"] {
                if let found = object[key] as? [[String: Any]] { array = found; break }
            }
        }
        guard let array else { throw URLError(.cannotParseResponse) }
        return array.compactMap(lenient)
    }
}

enum Mirror: String, CaseIterable {
    case osuDirect = "osu.direct", catboy = "catboy.best"

    static var current: Mirror {
        get { Mirror(rawValue: Settings.shared.string("mirror")) ?? .osuDirect }
        set { Settings.shared.set(newValue.rawValue, "mirror") }
    }

    var searchURL: String { self == .osuDirect ? "https://osu.direct/api/v2/search" : "https://catboy.best/api/v2/search" }
    var limitKey: String { "amount" }
    func downloadURL(_ id: Int) -> URL? {
        URL(string: self == .osuDirect ? "https://osu.direct/api/d/\(id)" : "https://catboy.best/d/\(id)")
    }
    func previewURL(_ beatmapID: Int) -> URL? {
        URL(string: self == .osuDirect ? "https://osu.direct/api/media/preview/\(beatmapID)"
                                        : "https://catboy.best/preview/audio/\(beatmapID)")
    }
}

private extension UIColor {
    convenience init(hex: Int) {
        self.init(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

private func starColor(_ stars: Double) -> UIColor {
    let stops: [(Double, Int)] = [(0.1, 0x4290fb), (1.25, 0x4fc0ff), (2, 0x4fffd5), (2.5, 0x7cff4f),
                                  (3.3, 0xf6f05c), (4.2, 0xff8068), (4.9, 0xff4e6f), (5.8, 0xc645b8),
                                  (6.7, 0x6563de), (7.7, 0x18158e), (9, 0x000000)]
    if stars < 0.1 { return UIColor(hex: 0xaaaaaa) }
    for (a, b) in zip(stops, stops.dropFirst()) where stars <= b.0 {
        let t = CGFloat((stars - a.0) / (b.0 - a.0))
        func mix(_ shift: Int) -> CGFloat {
            let from = CGFloat(a.1 >> shift & 255), to = CGFloat(b.1 >> shift & 255)
            return (from + (to - from) * t) / 255
        }
        return UIColor(red: mix(16), green: mix(8), blue: mix(0), alpha: 1)
    }
    return .black
}

private func statusStyle(_ ranked: Int) -> (String, UIColor) {
    switch ranked {
    case 1: return ("Ranked", UIColor(hex: 0x80ff80))
    case 2: return ("Approved", UIColor(hex: 0x80ff80))
    case 3: return ("Qualified", UIColor(hex: 0x8ceeff))
    case 4: return ("Loved", UIColor(hex: 0xff80b3))
    case -1: return ("WIP", UIColor(hex: 0xffd480))
    case -2: return ("Graveyard", UIColor(hex: 0xaaaaaa))
    default: return ("Pending", UIColor(hex: 0xffd480))
    }
}

private func makeButton(_ title: String?, icon: String?, action: @escaping () -> Void) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.title = title
    config.image = icon.flatMap { UIImage(systemName: $0) }
    config.imagePadding = 8
    config.baseBackgroundColor = UIColor(hex: 0x363653)
    config.baseForegroundColor = .white
    config.background.cornerRadius = 14
    return UIButton(configuration: config, primaryAction: UIAction { _ in action() })
}

final class BeatmapDownloaderController: UIViewController, UICollectionViewDataSource,
                                         UICollectionViewDelegate, UISearchBarDelegate {
    private static let pageSize = 50

    private var sets: [BeatmapSet] = []
    private var query = ""
    private var sort = ("Ranked date", "ranked_date")
    private var descending = true
    private var status: Int?
    private var loading = false
    private var reachedEnd = false
    private var generation = 0
    private var downloading: Set<Int> = []
    private var downloaded: Set<Int> = []

    private var preview: AVPlayer?
    private var previewID: Int?

    private let searchBar = UISearchBar()
    private let filtersButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .large)
    private let message = UILabel()

    private lazy var collection: UICollectionView = {
        let layout = UICollectionViewCompositionalLayout { _, environment in
            let width = environment.container.effectiveContentSize.width
            let columns = width > 600 ? 2 : 1
            let item = NSCollectionLayoutItem(layoutSize: .init(
                widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .fractionalHeight(1)))
            item.contentInsets = .init(top: 10, leading: 10, bottom: 10, trailing: 10)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(
                widthDimension: .fractionalWidth(1), heightDimension: .absolute(330)),
                repeatingSubitem: item, count: columns)
            let section = NSCollectionLayoutSection(group: group)
            let side = max(10, (width - 1000) / 2)
            section.contentInsets = .init(top: 4, leading: side, bottom: 20, trailing: side)
            return section
        }
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.backgroundColor = .clear
        view.dataSource = self
        view.delegate = self
        view.keyboardDismissMode = .onDrag
        view.register(BeatmapSetCell.self, forCellWithReuseIdentifier: "set")
        return view
    }()

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = UIColor(hex: 0x14141c)

        let back = UIButton(type: .system, primaryAction: UIAction(image: UIImage(systemName: "arrow.left")) {
            [weak self] _ in self?.close()
        })
        back.tintColor = .white
        searchBar.placeholder = "Search for..."
        searchBar.searchBarStyle = .minimal
        searchBar.delegate = self
        searchBar.searchTextField.enablesReturnKeyAutomatically = false
        filtersButton.setTitle(" Filters", for: .normal)
        filtersButton.setImage(UIImage(systemName: "slider.horizontal.3"), for: .normal)
        filtersButton.tintColor = .white
        filtersButton.showsMenuAsPrimaryAction = true
        updateFilterMenu()
        let mirror = UIButton(type: .system)
        mirror.setTitleColor(.white, for: .normal)
        mirror.tintColor = .white
        mirror.showsMenuAsPrimaryAction = true
        func refreshMirror() {
            mirror.setTitle("Mirror: \(Mirror.current.rawValue)", for: .normal)
            mirror.menu = UIMenu(title: "Download mirror", children: Mirror.allCases.map { m in
                UIAction(title: m.rawValue, state: m == Mirror.current ? .on : .off) { [weak self] _ in
                    Mirror.current = m
                    refreshMirror()
                    self?.reload()
                }
            })
        }
        refreshMirror()

        let bar = UIStackView(arrangedSubviews: [back, searchBar, filtersButton, mirror])
        bar.spacing = 20
        bar.alignment = .center
        let barBackground = UIView()
        barBackground.backgroundColor = UIColor(hex: 0x1e1e2c)
        message.textColor = .lightGray
        message.textAlignment = .center
        message.numberOfLines = 0

        for v in [barBackground, bar, collection, spinner, message] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            bar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),
            bar.heightAnchor.constraint(equalToConstant: 56),
            back.widthAnchor.constraint(equalToConstant: 44),
            barBackground.topAnchor.constraint(equalTo: view.topAnchor),
            barBackground.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            barBackground.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            barBackground.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
            collection.topAnchor.constraint(equalTo: barBackground.bottomAnchor),
            collection.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            collection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -20),
            message.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.8)
        ])
        reload()
    }

    private func close() {
        stopPreview()
        dismiss(animated: true)
    }

    private func updateFilterMenu() {
        let sorts = [("Title", "title"), ("Artist", "artist"), ("BPM", "beatmaps.bpm"),
                     ("Difficulty rating", "beatmaps.difficulty_rating"), ("Hit length", "beatmaps.hit_length"),
                     ("Pass count", "beatmaps.passcount"), ("Play count", "beatmaps.playcount"),
                     ("Total length", "beatmaps.total_length"), ("Favourite count", "favourite_count"),
                     ("Last updated", "last_updated"), ("Ranked date", "ranked_date"),
                     ("Submitted date", "submitted_date")]
        let sortMenu = UIMenu(title: "Sort: \(sort.0)", children: sorts.map { option in
            UIAction(title: option.0, state: option.1 == sort.1 ? .on : .off) { [weak self] _ in
                self?.sort = option
                self?.filtersChanged()
            }
        })
        let orderMenu = UIMenu(title: "Order", children: [("Descending", true), ("Ascending", false)].map { option in
            UIAction(title: option.0, state: option.1 == descending ? .on : .off) { [weak self] _ in
                self?.descending = option.1
                self?.filtersChanged()
            }
        })
        let statuses: [Int?] = [nil, 1, 2, 3, 4, 0, -1, -2]
        let statusMenu = UIMenu(title: "Status", children: statuses.map { value in
            UIAction(title: value.map { statusStyle($0).0 } ?? "All",
                     state: value == status ? .on : .off) { [weak self] _ in
                self?.status = value
                self?.filtersChanged()
            }
        })
        filtersButton.menu = UIMenu(children: [sortMenu, orderMenu, statusMenu])
    }

    private func filtersChanged() {
        updateFilterMenu()
        reload()
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        query = searchBar.text ?? ""
        searchBar.resignFirstResponder()
        reload()
    }

    private func reload() {
        generation += 1
        sets = []
        loading = false
        reachedEnd = false
        collection.reloadData()
        loadPage()
    }

    private func loadPage() {
        guard !loading, !reachedEnd else { return }
        loading = true
        message.text = nil
        spinner.startAnimating()

        let mirror = Mirror.current
        let offset = sets.count
        let requested = generation
        let query = self.query, sortValue = "\(sort.1):\(descending ? "desc" : "asc")", status = self.status

        Task { @MainActor [weak self] in
            do {
                // The first attempt uses every filter; catboy.best is retried with only the basics in case it rejects one.
                var attempts: [[URLQueryItem]] = [[
                    URLQueryItem(name: "sort", value: sortValue), URLQueryItem(name: "mode", value: "0"),
                    URLQueryItem(name: "query", value: query), URLQueryItem(name: "offset", value: String(offset)),
                    URLQueryItem(name: mirror.limitKey, value: String(Self.pageSize))]]
                if let status { attempts[0].append(URLQueryItem(name: "status", value: String(status))) }
                if mirror == .catboy {
                    attempts.append([URLQueryItem(name: "q", value: query), URLQueryItem(name: "query", value: query),
                                     URLQueryItem(name: "mode", value: "0"), URLQueryItem(name: "offset", value: String(offset)),
                                     URLQueryItem(name: "limit", value: String(Self.pageSize)),
                                     URLQueryItem(name: "amount", value: String(Self.pageSize))])
                    attempts.append([URLQueryItem(name: "q", value: query), URLQueryItem(name: "offset", value: String(offset)),
                                     URLQueryItem(name: "limit", value: String(Self.pageSize))])
                }
                var page: [BeatmapSet]?
                var lastError = "no response"
                for items in attempts {
                    var components = URLComponents(string: mirror.searchURL)!
                    components.queryItems = items
                    var request = URLRequest(url: components.url!)
                    request.setValue("Mozilla/5.0 (iPad; CPU OS 17_0 like Mac OS X) osu-droid-relax-ios", forHTTPHeaderField: "User-Agent")
                    request.setValue("application/json", forHTTPHeaderField: "Accept")
                    request.timeoutInterval = 20
                    do {
                        let (data, response) = try await URLSession.shared.data(for: request)
                        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                        guard code == 200 else {
                            lastError = "\(mirror.rawValue) answered HTTP \(code): " + String(decoding: data.prefix(120), as: UTF8.self)
                            continue
                        }
                        page = try BeatmapSet.parsePage(data)
                        break
                    } catch {
                        lastError = "\(mirror.rawValue): \(error.localizedDescription)"
                    }
                }
                guard let page else { throw NSError(domain: "mirror", code: 1, userInfo: [NSLocalizedDescriptionKey: lastError]) }
                guard let self, requested == self.generation else { return }
                self.reachedEnd = page.count < Self.pageSize / 2
                let known = Set(self.sets.map(\.id))
                self.sets += page.filter { !known.contains($0.id) }
                self.finishLoading(self.sets.isEmpty ? "No beatmaps found." : nil)
                self.collection.reloadData()
            } catch {
                guard let self, requested == self.generation else { return }
                self.finishLoading(self.sets.isEmpty ? "Search failed: \(error.localizedDescription)\nPress search to retry, or switch mirror." : nil)
            }
        }
    }

    private func finishLoading(_ text: String?) {
        loading = false
        spinner.stopAnimating()
        message.text = text
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { sets.count }

    func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "set", for: indexPath) as! BeatmapSetCell
        let set = sets[indexPath.item]
        cell.show(set, downloading: downloading.contains(set.id), downloaded: downloaded.contains(set.id),
                  playing: previewID == set.id)
        cell.onDownload = { [weak self] in self?.download(set) }
        cell.onPreview = { [weak self] in self?.togglePreview(set) }
        cell.onDifficulty = { [weak self] in self?.showDetails($0) }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        if indexPath.item >= sets.count - 6 { loadPage() }
    }

    private var previewEnd: NSObjectProtocol?

    private func stopPreview() {
        preview?.pause()
        preview = nil
        previewID = nil
        if let previewEnd { NotificationCenter.default.removeObserver(previewEnd) }
        previewEnd = nil
        MusicPlayer.shared.resumeIfSuspended()
    }

    private func togglePreview(_ set: BeatmapSet) {
        if previewID == set.id {
            stopPreview()
        } else if let id = set.beatmaps.first?.id,
                  let url = Mirror.current.previewURL(id) {
            preview?.pause()
            if let previewEnd { NotificationCenter.default.removeObserver(previewEnd) }
            MusicPlayer.shared.suspend()
            let item = AVPlayerItem(url: url)
            preview = AVPlayer(playerItem: item)
            preview?.play()
            previewID = set.id
            previewEnd = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                self?.stopPreview()
                self?.collection.reloadData()
            }
        }
        collection.reloadData()
    }

    private func download(_ set: BeatmapSet) {
        guard !downloading.contains(set.id),
              let url = Mirror.current.downloadURL(set.id) else { return }
        downloading.insert(set.id)
        collection.reloadData()
        let unsafe = CharacterSet(charactersIn: "\"*/:<>?\\|")
        let name = "\(set.id) \(set.artist) - \(set.title)".components(separatedBy: unsafe).joined(separator: "_")
        let safeName = String(name.prefix(80))

        Task { @MainActor [weak self] in
            var failure: String?
            do {
                var request = URLRequest(url: url)
                request.setValue("Mozilla/5.0 (iPad; CPU OS 17_0 like Mac OS X) osu-droid-relax-ios", forHTTPHeaderField: "User-Agent")
                request.timeoutInterval = 60
                let (temporary, response) = try await URLSession.shared.download(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                // Unzip away from the main thread so the screen stays responsive.
                try await Task.detached {
                    let archive = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).osz")
                    try? FileManager.default.removeItem(at: archive)
                    try FileManager.default.moveItem(at: temporary, to: archive)
                    defer { try? FileManager.default.removeItem(at: archive) }
                    try Library.importArchive(archive)
                    // Keep the mirror's real star ratings next to the beatmaps.
                    var stars: [String: Double] = [:]
                    for d in set.beatmaps { stars[d.version] = d.difficultyRating }
                    let folder = archive.deletingPathExtension().lastPathComponent
                    Library.writeStars(folder: folder, stars: stars)
                }.value
            } catch {
                failure = error.localizedDescription
            }
            guard let self else { return }
            self.downloading.remove(set.id)
            if let failure {
                self.alert("Download failed", failure)
            } else {
                self.downloaded.insert(set.id)
            }
            self.collection.reloadData()
        }
    }

    private func showDetails(_ d: BeatmapSet.Difficulty) {
        func text(_ v: Double?) -> String { v.map { String(format: "%g", $0) } ?? "-" }
        let length = d.hitLength.map { String(format: "%d:%02d", $0 / 60, $0 % 60) } ?? "-"
        alert(d.version, String(format: "Star rating: %.2f\n", d.difficultyRating)
            + "AR: \(text(d.ar))  OD: \(text(d.accuracy))  CS: \(text(d.cs))  HP: \(text(d.drain))\n"
            + "BPM: \(text(d.bpm))  Length: \(length)")
    }

    private func alert(_ title: String, _ text: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

final class BeatmapSetCell: UICollectionViewCell {
    private static let images = NSCache<NSString, UIImage>()

    var onDownload: () -> Void = {}
    var onPreview: () -> Void = {}
    var onDifficulty: (BeatmapSet.Difficulty) -> Void = { _ in }

    private let cover = UIImageView()
    private let badge = UILabel()
    private let title = UILabel()
    private let artist = UILabel()
    private let mapper = UILabel()
    private let dots = UIStackView()
    private let dotScroll = UIScrollView()
    private lazy var playButton: UIButton = makeButton(nil, icon: "play") { [weak self] in self?.onPreview() }
    private lazy var downloadButton: UIButton = makeButton("Download", icon: "square.and.arrow.down") { [weak self] in self?.onDownload() }
    private var imageTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = UIColor(hex: 0x1f1f2f)
        contentView.layer.cornerRadius = 16
        contentView.clipsToBounds = true
        cover.contentMode = .scaleAspectFill
        cover.clipsToBounds = true
        cover.alpha = 0.3
        badge.font = .systemFont(ofSize: 13)
        badge.textAlignment = .center
        badge.backgroundColor = UIColor(hex: 0x161622)
        badge.layer.cornerRadius = 12
        badge.clipsToBounds = true
        title.font = .systemFont(ofSize: 21)
        title.textColor = .white
        artist.textColor = UIColor(hex: 0xb2b2cc)
        mapper.textColor = UIColor(hex: 0x8282a8)
        [title, artist, mapper].forEach { $0.textAlignment = .center }
        dots.spacing = 8
        dotScroll.backgroundColor = UIColor(hex: 0x181824)
        dotScroll.showsHorizontalScrollIndicator = false

        let buttons = UIStackView(arrangedSubviews: [playButton, downloadButton])
        buttons.spacing = 14
        for v in [cover, badge, title, artist, dotScroll, buttons, mapper] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(v)
        }
        dots.translatesAutoresizingMaskIntoConstraints = false
        dotScroll.addSubview(dots)
        let c = contentView
        let content = dotScroll.contentLayoutGuide, visible = dotScroll.frameLayoutGuide
        let centered = dots.centerXAnchor.constraint(equalTo: visible.centerXAnchor)
        centered.priority = .defaultLow
        NSLayoutConstraint.activate([
            cover.topAnchor.constraint(equalTo: c.topAnchor),
            cover.leadingAnchor.constraint(equalTo: c.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: c.trailingAnchor),
            cover.heightAnchor.constraint(equalToConstant: 130),
            badge.topAnchor.constraint(equalTo: c.topAnchor, constant: 14),
            badge.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 14),
            badge.widthAnchor.constraint(equalToConstant: 90),
            badge.heightAnchor.constraint(equalToConstant: 24),
            title.topAnchor.constraint(equalTo: c.topAnchor, constant: 48),
            title.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 12),
            title.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -12),
            artist.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            artist.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            artist.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            dotScroll.topAnchor.constraint(equalTo: cover.bottomAnchor),
            dotScroll.leadingAnchor.constraint(equalTo: c.leadingAnchor),
            dotScroll.trailingAnchor.constraint(equalTo: c.trailingAnchor),
            dotScroll.heightAnchor.constraint(equalToConstant: 56),
            dots.topAnchor.constraint(equalTo: content.topAnchor),
            dots.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            dots.heightAnchor.constraint(equalTo: visible.heightAnchor),
            dots.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 12),
            dots.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -12),
            content.widthAnchor.constraint(greaterThanOrEqualTo: visible.widthAnchor),
            centered,
            buttons.topAnchor.constraint(equalTo: dotScroll.bottomAnchor, constant: 16),
            buttons.centerXAnchor.constraint(equalTo: c.centerXAnchor),
            buttons.heightAnchor.constraint(equalToConstant: 60),
            playButton.widthAnchor.constraint(equalToConstant: 64),
            mapper.topAnchor.constraint(equalTo: buttons.bottomAnchor, constant: 14),
            mapper.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            mapper.trailingAnchor.constraint(equalTo: title.trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ set: BeatmapSet, downloading: Bool, downloaded: Bool, playing: Bool) {
        let (statusName, statusColor) = statusStyle(set.ranked)
        badge.text = statusName
        badge.textColor = statusColor
        title.text = set.title
        artist.text = set.artist
        mapper.text = "Mapped by \(set.creator)"
        playButton.configuration?.image = UIImage(systemName: playing ? "pause" : "play")
        downloadButton.configuration?.title = downloading ? "Downloading..." : downloaded ? "Downloaded" : "Download"
        downloadButton.configuration?.showsActivityIndicator = downloading
        downloadButton.isEnabled = !downloading

        dots.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for difficulty in set.beatmaps.sorted(by: { $0.difficultyRating < $1.difficultyRating }) {
            let dot = UIButton(type: .system, primaryAction: UIAction(image: UIImage(systemName: "smallcircle.filled.circle")) {
                [weak self] _ in self?.onDifficulty(difficulty)
            })
            dot.tintColor = starColor(difficulty.difficultyRating)
            dot.setPreferredSymbolConfiguration(.init(pointSize: 26), forImageIn: .normal)
            dot.widthAnchor.constraint(equalToConstant: 36).isActive = true
            dots.addArrangedSubview(dot)
        }
        dotScroll.contentOffset = .zero

        imageTask?.cancel()
        cover.image = nil
        guard let address = set.covers?.card, let url = URL(string: address) else { return }
        if let image = Self.images.object(forKey: address as NSString) {
            cover.image = image
            return
        }
        imageTask = Task { @MainActor [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data) else { return }
            Self.images.setObject(image, forKey: address as NSString)
            if !Task.isCancelled { self?.cover.image = image }
        }
    }
}
