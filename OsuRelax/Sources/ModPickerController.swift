import UIKit

/// A scroll view that reports every layout pass, so the custom scroll bar can follow content size changes.
private final class ModsScrollView: UIScrollView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

/// Mod selection panel.
/// A centred column with empty sides: title and note on top, the mod buttons in a scrolling area with a scroll bar
/// on the right, and the multiplier plus the Done button pinned to the bottom. Tapping outside the column closes it.
final class ModsSheetController: UIViewController, UIScrollViewDelegate {
    var onChange: () -> Void = {}
    private var mods = Mods.saved
    private var buttons: [ModKind: UIButton] = [:]
    private let multiplierLabel = UILabel()
    private let scroll = ModsScrollView()
    private let track = UIView()
    private let thumb = UIView()

    private let panelMaxWidth: CGFloat = 560
    private let sideGap: CGFloat = 40

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        overrideUserInterfaceStyle = .dark

        // Dimmed backdrop. It sits behind the panel, so only taps outside the panel reach it.
        let backdrop = UIButton(type: .custom)
        backdrop.backgroundColor = UIColor(white: 0, alpha: 0.55)
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        view.addSubview(backdrop)

        // The panel: full height, limited width, empty space on both sides.
        let panel = UIView()
        panel.backgroundColor = UIColor(white: 0.08, alpha: 1)
        panel.layer.borderWidth = 1
        panel.layer.borderColor = UIColor(white: 1, alpha: 0.12).cgColor
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)

        // Header (stays at the top).
        let title = UILabel()
        title.text = "Mods"
        title.font = .systemFont(ofSize: 22, weight: .bold)
        title.textColor = .white
        let note = UILabel()
        note.text = "Relax is on by default. Turn it off to tap the circles yourself. Relax and Autoplay never change the score multiplier."
        note.font = .systemFont(ofSize: 13)
        note.numberOfLines = 0
        note.textColor = UIColor(white: 1, alpha: 0.65)
        let header = UIStackView(arrangedSubviews: [title, note])
        header.axis = .vertical
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(header)

        // Footer (stays at the bottom): multiplier and Done.
        multiplierLabel.textColor = .white
        multiplierLabel.textAlignment = .center
        multiplierLabel.font = .monospacedSystemFont(ofSize: 15, weight: .semibold)
        let done = UIButton(type: .system)
        var doneConfig = UIButton.Configuration.filled()
        doneConfig.title = "Done"
        doneConfig.baseBackgroundColor = UIColor(red: 1, green: 0.4, blue: 0.67, alpha: 1)
        doneConfig.baseForegroundColor = .white
        doneConfig.cornerStyle = .large
        done.configuration = doneConfig
        done.heightAnchor.constraint(equalToConstant: 44).isActive = true
        done.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        let footer = UIStackView(arrangedSubviews: [multiplierLabel, done])
        footer.axis = .vertical
        footer.spacing = 10
        footer.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(footer)

        // Scrolling area with only the mod buttons.
        scroll.delegate = self
        scroll.showsVerticalScrollIndicator = false   // replaced by the always-visible bar below
        scroll.alwaysBounceVertical = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.onLayout = { [weak self] in self?.updateScrollBar() }
        panel.addSubview(scroll)

        let grid = makeGrid()
        grid.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(grid)

        // Scroll bar on the right side of the panel.
        track.backgroundColor = UIColor(white: 1, alpha: 0.10)
        track.layer.cornerRadius = 2
        track.isUserInteractionEnabled = false
        track.translatesAutoresizingMaskIntoConstraints = false
        thumb.backgroundColor = UIColor(white: 1, alpha: 0.55)
        thumb.layer.cornerRadius = 2
        track.addSubview(thumb)
        panel.addSubview(track)

        let safe = panel.safeAreaLayoutGuide
        let widthPreferred = panel.widthAnchor.constraint(equalToConstant: panelMaxWidth)
        widthPreferred.priority = .defaultHigh
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            panel.topAnchor.constraint(equalTo: view.topAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            panel.widthAnchor.constraint(lessThanOrEqualToConstant: panelMaxWidth),
            panel.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: sideGap),
            widthPreferred,

            header.topAnchor.constraint(equalTo: safe.topAnchor, constant: 20),
            header.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 20),
            header.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -20),

            footer.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
            footer.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 20),
            footer.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -20),

            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 14),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -14),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -20),

            grid.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            grid.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            // Only vertical scrolling: the grid is exactly as wide as the visible area.
            grid.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),

            track.widthAnchor.constraint(equalToConstant: 4),
            track.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -8),
            track.topAnchor.constraint(equalTo: scroll.topAnchor),
            track.bottomAnchor.constraint(equalTo: scroll.bottomAnchor)
        ])
        refresh()
    }

    private func makeGrid() -> UIStackView {
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 12
        let kinds = ModKind.allCases
        for chunk in stride(from: 0, to: kinds.count, by: 4).map({ Array(kinds[$0..<min($0 + 4, kinds.count)]) }) {
            let row = UIStackView()
            row.distribution = .fillEqually
            row.spacing = 12
            for kind in chunk {
                let b = UIButton(type: .custom)
                b.layer.cornerRadius = 12
                b.heightAnchor.constraint(equalToConstant: 96).isActive = true
                let image = UIImage(cgImage: Assets.texture(kind.icon).cgImage(), scale: 1, orientation: .up)
                let icon = UIImageView(image: image)
                icon.contentMode = .scaleAspectFit
                icon.isUserInteractionEnabled = false
                icon.translatesAutoresizingMaskIntoConstraints = false
                b.addSubview(icon)
                NSLayoutConstraint.activate([
                    icon.centerXAnchor.constraint(equalTo: b.centerXAnchor),
                    icon.centerYAnchor.constraint(equalTo: b.centerYAnchor),
                    // Keep the icon at its natural size, but let it shrink to fit a narrow button.
                    icon.widthAnchor.constraint(lessThanOrEqualToConstant: image.size.width),
                    icon.heightAnchor.constraint(lessThanOrEqualToConstant: image.size.height),
                    icon.leadingAnchor.constraint(greaterThanOrEqualTo: b.leadingAnchor, constant: 6),
                    icon.trailingAnchor.constraint(lessThanOrEqualTo: b.trailingAnchor, constant: -6),
                    icon.topAnchor.constraint(greaterThanOrEqualTo: b.topAnchor, constant: 6),
                    icon.bottomAnchor.constraint(lessThanOrEqualTo: b.bottomAnchor, constant: -6)
                ])
                b.addAction(UIAction { [weak self] _ in self?.toggle(kind) }, for: .touchUpInside)
                buttons[kind] = b
                row.addArrangedSubview(b)
            }
            while row.arrangedSubviews.count < 4 { row.addArrangedSubview(UIView()) }
            grid.addArrangedSubview(row)
        }
        return grid
    }

    // MARK: scroll bar

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateScrollBar()
    }

    private func updateScrollBar() {
        let visible = scroll.bounds.height
        let content = scroll.contentSize.height
        guard visible > 0, content > visible + 1 else {
            track.isHidden = true
            return
        }
        track.isHidden = false
        let thumbHeight = max(36, visible * visible / content)
        let maxOffset = content - visible
        let progress = min(max(scroll.contentOffset.y / maxOffset, 0), 1)
        thumb.frame = CGRect(x: 0, y: (visible - thumbHeight) * progress, width: 4, height: thumbHeight)
    }

    // MARK: mods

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
        multiplierLabel.text = String(format: "Score multiplier: x%.2f", mods.multiplier)
    }
}
