#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// Sem argumentos: mão sintética. Com um .jsonl: repassa uma gravação real pelo motor atual.
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok    \(name)" : "FALHA \(name)")
    if !ok { failures += 1 }
}
var failures = 0

struct Fingers { var index = 2.2, middle = 0.8, ring = 0.8, little = 0.8 }

/// Monta uma mão com palma de 0,15 da altura da imagem.
func hand(_ f: Fingers, x: Double = 0.6, y: Double = 0.6, pinch: Double = 1.2, pinchMiddle: Double? = nil,
          drop: Set<Joint> = []) -> [HandLandmark] {
    let w = 0.15, a = 4.0 / 3
    var p: [Joint: CGPoint] = [.wrist: CGPoint(x: x + w / 2, y: y + 1.2 * w)]
    let rows: [(Joint, Joint, Joint, Double, Double)] = [
        (.indexMCP, .indexPIP, .indexTip, 0, f.index), (.middleMCP, .middlePIP, .middleTip, 0.33, f.middle),
        (.ringMCP, .ringPIP, .ringTip, 0.66, f.ring), (.littleMCP, .littlePIP, .littleTip, 1, f.little)]
    for (mcp, pip, tip, offset, s) in rows {
        let base = CGPoint(x: x + offset * w, y: y)
        p[mcp] = base
        p[pip] = CGPoint(x: base.x, y: y - 0.45 * w)
        p[tip] = CGPoint(x: base.x, y: y - 0.45 * w * s)
    }
    let target = pinchMiddle == nil ? p[.indexTip]! : p[.middleTip]!
    p[.thumbTip] = CGPoint(x: target.x - (pinchMiddle ?? pinch) * w, y: target.y)
    return p.filter { !drop.contains($0.key) }.map {
        HandLandmark(joint: $0.key, position: CGPoint(x: 1 - $0.value.x / a, y: $0.value.y), confidence: 1)
    }
}

struct Rig {
    var engine = GestureEngine()
    var t = 0.0
    mutating func run(_ seconds: Double, _ pose: (Double) -> [HandLandmark]) -> [GestureEvent] {
        var out: [GestureEvent] = []
        let n = Int((seconds * 30).rounded())
        for k in 0..<n {
            out += engine.update(pose(Double(k) / Double(max(n - 1, 1))), aspect: 4.0 / 3, at: t)
            t += 1.0 / 30
        }
        return out
    }
    mutating func still(_ seconds: Double, _ lm: [HandLandmark]) -> [GestureEvent] { run(seconds) { _ in lm } }
}
let point = Fingers()
let open = Fingers(index: 2.2, middle: 2.2, ring: 2.2, little: 2.2)
let two = Fingers(index: 2.2, middle: 2.2)
let fist = Fingers(index: 0.8)
func travel(_ e: [GestureEvent]) -> (x: Double, y: Double) {
    e.reduce((0, 0)) { if case .move(let dx, let dy) = $1 { return ($0.0 + dx, $0.1 + dy) }; return $0 }
}
func engagedRig() -> Rig {
    var r = Rig()
    _ = r.still(0.9, hand(open)); _ = r.still(0.3, hand(point))
    return r
}

if CommandLine.arguments.count > 1 {
    let text = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
    var engine = GestureEngine(), count: [String: Int] = [:], frames = 0, noHand = 0, first = 0.0, last = 0.0
    for line in text.split(separator: "\n") {
        let f = try JSONDecoder().decode(RecordedFrame.self, from: Data(line.utf8))
        if frames == 0 { first = f.t }
        last = f.t; frames += 1; if f.joints.isEmpty { noHand += 1 }
        for e in engine.update(f.landmarks, aspect: f.aspect, at: f.t) {
            count[String(describing: e).components(separatedBy: "(")[0], default: 0] += 1
        }
    }
    print("quadros \(frames), sem mão \(noHand), duração \(String(format: "%.1f", last - first)) s")
    for (k, v) in count.sorted(by: { $0.key < $1.key }) { print("\(k): \(v)") }
    exit(0)
}

var r = Rig()
check(r.run(1) { hand(point, x: 0.5 + 0.2 * $0) }.isEmpty, "desligado não gera eventos")
check(r.still(0.9, hand(open)) == [.engaged], "palma aberta liga uma vez")
check(r.still(2, hand(open)).isEmpty, "palma mantida não fica alternando")
_ = r.still(0.3, hand(point))
check(r.still(0.9, hand(open)) == [.disengaged], "palma aberta desliga")

r = engagedRig()
let right = travel(r.run(0.5) { hand(point, x: 0.6 + 0.1 * $0) })
check(right.x > 100 && abs(right.y) < 1, "mão para a direita move para a direita (\(Int(right.x)) pt)")
check(travel(r.run(0.5) { hand(point, x: 0.7, y: 0.6 + 0.1 * $0) }).y > 100, "mão para baixo move para baixo")
_ = r.still(0.2, hand(fist, x: 0.7, y: 0.7))
check(r.run(0.5) { hand(fist, x: 0.7 - 0.1 * $0, y: 0.7) }.isEmpty, "punho fechado reposiciona sem mover nem clicar")

r = engagedRig()
let bottom = r.run(0.5) { hand(point, y: 0.6 + 0.35 * $0, drop: $0 > 0.6 ? [.wrist] : []) }
check(travel(bottom).y > 300 && r.engine.engaged, "desce até a borda sem cair (\(Int(travel(bottom).y)) pt)")

r = engagedRig()
check(r.still(0.15, hand(point, pinch: 0.2)) == [.down(count: 1)], "pinça pressiona")
check(r.still(0.15, hand(point)) == [.up], "abrir solta")
check(r.still(0.1, hand(point, pinch: 0.2)) == [.down(count: 2)], "segunda pinça vira clique duplo")
_ = r.still(0.2, hand(point))
check(r.still(0.1, hand(point, pinch: 0.2)) == [.down(count: 1)], "terceira pinça recomeça a contagem")

r = engagedRig()
_ = r.still(0.2, hand(point, pinch: 0.2))
let drag = r.run(0.5) { hand(point, x: 0.6 + 0.15 * $0, pinch: 0.2) }
check(travel(drag).x > 100 && !drag.contains(.up), "arrasta segurando a pinça")
check(r.still(0.1, []).isEmpty, "falha de 0,1 s não solta o arrasto")
check(r.still(0.2, []) == [.up], "falha maior solta o botão")
check(r.engine.engaged, "e o controle continua ligado")
let back = r.still(0.2, hand(point, x: 0.3))
check(travel(back).x == 0, "mão que volta em outro lugar não faz o cursor saltar")
check(r.still(1.8, []) == [.disengaged], "sem mão por 1,5 s desliga")

r = engagedRig()
check(!r.still(1, hand(point, pinchMiddle: 0.1)).contains(.rightClick), "polegar no médio dobrado não é clique direito")
_ = r.still(0.2, hand(two, pinch: 1.2))
check(r.still(0.4, hand(Fingers(index: 2.2, middle: 1.5), pinchMiddle: 0.1)) == [.rightClick], "pinça com o médio dá um clique direito")

r = engagedRig()
_ = r.still(0.2, hand(two))
let scroll = r.run(0.5) { hand(two, y: 0.6 - 0.1 * $0) }
check(!scroll.isEmpty && scroll.allSatisfy { if case .scroll(let d) = $0 { return d > 0 }; return false }, "dois dedos rolam sem mover o cursor")

var g = SystemRandomNumberGenerator()
r = engagedRig()
let noise = r.run(3) { _ in hand(point).map {
    HandLandmark(joint: $0.joint, position: CGPoint(x: $0.position.x + .random(in: -0.002...0.002, using: &g),
                 y: $0.position.y + .random(in: -0.002...0.002, using: &g)), confidence: 1) } }
var pos = (0.0, 0.0), far = 0.0
for e in noise { if case .move(let dx, let dy) = e { pos = (pos.0 + dx, pos.1 + dy); far = max(far, hypot(pos.0, pos.1)) } }
check(far < 8 && noise.allSatisfy { if case .move = $0 { return true }; return false }, "mão parada com ruído fica estável (\(String(format: "%.1f", far)) pt)")

var test = TargetTest(at: 0)
let area = CGSize(width: 600, height: 400)
test.handle(.down(count: 1), cursor: .zero, area: area, at: 1)
check(test.misses == 1 && test.steps.isEmpty, "clique fora conta erro")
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
check(test.current == nil && test.totalMisses == 1, "sequência de alvos completa")
let line = RecordedFrame(t: 1, aspect: 1.33, joints: ["wrist": [0.1, 0.2, 1]], events: ["up"], engaged: true, latencyMs: nil)
let copy = try JSONDecoder().decode(RecordedFrame.self, from: JSONEncoder().encode(line))
check(copy.landmarks.count == 1, "gravação lê o que escreveu")
print(failures == 0 ? "CHECK_OK" : "\(failures) FALHAS")
exit(failures == 0 ? 0 : 1)
