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

/// Posição normalizada na imagem da câmera: origem no canto superior esquerdo, sem espelhar.
struct HandLandmark {
    let joint: Joint
    let position: CGPoint
    let confidence: Float
}
