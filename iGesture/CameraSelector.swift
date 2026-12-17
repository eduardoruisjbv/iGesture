#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Escolhe qual câmera comanda. Uma por vez: troca quando a atual perde a mão ou outra vê bem melhor.
struct CameraSelector {
    private(set) var active: String?
    private var seen: TimeInterval = -1
    private var quality = 0.0
    private var better = 0

    /// Devolve true quando este quadro deve ir para o motor de gestos.
    mutating func report(_ id: String, quality q: Double, hasHand: Bool, pressed: Bool, at time: TimeInterval) -> Bool {
        if active == nil || active == id {
            active = id
            if hasHand { seen = time; quality = q }
            return true
        }
        guard hasHand else { return false }
        let lost = time - seen > 0.1
        better = q > quality + 0.15 ? better + 1 : 0
        // No meio de um arrasto, só troca se a câmera atual perdeu a mão.
        guard lost || (better >= 3 && !pressed) else { return false }
        active = id
        seen = time
        quality = q
        better = 0
        return true
    }

    mutating func remove(_ id: String) {
        if active == id { self = CameraSelector() }
    }
}

/// Quanto o app trabalha em cada momento. Só gasta de verdade com a mão no controle.
struct PowerPlan {
    enum Tier: String { case full = "em uso", watching = "atento", resting = "repouso" }

    static let lingers = 5.0
    private(set) var tier = Tier.watching
    private var lastUse: TimeInterval?
    private var lastPalm: TimeInterval = -99

    /// `palm` é uma mão quase aberta, o começo do gesto que liga o controle.
    mutating func update(engaged: Bool, palm: Bool, windowOpen: Bool, at time: TimeInterval) -> Tier {
        if engaged || lastUse == nil { lastUse = time }
        if palm { lastPalm = time }
        if engaged {
            tier = .full
        } else if windowOpen || time - lastUse! < Self.lingers || time - lastPalm < 1.5 {
            tier = .watching
        } else {
            tier = .resting
        }
        return tier
    }
}

/// Percebe movimento comparando uma miniatura de 24 por 14 da imagem. Custa quase nada perto de procurar mãos.
/// Aprende onde algo sempre se mexe, como as mãos no teclado, e só reage na hora ao que é novo.
struct MotionGate {
    static let columns = 24, rows = 14
    private var last: [UInt8] = []
    /// De 0 a 1, quanto cada bloco vem mudando nos últimos segundos.
    private var habit: [Double] = []
    private var moved: TimeInterval = -99
    private var looked: TimeInterval = -99

    /// Devolve true quando vale a pena procurar mãos: por 1,5 s depois de um movimento novo,
    /// e uma vez a cada 1,5 s enquanto só houver movimento habitual.
    mutating func open(_ thumb: [UInt8], at time: TimeInterval) -> Bool {
        defer { last = thumb }
        guard !thumb.isEmpty, last.count == thumb.count else {
            habit = Array(repeating: 0, count: thumb.count)
            moved = time
            looked = time
            return true
        }
        var changed = 0, fresh = 0
        for i in thumb.indices {
            let moves = abs(Int(thumb[i]) - Int(last[i])) > 9
            if moves {
                changed += 1
                if habit[i] < 0.25 { fresh += 1 }
            }
            habit[i] += ((moves ? 1 : 0) - habit[i]) * 0.03
        }
        if fresh >= 3 { moved = time }
        guard time - moved < 1.5 || (changed >= 3 && time - looked >= 1.5) else { return false }
        looked = time
        return true
    }
}
