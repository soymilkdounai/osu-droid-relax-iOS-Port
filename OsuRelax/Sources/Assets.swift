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
    private static var customCache: [String: URL?] = [:]
    private static var bundleCache: [String: Bool] = [:]

    static func resetCache() {
        textures.removeAll()
        sizes.removeAll()
        customCache.removeAll()
        bundleCache.removeAll()
    }

    private static func bundlePath(_ name: String) -> String? {
        Bundle.main.path(forResource: name, ofType: "png")
    }

    private static func builtInSize(_ name: String) -> CGSize? {
        guard let path = bundlePath(name), let image = UIImage(contentsOfFile: path), let cg = image.cgImage else { return nil }
        return CGSize(width: cg.width, height: cg.height)
    }

    private static func customFile(_ name: String) -> URL? {
        if let cached = customCache[name] { return cached }
        let found = lookupCustom(name)
        customCache[name] = .some(found)
        return found
    }

    private static func lookupCustom(_ name: String) -> URL? {
        let folders = [beatmapFolder, Skin.activeURL].compactMap { $0 }
        for folder in folders {
            if let url = Skin.find(name, extensions: ["@2x.png", ".png", "@2x.jpg", ".jpg"], in: folder) { return url }
        }
        return nil
    }

    static func exists(_ name: String) -> Bool {
        customFile(name) != nil || inBundle(name)
    }

    private static func inBundle(_ name: String) -> Bool {
        if let known = bundleCache[name] { return known }
        let found = bundlePath(name) != nil
        bundleCache[name] = found
        return found
    }

    /// True when the skin (or beatmap) provides this image itself.
    static func hasCustom(_ name: String) -> Bool { customFile(name) != nil }

    /// Size the image really has (an @2x image counts half), used for HUD pieces that skins resize.
    static func nativeSize(_ name: String) -> CGSize {
        if let url = customFile(name), let image = UIImage(contentsOfFile: url.path), let cg = image.cgImage {
            let f: CGFloat = url.lastPathComponent.contains("@2x") ? 2 : 1
            return CGSize(width: CGFloat(cg.width) / f, height: CGFloat(cg.height) / f)
        }
        return size(name)
    }

    static func nativeSprite(_ name: String) -> SKSpriteNode {
        SKSpriteNode(texture: texture(name), size: nativeSize(name))
    }

    /// Names of an animation's frames, preferring the skin: name0, name1, ..., then a single name.
    static func frameNames(_ prefix: String, separator: String = "") -> [String] {
        for custom in [true, false] {
            func has(_ n: String) -> Bool { custom ? hasCustom(n) : inBundle(n) }
            var names: [String] = []
            var i = 0
            while has("\(prefix)\(separator)\(i)") { names.append("\(prefix)\(separator)\(i)"); i += 1 }
            if names.isEmpty, has(prefix) { names = [prefix] }
            if !names.isEmpty { return names }
        }
        return []
    }

    static func texture(_ name: String) -> SKTexture {
        if let t = textures[name] { return t }
        var texture = SKTexture()
        var size = builtInSize(name)
        if let url = customFile(name), let image = UIImage(contentsOfFile: url.path), let cg = image.cgImage {
            texture = SKTexture(cgImage: normalized(cg))
            let px = CGSize(width: cg.width, height: cg.height)
            let factor: CGFloat = url.lastPathComponent.contains("@2x") ? 2 : 1
            if Settings.shared.string("skinScaling") == "resolution" {
                // Resolution based: the image's own pixel size counts (an @2x image counts half), like osu! stable.
                size = CGSize(width: px.width / factor, height: px.height / factor)
            } else if let base = size {
                // Aspect based: keep the built-in width so any skin resolution gives the same layout.
                size = CGSize(width: base.width, height: base.width * px.height / px.width)
            } else {
                size = CGSize(width: px.width / factor, height: px.height / factor)
            }
        } else if let path = bundlePath(name), let image = UIImage(contentsOfFile: path) {
            texture = SKTexture(image: image)
        }
        textures[name] = texture
        sizes[name] = size ?? .zero
        return texture
    }

    /// Redraws any skin image as plain 8-bit RGBA (capped at 2048 px), so odd PNG formats cannot render blank.
    private static func normalized(_ cg: CGImage) -> CGImage {
        let maxSide: CGFloat = 2048
        let f = min(1, maxSide / CGFloat(max(cg.width, cg.height)))
        let w = max(1, Int(CGFloat(cg.width) * f)), h = max(1, Int(CGFloat(cg.height) * f))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return cg }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? cg
    }

    /// Size in scene units of the (possibly customised) image.
    static func size(_ name: String) -> CGSize {
        _ = texture(name)
        return sizes[name] ?? .zero
    }

    /// A skin image stretched to cover the whole screen (aspect kept, centred, edges cropped). Nil unless the skin has it.
    static func fullscreen(_ name: String, in screen: CGSize) -> SKSpriteNode? {
        guard hasCustom(name) else { return nil }
        let node = SKSpriteNode(texture: texture(name))
        let source = node.texture?.size() ?? .zero
        guard source.width > 0, source.height > 0 else { return nil }
        let s = max(screen.width / source.width, screen.height / source.height)
        node.size = CGSize(width: source.width * s, height: source.height * s)
        node.position = CGPoint(x: screen.width / 2, y: screen.height / 2)
        return node
    }

    static func sprite(_ name: String) -> SKSpriteNode {
        SKSpriteNode(texture: texture(name), size: size(name))
    }

    /// Frames of an animation (skin first).
    static func frames(_ prefix: String) -> [SKTexture] { frameNames(prefix).map(texture) }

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
