// Synthetic mouse/keyboard events for screenshotting Adrenaline's menu.
// Usage: click move X Y | click left X Y | click right X Y | click esc
// Global display coordinates (points, origin top-left of the main display).
import CoreGraphics
import Foundation

let a = CommandLine.arguments
func post(_ type: CGEventType, _ x: Double, _ y: Double, _ button: CGMouseButton) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: button)?
        .post(tap: .cghidEventTap)
}
switch a.count > 1 ? a[1] : "" {
case "move":
    post(.mouseMoved, Double(a[2])!, Double(a[3])!, .left)
case "left", "right":
    let (x, y) = (Double(a[2])!, Double(a[3])!)
    let right = a[1] == "right"
    post(.mouseMoved, x, y, .left)
    usleep(100_000)
    post(right ? .rightMouseDown : .leftMouseDown, x, y, right ? .right : .left)
    usleep(60_000)
    post(right ? .rightMouseUp : .leftMouseUp, x, y, right ? .right : .left)
case "esc":
    for down in [true, false] {
        CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap)
    }
default:
    FileHandle.standardError.write("usage: click move|left|right X Y | click esc\n".data(using: .utf8)!)
    exit(2)
}
