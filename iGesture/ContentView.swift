import QuartzCore
import SwiftUI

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
        case .starting: return "Iniciando câmera…"
        case .stopping: return "Desligando câmera…"
        case .running: return camera.paused ? "Gestos pausados" : "Câmera ligada"
        case .denied: return "Acesso negado. Autorize em Ajustes do Sistema > Privacidade e Segurança > Câmera."
        case .restricted: return "O acesso à câmera está restrito neste Mac."
        case .failed(let message): return message
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            HStack(alignment: .top, spacing: 16) {
                Playground(camera: camera, live: camera.live)
                VStack(alignment: .leading, spacing: 14) {
                    CameraPanel(camera: camera, live: camera.live)
                    cameraList
                    MonitorMap(map: camera.displays)
                    adjustments
                    Spacer(minLength: 0)
                    recording
                    if !camera.report.isEmpty { Text(camera.report).font(.caption.monospacedDigit()) }
                }
                .frame(width: 270)
            }
            if let notice = camera.notice {
                Text(notice).font(.callout).foregroundStyle(.orange)
            }
            footer
        }
        .padding(20)
        .frame(minWidth: 900, minHeight: 620)
        .onExitCommand {
            if camera.state == .running { camera.pause() } else if active { camera.stop() }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("iGesture").font(.title.bold())
                Text(status).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if camera.state == .running {
                if camera.paused {
                    Button("Retomar") { camera.resume() }
                } else {
                    Button("Pausar (Esc)") { camera.pause() }
                }
            }
            Button(active ? "Parar câmera" : "Iniciar câmera") {
                if active { camera.stop() } else { camera.start() }
            }
            .disabled(camera.state == .stopping)
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
    }

    private var cameraList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Câmeras").font(.caption)
            ForEach(camera.cameras) { item in
                Toggle(item.name, isOn: Binding(get: { camera.enabled.contains(item.id) },
                                                set: { camera.setCamera(item.id, on: $0) }))
            }
        }
    }

    private var adjustments: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Velocidade do ponteiro").font(.caption)
            Slider(value: $camera.settings.sensitivity, in: 0.4...2.5)
            Text("Facilidade da pinça").font(.caption)
            Slider(value: $camera.settings.pinchEnter, in: 0.15...0.6)
        }
    }

    private var recording: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(camera.recording ? "Parar gravação" : "Gravar pontos da mão") { camera.toggleRecording() }
                .disabled(camera.state != .running && !camera.recording)
            Button("Mostrar arquivos") { camera.showFiles() }
            Text("Grava só coordenadas, nunca imagem. Os arquivos ficam neste Mac.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack {
            if camera.test == nil {
                Button("Começar teste de alvos") { camera.startTest() }
                    .disabled(camera.state != .running || camera.global)
            } else {
                Button("Pular alvo") { camera.skipTarget() }.disabled(camera.test?.current == nil)
                Button("Fechar teste") { camera.closeTest() }
            }
            Spacer()
            Button("Mostrar a mesa") { PointerOutput.showDesktop() }
            Button(camera.measuring ? "Medindo…" : "Medir desempenho") { camera.measure() }
                .disabled(camera.state != .running || camera.measuring)
            Text(camera.usage).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if camera.global {
                Button("Desligar controle do Mac") { camera.disableGlobal() }.tint(.orange)
            } else {
                Button("Ligar controle do Mac") { camera.startControl() }
                    .disabled(camera.state == .stopping)
            }
        }
        .controlSize(.large)
    }
}

/// Área com ponteiro virtual. Nada daqui chega ao macOS.
private struct Playground: View {
    @ObservedObject var camera: CameraService
    @ObservedObject var live: LiveFeed

    private var hint: String {
        if camera.state != .running { return "Inicie a câmera para começar" }
        if camera.paused { return "Pausado" }
        if !camera.engaged { return "Mostre a palma aberta e parada por meio segundo" }
        if camera.global { return "Controlando o Mac. Esc pausa." }
        guard let test = camera.test else { return "Aponte com dois dedos para mover, pince para clicar" }
        guard let target = test.current else {
            return String(format: "Teste concluído: %d erros, média de %.1f s por alvo", test.totalMisses, test.averageSeconds)
        }
        switch target.kind {
        case .click: return "Clique no alvo: pince e solte"
        case .double: return "Clique duplo: duas pinças rápidas"
        case .right: return "Clique direito: polegar com o dedo médio, ou pinça rápida da outra mão"
        case .drag: return "Pince o alvo, leve até o círculo tracejado e solte"
        case .scroll: return "Role: três dedos para cima ou para baixo, ou pinça da outra mão em movimento"
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.88))
                if let test = camera.test, let target = test.current {
                    targetView(target, test: test, size: size)
                }
                if camera.state == .running && !camera.global {
                    VirtualCursor(live: live, color: camera.engaged ? (live.now.pressed ? .green : .yellow) : .gray,
                                  size: live.now.pressed ? 12 : 18)
                }
                VStack {
                    Text(hint).font(.headline).foregroundStyle(.white)
                    if let test = camera.test {
                        Text("\(test.steps.count) de \(TargetTest.targets.count) · \(test.totalMisses) erros")
                            .font(.callout).foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    Text(camera.lastAction).font(.callout).foregroundStyle(.white.opacity(0.7))
                }
                .padding(14)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .onChange(of: size, initial: true) { _, new in camera.area = new }
        }
    }

    @ViewBuilder
    private func targetView(_ target: TargetTest.Target, test: TargetTest, size: CGSize) -> some View {
        let center = CGPoint(x: target.center.x * size.width, y: target.center.y * size.height)
        if let destination = target.destination {
            Circle()
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2, dash: [6]))
                .frame(width: target.size, height: target.size)
                .position(x: destination.x * size.width, y: destination.y * size.height)
        }
        Circle()
            .fill(Color.cyan)
            .frame(width: target.size, height: target.size)
            .position(test.grabbed ? live.now.cursor : center)
    }
}

/// O cursor de treino, redesenhado a cada atualização da tela e não a cada quadro da câmera.
struct VirtualCursor: View {
    let live: LiveFeed
    let color: Color
    let size: CGFloat

    var body: some View {
        TimelineView(.animation) { _ in
            Circle().fill(color)
                .overlay(Circle().stroke(.white.opacity(0.6)))
                .frame(width: size, height: size)
                .position(live.motion.position(at: CACurrentMediaTime()))
        }
    }
}

private struct CameraPanel: View {
    @ObservedObject var camera: CameraService
    @ObservedObject var live: LiveFeed

    private var mode: String {
        switch live.now.mode {
        case .none: return "Sem mão"
        case .hold: return "Parado"
        case .point: return "Movendo"
        case .pinch: return "Pinça"
        case .rightPinch: return "Pinça com o médio"
        case .scroll: return "Rolando"
        case .palm: return "Palma"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.88))
                if let image = live.now.image {
                    ZStack {
                        Image(decorative: image, scale: 1).resizable()
                        HandOverlay(hands: live.now.hands)
                    }
                    .aspectRatio(live.now.aspect, contentMode: .fit)
                    .scaleEffect(x: -1, y: 1)
                }
            }
            .frame(width: 270, height: 152)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            ProgressView(value: live.now.palmProgress)
            HStack {
                Circle().fill(camera.engaged ? Color.green : Color.gray).frame(width: 8, height: 8)
                Text(camera.engaged ? "Ligado" : "Desligado").bold()
                Text(mode + (live.now.helping ? " + outra mão" : "")).foregroundStyle(.secondary)
            }
            .font(.callout)
            Text(numbers).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var numbers: String {
        let pinch = live.now.pinchDistance.map { String(format: "%.2f", $0) } ?? "sem leitura"
        let capture = live.now.captureMs.map { String(format: "%.0f", $0) } ?? "?"
        return live.now.camera + String(format: "\n%.0f quadros/s · mãos: %d · pinça ", live.now.fps, live.now.hands.count) + pinch
            + "\natraso: câmera \(capture) ms" + String(format: " + visão %.0f ms", live.now.visionMs)
            + String(format: "\nmediana: câmera a cada %.0f ms, total %.0f ms", live.now.cadence, live.now.delay)
            + String(format: "\nimagem: %.0f × %.0f", live.now.size.width, live.now.size.height)
    }
}

/// Os monitores na arrumação real.
private struct MonitorMap: View {
    let map: DisplayMap

    var body: some View {
        let all = map.bounds
        let scale = all.width > 0 ? min(270 / all.width, 80 / all.height) : 0
        VStack(alignment: .leading, spacing: 4) {
            Text("Monitores").font(.caption)
            ZStack(alignment: .topLeading) {
                ForEach(Array(map.screens.enumerated()), id: \.offset) { _, screen in
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.secondary)
                        .overlay {
                            VStack(spacing: 0) {
                                Text(screen.name).lineLimit(1)
                                Text("\(Int(screen.frame.width)) × \(Int(screen.frame.height))")
                            }
                            .font(.system(size: 9)).padding(2)
                        }
                        .frame(width: screen.frame.width * scale - 2, height: screen.frame.height * scale - 2)
                        .offset(x: (screen.frame.minX - all.minX) * scale, y: (screen.frame.minY - all.minY) * scale)
                }
            }
            .frame(width: 270, height: 80, alignment: .topLeading)
        }
    }
}

private struct HandOverlay: View {
    let hands: [Hand]
    private static let fingers: [[Joint]] = [
        [.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip],
        [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
        [.wrist, .middleMCP, .middlePIP, .middleDIP, .middleTip],
        [.wrist, .ringMCP, .ringPIP, .ringDIP, .ringTip],
        [.wrist, .littleMCP, .littlePIP, .littleDIP, .littleTip]
    ]

    var body: some View {
        Canvas { context, size in
            for hand in hands { draw(hand, in: &context, size: size) }
        }
        .allowsHitTesting(false)
    }

    private func draw(_ hand: Hand, in context: inout GraphicsContext, size: CGSize) {
            var points: [Joint: CGPoint] = [:]
            for l in hand.landmarks where l.confidence >= 0.3 {
                points[l.joint] = CGPoint(x: l.position.x * size.width, y: l.position.y * size.height)
            }
            for finger in Self.fingers {
                for (a, b) in zip(finger, finger.dropFirst()) {
                    guard let start = points[a], let end = points[b] else { continue }
                    var path = Path()
                    path.move(to: start)
                    path.addLine(to: end)
                    context.stroke(path, with: .color(.cyan), lineWidth: 2)
                }
            }
            for p in points.values {
                context.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: .color(.white))
            }
    }
}
