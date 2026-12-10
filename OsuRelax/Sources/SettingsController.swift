import UIKit
import UniformTypeIdentifiers

/// osu!stable / osu!lazer style left slide-out Settings drawer:
/// - Slides in smoothly from the left edge, leaving the dimmed game screen visible on the right (tap outside to close).
/// - Far-left sidebar lists every category with icon + active accent indicator; tapping jumps smoothly to that section.
/// - Center scrolling column displays all settings continuously with live scroll-spy and a top real-time search bar.
final class SettingsController: UIViewController, UIScrollViewDelegate, UITextFieldDelegate,
                                UIDocumentPickerDelegate, UIImagePickerControllerDelegate,
                                UINavigationControllerDelegate {

    private enum Item {
        case language
        case toggle(String, String)                       // title, key
        case slider(String, String, Int, Int, String)     // title, key, min, max, unit
        case color(String, String)
        case action(String, String?, Bool, () -> Void)    // title, detail, destructive, action
        case info(String)

        var searchableText: String {
            switch self {
            case .language:
                return "language 语言 中文 english 界面语言"
            case let .toggle(title, key):
                return "\(title) \(key)"
            case let .slider(title, key, _, _, _):
                return "\(title) \(key)"
            case let .color(title, key):
                return "\(title) \(key)"
            case let .action(title, detail, _, _):
                return "\(title) \(detail ?? "")"
            case let .info(text):
                return text
            }
        }
    }

    private struct Section {
        let id: String
        let title: String
        let symbol: String
        let items: [Item]
    }

    // Palette tuned to sleek osu! dark slate + light-blue accent
    private let railBg       = UIColor(red: 0.085, green: 0.095, blue: 0.135, alpha: 0.98)
    private let panelBg      = UIColor(red: 0.125, green: 0.138, blue: 0.188, alpha: 0.98)
    private let cardBg       = UIColor(red: 0.165, green: 0.182, blue: 0.245, alpha: 1.0)
    private let accentBlue   = UIColor(red: 0.42,  green: 0.78,  blue: 1.00,  alpha: 1.0)
    private let dangerRed    = UIColor(red: 0.96,  green: 0.42,  blue: 0.46,  alpha: 1.0)

    private var sections: [Section] = []
    private var searchQuery = ""
    private var selectedCategoryIndex = 0
    private var isProgrammaticScroll = false
    private var hasAnimatedIn = false

    // Root & drawer containers
    private let backdropButton = UIButton(type: .custom)
    private let drawerContainer = UIView()
    private var drawerWidthConstraint: NSLayoutConstraint?
    private var railWidthConstraint: NSLayoutConstraint?
    private var railContentLeadingConstraint: NSLayoutConstraint?

    // Left sidebar
    private let railView = UIView()
    private let railHeaderLabel = UILabel()
    private let railScroll = UIScrollView()
    private let railStack = UIStackView()
    private var categoryRows: [CategoryRowButton] = []

    // Right settings column
    private let contentPanel = UIView()
    private let searchField = UITextField()
    private let contentScroll = UIScrollView()
    private let contentStack = UIStackView()
    private let emptySearchLabel = UILabel()
    private var sectionViews: [UIView] = []

    init() {
        super.init(nibName: nil, bundle: nil)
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

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .clear

        setupLayout()
        reloadAll(preserveScroll: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let totalW = view.bounds.width
        guard totalW > 0 else { return }

        let leftSafe = view.safeAreaInsets.left
        let railLead = max(10, leftSafe)
        railContentLeadingConstraint?.constant = railLead

        // Left rail expands slightly if Dynamic Island sits on the left edge so icons/text never clip
        let baseRailW: CGFloat = totalW > 950 ? 176 : 154
        let railW = baseRailW + max(0, leftSafe - 10)
        railWidthConstraint?.constant = railW

        // Drawer occupies ~66–72% of screen width (matching osu!stable/lazer left overlay proportions)
        let targetDrawerW = min(690, max(510, floor(totalW * 0.69)))
        let clampedDrawerW = min(targetDrawerW, totalW - 76)
        drawerWidthConstraint?.constant = clampedDrawerW

        if !hasAnimatedIn {
            hasAnimatedIn = true
            drawerContainer.transform = CGAffineTransform(translationX: -clampedDrawerW, y: 0)
            backdropButton.alpha = 0
            UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.92, initialSpringVelocity: 0.4, options: [.curveEaseOut]) {
                self.drawerContainer.transform = .identity
                self.backdropButton.alpha = 1
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        MusicPlayer.shared.applyVolume()
    }

    private func dismissDrawer() {
        view.endEditing(true)
        MusicPlayer.shared.applyVolume()
        let w = drawerContainer.bounds.width > 0 ? drawerContainer.bounds.width : 600
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseIn], animations: {
            self.drawerContainer.transform = CGAffineTransform(translationX: -w, y: 0)
            self.backdropButton.alpha = 0
        }) { _ in
            self.dismiss(animated: false)
        }
    }

    // MARK: - Layout

    private func setupLayout() {
        // Dimmed backdrop covering the right visible game area (tap outside to close)
        backdropButton.backgroundColor = UIColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 0.54)
        backdropButton.translatesAutoresizingMaskIntoConstraints = false
        backdropButton.addAction(UIAction { [weak self] _ in self?.dismissDrawer() }, for: .touchUpInside)
        view.addSubview(backdropButton)

        // Left slide-out drawer container
        drawerContainer.backgroundColor = panelBg
        drawerContainer.layer.shadowColor = UIColor.black.cgColor
        drawerContainer.layer.shadowOpacity = 0.55
        drawerContainer.layer.shadowRadius = 22
        drawerContainer.layer.shadowOffset = CGSize(width: 8, height: 0)
        drawerContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(drawerContainer)

        let swipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeLeft))
        swipeLeft.direction = .left
        drawerContainer.addGestureRecognizer(swipeLeft)

        // Right-edge subtle border line on drawer
        let drawerBorder = UIView()
        drawerBorder.backgroundColor = accentBlue.withAlphaComponent(0.24)
        drawerBorder.translatesAutoresizingMaskIntoConstraints = false
        drawerContainer.addSubview(drawerBorder)

        // Left category rail
        railView.backgroundColor = railBg
        railView.translatesAutoresizingMaskIntoConstraints = false
        drawerContainer.addSubview(railView)

        let railDivider = UIView()
        railDivider.backgroundColor = UIColor(white: 1, alpha: 0.08)
        railDivider.translatesAutoresizingMaskIntoConstraints = false
        drawerContainer.addSubview(railDivider)

        // Rail top bar: gear icon + Settings title + compact close button
        let railHeaderWrap = UIView()
        railHeaderWrap.translatesAutoresizingMaskIntoConstraints = false
        railView.addSubview(railHeaderWrap)

        let gearIcon = UIImageView(image: UIImage(systemName: "gearshape.fill",
                                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)))
        gearIcon.tintColor = accentBlue
        gearIcon.contentMode = .scaleAspectFit
        gearIcon.translatesAutoresizingMaskIntoConstraints = false
        railHeaderWrap.addSubview(gearIcon)

        railHeaderLabel.font = .systemFont(ofSize: 16, weight: .bold)
        railHeaderLabel.textColor = .white
        railHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        railHeaderWrap.addSubview(railHeaderLabel)

        let closeBtn = UIButton(type: .system)
        closeBtn.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)), for: .normal)
        closeBtn.tintColor = UIColor(white: 1, alpha: 0.72)
        closeBtn.backgroundColor = UIColor(white: 1, alpha: 0.08)
        closeBtn.layer.cornerRadius = 13
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.addAction(UIAction { [weak self] _ in self?.dismissDrawer() }, for: .touchUpInside)
        railHeaderWrap.addSubview(closeBtn)

        railScroll.contentInsetAdjustmentBehavior = .never
        railScroll.showsVerticalScrollIndicator = false
        railScroll.alwaysBounceVertical = true
        railScroll.translatesAutoresizingMaskIntoConstraints = false
        railView.addSubview(railScroll)

        railStack.axis = .vertical
        railStack.spacing = 4
        railStack.translatesAutoresizingMaskIntoConstraints = false
        railScroll.addSubview(railStack)

        // Right content panel
        contentPanel.backgroundColor = panelBg
        contentPanel.translatesAutoresizingMaskIntoConstraints = false
        drawerContainer.addSubview(contentPanel)

        // Top search bar inside content panel (like osu!lazer / stb overlay)
        let searchWrap = UIView()
        searchWrap.backgroundColor = UIColor(red: 0.09, green: 0.10, blue: 0.145, alpha: 1)
        searchWrap.layer.cornerRadius = 10
        searchWrap.layer.borderWidth = 1
        searchWrap.layer.borderColor = UIColor(white: 1, alpha: 0.10).cgColor
        searchWrap.translatesAutoresizingMaskIntoConstraints = false
        contentPanel.addSubview(searchWrap)

        searchField.delegate = self
        searchField.textColor = .white
        searchField.tintColor = accentBlue
        searchField.font = .systemFont(ofSize: 14, weight: .medium)
        searchField.autocorrectionType = .no
        searchField.autocapitalizationType = .none
        searchField.returnKeyType = .search
        searchField.clearButtonMode = .whileEditing
        searchField.addTarget(self, action: #selector(searchChanged), for: .editingChanged)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchWrap.addSubview(searchField)

        let searchIcon = UIImageView(image: UIImage(systemName: "magnifyingglass",
                                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)))
        searchIcon.tintColor = UIColor(white: 1, alpha: 0.58)
        searchIcon.contentMode = .scaleAspectFit
        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        searchWrap.addSubview(searchIcon)

        // Main vertically scrolling settings list
        contentScroll.delegate = self
        contentScroll.contentInsetAdjustmentBehavior = .never
        contentScroll.delaysContentTouches = false
        contentScroll.showsVerticalScrollIndicator = true
        contentScroll.indicatorStyle = .white
        contentScroll.keyboardDismissMode = .onDrag
        contentScroll.translatesAutoresizingMaskIntoConstraints = false
        contentPanel.addSubview(contentScroll)

        contentStack.axis = .vertical
        contentStack.spacing = 18
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentScroll.addSubview(contentStack)

        emptySearchLabel.font = .systemFont(ofSize: 14, weight: .medium)
        emptySearchLabel.textColor = UIColor(white: 1, alpha: 0.50)
        emptySearchLabel.textAlignment = .center
        emptySearchLabel.isHidden = true
        emptySearchLabel.translatesAutoresizingMaskIntoConstraints = false
        contentPanel.addSubview(emptySearchLabel)

        let dWidth = drawerContainer.widthAnchor.constraint(equalToConstant: 580)
        let rWidth = railView.widthAnchor.constraint(equalToConstant: 160)
        let rLead = railHeaderWrap.leadingAnchor.constraint(equalTo: railView.leadingAnchor, constant: 12)
        drawerWidthConstraint = dWidth
        railWidthConstraint = rWidth
        railContentLeadingConstraint = rLead

        let safeTop = view.safeAreaLayoutGuide.topAnchor
        let safeBot = view.safeAreaLayoutGuide.bottomAnchor

        NSLayoutConstraint.activate([
            backdropButton.topAnchor.constraint(equalTo: view.topAnchor),
            backdropButton.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdropButton.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdropButton.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            drawerContainer.topAnchor.constraint(equalTo: view.topAnchor),
            drawerContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            drawerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dWidth,

            drawerBorder.topAnchor.constraint(equalTo: drawerContainer.topAnchor),
            drawerBorder.bottomAnchor.constraint(equalTo: drawerContainer.bottomAnchor),
            drawerBorder.trailingAnchor.constraint(equalTo: drawerContainer.trailingAnchor),
            drawerBorder.widthAnchor.constraint(equalToConstant: 1),

            railView.topAnchor.constraint(equalTo: drawerContainer.topAnchor),
            railView.bottomAnchor.constraint(equalTo: drawerContainer.bottomAnchor),
            railView.leadingAnchor.constraint(equalTo: drawerContainer.leadingAnchor),
            rWidth,

            railDivider.topAnchor.constraint(equalTo: drawerContainer.topAnchor),
            railDivider.bottomAnchor.constraint(equalTo: drawerContainer.bottomAnchor),
            railDivider.leadingAnchor.constraint(equalTo: railView.trailingAnchor),
            railDivider.widthAnchor.constraint(equalToConstant: 1),

            railHeaderWrap.topAnchor.constraint(equalTo: safeTop, constant: 12),
            rLead,
            railHeaderWrap.trailingAnchor.constraint(equalTo: railView.trailingAnchor, constant: -10),
            railHeaderWrap.heightAnchor.constraint(equalToConstant: 34),

            gearIcon.leadingAnchor.constraint(equalTo: railHeaderWrap.leadingAnchor, constant: 2),
            gearIcon.centerYAnchor.constraint(equalTo: railHeaderWrap.centerYAnchor),
            gearIcon.widthAnchor.constraint(equalToConstant: 18),
            gearIcon.heightAnchor.constraint(equalToConstant: 18),

            railHeaderLabel.leadingAnchor.constraint(equalTo: gearIcon.trailingAnchor, constant: 7),
            railHeaderLabel.centerYAnchor.constraint(equalTo: railHeaderWrap.centerYAnchor),

            closeBtn.trailingAnchor.constraint(equalTo: railHeaderWrap.trailingAnchor),
            closeBtn.centerYAnchor.constraint(equalTo: railHeaderWrap.centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 26),
            closeBtn.heightAnchor.constraint(equalToConstant: 26),
            railHeaderLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeBtn.leadingAnchor, constant: -6),

            railScroll.topAnchor.constraint(equalTo: railHeaderWrap.bottomAnchor, constant: 10),
            railScroll.bottomAnchor.constraint(equalTo: safeBot, constant: -8),
            railScroll.leadingAnchor.constraint(equalTo: railHeaderWrap.leadingAnchor, constant: -6),
            railScroll.trailingAnchor.constraint(equalTo: railView.trailingAnchor, constant: -6),

            railStack.topAnchor.constraint(equalTo: railScroll.contentLayoutGuide.topAnchor),
            railStack.bottomAnchor.constraint(equalTo: railScroll.contentLayoutGuide.bottomAnchor, constant: -12),
            railStack.leadingAnchor.constraint(equalTo: railScroll.contentLayoutGuide.leadingAnchor),
            railStack.trailingAnchor.constraint(equalTo: railScroll.contentLayoutGuide.trailingAnchor),
            railStack.widthAnchor.constraint(equalTo: railScroll.frameLayoutGuide.widthAnchor),

            contentPanel.topAnchor.constraint(equalTo: drawerContainer.topAnchor),
            contentPanel.bottomAnchor.constraint(equalTo: drawerContainer.bottomAnchor),
            contentPanel.leadingAnchor.constraint(equalTo: railDivider.trailingAnchor),
            contentPanel.trailingAnchor.constraint(equalTo: drawerBorder.leadingAnchor),

            searchWrap.topAnchor.constraint(equalTo: safeTop, constant: 12),
            searchWrap.leadingAnchor.constraint(equalTo: contentPanel.leadingAnchor, constant: 14),
            searchWrap.trailingAnchor.constraint(equalTo: contentPanel.trailingAnchor, constant: -14),
            searchWrap.heightAnchor.constraint(equalToConstant: 38),

            searchIcon.trailingAnchor.constraint(equalTo: searchWrap.trailingAnchor, constant: -11),
            searchIcon.centerYAnchor.constraint(equalTo: searchWrap.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 16),
            searchIcon.heightAnchor.constraint(equalToConstant: 16),

            searchField.leadingAnchor.constraint(equalTo: searchWrap.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: searchIcon.leadingAnchor, constant: -6),
            searchField.topAnchor.constraint(equalTo: searchWrap.topAnchor),
            searchField.bottomAnchor.constraint(equalTo: searchWrap.bottomAnchor),

            contentScroll.topAnchor.constraint(equalTo: searchWrap.bottomAnchor, constant: 10),
            contentScroll.bottomAnchor.constraint(equalTo: drawerContainer.bottomAnchor),
            contentScroll.leadingAnchor.constraint(equalTo: contentPanel.leadingAnchor),
            contentScroll.trailingAnchor.constraint(equalTo: contentPanel.trailingAnchor),

            contentStack.topAnchor.constraint(equalTo: contentScroll.contentLayoutGuide.topAnchor, constant: 4),
            contentStack.bottomAnchor.constraint(equalTo: contentScroll.contentLayoutGuide.bottomAnchor, constant: -64),
            contentStack.leadingAnchor.constraint(equalTo: contentScroll.contentLayoutGuide.leadingAnchor, constant: 14),
            contentStack.trailingAnchor.constraint(equalTo: contentScroll.contentLayoutGuide.trailingAnchor, constant: -14),
            contentStack.widthAnchor.constraint(equalTo: contentScroll.frameLayoutGuide.widthAnchor, constant: -28),

            emptySearchLabel.centerXAnchor.constraint(equalTo: contentScroll.centerXAnchor),
            emptySearchLabel.centerYAnchor.constraint(equalTo: contentScroll.centerYAnchor, constant: -24)
        ])
    }

    @objc private func handleSwipeLeft() {
        dismissDrawer()
    }

    // MARK: - Data Model

    private func buildSectionsData() {
        railHeaderLabel.text = L10n.t("设置", "Settings")
        searchField.attributedPlaceholder = NSAttributedString(
            string: L10n.t("输入以搜索设置...", "Type to search..."),
            attributes: [.foregroundColor: UIColor(white: 1, alpha: 0.42)]
        )
        emptySearchLabel.text = L10n.t("未找到匹配的设置项", "No matching settings found")

        let skin = Settings.shared.string("skinPath")
        sections = [
            Section(
                id: "general",
                title: L10n.t("常规", "General"),
                symbol: "gearshape",
                items: [
                    .language,
                    .action(L10n.t("昵称", "Profile name"), Profile.name, false) { [weak self] in self?.editName() },
                    .action(L10n.t("头像（方形裁剪）", "Profile icon (square)"),
                            Profile.icon == nil ? L10n.t("未设置", "None") : L10n.t("已设置", "Set"), false) { [weak self] in self?.chooseIcon() },
                    .action(L10n.t("移除头像", "Remove icon"), nil, true) { [weak self] in
                        Profile.setIcon(nil); self?.reloadAll(preserveScroll: true)
                    },
                    .info(L10n.t("表现分（PP）与准确率均根据本机历史游玩记录自动计算。",
                                 "Performance and accuracy come from your own plays on this device."))
                ]
            ),
            Section(
                id: "skin",
                title: L10n.t("皮肤", "Skin"),
                symbol: "paintbrush",
                items: [
                    .action(L10n.t("当前皮肤", "Active skin"), skin.isEmpty ? L10n.t("默认皮肤", "Default") : skin, false) { [weak self] in self?.chooseSkin() },
                    .action(L10n.t("导入皮肤（.osk / .zip）", "Import skin (.osk / .zip)"), nil, false) { [weak self] in self?.importSkin() },
                    .toggle(L10n.t("使用谱面自带皮肤元素", "Use the beatmap's own skin elements"), "beatmapSkin"),
                    .action(L10n.t("皮肤贴图缩放模式", "Skin image sizing"),
                            Settings.shared.string("skinScaling") == "resolution"
                            ? L10n.t("按原始分辨率", "By resolution")
                            : L10n.t("按宽高比自适应", "By aspect ratio"), false) { [weak self] in self?.chooseSkinScaling() }
                ]
            ),
            Section(
                id: "input",
                title: L10n.t("输入", "Input"),
                symbol: "hand.point.up.left",
                items: [
                    .toggle(L10n.t("显示光标", "Show cursor"), "showcursor"),
                    .toggle(L10n.t("显示光标拖尾", "Show cursor trail"), "cursortrail"),
                    .slider(L10n.t("光标大小", "Cursor size"), "cursorSize", 25, 200, "%"),
                    .toggle(L10n.t("防误触（Apple Pencil 忽略手指）", "Palm rejection (Pencil ignores fingers)"), "palmRejection")
                ]
            ),
            Section(
                id: "gameplay",
                title: L10n.t("游戏", "Gameplay"),
                symbol: "gamecontroller",
                items: [
                    .slider(L10n.t("背景亮度（暗化程度）", "Background brightness"), "bgbrightness", 0, 100, "%"),
                    .toggle(L10n.t("保持背景图原始宽高比", "Keep background aspect ratio"), "keepBackgroundAspectRatio"),
                    .toggle(L10n.t("播放背景视频", "Background video"), "backgroundVideo"),
                    .slider(L10n.t("游戏区域缩放", "Playfield size"), "playfieldSize", 50, 100, "%"),
                    .toggle(L10n.t("显示游戏区域边框", "Show playfield border"), "displayPlayfieldBorder"),
                    .toggle(L10n.t("隐藏游玩界面 HUD", "Hide in-game UI"), "hideInGameUI"),
                    .toggle(L10n.t("显示帧率（FPS）", "Show FPS"), "fps"),
                    .toggle(L10n.t("显示实时判定统计（300/100/50/Miss）", "Show hit statistics"), "displayScoreStatistics"),
                    .toggle(L10n.t("开启 Hidden (HD) 时显示首个缩圈", "Show first approach circle with Hidden"), "showfirstapproachcircle"),
                    .toggle(L10n.t("滑条蛇形渐入动画", "Snaking in sliders"), "snakingInSliders"),
                    .toggle(L10n.t("滑条蛇形渐出动画", "Snaking out sliders"), "snakingOutSliders"),
                    .toggle(L10n.t("滑条跟随圈动画", "Animate follow circle"), "animateFollowCircle"),
                    .toggle(L10n.t("连击数字跳动动画", "Animate combo text"), "animateComboText"),
                    .toggle(L10n.t("打击光效（Hit Lighting）", "Hit lighting"), "hitlighting")
                ]
            ),
            Section(
                id: "audio",
                title: L10n.t("音频", "Audio"),
                symbol: "speaker.wave.2",
                items: [
                    .slider(L10n.t("音乐音量", "Music volume"), "bgmvolume", 0, 100, "%"),
                    .slider(L10n.t("音效音量", "Effect volume"), "soundvolume", 0, 100, "%"),
                    .slider(L10n.t("全局音频偏移", "Global offset"), "offset", -300, 300, " ms"),
                    .toggle(L10n.t("主菜单播放歌曲预览", "Play song preview in menu"), "musicpreview"),
                    .toggle(L10n.t("使用谱面自带打击音效", "Use beatmap hit sounds"), "beatmapSounds")
                ]
            ),
            Section(
                id: "colours",
                title: L10n.t("连击色", "Colours"),
                symbol: "paintpalette",
                items: [
                    .toggle(L10n.t("启用自定义连击颜色", "Use custom combo colours"), "useCustomColors"),
                    .color(L10n.t("连击颜色 1", "Combo 1"), "combo1"),
                    .color(L10n.t("连击颜色 2", "Combo 2"), "combo2"),
                    .color(L10n.t("连击颜色 3", "Combo 3"), "combo3"),
                    .color(L10n.t("连击颜色 4", "Combo 4"), "combo4")
                ]
            ),
            Section(
                id: "library",
                title: L10n.t("曲库与维护", "Library"),
                symbol: "folder",
                items: [
                    .toggle(L10n.t("优先显示罗马音 / 英文曲名", "Prefer romanized titles"), "forceromanized"),
                    .action(L10n.t("重新扫描本地谱面", "Rescan beatmaps"), nil, false) {
                        Library.clearCache(); Library.reload()
                    },
                    .action(L10n.t("清除音频解码缓存", "Clear decoded audio cache"), nil, false) {
                        AudioLoader.clearCache()
                    },
                    .action(L10n.t("清空全部本地成绩与回放", "Clear local scores"), nil, true) { [weak self] in
                        self?.confirm(L10n.t("确定要清空所有本地成绩与回放吗？", "Clear all local scores?")) { ScoreStore.clear() }
                    },
                    .action(L10n.t("恢复默认设置", "Reset settings to defaults"), nil, true) { [weak self] in
                        self?.confirm(L10n.t("确定要将所有设置恢复为默认值吗？", "Reset every setting?")) {
                            Settings.shared.resetAll(); Skin.invalidate(); Assets.resetCache(); self?.reloadAll(preserveScroll: false)
                        }
                    }
                ]
            ),
            Section(
                id: "online",
                title: L10n.t("联机说明", "Online"),
                symbol: "info.circle",
                items: [
                    .info(L10n.t("账号登录与联机排行需要 v4rx.me 服务器授权 iOS 客户端后才能开放，当前版本仅支持本地单机游玩。",
                                 "Accounts and multiplayer need the v4rx.me operator to allow an iOS client. They are not available in this build."))
                ]
            )
        ]
    }

    // MARK: - Build UI

    private func reloadAll(preserveScroll: Bool) {
        let savedOffset = contentScroll.contentOffset
        buildSectionsData()
        rebuildSidebar()
        rebuildContent()
        if preserveScroll {
            view.layoutIfNeeded()
            let maxY = max(0, contentScroll.contentSize.height - contentScroll.bounds.height)
            contentScroll.setContentOffset(CGPoint(x: 0, y: min(savedOffset.y, maxY)), animated: false)
        }
        updateSidebarSelection(selectedCategoryIndex)
    }

    private func rebuildSidebar() {
        railStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        categoryRows.removeAll()

        for (index, section) in sections.enumerated() {
            let row = CategoryRowButton(title: section.title, symbol: section.symbol, accent: accentBlue)
            row.onTap = { [weak self] in
                self?.jumpToCategory(index)
            }
            categoryRows.append(row)
            railStack.addArrangedSubview(row)
        }
    }

    private func rebuildContent() {
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        sectionViews.removeAll()

        let q = searchQuery
        var visibleCount = 0

        for section in sections {
            let sectionMatchesTitle = !q.isEmpty && section.title.lowercased().contains(q)
            let filteredItems = q.isEmpty || sectionMatchesTitle
                ? section.items
                : section.items.filter { $0.searchableText.lowercased().contains(q) }

            let box = makeSectionView(section: section, items: filteredItems)
            let hidden = filteredItems.isEmpty
            box.isHidden = hidden
            if !hidden { visibleCount += 1 }
            sectionViews.append(box)
            contentStack.addArrangedSubview(box)
        }

        emptySearchLabel.isHidden = visibleCount > 0
    }

    private func makeSectionView(section: Section, items: [Item]) -> UIView {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 8

        // Section header (like osu!lazer bold category heading)
        let headerRow = UIStackView()
        headerRow.axis = .horizontal
        headerRow.spacing = 8
        headerRow.alignment = .center

        let icon = UIImageView(image: UIImage(systemName: section.symbol,
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)))
        icon.tintColor = accentBlue
        icon.contentMode = .scaleAspectFit
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 20).isActive = true

        let titleLbl = UILabel()
        titleLbl.text = section.title
        titleLbl.font = .systemFont(ofSize: 18, weight: .bold)
        titleLbl.textColor = .white

        headerRow.addArrangedSubview(icon)
        headerRow.addArrangedSubview(titleLbl)
        container.addArrangedSubview(headerRow)

        let sep = UIView()
        sep.backgroundColor = accentBlue.withAlphaComponent(0.22)
        sep.heightAnchor.constraint(equalToConstant: 1).isActive = true
        container.addArrangedSubview(sep)
        container.setCustomSpacing(10, after: sep)

        for item in items {
            container.addArrangedSubview(makeItemView(item))
        }

        return container
    }

    private func makeItemView(_ item: Item) -> UIView {
        let settings = Settings.shared

        switch item {
        case .language:
            let card = makeRowCard()
            let lbl = makeTitleLabel(L10n.t("界面语言", "Interface Language"))
            let seg = UISegmentedControl(items: ["中文", "English"])
            seg.selectedSegmentIndex = settings.isChinese ? 0 : 1
            seg.selectedSegmentTintColor = accentBlue.withAlphaComponent(0.32)
            seg.setTitleTextAttributes([.foregroundColor: UIColor.white, .font: UIFont.systemFont(ofSize: 13, weight: .semibold)], for: .selected)
            seg.setTitleTextAttributes([.foregroundColor: UIColor(white: 1, alpha: 0.72), .font: UIFont.systemFont(ofSize: 13, weight: .medium)], for: .normal)
            seg.widthAnchor.constraint(equalToConstant: 156).isActive = true
            seg.addAction(UIAction { [weak self] a in
                let control = a.sender as! UISegmentedControl
                settings.setChinese(control.selectedSegmentIndex == 0)
                self?.reloadAll(preserveScroll: true)
            }, for: .valueChanged)

            let row = UIStackView(arrangedSubviews: [lbl, seg])
            row.axis = .horizontal
            row.spacing = 10
            row.alignment = .center
            embed(row, in: card, inset: UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
            return card

        case let .toggle(title, key):
            let card = makeRowCard()
            let lbl = makeTitleLabel(title)
            let sw = UISwitch()
            sw.isOn = settings.bool(key)
            sw.onTintColor = accentBlue
            sw.addAction(UIAction { a in
                settings.set((a.sender as! UISwitch).isOn, key)
                if key == "forceromanized" { Library.reload() }
            }, for: .valueChanged)

            let row = UIStackView(arrangedSubviews: [lbl, sw])
            row.axis = .horizontal
            row.spacing = 10
            row.alignment = .center
            embed(row, in: card, inset: UIEdgeInsets(top: 9, left: 12, bottom: 9, right: 12))
            return card

        case let .slider(title, key, lo, hi, unit):
            let card = makeRowCard()
            let lbl = makeTitleLabel(title)
            let valLbl = UILabel()
            valLbl.text = "\(settings.int(key))\(unit)"
            valLbl.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .bold)
            valLbl.textColor = accentBlue
            valLbl.textAlignment = .right
            valLbl.setContentHuggingPriority(.required, for: .horizontal)

            let topRow = UIStackView(arrangedSubviews: [lbl, valLbl])
            topRow.axis = .horizontal
            topRow.spacing = 8
            topRow.alignment = .center

            let slider = UISlider()
            slider.minimumValue = Float(lo)
            slider.maximumValue = Float(hi)
            slider.value = Float(settings.int(key))
            slider.minimumTrackTintColor = accentBlue
            slider.maximumTrackTintColor = UIColor(white: 1, alpha: 0.16)
            slider.addAction(UIAction { a in
                let v = Int((a.sender as! UISlider).value.rounded())
                settings.set(v, key)
                valLbl.text = "\(v)\(unit)"
                if key == "bgmvolume" { MusicPlayer.shared.applyVolume() }
            }, for: .valueChanged)

            let vStack = UIStackView(arrangedSubviews: [topRow, slider])
            vStack.axis = .vertical
            vStack.spacing = 6
            embed(vStack, in: card, inset: UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
            return card

        case let .color(title, key):
            let card = makeRowCard()
            let lbl = makeTitleLabel(title)
            let well = UIColorWell()
            well.supportsAlpha = false
            well.selectedColor = settings.color(key)
            well.addAction(UIAction { a in
                if let c = (a.sender as! UIColorWell).selectedColor { settings.setColor(c, key) }
            }, for: .valueChanged)

            let row = UIStackView(arrangedSubviews: [lbl, well])
            row.axis = .horizontal
            row.spacing = 10
            row.alignment = .center
            embed(row, in: card, inset: UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12))
            return card

        case let .action(title, detail, destructive, run):
            let btn = UIButton(type: .custom)
            btn.backgroundColor = destructive
                ? UIColor(red: 0.30, green: 0.14, blue: 0.16, alpha: 0.92)
                : UIColor(red: 0.18, green: 0.24, blue: 0.36, alpha: 0.92)
            btn.layer.cornerRadius = 10
            btn.layer.borderWidth = 1
            btn.layer.borderColor = (destructive ? dangerRed : accentBlue).withAlphaComponent(0.32).cgColor
            btn.addAction(UIAction { _ in
                Sounds.shared.play("menuclick")
                run()
            }, for: .touchUpInside)

            let titleLbl = UILabel()
            titleLbl.text = title
            titleLbl.font = .systemFont(ofSize: 14, weight: .semibold)
            titleLbl.textColor = destructive ? UIColor(red: 1.0, green: 0.78, blue: 0.80, alpha: 1) : .white
            titleLbl.numberOfLines = 0
            titleLbl.isUserInteractionEnabled = false

            let row = UIStackView(arrangedSubviews: [titleLbl])
            row.axis = .horizontal
            row.spacing = 8
            row.alignment = .center
            row.isUserInteractionEnabled = false

            if let detail, !detail.isEmpty {
                let dLbl = UILabel()
                dLbl.text = detail
                dLbl.font = .systemFont(ofSize: 13, weight: .medium)
                dLbl.textColor = accentBlue.withAlphaComponent(0.92)
                dLbl.textAlignment = .right
                dLbl.lineBreakMode = .byTruncatingMiddle
                dLbl.setContentHuggingPriority(.defaultHigh, for: .horizontal)
                dLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                dLbl.isUserInteractionEnabled = false
                row.addArrangedSubview(dLbl)
            }

            let chev = UIImageView(image: UIImage(systemName: "chevron.right",
                                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)))
            chev.tintColor = UIColor(white: 1, alpha: 0.45)
            chev.isUserInteractionEnabled = false
            chev.setContentHuggingPriority(.required, for: .horizontal)
            row.addArrangedSubview(chev)

            embed(row, in: btn, inset: UIEdgeInsets(top: 11, left: 12, bottom: 11, right: 12))
            return btn

        case let .info(text):
            let lbl = UILabel()
            lbl.text = text
            lbl.numberOfLines = 0
            lbl.font = .systemFont(ofSize: 12.5, weight: .regular)
            lbl.textColor = UIColor(white: 1, alpha: 0.56)
            let wrap = UIView()
            embed(lbl, in: wrap, inset: UIEdgeInsets(top: 2, left: 4, bottom: 4, right: 4))
            return wrap
        }
    }

    private func makeRowCard() -> UIView {
        let v = UIView()
        v.backgroundColor = cardBg
        v.layer.cornerRadius = 10
        v.layer.borderWidth = 1
        v.layer.borderColor = UIColor(white: 1, alpha: 0.06).cgColor
        return v
    }

    private func makeTitleLabel(_ text: String) -> UILabel {
        let lbl = UILabel()
        lbl.text = text
        lbl.font = .systemFont(ofSize: 13.5, weight: .medium)
        lbl.textColor = UIColor(white: 1, alpha: 0.94)
        lbl.numberOfLines = 0
        return lbl
    }

    private func embed(_ child: UIView, in parent: UIView, inset: UIEdgeInsets) {
        child.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset.top),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset.bottom),
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset.left),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset.right)
        ])
    }

    // MARK: - Category Jump & Scroll-Spy

    private func jumpToCategory(_ index: Int) {
        guard index >= 0, index < sectionViews.count else { return }
        Sounds.shared.play("menuclick")

        // If user was filtering via search, clear search so target category is guaranteed visible
        if !searchQuery.isEmpty {
            searchQuery = ""
            searchField.text = ""
            rebuildContent()
            view.layoutIfNeeded()
        }

        let targetView = sectionViews[index]
        guard !targetView.isHidden else { return }

        updateSidebarSelection(index)
        isProgrammaticScroll = true

        let targetY = targetView.convert(CGPoint.zero, to: contentScroll).y - 4
        let maxOffsetY = max(0, contentScroll.contentSize.height - contentScroll.bounds.height)
        let clampedY = max(0, min(targetY, maxOffsetY))
        contentScroll.setContentOffset(CGPoint(x: 0, y: clampedY), animated: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.isProgrammaticScroll = false
        }
    }

    private func updateSidebarSelection(_ index: Int) {
        selectedCategoryIndex = index
        for (i, row) in categoryRows.enumerated() {
            row.setSelected(i == index)
        }
        if index >= 0, index < categoryRows.count {
            let rowFrame = categoryRows[index].convert(categoryRows[index].bounds, to: railScroll)
            railScroll.scrollRectToVisible(rowFrame.insetBy(dx: 0, dy: -8), animated: true)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === contentScroll, !isProgrammaticScroll, !sectionViews.isEmpty else { return }
        let offsetY = scrollView.contentOffset.y + 36
        var activeIdx = selectedCategoryIndex
        for (i, v) in sectionViews.enumerated() where !v.isHidden {
            let topY = v.convert(CGPoint.zero, to: contentScroll).y
            if topY <= offsetY {
                activeIdx = i
            } else {
                break
            }
        }
        if activeIdx != selectedCategoryIndex {
            updateSidebarSelection(activeIdx)
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        if scrollView === contentScroll {
            isProgrammaticScroll = false
        }
    }

    // MARK: - Search

    @objc private func searchChanged() {
        searchQuery = (searchField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        rebuildContent()
        contentScroll.setContentOffset(.zero, animated: false)
        if let firstVisible = sectionViews.firstIndex(where: { !$0.isHidden }) {
            updateSidebarSelection(firstVisible)
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    // MARK: - Actions (Profile, Skin, Confirmations)

    private func confirm(_ text: String, _ action: @escaping () -> Void) {
        let alert = UIAlertController(title: text, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.t("确定", "Yes"), style: .destructive) { _ in action() })
        alert.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    private func chooseSkinScaling() {
        let sheet = UIAlertController(
            title: L10n.t("皮肤贴图缩放模式", "Skin image sizing"),
            message: L10n.t("「按宽高比自适应」会保持游戏内置尺寸并仅适配贴图比例，兼容任意分辨率皮肤；「按原始分辨率」会按贴图实际像素显示（@2x 减半），与电脑端 osu! 规则一致。",
                            "By aspect ratio keeps the built-in size and only uses the skin image's shape, so any skin resolution fits. By resolution uses the image's real pixel size (an @2x image counts half), like osu! stable, so oversized images show larger."),
            preferredStyle: .actionSheet
        )
        func pick(_ mode: String) {
            Settings.shared.set(mode, "skinScaling")
            Assets.resetCache()
            reloadAll(preserveScroll: true)
        }
        sheet.addAction(UIAlertAction(title: L10n.t("按宽高比自适应（默认）", "By aspect ratio (default)"), style: .default) { _ in pick("aspect") })
        sheet.addAction(UIAlertAction(title: L10n.t("按原始分辨率", "By resolution"), style: .default) { _ in pick("resolution") })
        sheet.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = drawerContainer
        sheet.popoverPresentationController?.sourceRect = CGRect(x: drawerContainer.bounds.midX, y: drawerContainer.bounds.midY, width: 1, height: 1)
        present(sheet, animated: true)
    }

    private func chooseSkin() {
        let sheet = UIAlertController(title: L10n.t("选择皮肤", "Skin"), message: nil, preferredStyle: .actionSheet)
        func pick(_ name: String) {
            Settings.shared.set(name, "skinPath")
            Skin.invalidate()
            Assets.resetCache()
            Sounds.shared.reset()
            reloadAll(preserveScroll: true)
        }
        sheet.addAction(UIAlertAction(title: L10n.t("默认皮肤", "Default"), style: .default) { _ in pick("") })
        for name in Skin.list() { sheet.addAction(UIAlertAction(title: name, style: .default) { _ in pick(name) }) }
        if !Settings.shared.string("skinPath").isEmpty {
            sheet.addAction(UIAlertAction(title: L10n.t("删除当前皮肤", "Delete current skin"), style: .destructive) { [weak self] _ in
                Skin.delete(Settings.shared.string("skinPath"))
                Skin.invalidate()
                Assets.resetCache()
                self?.reloadAll(preserveScroll: true)
            })
        }
        sheet.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = drawerContainer
        sheet.popoverPresentationController?.sourceRect = CGRect(x: drawerContainer.bounds.midX, y: drawerContainer.bounds.midY, width: 1, height: 1)
        present(sheet, animated: true)
    }

    private func editName() {
        let alert = UIAlertController(title: L10n.t("修改昵称", "Profile name"), message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = Profile.name; $0.autocorrectionType = .no }
        alert.addAction(UIAlertAction(title: L10n.t("保存", "Save"), style: .default) { [weak self] _ in
            Profile.name = alert.textFields?.first?.text ?? ""
            self?.reloadAll(preserveScroll: true)
        })
        alert.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    private func chooseIcon() {
        let picker = UIImagePickerController()
        picker.sourceType = .photoLibrary
        picker.allowsEditing = true
        picker.delegate = self
        present(picker, animated: true)
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let image = (info[.editedImage] ?? info[.originalImage]) as? UIImage
        Profile.setIcon(image)
        picker.dismiss(animated: true)
        reloadAll(preserveScroll: true)
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
    }

    private func importSkin() {
        let types = [UTType(filenameExtension: "osk") ?? .zip, .zip]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ picker: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        do {
            for url in urls {
                let name = try Skin.importArchive(url)
                Settings.shared.set(name, "skinPath")
            }
            Skin.invalidate()
            Assets.resetCache()
            Sounds.shared.reset()
            reloadAll(preserveScroll: true)
        } catch {
            Router.shared.alert(L10n.t("皮肤导入失败：\(error.localizedDescription)", "Skin import failed: \(error.localizedDescription)"))
        }
    }
}

// MARK: - Left Category Sidebar Row

private final class CategoryRowButton: UIView {
    var onTap: () -> Void = {}

    private let accent: UIColor
    private let indicator = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()

    init(title: String, symbol: String, accent: UIColor) {
        self.accent = accent
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = 9
        heightAnchor.constraint(equalToConstant: 40).isActive = true

        let tapBtn = UIButton(type: .custom)
        tapBtn.translatesAutoresizingMaskIntoConstraints = false
        tapBtn.addAction(UIAction { [weak self] _ in self?.onTap() }, for: .touchUpInside)
        addSubview(tapBtn)

        indicator.backgroundColor = accent
        indicator.layer.cornerRadius = 1.5
        indicator.isUserInteractionEnabled = false
        indicator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(indicator)

        iconView.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            tapBtn.topAnchor.constraint(equalTo: topAnchor),
            tapBtn.bottomAnchor.constraint(equalTo: bottomAnchor),
            tapBtn.leadingAnchor.constraint(equalTo: leadingAnchor),
            tapBtn.trailingAnchor.constraint(equalTo: trailingAnchor),

            indicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            indicator.centerYAnchor.constraint(equalTo: centerYAnchor),
            indicator.widthAnchor.constraint(equalToConstant: 3),
            indicator.heightAnchor.constraint(equalToConstant: 18),

            iconView.leadingAnchor.constraint(equalTo: indicator.trailingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        setSelected(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setSelected(_ selected: Bool) {
        indicator.isHidden = !selected
        backgroundColor = selected ? accent.withAlphaComponent(0.16) : .clear
        iconView.tintColor = selected ? accent : UIColor(white: 1, alpha: 0.56)
        titleLabel.textColor = selected ? .white : UIColor(white: 1, alpha: 0.66)
    }
}
