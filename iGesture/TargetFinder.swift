import AppKit
import ApplicationServices

/// O que existe sob o cursor, do ponto de vista de quem quer acertar.
enum Target: Equatable {
    case control(CGRect)
    /// Barra que se arrasta num eixo só.
    case slider(CGRect, vertical: Bool)
    /// Altura da linha de texto.
    case text(CGRect, line: Double)

    var frame: CGRect {
        switch self {
        case .control(let f), .slider(let f, _), .text(let f, _): return f
        }
    }
}

/// Pergunta ao macOS qual elemento está sob o cursor. Roda fora da fila principal:
/// um app travado atrasa só o encaixe, nunca o movimento.
final class TargetFinder: @unchecked Sendable {
    private static let controls: Set<String> = [
        "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem",
        "AXMenuBarItem", "AXDockItem", "AXDisclosureTriangle", "AXComboBox", "AXSwitch", "AXToggle", "AXTab",
        "AXIncrementor", "AXColorWell", "AXSegment", "AXHandle", "AXCell", "AXRow", "AXImage"
    ]
    private static let sliders: Set<String> = ["AXSlider", "AXScrollBar", "AXValueIndicator", "AXSplitter"]
    private static let texts: Set<String> = ["AXStaticText", "AXTextArea", "AXTextField", "AXHeading"]

    private let queue = DispatchQueue(label: "iGesture.targets", qos: .userInitiated)
    private let system = AXUIElementCreateSystemWide()
    private let own = ProcessInfo.processInfo.processIdentifier
    /// Só lido e escrito na fila principal.
    @MainActor private var busy = false

    init() { AXUIElementSetMessagingTimeout(system, 0.15) }

    @MainActor func find(at point: CGPoint, then done: @escaping @MainActor (Target?) -> Void) {
        guard !busy else { return }
        busy = true
        queue.async {
            let target = self.target(at: point)
            DispatchQueue.main.async {
                self.busy = false
                done(target)
            }
        }
    }

    private func target(at point: CGPoint) -> Target? {
        guard var element = element(at: point) else { return nil }
        var text: Target?
        for _ in 0..<5 {
            if let role = value(element, kAXRoleAttribute) as? String, let frame = rect(element), frame.contains(point) {
                if Self.sliders.contains(role), frame.width >= 4, frame.height >= 4 {
                    return .slider(frame, vertical: frame.height > frame.width)
                }
                // O rótulo de um botão também é texto. Quem manda é o botão em volta.
                if Self.controls.contains(role), (8...420).contains(frame.width), (8...120).contains(frame.height) {
                    return .control(frame)
                }
                if text == nil, Self.texts.contains(role) {
                    text = .text(frame, line: lineHeight(element, at: point, frame: frame))
                }
            }
            guard let parent = value(element, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            element = parent as! AXUIElement
        }
        return text
    }

    /// Pede a caixa da letra sob o cursor. Sem isso, estima pela altura do elemento.
    private func lineHeight(_ element: AXUIElement, at point: CGPoint, frame: CGRect) -> Double {
        var point = point
        if let position = AXValueCreate(.cgPoint, &point),
           let range = parameter(element, kAXRangeForPositionParameterizedAttribute, position),
           let box = parameter(element, kAXBoundsForRangeParameterizedAttribute, range),
           CFGetTypeID(box) == AXValueGetTypeID() {
            var bounds = CGRect.zero
            if AXValueGetValue(box as! AXValue, .cgRect, &bounds), (8...80).contains(bounds.height) { return Double(bounds.height) }
        }
        return frame.height <= 44 ? Double(frame.height) : 20
    }

    private func element(at point: CGPoint) -> AXUIElement? {
        func hit(_ root: AXUIElement) -> AXUIElement? {
            var found: AXUIElement?
            guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &found) == .success, let found else { return nil }
            var pid: pid_t = 0
            AXUIElementGetPid(found, &pid)
            return pid == own ? nil : found
        }
        if let found = hit(system) { return found }
        // O próprio círculo pode responder primeiro. Nesse caso, pergunta à janela logo abaixo.
        guard let pid = ownerBelow(point) else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        return hit(app)
    }

    private func ownerBelow(_ point: CGPoint) -> pid_t? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in list {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                  let alpha = window[kCGWindowAlpha as String] as? Double, alpha > 0.05,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.contains(point) else { continue }
            return pid
        }
        return nil
    }

    private func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
    }

    private func parameter(_ element: AXUIElement, _ name: String, _ input: CFTypeRef) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(element, name as CFString, input, &result) == .success ? result : nil
    }

    private func rect(_ element: AXUIElement) -> CGRect? {
        guard let p = value(element, kAXPositionAttribute), let s = value(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
