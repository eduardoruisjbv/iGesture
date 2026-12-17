import SwiftUI

/// Ensina fazendo: cada passo só avança quando o gesto acontece de verdade. Nada chega ao resto do Mac.
@MainActor
final class Tutorial: ObservableObject {
    enum Step: Int, CaseIterable {
        case palm, move, click, drag, scroll, right, zoom, desktop, siri

        var symbol: String {
            switch self {
            case .palm: return "hand.raised.fill"
            case .move: return "hand.point.up.left.fill"
            case .click: return "hand.pinch.fill"
            case .drag: return "hand.draw.fill"
            case .scroll: return "arrow.up.and.down"
            case .right: return "contextualmenu.and.cursorarrow"
            case .zoom: return "arrow.up.left.and.arrow.down.right"
            case .desktop: return "macwindow.on.rectangle"
            case .siri: return "waveform"
            }
        }
        var title: String {
            switch self {
            case .palm: return "Mostre a palma"
            case .move: return "Aponte com dois dedos"
            case .click: return "Pince para clicar"
            case .drag: return "Segure para arrastar"
            case .scroll: return "Três dedos para rolar"
            case .right: return "Clique direito"
            case .zoom: return "Zoom com as duas mãos"
            case .desktop: return "Limpe a mesa"
            case .siri: return "Chame a Siri"
            }
        }
        var detail: String {
            switch self {
            case .palm: return "Mão aberta e parada por meio segundo. O mesmo gesto desliga."
            case .move: return "Mova a mão e o círculo acompanha. Feche o punho para reposicionar."
            case .click: return "Junte polegar e indicador e solte."
            case .drag: return "Pince, mantenha e mova a mão. É assim que se seleciona texto."
            case .scroll: return "Três dedos esticados, para cima ou para baixo."
            case .right: return "Junte o polegar e o dedo médio e solte. A outra mão também serve: basta uma pinça rápida."
            case .zoom: return "Junte polegar e indicador nas duas mãos. Sem soltar, afaste ou aproxime."
            case .desktop: return "As duas palmas abertas por meio segundo. Repita para trazer as janelas."
            case .siri: return "Polegar e mínimo esticados, os outros fechados, como um telefone."
            }
        }
    }

    @Published private(set) var step: Step? = .palm
    @Published private(set) var celebrating = false
    @Published private(set) var progress = 0.0
    private var pressed = false

    func handle(_ event: GestureEvent) {
        if case .down = event { pressed = true }
        if case .up = event { pressed = false }
        guard let step, !celebrating else { return }
        switch (step, event) {
        case (.palm, .engaged), (.click, .up), (.right, .rightClick), (.desktop, .showDesktop), (.siri, .siri): add(1)
        case (.move, .move(let dx, let dy)) where !pressed: add(hypot(dx, dy) / 900)
        case (.drag, .move(let dx, let dy)) where pressed: add(hypot(dx, dy) / 300)
        case (.scroll, .scroll(let amount)): add(abs(amount) / 500)
        case (.zoom, .zoom(let amount)): add(abs(amount) / 0.35)
        default: break
        }
    }

    private func add(_ amount: Double) {
        progress = min(progress + amount, 1)
        guard progress >= 1 else { return }
        celebrating = true
        Task {
            try? await Task.sleep(for: .seconds(1))
            next()
        }
    }

    func next() {
        celebrating = false
        progress = 0
        step = step.flatMap { Step(rawValue: $0.rawValue + 1) }
    }
}

struct TutorialView: View {
    @ObservedObject var camera: CameraService
    @ObservedObject var live: LiveFeed
    @StateObject private var tutorial = Tutorial()

    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(.quaternary.opacity(0.5))
                card
                if tutorial.step != nil, tutorial.step != .palm, camera.engaged {
                    VirtualCursor(live: live, color: .gray.opacity(0.55), size: live.now.pressed ? 18 : 26)
                }
            }
            .frame(width: 560, height: 320)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            HStack {
                HStack(spacing: 6) {
                    ForEach(Tutorial.Step.allCases, id: \.rawValue) { item in
                        Circle().fill(item.rawValue <= (tutorial.step?.rawValue ?? 99) ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: 7, height: 7)
                    }
                }
                .accessibilityHidden(true)
                Spacer()
                if tutorial.step == nil {
                    Button("Usar o iGesture") {
                        Windows.shared.close(.tutorial)
                        camera.startControl()
                    }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    Button("Pular este") { tutorial.next() }
                }
            }
            .controlSize(.large)
        }
        .padding(24)
        .padding(.top, 14)
        .onAppear {
            camera.area = CGSize(width: 560, height: 320)
            let tutorial = tutorial
            camera.onEvent = { tutorial.handle($0) }
        }
        .onDisappear { camera.onEvent = nil }
    }

    @ViewBuilder private var card: some View {
        if let step = tutorial.step {
            VStack(spacing: 14) {
                Image(systemName: tutorial.celebrating ? "checkmark.circle.fill" : step.symbol)
                    .font(.system(size: 64)).foregroundStyle(tutorial.celebrating ? Color.green : Color.accentColor)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(height: 80)
                Text(step.title).font(.title.bold())
                Text(hint ?? step.detail).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
                if step == .zoom, camera.engaged, !tutorial.celebrating {
                    HStack(spacing: 24) {
                        pinchState("Esquerda", live.now.leftPinched)
                        pinchState("Direita", live.now.rightPinched)
                    }
                }
                ProgressView(value: step == .palm ? max(live.now.palmProgress, tutorial.progress) : tutorial.progress).frame(width: 160)
            }
            .animation(.default, value: tutorial.celebrating)
        } else {
            VStack(spacing: 14) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 64)).foregroundStyle(Color.accentColor)
                Text("Tudo pronto").font(.title.bold())
                Text("O iGesture fica na barra de menus. Esc solta tudo na hora.").foregroundStyle(.secondary)
            }
        }
    }

    private func pinchState(_ name: String, _ pinched: Bool) -> some View {
        Label(pinched ? "\(name): pinçada" : "\(name): aberta", systemImage: pinched ? "hand.pinch.fill" : "hand.raised")
            .font(.callout).foregroundStyle(pinched ? Color.green : Color.secondary)
    }

    /// Ajuda específica quando algo impede o passo.
    private var hint: String? {
        if camera.state != .running { return "Ligando a câmera…" }
        if tutorial.step != .palm, !camera.engaged, !tutorial.celebrating { return "Mostre a palma aberta para continuar." }
        if tutorial.step == .zoom, !tutorial.celebrating {
            if live.now.zooming { return "Isso. Agora afaste ou aproxime as mãos." }
            if live.now.hands.count < 2 { return "Só vejo uma mão. Traga a outra para a frente da câmera." }
        }
        return nil
    }
}
