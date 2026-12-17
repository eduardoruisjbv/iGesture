import ApplicationServices
import Dispatch

@MainActor
final class PointerOutput {
    var trusted: Bool { AXIsProcessTrusted() }
    private var anchor: CGPoint?
    private var pendingUp: CGEvent?

    func stop() {
        anchor = nil
        pendingUp?.timestamp = DispatchTime.now().uptimeNanoseconds
        pendingUp?.post(tap: .cghidEventTap)
        pendingUp = nil
    }

    func send(_ gesture: Gesture, at point: CGPoint) -> Bool {
        guard trusted, point.x.isFinite, point.y.isFinite else {
            stop()
            return false
        }
        let bounds = CGDisplayBounds(CGMainDisplayID())
        let position = CGPoint(
            x: min(max(point.x * bounds.width, 0), bounds.width - 1),
            y: min(max(point.y * bounds.height, 0), bounds.height - 1)
        )
        func mouse(_ type: CGEventType, _ location: CGPoint, _ button: CGMouseButton = .left) -> CGEvent? {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: button)
        }

        if gesture != .drag && pendingUp != nil { stop() }
        switch gesture {
        case .pinch:
            if anchor == nil { anchor = position }
            return true
        case .drag:
            guard let drag = mouse(.leftMouseDragged, position) else {
                stop()
                return false
            }
            if pendingUp == nil {
                // Reserve the release before pressing, even if a later allocation fails.
                guard let down = mouse(.leftMouseDown, anchor ?? position),
                      let up = mouse(.leftMouseUp, position) else { return false }
                pendingUp = up
                down.post(tap: .cghidEventTap)
            }
            pendingUp?.location = position
            drag.post(tap: .cghidEventTap)
        case .release:
            break
        case .move:
            guard let move = mouse(.mouseMoved, position) else { return false }
            move.post(tap: .cghidEventTap)
        case .click, .rightClick:
            let right = gesture == .rightClick
            let button: CGMouseButton = right ? .right : .left
            guard let down = mouse(right ? .rightMouseDown : .leftMouseDown, position, button),
                  let up = mouse(right ? .rightMouseUp : .leftMouseUp, position, button) else { return false }
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        case .scroll(let pixels):
            if pixels != 0 {
                guard let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                           wheel1: pixels, wheel2: 0, wheel3: 0) else { return false }
                scroll.location = position
                scroll.post(tap: .cghidEventTap)
            }
        }
        anchor = nil
        return true
    }
}
