import Foundation
import AVFoundation

/// iOS cannot play Ogg Vorbis, so .ogg files are decoded once (stb_vorbis) into cached WAV files.
enum AudioLoader {
    private static let native: Set<String> = ["mp3", "wav", "m4a", "aac", "caf", "aif", "aiff"]

    static var cacheFolder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AudioCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func clearCache() { try? FileManager.default.removeItem(at: cacheFolder) }

    /// FNV-1a: stable between launches, unlike Hasher.
    private static func hash(_ text: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    static func playableURLSync(_ url: URL) -> URL? {
        let ext = url.pathExtension.lowercased()
        if native.contains(ext) { return url }
        guard ext == "ogg" else { return url }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let stamp = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let target = cacheFolder.appendingPathComponent("\(hash("\(url.path)|\(size)|\(stamp)")).wav")
        if FileManager.default.fileExists(atPath: target.path) { return target }
        return decode(url, to: target) ? target : nil
    }

    static func playable(_ url: URL) async -> URL? {
        await Task.detached(priority: .userInitiated) { playableURLSync(url) }.value
    }

    /// Nightcore is faster AND higher. AVAudioPlayer's own `rate` keeps the pitch, so the song is copied once into a WAV
    /// that claims a sample rate `factor` times higher (cached). Played at normal rate it sounds sped up with raised pitch.
    static func nightcore(_ source: URL, factor: Double) async -> URL? {
        await Task.detached(priority: .userInitiated) { nightcoreSync(source, factor: factor) }.value
    }

    static func nightcoreSync(_ source: URL, factor: Double) -> URL? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: source.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let stamp = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let name = "nc-\(hash("\(source.path)|\(size)|\(stamp)|\(factor)"))"
        let target = cacheFolder.appendingPathComponent("\(name).wav")
        if FileManager.default.fileExists(atPath: target.path) { return target }
        let temporary = cacheFolder.appendingPathComponent("\(name)-part.wav")
        try? FileManager.default.removeItem(at: temporary)
        guard writeRelabelled(source, to: temporary, factor: factor) else {
            try? FileManager.default.removeItem(at: temporary)
            return nil
        }
        try? FileManager.default.removeItem(at: target)
        return (try? FileManager.default.moveItem(at: temporary, to: target)) != nil ? target : nil
    }

    private static func writeRelabelled(_ source: URL, to target: URL, factor: Double) -> Bool {
        guard let input = try? AVAudioFile(forReading: source) else { return false }
        let format = input.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate * factor,
            AVNumberOfChannelsKey: Int(format.channelCount),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        guard let output = try? AVAudioFile(forWriting: target, settings: settings,
                                            commonFormat: .pcmFormatFloat32, interleaved: false) else { return false }
        let chunk: AVAudioFrameCount = 32768
        guard let inBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk),
              let outBuffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: chunk) else { return false }
        let channels = Int(format.channelCount)
        while input.framePosition < input.length {
            do { try input.read(into: inBuffer, frameCount: chunk) } catch { return false }
            let frames = inBuffer.frameLength
            if frames == 0 { break }
            guard let from = inBuffer.floatChannelData, let to = outBuffer.floatChannelData else { return false }
            for channel in 0..<channels { memcpy(to[channel], from[channel], Int(frames) * MemoryLayout<Float>.size) }
            outBuffer.frameLength = frames
            do { try output.write(from: outBuffer) } catch { return false }
        }
        return true
    }

    private static func decode(_ source: URL, to target: URL) -> Bool {
        var channels: Int32 = 0, rate: Int32 = 0
        var samples: UnsafeMutablePointer<Int16>?
        let count = Int(stb_vorbis_decode_filename(source.path, &channels, &rate, &samples))
        guard count > 0, let samples, channels > 0 else { return false }
        defer { free(samples) }

        let bytes = count * Int(channels) * 2
        var header = Data()
        func put32(_ v: UInt32) { var x = v.littleEndian; header.append(Data(bytes: &x, count: 4)) }
        func put16(_ v: UInt16) { var x = v.littleEndian; header.append(Data(bytes: &x, count: 2)) }
        header.append(contentsOf: Array("RIFF".utf8)); put32(UInt32(36 + bytes))
        header.append(contentsOf: Array("WAVEfmt ".utf8)); put32(16); put16(1); put16(UInt16(channels))
        put32(UInt32(rate)); put32(UInt32(Int(rate) * Int(channels) * 2)); put16(UInt16(Int(channels) * 2)); put16(16)
        header.append(contentsOf: Array("data".utf8)); put32(UInt32(bytes))

        let temporary = target.appendingPathExtension("part")
        FileManager.default.createFile(atPath: temporary.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: temporary) else { return false }
        handle.write(header)
        handle.write(Data(bytesNoCopy: samples, count: bytes, deallocator: .none))
        try? handle.close()
        try? FileManager.default.removeItem(at: target)
        return (try? FileManager.default.moveItem(at: temporary, to: target)) != nil
    }
}
