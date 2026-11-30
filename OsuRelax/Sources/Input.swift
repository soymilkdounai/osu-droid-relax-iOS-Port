import UIKit
import SpriteKit

/// Tracks cursors from Apple Pencil and fingers at the same time.
/// Palm rejection (ignore fingers once the Pencil has touched) is optional and off by default.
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

    /// All cursors. Lifted ones keep their last position, which is what Relax uses.
    var all: [Cursor] { Array(cursors.values) }
    var anyDown: Bool { cursors.values.contains { $0.isDown } }

    /// Touch-downs since the last call (for manual tapping when Relax is off).
    func consumeTaps() -> [Tap] {
        defer { pendingTaps.removeAll() }
        return pendingTaps
    }

    func began(_ touches: Set<UITouch>, in node: SKNode) {
        if touches.contains(where: { $0.type == .pencil }) { pencilSeen = true }
        let accepted = touches.filter(accepts)
        if !accepted.isEmpty { cursors = cursors.filter { $0.value.isDown } }
        for touch in accepted {
            let id = ObjectIdentifier(touch)
            let p = touch.location(in: node)
            cursors[id] = Cursor(position: p, isDown: true)
            pendingTaps.append(Tap(position: p, id: id))
        }
    }

    func moved(_ touches: Set<UITouch>, in node: SKNode) {
        for touch in touches where accepts(touch) {
            cursors[ObjectIdentifier(touch)] = Cursor(position: touch.location(in: node), isDown: true)
        }
    }

    func ended(_ touches: Set<UITouch>, in node: SKNode) {
        for touch in touches where accepts(touch) {
            cursors[ObjectIdentifier(touch)] = Cursor(position: touch.location(in: node), isDown: false)
        }
    }

    private func accepts(_ touch: UITouch) -> Bool {
        !(palmRejection && pencilSeen && touch.type != .pencil)
    }
}
