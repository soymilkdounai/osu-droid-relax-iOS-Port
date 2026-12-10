import UIKit
import AVFoundation

/// Low-latency hit sounds backed by AVAudioEngine + pre-decoded RAM PCM buffers,
/// avoiding main-thread stalls from AVAudioPlayer during dense circles and streams.
/// Lookup order: beatmap folder (if enabled), active skin, built-in.
final class Sounds {
    static let shared = Sounds()
    var beatmapFolder: URL? { didSet { if oldValue != beatmapFolder { reset() } } }

    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    private let voiceCount = 16
    private var voices: [AVAudioPlayerNode] = []
    private var nextVoice = 0
    private let loopVoice = AVAudioPlayerNode()

    private var buffers: [String: AVAudioPCMBuffer?] = [:]
    private var fallbackPlayers: [String: AVAudioPlayer] = [:]
    private var urls: [String: URL?] = [:]
    private var loopPlayer: AVAudioPlayer?
    private var loopName = ""
    private var loopUsingEngine = false
    private var configObserver: NSObjectProtocol?

    private init() {
        for _ in 0..<voiceCount {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            voices.append(node)
        }
        engine.attach(loopVoice)
        engine.connect(loopVoice, to: engine.mainMixerNode, format: format)
        engine.prepare()

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.voices.forEach { $0.stop() }
            self.loopVoice.stop()
            if self.loopUsingEngine {
                self.loopName = ""
                self.loopUsingEngine = false
            }
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    func reset() {
        stopLoop()
        voices.forEach { $0.stop() }
        buffers.removeAll()
        fallbackPlayers.removeAll()
        urls.removeAll()
    }

    private func ensureEngineRunning() -> Bool {
        if engine.isRunning { return true }
        do {
            try engine.start()
            return true
        } catch {
            return false
        }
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
        urls[name] = .some(found)
        return found
    }

    func has(_ name: String) -> Bool { url(for: name) != nil }

    func preload(_ names: [String]) {
        _ = ensureEngineRunning()
        for name in names {
            _ = buffer(for: name)
        }
    }

    /// Plays `name`, or `fallback` when the first is not available (e.g. numbered sample variants).
    func play(_ name: String, fallback: String? = nil, volume: Float = 1) {
        let finalVolume = volume * Settings.shared.soundVolume
        guard finalVolume > 0.0001 else { return }
        let chosen = has(name) ? name : (fallback ?? name)
        if let buf = buffer(for: chosen), ensureEngineRunning() {
            let node = voices[nextVoice]
            nextVoice = (nextVoice + 1) % voiceCount
            node.volume = finalVolume
            node.scheduleBuffer(buf, at: nil, options: .interrupts, completionHandler: nil)
            if !node.isPlaying { node.play() }
            return
        }
        guard let player = fallbackPlayer(for: chosen) else { return }
        player.currentTime = 0
        player.volume = finalVolume
        player.play()
    }

    func startLoop(_ name: String, volume: Float = 1) {
        let finalVolume = volume * Settings.shared.soundVolume
        if loopName == name {
            if loopUsingEngine {
                loopVoice.volume = finalVolume
                if !loopVoice.isPlaying && ensureEngineRunning() { loopVoice.play() }
                return
            } else if loopPlayer?.isPlaying == true {
                loopPlayer?.volume = finalVolume
                return
            }
        }
        stopLoop()
        guard finalVolume > 0.0001 else { return }
        if let buf = buffer(for: name), ensureEngineRunning() {
            loopVoice.volume = finalVolume
            loopVoice.scheduleBuffer(buf, at: nil, options: .loops, completionHandler: nil)
            loopVoice.play()
            loopName = name
            loopUsingEngine = true
            return
        }
        guard let player = fallbackPlayer(for: name) else { return }
        player.numberOfLoops = -1
        player.currentTime = 0
        player.volume = finalVolume
        player.play()
        loopPlayer = player
        loopName = name
        loopUsingEngine = false
    }

    func stopLoop() {
        if loopUsingEngine {
            loopVoice.stop()
        }
        loopPlayer?.stop()
        loopPlayer = nil
        loopName = ""
        loopUsingEngine = false
    }

    private func buffer(for name: String) -> AVAudioPCMBuffer? {
        if let cached = buffers[name] { return cached }
        guard let fileURL = url(for: name) else {
            buffers[name] = .some(nil)
            return nil
        }
        let decoded = loadBuffer(for: fileURL)
        buffers[name] = .some(decoded)
        return decoded
    }

    private func loadBuffer(for url: URL) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let srcFormat = file.processingFormat
        let srcLength = file.length
        guard srcLength > 0 else { return nil }
        // Keep RAM buffers for short effects (<= 15s); longer audio falls back to AVAudioPlayer.
        let duration = Double(srcLength) / max(1, srcFormat.sampleRate)
        guard duration <= 15.0 else { return nil }
        let frameCount = AVAudioFrameCount(srcLength)
        guard let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frameCount) else { return nil }
        do {
            try file.read(into: srcBuffer)
        } catch {
            return nil
        }
        guard srcBuffer.frameLength > 0 else { return nil }

        if srcFormat.sampleRate == format.sampleRate &&
           srcFormat.channelCount == format.channelCount &&
           srcFormat.commonFormat == format.commonFormat &&
           srcFormat.isInterleaved == format.isInterleaved {
            return srcBuffer
        }

        guard let converter = AVAudioConverter(from: srcFormat, to: format) else { return nil }
        let ratio = format.sampleRate / max(1, srcFormat.sampleRate)
        let outCapacity = max(1, AVAudioFrameCount(ceil(Double(srcBuffer.frameLength) * ratio)) + 64)
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outCapacity) else { return nil }
        var consumed = false
        var convError: NSError?
        let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
            if consumed {
                outStatus.pointee = .endOfStream
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return srcBuffer
        }
        guard status != .error, convError == nil, outBuffer.frameLength > 0 else { return nil }
        return outBuffer
    }

    private func fallbackPlayer(for name: String) -> AVAudioPlayer? {
        if let p = fallbackPlayers[name] { return p }
        guard let fileURL = url(for: name), let player = try? AVAudioPlayer(contentsOf: fileURL) else { return nil }
        player.prepareToPlay()
        fallbackPlayers[name] = player
        return player
    }
}
