import UIKit
import SpriteKit
import AVFoundation

enum Assets {
    private static var cache: [String: SKTexture] = [:]

    static func texture(_ name: String) -> SKTexture {
        if let t = cache[name] { return t }
        let image = Bundle.main.path(forResource: name, ofType: "png").flatMap { UIImage(contentsOfFile: $0) }
        let t = image.map { SKTexture(image: $0) } ?? SKTexture()
        cache[name] = t
        return t
    }

    /// A sprite sized in virtual pixels (one image pixel = one scene unit).
    static func sprite(_ name: String) -> SKSpriteNode {
        let t = texture(name)
        let image = Bundle.main.path(forResource: name, ofType: "png").flatMap { UIImage(contentsOfFile: $0) }
        let size = image.map { CGSize(width: $0.size.width * $0.scale, height: $0.size.height * $0.scale) } ?? .zero
        return SKSpriteNode(texture: t, size: size)
    }
}

/// Small pool of players per sample so that rapid hits can overlap.
final class Sounds {
    static let shared = Sounds()
    private var pools: [String: [AVAudioPlayer]] = [:]

    func preload(_ names: [String]) { names.forEach { _ = pool($0) } }

    func play(_ name: String, volume: Float = 1) {
        let players = pool(name)
        guard let player = players.first(where: { !$0.isPlaying }) ?? players.first else { return }
        player.currentTime = 0
        player.volume = volume
        player.play()
    }

    private func pool(_ name: String) -> [AVAudioPlayer] {
        if let p = pools[name] { return p }
        var p: [AVAudioPlayer] = []
        if let url = Bundle.main.url(forResource: name, withExtension: "wav") {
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
