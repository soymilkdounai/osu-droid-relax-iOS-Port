import UIKit

/// Snapshot of the currently selected beatmap difficulty passed into the lazer-style Mod menu
/// so AR / OD / CS / HP / BPM / Stars / Score multiplier update live.
struct ModPreviewContext {
    let mapKey: String?
    let cs: Float
    let ar: Float
    let od: Float
    let hp: Float
    let bpm: Double
    let baseStars: Double
}

/// osu!lazer / osu!droid style Mod Selection Menu:
/// - Top bar: Back, Customize (opens level-3 parameter editor), Clear, and live Search bar.
/// - Middle: Horizontally scrollable columns (Presets + 5 Mod categories), each independently scrollable vertically.
/// - Bottom: Live stats strip (AR, OD, CS, HP, BPM, ★ Stars, Ranked/Unranked badge, Score multiplier).
final class ModsSheetController: UIViewController, UITextFieldDelegate {
    var onChange: () -> Void = {}
    var previewContext: ModPreviewContext?

    private var mods = Mods.saved
    private var presets: [ModPreset] = ModPresetStore.load()
    private var searchQuery = ""

    // Top bar controls
    private let customizeButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let searchField = UITextField()

    // Columns
    private let horizontalScroll = UIScrollView()
    private let columnsStack = UIStackView()
    private let presetsListStack = UIStackView()
    private var categoryContainers: [ModCategory: UIView] = [:]
    private var modCards: [ModKind: ModCardView] = [:]

    // Bottom stats bar
    private let arValueLabel = UILabel()
    private let odValueLabel = UILabel()
    private let csValueLabel = UILabel()
    private let hpValueLabel = UILabel()
    private let bpmValueLabel = UILabel()
    private let starsPillLabel = UILabel()
    private let rankedPillLabel = UILabel()
    private let scoreMultLabel = UILabel()

    private var columnWidthConstraints: [NSLayoutConstraint] = []
    private var topBarLeadingConstraint: NSLayoutConstraint?
    private var topBarTrailingConstraint: NSLayoutConstraint?
    private var bottomStatsLeadingConstraint: NSLayoutConstraint?
    private var bottomRightTrailingConstraint: NSLayoutConstraint?
    private var lastAppliedBoundsSize: CGSize = .zero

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
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = UIColor(red: 0.05, green: 0.055, blue: 0.08, alpha: 0.94)

        let topBar = buildTopBar()
        let bottomBar = buildBottomBar()

        horizontalScroll.translatesAutoresizingMaskIntoConstraints = false
        horizontalScroll.contentInsetAdjustmentBehavior = .never
        horizontalScroll.showsHorizontalScrollIndicator = true
        horizontalScroll.showsVerticalScrollIndicator = false
        horizontalScroll.alwaysBounceHorizontal = true
        horizontalScroll.alwaysBounceVertical = false
        horizontalScroll.indicatorStyle = .white
        view.addSubview(horizontalScroll)

        columnsStack.axis = .horizontal
        columnsStack.spacing = 10
        columnsStack.alignment = .fill
        columnsStack.translatesAutoresizingMaskIntoConstraints = false
        horizontalScroll.addSubview(columnsStack)

        columnsStack.addArrangedSubview(buildPresetsColumn())
        for category in ModCategory.allCases {
            let col = buildCategoryColumn(category)
            categoryContainers[category] = col
            columnsStack.addArrangedSubview(col)
        }

        let topLead = topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24)
        let topTrail = topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        topBarLeadingConstraint = topLead
        topBarTrailingConstraint = topTrail

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            topLead,
            topTrail,
            topBar.heightAnchor.constraint(equalToConstant: 40),

            bottomBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            // Full-bleed edge-to-edge horizontal scroll so columns never clip against empty side margins
            horizontalScroll.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
            horizontalScroll.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -6),
            horizontalScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            horizontalScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            columnsStack.topAnchor.constraint(equalTo: horizontalScroll.contentLayoutGuide.topAnchor),
            columnsStack.bottomAnchor.constraint(equalTo: horizontalScroll.contentLayoutGuide.bottomAnchor),
            columnsStack.leadingAnchor.constraint(equalTo: horizontalScroll.contentLayoutGuide.leadingAnchor),
            columnsStack.trailingAnchor.constraint(equalTo: horizontalScroll.contentLayoutGuide.trailingAnchor),
            columnsStack.heightAnchor.constraint(equalTo: horizontalScroll.frameLayoutGuide.heightAnchor)
        ])

        rebuildPresetsList()
        refreshAll()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }

        // Keep top/bottom bars clear of rounded corners without wasting 75pt on each side
        let leftSafe = view.safeAreaInsets.left
        let rightSafe = view.safeAreaInsets.right
        let barLeft = max(16, min(leftSafe * 0.55, 34))
        let barRight = max(16, min(rightSafe * 0.55, 34))
        topBarLeadingConstraint?.constant = barLeft
        topBarTrailingConstraint?.constant = -barRight
        bottomStatsLeadingConstraint?.constant = barLeft
        bottomRightTrailingConstraint?.constant = -barRight

        // Edge-to-edge horizontal scroll with light resting inset so columns fill the full screen width
        let scrollLeft = max(12, min(leftSafe * 0.45, 28))
        let scrollRight = max(12, min(rightSafe * 0.45, 28))
        let desiredInset = UIEdgeInsets(top: 0, left: scrollLeft, bottom: 0, right: scrollRight)
        if horizontalScroll.contentInset != desiredInset {
            let wasAtStart = abs(horizontalScroll.contentOffset.x + horizontalScroll.contentInset.left) < 2
            horizontalScroll.contentInset = desiredInset
            horizontalScroll.scrollIndicatorInsets = desiredInset
            if wasAtStart {
                horizontalScroll.contentOffset.x = -scrollLeft
            }
        }

        // Responsive column width: ~3.6 columns across iPhone landscape, ~4+ on iPad (matches lazer proportions)
        if size != lastAppliedBoundsSize {
            lastAppliedBoundsSize = size
            let usable = size.width - scrollLeft - scrollRight
            let colW = min(268, max(206, floor((usable - 30) / 3.62)))
            for c in columnWidthConstraints { c.constant = colW }
        }
    }

    // MARK: - Top Bar

    private func buildTopBar() -> UIView {
        let bar = UIView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)

        let backBtn = makeTopPillButton(
            title: L10n.t("返回", "Back"),
            symbol: "arrow.left",
            bg: UIColor(red: 0.14, green: 0.15, blue: 0.21, alpha: 0.95),
            fg: .white
        ) { [weak self] in
            self?.dismiss(animated: true)
        }

        configureTopPillButton(
            customizeButton,
            title: L10n.t("自定义", "Customize"),
            symbol: "slider.horizontal.3",
            bg: UIColor(red: 0.14, green: 0.15, blue: 0.21, alpha: 0.95),
            fg: UIColor(white: 1, alpha: 0.85)
        )
        customizeButton.addAction(UIAction { [weak self] _ in
            self?.openCustomize(focused: nil)
        }, for: .touchUpInside)

        configureTopPillButton(
            clearButton,
            title: L10n.t("清空", "Clear"),
            symbol: "xmark.square",
            bg: UIColor(red: 0.30, green: 0.17, blue: 0.18, alpha: 0.95),
            fg: UIColor(red: 1.0, green: 0.82, blue: 0.82, alpha: 1)
        )
        clearButton.addAction(UIAction { [weak self] _ in
            self?.clearAllMods()
        }, for: .touchUpInside)

        let leftStack = UIStackView(arrangedSubviews: [backBtn, customizeButton, clearButton])
        leftStack.axis = .horizontal
        leftStack.spacing = 8
        leftStack.alignment = .center
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(leftStack)

        let searchWrap = UIView()
        searchWrap.backgroundColor = UIColor(red: 0.14, green: 0.15, blue: 0.21, alpha: 0.95)
        searchWrap.layer.cornerRadius = 10
        searchWrap.layer.borderWidth = 1
        searchWrap.layer.borderColor = UIColor(white: 1, alpha: 0.10).cgColor
        searchWrap.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(searchWrap)

        searchField.delegate = self
        searchField.placeholder = L10n.t("搜索 Mod...", "Search...")
        searchField.textColor = .white
        searchField.tintColor = UIColor(red: 0.45, green: 0.80, blue: 1.0, alpha: 1)
        searchField.font = .systemFont(ofSize: 14, weight: .medium)
        searchField.autocorrectionType = .no
        searchField.autocapitalizationType = .none
        searchField.returnKeyType = .search
        searchField.clearButtonMode = .whileEditing
        searchField.attributedPlaceholder = NSAttributedString(
            string: L10n.t("搜索 Mod...", "Search..."),
            attributes: [.foregroundColor: UIColor(white: 1, alpha: 0.42)]
        )
        searchField.addTarget(self, action: #selector(searchTextChanged), for: .editingChanged)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchWrap.addSubview(searchField)

        let searchIcon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
        searchIcon.tintColor = UIColor(white: 1, alpha: 0.55)
        searchIcon.contentMode = .scaleAspectFit
        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        searchWrap.addSubview(searchIcon)

        NSLayoutConstraint.activate([
            leftStack.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            leftStack.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

            searchWrap.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            searchWrap.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            searchWrap.heightAnchor.constraint(equalToConstant: 38),
            searchWrap.widthAnchor.constraint(equalToConstant: 240),
            searchWrap.leadingAnchor.constraint(greaterThanOrEqualTo: leftStack.trailingAnchor, constant: 12),

            searchIcon.trailingAnchor.constraint(equalTo: searchWrap.trailingAnchor, constant: -10),
            searchIcon.centerYAnchor.constraint(equalTo: searchWrap.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 16),
            searchIcon.heightAnchor.constraint(equalToConstant: 16),

            searchField.leadingAnchor.constraint(equalTo: searchWrap.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: searchIcon.leadingAnchor, constant: -6),
            searchField.topAnchor.constraint(equalTo: searchWrap.topAnchor),
            searchField.bottomAnchor.constraint(equalTo: searchWrap.bottomAnchor)
        ])

        return bar
    }

    private func makeTopPillButton(title: String, symbol: String, bg: UIColor, fg: UIColor, action: @escaping () -> Void) -> UIButton {
        let btn = UIButton(type: .system)
        configureTopPillButton(btn, title: title, symbol: symbol, bg: bg, fg: fg)
        btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return btn
    }

    private func configureTopPillButton(_ btn: UIButton, title: String, symbol: String, bg: UIColor, fg: UIColor) {
        var cfg = UIButton.Configuration.filled()
        cfg.title = title
        cfg.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        cfg.imagePadding = 6
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 13)
        cfg.baseBackgroundColor = bg
        cfg.baseForegroundColor = fg
        cfg.background.cornerRadius = 10
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .semibold)
            return out
        }
        btn.configuration = cfg
    }

    // MARK: - Columns (Presets + 5 Categories)

    private func makeColumnShell(title: String, accent: UIColor) -> (container: UIView, contentStack: UIStackView) {
        let box = UIView()
        box.backgroundColor = UIColor(red: 0.095, green: 0.10, blue: 0.145, alpha: 0.92)
        box.layer.cornerRadius = 14
        box.layer.borderWidth = 1
        box.layer.borderColor = UIColor(white: 1, alpha: 0.08).cgColor
        box.translatesAutoresizingMaskIntoConstraints = false
        let wConstraint = box.widthAnchor.constraint(equalToConstant: 224)
        wConstraint.isActive = true
        columnWidthConstraints.append(wConstraint)

        let header = UILabel()
        header.text = title
        header.font = .systemFont(ofSize: 13.5, weight: .bold)
        header.textColor = accent
        header.textAlignment = .center
        header.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(header)

        let divider = UIView()
        divider.backgroundColor = accent.withAlphaComponent(0.25)
        divider.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(divider)

        let vScroll = UIScrollView()
        vScroll.contentInsetAdjustmentBehavior = .never
        vScroll.showsVerticalScrollIndicator = true
        vScroll.showsHorizontalScrollIndicator = false
        vScroll.alwaysBounceVertical = true
        vScroll.indicatorStyle = .white
        vScroll.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(vScroll)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        vScroll.addSubview(stack)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            header.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),

            divider.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            divider.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
            divider.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
            divider.heightAnchor.constraint(equalToConstant: 1),

            vScroll.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 7),
            vScroll.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -7),
            vScroll.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 7),
            vScroll.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -7),

            stack.topAnchor.constraint(equalTo: vScroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: vScroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: vScroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: vScroll.contentLayoutGuide.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: vScroll.frameLayoutGuide.widthAnchor)
        ])

        return (box, stack)
    }

    private func buildPresetsColumn() -> UIView {
        let (box, stack) = makeColumnShell(title: L10n.t("预设", "Presets"), accent: UIColor(red: 0.78, green: 0.84, blue: 1.0, alpha: 0.95))

        let addBtn = UIButton(type: .system)
        var cfg = UIButton.Configuration.filled()
        cfg.title = L10n.t("添加预设", "Add preset")
        cfg.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))
        cfg.imagePadding = 10
        cfg.baseBackgroundColor = UIColor(red: 0.16, green: 0.175, blue: 0.24, alpha: 1)
        cfg.baseForegroundColor = .white
        cfg.background.cornerRadius = 10
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
            var out = a; out.font = .systemFont(ofSize: 14, weight: .semibold); return out
        }
        addBtn.configuration = cfg
        addBtn.addAction(UIAction { [weak self] _ in self?.promptAddPreset() }, for: .touchUpInside)
        stack.addArrangedSubview(addBtn)

        presetsListStack.axis = .vertical
        presetsListStack.spacing = 8
        stack.addArrangedSubview(presetsListStack)
        return box
    }

    private func rebuildPresetsList() {
        presetsListStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if presets.isEmpty {
            let empty = UILabel()
            empty.text = L10n.t("保存常用 Mod 组合与参数\n下次一键切换", "Save favorite mod combos\nand settings here.")
            empty.numberOfLines = 0
            empty.textAlignment = .center
            empty.font = .systemFont(ofSize: 12)
            empty.textColor = UIColor(white: 1, alpha: 0.42)
            presetsListStack.addArrangedSubview(empty)
            return
        }
        for preset in presets {
            let card = UIView()
            card.backgroundColor = UIColor(red: 0.145, green: 0.155, blue: 0.215, alpha: 1)
            card.layer.cornerRadius = 10
            card.layer.borderWidth = 1
            card.layer.borderColor = (preset.mods == mods)
                ? UIColor(red: 0.45, green: 0.80, blue: 1.0, alpha: 0.85).cgColor
                : UIColor(white: 1, alpha: 0.08).cgColor

            let tapBtn = UIButton(type: .custom)
            tapBtn.translatesAutoresizingMaskIntoConstraints = false
            tapBtn.addAction(UIAction { [weak self] _ in
                self?.applyPreset(preset)
            }, for: .touchUpInside)
            card.addSubview(tapBtn)

            let nameLbl = UILabel()
            nameLbl.text = preset.name
            nameLbl.font = .systemFont(ofSize: 13.5, weight: .bold)
            nameLbl.textColor = .white
            nameLbl.lineBreakMode = .byTruncatingTail
            nameLbl.isUserInteractionEnabled = false
            nameLbl.translatesAutoresizingMaskIntoConstraints = false

            let subLbl = UILabel()
            subLbl.text = preset.mods.summaryText.isEmpty ? L10n.t("无模组 (NM)", "No Mod") : preset.mods.summaryText
            subLbl.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
            subLbl.textColor = UIColor(red: 0.72, green: 0.86, blue: 1.0, alpha: 0.85)
            subLbl.numberOfLines = 2
            subLbl.isUserInteractionEnabled = false
            subLbl.translatesAutoresizingMaskIntoConstraints = false

            let delBtn = UIButton(type: .system)
            delBtn.setImage(UIImage(systemName: "trash", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)), for: .normal)
            delBtn.tintColor = UIColor(red: 1.0, green: 0.48, blue: 0.48, alpha: 0.85)
            delBtn.translatesAutoresizingMaskIntoConstraints = false
            delBtn.addAction(UIAction { [weak self] _ in
                self?.presets = ModPresetStore.delete(id: preset.id)
                self?.rebuildPresetsList()
            }, for: .touchUpInside)

            card.addSubview(nameLbl)
            card.addSubview(subLbl)
            card.addSubview(delBtn)

            NSLayoutConstraint.activate([
                tapBtn.topAnchor.constraint(equalTo: card.topAnchor),
                tapBtn.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                tapBtn.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                tapBtn.trailingAnchor.constraint(equalTo: delBtn.leadingAnchor),

                delBtn.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
                delBtn.centerYAnchor.constraint(equalTo: card.centerYAnchor),
                delBtn.widthAnchor.constraint(equalToConstant: 28),
                delBtn.heightAnchor.constraint(equalToConstant: 28),

                nameLbl.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
                nameLbl.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
                nameLbl.trailingAnchor.constraint(equalTo: delBtn.leadingAnchor, constant: -4),

                subLbl.topAnchor.constraint(equalTo: nameLbl.bottomAnchor, constant: 3),
                subLbl.leadingAnchor.constraint(equalTo: nameLbl.leadingAnchor),
                subLbl.trailingAnchor.constraint(equalTo: nameLbl.trailingAnchor),
                subLbl.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8)
            ])
            presetsListStack.addArrangedSubview(card)
        }
    }

    private func buildCategoryColumn(_ category: ModCategory) -> UIView {
        let (box, stack) = makeColumnShell(title: category.title, accent: category.accentColor)
        for kind in category.mods {
            let card = ModCardView(kind: kind)
            card.onTap = { [weak self] in self?.toggle(kind) }
            card.onCustomize = { [weak self] in
                guard let self else { return }
                if !self.mods.has(kind) {
                    self.mods.toggle(kind)
                    Mods.saved = self.mods
                    self.refreshAll()
                    self.onChange()
                }
                self.openCustomize(focused: kind)
            }
            modCards[kind] = card
            stack.addArrangedSubview(card)
        }
        return box
    }

    // MARK: - Bottom Stats Bar

    private func buildBottomBar() -> UIView {
        let bar = UIView()
        bar.backgroundColor = UIColor(red: 0.08, green: 0.085, blue: 0.125, alpha: 0.97)
        bar.layer.borderWidth = 1
        bar.layer.borderColor = UIColor(white: 1, alpha: 0.09).cgColor
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)

        func makeStatPair(_ key: String, _ valueLabel: UILabel) -> UIStackView {
            let k = UILabel()
            k.text = key
            k.font = .systemFont(ofSize: 12, weight: .semibold)
            k.textColor = UIColor(white: 1, alpha: 0.58)
            valueLabel.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .bold)
            valueLabel.textColor = .white
            let s = UIStackView(arrangedSubviews: [k, valueLabel])
            s.axis = .horizontal
            s.spacing = 4
            s.alignment = .firstBaseline
            return s
        }

        let statsRow = UIStackView(arrangedSubviews: [
            makeStatPair("AR", arValueLabel),
            makeStatPair("OD", odValueLabel),
            makeStatPair("CS", csValueLabel),
            makeStatPair("HP", hpValueLabel),
            makeStatPair("BPM", bpmValueLabel)
        ])
        statsRow.axis = .horizontal
        statsRow.spacing = 14
        statsRow.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(statsRow)

        starsPillLabel.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .bold)
        starsPillLabel.textColor = UIColor(red: 0.65, green: 0.72, blue: 1.0, alpha: 1)
        starsPillLabel.textAlignment = .center
        let starsPill = wrapPill(starsPillLabel, bg: UIColor(red: 0.13, green: 0.14, blue: 0.24, alpha: 1), hPad: 10)

        rankedPillLabel.font = .systemFont(ofSize: 12.5, weight: .heavy)
        rankedPillLabel.textAlignment = .center
        let rankedPill = wrapPill(rankedPillLabel, bg: UIColor(red: 0.48, green: 0.90, blue: 0.38, alpha: 1), hPad: 12)
        rankedPill.tag = 901

        let scoreKey = UILabel()
        scoreKey.text = L10n.t("分数", "Score")
        scoreKey.font = .systemFont(ofSize: 12, weight: .semibold)
        scoreKey.textColor = UIColor(white: 1, alpha: 0.58)
        scoreMultLabel.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .bold)
        scoreMultLabel.textColor = .white
        let scoreStack = UIStackView(arrangedSubviews: [scoreKey, scoreMultLabel])
        scoreStack.axis = .horizontal
        scoreStack.spacing = 5
        scoreStack.alignment = .firstBaseline

        let rightStack = UIStackView(arrangedSubviews: [starsPill, rankedPill, scoreStack])
        rightStack.axis = .horizontal
        rightStack.spacing = 12
        rightStack.alignment = .center
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(rightStack)

        let safe = view.safeAreaLayoutGuide
        let statsLead = statsRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24)
        let rightTrail = rightStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        bottomStatsLeadingConstraint = statsLead
        bottomRightTrailingConstraint = rightTrail
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: safe.bottomAnchor, constant: -40),
            statsLead,
            statsRow.centerYAnchor.constraint(equalTo: bar.topAnchor, constant: 20),

            rightTrail,
            rightStack.centerYAnchor.constraint(equalTo: bar.topAnchor, constant: 20),
            rightStack.leadingAnchor.constraint(greaterThanOrEqualTo: statsRow.trailingAnchor, constant: 10)
        ])

        return bar
    }

    private func wrapPill(_ label: UILabel, bg: UIColor, hPad: CGFloat) -> UIView {
        let v = UIView()
        v.backgroundColor = bg
        v.layer.cornerRadius = 8
        v.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: v.topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -4),
            label.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: hPad),
            label.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -hPad)
        ])
        return v
    }

    // MARK: - Actions & Refresh

    private func toggle(_ kind: ModKind) {
        let wasActive = mods.has(kind)
        mods.toggle(kind)
        Mods.saved = mods
        Sounds.shared.play("menuclick")
        refreshAll()
        onChange()
        // Auto-hint configuration if Custom Speed / Difficulty Adjust is freshly turned on with default values
        if !wasActive, (kind == .customSpeed || kind == .difficultyAdjust), mods.extraInfo(for: kind) == nil {
            openCustomize(focused: kind)
        }
    }

    private func clearAllMods() {
        mods.active.removeAll()
        Mods.saved = mods
        Sounds.shared.play("menuclick")
        refreshAll()
        onChange()
    }

    private func applyPreset(_ preset: ModPreset) {
        mods = preset.mods
        Mods.saved = mods
        Sounds.shared.play("menuhit")
        refreshAll()
        onChange()
    }

    private func promptAddPreset() {
        let alert = UIAlertController(
            title: L10n.t("保存为预设", "Save Mod Preset"),
            message: mods.summaryText.isEmpty
                ? L10n.t("当前未选中任何 Mod", "Currently no mods selected")
                : mods.summaryText,
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = L10n.t("输入预设名称（例如：DT + CS1.3x）", "Preset name (e.g. DT + CS1.3x)")
            tf.text = self.mods.summaryText
        }
        alert.addAction(UIAlertAction(title: L10n.t("保存", "Save"), style: .default) { [weak self] _ in
            guard let self else { return }
            let name = alert.textFields?.first?.text ?? ""
            self.presets = ModPresetStore.add(name: name, mods: self.mods)
            self.rebuildPresetsList()
        })
        alert.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    private func openCustomize(focused: ModKind?) {
        let targets: [ModKind]
        if let focused {
            targets = [focused]
        } else {
            let activeCustom = mods.list.filter(\.isCustomizable)
            if activeCustom.isEmpty {
                let alert = UIAlertController(
                    title: L10n.t("暂无可自定义 Mod", "No Customizable Mods Selected"),
                    message: L10n.t("请先启用带有 ⚙ 图标的 Mod（如 Custom Speed、Difficulty Adjust、Flashlight、Mirror、Random、Approach Different、Muted、Wind Up/Down、Hidden），再点此调整参数。",
                                    "Select any mod with a ⚙ icon first (e.g. Custom Speed, Difficulty Adjust, Flashlight, Mirror, Random, Approach Different, Muted, Wind Up/Down, Hidden)."),
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: L10n.t("好的", "OK"), style: .default))
                present(alert, animated: true)
                return
            }
            targets = activeCustom
        }

        let sheet = ModCustomizeController(mods: mods, targetKinds: targets, previewContext: previewContext)
        sheet.onUpdate = { [weak self] updated in
            guard let self else { return }
            self.mods = updated
            Mods.saved = updated
            self.refreshAll()
            self.onChange()
        }
        present(sheet, animated: true)
    }

    @objc private func searchTextChanged() {
        searchQuery = (searchField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        applySearchFilter()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    private func applySearchFilter() {
        for category in ModCategory.allCases {
            var visibleInCat = 0
            for kind in category.mods {
                let match: Bool
                if searchQuery.isEmpty {
                    match = true
                } else {
                    let hay = "\(kind.title) \(kind.acronym) \(kind.descriptionText)".lowercased()
                    match = hay.contains(searchQuery)
                }
                modCards[kind]?.isHidden = !match
                if match { visibleInCat += 1 }
            }
            categoryContainers[category]?.isHidden = !searchQuery.isEmpty && visibleInCat == 0
        }
    }

    private func refreshAll() {
        for (kind, card) in modCards {
            card.update(selected: mods.has(kind), extra: mods.has(kind) ? mods.extraInfo(for: kind) : nil)
        }
        rebuildPresetsList()

        let hasCustom = mods.hasActiveCustomizableMod
        configureTopPillButton(
            customizeButton,
            title: L10n.t("自定义", "Customize"),
            symbol: "slider.horizontal.3",
            bg: hasCustom
                ? UIColor(red: 0.22, green: 0.42, blue: 0.78, alpha: 0.98)
                : UIColor(red: 0.14, green: 0.15, blue: 0.21, alpha: 0.95),
            fg: hasCustom ? .white : UIColor(white: 1, alpha: 0.50)
        )

        updateBottomStats()
    }

    private func updateBottomStats() {
        let baseCS = previewContext?.cs ?? 4
        let baseAR = previewContext?.ar ?? 9
        let baseOD = previewContext?.od ?? 8
        let baseHP = previewContext?.hp ?? 5
        let baseBPM = previewContext?.bpm ?? 180
        let baseStars = previewContext?.baseStars ?? 5.0

        let applied = Difficulty(map: Beatmap.stub(cs: baseCS, ar: baseAR, od: baseOD, hp: baseHP), mods: mods)
        let rate = mods.rate
        let effAR = AkatsukiPP.effectiveAR(baseAR: Double(applied.ar), rate: rate)
        let effOD = AkatsukiPP.effectiveOD(baseOD: Double(applied.od), rate: rate)

        let harderColor = UIColor(red: 1.0, green: 0.48, blue: 0.54, alpha: 1)
        let easierColor = UIColor(red: 0.50, green: 0.92, blue: 0.56, alpha: 1)
        func statColor(_ curr: Double, _ orig: Double) -> UIColor {
            if curr > orig + 0.05 { return harderColor }
            if curr < orig - 0.05 { return easierColor }
            return .white
        }

        arValueLabel.text = String(format: "%.2f", effAR)
        arValueLabel.textColor = statColor(effAR, Double(baseAR))
        odValueLabel.text = String(format: "%.2f", effOD)
        odValueLabel.textColor = statColor(effOD, Double(baseOD))
        csValueLabel.text = String(format: "%.2f", applied.cs)
        csValueLabel.textColor = statColor(Double(applied.cs), Double(baseCS))
        hpValueLabel.text = String(format: "%.2f", applied.hp)
        hpValueLabel.textColor = statColor(Double(applied.hp), Double(baseHP))

        if let range = mods.bpmRange(baseBPM: baseBPM) {
            bpmValueLabel.text = String(format: "%.0f-%.0f", range.min, range.max)
            bpmValueLabel.textColor = UIColor(red: 1.0, green: 0.78, blue: 0.42, alpha: 1)
        } else {
            let effBPM = baseBPM * rate
            bpmValueLabel.text = String(format: "%.0f", effBPM)
            bpmValueLabel.textColor = statColor(effBPM, baseBPM)
        }

        let shownStars: Double
        if let key = previewContext?.mapKey, let attrs = AkatsukiPP.attributes(forMapKey: key, mods: mods) {
            shownStars = attrs.stars
        } else {
            shownStars = AkatsukiPP.fallbackAttributes(stars: baseStars, mods: mods).stars
        }
        starsPillLabel.text = String(format: "★ %.2f", shownStars)

        let ranked = mods.isRanked
        rankedPillLabel.text = ranked ? "Ranked" : "Unranked"
        rankedPillLabel.textColor = ranked ? UIColor(white: 0.08, alpha: 1) : .white
        if let rankedPill = view.viewWithTag(901) {
            rankedPill.backgroundColor = ranked
                ? UIColor(red: 0.48, green: 0.90, blue: 0.38, alpha: 1)
                : UIColor(red: 0.42, green: 0.32, blue: 0.24, alpha: 0.95)
        }

        let mult = mods.scoreMultiplier(baseDifficulty: (baseCS, baseAR, baseOD, baseHP))
        scoreMultLabel.text = String(format: "%.2fx", mult)
        scoreMultLabel.textColor = mult > 1.005 ? easierColor : mult < 0.995 ? harderColor : .white
    }
}

// MARK: - Individual Lazer-Style Mod Card

private final class ModCardView: UIView {
    let kind: ModKind
    var onTap: () -> Void = {}
    var onCustomize: () -> Void = {}

    private let iconContainer = UIView()
    private let titleLabel = UILabel()
    private let descLabel = UILabel()
    private let extraBadge = UILabel()
    private let gearButton = UIButton(type: .system)

    init(kind: ModKind) {
        self.kind = kind
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = 10
        layer.borderWidth = 1.5
        clipsToBounds = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true

        let tapBtn = UIButton(type: .custom)
        tapBtn.translatesAutoresizingMaskIntoConstraints = false
        tapBtn.addAction(UIAction { [weak self] _ in self?.onTap() }, for: .touchUpInside)
        addSubview(tapBtn)

        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.layer.cornerRadius = 8
        iconContainer.clipsToBounds = true
        iconContainer.isUserInteractionEnabled = false
        addSubview(iconContainer)

        if Assets.exists(kind.icon) {
            let tex = Assets.texture(kind.icon)
            let img = UIImage(cgImage: tex.cgImage(), scale: 1, orientation: .up)
            let iv = UIImageView(image: img)
            iv.contentMode = .scaleAspectFit
            iv.translatesAutoresizingMaskIntoConstraints = false
            iconContainer.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.topAnchor.constraint(equalTo: iconContainer.topAnchor),
                iv.bottomAnchor.constraint(equalTo: iconContainer.bottomAnchor),
                iv.leadingAnchor.constraint(equalTo: iconContainer.leadingAnchor),
                iv.trailingAnchor.constraint(equalTo: iconContainer.trailingAnchor)
            ])
        } else {
            iconContainer.backgroundColor = kind.category.accentColor.withAlphaComponent(0.24)
            iconContainer.layer.borderWidth = 1.2
            iconContainer.layer.borderColor = kind.category.accentColor.withAlphaComponent(0.75).cgColor
            let acr = UILabel()
            acr.text = kind.acronym
            acr.font = .systemFont(ofSize: 15, weight: .heavy)
            acr.textColor = .white
            acr.textAlignment = .center
            acr.translatesAutoresizingMaskIntoConstraints = false
            iconContainer.addSubview(acr)
            NSLayoutConstraint.activate([
                acr.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
                acr.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor)
            ])
        }

        titleLabel.text = kind.title
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        extraBadge.font = .monospacedSystemFont(ofSize: 10, weight: .bold)
        extraBadge.textColor = UIColor(white: 0.08, alpha: 1)
        extraBadge.backgroundColor = kind.category.accentColor
        extraBadge.layer.cornerRadius = 5
        extraBadge.clipsToBounds = true
        extraBadge.textAlignment = .center
        extraBadge.isHidden = true
        extraBadge.isUserInteractionEnabled = false
        extraBadge.setContentHuggingPriority(.required, for: .horizontal)
        extraBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleRow = UIStackView(arrangedSubviews: [titleLabel, extraBadge])
        titleRow.axis = .horizontal
        titleRow.spacing = 5
        titleRow.alignment = .center
        titleRow.isUserInteractionEnabled = false
        titleRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleRow)

        descLabel.text = kind.descriptionText
        descLabel.font = .systemFont(ofSize: 11, weight: .regular)
        descLabel.textColor = UIColor(white: 1, alpha: 0.62)
        descLabel.numberOfLines = 2
        descLabel.lineBreakMode = .byTruncatingTail
        descLabel.isUserInteractionEnabled = false
        descLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(descLabel)

        gearButton.setImage(UIImage(systemName: "slider.horizontal.3",
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)), for: .normal)
        gearButton.tintColor = UIColor(white: 1, alpha: 0.72)
        gearButton.backgroundColor = UIColor(white: 1, alpha: 0.08)
        gearButton.layer.cornerRadius = 7
        gearButton.isHidden = !kind.isCustomizable
        gearButton.translatesAutoresizingMaskIntoConstraints = false
        gearButton.addAction(UIAction { [weak self] _ in self?.onCustomize() }, for: .touchUpInside)
        addSubview(gearButton)

        let contentTrailing = kind.isCustomizable ? gearButton.leadingAnchor : trailingAnchor
        let trailingConst: CGFloat = kind.isCustomizable ? -6 : -8

        NSLayoutConstraint.activate([
            tapBtn.topAnchor.constraint(equalTo: topAnchor),
            tapBtn.bottomAnchor.constraint(equalTo: bottomAnchor),
            tapBtn.leadingAnchor.constraint(equalTo: leadingAnchor),
            tapBtn.trailingAnchor.constraint(equalTo: contentTrailing),

            iconContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            iconContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconContainer.widthAnchor.constraint(equalToConstant: 38),
            iconContainer.heightAnchor.constraint(equalToConstant: 38),

            gearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            gearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            gearButton.widthAnchor.constraint(equalToConstant: 24),
            gearButton.heightAnchor.constraint(equalToConstant: 24),

            titleRow.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            titleRow.leadingAnchor.constraint(equalTo: iconContainer.trailingAnchor, constant: 8),
            titleRow.trailingAnchor.constraint(equalTo: contentTrailing, constant: trailingConst),

            descLabel.topAnchor.constraint(equalTo: titleRow.bottomAnchor, constant: 1.5),
            descLabel.leadingAnchor.constraint(equalTo: titleRow.leadingAnchor),
            descLabel.trailingAnchor.constraint(equalTo: contentTrailing, constant: trailingConst),
            descLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6)
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update(selected: Bool, extra: String?) {
        let accent = kind.category.accentColor
        if selected {
            backgroundColor = accent.withAlphaComponent(0.26)
            layer.borderColor = accent.withAlphaComponent(0.95).cgColor
            descLabel.textColor = UIColor(white: 1, alpha: 0.85)
            gearButton.tintColor = .white
            gearButton.backgroundColor = accent.withAlphaComponent(0.45)
        } else {
            backgroundColor = UIColor(red: 0.145, green: 0.155, blue: 0.215, alpha: 1)
            layer.borderColor = UIColor(white: 1, alpha: 0.06).cgColor
            descLabel.textColor = UIColor(white: 1, alpha: 0.60)
            gearButton.tintColor = UIColor(white: 1, alpha: 0.60)
            gearButton.backgroundColor = UIColor(white: 1, alpha: 0.08)
        }
        if let extra, !extra.isEmpty {
            extraBadge.text = " \(extra) "
            extraBadge.isHidden = false
        } else {
            extraBadge.isHidden = true
        }
    }
}

// MARK: - Level-3 Mod Customization Drawer

final class ModCustomizeController: UIViewController {
    var onUpdate: (Mods) -> Void = { _ in }

    private var mods: Mods
    private let targetKinds: [ModKind]
    private let previewContext: ModPreviewContext?
    private let contentStack = UIStackView()

    init(mods: Mods, targetKinds: [ModKind], previewContext: ModPreviewContext?) {
        self.mods = mods
        self.targetKinds = targetKinds
        self.previewContext = previewContext
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .clear

        let backdrop = UIButton(type: .custom)
        backdrop.backgroundColor = UIColor(white: 0, alpha: 0.58)
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        view.addSubview(backdrop)

        let panel = UIView()
        panel.backgroundColor = UIColor(red: 0.09, green: 0.095, blue: 0.14, alpha: 0.98)
        panel.layer.cornerRadius = 16
        panel.layer.borderWidth = 1
        panel.layer.borderColor = UIColor(white: 1, alpha: 0.14).cgColor
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)

        let title = UILabel()
        title.text = targetKinds.count == 1
            ? "\(targetKinds[0].title)  \(L10n.t("参数设置", "Settings"))"
            : L10n.t("自定义 Mod 参数", "Customize Mods")
        title.font = .systemFont(ofSize: 18, weight: .bold)
        title.textColor = .white
        title.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(title)

        let resetBtn = UIButton(type: .system)
        resetBtn.setTitle(L10n.t("重置", "Reset"), for: .normal)
        resetBtn.titleLabel?.font = .systemFont(ofSize: 13.5, weight: .semibold)
        resetBtn.tintColor = UIColor(red: 1.0, green: 0.55, blue: 0.55, alpha: 1)
        resetBtn.translatesAutoresizingMaskIntoConstraints = false
        resetBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            for k in self.targetKinds { self.mods.settings.reset(k) }
            self.emitChange()
            self.rebuildSections()
        }, for: .touchUpInside)
        panel.addSubview(resetBtn)

        let doneBtn = UIButton(type: .system)
        var doneCfg = UIButton.Configuration.filled()
        doneCfg.title = L10n.t("完成", "Done")
        doneCfg.baseBackgroundColor = UIColor(red: 0.25, green: 0.55, blue: 0.95, alpha: 1)
        doneCfg.baseForegroundColor = .white
        doneCfg.background.cornerRadius = 9
        doneCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
        doneBtn.configuration = doneCfg
        doneBtn.translatesAutoresizingMaskIntoConstraints = false
        doneBtn.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        panel.addSubview(doneBtn)

        let scroll = UIScrollView()
        scroll.showsVerticalScrollIndicator = true
        scroll.indicatorStyle = .white
        scroll.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(scroll)

        contentStack.axis = .vertical
        contentStack.spacing = 14
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(contentStack)

        let safe = view.safeAreaLayoutGuide
        let prefW = panel.widthAnchor.constraint(equalToConstant: 540)
        prefW.priority = .defaultHigh
        prefW.isActive = true
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            panel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            panel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            panel.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            panel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 24),
            panel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -24),
            panel.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor, constant: 14),
            panel.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor, constant: -14),
            panel.heightAnchor.constraint(equalTo: safe.heightAnchor, multiplier: 0.88),

            title.topAnchor.constraint(equalTo: panel.topAnchor, constant: 16),
            title.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 18),

            doneBtn.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            doneBtn.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -16),

            resetBtn.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            resetBtn.trailingAnchor.constraint(equalTo: doneBtn.leadingAnchor, constant: -12),

            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 14),
            scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -14),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -16),

            contentStack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            contentStack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            contentStack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])

        rebuildSections()
    }

    private func emitChange() {
        mods.enforceSettingConflicts()
        onUpdate(mods)
    }

    private func rebuildSections() {
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for kind in targetKinds {
            contentStack.addArrangedSubview(buildSection(for: kind))
        }
    }

    private func buildSection(for kind: ModKind) -> UIView {
        let card = UIView()
        card.backgroundColor = UIColor(red: 0.135, green: 0.145, blue: 0.205, alpha: 1)
        card.layer.cornerRadius = 12
        card.layer.borderWidth = 1
        card.layer.borderColor = kind.category.accentColor.withAlphaComponent(0.35).cgColor

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14)
        ])

        let header = UILabel()
        header.text = "\(kind.acronym)  •  \(kind.title)"
        header.font = .systemFont(ofSize: 15, weight: .bold)
        header.textColor = kind.category.accentColor
        stack.addArrangedSubview(header)

        switch kind {
        case .customSpeed:
            stack.addArrangedSubview(makeSliderRow(
                title: L10n.t("播放倍速", "Track rate multiplier"),
                minVal: 0.50, maxVal: 2.00, step: 0.05,
                value: mods.settings.customSpeedRate,
                format: { String(format: "%.2fx", $0) }
            ) { [weak self] v in
                self?.mods.settings.customSpeedRate = v
                self?.emitChange()
            })
            let quickRow = UIStackView()
            quickRow.axis = .horizontal
            quickRow.spacing = 6
            quickRow.distribution = .fillEqually
            for presetRate in [0.75, 1.0, 1.25, 1.5, 1.75, 2.0] {
                let b = UIButton(type: .system)
                b.setTitle(String(format: "%.2fx", presetRate), for: .normal)
                b.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
                b.setTitleColor(.white, for: .normal)
                b.backgroundColor = UIColor(white: 1, alpha: 0.10)
                b.layer.cornerRadius = 7
                b.heightAnchor.constraint(equalToConstant: 30).isActive = true
                b.addAction(UIAction { [weak self] _ in
                    self?.mods.settings.customSpeedRate = presetRate
                    self?.emitChange()
                    self?.rebuildSections()
                }, for: .touchUpInside)
                quickRow.addArrangedSubview(b)
            }
            stack.addArrangedSubview(quickRow)

        case .difficultyAdjust:
            let defCS = Double(previewContext?.cs ?? 4)
            let defAR = Double(previewContext?.ar ?? 9)
            let defOD = Double(previewContext?.od ?? 8)
            let defHP = Double(previewContext?.hp ?? 5)
            stack.addArrangedSubview(makeOptionalSliderRow(
                title: L10n.t("圆圈大小 (CS)", "Circle size (CS)"),
                minVal: 0, maxVal: 15, step: 0.1, defaultVal: defCS,
                current: mods.settings.daCS.map(Double.init)
            ) { [weak self] v in
                self?.mods.settings.daCS = v.map(Float.init)
                self?.emitChange()
            })
            stack.addArrangedSubview(makeOptionalSliderRow(
                title: L10n.t("缩圈速度 (AR)", "Approach rate (AR)"),
                minVal: 0, maxVal: 12.5, step: 0.1, defaultVal: defAR,
                current: mods.settings.daAR.map(Double.init)
            ) { [weak self] v in
                self?.mods.settings.daAR = v.map(Float.init)
                self?.emitChange()
            })
            stack.addArrangedSubview(makeOptionalSliderRow(
                title: L10n.t("判定严格度 (OD)", "Overall difficulty (OD)"),
                minVal: 0, maxVal: 11, step: 0.1, defaultVal: defOD,
                current: mods.settings.daOD.map(Double.init)
            ) { [weak self] v in
                self?.mods.settings.daOD = v.map(Float.init)
                self?.emitChange()
            })
            stack.addArrangedSubview(makeOptionalSliderRow(
                title: L10n.t("掉血速度 (HP)", "Health drain (HP)"),
                minVal: 0, maxVal: 11, step: 0.1, defaultVal: defHP,
                current: mods.settings.daHP.map(Double.init)
            ) { [weak self] v in
                self?.mods.settings.daHP = v.map(Float.init)
                self?.emitChange()
            })

        case .hidden:
            stack.addArrangedSubview(makeToggleRow(
                title: L10n.t("仅隐藏缩圈（不淡出圆圈与滑条）", "Only fade approach circles"),
                isOn: mods.settings.hdOnlyFadeApproachCircles
            ) { [weak self] on in
                self?.mods.settings.hdOnlyFadeApproachCircles = on
                self?.emitChange()
            })

        case .flashlight:
            stack.addArrangedSubview(makeSliderRow(
                title: L10n.t("手电筒跟随延迟", "Flashlight follow delay"),
                minVal: 0.12, maxVal: 1.20, step: 0.12,
                value: mods.settings.flFollowDelay,
                format: { "\(Int(($0 * 1000).rounded())) ms" }
            ) { [weak self] v in
                self?.mods.settings.flFollowDelay = v
                self?.emitChange()
            })
            stack.addArrangedSubview(makeSliderRow(
                title: L10n.t("手电筒视野倍率", "Flashlight size"),
                minVal: 0.5, maxVal: 2.0, step: 0.1,
                value: mods.settings.flSizeMultiplier,
                format: { String(format: "%.1fx", $0) }
            ) { [weak self] v in
                self?.mods.settings.flSizeMultiplier = v
                self?.emitChange()
            })
            stack.addArrangedSubview(makeToggleRow(
                title: L10n.t("随连击数缩小视野 (100x / 200x)", "Change size based on combo"),
                isOn: mods.settings.flComboBasedSize
            ) { [weak self] on in
                self?.mods.settings.flComboBasedSize = on
                self?.emitChange()
            })

        case .mirror:
            let lbl = UILabel()
            lbl.text = L10n.t("翻转轴向", "Flipped axes")
            lbl.font = .systemFont(ofSize: 13.5, weight: .medium)
            lbl.textColor = .white
            let seg = UISegmentedControl(items: MirrorAxis.allCases.map(\.localizedTitle))
            seg.selectedSegmentIndex = MirrorAxis.allCases.firstIndex(of: mods.settings.mirrorAxis) ?? 0
            seg.addAction(UIAction { [weak self] a in
                let idx = (a.sender as! UISegmentedControl).selectedSegmentIndex
                if idx >= 0 && idx < MirrorAxis.allCases.count {
                    self?.mods.settings.mirrorAxis = MirrorAxis.allCases[idx]
                    self?.emitChange()
                }
            }, for: .valueChanged)
            let row = UIStackView(arrangedSubviews: [lbl, seg])
            row.axis = .horizontal
            row.spacing = 12
            row.alignment = .center
            stack.addArrangedSubview(row)

        case .random:
            let seedLabel = UILabel()
            seedLabel.text = L10n.t("随机种子（留空则每次随机）", "Seed (blank = random)")
            seedLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
            seedLabel.textColor = .white

            let seedField = UITextField()
            seedField.text = mods.settings.randomSeed.map(String.init) ?? ""
            seedField.placeholder = L10n.t("随机", "Random")
            seedField.keyboardType = .numberPad
            seedField.textColor = .white
            seedField.backgroundColor = UIColor(white: 1, alpha: 0.10)
            seedField.layer.cornerRadius = 7
            seedField.textAlignment = .center
            seedField.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .semibold)
            seedField.widthAnchor.constraint(equalToConstant: 110).isActive = true
            seedField.heightAnchor.constraint(equalToConstant: 32).isActive = true
            seedField.addAction(UIAction { [weak self, weak seedField] _ in
                let txt = (seedField?.text ?? "").trimmingCharacters(in: .whitespaces)
                self?.mods.settings.randomSeed = Int(txt)
                self?.emitChange()
            }, for: .editingChanged)

            let rollBtn = UIButton(type: .system)
            rollBtn.setTitle("🎲", for: .normal)
            rollBtn.backgroundColor = UIColor(white: 1, alpha: 0.12)
            rollBtn.layer.cornerRadius = 7
            rollBtn.widthAnchor.constraint(equalToConstant: 34).isActive = true
            rollBtn.heightAnchor.constraint(equalToConstant: 32).isActive = true
            rollBtn.addAction(UIAction { [weak self, weak seedField] _ in
                let s = Int.random(in: 1...999_999)
                seedField?.text = "\(s)"
                self?.mods.settings.randomSeed = s
                self?.emitChange()
            }, for: .touchUpInside)

            let seedRow = UIStackView(arrangedSubviews: [seedLabel, seedField, rollBtn])
            seedRow.axis = .horizontal
            seedRow.spacing = 8
            seedRow.alignment = .center
            stack.addArrangedSubview(seedRow)

            stack.addArrangedSubview(makeSliderRow(
                title: L10n.t("折角锐度", "Angle sharpness"),
                minVal: 1.0, maxVal: 10.0, step: 0.1,
                value: mods.settings.randomAngleSharpness,
                format: { String(format: "%.1f", $0) }
            ) { [weak self] v in
                self?.mods.settings.randomAngleSharpness = v
                self?.emitChange()
            })

        case .approachDifferent:
            stack.addArrangedSubview(makeSliderRow(
                title: L10n.t("初始缩圈倍率", "Initial size"),
                minVal: 1.5, maxVal: 10.0, step: 0.1,
                value: mods.settings.adInitialScale,
                format: { String(format: "%.1fx", $0) }
            ) { [weak self] v in
                self?.mods.settings.adInitialScale = v
                self?.emitChange()
            })
            let styleLbl = UILabel()
            styleLbl.text = L10n.t("缩圈动画曲线", "Animation style")
            styleLbl.font = .systemFont(ofSize: 13.5, weight: .medium)
            styleLbl.textColor = .white
            let styleBtn = UIButton(type: .system)
            var scfg = UIButton.Configuration.filled()
            scfg.title = mods.settings.adStyle.localizedTitle
            scfg.image = UIImage(systemName: "chevron.up.chevron.down",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
            scfg.imagePlacement = .trailing
            scfg.imagePadding = 6
            scfg.baseBackgroundColor = UIColor(white: 1, alpha: 0.12)
            scfg.baseForegroundColor = .white
            scfg.background.cornerRadius = 8
            styleBtn.configuration = scfg
            styleBtn.showsMenuAsPrimaryAction = true
            styleBtn.menu = UIMenu(children: ApproachStyle.allCases.map { style in
                UIAction(title: style.localizedTitle, state: style == mods.settings.adStyle ? .on : .off) { [weak self] _ in
                    self?.mods.settings.adStyle = style
                    self?.emitChange()
                    self?.rebuildSections()
                }
            })
            let styleRow = UIStackView(arrangedSubviews: [styleLbl, styleBtn])
            styleRow.axis = .horizontal
            styleRow.spacing = 10
            styleRow.alignment = .center
            stack.addArrangedSubview(styleRow)

        case .muted:
            stack.addArrangedSubview(makeToggleRow(
                title: L10n.t("开局静音（随连击恢复音量）", "Start muted"),
                isOn: mods.settings.mutedStartMuted
            ) { [weak self] on in
                self?.mods.settings.mutedStartMuted = on
                self?.emitChange()
                self?.rebuildSections()
            })
            stack.addArrangedSubview(makeToggleRow(
                title: L10n.t("启用节拍器", "Enable metronome"),
                isOn: mods.settings.mutedEnableMetronome
            ) { [weak self] on in
                self?.mods.settings.mutedEnableMetronome = on
                self?.emitChange()
            })
            let minCombo: Double = mods.settings.mutedStartMuted ? 1 : 0
            stack.addArrangedSubview(makeSliderRow(
                title: L10n.t("达到目标音量所需连击", "Final volume at combo"),
                minVal: minCombo, maxVal: 500, step: 5,
                value: Double(max(Int(minCombo), mods.settings.mutedComboCount)),
                format: { "\(Int($0.rounded()))x" }
            ) { [weak self] v in
                self?.mods.settings.mutedComboCount = Int(v.rounded())
                self?.emitChange()
            })
            stack.addArrangedSubview(makeToggleRow(
                title: L10n.t("同时静音打击音效", "Mute hit sounds"),
                isOn: mods.settings.mutedAffectsHitSounds
            ) { [weak self] on in
                self?.mods.settings.mutedAffectsHitSounds = on
                self?.emitChange()
            })

        case .windUp:
            stack.addArrangedSubview(makeSliderRow(
                title: L10n.t("起始倍速", "Initial rate"),
                minVal: 0.50, maxVal: 1.95, step: 0.05,
                value: mods.settings.windUpInitialRate,
                format: { String(format: "%.2fx", $0) }
            ) { [weak self] v in
                guard let self else { return }
                self.mods.settings.windUpInitialRate = v
                if self.mods.settings.windUpFinalRate <= v + 0.001 {
                    self.mods.settings.windUpFinalRate = min(2.0, v + 0.05)
                    self.emitChange()
                    self.rebuildSections()
                } else {
                    self.emitChange()
                }
            })
            stack.addArrangedSubview(makeSliderRow(
                title: L10n.t("最终倍速", "Final rate"),
                minVal: 0.55, maxVal: 2.00, step: 0.05,
                value: mods.settings.windUpFinalRate,
                format: { String(format: "%.2fx", $0) }
            ) { [weak self] v in
                guard let self else { return }
                self.mods.settings.windUpFinalRate = v
                if self.mods.settings.windUpInitialRate >= v - 0.001 {
                    self.mods.settings.windUpInitialRate = max(0.50, v - 0.05)
                    self.emitChange()
                    self.rebuildSections()
                } else {
                    self.emitChange()
                }
            })

        case .windDown:
            stack.addArrangedSubview(makeSliderRow(
                title: L10n.t("起始倍速", "Initial rate"),
                minVal: 0.55, maxVal: 2.00, step: 0.05,
                value: mods.settings.windDownInitialRate,
                format: { String(format: "%.2fx", $0) }
            ) { [weak self] v in
                guard let self else { return }
                self.mods.settings.windDownInitialRate = v
                if self.mods.settings.windDownFinalRate >= v - 0.001 {
                    self.mods.settings.windDownFinalRate = max(0.50, v - 0.05)
                    self.emitChange()
                    self.rebuildSections()
                } else {
                    self.emitChange()
                }
            })
            stack.addArrangedSubview(makeSliderRow(
                title: L10n.t("最终倍速", "Final rate"),
                minVal: 0.50, maxVal: 1.95, step: 0.05,
                value: mods.settings.windDownFinalRate,
                format: { String(format: "%.2fx", $0) }
            ) { [weak self] v in
                guard let self else { return }
                self.mods.settings.windDownFinalRate = v
                if self.mods.settings.windDownInitialRate <= v + 0.001 {
                    self.mods.settings.windDownInitialRate = min(2.00, v + 0.05)
                    self.emitChange()
                    self.rebuildSections()
                } else {
                    self.emitChange()
                }
            })

        default:
            break
        }

        return card
    }

    private func makeToggleRow(title: String, isOn: Bool, onChange: @escaping (Bool) -> Void) -> UIView {
        let lbl = UILabel()
        lbl.text = title
        lbl.font = .systemFont(ofSize: 13.5, weight: .medium)
        lbl.textColor = .white
        lbl.numberOfLines = 0
        let sw = UISwitch()
        sw.isOn = isOn
        sw.onTintColor = UIColor(red: 0.35, green: 0.65, blue: 1.0, alpha: 1)
        sw.addAction(UIAction { a in onChange((a.sender as! UISwitch).isOn) }, for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [lbl, sw])
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center
        return row
    }

    private func makeSliderRow(title: String, minVal: Double, maxVal: Double, step: Double,
                               value: Double, format: @escaping (Double) -> String,
                               onChange: @escaping (Double) -> Void) -> UIView {
        let lbl = UILabel()
        lbl.text = title
        lbl.font = .systemFont(ofSize: 13, weight: .medium)
        lbl.textColor = UIColor(white: 1, alpha: 0.88)

        let valLbl = UILabel()
        valLbl.text = format(value)
        valLbl.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .bold)
        valLbl.textColor = UIColor(red: 0.60, green: 0.86, blue: 1.0, alpha: 1)
        valLbl.textAlignment = .right

        let top = UIStackView(arrangedSubviews: [lbl, valLbl])
        top.axis = .horizontal
        top.alignment = .center

        let slider = UISlider()
        slider.minimumValue = Float(minVal)
        slider.maximumValue = Float(maxVal)
        slider.value = Float(min(maxVal, max(minVal, value)))
        slider.minimumTrackTintColor = UIColor(red: 0.42, green: 0.72, blue: 1.0, alpha: 1)
        slider.addAction(UIAction { a in
            let raw = Double((a.sender as! UISlider).value)
            let snapped = (raw / step).rounded() * step
            let clamped = min(maxVal, max(minVal, snapped))
            valLbl.text = format(clamped)
            onChange(clamped)
        }, for: .valueChanged)

        let stack = UIStackView(arrangedSubviews: [top, slider])
        stack.axis = .vertical
        stack.spacing = 4
        return stack
    }

    private func makeOptionalSliderRow(title: String, minVal: Double, maxVal: Double, step: Double,
                                       defaultVal: Double, current: Double?,
                                       onChange: @escaping (Double?) -> Void) -> UIView {
        let sw = UISwitch()
        sw.isOn = current != nil
        sw.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        sw.onTintColor = UIColor(red: 0.68, green: 0.50, blue: 1.0, alpha: 1)

        let lbl = UILabel()
        lbl.text = title
        lbl.font = .systemFont(ofSize: 13, weight: .medium)
        lbl.textColor = current != nil ? .white : UIColor(white: 1, alpha: 0.55)

        let valLbl = UILabel()
        valLbl.text = current != nil ? String(format: "%.1f", current!) : String(format: L10n.t("默认 (%.1f)", "Map (%.1f)"), defaultVal)
        valLbl.font = .monospacedDigitSystemFont(ofSize: 13, weight: .bold)
        valLbl.textColor = current != nil ? UIColor(red: 0.78, green: 0.68, blue: 1.0, alpha: 1) : UIColor(white: 1, alpha: 0.45)
        valLbl.textAlignment = .right

        let top = UIStackView(arrangedSubviews: [sw, lbl, valLbl])
        top.axis = .horizontal
        top.spacing = 6
        top.alignment = .center

        let slider = UISlider()
        slider.minimumValue = Float(minVal)
        slider.maximumValue = Float(maxVal)
        slider.value = Float(min(maxVal, max(minVal, current ?? defaultVal)))
        slider.isEnabled = current != nil
        slider.alpha = current != nil ? 1.0 : 0.4
        slider.minimumTrackTintColor = UIColor(red: 0.68, green: 0.50, blue: 1.0, alpha: 1)

        sw.addAction(UIAction { [weak slider, weak lbl, weak valLbl] a in
            let on = (a.sender as! UISwitch).isOn
            slider?.isEnabled = on
            slider?.alpha = on ? 1.0 : 0.4
            lbl?.textColor = on ? .white : UIColor(white: 1, alpha: 0.55)
            if on {
                let raw = Double(slider?.value ?? Float(defaultVal))
                let snapped = min(maxVal, max(minVal, (raw / step).rounded() * step))
                valLbl?.text = String(format: "%.1f", snapped)
                valLbl?.textColor = UIColor(red: 0.78, green: 0.68, blue: 1.0, alpha: 1)
                onChange(snapped)
            } else {
                valLbl?.text = String(format: L10n.t("默认 (%.1f)", "Map (%.1f)"), defaultVal)
                valLbl?.textColor = UIColor(white: 1, alpha: 0.45)
                onChange(nil)
            }
        }, for: .valueChanged)

        slider.addAction(UIAction { [weak valLbl] a in
            let raw = Double((a.sender as! UISlider).value)
            let snapped = min(maxVal, max(minVal, (raw / step).rounded() * step))
            valLbl?.text = String(format: "%.1f", snapped)
            onChange(snapped)
        }, for: .valueChanged)

        let stack = UIStackView(arrangedSubviews: [top, slider])
        stack.axis = .vertical
        stack.spacing = 4
        return stack
    }
}
