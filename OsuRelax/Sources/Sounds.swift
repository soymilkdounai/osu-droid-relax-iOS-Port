import UIKit
import AVFoundation

/// Hit sounds with a small player pool per sample.
/// Lookup order: beatmap folder (if enabled), active skin, built-in.
final class Sounds {
    static let shared = Sounds()
    var beatmapFolder: URL? { didSet { if oldValue != beatmapFolder { reset() } } }

    private var pools: [String: [AVAudioPlayer]] = [:]
    private var urls: [String: URL?] = [:]
    private var loop: AVAudioPlayer?
    private var loopName = ""

    func reset() {
        pools.removeAll()
        urls.removeAll()
        stopLoop()
    }

    private func url(for name: String) -> URL? {
        if let cached = urls[name] { return cached }
        var found: URL?
        let folders = [beatmapFolder, Skin.activeURL].compactMap { $0 }
        search: for folder in folders {
            if let candidate = Skin.find(name, extensions: [".wav", ".mp3", ".ogg"], in: folder) {
                found = AudioLoader.playableURLSync(candidate)
                if found != nil { break search }
            }
        }
        if found == nil { found = Bundle.main.url(forResource: name, withExtension: "wav") }
        urls[name] = found
        return found
    }

    func has(_ name: String) -> Bool { url(for: name) != nil }

    func preload(_ names: [String]) { names.forEach { _ = pool($0) } }

    /// Plays `name`, or `fallback` when the first is not available (e.g. numbered sample variants).
    func play(_ name: String, fallback: String? = nil, volume: Float = 1) {
        let chosen = has(name) ? name : (fallback ?? name)
        let players = pool(chosen)
        guard let player = players.first(where: { !$0.isPlaying }) ?? players.first else { return }
        player.currentTime = 0
        player.volume = volume * Settings.shared.soundVolume
        player.play()
    }

    /// Cuts off long one-shot samples (fail sound, applause) that would otherwise keep playing after a scene is left.
    func stop(_ names: [String]) {
        for name in names {
            for player in pools[name] ?? [] where player.isPlaying {
                player.stop()
                player.currentTime = 0
            }
        }
    }

    func startLoop(_ name: String, volume: Float = 1) {
        if loopName == name, loop?.isPlaying == true { return }
        stopLoop()
        guard let url = url(for: name), let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.numberOfLoops = -1
        player.volume = volume * Settings.shared.soundVolume
        player.play()
        loop = player
        loopName = name
    }

    func stopLoop() {
        loop?.stop()
        loop = nil
        loopName = ""
    }

    private func pool(_ name: String) -> [AVAudioPlayer] {
        if let p = pools[name] { return p }
        var p: [AVAudioPlayer] = []
        if let url = url(for: name) {
            for _ in 0..<4 {
                if let player = try? AVAudioPlayer(contentsOf: url) {
                    player.prepareToPlay()
                    p.append(player)
                }
            }
        }
        pools[name] = p
        return p
    }
}
