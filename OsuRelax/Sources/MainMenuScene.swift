import UIKit
import SpriteKit
import UniformTypeIdentifiers

/// Main menu laid out as in MainScene.java and MainMenu.kt.
final class MainMenuScene: SKScene, UIDocumentPickerDelegate {
    private let logo = Assets.sprite("logo")
    private let buttons = (0..<3).map { _ in SKSpriteNode() }
    private var expanded = false
    private var secondMenu = false

    override func didMove(to view: SKView) {
        guard children.isEmpty else { return }
        scaleMode = .aspectFit
        let background = Assets.sprite("menu-background")
        // Fill the screen so that 4:3 iPads get no bars above and below.
        let fill = max(size.width / background.size.width, size.height / background.size.height)
        background.size = CGSize(width: background.size.width * fill, height: background.size.height * fill)
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        background.zPosition = -10
        addChild(background)

        logo.position = CGPoint(x: size.width / 2, y: size.height / 2)
        logo.zPosition = 10
        addChild(logo)

        let scale = size.width / 1024
        // Android positions the unscaled 586 x 92 sprite while the logo is still centred,
        // then scales it about its centre.
        let spacing = 92 + 40 * scale
        for (i, button) in buttons.enumerated() {
            button.position = CGPoint(x: buttonX - 100, y: size.height / 2 + spacing * CGFloat(1 - i))
            button.size = CGSize(width: 586 * scale, height: 92 * scale)
            button.alpha = 0
            addChild(button)
        }
        applyTextures()
        addDownloadTab()
        Sounds.shared.preload(["menuhit"])
    }

    /// The tab on the right edge that opens the beatmap downloader.
    private func addDownloadTab() {
        let tab = SKShapeNode(rectOf: CGSize(width: 90, height: 280), cornerRadius: 14)
        tab.name = "downloader"
        tab.fillColor = UIColor(white: 0.1, alpha: 0.6)
        tab.strokeColor = UIColor(white: 1, alpha: 0.25)
        tab.position = CGPoint(x: size.width - 31, y: size.height / 2)
        tab.zPosition = 20
        let label = SKLabelNode(text: "\u{2913}  Download Beatmaps")
        label.fontName = "HelveticaNeue"
        label.fontSize = 24
        label.verticalAlignmentMode = .center
        label.zRotation = -.pi / 2
        label.position.x = -9
        tab.addChild(label)
        addChild(tab)
    }

    private func openDownloader() {
        let downloader = BeatmapDownloaderController()
        downloader.modalPresentationStyle = .fullScreen
        controller?.present(downloader, animated: true)
    }

    /// Resting x position of the open menu buttons (their centre).
    private var buttonX: CGFloat { size.width / 2 + 270 - size.width / 2.5 + 293 }

    private func applyTextures() {
        let names = secondMenu ? ["solo", "multi", "back"] : ["play", "options", "exit"]
        zip(buttons, names).forEach { $0.texture = Assets.texture($1) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let p = touches.first?.location(in: self) else { return }
        if childNode(withName: "downloader")?.contains(p) == true {
            Sounds.shared.play("menuhit")
            openDownloader()
        } else if expanded, let index = buttons.firstIndex(where: { $0.contains(p) }), !logo.contains(p) {
            Sounds.shared.play("menuhit")
            switch (index, secondMenu) {
            case (0, false): secondMenu = true; applyTextures()
            case (0, true): chooseSong()
            case (1, false): alert("Settings are not ported yet.")
            case (1, true): alert("Multiplayer is not ported yet.")
            case (2, false): alert("Swipe up to close the app.")
            default: secondMenu = false; applyTextures()
            }
        } else if hypot(p.x - logo.position.x, p.y - logo.position.y) <= logo.size.width / 2 {
            Sounds.shared.play("menuhit")
            expanded.toggle()
            let move = SKAction.moveTo(x: expanded ? size.width / 3 : size.width / 2, duration: 0.3)
            move.timingMode = .easeOut
            logo.run(move)
            for button in buttons {
                button.removeAllActions()
                if expanded { button.position.x = buttonX - 100 }
                let slide = SKAction.moveTo(x: expanded ? buttonX : buttonX - 50, duration: expanded ? 0.5 : 0.3)
                slide.timingMode = .easeOut
                button.run(.group([slide, .fadeAlpha(to: expanded ? 0.9 : 0, duration: 0.3)]))
            }
        }
    }

    // MARK: - Song selection (temporary list; the Android song menu is not ported yet)

    private var controller: UIViewController? { view?.window?.rootViewController }

    private func chooseSong() {
        let list = SongListController(maps: Library.beatmaps())
        list.onImport = { [weak self] in self?.importFile() }
        list.onSelect = { [weak self] url in
            guard let self else { return }
            do {
                let map = try Beatmap.load(url)
                self.view?.presentScene(GameScene(size: self.size, map: map), transition: .fade(withDuration: 0.3))
            } catch {
                self.alert(error.localizedDescription)
            }
        }
        controller?.present(UINavigationController(rootViewController: list), animated: true)
    }

    private func importFile() {
        let types = [UTType(filenameExtension: "osz") ?? .zip, .zip]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        controller?.present(picker, animated: true)
    }

    func documentPicker(_ picker: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        do {
            try urls.forEach { try Library.importArchive($0) }
            // Wait for the document picker to finish closing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.chooseSong() }
        } catch {
            alert("Import failed: \(error.localizedDescription)")
        }
    }

    private func alert(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        controller?.present(alert, animated: true)
    }
}

final class SongListController: UITableViewController {
    private let maps: [URL]
    var onSelect: (URL) -> Void = { _ in }
    var onImport: () -> Void = {}

    init(maps: [URL]) {
        self.maps = maps
        super.init(style: .insetGrouped)
        title = maps.isEmpty ? "Import a .osz beatmap" : "Select a song"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Import", primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.dismiss(animated: true) { self.onImport() }
        })
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { maps.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell()
        var content = cell.defaultContentConfiguration()
        content.text = maps[indexPath.row].deletingPathExtension().lastPathComponent
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let url = maps[indexPath.row]
        dismiss(animated: true) { self.onSelect(url) }
    }
}
