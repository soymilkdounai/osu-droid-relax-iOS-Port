import UIKit

extension Notification.Name {
    static let languageChanged = Notification.Name("languageChanged")
}

/// Lightweight Chinese / English helper backed by `Settings.shared.isChinese`.
enum L10n {
    static func t(_ zh: String, _ en: String) -> String {
        Settings.shared.isChinese ? zh : en
    }
}

/// Typed access to the user's settings (UserDefaults). Keys follow the Android app where one exists.
final class Settings {
    static let shared = Settings()
    private let store = UserDefaults.standard

    static let defaults: [String: Any] = [
        "bgmvolume": 100, "soundvolume": 100, "offset": 0, "musicpreview": true, "beatmapSounds": true,
        "bgbrightness": 25, "keepBackgroundAspectRatio": false, "backgroundVideo": true, "playfieldSize": 100,
        "displayPlayfieldBorder": false, "hideInGameUI": false, "fps": true, "displayScoreStatistics": true,
        "showfirstapproachcircle": false, "useCustomColors": false,
        "combo1": 0x00CA00, "combo2": 0x127CFF, "combo3": 0xF21839, "combo4": 0xFFC000,
        "showcursor": true, "cursortrail": true, "cursorSize": 50, "snakingInSliders": true, "snakingOutSliders": true,
        "animateFollowCircle": true, "animateComboText": true, "hitlighting": false,
        "palmRejection": false, "vibrationCircle": false, "vibrationSlider": false, "vibrationSpinner": false,
        "seekBarVibrateIntensity": 127, "forceromanized": false,
        "skinPath": "", "beatmapSkin": false, "skinScaling": "aspect",
        "sortKey": "title", "mirror": "osu.direct", "favoritesOnly": false,
        "language": (Locale.preferredLanguages.first?.hasPrefix("zh") == true) ? "zh" : "en"
    ]

    init() { store.register(defaults: Settings.defaults) }

    func bool(_ key: String) -> Bool { store.bool(forKey: key) }
    func int(_ key: String) -> Int { store.integer(forKey: key) }
    func double(_ key: String) -> Double { store.double(forKey: key) }
    func string(_ key: String) -> String { store.string(forKey: key) ?? "" }
    func set(_ value: Any?, _ key: String) { store.set(value, forKey: key) }

    func color(_ key: String) -> UIColor {
        let v = int(key)
        return UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255,
                       blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    func setColor(_ color: UIColor, _ key: String) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        set(Int(r * 255) << 16 | Int(g * 255) << 8 | Int(b * 255), key)
    }

    func resetAll() {
        let lang = string("language")
        for key in Settings.defaults.keys where key != "language" {
            store.removeObject(forKey: key)
        }
        if !lang.isEmpty { store.set(lang, forKey: "language") }
    }

    // Frequently used shortcuts
    var musicVolume: Float { Float(int("bgmvolume")) / 100 }
    var soundVolume: Float { Float(int("soundvolume")) / 100 }
    var romanized: Bool { bool("forceromanized") }
    var isChinese: Bool { string("language") == "zh" }

    func setChinese(_ zh: Bool) {
        let next = zh ? "zh" : "en"
        guard string("language") != next else { return }
        store.set(next, forKey: "language")
        NotificationCenter.default.post(name: .languageChanged, object: nil)
    }
}

/// Snapshot of the gameplay settings, read once when a song starts.
struct GameSettings {
    let dim: CGFloat, keepAspect: Bool, backgroundVideo: Bool, playfield: CGFloat, border: Bool
    let hideUI: Bool, showFPS: Bool, showStats: Bool, firstApproach: Bool
    let customColors: [UIColor]?
    let showCursor: Bool, cursorScale: CGFloat
    let snakeIn: Bool, snakeOut: Bool, followAnim: Bool, comboAnim: Bool, lighting: Bool
    let palmRejection: Bool
    let vibrateCircle: Bool, vibrateSlider: Bool, vibrateSpinner: Bool, vibrateIntensity: CGFloat
    let offset: Double, sounds: Bool

    init(_ s: Settings = .shared) {
        dim = 1 - CGFloat(s.int("bgbrightness")) / 100
        keepAspect = s.bool("keepBackgroundAspectRatio")
        backgroundVideo = s.bool("backgroundVideo")
        playfield = CGFloat(s.int("playfieldSize")) / 100
        border = s.bool("displayPlayfieldBorder")
        hideUI = s.bool("hideInGameUI")
        showFPS = s.bool("fps")
        showStats = s.bool("displayScoreStatistics")
        firstApproach = s.bool("showfirstapproachcircle")
        customColors = s.bool("useCustomColors") ? (1...4).map { s.color("combo\($0)") } : nil
        showCursor = s.bool("showcursor")
        cursorScale = CGFloat(s.int("cursorSize")) / 100
        snakeIn = s.bool("snakingInSliders")
        snakeOut = s.bool("snakingOutSliders")
        followAnim = s.bool("animateFollowCircle")
        comboAnim = s.bool("animateComboText")
        lighting = s.bool("hitlighting")
        palmRejection = s.bool("palmRejection")
        vibrateCircle = false   // iOS has no vibration support in this port
        vibrateSlider = false
        vibrateSpinner = false
        vibrateIntensity = CGFloat(max(1, s.int("seekBarVibrateIntensity"))) / 255
        offset = Double(s.int("offset"))
        sounds = s.bool("beatmapSounds")
    }
}
