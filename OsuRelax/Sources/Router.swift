import UIKit
import SpriteKit

/// Moves between the SpriteKit scenes and the UIKit screens (song select, settings, downloader).
final class Router {
    static let shared = Router()
    weak var host: GameViewController?
    var sceneSize = CGSize(width: 1280, height: 720)

    private var skView: SKView? { host?.skView }

    private func dismissAll(then: @escaping () -> Void) {
        if host?.presentedViewController != nil { host?.dismiss(animated: false, completion: then) } else { then() }
    }

    func showMenu(intro: Bool = false) {
        dismissAll { [self] in
            let scene = MainMenuScene(size: sceneSize)
            scene.playIntro = intro
            skView?.presentScene(scene, transition: .fade(withDuration: 0.4))
        }
    }

    func showSongSelect() {
        dismissAll { [self] in
            let scene = MainMenuScene(size: sceneSize)
            scene.playIntro = false
            scene.showsMenu = false
            skView?.presentScene(scene)
            let controller = SongSelectController()
            controller.modalPresentationStyle = .fullScreen
            host?.present(controller, animated: false)
        }
    }

    func play(map: Beatmap, mods: Mods) {
        dismissAll { [self] in
            skView?.presentScene(GameScene(size: sceneSize, map: map, mods: mods), transition: .fade(withDuration: 0.4))
        }
    }

    func showResults(_ data: ResultData) {
        skView?.presentScene(ResultsScene(size: sceneSize, data: data), transition: .fade(withDuration: 0.5))
    }

    func showSettings() {
        let nav = UINavigationController(rootViewController: SettingsController())
        nav.modalPresentationStyle = .fullScreen
        (host?.presentedViewController ?? host)?.present(nav, animated: true)
    }

    func showDownloader() {
        let downloader = BeatmapDownloaderController()
        downloader.modalPresentationStyle = .fullScreen
        (host?.presentedViewController ?? host)?.present(downloader, animated: true)
    }

    func alert(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        (host?.presentedViewController ?? host)?.present(alert, animated: true)
    }
}
