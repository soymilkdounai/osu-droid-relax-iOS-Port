import Foundation
import Compression

enum Library {
    static var songs: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Songs", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func beatmaps() -> [URL] {
        let all = FileManager.default.enumerator(at: songs, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return all.filter { $0.pathExtension.lowercased() == "osu" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func importArchive(_ archive: URL) throws {
        let folder = songs.appendingPathComponent(archive.deletingPathExtension().lastPathComponent, isDirectory: true)
        try Zip.extract(archive, to: folder)
    }
}

/// Minimal ZIP reader (stored and deflate entries, no ZIP64 or encryption).
enum Zip {
    struct Failure: LocalizedError {
        let errorDescription: String? = "The archive is damaged or uses an unsupported ZIP feature."
    }

    private static let maxEntrySize = 300 * 1024 * 1024

    static func extract(_ archive: URL, to folder: URL) throws {
        let data = [UInt8](try Data(contentsOf: archive))
        func u16(_ o: Int) throws -> Int {
            guard o >= 0, o + 2 <= data.count else { throw Failure() }
            return Int(data[o]) | Int(data[o + 1]) << 8
        }
        func u32(_ o: Int) throws -> Int { try u16(o) | u16(o + 2) << 16 }

        guard data.count >= 22 else { throw Failure() }
        var end = data.count - 22
        while end >= 0, try u32(end) != 0x06054b50 { end -= 1 }
        guard end >= 0 else { throw Failure() }

        let count = try u16(end + 10)
        var offset = try u32(end + 16)
        let root = folder.standardizedFileURL.path + "/"

        for _ in 0..<count {
            guard try u32(offset) == 0x02014b50 else { throw Failure() }
            let method = try u16(offset + 10)
            let packed = try u32(offset + 20), size = try u32(offset + 24)
            let nameLength = try u16(offset + 28)
            let skip = try nameLength + u16(offset + 30) + u16(offset + 32)
            let local = try u32(offset + 42)
            guard offset + 46 + nameLength <= data.count else { throw Failure() }
            let nameBytes = data[(offset + 46)..<(offset + 46 + nameLength)]
            let name = String(bytes: nameBytes, encoding: .utf8)
                ?? String(bytes: nameBytes, encoding: .isoLatin1) ?? ""
            offset += 46 + skip
            if name.isEmpty || name.hasSuffix("/") { continue }

            // Reject entries that would escape the destination folder.
            let target = folder.appendingPathComponent(name).standardizedFileURL
            guard target.path.hasPrefix(root), size <= maxEntrySize else { throw Failure() }

            let start = try local + 30 + u16(local + 26) + u16(local + 28)
            guard start + packed <= data.count else { throw Failure() }
            let input = Array(data[start..<(start + packed)])
            let output: [UInt8]
            if method == 0 {
                output = input
            } else if method == 8 {
                var buffer = [UInt8](repeating: 0, count: size)
                let written = size == 0 ? 0 : compression_decode_buffer(&buffer, size, input, input.count, nil, COMPRESSION_ZLIB)
                guard written == size else { throw Failure() }
                output = buffer
            } else {
                throw Failure()
            }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(output).write(to: target)
        }
    }
}
