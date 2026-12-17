#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Pontos da mão, sem depender do Vision. Assim a lógica roda em testes e em gravações.
enum Joint: String, Codable, CaseIterable {
    case wrist
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

enum Side: String, Codable { case left, right }

/// Posição normalizada na imagem da câmera: origem no canto superior esquerdo, sem espelhar.
struct HandLandmark {
    let joint: Joint
    let position: CGPoint
    let confidence: Float
}

struct Hand {
    var side: Side?
    let landmarks: [HandLandmark]

    /// 0...1. Cai quando faltam pontos ou a mão encosta na borda da imagem.
    var quality: Double {
        landmarks.reduce(0) { sum, l in
            let inside = (0.03...0.97).contains(l.position.x) && (0.03...0.97).contains(l.position.y)
            return sum + Double(l.confidence) * (inside ? 1 : 0.5)
        } / Double(Joint.allCases.count)
    }
}

/// Leitura da pose: quais dedos estão para fora e onde está o polegar.
struct HandPose {
    enum Finger { case out, folded, unsure }

    let side: Side?
    /// Mão cortada pela borda ou mal vista fica abaixo de 0,5 e não inicia nada.
    let quality: Double
    let points: [Joint: CGPoint]
    let palm: Double
    let center: CGPoint
    let index, middle, ring, little: Finger
    /// Distância do polegar ao indicador e ao médio, em larguras de palma.
    let thumbIndex, thumbMiddle: Double?
    /// Ponta recolhida contra a palma, como no punho. Dedo curvado para pinçar não conta.
    let indexTucked, middleTucked: Bool

    init?(_ hand: Hand, aspect: Double) {
        var p: [Joint: CGPoint] = [:]
        var tips: [Joint: CGPoint] = [:]
        for l in hand.landmarks {
            // Na pinça um dedo cobre o outro e a confiança cai. Para medir a pinça, aceita menos.
            if l.confidence >= 0.12 { tips[l.joint] = CGPoint(x: (1 - l.position.x) * aspect, y: l.position.y) }
            guard l.confidence >= 0.3 else { continue }
            // Espelha e usa a mesma unidade nos dois eixos, senão a distância muda com o ângulo da mão.
            p[l.joint] = CGPoint(x: (1 - l.position.x) * aspect, y: l.position.y)
        }
        func distance(_ a: Joint, _ b: Joint) -> Double? {
            guard let a = p[a], let b = p[b] else { return nil }
            return hypot(a.x - b.x, a.y - b.y)
        }
        let size = max(distance(.indexMCP, .littleMCP) ?? 0, 0.8 * (distance(.wrist, .middleMCP) ?? 0))
        guard let i = p[.indexMCP], let m = p[.middleMCP], size > 0.03 else { return nil }
        /// Duas pistas: quanto o dedo estica além do nó, e se a ponta está mais longe do pulso que o meio do dedo.
        /// A segunda segura a leitura quando o dedo aponta para a câmera.
        func finger(_ tip: Joint, _ pip: Joint, _ mcp: Joint) -> Finger {
            guard let whole = distance(tip, mcp), let first = distance(pip, mcp), first > 0.003 else { return .unsure }
            let stretch = whole / first
            var reach: Double?
            if let t = distance(tip, .wrist), let k = distance(pip, .wrist), k > 0.003 { reach = t / k }
            if stretch < 1.15 || (reach ?? 1) < 0.92 { return .folded }
            if stretch > 1.6 && (reach ?? 1.1) > 1 { return .out }
            if stretch > 1.25 && (reach ?? 1) > 1.12 { return .out }
            return .unsure
        }
        side = hand.side
        quality = hand.quality
        points = p
        palm = size
        center = CGPoint(x: (i.x + m.x) / 2, y: (i.y + m.y) / 2)
        index = finger(.indexTip, .indexPIP, .indexMCP)
        middle = finger(.middleTip, .middlePIP, .middleMCP)
        ring = finger(.ringTip, .ringPIP, .ringMCP)
        little = finger(.littleTip, .littlePIP, .littleMCP)
        func gap(_ a: Joint, _ b: Joint) -> Double? {
            guard let a = tips[a], let b = tips[b] else { return nil }
            return hypot(a.x - b.x, a.y - b.y)
        }
        // Com a mão de lado a palma encurta na imagem. O comprimento dos dedos corrige a escala.
        func length(_ a: Joint, _ b: Joint, _ c: Joint, _ d: Joint) -> Double {
            guard let x = gap(a, b), let y = gap(b, c), let z = gap(c, d) else { return 0 }
            return x + y + z
        }
        let reach = max(size, 0.7 * length(.indexMCP, .indexPIP, .indexDIP, .indexTip),
                        0.65 * length(.middleMCP, .middlePIP, .middleDIP, .middleTip))
        /// Do polegar ao trecho final do dedo: vale encostar na ponta ou na lateral dela.
        func pinch(_ tip: Joint, _ dip: Joint) -> Double? {
            guard let t = tips[.thumbTip], let a = tips[tip] else { return nil }
            let b = tips[dip].map { CGPoint(x: a.x + 0.6 * ($0.x - a.x), y: a.y + 0.6 * ($0.y - a.y)) } ?? a
            let dx = b.x - a.x, dy = b.y - a.y, long = dx * dx + dy * dy
            let k = long > 0 ? min(max(((t.x - a.x) * dx + (t.y - a.y) * dy) / long, 0), 1) : 0
            return hypot(t.x - a.x - k * dx, t.y - a.y - k * dy) / reach
        }
        func tucked(_ tip: Joint, _ pip: Joint, _ mcp: Joint) -> Bool {
            guard let whole = gap(tip, mcp), let first = gap(pip, mcp), first > 0.003 else { return false }
            let out = gap(tip, .wrist).flatMap { t in gap(pip, .wrist).map { t / max($0, 0.003) } } ?? 0.8
            return whole / first < 1.15 && whole / reach < 0.55 && out < 0.92
        }
        thumbIndex = pinch(.indexTip, .indexDIP)
        thumbMiddle = pinch(.middleTip, .middleDIP)
        indexTucked = tucked(.indexTip, .indexPIP, .indexMCP)
        middleTucked = tucked(.middleTip, .middlePIP, .middleMCP)
    }

    var isPalm: Bool {
        index == .out && middle == .out && ring == .out && little == .out && (thumbIndex ?? 0) > 0.6
    }
    /// Começo de uma palma, para acordar cedo.
    var looksOpen: Bool { index == .out && middle == .out && ring == .out }
    /// Dois dedos para fora, juntos ou em V, em qualquer direção, com o polegar como for.
    var isPointing: Bool { index == .out && middle == .out && ring != .out && little != .out }
    /// Só polegar e mínimo para fora, o sinal de telefone.
    var isCall: Bool {
        guard little == .out, index == .folded, middle == .folded, ring != .out, let t = points[.thumbTip],
              let m = points[.middleMCP] else { return false }
        return hypot(t.x - m.x, t.y - m.y) / palm > 0.75
    }
    var isThree: Bool { index == .out && middle == .out && ring == .out && little == .folded }
}
