import AppKit
import QuartzCore

/// O cursor do iGesture: um círculo translúcido por cima de tudo, separado do cursor do mouse.
/// Não recebe cliques. Só redesenha enquanto se move.
@MainActor
final class CursorOverlay: NSObject {
    enum Look { case resting, moving, pressed }

    private let side: CGFloat = 40
    private let diameter: CGFloat = 24
    private var panel: NSPanel?
    private let circle = CALayer()
    private let highlight = CALayer()
    private var highlightPanel: NSPanel?
    private var link: CADisplayLink?
    private var target = CGPoint.zero
    private var shown = CGPoint.zero
    private var look = Look.resting

    /// Coordenadas globais do Quartz, com origem no topo do monitor principal.
    func show(at point: CGPoint) {
        target = point
        shown = point
        let panel = self.panel ?? makePanel()
        self.panel = panel
        place()
        setLook(.resting, force: true)
        panel.orderFrontRegardless()
        // Um pulso curto mostra onde o cursor apareceu.
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1.6
        pulse.toValue = 1
        pulse.duration = 0.25
        pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
        circle.add(pulse, forKey: "pulse")
    }

    /// Encaixa no elemento, como no iPad: o contorno do botão, ou a barra fina sobre texto.
    func setTarget(_ target: Target?) {
        let rect: CGRect
        switch target {
        case .control(let frame)?, .slider(let frame, _)?:
            rect = frame
        case .text(_, let line)?:
            highlight.opacity = 0
            circle.isHidden = false
            shape(width: 4, height: CGFloat(min(max(line, 14), side - 4)))
            return
        case nil:
            highlight.opacity = 0
            circle.isHidden = false
            shape(width: diameter, height: diameter)
            return
        }
        let frame = rect.insetBy(dx: -4, dy: -3)
        let panel = highlightPanel ?? makeHighlight()
        highlightPanel = panel
        let top = NSScreen.screens.first?.frame.height ?? 0
        panel.setFrame(NSRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height), display: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlight.frame = CGRect(origin: .zero, size: frame.size)
        highlight.cornerRadius = min(8, frame.height / 2)
        circle.isHidden = true
        CATransaction.commit()
        highlight.opacity = 1
        panel.orderFrontRegardless()
    }

    func hide() {
        setTarget(nil)
        highlightPanel?.orderOut(nil)
        link?.invalidate()
        link = nil
        panel?.orderOut(nil)
    }

    func move(to point: CGPoint) {
        target = point
        guard let view = panel?.contentView else { return }
        if link == nil {
            let new = view.displayLink(target: self, selector: #selector(step(_:)))
            new.add(to: .main, forMode: .common)
            link = new
        }
        link?.isPaused = false
    }

    func setLook(_ new: Look, force: Bool = false) {
        guard force || new != look else { return }
        look = new
        circle.opacity = new == .resting ? 0.45 : 1
        let scale: CGFloat = new == .pressed ? 0.7 : 1
        circle.transform = CATransform3DMakeScale(scale, scale, 1)
        circle.backgroundColor = NSColor(white: 0.45, alpha: new == .pressed ? 0.75 : 0.5).cgColor
    }

    /// A câmera entrega 30 posições por segundo. Aqui elas viram movimento contínuo na taxa da tela.
    @objc private func step(_ link: CADisplayLink) {
        let dt = max(link.targetTimestamp - link.timestamp, 1.0 / 240)
        let k = CGFloat(1 - exp(-dt / 0.022))
        shown = CGPoint(x: shown.x + (target.x - shown.x) * k, y: shown.y + (target.y - shown.y) * k)
        if abs(target.x - shown.x) < 0.2 && abs(target.y - shown.y) < 0.2 {
            shown = target
            link.isPaused = true
        }
        place()
    }

    private func place() {
        let top = NSScreen.screens.first?.frame.height ?? 0
        panel?.setFrameOrigin(NSPoint(x: shown.x - side / 2, y: top - shown.y - side / 2))
    }

    private func shape(width: CGFloat, height: CGFloat) {
        circle.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        circle.cornerRadius = width / 2
    }

    private func makeHighlight() -> NSPanel {
        let panel = makeLayerPanel()
        highlight.backgroundColor = NSColor(white: 0.5, alpha: 0.28).cgColor
        highlight.borderWidth = 1
        highlight.borderColor = NSColor(white: 1, alpha: 0.35).cgColor
        highlight.opacity = 0
        panel.contentView?.layer?.addSublayer(highlight)
        return panel
    }

    private func makePanel() -> NSPanel {
        let panel = makeLayerPanel()
        circle.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        circle.position = CGPoint(x: side / 2, y: side / 2)
        circle.cornerRadius = diameter / 2
        circle.borderWidth = 1
        circle.borderColor = NSColor(white: 1, alpha: 0.6).cgColor
        panel.contentView?.layer?.addSublayer(circle)
        return panel
    }

    private func makeLayerPanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: side, height: side),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = NSView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        view.wantsLayer = true
        panel.contentView = view
        return panel
    }
}
