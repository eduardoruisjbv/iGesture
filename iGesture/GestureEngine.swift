#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

enum GestureEvent: Equatable {
    case engaged, disengaged
    /// Deslocamento do cursor em pontos de tela. Y cresce para baixo.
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
    private let minCutoff = 1.2, beta = 2.0
    private var value: CGPoint?
    private var speed = 0.0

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

/// Mede quanto a mão andou entre quadros, em larguras de palma.
/// Usa só os pontos vistos nos dois quadros, então um ponto que some não vira salto.
struct HandMotion {
    private var last: HandPose?
    private var lastTime: TimeInterval?
    private var palm: Double?
    private var track = CGPoint.zero
    private var smooth = CGPoint.zero
    private var filter = OneEuroFilter()

    mutating func step(_ pose: HandPose, at time: TimeInterval, joints: [Joint]) -> (dx: Double, dy: Double, speed: Double) {
        defer { last = pose; lastTime = time }
        let size = palm.map { $0 + 0.2 * (pose.palm - $0) } ?? pose.palm
        palm = size
        guard let last, let lastTime, time > lastTime, time - lastTime <= 0.15,
              hypot(pose.center.x - last.center.x, pose.center.y - last.center.y) < 2 * size else {
            // Depois de uma falha, recomeça daqui em vez de saltar.
            filter = OneEuroFilter()
            track = .zero
            smooth = filter.update(track, dt: 1 / 30, scale: size)
            return (0, 0, 0)
        }
        var dx = 0.0, dy = 0.0, n = 0.0
        for joint in joints {
            guard let a = last.points[joint], let b = pose.points[joint] else { continue }
            dx += b.x - a.x
            dy += b.y - a.y
            n += 1
        }
        if n > 0 { track = CGPoint(x: track.x + dx / n, y: track.y + dy / n) }
        let dt = time - lastTime
        let next = filter.update(track, dt: dt, scale: size)
        let out = (Double(next.x - smooth.x) / size, Double(next.y - smooth.y) / size)
        smooth = next
        return (out.0, out.1, hypot(out.0, out.1) / dt)
    }
}

/// A mão que aponta: cursor, clique, arrasto e rolagem com três dedos.
struct PointerEngine {
    enum Mode: String { case none, hold, point, pinch, rightPinch, scroll, palm }

    static let palmHold = 0.6
    static let dropButtonAfter = 0.2
    static let disengageAfter = 1.5
    static let restAfter = 10.0
    static let clearView = 0.5
    private static let knuckles: [Joint] = [.indexMCP, .middleMCP]
    private static let pointers: [Joint] = [.indexMCP, .middleMCP, .indexPIP, .middlePIP]

    var settings = GestureSettings()
    private(set) var engaged = false
    private(set) var pressed = false
    private(set) var mode = Mode.none
    private(set) var palmProgress = 0.0
    private(set) var pinchDistance: Double?

    private var motion = HandMotion()
    private var pointing = false
    private var pointFrames = 0, foldFrames = 0
    private var dragging = false
    private var travel = CGPoint.zero
    private var lastSeen: TimeInterval?
    private var fingersSeen: TimeInterval = 0
    private var palmSince: TimeInterval?
    private var palmLatched = false
    private var leftArmed = false, rightArmed = false
    private var closeFrames = 0, openFrames = 0, rightFrames = 0, threeFrames = 0
    private var lastUp: TimeInterval?
    private var clickCount = 0
    private var lastActive: TimeInterval = 0

    /// Outra mão ou outra câmera: continua o estado, mas não compara posições.
    mutating func restartMotion() { motion = HandMotion() }

    /// Mão esquecida na frente da câmera desliga sozinha depois de 10 s sem uso.
    mutating func update(_ pose: HandPose?, at time: TimeInterval) -> [GestureEvent] {
        var events = read(pose, at: time)
        let active = pressed || events.contains {
            if case .move(let dx, let dy) = $0 { return hypot(dx, dy) > 1.5 }
            return true
        }
        if active { lastActive = time }
        if engaged && time - lastActive > Self.restAfter {
            engaged = false
            pointing = false
            mode = .hold
            events.append(.disengaged)
        }
        return events
    }

    private mutating func read(_ pose: HandPose?, at time: TimeInterval) -> [GestureEvent] {
        guard let pose else { return missing(at: time) }
        lastSeen = time
        let (dx, dy, speed) = motion.step(pose, at: time, joints: pressed ? Self.knuckles : Self.pointers)
        let left = pose.thumbIndex, right = pose.thumbMiddle
        pinchDistance = left

        if pressed { return whilePressed(left: left, dx: dx, dy: dy, speed: speed, at: time) }
        let clear = pose.quality >= Self.clearView
        if pose.isPalm && clear { return whilePalm(speed: speed, at: time) }
        palmSince = nil
        palmLatched = false
        palmProgress = 0
        guard engaged else { mode = .hold; return [] }

        threeFrames = pose.isThree && clear ? threeFrames + 1 : 0
        if threeFrames >= 4 || (mode == .scroll && pose.isThree) {
            pointing = false
            mode = .scroll
            let amount = -dy * 700 * settings.sensitivity
            return abs(amount) < 0.5 ? [] : [.scroll(amount)]
        }
        if mode == .scroll { mode = .hold }

        // Entra com dois dedos claros. Depois tolera leitura ruim e só sai quando o indicador dobra.
        pointFrames = pose.isPointing && clear ? pointFrames + 1 : 0
        foldFrames = pose.index == .folded ? foldFrames + 1 : 0
        if pointFrames >= 2 { pointing = true }
        if foldFrames >= 2 { pointing = false }
        guard pointing else {
            leftArmed = false
            rightArmed = false
            closeFrames = 0
            rightFrames = 0
            mode = .hold
            return []
        }

        // A pinça só vale se antes o polegar esteve longe.
        if let left {
            if left > settings.pinchExit { leftArmed = true }
            let closer = left <= (right ?? 9) + 0.1
            closeFrames = leftArmed && pose.index != .folded && left < settings.pinchEnter && closer && clear ? closeFrames + 1 : 0
        }
        if closeFrames >= 2 {
            closeFrames = 0
            openFrames = 0
            pressed = true
            dragging = false
            travel = .zero
            fingersSeen = time
            mode = .pinch
            clickCount = lastUp.map { time - $0 < 0.45 } == true && clickCount == 1 ? 2 : 1
            return [.down(count: clickCount)]
        }

        if mode == .rightPinch {
            if (right ?? 9) < settings.pinchExit { return [] }
            mode = .hold
        }
        if let right {
            if pose.middle == .folded { rightArmed = false } else if right > settings.pinchExit { rightArmed = true }
            let closer = right + 0.1 < (left ?? 9)
            rightFrames = rightArmed && clear && pose.index == .out && right < settings.pinchEnter && closer ? rightFrames + 1 : 0
        }
        if rightFrames >= 3 {
            rightFrames = 0
            rightArmed = false
            mode = .rightPinch
            return [.rightClick]
        }

        mode = .point
        let nearest = min(left ?? 1, right ?? 1)
        let closing = min(max((nearest - settings.pinchEnter) / 0.3, 0.1), 1)
        return move(dx * closing, dy * closing, speed)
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
            travel = CGPoint(x: travel.x + dx, y: travel.y + dy)
            guard hypot(travel.x, travel.y) > 0.15 else { return [] }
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
        pointing = false
        closeFrames = 0
        rightFrames = 0
        threeFrames = 0
        guard !palmLatched else { return [] }
        if speed > 1.5 { palmSince = nil }
        let since = palmSince ?? time
        palmSince = since
        palmProgress = min((time - since) / Self.palmHold, 1)
        guard palmProgress >= 1 else { return [] }
        palmLatched = true
        palmProgress = 0
        engaged.toggle()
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
            pointing = false
            palmSince = nil
            palmLatched = false
            palmProgress = 0
        }
        if gap > Self.disengageAfter, engaged {
            engaged = false
            events.append(.disengaged)
        }
        return events
    }
}

/// A outra mão: pinça rápida é clique direito, pinça e movimento é rolagem.
struct HelperEngine {
    var settings = GestureSettings()
    private(set) var pinched = false
    private var motion = HandMotion()
    private var armed = false
    private var closeFrames = 0, openFrames = 0
    private var started: TimeInterval = 0
    private var lastSeen: TimeInterval = 0
    private var travel = 0.0
    private var scrolling = false

    mutating func update(_ pose: HandPose?, at time: TimeInterval) -> [GestureEvent] {
        guard let pose else {
            if time - lastSeen > 0.2 { self = HelperEngine(settings: settings) }
            return []
        }
        lastSeen = time
        let (_, dy, _) = motion.step(pose, at: time, joints: [.indexMCP, .middleMCP])
        guard let gap = pose.thumbIndex else { return [] }
        guard pinched else {
            // Exige os outros dedos abertos, para uma mão apoiada na mesa não virar comando.
            if gap > settings.pinchExit { armed = true }
            let clear = pose.quality >= PointerEngine.clearView && pose.middle == .out && pose.ring == .out
            closeFrames = armed && clear && gap < settings.pinchEnter ? closeFrames + 1 : 0
            if closeFrames >= 3 {
                pinched = true
                armed = false
                closeFrames = 0
                openFrames = 0
                started = time
                travel = 0
                scrolling = false
            }
            return []
        }
        openFrames = gap > settings.pinchExit ? openFrames + 1 : 0
        if openFrames >= 2 {
            pinched = false
            return !scrolling && time - started < 0.6 ? [.rightClick] : []
        }
        travel += dy
        if abs(travel) > 0.15 { scrolling = true }
        let amount = -dy * 900 * settings.sensitivity
        return scrolling && abs(amount) >= 0.5 ? [.scroll(amount)] : []
    }

    init(settings: GestureSettings = GestureSettings()) { self.settings = settings }
}

/// Decide qual mão aponta, qual ajuda, e junta os eventos das duas.
struct GestureEngine {
    var settings = GestureSettings() {
        didSet { pointer.settings = settings; helper.settings = settings }
    }
    private(set) var pointer = PointerEngine()
    private(set) var helper = HelperEngine()
    private var source = ""
    private var center: CGPoint?
    private var side: Side?
    private var seen: TimeInterval = 0
    private var takeover = 0

    var engaged: Bool { pointer.engaged }
    var pressed: Bool { pointer.pressed }

    mutating func update(_ hands: [Hand], aspect: Double, source: String = "", at time: TimeInterval) -> [GestureEvent] {
        if source != self.source {
            // Cada câmera tem o próprio enquadramento. Só o lado da mão continua valendo.
            self.source = source
            center = nil
            pointer.restartMotion()
            helper = HelperEngine(settings: settings)
        }
        let poses = hands.compactMap { HandPose($0, aspect: aspect) }
        var main = pick(poses, at: time)

        // A mão livre assume o cursor se ela apontar enquanto a atual descansa.
        if let current = main, poses.count > 1, !pointer.pressed, pointer.mode == .hold || pointer.mode == .none,
           let other = poses.indices.first(where: { $0 != current }), poses[other].isPointing, !poses[current].isPointing {
            takeover += 1
            if takeover >= 4 {
                takeover = 0
                main = other
                pointer.restartMotion()
            }
        } else { takeover = 0 }

        let pose = main.map { poses[$0] }
        if let pose {
            center = pose.center
            side = pose.side ?? side
            seen = time
        }
        var events = pointer.update(pose, at: time)
        let other = poses.indices.first { $0 != main }.map { poses[$0] }
        if pointer.engaged && !pointer.pressed && main != nil {
            events += helper.update(other, at: time)
        } else {
            helper = HelperEngine(settings: settings)
        }
        return events
    }

    private func pick(_ poses: [HandPose], at time: TimeInterval) -> Int? {
        guard !poses.isEmpty else { return nil }
        if let center, time - seen < 0.4 {
            func cost(_ p: HandPose) -> Double {
                let far = hypot(p.center.x - center.x, p.center.y - center.y) / p.palm
                return far + (p.side != nil && side != nil && p.side != side ? 1 : 0)
            }
            let best = poses.indices.min { cost(poses[$0]) < cost(poses[$1]) }!
            return cost(poses[best]) < 3 ? best : nil
        }
        if pointer.engaged, let side, let same = poses.firstIndex(where: { $0.side == side }) { return same }
        return poses.firstIndex { $0.isPalm } ?? poses.firstIndex { $0.isPointing } ?? 0
    }

    /// Solta o que estiver pressionado e volta ao estado desligado.
    mutating func reset() -> [GestureEvent] {
        var events: [GestureEvent] = []
        if pointer.pressed { events.append(.up) }
        if pointer.engaged { events.append(.disengaged) }
        let keep = settings
        self = GestureEngine()
        settings = keep
        return events
    }
}
