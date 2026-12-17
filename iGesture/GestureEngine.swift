#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

enum GestureEvent: Equatable {
    case engaged, disengaged
    /// Deslocamento do ponteiro em pontos de tela. Y cresce para baixo.
    case move(dx: Double, dy: Double)
    case down(count: Int), up, rightClick
    /// Positivo quando a mão sobe.
    case scroll(Double)
}

struct GestureSettings: Equatable {
    var sensitivity = 1.0
    /// Distância polegar-dedo, em larguras de palma, que conta como pinça.
    var pinchEnter = 0.32
    var pinchExit: Double { pinchEnter + 0.18 }
}

/// Suaviza muito quando a mão está lenta e pouco quando está rápida.
struct OneEuroFilter {
    private let minCutoff = 1.0, beta = 1.2
    private var value: CGPoint?
    private var speed = 0.0

    mutating func reset() { value = nil; speed = 0 }

    /// `scale` converte a velocidade para larguras de palma por segundo.
    mutating func update(_ raw: CGPoint, dt: Double, scale: Double) -> CGPoint {
        guard let last = value else { value = raw; return raw }
        func alpha(_ cutoff: Double) -> Double { 1 / (1 + 1 / (2 * .pi * cutoff * dt)) }
        let rawSpeed = hypot(raw.x - last.x, raw.y - last.y) / dt / scale
        speed += alpha(1.5) * (rawSpeed - speed)
        let a = alpha(minCutoff + beta * speed)
        let next = CGPoint(x: last.x + a * (raw.x - last.x), y: last.y + a * (raw.y - last.y))
        value = next
        return next
    }
}

/// Transforma pontos da mão em eventos de ponteiro. Não conhece câmera, tela nem macOS.
struct GestureEngine {
    enum Mode: String { case none, hold, point, pinch, rightPinch, scroll, palm }

    static let palmHold = 0.6
    static let dropButtonAfter = 0.2
    static let disengageAfter = 1.5

    var settings = GestureSettings()
    private(set) var engaged = false
    private(set) var mode = Mode.none
    private(set) var palmProgress = 0.0
    private(set) var pinchDistance: Double?

    private var pressed = false
    private var pressTravel = CGPoint.zero
    private var dragging = false
    private var filter = OneEuroFilter()
    private var anchor: CGPoint?
    private var lastRaw: CGPoint?
    private var scale: Double?
    private var lastSeen: TimeInterval?
    private var fingersSeen: TimeInterval = 0
    private var palmSince: TimeInterval?
    private var palmLatched = false
    private var leftArmed = false, rightArmed = false
    private var closeFrames = 0, openFrames = 0, rightFrames = 0, scrollFrames = 0
    private var lastUp: TimeInterval?
    private var clickCount = 0

    mutating func update(_ landmarks: [HandLandmark], aspect: Double, at time: TimeInterval) -> [GestureEvent] {
        var p: [Joint: CGPoint] = [:]
        for l in landmarks where l.confidence >= 0.3 {
            // Espelha e usa a mesma unidade nos dois eixos, senão a distância muda com o ângulo da mão.
            p[l.joint] = CGPoint(x: (1 - l.position.x) * aspect, y: l.position.y)
        }
        func distance(_ a: Joint, _ b: Joint) -> Double? {
            guard let a = p[a], let b = p[b] else { return nil }
            return hypot(a.x - b.x, a.y - b.y)
        }
        let size = max(distance(.indexMCP, .littleMCP) ?? 0, 0.8 * (distance(.wrist, .middleMCP) ?? 0))
        guard let index = p[.indexMCP], let middle = p[.middleMCP], size > 0.03 else { return missing(at: time) }

        // O ponteiro segue os nós dos dedos: eles quase não se mexem durante a pinça.
        let raw = CGPoint(x: (index.x + middle.x) / 2, y: (index.y + middle.y) / 2)
        let palm = scale.map { $0 + 0.2 * (size - $0) } ?? size
        scale = palm
        let dt = lastSeen.map { time - $0 } ?? 0
        let jumped = lastRaw.map { hypot(raw.x - $0.x, raw.y - $0.y) > 2 * palm } ?? true
        lastSeen = time
        lastRaw = raw
        var dx = 0.0, dy = 0.0, speed = 0.0
        if dt <= 0 || dt > 0.15 || jumped {
            // Depois de uma falha, recomeça daqui em vez de saltar.
            filter.reset()
            anchor = filter.update(raw, dt: 1 / 30, scale: palm)
        } else {
            let next = filter.update(raw, dt: dt, scale: palm)
            if let anchor {
                dx = (next.x - anchor.x) / palm
                dy = (next.y - anchor.y) / palm
                speed = hypot(dx, dy) / dt
            }
            anchor = next
        }

        // Esticado fica perto de 2,2. Punho fechado fica abaixo de 1.
        func stretch(_ tip: Joint, _ pip: Joint, _ mcp: Joint) -> Double? {
            guard let whole = distance(tip, mcp), let first = distance(pip, mcp), first > 0.005 else { return nil }
            return whole / first
        }
        let i = stretch(.indexTip, .indexPIP, .indexMCP)
        let m = stretch(.middleTip, .middlePIP, .middleMCP)
        let r = stretch(.ringTip, .ringPIP, .ringMCP)
        let l = stretch(.littleTip, .littlePIP, .littleMCP)
        let left = distance(.thumbTip, .indexTip).map { $0 / palm }
        let right = distance(.thumbTip, .middleTip).map { $0 / palm }
        pinchDistance = left

        if pressed { return whilePressed(left: left, dx: dx, dy: dy, speed: speed, at: time) }

        let isPalm = [i, m, r, l].allSatisfy { ($0 ?? 0) > 1.6 } && (left ?? 0) > 0.6
        if isPalm { return whilePalm(speed: speed, at: time) }
        palmSince = nil
        palmLatched = false
        palmProgress = 0
        guard engaged else { mode = .hold; return [] }

        // A pinça só vale se antes o dedo esteve aberto. Punho fechado não é pinça.
        if let i, let left {
            if i < 1.1 { leftArmed = false } else if left > settings.pinchExit { leftArmed = true }
            closeFrames = leftArmed && i > 1.1 && left < settings.pinchEnter && left <= (right ?? 9) ? closeFrames + 1 : 0
        }
        if closeFrames >= 2 {
            closeFrames = 0
            openFrames = 0
            pressed = true
            dragging = false
            pressTravel = CGPoint.zero
            fingersSeen = time
            mode = .pinch
            clickCount = lastUp.map { time - $0 < 0.45 } == true && clickCount == 1 ? 2 : 1
            return [.down(count: clickCount)]
        }

        // Polegar descansando no médio dobrado não é clique direito.
        if mode == .rightPinch {
            if (right ?? 9) < settings.pinchExit { return [] }
            mode = .hold
        }
        if let m, let right {
            if m < 1.25 { rightArmed = false } else if right > settings.pinchExit { rightArmed = true }
            rightFrames = rightArmed && (i ?? 0) > 1.6 && right < settings.pinchEnter && right < (left ?? 9) ? rightFrames + 1 : 0
        }
        if rightFrames >= 3 {
            rightFrames = 0
            rightArmed = false
            mode = .rightPinch
            return [.rightClick]
        }

        let together = (distance(.indexTip, .middleTip) ?? 9) / palm < 0.5
        let isScroll = together && (i ?? 0) > 1.6 && (m ?? 0) > 1.6 && (r ?? 0) < 1.4 && (l ?? 0) < 1.4
        scrollFrames = isScroll ? scrollFrames + 1 : 0
        if isScroll {
            guard scrollFrames >= 3 else { return [] }
            mode = .scroll
            let amount = -dy * 700 * settings.sensitivity
            return abs(amount) < 0.5 ? [] : [.scroll(amount)]
        }

        // Indicador dobrado é como tirar o dedo do trackpad: dá para reposicionar a mão.
        guard (i ?? 0) > 1.35 else { mode = .hold; return [] }
        mode = .point
        let closing = min(max(((left ?? 1) - settings.pinchEnter) / 0.3, 0.1), 1)
        return move(dx * closing, dy * closing, speed)
    }

    /// Solta o que estiver pressionado e volta ao estado desligado.
    mutating func reset() -> [GestureEvent] {
        var events: [GestureEvent] = []
        if pressed { events.append(.up) }
        if engaged { events.append(.disengaged) }
        let keep = settings
        self = GestureEngine()
        settings = keep
        return events
    }

    private func move(_ dx: Double, _ dy: Double, _ speed: Double) -> [GestureEvent] {
        let t = min(max((speed - 0.5) / 5.5, 0), 1)
        let gain = (350 + 1050 * t * t * (3 - 2 * t)) * settings.sensitivity
        guard hypot(dx, dy) * gain > 0.05 else { return [] }
        return [.move(dx: dx * gain, dy: dy * gain)]
    }

    private mutating func whilePressed(left: Double?, dx: Double, dy: Double, speed: Double,
                                       at time: TimeInterval) -> [GestureEvent] {
        if let left {
            fingersSeen = time
            openFrames = left > settings.pinchExit ? openFrames + 1 : 0
        }
        if openFrames >= 2 || time - fingersSeen > 0.3 { return release(at: time) }
        // O clique fica parado até haver intenção clara de arrastar.
        if !dragging {
            pressTravel.x += dx
            pressTravel.y += dy
            guard hypot(pressTravel.x, pressTravel.y) > 0.15 else { return [] }
            dragging = true
        }
        return move(dx, dy, speed)
    }

    private mutating func release(at time: TimeInterval) -> [GestureEvent] {
        pressed = false
        leftArmed = false
        openFrames = 0
        mode = .hold
        lastUp = dragging ? nil : time
        dragging = false
        return [.up]
    }

    private mutating func whilePalm(speed: Double, at time: TimeInterval) -> [GestureEvent] {
        mode = .palm
        closeFrames = 0
        rightFrames = 0
        scrollFrames = 0
        guard !palmLatched else { return [] }
        if speed > 1.5 { palmSince = nil }
        let since = palmSince ?? time
        palmSince = since
        palmProgress = min((time - since) / Self.palmHold, 1)
        guard palmProgress >= 1 else { return [] }
        palmLatched = true
        palmProgress = 0
        engaged.toggle()
        leftArmed = false
        rightArmed = false
        return [engaged ? .engaged : .disengaged]
    }

    private mutating func missing(at time: TimeInterval) -> [GestureEvent] {
        pinchDistance = nil
        guard let lastSeen else { return [] }
        let gap = time - lastSeen
        var events: [GestureEvent] = []
        if gap > Self.dropButtonAfter {
            if pressed { events = release(at: time) }
            mode = .none
            palmSince = nil
            palmProgress = 0
        }
        if gap > Self.disengageAfter, engaged {
            engaged = false
            events.append(.disengaged)
        }
        return events
    }
}
