import UIKit
import SpriteKit

/// Moves between the SpriteKit scenes and the UIKit screens (song select, settings, downloader).
final class Router {
    static let shared = Router()
    weak var host: GameViewController?
    var sceneSize = CGSize(width: 1280, height: 720)
    /// Left/right safe-area inset (notch, rounded corners) in scene units.
    var safeInset: CGFloat = 0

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
            skView?.presentScene(SongSelectScene(size: sceneSize), transition: .fade(withDuration: 0.3))
        }
    }

    func play(map: Beatmap, mods: Mods) {
        dismissAll { [self] in
            skView?.presentScene(GameScene(size: sceneSize, map: map, mods: mods), transition: .fade(withDuration: 0.4))
        }
    }

    func playReplay(map: Beatmap, mods: Mods, replay: ReplayData, replayFile: String? = nil, returnToMenu: Bool = false) {
        dismissAll { [self] in
            let scene = GameScene(size: sceneSize, map: map, mods: mods,
                                  replay: replay, replayFile: replayFile, returnToMenu: returnToMenu)
            skView?.presentScene(scene, transition: .fade(withDuration: 0.4))
        }
    }

    func showResults(_ data: ResultData) {
        skView?.presentScene(ResultsScene(size: sceneSize, data: data), transition: .fade(withDuration: 0.5))
    }

    func canOpenHistoricalResult(for record: ScoreRecord) -> Bool {
        let parts = record.map.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let set = Library.sets.first(where: { $0.folder == parts[0] }),
              set.diffs.contains(where: { $0.file == parts[1] }) else {
            return false
        }
        return true
    }

    func showHistoricalResult(for record: ScoreRecord, returnToMenu: Bool = false) {
        let parts = record.map.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let set = Library.sets.first(where: { $0.folder == parts[0] }),
              let diff = set.diffs.first(where: { $0.file == parts[1] }) else {
            alert(L10n.t("设备中未找到该谱面文件，可能已被删除。", "Beatmap file not found on device. It may have been deleted."))
            return
        }
        do {
            let map = try Beatmap.load(set.fileURL(diff))
            let akatsuki = Profile.performance(
                map: map, mods: record.mods,
                n300: record.n300, n100: record.n100, n50: record.n50,
                misses: record.misses, maxCombo: record.maxCombo, accuracy: record.accuracy
            )
            let stars: Double = akatsuki.stars
            let actualPP = akatsuki.pp
            let fcPP = Profile.fcPerformance(
                map: map, mods: record.mods,
                n300: record.n300, n100: record.n100, n50: record.n50,
                misses: record.misses, accuracy: record.accuracy
            )
            let isFC = record.fullCombo ?? (record.misses == 0)
            let data = ResultData(
                map: map,
                mods: record.mods,
                score: record.score,
                accuracy: record.accuracy,
                maxCombo: record.maxCombo,
                n300: record.n300,
                n100: record.n100,
                n50: record.n50,
                misses: record.misses,
                mark: record.mark,
                fullCombo: isFC,
                failed: false,
                newBest: false,
                stars: stars,
                pp: actualPP,
                fcPP: fcPP,
                bpRank: Profile.bpRank(forMapKey: record.map),
                date: record.date,
                replayFile: record.replayFile,
                isReplay: false,
                isHistorical: true,
                returnToMenu: returnToMenu
            )
            dismissAll { [self] in
                skView?.presentScene(ResultsScene(size: sceneSize, data: data), transition: .fade(withDuration: 0.4))
            }
        } catch {
            alert(L10n.t("无法加载此谱面：\(error.localizedDescription)", "This beatmap can't be loaded: \(error.localizedDescription)"))
        }
    }

    func showBestPerformance(fromMenu: Bool = true) {
        let nav = UINavigationController(rootViewController: BestPerformanceController(fromMenu: fromMenu))
        nav.modalPresentationStyle = .fullScreen
        (host?.presentedViewController ?? host)?.present(nav, animated: true)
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
        alert.addAction(UIAlertAction(title: L10n.t("确定", "OK"), style: .default))
        (host?.presentedViewController ?? host)?.present(alert, animated: true)
    }
}
