import UIKit

/// Local "fake profile" shown on the main menu: a name, a square icon, and stats worked out from your own plays.
enum Profile {
    static var name: String {
        get { let n = Settings.shared.string("profileName"); return n.isEmpty ? "Player" : n }
        set { Settings.shared.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), "profileName") }
    }

    private static var iconURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("profile-icon.png")
    }

    static var icon: UIImage? { UIImage(contentsOfFile: iconURL.path) }

    /// Stores a square icon (already cropped by the picker), downsized to 256 px.
    static func setIcon(_ image: UIImage?) {
        guard let image else { try? FileManager.default.removeItem(at: iconURL); return }
        let side = min(image.size.width, image.size.height)
        let crop = CGRect(x: (image.size.width - side) / 2, y: (image.size.height - side) / 2, width: side, height: side)
        let target = CGSize(width: 256, height: 256)
        let renderer = UIGraphicsImageRenderer(size: target)
        let square = renderer.image { _ in
            image.draw(in: CGRect(x: -crop.minX * 256 / side, y: -crop.minY * 256 / side,
                                  width: image.size.width * 256 / side, height: image.size.height * 256 / side))
        }
        try? square.pngData()?.write(to: iconURL)
    }

    struct Stats { var pp: Double; var accuracy: Double; var plays: Int }

    /// Weighted like osu!: each map's best play, strongest first, each worth 95% of the previous.
    static func stats() -> Stats {
        let best = ScoreStore.bestPerMap()
        guard !best.isEmpty else { return Stats(pp: 0, accuracy: 1, plays: 0) }
        let ranked = best.sorted { performance($0) > performance($1) }
        var pp = 0.0, acc = 0.0, weights = 0.0
        for (i, record) in ranked.enumerated() {
            let w = pow(0.95, Double(i))
            pp += performance(record) * w
            acc += record.accuracy * w
            weights += w
        }
        return Stats(pp: pp, accuracy: acc / weights, plays: ScoreStore.count)
    }

    /// Rough performance estimate from star rating, accuracy and misses (not the official osu!droid dpp formula).
    static func performance(_ r: ScoreRecord) -> Double {
        let stars = r.stars ?? 3
        return 12 * stars * stars * pow(max(0, r.accuracy), 6) * pow(0.97, Double(r.misses))
    }
}
