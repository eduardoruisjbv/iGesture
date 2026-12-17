import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(openURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        let camera = CameraService.shared
        camera.refreshPermissions()
        if !camera.ready {
            Windows.shared.show(.welcome)
        } else if UserDefaults.standard.bool(forKey: "startOn") {
            camera.startControl()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Abrir o app de novo pelo Finder ou Spotlight mostra os Ajustes.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        Windows.shared.show(CameraService.shared.ready ? .settings : .welcome)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { CameraService.shared.stop() }

    /// `open igesture://dev` abre a janela de desenvolvimento. Também aceita `ajustes` e `boas-vindas`.
    @objc private func openURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let host = URL(string: text)?.host() else { return }
        switch host {
        case "dev": Windows.shared.show(.dev)
        case "ajustes": Windows.shared.show(.settings)
        case "tutorial": Windows.shared.show(.tutorial)
        case "boas-vindas": Windows.shared.show(.welcome)
        default: break
        }
    }
}

@main
struct IGestureApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var camera = CameraService.shared

    var body: some Scene {
        MenuBarExtra("iGesture", systemImage: icon) { MenuPanel(camera: camera) }
            .menuBarExtraStyle(.window)
    }

    private var icon: String {
        guard camera.global else { return "hand.point.up.left" }
        return camera.engaged ? "hand.point.up.left.fill" : "hand.raised.fill"
    }
}

/// O painel da barra de menus, no formato dos módulos da Central de Controle.
private struct MenuPanel: View {
    @ObservedObject var camera: CameraService

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { camera.on }, set: { $0 ? camera.startControl() : camera.stop() })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("iGesture").font(.headline)
                    Text(status).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            if !camera.ready {
                Button("Concluir configuração…") { Windows.shared.show(.welcome) }
            } else if let notice = camera.notice {
                Text(notice).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            VStack(spacing: 0) {
                row("Ajustes do iGesture…") { Windows.shared.show(.settings) }
                row("Tutorial…") { Windows.shared.show(.tutorial) }
                row("Encerrar") { NSApplication.shared.terminate(nil) }
            }
            .padding(.horizontal, -6)
        }
        .padding(14)
        .frame(width: 280)
        .onAppear { camera.refreshPermissions() }
    }

    private var status: String {
        switch camera.state {
        case .failed(let message): return message
        case .denied, .restricted: return "Sem acesso à câmera"
        case .requesting, .starting: return "Iniciando…"
        default: break
        }
        guard camera.on else { return "Desligado" }
        return camera.engaged ? "Sua mão está no controle" : "Mostre a palma para começar"
    }

    private func row(_ title: String, action: @escaping () -> Void) -> some View {
        MenuRow(title: title, action: action)
    }
}

private struct MenuRow: View {
    let title: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6).padding(.vertical, 4)
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(hover ? 0.1 : 0)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
