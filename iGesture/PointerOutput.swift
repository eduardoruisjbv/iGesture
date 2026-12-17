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
    /// Como o arrasto em andamento anda: livre, preso à linha de texto ou ao eixo do slider.
    private enum Rail { case free, line(LineLock), row(Double), column(Double) }

    var trusted: Bool { AXIsProcessTrusted() }
    private(set) var displays = DisplayMap()
    var magnet = true { didSet { if !magnet { release() } } }
    private let overlay = CursorOverlay()
    private let finder = TargetFinder()
    private var target: Target?
    private var asked = CGPoint(x: -1000, y: -1000)
    private var moved: TimeInterval = 0
    private var rail = Rail.free
    /// Posição sem trilho. O cursor visível é esta, corrigida pelo trilho.
    private var free = CGPoint.zero
    private var cursor: CGPoint?
    private var pressed: Int?
    private var dragging = false
    private var home: CGPoint?
    private var lastPosted = CGPoint.zero
    private var returnTimer: Timer?
    private var scrollRest = 0.0
    private var zoomRest = 0.0
    private let natural = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true

    init() {
        refreshDisplays()
        overlay.onFrame = { [weak self] point in
            guard let self, let count = self.pressed, self.dragging else { return }
            self.post(.leftMouseDragged, at: self.displays.clamp(point), count: count)
        }
    }

    /// Fim de uma leitura da câmera: a tela recebe a posição atual, tenha mudado ou não.
    func tick(at time: Double, interval: Double) {
        if let cursor { overlay.move(to: cursor, at: time, interval: interval) }
    }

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

    // MARK: Magnetismo

    private func release() {
        guard target != nil else { return }
        target = nil
        overlay.setTarget(nil)
    }

    private func forget() {
        release()
        asked = CGPoint(x: -1000, y: -1000)
    }

    /// Encaixa quando o cursor desacelera sobre um elemento. Solta quando ele sai com folga.
    private func seekTarget(from old: CGPoint, to point: CGPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        let speed = Double(hypot(point.x - old.x, point.y - old.y)) / max(now - moved, 1.0 / 60)
        moved = now
        if let target {
            // No texto não há folga: o próximo elemento assume assim que o cursor chega nele.
            var slack = CGSize(width: 10, height: 8)
            if case .text = target { slack = .zero }
            if !target.frame.insetBy(dx: -slack.width, dy: -slack.height).contains(point) { release() }
        }
        var searching = target == nil
        if case .text? = target { searching = true }
        guard magnet, pressed == nil, searching, speed < 500, hypot(point.x - asked.x, point.y - asked.y) > 5 else { return }
        asked = point
        finder.find(at: point) { [weak self] found in
            guard let self, self.magnet, self.pressed == nil, let cursor = self.cursor else { return }
            guard let found, found.frame.insetBy(dx: -6, dy: -5).contains(cursor) else { return self.release() }
            self.target = found
            self.overlay.setTarget(found)
        }
    }

    /// Onde o clique cai: dentro do elemento encaixado, mesmo que o cursor esteja na borda.
    private func aim(_ point: CGPoint) -> CGPoint {
        guard let target else { return point }
        if case .text = target { return point }
        let f = target.frame
        let inner = f.insetBy(dx: min(3, f.width / 4), dy: min(3, f.height / 4))
        return CGPoint(x: min(max(point.x, inner.minX), inner.maxX), y: min(max(point.y, inner.minY), inner.maxY))
    }

    /// Texto seleciona em linha reta, e sliders só andam no próprio eixo.
    private func railFor(_ spot: CGPoint) -> Rail {
        guard magnet else { return .free }
        switch target {
        case .text(_, let line): return .line(LineLock(y: Double(spot.y), height: line))
        case .slider(_, vertical: false): return .row(Double(spot.y))
        case .slider(_, vertical: true): return .column(Double(spot.x))
        default: return .free
        }
    }

    private func onRail(_ point: CGPoint) -> CGPoint {
        switch rail {
        case .free: return point
        case .row(let y): return CGPoint(x: point.x, y: y)
        case .column(let x): return CGPoint(x: x, y: point.y)
        case .line(var lock):
            let y = lock.y(for: Double(point.y))
            rail = .line(lock)
            return CGPoint(x: point.x, y: y)
        }
    }

    // MARK: Ações

    func stop() {
        release()
        if let count = pressed, let cursor {
            pressed = nil
            post(.leftMouseUp, at: cursor, count: count)
        }
        pressed = nil
        rail = .free
        giveBack()
        overlay.hide()
        scrollRest = 0
        zoomRest = 0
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
        case .showDesktop:
            forget()
            Self.showDesktop()
            return true
        case .zoom(let amount):
            return zoom(amount)
        case .siri:
            Self.callSiri()
            return true
        default: break
        }
        guard let at = cursor else { return true }
        switch event {
        case .engaged, .disengaged, .showDesktop, .zoom, .siri:
            return true
        case .move(let dx, let dy):
            guard dx.isFinite, dy.isFinite else { return true }
            // Sobre um elemento o cursor anda mais devagar, e fica mais fácil acertar.
            var grip = 1.0
            if pressed == nil, let target { if case .text = target { grip = 0.8 } else { grip = 0.6 } }
            let speed = displays.speed(at: at) * grip
            let from = pressed == nil ? at : free
            free = displays.clamp(CGPoint(x: from.x + dx * speed, y: from.y + dy * speed))
            let next = pressed == nil ? free : displays.clamp(onRail(free))
            cursor = next
            seekTarget(from: at, to: next)
            if pressed != nil { dragging = true }
            return true
        case .down(let count):
            let spot = aim(at)
            cursor = spot
            free = spot
            rail = railFor(spot)
            borrow(spot)
            guard post(.leftMouseDown, at: spot, count: count) else { return false }
            pressed = count
            dragging = false
            overlay.setLook(.pressed)
            return true
        case .up:
            let count = pressed ?? 1
            // O arrasto termina exatamente onde a mão soltou.
            if dragging { post(.leftMouseDragged, at: at, count: count) }
            pressed = nil
            dragging = false
            rail = .free
            let sent = post(.leftMouseUp, at: at, count: count)
            overlay.setLook(.moving)
            forget()
            giveBack(after: 0.25)
            return sent
        case .rightClick:
            let spot = aim(at)
            borrow(spot)
            let sent = post(.rightMouseDown, at: spot, count: 1, button: .right)
                && post(.rightMouseUp, at: spot, count: 1, button: .right)
            forget()
            giveBack(after: 0.25)
            return sent
        case .scroll(let handUp):
            scrollRest += natural ? -handUp : handUp
            let pixels = Int32(max(min(scrollRest, 2000), -2000))
            guard pixels != 0 else { return true }
            scrollRest -= Double(pixels)
            forget()
            borrow(at)
            guard let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                       wheel1: pixels, wheel2: 0, wheel3: 0) else { return false }
            scroll.post(tap: .cghidEventTap)
            giveBack(after: 0.4)
            return true
        }
    }

    /// O macOS não tem API pública para o gesto de pinça do trackpad.
    /// ⌘+ e ⌘− são o zoom que navegadores, fotos, PDFs e editores já entendem.
    private func zoom(_ amount: Double) -> Bool {
        zoomRest += amount
        let step = 0.13
        while abs(zoomRest) >= step {
            let larger = zoomRest > 0
            zoomRest -= larger ? step : -step
            // Teclas + e − do teclado numérico: iguais em qualquer layout.
            let key: CGKeyCode = larger ? 69 : 78
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { return false }
                event.flags = [.maskCommand, .maskNumericPad]
                event.post(tap: .cghidEventTap)
            }
        }
        return true
    }

    static func callSiri() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.siri.launcher")
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Siri") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Afasta as janelas e mostra a mesa. Repetir traz tudo de volta.
    static func showDesktop() {
        let app = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        let options = NSWorkspace.OpenConfiguration()
        options.arguments = ["1"]
        options.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app, configuration: options)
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
