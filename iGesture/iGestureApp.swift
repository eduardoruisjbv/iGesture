import AppKit
import SwiftUI

/// Fechar a janela de testes não encerra o app: ele continua na barra de menus, como um driver.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct IGestureApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var camera = CameraService()

    var body: some Scene {
        Window("iGesture", id: "playground") {
            ContentView(camera: camera)
                .onAppear { windowChanged(open: true) }
                .onDisappear { windowChanged(open: false) }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    camera.stop()
                }
                // Coberta ou minimizada, a janela não precisa de imagem.
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
                    guard let window = note.object as? NSWindow, window.title == "iGesture" else { return }
                    camera.windowOpen = window.occlusionState.contains(.visible)
                }
        }
        .defaultSize(width: 1060, height: 760)

        MenuBarExtra("iGesture", systemImage: icon) { MenuContent(camera: camera) }
    }

    private func windowChanged(open: Bool) {
        camera.windowOpen = open
        // Sem janela, some do Dock e fica só na barra de menus.
        NSApplication.shared.setActivationPolicy(open ? .regular : .accessory)
        if !open && !camera.global { camera.stop() }
    }

    private var icon: String {
        guard camera.global else { return "hand.raised.slash" }
        return camera.engaged ? "hand.point.up.left.fill" : "hand.raised"
    }
}

private struct MenuContent: View {
    @ObservedObject var camera: CameraService
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if camera.global {
            Text(camera.engaged ? "Mão no controle" : "Mostre a palma para ligar")
            Button("Desligar") { camera.stop() }
        } else {
            Button("Ligar iGesture") { camera.startControl() }
        }
        if let notice = camera.notice { Text(notice) }
        if camera.state == .running && !camera.usage.isEmpty { Text(camera.usage) }
        Divider()
        Button("Janela de testes e ajustes…") {
            openWindow(id: "playground")
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        Button("Encerrar iGesture") { NSApplication.shared.terminate(nil) }
    }
}
