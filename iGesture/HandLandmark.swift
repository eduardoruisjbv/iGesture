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

    init?(_ hand: Hand, aspect: Double) {
        var p: [Joint: CGPoint] = [:]
        for l in hand.landmarks where l.confidence >= 0.3 {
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
        thumbIndex = distance(.thumbTip, .indexTip).map { $0 / size }
        thumbMiddle = distance(.thumbTip, .middleTip).map { $0 / size }
    }

    var isPalm: Bool {
        index == .out && middle == .out && ring == .out && little == .out && (thumbIndex ?? 0) > 0.6
    }
    /// Dois dedos para fora, juntos ou em V, em qualquer direção, com o polegar como for.
    var isPointing: Bool { index == .out && middle == .out && ring != .out && little != .out }
    var isThree: Bool { index == .out && middle == .out && ring == .out && little == .folded }
}
