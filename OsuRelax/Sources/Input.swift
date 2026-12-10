import UIKit
import SpriteKit

/// Tracks cursors from Apple Pencil and fingers at the same time.
/// Palm rejection (ignore fingers once the Pencil has touched) is optional and off by default.
///
/// Edge keys: when `keyZoneWidth` is set (Relax off), a touch that starts in the strip at the left or right edge of the
/// screen acts like a keyboard key (Z / X in osu!). It never moves the cursor. It taps wherever the other finger last
/// aimed, and while it is held the slider ball counts as held.
final class CursorInput {
    struct Cursor {
        var position: CGPoint
        var isDown: Bool
    }

    struct Tap {
        var position: CGPoint
        var id: ObjectIdentifier
    }

    private(set) var cursors: [ObjectIdentifier: Cursor] = [:]
    private(set) var pencilSeen = false
    private var pendingTaps: [Tap] = []
    var palmRejection = false

    /// Width of each edge strip in scene units; 0 turns edge keys off.
    var keyZoneWidth: CGFloat = 0
    var sceneWidth: CGFloat = 0
    /// Where the aiming finger or Pencil last was (kept after it lifts).
    private(set) var aimPosition: CGPoint?
    private var keyTouches: Set<ObjectIdentifier> = []
    var keyHeld: Bool { !keyTouches.isEmpty }

    /// All cursors. Lifted ones keep their last position, which is what Relax uses.
    var all: [Cursor] { Array(cursors.values) }
    var anyDown: Bool { cursors.values.contains { $0.isDown } }

    /// Touch-downs since the last call (for manual tapping when Relax is off).
    func consumeTaps() -> [Tap] {
        defer { pendingTaps.removeAll() }
        return pendingTaps
    }

    private func isKeyZone(_ p: CGPoint) -> Bool {
        keyZoneWidth > 0 && (p.x <= keyZoneWidth || p.x >= sceneWidth - keyZoneWidth)
    }

    func began(_ touches: Set<UITouch>, in node: SKNode) {
        if touches.contains(where: { $0.type == .pencil }) { pencilSeen = true }
        let accepted = touches.filter(accepts)
        let keys = accepted.filter { isKeyZone($0.location(in: node)) }
        let aims = accepted.subtracting(keys)

        // Aiming touches first, so a key pressed in the same instant uses the fresh aim position.
        if !aims.isEmpty { cursors = cursors.filter { $0.value.isDown } }
        for touch in aims {
            let id = ObjectIdentifier(touch)
            let p = touch.location(in: node)
            cursors[id] = Cursor(position: p, isDown: true)
            aimPosition = p
            pendingTaps.append(Tap(position: p, id: id))
        }
        for touch in keys {
            let id = ObjectIdentifier(touch)
            keyTouches.insert(id)
            if let aim = aimPosition { pendingTaps.append(Tap(position: aim, id: id)) }
        }
    }

    func moved(_ touches: Set<UITouch>, in node: SKNode) {
        for touch in touches where accepts(touch) {
            let id = ObjectIdentifier(touch)
            if keyTouches.contains(id) { continue }
            let p = touch.location(in: node)
            cursors[id] = Cursor(position: p, isDown: true)
            aimPosition = p
        }
    }

    func ended(_ touches: Set<UITouch>, in node: SKNode) {
        for touch in touches where accepts(touch) {
            let id = ObjectIdentifier(touch)
            if keyTouches.remove(id) != nil { continue }
            let p = touch.location(in: node)
            cursors[id] = Cursor(position: p, isDown: false)
            aimPosition = p
        }
    }

    private func accepts(_ touch: UITouch) -> Bool {
        !(palmRejection && pencilSeen && touch.type != .pencil)
    }
}
