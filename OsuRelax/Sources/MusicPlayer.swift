import UIKit
import AVFoundation

/// Menu and song-select background music: the beatmap you picked, from its preview point.
final class MusicPlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = MusicPlayer()

    private(set) var player: AVAudioPlayer?
    private(set) var set: SetInfo?
    private(set) var diff: DiffInfo?
    /// Set when the user presses pause or stop, so scenes do not restart the music on their own.
    var userStopped = false
    var onChange: (() -> Void)?
    private weak var listener: AnyObject?

    /// Scene transitions call the old scene's willMove(from:) AFTER the new scene's didMove(to:), so a scene must only
    /// remove the handler if it is still the one that owns it.
    func listen(_ owner: AnyObject, _ handler: @escaping () -> Void) {
        listener = owner
        onChange = handler
    }

    func stopListening(_ owner: AnyObject) {
        guard listener === owner else { return }
        listener = nil
        onChange = nil
    }

    private var token = 0

    /// Song select always plays the selected song, even when the main-menu preview setting is off.
    var songSelectActive = false

    /// Used by the main menu when previews are off: stop sound but keep the remembered song.
    func silence() {
        token += 1
        player?.stop()
        player = nil
        onChange?()
    }

    var isPlaying: Bool { player?.isPlaying ?? false }

    func play(set: SetInfo, diff: DiffInfo, forceRestart: Bool = false) {
        if !forceRestart, self.set?.folder == set.folder, self.diff?.audio == diff.audio, player != nil {
            self.diff = diff
            onChange?()
            return
        }
        token += 1
        let mine = token
        player?.stop()
        player = nil
        self.set = set
        self.diff = diff
        userStopped = false
        onChange?()

        // With "Play song preview in the menu" off, menus stay silent.
        guard Settings.shared.bool("musicpreview") || songSelectActive else { return }
        let url = set.audioURL(diff)
        let preview = true
        Task { [weak self] in
            guard let playable = await AudioLoader.playable(url), let self, mine == self.token else { return }
            guard let p = try? AVAudioPlayer(contentsOf: playable) else { return }
            p.delegate = self
            p.volume = Settings.shared.musicVolume
            p.prepareToPlay()
            if preview, p.duration > 10 {
                let start = diff.previewTime > 0 ? diff.previewTime / 1000 : p.duration * 0.4
                p.currentTime = min(start, p.duration - 5)
            }
            p.play()
            self.player = p
            self.onChange?()
        }
    }

    func playRandom(avoiding current: Bool = true) {
        let candidates = Library.sets.filter { !current || $0.folder != set?.folder }
        guard let pick = candidates.randomElement() ?? Library.sets.randomElement(),
              let diff = pick.diffs.randomElement() else { return }
        play(set: pick, diff: diff, forceRestart: true)
    }

    func next() { userStopped = false; playRandom() }

    func previous() {
        player?.currentTime = 0
        if player?.isPlaying != true { player?.play() }
        userStopped = false
    }

    /// After a game (which halts the player) bring back the song that was selected.
    func restore() {
        guard player == nil, !userStopped, let set, let diff else { return }
        play(set: set, diff: diff, forceRestart: true)
    }

    func togglePause() {
        guard let player else {
            userStopped = false
            if set != nil { restore() } else { playRandom(avoiding: false) }
            return
        }
        if player.isPlaying { player.pause(); userStopped = true } else { player.play(); userStopped = false }
        onChange?()
    }

    func stop() {
        token += 1
        player?.stop()
        player = nil
        onChange?()
    }

    /// Fully stops (used when a song starts), keeping what was selected.
    func halt() {
        token += 1
        player?.stop()
        player = nil
    }

    private var suspended = false

    /// Pauses the background song while something else (a download preview) plays.
    func suspend() {
        if player?.isPlaying == true { player?.pause(); suspended = true }
    }

    func resumeIfSuspended() {
        guard suspended else { return }
        suspended = false
        if !userStopped { player?.play() }
    }

    func applyVolume() { player?.volume = Settings.shared.musicVolume }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard player === self.player, !userStopped else { return }
        playRandom()
    }
}
