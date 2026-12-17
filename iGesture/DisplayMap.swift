#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

struct Screen: Equatable {
    let name: String
    /// Coordenadas globais do macOS: origem no canto superior esquerdo do monitor principal.
    let frame: CGRect
    let pointsPerMM: Double
    let scale: Double
}

/// Os monitores como estão arrumados nos Ajustes do Sistema.
struct DisplayMap: Equatable {
    var screens: [Screen] = []

    func screen(at point: CGPoint) -> Screen? { screens.first { $0.frame.contains(point) } }

    /// Passa livre entre monitores encostados. Fora deles, desliza para o ponto visível mais próximo.
    func clamp(_ point: CGPoint) -> CGPoint {
        if screen(at: point) != nil { return point }
        var best = point, distance = Double.infinity
        for s in screens {
            let q = CGPoint(x: min(max(point.x, s.frame.minX), s.frame.maxX - 1),
                            y: min(max(point.y, s.frame.minY), s.frame.maxY - 1))
            let d = Double(hypot(q.x - point.x, q.y - point.y))
            if d < distance { best = q; distance = d }
        }
        return best
    }

    /// Mantém a mesma velocidade física em monitores com densidades diferentes.
    func speed(at point: CGPoint) -> Double {
        guard let density = screen(at: point)?.pointsPerMM, density > 0 else { return 1 }
        return min(max(density / 3.6, 0.6), 1.8)
    }

    var bounds: CGRect { screens.dropFirst().reduce(screens.first?.frame ?? .zero) { $0.union($1.frame) } }
}

/// Selecionar texto com a mão no ar: o cursor corre solto na horizontal e só troca de linha
/// quando o movimento vertical passa de 70% da altura dela.
struct LineLock {
    let height: Double
    private let start: Double
    private var line = 0.0

    init(y: Double, height: Double) {
        start = y
        self.height = min(max(height, 10), 80)
    }

    mutating func y(for raw: Double) -> Double {
        let offset = (raw - start) / height - line
        if abs(offset) > 0.7 { line += offset.rounded() }
        return start + line * height
    }
}
