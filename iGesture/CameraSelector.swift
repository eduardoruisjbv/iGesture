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
