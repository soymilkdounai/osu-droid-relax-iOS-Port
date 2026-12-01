import UIKit
import UniformTypeIdentifiers

/// Offline settings from the Android options screen. Online and account settings are left out until the server allows an iOS client.
final class SettingsController: UITableViewController, UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private enum Item {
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
        title = "Settings"
        overrideUserInterfaceStyle = .dark
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        build()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        MusicPlayer.shared.applyVolume()
    }

    private func build() {
        let skin = Settings.shared.string("skinPath")
        sections = [
            ("Profile", [
                .action("Name", Profile.name) { [weak self] in self?.editName() },
                .action("Icon (cropped square)", Profile.icon == nil ? "None" : "Set") { [weak self] in self?.chooseIcon() },
                .action("Remove icon", nil) { [weak self] in Profile.setIcon(nil); self?.build(); self?.tableView.reloadData() },
                .info("Performance and accuracy come from your own plays on this device.")]),
            ("Audio", [
                .slider("Music volume", "bgmvolume", 0, 100, "%"),
                .slider("Effect volume", "soundvolume", 0, 100, "%"),
                .slider("Global offset", "offset", -300, 300, " ms"),
                .toggle("Play song preview in the menu", "musicpreview"),
                .toggle("Use beatmap hit sounds", "beatmapSounds")]),
            ("Gameplay", [
                .slider("Background dim (brightness)", "bgbrightness", 0, 100, "%"),
                .toggle("Keep background aspect ratio", "keepBackgroundAspectRatio"),
                .slider("Playfield size", "playfieldSize", 50, 100, "%"),
                .toggle("Show playfield border", "displayPlayfieldBorder"),
                .toggle("Hide in-game UI", "hideInGameUI"),
                .toggle("Show FPS", "fps"),
                .toggle("Show hit statistics", "displayScoreStatistics"),
                .toggle("Show first approach circle while Hidden Mod is enabled", "showfirstapproachcircle"),
                .toggle("Snaking in sliders", "snakingInSliders"),
                .toggle("Snaking out sliders", "snakingOutSliders"),
                .toggle("Animate follow circle", "animateFollowCircle"),
                .toggle("Animate combo text", "animateComboText"),
                .toggle("Hit lighting", "hitlighting")]),
            ("Display", [
                .action("Resolution", RenderResolution.currentTitle) { [weak self] in self?.chooseResolution() },
                .info("Lower resolutions draw fewer pixels, which can help performance on older devices. The layout stays the same.")]),
            ("Input", [
                .toggle("Show cursor", "showcursor"),
                .toggle("Show cursor trail", "cursortrail"),
                .slider("Cursor size", "cursorSize", 25, 200, "%"),
                .toggle("Palm rejection (Pencil ignores fingers)", "palmRejection"),
                ]),
            ("Combo colours", [
                .toggle("Use custom combo colours", "useCustomColors"),
                .color("Combo 1", "combo1"), .color("Combo 2", "combo2"),
                .color("Combo 3", "combo3"), .color("Combo 4", "combo4")]),
            ("Skin", [
                .action("Active skin", skin.isEmpty ? "Default" : skin) { [weak self] in self?.chooseSkin() },
                .action("Import skin (.osk / .zip)", nil) { [weak self] in self?.importSkin() },
                .toggle("Use the beatmap's own skin elements", "beatmapSkin"),
                .action("Skin image sizing", Settings.shared.string("skinScaling") == "resolution" ? "By resolution" : "By aspect ratio") { [weak self] in self?.chooseSkinScaling() }]),
            ("Library", [
                .toggle("Prefer romanized titles", "forceromanized"),
                .action("Rescan beatmaps", nil) { Library.clearCache(); Library.reload() },
                .action("Clear decoded audio cache", nil) { AudioLoader.clearCache() },
                .action("Clear local scores", nil) { [weak self] in self?.confirm("Clear all local scores?") { ScoreStore.clear() } },
                .action("Reset settings to defaults", nil) { [weak self] in
                    self?.confirm("Reset every setting?") { Settings.shared.resetAll(); Skin.invalidate(); Assets.resetCache(); self?.build(); self?.tableView.reloadData() }
                }]),
            ("Online", [
                .info("Accounts and multiplayer need the v4rx.me operator to allow an iOS client. They are not available in this build.")])
        ]
    }

    private func confirm(_ text: String, _ action: @escaping () -> Void) {
        let alert = UIAlertController(title: text, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Yes", style: .destructive) { _ in action() })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: skins

    private func chooseResolution() {
        let sheet = UIAlertController(title: "Resolution", message: nil, preferredStyle: .actionSheet)
        for preset in RenderResolution.presets {
            let title = preset.longSide == 0 ? RenderResolution.nativeDescription + " (Default)" : preset.title
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                Settings.shared.set(preset.key, "resolution")
                NotificationCenter.default.post(name: .renderResolutionChanged, object: nil)
                self?.build()
                self?.tableView.reloadData()
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(sheet, animated: true)
    }

    private func chooseSkinScaling() {
        let sheet = UIAlertController(title: "Skin image sizing",
                                      message: "By aspect ratio keeps the built-in size and only uses the skin image's shape, so any skin resolution fits. By resolution uses the image's real pixel size (an @2x image counts half), like osu! stable, so oversized images show larger.",
                                      preferredStyle: .actionSheet)
        func pick(_ mode: String) {
            Settings.shared.set(mode, "skinScaling")
            Assets.resetCache()
            build()
            tableView.reloadData()
        }
        sheet.addAction(UIAlertAction(title: "By aspect ratio (default)", style: .default) { _ in pick("aspect") })
        sheet.addAction(UIAlertAction(title: "By resolution", style: .default) { _ in pick("resolution") })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(sheet, animated: true)
    }

    private func chooseSkin() {
        let sheet = UIAlertController(title: "Skin", message: nil, preferredStyle: .actionSheet)
        func pick(_ name: String) {
            Settings.shared.set(name, "skinPath")
            Skin.invalidate()
            Assets.resetCache()
            Sounds.shared.reset()
            build()
            tableView.reloadData()
        }
        sheet.addAction(UIAlertAction(title: "Default", style: .default) { _ in pick("") })
        for name in Skin.list() { sheet.addAction(UIAlertAction(title: name, style: .default) { _ in pick(name) }) }
        if !Settings.shared.string("skinPath").isEmpty {
            sheet.addAction(UIAlertAction(title: "Delete current skin", style: .destructive) { [weak self] _ in
                Skin.delete(Settings.shared.string("skinPath")); Skin.invalidate(); Assets.resetCache(); self?.build(); self?.tableView.reloadData()
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(sheet, animated: true)
    }

    private func editName() {
        let alert = UIAlertController(title: "Profile name", message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = Profile.name; $0.autocorrectionType = .no }
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self] _ in
            Profile.name = alert.textFields?.first?.text ?? ""
            self?.build(); self?.tableView.reloadData()
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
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
            Router.shared.alert("Skin import failed: \(error.localizedDescription)")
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
