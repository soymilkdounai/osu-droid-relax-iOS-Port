import UIKit
import SpriteKit

/// Tracks cursors from Apple Pencil and fingers.
/// Once a Pencil touches the screen, finger touches are ignored (palm rejection).
final class CursorInput {
    struct Cursor {
        var position: CGPoint
        var isDown: Bool
    }
    private(set) var cursors: [ObjectIdentifier: Cursor] = [:]
    private(set) var pencilSeen = false

    /// All cursors. Lifted ones keep their last position, as relax does on Android.
    var all: [Cursor] { Array(cursors.values) }

    func began(_ touches: Set<UITouch>, in node: SKNode) {
        if !pencilSeen, touches.contains(where: { $0.type == .pencil }) {
            pencilSeen = true
            cursors.removeAll()
        }
        // Drop stale lifted cursors so an old position cannot hit new notes.
        if touches.contains(where: accepts) { cursors = cursors.filter { $0.value.isDown } }
        update(touches, in: node, down: true)
    }

    func update(_ touches: Set<UITouch>, in node: SKNode, down: Bool) {
        for touch in touches where accepts(touch) {
            cursors[ObjectIdentifier(touch)] = Cursor(position: touch.location(in: node), isDown: down)
        }
    }

    private func accepts(_ touch: UITouch) -> Bool { !pencilSeen || touch.type == .pencil }
}
