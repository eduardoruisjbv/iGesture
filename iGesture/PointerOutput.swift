import AppKit
import ApplicationServices

enum SystemSettings {
    @MainActor static func open(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// Envia as ações ao macOS a partir do cursor do iGesture.
/// O macOS tem um ponteiro só, então o do mouse é levado até o círculo no instante da ação e devolvido depois.
@MainActor
final class PointerOutput {
    var trusted: Bool { AXIsProcessTrusted() }
    private(set) var displays = DisplayMap()
    private let overlay = CursorOverlay()
    private var cursor: CGPoint?
    private var pressed: Int?
    private var home: CGPoint?
    private var lastPosted = CGPoint.zero
    private var returnTimer: Timer?
    private var scrollRest = 0.0
    private let natural = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true

    init() { refreshDisplays() }

    /// O pedido coloca o iGesture na lista; em seguida a tela certa dos Ajustes já abre.
    func askForTrust() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        SystemSettings.open("Privacy_Accessibility")
    }

    /// Posição, resolução e tamanho físico de cada monitor, como nos Ajustes do Sistema.
    func refreshDisplays() {
        let screens: [Screen] = NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            let frame = CGDisplayBounds(id)
            let width = CGDisplayScreenSize(id).width
            return Screen(name: screen.localizedName, frame: frame,
                          pointsPerMM: width > 0 ? Double(frame.width / width) : 0,
                          scale: Double(screen.backingScaleFactor))
        }
        displays = DisplayMap(screens: screens)
        if let cursor { self.cursor = displays.clamp(cursor) }
    }

    func setResting(_ resting: Bool) {
        overlay.setLook(pressed != nil ? .pressed : (resting ? .resting : .moving))
    }

    func stop() {
        if let count = pressed, let cursor {
            pressed = nil
            post(.leftMouseUp, at: cursor, count: count)
        }
        pressed = nil
        giveBack()
        overlay.hide()
        scrollRest = 0
    }

    func send(_ event: GestureEvent) -> Bool {
        guard trusted else {
            stop()
            return false
        }
        switch event {
        case .engaged:
            let start = displays.clamp(cursor ?? mouse())
            cursor = start
            overlay.show(at: start)
            return true
        case .disengaged:
            stop()
            return true
        default: break
        }
        guard let at = cursor else { return true }
        switch event {
        case .engaged, .disengaged:
            return true
        case .move(let dx, let dy):
            guard dx.isFinite, dy.isFinite else { return true }
            let speed = displays.speed(at: at)
            let next = displays.clamp(CGPoint(x: at.x + dx * speed, y: at.y + dy * speed))
            cursor = next
            overlay.move(to: next)
            return pressed.map { post(.leftMouseDragged, at: next, count: $0) } ?? true
        case .down(let count):
            borrow(at)
            guard post(.leftMouseDown, at: at, count: count) else { return false }
            pressed = count
            overlay.setLook(.pressed)
            return true
        case .up:
            let count = pressed ?? 1
            pressed = nil
            let sent = post(.leftMouseUp, at: at, count: count)
            overlay.setLook(.moving)
            giveBack(after: 0.25)
            return sent
        case .rightClick:
            borrow(at)
            let sent = post(.rightMouseDown, at: at, count: 1, button: .right)
                && post(.rightMouseUp, at: at, count: 1, button: .right)
            giveBack(after: 0.25)
            return sent
        case .scroll(let handUp):
            scrollRest += natural ? -handUp : handUp
            let pixels = Int32(max(min(scrollRest, 2000), -2000))
            guard pixels != 0 else { return true }
            scrollRest -= Double(pixels)
            borrow(at)
            guard let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                       wheel1: pixels, wheel2: 0, wheel3: 0) else { return false }
            scroll.post(tap: .cghidEventTap)
            giveBack(after: 0.4)
            return true
        }
    }

    private func mouse() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

    private func borrow(_ point: CGPoint) {
        returnTimer?.invalidate()
        returnTimer = nil
        if home == nil { home = mouse() }
        if hypot(lastPosted.x - point.x, lastPosted.y - point.y) > 0.5 || hypot(mouse().x - point.x, mouse().y - point.y) > 2 {
            post(.mouseMoved, at: point, count: 0)
        }
    }

    private func giveBack(after delay: TimeInterval) {
        returnTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.giveBack() }
        }
        returnTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func giveBack() {
        returnTimer?.invalidate()
        returnTimer = nil
        guard let home else { return }
        self.home = nil
        // Se a pessoa pegou o mouse nesse meio tempo, ele já é dela.
        let now = mouse()
        guard hypot(now.x - lastPosted.x, now.y - lastPosted.y) < 4 else { return }
        CGWarpMouseCursorPosition(home)
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    @discardableResult
    private func post(_ type: CGEventType, at point: CGPoint, count: Int, button: CGMouseButton = .left) -> Bool {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                                  mouseButton: button) else { return false }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        event.post(tap: .cghidEventTap)
        lastPosted = point
        return true
    }
}
