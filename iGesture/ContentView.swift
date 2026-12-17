import SwiftUI
import Vision

struct ContentView: View {
    @ObservedObject var camera: CameraService

    private var active: Bool {
        switch camera.state {
        case .requesting, .starting, .running: return true
        default: return false
        }
    }

    private var status: String {
        switch camera.state {
        case .idle: return "Câmera desligada"
        case .requesting: return "Aguardando permissão para a câmera"
        case .stopping: return "Desligando câmera…"
        case .starting: return "Iniciando câmera…"
        case .running:
            guard camera.frame != nil else { return "Aguardando a primeira imagem…" }
            if camera.paused { return "Gestos pausados · Câmera ativa" }
            return camera.point == nil ? "Mostre a mão inteira à câmera" : "Mão detectada"
        case .denied: return "Acesso à câmera negado. Autorize em Ajustes do Sistema > Privacidade e Segurança > Câmera."
        case .restricted: return "O acesso à câmera está restrito neste Mac."
        case .failed(let message): return message
        }
    }

    private var feedback: String {
        switch camera.action {
        case .move: return "Ponteiro"
        case .pinch: return "Pinça"
        case .click: return "Último gesto · Clique esquerdo"
        case .rightClick: return "Clique direito"
        case .drag: return "Arrastando"
        case .release: return "Último gesto · Soltou"
        case .scroll(let delta): return delta == 0 ? "Rolagem" : (delta > 0 ? "Rolagem ↑" : "Rolagem ↓")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("iGesture").font(.largeTitle.bold())
                    Text(camera.global ? "Controle do Mac ativo" : "Prévia local")
                        .foregroundStyle(camera.global ? Color.orange : Color.secondary)
                }
                Spacer()
                if camera.state == .running {
                    if camera.paused {
                        Button("Retomar prévia") { camera.resume() }
                    } else {
                        Button("Pausar (Esc)") { camera.pause() }
                    }
                }
                Button(active ? "Parar câmera" : "Iniciar câmera") {
                    if active { camera.stop() } else { camera.start() }
                }
                .disabled(camera.state == .stopping)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            GeometryReader { geometry in
                ZStack {
                    RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.9))
                    if let frame = camera.frame, camera.state == .running {
                        let imageSize = CGSize(width: frame.image.width, height: frame.image.height)
                        let scale = min(geometry.size.width / imageSize.width, geometry.size.height / imageSize.height)
                        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
                        ZStack {
                            Image(decorative: frame.image, scale: 1).resizable().frame(width: size.width, height: size.height)
                            HandOverlay(landmarks: frame.landmarks).frame(width: size.width, height: size.height)
                        }
                        .scaleEffect(x: -1, y: 1)
                        .overlay {
                            if let point = camera.point, !camera.paused {
                                Circle().fill(camera.global ? Color.orange : Color.yellow)
                                    .overlay(Circle().stroke(.black, lineWidth: 2))
                                    .frame(width: 18, height: 18)
                                    .position(x: point.x * size.width, y: point.y * size.height)
                                    .allowsHitTesting(false)
                            }
                        }
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "hand.raised").font(.system(size: 38))
                            Text(active || camera.state == .stopping ? "Aguarde…" : "Prévia desativada")
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                        }.foregroundStyle(.white.opacity(0.7))
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .frame(minHeight: 280)
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(camera.state == .running ? Color.green : Color.secondary).frame(width: 8, height: 8).padding(.top, 5)
                Text(status).font(.callout)
                Spacer()
                if camera.point != nil && !camera.paused {
                    Text(feedback).font(.callout.bold())
                }
            }
            if let notice = camera.notice {
                Text(notice).font(.callout).foregroundStyle(.orange)
            }
            HStack {
                Text("Processamento local · Sem gravação")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if camera.global {
                    Button("Voltar à prévia local") { camera.disableGlobal() }
                } else {
                    Button("Testei a prévia · Ativar controle do Mac") { camera.enableGlobal() }
                        .disabled(camera.state != .running || camera.paused || camera.point == nil)
                }
            }
        }
        .padding(24)
        .frame(minWidth: 580, minHeight: 480)
        .onExitCommand {
            if camera.state == .running { camera.pause() }
            else if active { camera.stop() }
        }
    }
}

private struct HandOverlay: View {
    static let minimumConfidence: Float = 0.3
    let landmarks: [HandLandmark]
    private let fingers: [[VNHumanHandPoseObservation.JointName]] = [
        [.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip],
        [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
        [.wrist, .middleMCP, .middlePIP, .middleDIP, .middleTip],
        [.wrist, .ringMCP, .ringPIP, .ringDIP, .ringTip],
        [.wrist, .littleMCP, .littlePIP, .littleDIP, .littleTip]
    ]

    var body: some View {
        Canvas { context, size in
            let points = landmarks.filter { $0.confidence >= Self.minimumConfidence }
            func point(_ landmark: HandLandmark) -> CGPoint {
                CGPoint(x: landmark.position.x * size.width, y: landmark.position.y * size.height)
            }
            for finger in fingers {
                for (a, b) in zip(finger, finger.dropFirst()) {
                    if let start = points.first(where: { $0.joint == a }), let end = points.first(where: { $0.joint == b }) {
                        var path = Path()
                        path.move(to: point(start))
                        path.addLine(to: point(end))
                        context.stroke(path, with: .color(.cyan), lineWidth: 2)
                    }
                }
            }
            for landmark in points {
                let p = point(landmark)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(.white))
            }
        }.allowsHitTesting(false)
    }
}
