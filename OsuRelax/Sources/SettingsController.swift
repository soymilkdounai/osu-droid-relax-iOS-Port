import UIKit
import UniformTypeIdentifiers

/// Offline settings from the Android options screen. Online and account settings are left out until the server allows an iOS client.
final class SettingsController: UITableViewController, UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private enum Item {
        case language
        case toggle(String, String)                       // title, key
        case slider(String, String, Int, Int, String)     // title, key, min, max, unit
        case color(String, String)
        case action(String, String?, () -> Void)          // title, detail, action
        case info(String)
    }

    private var sections: [(String, [Item])] = []

    init() { super.init(style: .insetGrouped) }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        updateNavBar()
        build()
    }

    private func updateNavBar() {
        title = L10n.t("设置", "Settings")
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: L10n.t("完成", "Done"),
            style: .done,
            target: self,
            action: #selector(doneTapped)
        )
    }

    @objc private func doneTapped() {
        dismiss(animated: true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        MusicPlayer.shared.applyVolume()
    }

    private func build() {
        updateNavBar()
        let skin = Settings.shared.string("skinPath")
        sections = [
            (L10n.t("语言 / Language", "Language / 语言"), [
                .language
            ]),
            (L10n.t("个人资料", "Profile"), [
                .action(L10n.t("昵称", "Name"), Profile.name) { [weak self] in self?.editName() },
                .action(L10n.t("头像（方形裁剪）", "Icon (cropped square)"),
                        Profile.icon == nil ? L10n.t("未设置", "None") : L10n.t("已设置", "Set")) { [weak self] in self?.chooseIcon() },
                .action(L10n.t("移除头像", "Remove icon"), nil) { [weak self] in
                    Profile.setIcon(nil); self?.build(); self?.tableView.reloadData()
                },
                .info(L10n.t("表现分（PP）与准确率均根据本机历史游玩记录自动计算。",
                             "Performance and accuracy come from your own plays on this device."))
            ]),
            (L10n.t("音频", "Audio"), [
                .slider(L10n.t("音乐音量", "Music volume"), "bgmvolume", 0, 100, "%"),
                .slider(L10n.t("音效音量", "Effect volume"), "soundvolume", 0, 100, "%"),
                .slider(L10n.t("全局音频偏移", "Global offset"), "offset", -300, 300, " ms"),
                .toggle(L10n.t("主菜单播放歌曲预览", "Play song preview in the menu"), "musicpreview"),
                .toggle(L10n.t("使用谱面自带打击音效", "Use beatmap hit sounds"), "beatmapSounds")
            ]),
            (L10n.t("游戏画面与玩法", "Gameplay"), [
                .slider(L10n.t("背景亮度（暗化程度）", "Background dim (brightness)"), "bgbrightness", 0, 100, "%"),
                .toggle(L10n.t("保持背景图原始宽高比", "Keep background aspect ratio"), "keepBackgroundAspectRatio"),
                .toggle(L10n.t("播放背景视频", "Background video"), "backgroundVideo"),
                .slider(L10n.t("游戏区域缩放", "Playfield size"), "playfieldSize", 50, 100, "%"),
                .toggle(L10n.t("显示游戏区域边框", "Show playfield border"), "displayPlayfieldBorder"),
                .toggle(L10n.t("隐藏游玩界面 HUD", "Hide in-game UI"), "hideInGameUI"),
                .toggle(L10n.t("显示帧率（FPS）", "Show FPS"), "fps"),
                .toggle(L10n.t("显示实时判定统计（300/100/50/Miss）", "Show hit statistics"), "displayScoreStatistics"),
                .toggle(L10n.t("开启 Hidden (HD) 时显示首个缩圈", "Show first approach circle while Hidden Mod is enabled"), "showfirstapproachcircle"),
                .toggle(L10n.t("滑条蛇形渐入动画", "Snaking in sliders"), "snakingInSliders"),
                .toggle(L10n.t("滑条蛇形渐出动画", "Snaking out sliders"), "snakingOutSliders"),
                .toggle(L10n.t("滑条跟随圈动画", "Animate follow circle"), "animateFollowCircle"),
                .toggle(L10n.t("连击数字跳动动画", "Animate combo text"), "animateComboText"),
                .toggle(L10n.t("打击光效（Hit Lighting）", "Hit lighting"), "hitlighting")
            ]),
            (L10n.t("输入与光标", "Input"), [
                .toggle(L10n.t("显示光标", "Show cursor"), "showcursor"),
                .toggle(L10n.t("显示光标拖尾", "Show cursor trail"), "cursortrail"),
                .slider(L10n.t("光标大小", "Cursor size"), "cursorSize", 25, 200, "%"),
                .toggle(L10n.t("防误触（使用 Apple Pencil 时忽略手指）", "Palm rejection (Pencil ignores fingers)"), "palmRejection")
            ]),
            (L10n.t("自定义连击颜色", "Combo colours"), [
                .toggle(L10n.t("启用自定义连击颜色", "Use custom combo colours"), "useCustomColors"),
                .color(L10n.t("连击颜色 1", "Combo 1"), "combo1"),
                .color(L10n.t("连击颜色 2", "Combo 2"), "combo2"),
                .color(L10n.t("连击颜色 3", "Combo 3"), "combo3"),
                .color(L10n.t("连击颜色 4", "Combo 4"), "combo4")
            ]),
            (L10n.t("皮肤", "Skin"), [
                .action(L10n.t("当前皮肤", "Active skin"), skin.isEmpty ? L10n.t("默认皮肤", "Default") : skin) { [weak self] in self?.chooseSkin() },
                .action(L10n.t("导入皮肤（.osk / .zip）", "Import skin (.osk / .zip)"), nil) { [weak self] in self?.importSkin() },
                .toggle(L10n.t("使用谱面自带皮肤元素", "Use the beatmap's own skin elements"), "beatmapSkin"),
                .action(L10n.t("皮肤贴图缩放模式", "Skin image sizing"),
                        Settings.shared.string("skinScaling") == "resolution"
                        ? L10n.t("按原始分辨率", "By resolution")
                        : L10n.t("按宽高比自适应", "By aspect ratio")) { [weak self] in self?.chooseSkinScaling() }
            ]),
            (L10n.t("曲库与缓存", "Library"), [
                .toggle(L10n.t("优先显示罗马音 / 英文曲名", "Prefer romanized titles"), "forceromanized"),
                .action(L10n.t("重新扫描本地谱面", "Rescan beatmaps"), nil) { Library.clearCache(); Library.reload() },
                .action(L10n.t("清除音频解码缓存", "Clear decoded audio cache"), nil) { AudioLoader.clearCache() },
                .action(L10n.t("清空全部本地成绩与回放", "Clear local scores"), nil) { [weak self] in
                    self?.confirm(L10n.t("确定要清空所有本地成绩与回放吗？", "Clear all local scores?")) { ScoreStore.clear() }
                },
                .action(L10n.t("恢复默认设置", "Reset settings to defaults"), nil) { [weak self] in
                    self?.confirm(L10n.t("确定要将所有设置恢复为默认值吗？", "Reset every setting?")) {
                        Settings.shared.resetAll(); Skin.invalidate(); Assets.resetCache(); self?.build(); self?.tableView.reloadData()
                    }
                }
            ]),
            (L10n.t("联机说明", "Online"), [
                .info(L10n.t("账号登录与联机排行需要 v4rx.me 服务器授权 iOS 客户端后才能开放，当前版本仅支持本地单机游玩。",
                             "Accounts and multiplayer need the v4rx.me operator to allow an iOS client. They are not available in this build."))
            ])
        ]
    }

    private func confirm(_ text: String, _ action: @escaping () -> Void) {
        let alert = UIAlertController(title: text, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.t("确定", "Yes"), style: .destructive) { _ in action() })
        alert.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    // MARK: skins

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
            build()
            tableView.reloadData()
        }
        sheet.addAction(UIAlertAction(title: L10n.t("按宽高比自适应（默认）", "By aspect ratio (default)"), style: .default) { _ in pick("aspect") })
        sheet.addAction(UIAlertAction(title: L10n.t("按原始分辨率", "By resolution"), style: .default) { _ in pick("resolution") })
        sheet.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(sheet, animated: true)
    }

    private func chooseSkin() {
        let sheet = UIAlertController(title: L10n.t("选择皮肤", "Skin"), message: nil, preferredStyle: .actionSheet)
        func pick(_ name: String) {
            Settings.shared.set(name, "skinPath")
            Skin.invalidate()
            Assets.resetCache()
            Sounds.shared.reset()
            build()
            tableView.reloadData()
        }
        sheet.addAction(UIAlertAction(title: L10n.t("默认皮肤", "Default"), style: .default) { _ in pick("") })
        for name in Skin.list() { sheet.addAction(UIAlertAction(title: name, style: .default) { _ in pick(name) }) }
        if !Settings.shared.string("skinPath").isEmpty {
            sheet.addAction(UIAlertAction(title: L10n.t("删除当前皮肤", "Delete current skin"), style: .destructive) { [weak self] _ in
                Skin.delete(Settings.shared.string("skinPath")); Skin.invalidate(); Assets.resetCache(); self?.build(); self?.tableView.reloadData()
            })
        }
        sheet.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(sheet, animated: true)
    }

    private func editName() {
        let alert = UIAlertController(title: L10n.t("修改昵称", "Profile name"), message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = Profile.name; $0.autocorrectionType = .no }
        alert.addAction(UIAlertAction(title: L10n.t("保存", "Save"), style: .default) { [weak self] _ in
            Profile.name = alert.textFields?.first?.text ?? ""
            self?.build(); self?.tableView.reloadData()
        })
        alert.addAction(UIAlertAction(title: L10n.t("取消", "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    private func chooseIcon() {
        let picker = UIImagePickerController()
        picker.sourceType = .photoLibrary
        picker.allowsEditing = true       // gives the square crop screen
        picker.delegate = self
        present(picker, animated: true)
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let image = (info[.editedImage] ?? info[.originalImage]) as? UIImage
        Profile.setIcon(image)
        picker.dismiss(animated: true)
        build(); tableView.reloadData()
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { picker.dismiss(animated: true) }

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
            Skin.invalidate(); Assets.resetCache(); Sounds.shared.reset()
            build(); tableView.reloadData()
        } catch {
            Router.shared.alert(L10n.t("皮肤导入失败：\(error.localizedDescription)", "Skin import failed: \(error.localizedDescription)"))
        }
    }

    // MARK: table

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { sections[section].0 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].1.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        let settings = Settings.shared
        cell.selectionStyle = .none
        switch sections[indexPath.section].1[indexPath.row] {
        case .language:
            cell.textLabel?.text = L10n.t("界面语言", "Interface Language")
            let seg = UISegmentedControl(items: ["中文", "English"])
            seg.selectedSegmentIndex = settings.isChinese ? 0 : 1
            seg.frame = CGRect(x: 0, y: 0, width: 170, height: 32)
            seg.addAction(UIAction { [weak self] a in
                let control = a.sender as! UISegmentedControl
                settings.setChinese(control.selectedSegmentIndex == 0)
                self?.build()
                self?.tableView.reloadData()
            }, for: .valueChanged)
            cell.accessoryView = seg
        case let .toggle(title, key):
            cell.textLabel?.text = title
            let sw = UISwitch()
            sw.isOn = settings.bool(key)
            sw.addAction(UIAction { [weak self] a in
                settings.set((a.sender as! UISwitch).isOn, key)
                if key == "forceromanized" { Library.reload() }
                _ = self
            }, for: .valueChanged)
            cell.accessoryView = sw
        case let .slider(title, key, lo, hi, unit):
            cell.textLabel?.text = title
            let value = UILabel()
            value.text = "\(settings.int(key))\(unit)"
            value.textColor = .secondaryLabel
            value.textAlignment = .right
            value.widthAnchor.constraint(equalToConstant: 70).isActive = true
            let slider = UISlider()
            slider.minimumValue = Float(lo)
            slider.maximumValue = Float(hi)
            slider.value = Float(settings.int(key))
            slider.widthAnchor.constraint(equalToConstant: 240).isActive = true
            slider.addAction(UIAction { a in
                let v = Int((a.sender as! UISlider).value.rounded())
                settings.set(v, key)
                value.text = "\(v)\(unit)"
                if key == "bgmvolume" { MusicPlayer.shared.applyVolume() }
            }, for: .valueChanged)
            let stack = UIStackView(arrangedSubviews: [slider, value])
            stack.spacing = 8
            stack.frame = CGRect(x: 0, y: 0, width: 330, height: 36)
            cell.accessoryView = stack
        case let .color(title, key):
            cell.textLabel?.text = title
            let well = UIColorWell()
            well.supportsAlpha = false
            well.selectedColor = settings.color(key)
            well.addAction(UIAction { a in
                if let c = (a.sender as! UIColorWell).selectedColor { settings.setColor(c, key) }
            }, for: .valueChanged)
            cell.accessoryView = well
        case let .action(title, detail, _):
            cell.textLabel?.text = title
            cell.detailTextLabel?.text = detail
            cell.textLabel?.textColor = .systemPink
            cell.selectionStyle = .default
        case let .info(text):
            cell.textLabel?.text = text
            cell.textLabel?.numberOfLines = 0
            cell.textLabel?.textColor = .secondaryLabel
            cell.textLabel?.font = .systemFont(ofSize: 14)
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if case let .action(_, _, run) = sections[indexPath.section].1[indexPath.row] { run() }
    }
}
