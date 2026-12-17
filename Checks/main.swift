#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// Sem argumentos: mãos sintéticas. Com um .jsonl: repassa uma gravação real pelo motor atual.
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok    \(name)" : "FALHA \(name)")
    if !ok { failures += 1 }
}
var failures = 0
let aspect = 16.0 / 9

struct Fingers { var index = 2.2, middle = 2.2, ring = 0.8, little = 0.8 }

/// Monta uma mão com palma de 0,15 da altura. `turn` gira a mão, `depth` encurta os dedos como se apontassem para a câmera.
func hand(_ f: Fingers, x: Double = 0.6, y: Double = 0.6, pinch: Double = 1.2, pinchMiddle: Double? = nil,
          turn: Double = 0, depth: Double = 1, side: Side = .right, drop: Set<Joint> = []) -> Hand {
    let w = 0.15
    var p: [Joint: CGPoint] = [.wrist: CGPoint(x: x + w / 2, y: y + 1.2 * w)]
    let rows: [(Joint, Joint, Joint, Double, Double)] = [
        (.indexMCP, .indexPIP, .indexTip, 0, f.index), (.middleMCP, .middlePIP, .middleTip, 0.33, f.middle),
        (.ringMCP, .ringPIP, .ringTip, 0.66, f.ring), (.littleMCP, .littlePIP, .littleTip, 1, f.little)]
    for (mcp, pip, tip, offset, s) in rows {
        let base = CGPoint(x: x + offset * w, y: y)
        p[mcp] = base
        p[pip] = CGPoint(x: base.x, y: y - 0.45 * w * depth)
        p[tip] = CGPoint(x: base.x, y: y - 0.45 * w * s * depth)
    }
    let target = pinchMiddle == nil ? p[.indexTip]! : p[.middleTip]!
    p[.thumbTip] = CGPoint(x: target.x - (pinchMiddle ?? pinch) * w, y: target.y)
    let points = p.filter { !drop.contains($0.key) }.map { joint, q -> HandLandmark in
        let dx = q.x - x, dy = q.y - y
        let r = CGPoint(x: x + dx * cos(turn) - dy * sin(turn), y: y + dx * sin(turn) + dy * cos(turn))
        return HandLandmark(joint: joint, position: CGPoint(x: 1 - r.x / aspect, y: r.y), confidence: 1)
    }
    return Hand(side: side, landmarks: points)
}

struct Rig {
    var engine = GestureEngine()
    var t = 0.0
    var source = "mac"
    mutating func run(_ seconds: Double, _ pose: (Double) -> [Hand]) -> [GestureEvent] {
        var out: [GestureEvent] = []
        let n = Int((seconds * 30).rounded())
        for k in 0..<n {
            out += engine.update(pose(Double(k) / Double(max(n - 1, 1))), aspect: aspect, source: source, at: t)
            t += 1.0 / 30
        }
        return out
    }
    mutating func still(_ seconds: Double, _ hands: Hand...) -> [GestureEvent] { run(seconds) { _ in hands } }
}
let two = Fingers()
let open = Fingers(ring: 2.2, little: 2.2)
let three = Fingers(ring: 2.2)
let fist = Fingers(index: -0.4, middle: -0.4, ring: -0.4, little: -0.4)
func travel(_ e: [GestureEvent]) -> (x: Double, y: Double) {
    e.reduce((0, 0)) { if case .move(let dx, let dy) = $1 { return ($0.0 + dx, $0.1 + dy) }; return $0 }
}
func scrolled(_ e: [GestureEvent]) -> Double { e.reduce(0) { if case .scroll(let d) = $1 { return $0 + d }; return $0 } }
func engagedRig() -> Rig {
    var r = Rig()
    _ = r.still(0.9, hand(open)); _ = r.still(0.3, hand(two))
    return r
}

if CommandLine.arguments.count > 1 {
    let text = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
    var engine = GestureEngine(), count: [String: Int] = [:], hands = [0, 0, 0], first = 0.0, last = 0.0, frames = 0
    for line in text.split(separator: "\n") {
        let f = try JSONDecoder().decode(RecordedFrame.self, from: Data(line.utf8))
        if frames == 0 { first = f.t }
        last = f.t; frames += 1; hands[min(f.allHands.count, 2)] += 1
        for e in engine.update(f.allHands, aspect: f.aspect, source: f.camera ?? "", at: f.t) {
            count[String(describing: e).components(separatedBy: "(")[0], default: 0] += 1
        }
    }
    print("quadros \(frames) (sem mão \(hands[0]), uma \(hands[1]), duas \(hands[2])), \(String(format: "%.1f", last - first)) s")
    for (k, v) in count.sorted(by: { $0.key < $1.key }) { print("\(k): \(v)") }
    exit(0)
}

// Ligar e desligar
var r = Rig()
check(r.run(1) { [hand(two, x: 0.5 + 0.2 * $0)] }.isEmpty, "desligado não gera eventos")
check(r.still(0.9, hand(open)) == [.engaged], "palma aberta liga uma vez")
check(r.still(2, hand(open)).isEmpty, "palma mantida não fica alternando")
_ = r.still(0.3, hand(two))
check(r.still(0.9, hand(open)) == [.disengaged], "palma aberta desliga")

// Variações de dois dedos
for (name, turn, depth) in [("para cima", 0.0, 1.0), ("inclinados à esquerda", -0.7, 1.0), ("deitados", -1.5, 1.0),
                            ("inclinados à direita", 0.7, 1.0), ("para a câmera", -0.4, 0.45)] {
    var v = engagedRig()
    _ = v.still(0.2, hand(fist))
    _ = v.still(0.6, hand(two, turn: turn, depth: depth))
    let m = travel(v.run(0.5) { [hand(two, x: 0.6 + 0.1 * $0, turn: turn, depth: depth)] })
    check(m.x > 100 && abs(m.y) < 15, "dois dedos \(name) movem (\(Int(m.x)) pt)")
}
r = engagedRig()
_ = r.still(0.2, hand(fist))
check(r.run(0.5) { [hand(Fingers(middle: 0.8), x: 0.6 + 0.1 * $0)] }.isEmpty, "um dedo só não começa a mover")
r = engagedRig()
check(travel(r.run(0.5) { [hand(Fingers(middle: 1.4), x: 0.6 + 0.1 * $0)] }).x > 100, "médio mal lido não interrompe o movimento")
_ = r.still(0.2, hand(fist, x: 0.7))
check(r.run(0.5) { [hand(fist, x: 0.7 - 0.1 * $0)] }.isEmpty, "punho fechado reposiciona sem mover nem clicar")
r = engagedRig()
let blink = r.run(0.5) { [hand(two, drop: Int($0 * 14) % 2 == 0 ? [.indexPIP] : [])] }
check(hypot(travel(blink).x, travel(blink).y) < 1, "ponto que some e volta não balança o cursor")
r = engagedRig()
let bottom = r.run(0.5) { [hand(two, y: 0.6 + 0.35 * $0, drop: $0 > 0.6 ? [.wrist] : [])] }
check(travel(bottom).y > 300 && r.engine.engaged, "desce até a borda sem cair")

// Clique e arrasto
r = engagedRig()
check(r.still(0.15, hand(two, pinch: 0.2)) == [.down(count: 1)], "pinça pressiona")
check(r.still(0.15, hand(two)) == [.up], "abrir solta")
check(r.still(0.1, hand(two, pinch: 0.2)) == [.down(count: 2)], "segunda pinça vira clique duplo")
_ = r.still(0.2, hand(two))
check(r.still(0.1, hand(two, pinch: 0.2)) == [.down(count: 1)], "terceira pinça recomeça a contagem")
r = engagedRig()
_ = r.still(0.2, hand(two, pinch: 0.2))
let drag = r.run(0.5) { [hand(two, x: 0.6 + 0.15 * $0, pinch: 0.2)] }
check(travel(drag).x > 100 && !drag.contains(.up), "arrasta segurando a pinça")
check(r.still(0.1).isEmpty, "falha de 0,1 s não solta o arrasto")
check(r.still(0.2) == [.up], "falha maior solta o botão")
check(r.engine.engaged, "e o controle continua ligado")
check(travel(r.still(0.2, hand(two, x: 0.3))).x == 0, "mão que volta em outro lugar não faz o cursor saltar")
check(r.still(1.8) == [.disengaged], "sem mão por 1,5 s desliga")
r = engagedRig()
check(r.still(0.4, hand(Fingers(middle: 1.5), pinchMiddle: 0.1)) == [.rightClick], "pinça com o médio dá um clique direito")
r = engagedRig()
let roll = r.run(0.6) { [hand(three, y: 0.6 - 0.1 * $0)] }
check(scrolled(roll) > 50 && travel(Array(roll.dropFirst(8))).y == 0, "três dedos rolam sem mover o cursor")

// Pinças como acontecem de verdade: o dedo curva aos poucos até o polegar
struct Style { var name: String; var others = 0.8; var contact = 0.12; var hide = false; var narrow = 1.0; var bend = 0.5; var frames = 5 }
/// `c` vai de 0, aberta, a 1, encostada. `finger` 0 é o indicador, 1 é o médio.
func natural(_ c: Double, _ st: Style, finger: Int = 0, x: Double = 0.6, y: Double = 0.6, side: Side = .right) -> Hand {
    let w = 0.15, flip = side == .left ? -1.0 : 1
    var p: [Joint: CGPoint] = [.wrist: CGPoint(x: 0.5 * w * st.narrow, y: 1.2 * w)]
    let names: [(Joint, Joint, Joint, Joint)] = [(.indexMCP, .indexPIP, .indexDIP, .indexTip), (.middleMCP, .middlePIP, .middleDIP, .middleTip),
                                                (.ringMCP, .ringPIP, .ringDIP, .ringTip), (.littleMCP, .littlePIP, .littleDIP, .littleTip)]
    let thumbOpen = CGPoint(x: -0.75 * w, y: -0.15 * w)
    for (k, (mcp, pip, dip, tip)) in names.enumerated() {
        let base = CGPoint(x: Double(k) * 0.33 * w * st.narrow, y: 0)
        let s = k == finger ? 2.2 : (k == 0 ? 2.2 : (k == 1 && finger == 0 ? 2.2 : st.others))
        p[mcp] = base
        var a = CGPoint(x: base.x, y: -0.45 * w), e = CGPoint(x: base.x, y: -0.45 * w * s)
        if k == finger {
            // Ponto de encontro à frente da palma
            let meet = CGPoint(x: base.x - 0.35 * w, y: -0.45 * w * (0.4 + st.bend))
            e = CGPoint(x: e.x + (meet.x - e.x) * c, y: e.y + (meet.y - e.y) * c)
            a = CGPoint(x: a.x + 0.1 * w * c, y: a.y - 0.05 * w * c)
            let target = CGPoint(x: e.x - st.contact * w, y: e.y)
            p[.thumbTip] = CGPoint(x: thumbOpen.x + (target.x - thumbOpen.x) * c, y: thumbOpen.y + (target.y - thumbOpen.y) * c)
        }
        p[pip] = a
        p[dip] = CGPoint(x: (a.x + e.x) / 2, y: (a.y + e.y) / 2 - 0.05 * w * c)
        p[tip] = e
    }
    if st.hide && c > 0.7 { p[names[finger].3] = nil }
    return Hand(side: side, landmarks: p.map { HandLandmark(joint: $0.key, position: CGPoint(x: 1 - (x + flip * $0.value.x) / aspect, y: y + $0.value.y), confidence: 0.9) })
}
extension Rig {
    mutating func pinch(_ st: Style, finger: Int = 0, hold: Int = 3) -> [GestureEvent] {
        var out = still(0.2, natural(0, st, finger: finger))
        for k in 1...st.frames { out += still(1.0 / 30, natural(Double(k) / Double(st.frames), st, finger: finger)) }
        out += still(Double(hold) / 30, natural(1, st, finger: finger))
        for k in 1...st.frames { out += still(1.0 / 30, natural(1 - Double(k) / Double(st.frames), st, finger: finger)) }
        return out + still(0.2, natural(0, st, finger: finger))
    }
}
func actions(_ e: [GestureEvent]) -> [GestureEvent] { e.filter { if case .move = $0 { return false }; return true } }
let styles = [Style(name: "com os outros dedos fechados"), Style(name: "com os outros dedos abertos", others: 2.2),
              Style(name: "com o dedo bem curvado", bend: 0.25), Style(name: "com a ponta escondida", hide: true),
              Style(name: "com a mão de lado", narrow: 0.35), Style(name: "sem encostar de todo", contact: 0.3),
              Style(name: "rápida", frames: 2), Style(name: "lenta", frames: 12)]
for st in styles {
    var v = engagedRig()
    _ = v.still(0.2, natural(0, st))
    let left = v.pinch(st, hold: st.name == "rápida" ? 1 : 3)
    check(actions(left) == [.down(count: 1), .up], "clique \(st.name)")
    let slip = travel(left)
    check(hypot(slip.x, slip.y) < 30, "   alvo firme durante o clique (\(Int(hypot(slip.x, slip.y))) pt)")
    var u = engagedRig()
    _ = u.still(0.2, natural(0, st, finger: 1))
    if !st.hide { check(actions(u.pinch(st, finger: 1)) == [.rightClick], "clique secundário \(st.name)") }
}
r = engagedRig()
check(actions(r.still(0.3, hand(fist, pinch: 0.15)) + r.still(0.3, hand(two))).isEmpty, "fechar o punho com o polegar por cima não clica")

// Duas mãos
func helper(_ pinch: Double, y: Double = 0.6) -> Hand { hand(Fingers(index: 1.4, ring: 2.2, little: 2.2), x: 1.2, y: y, pinch: pinch, side: .left) }
r = engagedRig()
_ = r.still(0.3, hand(two), helper(1.2))
check(r.still(0.2, hand(two), helper(0.2)).isEmpty, "pinça da outra mão espera para decidir")
check(r.still(0.2, hand(two), helper(1.2)) == [.rightClick], "pinça rápida da outra mão é clique direito")
_ = r.still(0.2, hand(two), helper(0.2))
let both = r.run(0.5) { [helper(0.2, y: 0.6 - 0.1 * $0), hand(two, x: 0.6 + 0.1 * $0)] }
check(scrolled(both) > 50 && travel(both).x > 100, "uma mão move enquanto a outra rola, em qualquer ordem")
check(!r.still(0.2, hand(two, x: 0.7), helper(1.2, y: 0.5)).contains(.rightClick), "rolar não termina em clique direito")
// Zoom e mesa
func zoomed(_ e: [GestureEvent]) -> Double { e.reduce(0) { if case .zoom(let z) = $1 { return $0 + z }; return $0 } }
for (name, lag) in [("ao mesmo tempo", 0), ("a direita antes", 5), ("a esquerda antes", -5)] {
    for st in [styles[0], styles[1], styles[3], styles[4]] {
        var v = engagedRig()
        func pair(_ k: Int, spread: Double) -> [Hand] {
            let a = min(max(Double(k) / 5, 0), 1), b = min(max(Double(k - lag) / 5, 0), 1)
            return [natural(a, st, x: 0.75 + spread), natural(b, st, x: 0.55 - spread, side: .left)]
        }
        _ = v.run(0.4) { _ in pair(-9, spread: 0) }
        var e: [GestureEvent] = []
        for k in -5..<14 { e += v.run(1.0 / 30) { _ in pair(k, spread: 0) } }
        let out = v.run(0.6) { pair(30, spread: 0.2 * $0) }
        for k in (-5..<14).reversed() { e += v.run(1.0 / 30) { _ in pair(k, spread: 0.2) } }
        let clicks = actions(e).filter { if case .zoom = $0 { return false }; return true }
        check(zoomed(out) > 0.4 && !clicks.contains(.rightClick) && clicks.count <= 2, "zoom pinçando \(name), \(st.name) (\(Int(exp(zoomed(out)) * 100))%) \(clicks.count > 2 ? "\(clicks)" : "")")
    }
}
// Zoom como as pessoas fazem: levantam as duas mãos, sem apontar antes, e a câmera falha de vez em quando
func twoHanded(_ st: Style, wait: Double, drop: (Int) -> Int?, swap: Bool = false, start: Double = 0) -> (zoom: Double, other: [GestureEvent]) {
    var v = engagedRig()
    func pair(_ c: Double, _ spread: Double, _ k: Int) -> [Hand] {
        var h = [natural(c, st, x: 0.85 + spread), natural(c, st, x: 0.55 - spread, side: .left)]
        if swap && k % 2 == 0 { h.reverse() }
        if let d = drop(k) { h.remove(at: d) }
        return h
    }
    _ = v.run(wait) { _ in pair(start, 0, 1) }
    var all: [GestureEvent] = [], k = 0
    func go(_ n: Int, _ c: (Double) -> Double, _ s: (Double) -> Double) {
        for i in 0..<n { let q = Double(i + 1) / Double(n); all += v.run(1.0 / 30) { _ in pair(c(q), s(q), k) }; k += 1 }
    }
    go(6, { max(start, $0) }, { _ in 0 }); go(6, { _ in 1 }, { _ in 0 }); go(24, { _ in 1 }, { 0.2 * $0 })
    go(6, { 1 - $0 }, { _ in 0.2 }); go(8, { _ in 0 }, { _ in 0.2 })
    return (zoomed(all), actions(all).filter { if case .zoom = $0 { return false }; return true })
}
let none: (Int) -> Int? = { _ in nil }
r = engagedRig()
_ = r.still(0.4, natural(0, styles[0], x: 0.85), natural(0, styles[0], x: 0.55, side: .left))
let hold = r.run(14) { _ in [0.85, 0.55].map { x in
    let h = natural(1, styles[0], x: x, side: x > 0.7 ? .right : .left)
    return Hand(side: h.side, landmarks: h.landmarks.map { HandLandmark(joint: $0.joint, position: CGPoint(x: $0.position.x + .random(in: -0.0017...0.0017), y: $0.position.y + .random(in: -0.003...0.003)), confidence: 0.9) })
} }
check(abs(zoomed(hold)) < 0.05 && !hold.contains(.disengaged), "mãos paradas em pinça por 14 s não ampliam nem desligam")
let curled = styles[0], spreadOut = styles[1]
for (name, result) in [
    ("depois de 4 s sem apontar", twoHanded(curled, wait: 4, drop: none)),
    ("com os dedos abertos, sem apontar", twoHanded(spreadOut, wait: 0.4, drop: none)),
    ("com as mãos trocando de ordem", twoHanded(curled, wait: 1, drop: none, swap: true)),
    ("perdendo uma mão por instantes", twoHanded(curled, wait: 1, drop: { $0 % 9 < 2 ? $0 % 2 : nil })),
    ("perdendo a mão por 0,3 s no meio", twoHanded(curled, wait: 1, drop: { (20..<29).contains($0) ? 1 : nil })),
    ("chegando já pinçadas", twoHanded(curled, wait: 1, drop: none, start: 1)),
    ("sem encostar de todo", twoHanded(Style(name: "", contact: 0.36), wait: 1, drop: none))
] {
    check(result.zoom > 0.3 && result.other.allSatisfy { $0 == .up || $0 == .down(count: 1) } && result.other.count <= 2,
          "zoom \(name) (\(Int(exp(result.zoom) * 100))%) \(result.other.isEmpty ? "" : "\(result.other)")")
}

r = engagedRig()
_ = r.still(0.3, hand(two), helper(1.2))
let both0 = r.still(0.2, hand(two, pinch: 0.2), helper(0.2))
check(both0.isEmpty, "duas pinças juntas não clicam")
let apart = r.run(0.6) { [hand(two, x: 0.6 - 0.2 * $0, pinch: 0.2), helper(0.2)] }
check(zoomed(apart) > 0.2 && travel(apart).x == 0, "afastar as mãos amplia (\(String(format: "%.0f", exp(zoomed(apart)) * 100))%)")
check(zoomed(r.run(0.6) { [hand(two, x: 0.4 + 0.3 * $0, pinch: 0.2), helper(0.2)] }) < -0.2, "aproximar reduz")
check(r.still(0.4, hand(two, x: 0.7), helper(1.2)).allSatisfy {
    switch $0 { case .move, .zoom: return true; default: return false }
}, "fim do zoom não clica")
r = engagedRig()
_ = r.still(0.3, hand(two), helper(1.2))
check(r.still(0.4, hand(two, pinch: 0.2), helper(1.2)) == [.down(count: 1)], "clique com a outra mão aberta ainda funciona")
check(r.still(0.2, hand(two), helper(1.2)) == [.up], "e solta normalmente")
r = engagedRig()
_ = r.still(0.3, hand(two), helper(1.2))
check(r.still(0.1, hand(two, pinch: 0.2), helper(1.2)) + r.still(0.2, hand(two), helper(1.2)) == [.down(count: 1), .up], "clique rápido não se perde")
r = engagedRig()
let palms = [hand(open), hand(open, x: 1.2, side: .left)]
check(r.run(1.5) { _ in palms } == [.showDesktop], "duas palmas mostram a mesa uma vez, sem desligar")
check(r.engine.engaged && r.still(0.3, hand(two)).isEmpty, "e o controle segue ligado")

r = engagedRig()
check(r.still(1, hand(two), hand(fist, x: 1.2, side: .left)).isEmpty, "mão fechada ao lado não faz nada")
_ = r.still(0.4, hand(fist), hand(two, x: 1.2, side: .left))
check(travel(r.run(0.5) { [hand(fist), hand(two, x: 1.2 + 0.1 * $0, side: .left)] }).x > 100, "a outra mão assume o cursor")

r = engagedRig()
_ = r.still(0.2, hand(fist))
let cropped = { (x: Double) -> Hand in
    Hand(side: .right, landmarks: hand(two, x: x).landmarks.map { HandLandmark(joint: $0.joint, position: $0.position, confidence: 0.4) })
}
check(r.run(0.6) { [cropped(0.6 + 0.1 * $0)] }.isEmpty, "mão mal vista não começa a mover")
r = engagedRig()
check(r.still(11, hand(two)) == [.disengaged], "mão parada por 10 s desliga sozinha")

r = engagedRig()
check(r.still(1.5, hand(Fingers(index: -0.4, middle: -0.4, ring: -0.4, little: 2.2))) == [.siri], "sinal de telefone chama a Siri uma vez")

// Câmeras
r = engagedRig()
r.source = "iphone"
check(travel(r.still(0.3, hand(two, x: 0.2, y: 0.3))).x == 0 && r.engine.engaged, "trocar de câmera não salta nem desliga")
var s = CameraSelector()
check(s.report("mac", quality: 0.8, hasHand: true, pressed: false, at: 0), "primeira câmera comanda")
check(!s.report("iphone", quality: 0.85, hasHand: true, pressed: false, at: 0.05), "câmera parecida não rouba o comando")
_ = s.report("mac", quality: 0, hasHand: false, pressed: true, at: 0.2)
check(s.report("iphone", quality: 0.5, hasHand: true, pressed: true, at: 0.2), "outra assume quando a atual perde a mão")
check(!s.report("mac", quality: 0.9, hasHand: true, pressed: true, at: 0.21), "não troca no meio do arrasto")
_ = s.report("mac", quality: 0.9, hasHand: true, pressed: false, at: 0.22)
check(s.report("mac", quality: 0.9, hasHand: true, pressed: false, at: 0.24), "vista bem melhor assume")

// Consumo
var plan = PowerPlan()
check(plan.update(engaged: true, palm: false, windowOpen: false, at: 0) == .full, "com a mão no controle trabalha por inteiro")
check(plan.update(engaged: false, palm: false, windowOpen: false, at: 3) == .watching, "logo depois de soltar fica atento")
check(plan.update(engaged: false, palm: false, windowOpen: false, at: 6) == .resting, "5 s depois repousa")
check(plan.update(engaged: false, palm: true, windowOpen: false, at: 60) == .watching, "palma à vista acorda na hora")
check(plan.update(engaged: false, palm: false, windowOpen: false, at: 62) == .resting, "alarme falso volta ao repouso")
var gate = MotionGate()
let scene = (0..<336).map { UInt8(80 + $0 % 60) }
_ = gate.open(scene, at: 0)
check(!gate.open(scene.map { $0 &+ UInt8.random(in: 0...5) }, at: 2), "ruído da câmera não conta como movimento")
var raised = scene
for i in 100..<106 { raised[i] = 200 }
check(gate.open(raised, at: 2.2) && gate.open(raised, at: 3.5), "levantar a mão acorda, e dá tempo de segurar a palma")
check(!gate.open(raised, at: 4), "sem mais movimento, para de procurar")
var typing = MotionGate()
var looks = 0, beat = scene
for k in 0..<300 {
    beat = scene
    for i in 250..<262 { beat[i] = k % 2 == 0 ? 60 : 200 }
    if typing.open(beat, at: Double(k) * 0.2), k >= 100 { looks += 1 }
}
check(looks <= 30, "digitar não mantém a busca por mãos ligada (\(looks) buscas em 40 s)")
for i in 100..<106 { beat[i] = 220 }
check(typing.open(beat, at: 60), "levantar a palma enquanto digita acorda na hora")
r = Rig()
var woke: [GestureEvent] = []
for k in 0..<6 { woke += r.engine.update([hand(open)], aspect: aspect, at: Double(k) * 0.4) }
check(woke == [.engaged], "a palma liga mesmo com poucas leituras por segundo")

// Monitores: principal no centro, MacBook à direita e mais baixo
let map = DisplayMap(screens: [
    Screen(name: "Principal", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), pointsPerMM: 3.2, scale: 2),
    Screen(name: "MacBook", frame: CGRect(x: 1920, y: 300, width: 1512, height: 982), pointsPerMM: 5, scale: 2)])
check(map.clamp(CGPoint(x: 2000, y: 500)) == CGPoint(x: 2000, y: 500), "passa para o monitor da direita")
check(map.clamp(CGPoint(x: 1940, y: 100)) == CGPoint(x: 1919, y: 100), "não some onde não há monitor")
check(map.clamp(CGPoint(x: 1500, y: 1200)) == CGPoint(x: 1500, y: 1079), "para na borda de baixo")
check(map.speed(at: CGPoint(x: 2000, y: 500)) > map.speed(at: .zero), "compensa a densidade do MacBook")

// Cursor na tela de 60 Hz com câmera de 30
func glide(_ show: (inout CursorMotion, Double) -> CGPoint) -> (jerk: Double, over: Double) {
    var m = CursorMotion(), next = 0.0, shown: [Double] = []
    func truth(_ t: Double) -> Double { let u = min(max((t - 0.3) / 0.6, 0), 1); return 700 * u * u * u * (10 - 15 * u + 6 * u * u) }
    m.reset(to: .zero, at: 0)
    for k in 1..<90 {
        let t = Double(k) / 60
        while next <= t { m.push(CGPoint(x: truth(next), y: 0), at: next); next += 1.0 / 30 }
        shown.append(Double(show(&m, t).x))
    }
    var sum = 0.0
    for i in 2..<shown.count { let d = shown[i] - 2 * shown[i - 1] + shown[i - 2]; sum += d * d }
    return ((sum / Double(shown.count)).squareRoot(), max(0, (shown.max() ?? 0) - 700))
}
let smooth = glide { $0.position(at: $1) }
check(smooth.jerk < 3 && smooth.over < 1, "cursor contínuo a 60 Hz (solavanco \(String(format: "%.1f", smooth.jerk)), excesso \(String(format: "%.1f", smooth.over)) pt)")

// Câmera e leitura no mesmo relógio: a leitura demora cada hora um tanto, o cursor não sente
func synced(_ useClock: Bool) -> Double {
    var m = CursorMotion(), clock = CameraClock(), k = 0, shown: [Double] = []
    let extra = [0.004, 0, 0.011, 0.002, 0.014, 0.001, 0.006, 0.018, 0.003]
    func truth(_ t: Double) -> Double { 300 * sin(2 * .pi * 0.6 * t) }
    for f in 1..<240 {
        let now = Double(f) / 60
        while Double(k) / 30 + 0.065 + extra[k % 9] <= now {
            let captured = Double(k) / 30, ready = captured + 0.065 + extra[k % 9]
            let stamp = clock.stamp(captured: captured, ready: ready)
            m.push(CGPoint(x: truth(captured), y: 0), at: useClock ? stamp : ready)
            k += 1
        }
        shown.append(Double(m.position(at: now).x))
    }
    var sum = 0.0
    for i in 62..<shown.count { let d = shown[i] - 2 * shown[i - 1] + shown[i - 2]; sum += d * d }
    return (sum / Double(shown.count - 62)).squareRoot()
}
check(synced(true) * 2 < synced(false), "relógio da câmera suaviza a leitura irregular (\(String(format: "%.1f contra %.1f", synced(true), synced(false))))")
var median = RunningMedian(start: 0.03)
for k in 0..<40 { median.add(k % 8 == 0 ? 0.2 : 0.033) }
check(median.value == 0.033, "engasgo isolado não altera a mediana")

// Texto
var lock = LineLock(y: 100, height: 20)
check((0...40).allSatisfy { lock.y(for: 100 + 12 * sin(Double($0))) == 100 }, "seleção não sai da linha com a mão oscilando")
check(lock.y(for: 121) == 120 && lock.y(for: 131) == 120 && lock.y(for: 158) == 160, "desce de linha em linha quando é de propósito")

// Ruído
var g = SystemRandomNumberGenerator()
r = engagedRig()
let noise = r.run(3) { _ in [Hand(side: .right, landmarks: hand(two).landmarks.map {
    HandLandmark(joint: $0.joint, position: CGPoint(x: $0.position.x + .random(in: -0.0015...0.0015, using: &g),
                 y: $0.position.y + .random(in: -0.002...0.002, using: &g)), confidence: 1) })] }
var pos = (0.0, 0.0), far = 0.0
for e in noise { if case .move(let dx, let dy) = e { pos = (pos.0 + dx, pos.1 + dy); far = max(far, hypot(pos.0, pos.1)) } }
check(far < 8 && noise.allSatisfy { if case .move = $0 { return true }; return false }, "mão parada com ruído fica estável (\(String(format: "%.1f", far)) pt)")

/// Tremor de braço no ar: rápido (7 e 9 Hz), balanço lento (0,6 e 1,3 Hz) e ruído da câmera em cada ponto.
func shaky(_ t: Double, x: Double = 0.6, y: Double = 0.6) -> Hand {
    func wave(_ p: Double) -> Double {
        0.15 * (0.012 * sin(2 * .pi * 9.3 * t + p) + 0.008 * sin(2 * .pi * 7.1 * t + 2 * p) + 0.025 * sin(2 * .pi * 1.3 * t + 3 * p) + 0.03 * sin(2 * .pi * 0.6 * t + p))
    }
    let h = hand(two, x: x + wave(1), y: y + wave(2.2))
    return Hand(side: .right, landmarks: h.landmarks.map {
        HandLandmark(joint: $0.joint, position: CGPoint(x: $0.position.x + .random(in: -0.0017...0.0017, using: &g),
                     y: $0.position.y + .random(in: -0.003...0.003, using: &g)), confidence: 1) })
}
r = engagedRig()
let tremor = r.run(8) { [shaky($0 * 8)] }
pos = (0.0, 0.0); far = 0
for e in tremor.dropFirst(10) { if case .move(let dx, let dy) = e { pos = (pos.0 + dx, pos.1 + dy); far = max(far, hypot(pos.0, pos.1)) } }
check(far < 6, "braço tremendo no ar por 8 s mexe pouco o cursor (\(String(format: "%.1f", far)) pt)")
r = engagedRig()
let line = r.run(3) { [shaky($0 * 3, x: 0.6 + 0.15 * 1.5 * $0)] }
var off = 0.0, reach = 0.0
for e in line { if case .move(let dx, let dy) = e { off += dy; reach = max(reach, abs(off)); } }
check(travel(line).x > 150 && reach < 12, "traço horizontal lento sai reto, mesmo tremendo (desvio \(String(format: "%.1f", reach)) pt em \(Int(travel(line).x)))")

// Um gesto real tem polegar oscilando e leituras trocadas de vez em quando
func stutter(_ body: (Int) -> Hand) -> Double {
    var v = engagedRig(), moves: [Double] = []
    for k in 0..<60 {
        let e = v.run(1.0 / 30) { _ in [body(k)] }
        moves.append(travel(e).x)
    }
    let steady = moves[30..<58]
    return Double(steady.filter { $0 < 0.35 * steady.reduce(0, +) / Double(steady.count) }.count)
}
let wobble = { (k: Int) -> Double in 0.9 + 0.12 * sin(Double(k) * 2.1) }
check(stutter { hand(two, x: 0.5 + 0.006 * Double($0), pinch: wobble($0)) } == 0, "polegar oscilando não picota o movimento")
check(stutter { hand(two, x: 0.5 + 0.0012 * Double($0), pinch: wobble($0)) } == 0, "movimento lento não prende e solta")
check(stutter { hand($0 % 11 < 3 ? three : ($0 % 17 < 3 ? open : two), x: 0.5 + 0.006 * Double($0)) } == 0, "leitura trocada por 3 quadros não para o cursor")
r = engagedRig()
let slow = travel(r.run(2) { [hand(two, x: 0.6 + 0.15 * 0.8 * $0)] }).x
check(slow > 90, "movimento lento e intencional passa (\(Int(slow)) pt)")
let steps = r.run(1) { _ in [hand(two, x: 0.72)] }
check(abs(travel(steps).x) < 25, "ao parar, o cursor assenta sem escorregar (\(Int(travel(steps).x)) pt)")

// Teste de alvos e gravação
var test = TargetTest(at: 0)
let area = CGSize(width: 600, height: 400)
test.handle(.down(count: 1), cursor: .zero, area: area, at: 1)
for target in TargetTest.targets {
    func at(_ c: CGPoint) -> CGPoint { CGPoint(x: c.x * 600, y: c.y * 400) }
    let events: [(GestureEvent, CGPoint)]
    switch target.kind {
    case .click: events = [(.down(count: 1), target.center), (.up, target.center)]
    case .double: events = [(.down(count: 1), target.center), (.up, target.center), (.down(count: 2), target.center)]
    case .right: events = [(.rightClick, target.center)]
    case .drag: events = [(.down(count: 1), target.center), (.up, target.destination!)]
    case .scroll: events = [(.scroll(-700), target.center)]
    }
    for (e, c) in events { test.handle(e, cursor: at(c), area: area, at: 2) }
}
check(test.current == nil && test.totalMisses == 1, "sequência de alvos completa, com um erro contado")
let record = RecordedFrame(t: 1, aspect: 1.33, camera: "mac", hands: [RecordedHand(hand(two)), RecordedHand(helper(1))], events: ["up"], engaged: true)
let copy = try JSONDecoder().decode(RecordedFrame.self, from: JSONEncoder().encode(record))
check(copy.allHands.count == 2 && copy.allHands[1].side == .left, "gravação lê o que escreveu")
let old = #"{"t":1,"aspect":1.3,"joints":{"wrist":[0.1,0.2,1]},"events":[],"engaged":false}"#
check(try JSONDecoder().decode(RecordedFrame.self, from: Data(old.utf8)).allHands.count == 1, "ainda lê gravações da versão anterior")
print(failures == 0 ? "CHECK_OK" : "\(failures) FALHAS")
exit(failures == 0 ? 0 : 1)
