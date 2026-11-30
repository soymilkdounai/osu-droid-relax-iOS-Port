import UIKit

/// Used by the CI screenshot job: `-demo menu|select|play` creates a tiny built-in beatmap and jumps to that screen.
enum DemoMode {
    static var mode: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demo"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func start(_ mode: String) {
        let folder = Library.songs.appendingPathComponent("0 Demo - Demo", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let osuURL = folder.appendingPathComponent("demo.osu")
        try? osu.write(to: osuURL, atomically: true, encoding: .utf8)
        try? silentWav(seconds: 30).write(to: folder.appendingPathComponent("demo.wav"))
        Library.markChanged()
        switch mode {
        case "select":
            Library.reload { Router.shared.showSongSelect() }
        case "play":
            if let map = try? Beatmap.load(osuURL) { Router.shared.play(map: map, mods: Mods()) }
        default:
            Library.reload { Router.shared.showMenu(intro: false) }
        }
    }

    private static func silentWav(seconds: Int) -> Data {
        let rate = 44100, samples = rate * seconds, bytes = samples * 2
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(36 + bytes)
        d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(bytes)
        d.append(Data(count: bytes))
        return d
    }

    private static let osu = """
    osu file format v14

    [General]
    AudioFilename: demo.wav
    PreviewTime: 0
    Mode: 0

    [Metadata]
    Title:Demo Song
    Artist:Demo
    Creator:CI
    Version:Screenshot
    BeatmapID:0
    BeatmapSetID:0

    [Difficulty]
    HPDrainRate:5
    CircleSize:4
    OverallDifficulty:7
    ApproachRate:8
    SliderMultiplier:1.4
    SliderTickRate:1

    [TimingPoints]
    0,500,4,2,0,60,1,0

    [HitObjects]
    64,64,2000,5,0
    448,64,2500,1,0
    448,320,3000,1,0
    64,320,3500,1,0
    256,192,4000,5,0
    300,192,4250,1,0
    100,100,4750,2,0,L|412|100,1,280
    256,300,6000,5,0
    420,120,6500,1,0
    90,250,7000,1,0
    256,192,8000,12,0,10000
    """
}
