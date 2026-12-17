import AppKit
import ApplicationServices

/// Envia eventos ao macOS. O movimento é relativo e atravessa todos os monitores.
@MainActor
final class PointerOutput {
    var trusted: Bool { AXIsProcessTrusted() }
    private var cursor: CGPoint?
    private var pressed: Int?
    private var scrollRest = 0.0
    private let natural = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true

    func askForTrust() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func stop() {
        if let count = pressed {
            pressed = nil
            post(.leftMouseUp, at: position(), count: count)
        }
        cursor = nil
        scrollRest = 0
    }

    func send(_ event: GestureEvent) -> Bool {
        guard trusted else {
            stop()
            return false
        }
        switch event {
        case .engaged, .disengaged:
            return true
        case .move(let dx, let dy):
            guard dx.isFinite, dy.isFinite else { return true }
            let from = position()
            let next = clamp(CGPoint(x: from.x + dx, y: from.y + dy), from: from)
            cursor = next
            return post(pressed == nil ? .mouseMoved : .leftMouseDragged, at: next, count: pressed ?? 0)
        case .down(let count):
            guard post(.leftMouseDown, at: position(), count: count) else { return false }
            pressed = count
            return true
        case .up:
            let count = pressed ?? 1
            pressed = nil
            return post(.leftMouseUp, at: position(), count: count)
        case .rightClick:
            let at = position()
            return post(.rightMouseDown, at: at, count: 1, button: .right)
                && post(.rightMouseUp, at: at, count: 1, button: .right)
        case .scroll(let handUp):
            scrollRest += natural ? -handUp : handUp
            let pixels = Int32(max(min(scrollRest, 2000), -2000))
            guard pixels != 0 else { return true }
            scrollRest -= Double(pixels)
            guard let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                       wheel1: pixels, wheel2: 0, wheel3: 0) else { return false }
            scroll.post(tap: .cghidEventTap)
            return true
        }
    }

    /// Mantém a fração de ponto entre quadros, mas respeita o mouse físico se ele mexer.
    private func position() -> CGPoint {
        guard let real = CGEvent(source: nil)?.location else { return cursor ?? .zero }
        if let cursor, hypot(cursor.x - real.x, cursor.y - real.y) < 3 { return cursor }
        return real
    }

    private func clamp(_ point: CGPoint, from: CGPoint) -> CGPoint {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return from }
        let screens = ids.prefix(Int(count)).map { CGDisplayBounds($0) }
        if screens.contains(where: { $0.contains(point) }) { return point }
        guard let screen = screens.first(where: { $0.contains(from) }) ?? screens.first else { return from }
        return CGPoint(x: min(max(point.x, screen.minX), screen.maxX - 1),
                       y: min(max(point.y, screen.minY), screen.maxY - 1))
    }

    @discardableResult
    private func post(_ type: CGEventType, at point: CGPoint, count: Int, button: CGMouseButton = .left) -> Bool {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                                  mouseButton: button) else { return false }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        event.post(tap: .cghidEventTap)
        return true
    }
}
