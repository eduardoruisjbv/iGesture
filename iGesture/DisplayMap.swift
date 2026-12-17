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

/// Leva leituras irregulares da câmera ao ritmo da tela.
/// Mostra a posição de 0,6 quadro atrás: quase sempre entre duas leituras reais, o que dá movimento contínuo.
/// O trecho que falta é previsto, e a previsão some quando a mão freia, para o cursor não passar do ponto.
struct CursorMotion {
    private var samples: [(t: Double, p: CGPoint)] = []
    private var interval = 1.0 / 30

    mutating func reset(to point: CGPoint, at time: Double) { samples = [(time, point)] }

    mutating func push(_ point: CGPoint, at time: Double) {
        if let last = samples.last {
            let dt = time - last.t
            guard dt > 0.001 else { samples[samples.count - 1].p = point; return }
            if dt < 0.12 { interval += 0.1 * (dt - interval) } else { samples = [(time - interval, last.p)] }
        }
        samples.append((time, point))
        if samples.count > 4 { samples.removeFirst() }
    }

    func position(at time: Double) -> CGPoint {
        guard let last = samples.last else { return .zero }
        let t = time - 0.6 * interval
        guard samples.count > 1 else { return last.p }
        if t <= last.t {
            for i in stride(from: samples.count - 1, to: 0, by: -1) where t >= samples[i - 1].t {
                let a = samples[i - 1], b = samples[i], k = CGFloat((t - a.t) / (b.t - a.t))
                return CGPoint(x: a.p.x + (b.p.x - a.p.x) * k, y: a.p.y + (b.p.y - a.p.y) * k)
            }
            return samples[0].p
        }
        guard samples.count > 2 else { return last.p }
        let a = samples[samples.count - 3], b = samples[samples.count - 2]
        let v0 = CGPoint(x: (b.p.x - a.p.x) / (b.t - a.t), y: (b.p.y - a.p.y) / (b.t - a.t))
        let v1 = CGPoint(x: (last.p.x - b.p.x) / (last.t - b.t), y: (last.p.y - b.p.y) / (last.t - b.t))
        guard v0.x * v1.x + v0.y * v1.y > 0 else { return last.p }
        let trust = min(1, hypot(v1.x, v1.y) / hypot(v0.x, v0.y))
        let ahead = CGFloat(min(t - last.t, interval)) * trust * trust
        return CGPoint(x: last.p.x + v1.x * ahead, y: last.p.y + v1.y * ahead)
    }

    /// Nada mais a mostrar até a próxima leitura.
    func settled(at time: Double) -> Bool {
        guard let last = samples.last else { return true }
        return time - last.t > 0.15
    }
}
