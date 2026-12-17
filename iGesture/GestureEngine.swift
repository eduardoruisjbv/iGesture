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
    /// Logaritmo da razão entre distâncias: positivo quando as mãos se afastam.
    case zoom(Double)
    case showDesktop, siri
}

struct GestureSettings: Equatable {
    var sensitivity = 1.0
    /// 0 desliga a trava contra tremor. 1 é o padrão.
    var steadiness = 1.0
    /// Distância polegar-dedo, em larguras de palma, que conta como pinça.
    var pinchEnter = 0.36
}

/// Separa intenção de tremor. O tremor vai e volta, então a velocidade média dele, com direção, é quase zero;
/// um movimento de propósito mantém a direção. O filtro só se abre para o segundo.
struct IntentFilter {
    private var value: CGPoint?
    private var last = CGPoint.zero
    private var velocity = CGPoint.zero
    /// Velocidade intencional, em larguras de palma por segundo.
    private(set) var intent = 0.0

    static func alpha(_ cutoff: Double, _ dt: Double) -> Double { 1 / (1 + 1 / (2 * .pi * cutoff * dt)) }

    mutating func update(_ raw: CGPoint, dt: Double, firmness: Double) -> CGPoint {
        guard let old = value else { value = raw; last = raw; return raw }
        let a = Self.alpha(1.2, dt)
        velocity = CGPoint(x: velocity.x + a * ((raw.x - last.x) / dt - velocity.x),
                           y: velocity.y + a * ((raw.y - last.y) / dt - velocity.y))
        last = raw
        intent = hypot(velocity.x, velocity.y)
        let rest = min(max(0.5 / max(firmness, 0.01), 0.3), 1.5)
        let b = Self.alpha(rest + 2 * max(0, intent - 0.25), dt)
        let next = CGPoint(x: old.x + b * (raw.x - old.x), y: old.y + b * (raw.y - old.y))
        value = next
        return next
    }
}

/// Liga o cursor à mão por um fio curto. Enquanto a mão oscila dentro do fio, o cursor não se mexe;
/// quando ela sai, o cursor é puxado sem salto e sem nunca prender e soltar no meio do caminho.
struct SteadyString {
    private var slack = CGPoint.zero

    /// O fio encurta quando há intenção de andar.
    mutating func pull(_ dx: Double, _ dy: Double, intent: Double, firmness: Double) -> (Double, Double) {
        slack = CGPoint(x: slack.x + dx, y: slack.y + dy)
        let length = 0.06 * firmness / (1 + 4 * intent * intent)
        let far = Double(hypot(slack.x, slack.y))
        guard far > length, far > 0 else { return (0, 0) }
        let k = (far - length) / far
        let out = (Double(slack.x) * k, Double(slack.y) * k)
        slack = CGPoint(x: slack.x - out.0, y: slack.y - out.1)
        return out
    }
}

/// Mede quanto a mão andou entre quadros, em larguras de palma.
/// Usa só os pontos vistos nos dois quadros, então um ponto que some não vira salto.
struct HandMotion {
    var firmness = 1.0
    /// Duração do último passo.
    private(set) var dt = 1.0 / 30
    /// Este passo recomeçou do zero: o que estava por entregar não vale mais.
    private(set) var restarted = false
    private var last: HandPose?
    private var lastTime: TimeInterval?
    private var palm: Double?
    private var track = CGPoint.zero
    private var smooth = CGPoint.zero
    private var filter = IntentFilter()

    mutating func step(_ pose: HandPose, at time: TimeInterval, joints: [Joint]) -> (dx: Double, dy: Double, speed: Double) {
        defer { last = pose; lastTime = time }
        let size = palm.map { $0 + 0.1 * (pose.palm - $0) } ?? pose.palm
        palm = size
        guard let last, let lastTime, time > lastTime, time - lastTime <= 0.15,
              hypot(pose.center.x - last.center.x, pose.center.y - last.center.y) < 2 * size else {
            // Depois de uma falha, recomeça daqui em vez de saltar.
            restarted = true
            filter = IntentFilter()
            track = .zero
            smooth = filter.update(track, dt: 1 / 30, firmness: firmness)
            return (0, 0, 0)
        }
        restarted = false
        var dx = 0.0, dy = 0.0, n = 0.0
        for joint in joints {
            guard let a = last.points[joint], let b = pose.points[joint] else { continue }
            dx += b.x - a.x
            dy += b.y - a.y
            n += 1
        }
        if n > 0 { track = CGPoint(x: track.x + dx / n / size, y: track.y + dy / n / size) }
        dt = time - lastTime
        let next = filter.update(track, dt: dt, firmness: firmness)
        let out = (Double(next.x - smooth.x), Double(next.y - smooth.y))
        smooth = next
        return (out.0, out.1, filter.intent)
    }
}

/// Reconhece a pinça pela forma como ela acontece, e não só por uma distância fixa:
/// compara com o quanto a mão estava aberta há pouco, tolera a ponta escondida e mede em tempo, não em quadros.
struct PinchDetector {
    var enter = 0.36
    private(set) var closed = false
    private(set) var approaching = false
    private(set) var armed = false
    private(set) var value: Double?
    private var open = 0.0
    private var floor = 9.0
    private var since: TimeInterval?
    private var seen: TimeInterval = 0
    private var last: TimeInterval = 0

    /// Distância que já conta como pinça para esta mão, neste momento.
    private var limit: Double { max(enter, min(open * 0.4, enter + 0.1)) }

    mutating func update(_ distance: Double?, tucked: Bool, allowed: Bool, at time: TimeInterval) {
        let dt = min(max(time - last, 0), 0.2)
        last = time
        closed ? whileClosed(distance, at: time) : whileOpen(distance, tucked: tucked, allowed: allowed, dt: dt, at: time)
    }

    private mutating func whileClosed(_ distance: Double?, at time: TimeInterval) {
        guard let d = distance else {
            // Com a mão à vista, a ponta escondida quer dizer que a pinça continua.
            if time - seen > 1.2 { release() }
            return
        }
        seen = time
        value = d
        floor = min(floor, d)
        // Abrir é afastar em relação ao ponto mais fechado, para cliques rápidos e curtos contarem.
        let away = max(min(enter + 0.14, floor + 0.3), floor + 0.14)
        guard d > away else { since = nil; return }
        let start = since ?? time
        since = start
        if time - start >= 0.025 || d > away + 0.2 { release() }
    }

    private mutating func whileOpen(_ distance: Double?, tucked: Bool, allowed: Bool, dt: Double, at time: TimeInterval) {
        guard !tucked else {
            armed = false
            approaching = false
            open = 0
            since = nil
            return
        }
        guard let d = distance else {
            // A ponta sumiu atrás do polegar no meio da aproximação: é a própria pinça.
            guard armed, allowed, approaching, (value ?? 9) < enter + 0.25, time - seen < 0.2 else { since = nil; return }
            let start = since ?? time
            since = start
            if time - start >= 0.05 { close(value ?? enter, at: time) }
            return
        }
        // Só quando a mão de fato se fechou bastante. Oscilação do polegar não conta.
        approaching = d < enter + 0.3 && d < open * 0.65
        value = d
        seen = time
        open = max(d, open * exp(-dt / 1.5))
        if d > enter + 0.14 { armed = true }
        guard armed, allowed, d < limit else { since = nil; return }
        let start = since ?? time
        since = start
        // Bem fechado vale na hora. Perto do limite, espera confirmar.
        if d < enter * 0.6 || time - start >= 0.025 { close(d, at: time) }
    }

    private mutating func close(_ d: Double, at time: TimeInterval) {
        closed = true
        floor = d
        seen = time
        since = nil
        approaching = false
    }

    mutating func release() {
        closed = false
        armed = true
        since = nil
        open = enter + 0.2
    }
}

/// A mão que aponta: cursor, clique, arrasto e rolagem com três dedos.
struct PointerEngine {
    enum Mode: String { case none, hold, point, pinch, rightPinch, scroll, palm }

    static let palmHold = 0.6
    static let dropButtonAfter = 0.25
    static let disengageAfter = 1.5
    static let restAfter = 10.0
    static let clearView = 0.5
    // Quanto mais pontos na média, menos ruído da câmera.
    private static let knuckles: [Joint] = [.indexMCP, .middleMCP, .ringMCP, .littleMCP]
    private static let pointers: [Joint] = knuckles + [.indexPIP, .middlePIP]

    var settings = GestureSettings()
    private(set) var engaged = false
    private(set) var pressed = false
    private(set) var mode = Mode.none
    private(set) var palmProgress = 0.0
    private(set) var pinchDistance: Double?

    private var motion = HandMotion()
    private var steady = SteadyString()
    /// Movimento já decidido e ainda não entregue: sai aos poucos, para o passo ser regular.
    private var pending = CGPoint.zero
    private var pointing = false
    private var pointFrames = 0, foldFrames = 0
    private var strayed: TimeInterval?
    private var lastPoint: TimeInterval = -9
    private var dragging = false
    private var travel = CGPoint.zero
    private var lastSeen: TimeInterval?
    private var indexPinch = PinchDetector(), middlePinch = PinchDetector()
    private var callSince: TimeInterval?
    private var callLatched = false
    private var palmSince: TimeInterval?
    private var palmLatched = false
    private var threeFrames = 0
    private var lastUp: TimeInterval?
    private var clickCount = 0
    private var lastActive: TimeInterval = 0

    /// A palma em uso virou outro gesto: só volta a contar depois que ela fechar.
    mutating func latchPalm() {
        palmLatched = true
        palmSince = nil
        palmProgress = 0
    }

    /// Outra mão ou outra câmera: continua o estado, mas não compara posições.
    mutating func restartMotion() {
        motion = HandMotion()
        steady = SteadyString()
        pending = .zero
    }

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
        indexPinch.enter = settings.pinchEnter
        middlePinch.enter = settings.pinchEnter
        let clear = pose.quality >= Self.clearView
        let left = pose.thumbIndex, right = pose.thumbMiddle
        pinchDistance = left
        // Dois dedos juntos chegam quase iguais ao polegar. Vale o mais próximo, e na dúvida é o indicador.
        // Clicar vem depois de apontar. Mão apoiada no rosto ou na mesa não clica.
        let ready = engaged && (pointing || time - lastPoint < 2.5)
        let middleWins = (right ?? 9) + 0.1 < (left ?? -1)
        indexPinch.update(left, tucked: pose.indexTucked, allowed: ready && clear && !middleWins && !middlePinch.closed, at: time)
        middlePinch.update(right, tucked: pose.middleTucked,
                           allowed: ready && pose.quality >= 0.6 && !pose.indexTucked && middleWins && !indexPinch.closed && !pressed, at: time)

        // Enquanto os dedos se fecham, só os nós contam: o alvo não foge na hora do clique.
        let closing = indexPinch.approaching || middlePinch.approaching
        motion.firmness = settings.steadiness
        let (dx, dy, speed) = motion.step(pose, at: time, joints: pressed || closing ? Self.knuckles : Self.pointers)

        if motion.restarted {
            steady = SteadyString()
            pending = .zero
        }

        if pressed { return whilePressed(dx: dx, dy: dy, speed: speed, at: time) }
        // Uma leitura trocada por um instante, no meio do movimento, não interrompe o cursor.
        let other = (pose.isPalm || pose.isThree) && clear
        strayed = other ? strayed ?? time : nil
        let blip = pointing && other && time - (strayed ?? time) < 0.18
        if pose.isPalm && clear && !blip { return whilePalm(speed: speed, at: time) }
        palmSince = nil
        palmLatched = false
        palmProgress = 0
        guard engaged else { mode = .hold; return [] }

        if indexPinch.closed {
            pressed = true
            dragging = false
            travel = .zero
            mode = .pinch
            lastPoint = time
            clickCount = lastUp.map { time - $0 < 0.5 } == true && clickCount == 1 ? 2 : 1
            return [.down(count: clickCount)]
        }
        if middlePinch.closed {
            defer { mode = .rightPinch }
            return mode == .rightPinch ? [] : [.rightClick]
        }
        if mode == .rightPinch { mode = .hold }

        if pose.isCall && clear {
            mode = .hold
            let since = callSince ?? time
            callSince = since
            guard !callLatched, time - since >= 0.6 else { return [] }
            callLatched = true
            return [.siri]
        }
        callSince = nil
        callLatched = false

        threeFrames = pose.isThree && clear && !blip ? threeFrames + 1 : 0
        if threeFrames >= 2 || (mode == .scroll && pose.isThree) {
            pointing = false
            mode = .scroll
            let amount = -dy * 700 * settings.sensitivity
            return abs(amount) < 0.5 ? [] : [.scroll(amount)]
        }
        if mode == .scroll { mode = .hold }

        // Entra com dois dedos claros. Depois tolera leitura ruim e só sai quando o indicador recolhe.
        pointFrames = pose.isPointing && clear ? pointFrames + 1 : 0
        foldFrames = pose.indexTucked ? foldFrames + 1 : 0
        if pointFrames >= 2 { pointing = true }
        if foldFrames >= 3 { pointing = false }
        guard pointing else {
            mode = .hold
            pending = .zero
            return []
        }
        mode = .point
        lastPoint = time
        // Freia aos poucos conforme os dedos se fecham, para o alvo não fugir na hora do clique.
        let nearest = min(left ?? 9, right ?? 9)
        let calm = pose.indexTucked ? 0 : min(max((nearest - settings.pinchEnter) / 0.25, 0.1), 1)
        return move(dx * calm, dy * calm, speed * calm)
    }

    private mutating func move(_ rawX: Double, _ rawY: Double, _ intent: Double) -> [GestureEvent] {
        let (dx, dy) = steady.pull(rawX, rawY, intent: intent, firmness: settings.steadiness)
        // Devagar é preciso, depressa atravessa os monitores.
        let t = min(max((intent - 0.3) / 4.5, 0), 1)
        let gain = (170 + 1230 * t * t * (3 - 2 * t)) * settings.sensitivity
        pending = CGPoint(x: pending.x + dx * gain, y: pending.y + dy * gain)
        let a = IntentFilter.alpha(1.2 + 3 * intent, motion.dt)
        let out = CGPoint(x: pending.x * a, y: pending.y * a)
        guard hypot(out.x, out.y) > 0.05 else { return [] }
        pending = CGPoint(x: pending.x - out.x, y: pending.y - out.y)
        return [.move(dx: out.x, dy: out.y)]
    }

    private mutating func whilePressed(dx: Double, dy: Double, speed: Double, at time: TimeInterval) -> [GestureEvent] {
        guard indexPinch.closed else { return release(at: time) }
        // O clique fica parado até haver intenção clara de arrastar.
        if !dragging {
            travel = CGPoint(x: travel.x + dx, y: travel.y + dy)
            guard hypot(travel.x, travel.y) > 0.18 else { return [] }
            dragging = true
        }
        return move(dx, dy, speed)
    }

    private mutating func release(at time: TimeInterval) -> [GestureEvent] {
        pressed = false
        if indexPinch.closed { indexPinch.release() }
        mode = .hold
        lastUp = dragging ? nil : time
        dragging = false
        return [.up]
    }

    private mutating func whilePalm(speed: Double, at time: TimeInterval) -> [GestureEvent] {
        mode = .palm
        pointing = false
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
            indexPinch = PinchDetector()
            middlePinch = PinchDetector()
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
    private var pinch = PinchDetector()
    private var motion = HandMotion()
    private var started: TimeInterval = 0
    private var lastSeen: TimeInterval = 0
    private var travel = 0.0
    private var scrolling = false

    var pinched: Bool { pinch.closed }
    /// Fechando agora: o clique da outra mão espera um instante, porque pode ser zoom.
    var poised: Bool { !pinch.closed && pinch.armed && (pinch.approaching || (pinch.value ?? 9) < settings.pinchEnter + 0.2) }

    mutating func update(_ pose: HandPose?, at time: TimeInterval) -> [GestureEvent] {
        guard let pose else {
            if time - lastSeen > 0.35 { self = HelperEngine(settings: settings) }
            return []
        }
        lastSeen = time
        pinch.enter = settings.pinchEnter
        let was = pinch.closed
        pinch.update(pose.thumbIndex, tucked: pose.indexTucked,
                     allowed: pose.quality >= PointerEngine.clearView && !pose.middleTucked || !pose.indexTucked && pose.quality >= 0.6, at: time)
        let (_, dy, _) = motion.step(pose, at: time, joints: [.indexMCP, .middleMCP])
        if !was {
            if pinch.closed {
                started = time
                travel = 0
                scrolling = false
            }
            return []
        }
        guard pinch.closed else { return !scrolling && time - started < 0.6 ? [.rightClick] : [] }
        travel += dy
        if abs(travel) > 0.18 { scrolling = true }
        let amount = -dy * 900 * settings.sensitivity
        return scrolling && abs(amount) >= 0.5 ? [.scroll(amount)] : []
    }

    /// A pinça já serviu para o zoom: abrir a mão não vira clique direito.
    mutating func consume() { scrolling = true }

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
    private var pendingDown: (event: GestureEvent, time: TimeInterval)?
    private var span: Double?
    /// O clique desta pinça foi trocado por zoom: nada mais dela chega ao cursor.
    private var muted = false
    private var palmsSince: TimeInterval?
    private var palmsLatched = false

    var zooming: Bool { span != nil }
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
        let other = poses.indices.first { $0 != main }.map { poses[$0] }
        let bothPalms = pointer.engaged && !pointer.pressed && pose?.isPalm == true && other?.isPalm == true
        if bothPalms { pointer.latchPalm() }
        var events = pointer.update(pose, at: time)
        if let desktop = palms(bothPalms, at: time) { events.append(desktop) }

        let wasZooming = zooming
        if pointer.engaged && main != nil {
            let extra = helper.update(other, at: time)
            // Com o botão pressionado a outra mão só serve para o zoom.
            if !pointer.pressed && !wasZooming { events += extra }
        } else {
            helper = HelperEngine(settings: settings)
        }
        return zoom(events, pose, other, at: time)
    }

    /// Duas palmas abertas por um instante: mostra a mesa. Repetir traz as janelas de volta.
    private mutating func palms(_ both: Bool, at time: TimeInterval) -> GestureEvent? {
        guard both else {
            palmsSince = nil
            palmsLatched = false
            return nil
        }
        let since = palmsSince ?? time
        palmsSince = since
        guard !palmsLatched, time - since >= 0.7 else { return nil }
        palmsLatched = true
        return .showDesktop
    }

    /// As duas mãos em pinça: afastar amplia, aproximar reduz.
    /// Se a outra mão está pronta para pinçar, o clique espera um instante para não sair junto.
    private mutating func zoom(_ events: [GestureEvent], _ pose: HandPose?, _ other: HandPose?,
                               at time: TimeInterval) -> [GestureEvent] {
        if let last = span {
            guard pointer.pressed, helper.pinched, let pose, let other else {
                if !pointer.pressed || !helper.pinched {
                    span = nil
                    muted = pointer.pressed
                }
                return events.filter { $0 == .disengaged }
            }
            let now = Self.distance(pose, other)
            span = last + 0.5 * (now - last)
            let amount = log((last + 0.5 * (now - last)) / last)
            return abs(amount) < 0.0005 ? [] : [.zoom(amount * 1.6)]
        }
        if muted {
            muted = pointer.pressed && !helper.pinched
            if !helper.pinched || !pointer.pressed { return events.filter { $0 == .disengaged } }
            // A outra mão pinçou de novo: volta ao zoom.
            if let pose, let other { span = Self.distance(pose, other) }
            return []
        }
        if pointer.pressed, helper.pinched, let pose, let other, !events.contains(.up) {
            let started = pendingDown != nil || events.contains { if case .down = $0 { return true }; return false }
            pendingDown = nil
            helper.consume()
            span = Self.distance(pose, other)
            // Se o clique já saiu, solta antes de ampliar.
            return started ? [] : [.up]
        }
        var out: [GestureEvent] = []
        for event in events {
            if case .down = event, helper.poised {
                pendingDown = (event, time)
                continue
            }
            if let pending = pendingDown {
                out.append(pending.event)
                pendingDown = nil
            }
            out.append(event)
        }
        if let pending = pendingDown, time - pending.time > 0.15 || !pointer.pressed {
            out.append(pending.event)
            pendingDown = nil
        }
        return out
    }

    private static func distance(_ a: HandPose, _ b: HandPose) -> Double {
        max(hypot(a.center.x - b.center.x, a.center.y - b.center.y) / ((a.palm + b.palm) / 2), 0.2)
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
        if pointer.pressed && pendingDown == nil && span == nil && !muted { events.append(.up) }
        if pointer.engaged { events.append(.disengaged) }
        let keep = settings
        self = GestureEngine()
        settings = keep
        return events
    }
}
