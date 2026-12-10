import UIKit

enum ModCategory: Int, CaseIterable {
    case difficultyReduction
    case difficultyIncrease
    case automation
    case conversion
    case fun

    var title: String {
        switch self {
        case .difficultyReduction: return L10n.t("难度减小", "Difficulty Reduction")
        case .difficultyIncrease: return L10n.t("难度加大", "Difficulty Increase")
        case .automation: return L10n.t("自动", "Automation")
        case .conversion: return L10n.t("转换", "Conversion")
        case .fun: return L10n.t("趣味", "Fun")
        }
    }

    var accentColor: UIColor {
        switch self {
        case .difficultyReduction: return UIColor(red: 0.45, green: 0.84, blue: 0.48, alpha: 1)
        case .difficultyIncrease: return UIColor(red: 0.96, green: 0.36, blue: 0.48, alpha: 1)
        case .automation: return UIColor(red: 0.40, green: 0.78, blue: 1.00, alpha: 1)
        case .conversion: return UIColor(red: 0.70, green: 0.54, blue: 1.00, alpha: 1)
        case .fun: return UIColor(red: 1.00, green: 0.68, blue: 0.32, alpha: 1)
        }
    }

    var mods: [ModKind] {
        switch self {
        case .difficultyReduction:
            return [.easy, .halfTime, .noFail, .reallyEasy]
        case .difficultyIncrease:
            return [.doubleTime, .nightCore, .hardRock, .hidden, .flashlight,
                    .suddenDeath, .perfect, .precise, .smallCircle, .traceable]
        case .automation:
            return [.auto, .autopilot, .relax]
        case .conversion:
            return [.customSpeed, .difficultyAdjust, .mirror, .random, .scoreV2]
        case .fun:
            return [.approachDifferent, .freezeFrame, .muted, .synesthesia, .windUp, .windDown]
        }
    }
}

enum MirrorAxis: String, Codable, CaseIterable {
    case horizontal = "Horizontal"
    case vertical = "Vertical"
    case both = "Both"

    var localizedTitle: String {
        switch self {
        case .horizontal: return L10n.t("水平 ↔", "Horizontal ↔")
        case .vertical: return L10n.t("垂直 ↕", "Vertical ↕")
        case .both: return L10n.t("双向 ↔↕", "Both ↔↕")
        }
    }

    var shortBadge: String {
        switch self {
        case .horizontal: return "↔"
        case .vertical: return "↕"
        case .both: return "↔↕"
        }
    }
}

enum ApproachStyle: String, Codable, CaseIterable {
    case linear = "Linear"
    case gravity = "Gravity"
    case inOut1 = "InOut1"
    case inOut2 = "InOut2"
    case accelerate1 = "Accelerate1"
    case accelerate2 = "Accelerate2"
    case accelerate3 = "Accelerate3"
    case decelerate1 = "Decelerate1"
    case decelerate2 = "Decelerate2"
    case decelerate3 = "Decelerate3"
    case bounceIn = "BounceIn"
    case bounceOut = "BounceOut"
    case bounceInOut = "BounceInOut"

    var localizedTitle: String {
        switch self {
        case .linear: return L10n.t("线性 (Linear)", "Linear")
        case .gravity: return L10n.t("重力 (Gravity)", "Gravity")
        case .inOut1: return "InOut 1"
        case .inOut2: return "InOut 2"
        case .accelerate1: return L10n.t("加速 1", "Accelerate 1")
        case .accelerate2: return L10n.t("加速 2", "Accelerate 2")
        case .accelerate3: return L10n.t("加速 3", "Accelerate 3")
        case .decelerate1: return L10n.t("减速 1", "Decelerate 1")
        case .decelerate2: return L10n.t("减速 2", "Decelerate 2")
        case .decelerate3: return L10n.t("减速 3", "Decelerate 3")
        case .bounceIn: return L10n.t("弹入 (BounceIn)", "BounceIn")
        case .bounceOut: return L10n.t("弹出 (BounceOut)", "BounceOut")
        case .bounceInOut: return L10n.t("双向弹跳", "BounceInOut")
        }
    }

    /// Evaluates easing progress (0...1 -> eased value) matching osu!droid / edlplan Easing.
    func evaluate(_ rawT: Double) -> Double {
        let t = max(0.0, min(1.0, rawT))
        switch self {
        case .linear:
            return t
        case .gravity: // InBack
            let c1 = 1.70158
            let c3 = c1 + 1.0
            return c3 * t * t * t - c1 * t * t
        case .inOut1: // InOutCubic
            return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        case .inOut2: // InOutQuint
            return t < 0.5 ? 16 * pow(t, 5) : 1 - pow(-2 * t + 2, 5) / 2
        case .accelerate1: // InQuad
            return t * t
        case .accelerate2: // InCubic
            return t * t * t
        case .accelerate3: // InQuint
            return pow(t, 5)
        case .decelerate1: // OutQuad
            return 1 - (1 - t) * (1 - t)
        case .decelerate2: // OutCubic
            return 1 - pow(1 - t, 3)
        case .decelerate3: // OutQuint
            return 1 - pow(1 - t, 5)
        case .bounceIn:
            return 1 - Self.bounceOutEval(1 - t)
        case .bounceOut:
            return Self.bounceOutEval(t)
        case .bounceInOut:
            return t < 0.5
                ? (1 - Self.bounceOutEval(1 - 2 * t)) / 2
                : (1 + Self.bounceOutEval(2 * t - 1)) / 2
        }
    }

    private static func bounceOutEval(_ t: Double) -> Double {
        let n1 = 7.5625, d1 = 2.75
        if t < 1 / d1 { return n1 * t * t }
        if t < 2 / d1 { let u = t - 1.5 / d1; return n1 * u * u + 0.75 }
        if t < 2.5 / d1 { let u = t - 2.25 / d1; return n1 * u * u + 0.9375 }
        let u = t - 2.625 / d1
        return n1 * u * u + 0.984375
    }
}

enum ModKind: String, CaseIterable {
    // Existing 11 mods (rawValues strictly preserved for ScoreStore/Replay backward compatibility)
    case relax, auto, noFail, easy, hardRock, hidden, doubleTime, nightCore, halfTime, suddenDeath, perfect
    // osu!droid expanded mods (17 new playable mods)
    case reallyEasy, precise, smallCircle, flashlight, traceable, autopilot
    case customSpeed, difficultyAdjust, mirror, random, scoreV2
    case approachDifferent, freezeFrame, muted, synesthesia, windUp, windDown

    var category: ModCategory {
        switch self {
        case .easy, .halfTime, .noFail, .reallyEasy:
            return .difficultyReduction
        case .doubleTime, .nightCore, .hardRock, .hidden, .flashlight,
             .suddenDeath, .perfect, .precise, .smallCircle, .traceable:
            return .difficultyIncrease
        case .auto, .autopilot, .relax:
            return .automation
        case .customSpeed, .difficultyAdjust, .mirror, .random, .scoreV2:
            return .conversion
        case .approachDifferent, .freezeFrame, .muted, .synesthesia, .windUp, .windDown:
            return .fun
        }
    }

    var title: String {
        switch self {
        case .relax: return "Relax"
        case .auto: return "Autoplay"
        case .autopilot: return "Autopilot"
        case .noFail: return "No Fail"
        case .easy: return "Easy"
        case .reallyEasy: return "Really Easy"
        case .hardRock: return "Hard Rock"
        case .hidden: return "Hidden"
        case .doubleTime: return "Double Time"
        case .nightCore: return "Nightcore"
        case .halfTime: return "Half Time"
        case .suddenDeath: return "Sudden Death"
        case .perfect: return "Perfect"
        case .precise: return "Precise"
        case .smallCircle: return "Small Circle"
        case .flashlight: return "Flashlight"
        case .traceable: return "Traceable"
        case .customSpeed: return "Custom Speed"
        case .difficultyAdjust: return "Difficulty Adjust"
        case .mirror: return "Mirror"
        case .random: return "Random"
        case .scoreV2: return "Score V2"
        case .approachDifferent: return "Approach Different"
        case .freezeFrame: return "Freeze Frame"
        case .muted: return "Muted"
        case .synesthesia: return "Synesthesia"
        case .windUp: return "Wind Up"
        case .windDown: return "Wind Down"
        }
    }

    var descriptionText: String {
        switch self {
        case .easy: return L10n.t("更大圆圈、更低掉血与判定要求，并附带 3 条命", "Larger circles, more forgiving HP, and three lives!")
        case .halfTime: return L10n.t("0.75 倍慢速游玩", "Less zoom... (0.75x speed)")
        case .noFail: return L10n.t("无论如何都不会失败", "You can't fail, no matter what.")
        case .reallyEasy: return L10n.t("大幅降低四维难度，一切变得更简单", "Everything just got easier...")
        case .doubleTime: return L10n.t("1.5 倍速游玩", "Zoooooooooom... (1.5x speed)")
        case .nightCore: return L10n.t("1.5 倍速并提升音调", "Uguuuuuuuu... (1.5x speed)")
        case .hardRock: return L10n.t("四维提升且谱面上下翻转", "Everything just got a bit harder...")
        case .hidden: return L10n.t("隐藏缩圈且物件提前渐隐", "No approach circles and fading objects.")
        case .flashlight: return L10n.t("限制可见视野区域，跟随光标移动", "Restricted view area.")
        case .suddenDeath: return L10n.t("失误一次即失败", "Miss and fail.")
        case .perfect: return L10n.t("非 SS 即失败", "SS or quit.")
        case .precise: return L10n.t("更严苛的精准节奏判定窗口", "Ultimate rhythm gamer timing.")
        case .smallCircle: return L10n.t("圆圈大幅缩小 (CS +4)", "Who put ants in my beatmaps?")
        case .traceable: return L10n.t("隐藏圆圈与滑条体，仅保留缩圈", "Put your faith in the approach circles...")
        case .auto: return L10n.t("观看完美自动演示", "Watch a perfect automated play.")
        case .autopilot: return L10n.t("光标自动移动，只需按节奏点击", "Automatic cursor movement - just tap.")
        case .relax: return L10n.t("无需点击，滑过即自动判定", "You don't need to tap.")
        case .customSpeed: return L10n.t("自由调整 0.50x ~ 2.00x 任意倍速", "Play at any speed you want.")
        case .difficultyAdjust: return L10n.t("自由覆写 CS / AR / OD / HP 四维", "Override a beatmap's difficulty settings.")
        case .mirror: return L10n.t("按水平 / 垂直 / 双向镜像翻转谱面", "Flip objects on the chosen axes.")
        case .random: return L10n.t("按种子和折角锐度随机重排物件位置", "It never gets boring!")
        case .scoreV2: return L10n.t("百万分制 Score V2 计分模式", "A different scoring mode (1M cap).")
        case .approachDifferent: return L10n.t("改变缩圈初始大小与变速缓动曲线", "Never trust the approach circles...")
        case .freezeFrame: return L10n.t("同连击组物件同时定格提前出现", "Burn the notes into your memory.")
        case .muted: return L10n.t("随连击数渐进静音音乐，支持节拍器", "Feel the rhythm without music.")
        case .synesthesia: return L10n.t("按节拍细分自动为 Note 上色", "Colors hit objects based on rhythm.")
        case .windUp: return L10n.t("随歌曲进度动态加速", "Can you keep up?")
        case .windDown: return L10n.t("随歌曲进度动态减速", "Sloooow doooown...")
        }
    }

    var acronym: String {
        switch self {
        case .relax: return "RX"
        case .auto: return "AT"
        case .autopilot: return "AP"
        case .noFail: return "NF"
        case .easy: return "EZ"
        case .reallyEasy: return "RE"
        case .hardRock: return "HR"
        case .hidden: return "HD"
        case .doubleTime: return "DT"
        case .nightCore: return "NC"
        case .halfTime: return "HT"
        case .suddenDeath: return "SD"
        case .perfect: return "PF"
        case .precise: return "PR"
        case .smallCircle: return "SC"
        case .flashlight: return "FL"
        case .traceable: return "TC"
        case .customSpeed: return "CS"
        case .difficultyAdjust: return "DA"
        case .mirror: return "MR"
        case .random: return "RD"
        case .scoreV2: return "V2"
        case .approachDifferent: return "AD"
        case .freezeFrame: return "FR"
        case .muted: return "MU"
        case .synesthesia: return "SY"
        case .windUp: return "WU"
        case .windDown: return "WD"
        }
    }

    var icon: String {
        switch self {
        case .relax: return "selection-mod-relax"
        case .auto: return "selection-mod-autoplay"
        case .autopilot: return "selection-mod-relax2"
        case .noFail: return "selection-mod-nofail"
        case .easy: return "selection-mod-easy"
        case .reallyEasy: return "selection-mod-reallyeasy"
        case .hardRock: return "selection-mod-hardrock"
        case .hidden: return "selection-mod-hidden"
        case .doubleTime: return "selection-mod-doubletime"
        case .nightCore: return "selection-mod-nightcore"
        case .halfTime: return "selection-mod-halftime"
        case .suddenDeath: return "selection-mod-suddendeath"
        case .perfect: return "selection-mod-perfect"
        case .precise: return "selection-mod-precise"
        case .smallCircle: return "selection-mod-smallcircle"
        case .flashlight: return "selection-mod-flashlight"
        case .traceable: return "selection-mod-traceable"
        case .customSpeed: return "selection-mod-customspeed"
        case .difficultyAdjust: return "selection-mod-difficultyadjust"
        case .mirror: return "selection-mod-mirror"
        case .random: return "selection-mod-random"
        case .scoreV2: return "selection-mod-scorev2"
        case .approachDifferent: return "selection-mod-approachdifferent"
        case .freezeFrame: return "selection-mod-freezeframe"
        case .muted: return "selection-mod-muted"
        case .synesthesia: return "selection-mod-synesthesia"
        case .windUp: return "selection-mod-windup"
        case .windDown: return "selection-mod-winddown"
        }
    }

    var isCustomizable: Bool {
        switch self {
        case .hidden, .flashlight, .customSpeed, .difficultyAdjust, .mirror,
             .random, .approachDifferent, .muted, .windUp, .windDown:
            return true
        default:
            return false
        }
    }

    /// Flat fallback multiplier (see `Mods.scoreMultiplier(baseDifficulty:)` for full osu!droid formula).
    var multiplier: Double {
        switch self {
        case .noFail: return 0.5
        case .easy: return 0.8
        case .reallyEasy: return 0.3
        case .halfTime: return 0.625
        case .hardRock: return 1.04
        case .hidden: return 1.06
        case .traceable: return 1.03
        case .precise: return 1.06
        case .flashlight: return 1.2
        case .doubleTime, .nightCore: return 1.23
        case .random, .approachDifferent: return 0.7
        case .synesthesia: return 0.99
        default: return 1.0
        }
    }
}

/// Configurable parameters for osu!droid customizable mods.
struct ModSettings: Codable, Equatable {
    // Custom Speed
    var customSpeedRate: Double = 1.0
    // Difficulty Adjust (nil = use beatmap's value)
    var daCS: Float? = nil
    var daAR: Float? = nil
    var daOD: Float? = nil
    var daHP: Float? = nil
    // Hidden
    var hdOnlyFadeApproachCircles: Bool = false
    // Flashlight
    var flFollowDelay: Double = 0.12
    var flSizeMultiplier: Double = 1.0
    var flComboBasedSize: Bool = true
    // Mirror
    var mirrorAxis: MirrorAxis = .horizontal
    // Random
    var randomSeed: Int? = nil
    var randomAngleSharpness: Double = 7.0
    // Approach Different
    var adInitialScale: Double = 3.0
    var adStyle: ApproachStyle = .gravity
    // Muted
    var mutedStartMuted: Bool = false
    var mutedEnableMetronome: Bool = true
    var mutedComboCount: Int = 100
    var mutedAffectsHitSounds: Bool = true
    // Wind Up / Wind Down
    var windUpInitialRate: Double = 1.0
    var windUpFinalRate: Double = 1.5
    var windDownInitialRate: Double = 1.0
    var windDownFinalRate: Double = 0.75

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        customSpeedRate = (try? c.decode(Double.self, forKey: .customSpeedRate)) ?? 1.0
        daCS = try? c.decodeIfPresent(Float.self, forKey: .daCS)
        daAR = try? c.decodeIfPresent(Float.self, forKey: .daAR)
        daOD = try? c.decodeIfPresent(Float.self, forKey: .daOD)
        daHP = try? c.decodeIfPresent(Float.self, forKey: .daHP)
        hdOnlyFadeApproachCircles = (try? c.decode(Bool.self, forKey: .hdOnlyFadeApproachCircles)) ?? false
        flFollowDelay = (try? c.decode(Double.self, forKey: .flFollowDelay)) ?? 0.12
        flSizeMultiplier = (try? c.decode(Double.self, forKey: .flSizeMultiplier)) ?? 1.0
        flComboBasedSize = (try? c.decode(Bool.self, forKey: .flComboBasedSize)) ?? true
        mirrorAxis = (try? c.decode(MirrorAxis.self, forKey: .mirrorAxis)) ?? .horizontal
        randomSeed = try? c.decodeIfPresent(Int.self, forKey: .randomSeed)
        randomAngleSharpness = (try? c.decode(Double.self, forKey: .randomAngleSharpness)) ?? 7.0
        adInitialScale = (try? c.decode(Double.self, forKey: .adInitialScale)) ?? 3.0
        adStyle = (try? c.decode(ApproachStyle.self, forKey: .adStyle)) ?? .gravity
        mutedStartMuted = (try? c.decode(Bool.self, forKey: .mutedStartMuted)) ?? false
        mutedEnableMetronome = (try? c.decode(Bool.self, forKey: .mutedEnableMetronome)) ?? true
        mutedComboCount = (try? c.decode(Int.self, forKey: .mutedComboCount)) ?? 100
        mutedAffectsHitSounds = (try? c.decode(Bool.self, forKey: .mutedAffectsHitSounds)) ?? true
        windUpInitialRate = (try? c.decode(Double.self, forKey: .windUpInitialRate)) ?? 1.0
        windUpFinalRate = (try? c.decode(Double.self, forKey: .windUpFinalRate)) ?? 1.5
        windDownInitialRate = (try? c.decode(Double.self, forKey: .windDownInitialRate)) ?? 1.0
        windDownFinalRate = (try? c.decode(Double.self, forKey: .windDownFinalRate)) ?? 0.75
    }

    mutating func reset(_ kind: ModKind) {
        switch kind {
        case .customSpeed:
            customSpeedRate = 1.0
        case .difficultyAdjust:
            daCS = nil; daAR = nil; daOD = nil; daHP = nil
        case .hidden:
            hdOnlyFadeApproachCircles = false
        case .flashlight:
            flFollowDelay = 0.12; flSizeMultiplier = 1.0; flComboBasedSize = true
        case .mirror:
            mirrorAxis = .horizontal
        case .random:
            randomSeed = nil; randomAngleSharpness = 7.0
        case .approachDifferent:
            adInitialScale = 3.0; adStyle = .gravity
        case .muted:
            mutedStartMuted = false; mutedEnableMetronome = true; mutedComboCount = 100; mutedAffectsHitSounds = true
        case .windUp:
            windUpInitialRate = 1.0; windUpFinalRate = 1.5
        case .windDown:
            windDownInitialRate = 1.0; windDownFinalRate = 0.75
        default:
            break
        }
    }
}

struct Mods: Codable, Equatable {
    var active: Set<String> = [ModKind.relax.rawValue]
    var settings: ModSettings = ModSettings()

    init(active: Set<String> = [ModKind.relax.rawValue], settings: ModSettings = ModSettings()) {
        self.active = active
        self.settings = settings
    }

    enum CodingKeys: String, CodingKey {
        case active, settings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = (try? c.decode(Set<String>.self, forKey: .active)) ?? []
        settings = (try? c.decode(ModSettings.self, forKey: .settings)) ?? ModSettings()
    }

    func has(_ kind: ModKind) -> Bool { active.contains(kind.rawValue) }

    /// Mods that cannot be combined with the given one (matching osu!droid compatibility rules).
    private func conflicts(_ kind: ModKind) -> [ModKind] {
        switch kind {
        case .easy:
            return [.hardRock]
        case .hardRock:
            return [.easy, .mirror]
        case .mirror:
            return [.hardRock]
        case .doubleTime:
            return [.halfTime, .nightCore]
        case .nightCore:
            return [.halfTime, .doubleTime]
        case .halfTime:
            return [.doubleTime, .nightCore]
        case .windUp:
            return [.windDown]
        case .windDown:
            return [.windUp]
        case .suddenDeath:
            return [.perfect, .noFail, .auto]
        case .perfect:
            return [.suddenDeath, .noFail, .auto]
        case .noFail:
            return [.suddenDeath, .perfect]
        case .relax:
            return [.auto, .autopilot]
        case .autopilot:
            return [.relax, .auto]
        case .auto:
            return [.relax, .autopilot, .suddenDeath, .perfect]
        case .hidden:
            return [.traceable, .approachDifferent, .freezeFrame]
        case .traceable:
            return [.hidden]
        case .approachDifferent:
            return [.hidden, .freezeFrame]
        case .freezeFrame:
            return [.hidden, .approachDifferent]
        case .smallCircle:
            return settings.daCS != nil ? [.difficultyAdjust] : []
        case .difficultyAdjust:
            var list: [ModKind] = []
            if settings.daCS != nil { list.append(.smallCircle) }
            if settings.daCS != nil && settings.daAR != nil && settings.daOD != nil && settings.daHP != nil {
                list += [.easy, .hardRock, .reallyEasy]
            }
            return list
        default:
            return []
        }
    }

    mutating func toggle(_ kind: ModKind) {
        if has(kind) {
            active.remove(kind.rawValue)
        } else {
            active.insert(kind.rawValue)
            conflicts(kind).forEach { active.remove($0.rawValue) }
        }
    }

    mutating func enforceSettingConflicts() {
        if has(.difficultyAdjust) {
            if settings.daCS != nil { active.remove(ModKind.smallCircle.rawValue) }
            if settings.daCS != nil && settings.daAR != nil && settings.daOD != nil && settings.daHP != nil {
                active.remove(ModKind.easy.rawValue)
                active.remove(ModKind.hardRock.rawValue)
                active.remove(ModKind.reallyEasy.rawValue)
            }
        }
        if settings.mutedStartMuted && settings.mutedComboCount < 1 {
            settings.mutedComboCount = 1
        }
    }

    /// Static playback rate before Wind Up / Wind Down ramping (combines DT/NC/HT + Custom Speed).
    var baseRate: Double {
        var r = 1.0
        if has(.doubleTime) || has(.nightCore) { r *= 1.5 }
        else if has(.halfTime) { r *= 0.75 }
        if has(.customSpeed) { r *= max(0.5, min(2.0, settings.customSpeedRate)) }
        return max(0.25, min(3.0, r))
    }

    /// Representative playback rate used for song-select previews and PP calculations.
    var rate: Double {
        if has(.windUp) {
            return max(0.25, min(3.0, baseRate * (settings.windUpInitialRate + settings.windUpFinalRate) * 0.5))
        }
        if has(.windDown) {
            return max(0.25, min(3.0, baseRate * (settings.windDownInitialRate + settings.windDownFinalRate) * 0.5))
        }
        return baseRate
    }

    /// Playback rate at a specific song timestamp (handles Wind Up / Wind Down ramp up to 75% map length).
    func rate(at time: Double, firstTime: Double, lastTime: Double) -> Double {
        let base = baseRate
        let rampInitial: Double
        let rampFinal: Double
        if has(.windUp) {
            rampInitial = settings.windUpInitialRate
            rampFinal = settings.windUpFinalRate
        } else if has(.windDown) {
            rampInitial = settings.windDownInitialRate
            rampFinal = settings.windDownFinalRate
        } else {
            return base
        }
        let finalTime = firstTime + (lastTime - firstTime) * 0.75
        let progress = max(0.0, min(1.0, (time - firstTime) / max(1.0, finalTime - firstTime)))
        let ramp = rampInitial + (rampFinal - rampInitial) * progress
        return max(0.25, min(3.0, base * ramp))
    }

    /// Dynamic BPM min/max range when Wind Up or Wind Down is active.
    func bpmRange(baseBPM: Double) -> (min: Double, max: Double)? {
        if has(.windUp) {
            let a = baseBPM * baseRate * settings.windUpInitialRate
            let b = baseBPM * baseRate * settings.windUpFinalRate
            return (min(a, b), max(a, b))
        }
        if has(.windDown) {
            let a = baseBPM * baseRate * settings.windDownInitialRate
            let b = baseBPM * baseRate * settings.windDownFinalRate
            return (min(a, b), max(a, b))
        }
        return nil
    }

    var isTimeRampActive: Bool { has(.windUp) || has(.windDown) }

    /// Music/hitsound volume factor for ModMuted at the current combo (0 = silent, 1 = full).
    func mutedVolume(at combo: Int) -> Float {
        guard has(.muted) else { return 1.0 }
        let target = max(1.0, Float(settings.mutedComboCount))
        let v = min(1.0, max(0.0, Float(combo) / target))
        return settings.mutedStartMuted ? v : (1.0 - v)
    }

    /// True if active mods are considered Ranked (matching osu!droid; Relax is treated as standard mode in this port).
    var isRanked: Bool {
        for mod in list {
            switch mod {
            case .relax:
                continue
            case .easy, .halfTime, .noFail, .hardRock, .doubleTime, .nightCore,
                 .suddenDeath, .perfect, .precise, .customSpeed:
                continue
            case .hidden:
                if settings.hdOnlyFadeApproachCircles { return false }
            case .flashlight:
                if abs(settings.flFollowDelay - 0.12) > 0.005 ||
                   abs(settings.flSizeMultiplier - 1.0) > 0.005 ||
                   !settings.flComboBasedSize {
                    return false
                }
            default:
                return false
            }
        }
        return true
    }

    var hasActiveCustomizableMod: Bool {
        list.contains(where: \.isCustomizable)
    }

    /// Full osu!droid ScoreMultiplierCalculator formula (keeping RX / AT neutral at 1.0x for this Relax client).
    func scoreMultiplier(baseDifficulty: (cs: Float, ar: Float, od: Float, hp: Float)? = nil) -> Double {
        var m = 1.0
        if has(.easy) { m *= 0.8 }
        if has(.noFail) { m *= 0.5 }
        if has(.reallyEasy) { m *= 0.3 }
        if has(.hardRock) { m *= 1.04 }
        if has(.precise) {
            if let base = baseDifficulty {
                let applied = Difficulty(map: Beatmap.stub(cs: base.cs, ar: base.ar, od: base.od, hp: base.hp), mods: self)
                m *= 1.02 + 0.08 * pow(Double(applied.od) / 10.0, 2.0)
            } else {
                m *= 1.06
            }
        }
        if has(.hidden) {
            m *= settings.hdOnlyFadeApproachCircles ? 1.03 : 1.06
        }
        if has(.traceable) { m *= 1.03 }
        if has(.flashlight) {
            var fl = min(1.2, max(1.02, 1.2 - 0.2 * (settings.flSizeMultiplier - 1.0)))
            if !settings.flComboBasedSize { fl = 1.0 + (fl - 1.0) / 5.0 }
            if has(.freezeFrame) { fl = 1.0 + (fl - 1.0) / 2.0 }
            m *= fl
        }

        // Rate-adjust group (DT / NC / HT / CS)
        let r = baseRate
        if abs(r - 1.0) > 0.001 {
            m *= Self.rateScoreMultiplier(r)
        }

        // Wind Up / Wind Down
        if has(.windUp) || has(.windDown) {
            let a = has(.windUp) ? settings.windUpInitialRate : settings.windDownInitialRate
            let b = has(.windUp) ? settings.windUpFinalRate : settings.windDownFinalRate
            let minM = Self.rateScoreMultiplier(min(a, b))
            let maxM = Self.rateScoreMultiplier(max(a, b))
            m *= 0.8 * minM + 0.2 * maxM
        }

        // Difficulty Adjust
        if has(.difficultyAdjust), let base = baseDifficulty {
            if let csVal = settings.daCS {
                let d = Double(csVal - base.cs)
                m *= d >= 0 ? (1.0 + 0.0075 * pow(d, 1.5)) : (2.0 / (1.0 + exp(-0.5 * d)))
            }
            if let odVal = settings.daOD {
                let d = Double(odVal - base.od)
                m *= d >= 0 ? (1.0 + 0.005 * pow(d, 1.3)) : (2.0 / (1.0 + exp(-0.25 * d)))
            }
        }

        if has(.random) { m *= 0.7 }
        if has(.approachDifferent) { m *= 0.7 }
        if has(.synesthesia) { m *= 0.99 }
        return m
    }

    private static func rateScoreMultiplier(_ speed: Double) -> Double {
        if speed < 1.0 {
            return max(0.1, speed * 1.5 - 0.5)
        }
        return 1.0 + (speed - 1.0) * 0.46
    }

    var multiplier: Double { scoreMultiplier(baseDifficulty: nil) }

    /// Relax logic also drives Autoplay.
    var relaxLike: Bool { has(.relax) || has(.auto) }

    /// Autopilot drives automatic cursor movement while requiring player taps.
    var usesAutoCursor: Bool { has(.auto) || has(.autopilot) }

    var list: [ModKind] { ModKind.allCases.filter(has) }

    /// Extra detail text for a configured mod (shown on mod cards & badges).
    func extraInfo(for kind: ModKind) -> String? {
        switch kind {
        case .customSpeed:
            return String(format: "%.2fx", settings.customSpeedRate)
        case .difficultyAdjust:
            var parts: [String] = []
            if let v = settings.daCS { parts.append(String(format: "CS%.1f", v)) }
            if let v = settings.daAR { parts.append(String(format: "AR%.1f", v)) }
            if let v = settings.daOD { parts.append(String(format: "OD%.1f", v)) }
            if let v = settings.daHP { parts.append(String(format: "HP%.1f", v)) }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        case .hidden:
            return settings.hdOnlyFadeApproachCircles ? L10n.t("仅缩圈", "AC only") : nil
        case .flashlight:
            var parts: [String] = []
            if abs(settings.flFollowDelay - 0.12) > 0.005 {
                parts.append("\(Int((settings.flFollowDelay * 1000).rounded()))ms")
            }
            if abs(settings.flSizeMultiplier - 1.0) > 0.005 {
                parts.append(String(format: "%.1fx", settings.flSizeMultiplier))
            }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        case .mirror:
            return settings.mirrorAxis.shortBadge
        case .random:
            return settings.randomSeed.map { "#\($0)" }
        case .approachDifferent:
            return String(format: "%.1fx %@", settings.adInitialScale, settings.adStyle.rawValue)
        case .muted:
            return settings.mutedStartMuted ? L10n.t("起始静音", "Start 0%") : "\(settings.mutedComboCount)x"
        case .windUp:
            return String(format: "%.2f-%.2fx", settings.windUpInitialRate, settings.windUpFinalRate)
        case .windDown:
            return String(format: "%.2f-%.2fx", settings.windDownInitialRate, settings.windDownFinalRate)
        default:
            return nil
        }
    }

    func displayTag(for kind: ModKind) -> String {
        if let extra = extraInfo(for: kind), !extra.isEmpty {
            return "\(kind.acronym)(\(extra))"
        }
        return kind.acronym
    }

    var summaryText: String {
        list.map { displayTag(for: $0) }.joined(separator: " ")
    }

    // Remembered selection
    static var saved: Mods {
        get {
            guard let data = UserDefaults.standard.data(forKey: "mods"),
                  let mods = try? JSONDecoder().decode(Mods.self, from: data) else { return Mods() }
            return mods
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "mods")
        }
    }
}

// MARK: - Mod Presets (saved locally for the lazer-style Presets column)

struct ModPreset: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var mods: Mods
}

enum ModPresetStore {
    private static let key = "modPresets.v1"

    static func load() -> [ModPreset] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([ModPreset].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [ModPreset]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    @discardableResult
    static func add(name: String, mods: Mods) -> [ModPreset] {
        var list = load()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? (mods.summaryText.isEmpty ? "Preset \(list.count + 1)" : mods.summaryText) : trimmed
        list.insert(ModPreset(name: title, mods: mods), at: 0)
        save(list)
        return list
    }

    @discardableResult
    static func delete(id: String) -> [ModPreset] {
        var list = load()
        list.removeAll { $0.id == id }
        save(list)
        return list
    }
}

// MARK: - Difficulty (aligned with osu!droid EZ / HR / SC / RE / DA rules)

struct Difficulty {
    var cs: Float, ar: Float, od: Float, hp: Float

    init(map: Beatmap, mods: Mods) {
        cs = map.cs; ar = map.ar; od = map.od; hp = map.hp

        if mods.has(.easy) {
            cs *= 0.5; ar *= 0.5; od *= 0.5; hp *= 0.5
        }
        if mods.has(.hardRock) {
            cs = min(10, cs * 1.3)
            ar = min(10, ar * 1.4)
            od = min(10, od * 1.4)
            hp = min(10, hp * 1.4)
        }
        if mods.has(.smallCircle) {
            cs += 4
        }
        if mods.has(.reallyEasy) {
            let da = mods.has(.difficultyAdjust) ? mods.settings : nil
            if da?.daAR == nil {
                if mods.has(.easy) {
                    ar *= 2
                    ar -= 0.5
                }
                ar -= 0.5
                ar -= Float(mods.rate - 1.0)
            }
            if da?.daCS == nil { cs *= 0.5 }
            if da?.daOD == nil { od *= 0.5 }
            if da?.daHP == nil { hp *= 0.5 }
        }
        if mods.has(.difficultyAdjust) {
            if let v = mods.settings.daCS { cs = v }
            if let v = mods.settings.daAR { ar = v }
            if let v = mods.settings.daOD { od = v }
            if let v = mods.settings.daHP { hp = v }
        }
        cs = max(0, min(15, cs))
        ar = max(-5, min(12.5, ar))
        od = max(0, min(11, od))
        hp = max(0, min(11, hp))
    }

    /// Milliseconds an object is visible before its hit time.
    var preempt: Double {
        let a = Double(ar)
        let raw = a < 5 ? 1200 + 600 * (5 - a) / 5 : 1200 - 750 * (a - 5) / 5
        return max(120, raw)
    }
}

// MARK: - Synesthesia Rhythm Coloring

enum ModSynesthesiaPalette {
    static func color(for beatDivisor: Int) -> UIColor {
        switch beatDivisor {
        case 1:  return UIColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1) // #FFFFFF
        case 2:  return UIColor(red: 0.93, green: 0.07, blue: 0.13, alpha: 1) // #ED1121
        case 3:  return UIColor(red: 0.53, green: 0.40, blue: 0.93, alpha: 1) // #8866EE
        case 4:  return UIColor(red: 0.40, green: 0.80, blue: 1.00, alpha: 1) // #66CCFF
        case 6:  return UIColor(red: 0.93, green: 0.67, blue: 0.00, alpha: 1) // #EEAA00
        case 8:  return UIColor(red: 1.00, green: 0.80, blue: 0.13, alpha: 1) // #FFCC22
        case 12: return UIColor(red: 0.80, green: 0.40, blue: 0.00, alpha: 1) // #CC6600
        case 16: return UIColor(red: 0.27, green: 0.07, blue: 0.53, alpha: 1) // #441188
        default: return UIColor(red: 1.00, green: 0.00, blue: 0.00, alpha: 1) // #FF0000
        }
    }
}
