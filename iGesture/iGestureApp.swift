import AppKit
import SwiftUI

@main
struct IGestureApp: App {
    @StateObject private var camera = CameraService()

    var body: some Scene {
        Window("iGesture", id: "playground") {
            ContentView(camera: camera)
                .onDisappear { camera.stop() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    camera.stop()
                }
                // Com o controle do Mac ligado, a janela pode sair da frente sem parar a câmera.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
                    if !camera.global { camera.stop() }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in
                    if !camera.global { camera.stop() }
                }
        }
        .defaultSize(width: 1040, height: 700)

        MenuBarExtra("iGesture", systemImage: icon) {
            Text(camera.global ? (camera.engaged ? "Mão no controle" : "Mostre a palma para ligar") : "Controle do Mac desligado")
            Button("Pausar agora (Esc)") { camera.pause() }.disabled(!camera.global)
            Button("Parar câmera") { camera.stop() }.disabled(camera.state != .running)
            Divider()
            Button("Encerrar iGesture") { NSApplication.shared.terminate(nil) }
        }
    }

    private var icon: String {
        guard camera.global else { return "hand.raised.slash" }
        return camera.engaged ? "hand.point.up.left.fill" : "hand.raised"
    }
}
