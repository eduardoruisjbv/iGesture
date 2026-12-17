import ServiceManagement
import SwiftUI

struct SettingsView: View {
    enum Page: String, CaseIterable, Identifiable {
        case general = "Geral", cursor = "Cursor", gestures = "Gestos", cameras = "Câmeras"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .cursor: return "cursorarrow.rays"
            case .gestures: return "hand.raised"
            case .cameras: return "web.camera"
            }
        }
    }

    @ObservedObject var camera: CameraService
    @State private var page: Page? = .general

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { item in
                Label(item.rawValue, systemImage: item.symbol).tag(item)
            }
            .navigationSplitViewColumnWidth(190)
        } detail: {
            Form {
                switch page ?? .general {
                case .general: GeneralPage(camera: camera)
                case .cursor: CursorPage(camera: camera)
                case .gestures: GesturesPage()
                case .cameras: CamerasPage(camera: camera)
                }
            }
            .formStyle(.grouped)
            .navigationTitle((page ?? .general).rawValue)
        }
        .frame(minWidth: 680, minHeight: 440)
        .onAppear { camera.refreshPermissions() }
    }
}

private struct GeneralPage: View {
    @ObservedObject var camera: CameraService
    @AppStorage("startOn") private var startOn = false
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    var body: some View {
        Section {
            Toggle("Usar o iGesture", isOn: Binding(get: { camera.on }, set: { $0 ? camera.startControl() : camera.stop() }))
        } footer: {
            Text("Mostre a palma aberta para começar. A tecla Esc solta tudo na hora, e a palma retoma.")
        }
        Section {
            Toggle("Abrir ao iniciar a sessão", isOn: Binding(get: { atLogin }, set: setLogin))
            Toggle("Já começar ligado", isOn: $startOn)
        } footer: {
            if let problem { Text(problem) }
        }
        Section("Permissões") {
            permission("Câmera", allowed: camera.cameraAllowed) { SystemSettings.open("Privacy_Camera") }
            permission("Acessibilidade", allowed: camera.controlAllowed) { SystemSettings.open("Privacy_Accessibility") }
        }
        Section {
            LabeledContent("Versão", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
        } footer: {
            Text("As imagens da câmera são analisadas neste Mac e descartadas em seguida. Nada é gravado nem enviado.")
        }
    }

    private func permission(_ name: String, allowed: Bool, open: @escaping () -> Void) -> some View {
        LabeledContent(name) {
            if allowed {
                Label("Permitido", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Permitir…", action: open)
            }
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            problem = nil
        } catch { problem = "Não foi possível mudar: \(error.localizedDescription)" }
        atLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct CursorPage: View {
    @ObservedObject var camera: CameraService

    var body: some View {
        Section {
            slider("Velocidade", value: $camera.settings.sensitivity, in: 0.4...2.5, low: "Lenta", high: "Rápida")
            slider("Estabilidade", value: $camera.settings.steadiness, in: 0...2.5, low: "Solta", high: "Firme")
        } footer: {
            Text("Estabilidade mantém o cursor parado quando a mão treme. Mais firme exige um movimento maior para ele sair do lugar.")
        }
        Section {
            Toggle("Magnetismo", isOn: $camera.magnet)
        } footer: {
            Text("O cursor se encaixa em botões, links, listas e sliders, como no iPad. Ao selecionar texto, ele segue a linha. Funciona nos apps que informam seus elementos ao macOS.")
        }
        Section {
            slider("Pinça", value: $camera.settings.pinchEnter, in: 0.15...0.6, low: "Dedos juntos", high: "Dedos próximos")
        }
        Section {
            Button("Restaurar padrões") {
                camera.settings = GestureSettings()
                camera.magnet = true
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>,
                        low: String, high: String) -> some View {
        Slider(value: value, in: range) { Text(title) } minimumValueLabel: {
            Text(low).font(.caption).foregroundStyle(.secondary)
        } maximumValueLabel: {
            Text(high).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct GesturesPage: View {
    var body: some View {
        Section("Uma mão") {
            row("hand.raised", "Ligar ou desligar", "Palma aberta e parada por meio segundo")
            row("hand.point.up.left", "Mover", "Dois dedos apontando, juntos ou em V")
            row("pause.circle", "Reposicionar a mão", "Feche o punho, mova a mão e aponte de novo")
            row("cursorarrow.click", "Clicar", "Pinça com polegar e indicador. Duas rápidas fazem clique duplo")
            row("hand.draw", "Arrastar", "Segure a pinça e mova a mão")
            row("contextualmenu.and.cursorarrow", "Clique direito", "Pinça com polegar e dedo médio")
            row("arrow.up.and.down", "Rolar", "Três dedos para cima ou para baixo")
        }
        Section("Com a outra mão") {
            row("contextualmenu.and.cursorarrow", "Clique direito", "Pinça rápida")
            row("arrow.up.and.down", "Rolar", "Segure a pinça e mova a mão")
        }
        Section("As duas mãos") {
            row("arrow.up.left.and.arrow.down.right", "Zoom", "Pince com as duas e afaste ou aproxime")
            row("macwindow.on.rectangle", "Mostrar a mesa", "Duas palmas abertas por meio segundo. Repita para voltar")
        }
        Section("Siri") {
            row("waveform", "Chamar a Siri", "Polegar e mínimo esticados, como um telefone")
            Text("A Siri, o Spotlight e o app Atalhos também aceitam \u{201C}Ligar o iGesture\u{201D} e \u{201C}Desligar o iGesture\u{201D}.")
                .font(.callout).foregroundStyle(.secondary)
        }
        Section {
            Button("Praticar no tutorial…") { Windows.shared.show(.tutorial) }
        }
    }

    private func row(_ symbol: String, _ title: String, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(.tint)
        }
    }
}

private struct CamerasPage: View {
    @ObservedObject var camera: CameraService

    var body: some View {
        Section {
            ForEach(camera.cameras) { item in
                Toggle(item.name, isOn: Binding(get: { camera.enabled.contains(item.id) },
                                                set: { camera.setCamera(item.id, on: $0) }))
            }
            if camera.cameras.isEmpty { Text("Nenhuma câmera encontrada").foregroundStyle(.secondary) }
        } footer: {
            Text("Com mais de uma câmera, a que vê melhor a mão assume. Para usar o iPhone, deixe-o perto do Mac, bloqueado e com a câmera traseira virada para você.")
        }
    }
}
