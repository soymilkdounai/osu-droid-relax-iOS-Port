import UIKit
import SpriteKit
import AVFoundation

/// Looks images up in: beatmap folder (if enabled), active skin, built-in art.
/// A customised image is sized like the built-in one, so any skin resolution keeps the layout.
enum Assets {
    /// Set while a song is playing and "use beatmap skin" is on.
    static var beatmapFolder: URL? { didSet { if oldValue != beatmapFolder { resetCache() } } }

    private static var textures: [String: SKTexture] = [:]
    private static var sizes: [String: CGSize] = [:]
    private static var missing = Set<String>()

    static func resetCache() {
        textures.removeAll()
        sizes.removeAll()
    }

    private static func bundlePath(_ name: String) -> String? {
        Bundle.main.path(forResource: name, ofType: "png")
    }

    private static func builtInSize(_ name: String) -> CGSize? {
        guard let path = bundlePath(name), let image = UIImage(contentsOfFile: path), let cg = image.cgImage else { return nil }
        return CGSize(width: cg.width, height: cg.height)
    }

    private static func customFile(_ name: String) -> URL? {
        let folders = [beatmapFolder, Skin.activeURL].compactMap { $0 }
        for folder in folders {
            for suffix in ["@2x.png", ".png"] {
                let url = folder.appendingPathComponent(name + suffix)
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }

    static func exists(_ name: String) -> Bool {
        customFile(name) != nil || bundlePath(name) != nil
    }

    static func texture(_ name: String) -> SKTexture {
        if let t = textures[name] { return t }
        var texture = SKTexture()
        var size = builtInSize(name)
        if let url = customFile(name), let image = UIImage(contentsOfFile: url.path), let cg = image.cgImage {
            texture = SKTexture(cgImage: cg)
            let px = CGSize(width: cg.width, height: cg.height)
            if let base = size {
                size = CGSize(width: base.width, height: base.width * px.height / px.width)
            } else {
                let factor: CGFloat = url.lastPathComponent.contains("@2x") ? 2 : 1
                size = CGSize(width: px.width / factor, height: px.height / factor)
            }
        } else if let path = bundlePath(name), let image = UIImage(contentsOfFile: path) {
            texture = SKTexture(image: image)
        }
        textures[name] = texture
        sizes[name] = size ?? .zero
        return texture
    }

    /// Size in scene units of the (possibly customised) image.
    static func size(_ name: String) -> CGSize {
        _ = texture(name)
        return sizes[name] ?? .zero
    }

    static func sprite(_ name: String) -> SKSpriteNode {
        SKSpriteNode(texture: texture(name), size: size(name))
    }

    /// name0, name1, ... while images exist (falls back to the single un-numbered image).
    static func frames(_ prefix: String) -> [SKTexture] {
        var result: [SKTexture] = []
        var i = 0
        while exists("\(prefix)\(i)") { result.append(texture("\(prefix)\(i)")); i += 1 }
        if result.isEmpty, exists(prefix) { result = [texture(prefix)] }
        return result
    }

    /// Digits/symbols for HUD numbers and combo numbers.
    static func glyph(_ c: Character, prefix: String) -> SKSpriteNode? {
        let suffix: String
        switch c {
        case ",": suffix = "comma"
        case ".": suffix = "dot"
        case "%": suffix = "percent"
        case "x": suffix = "x"
        case "0"..."9": suffix = String(c)
        default: return nil
        }
        var name = "\(prefix)-\(suffix)"
        if !exists(name) { name = "\(prefix == Skin.config.hitCirclePrefix ? "default" : "score")-\(suffix)" }
        return sprite(name)
    }

    /// A row of glyph sprites, centred (or left/right aligned) around x = 0.
    static func number(_ text: String, prefix: String, scale: CGFloat = 1, align: SKLabelHorizontalAlignmentMode = .center,
                       overlap: CGFloat = 0) -> SKNode {
        let node = SKNode()
        var x: CGFloat = 0
        for c in text {
            guard let g = glyph(c, prefix: prefix) else { continue }
            g.setScale(scale)
            g.position.x = x + g.size.width * scale / 2
            x += g.size.width * scale - overlap * scale
            node.addChild(g)
        }
        let total = x + overlap * scale
        let shift: CGFloat = align == .left ? 0 : align == .right ? -total : -total / 2
        node.children.forEach { $0.position.x += shift }
        return node
    }
}
