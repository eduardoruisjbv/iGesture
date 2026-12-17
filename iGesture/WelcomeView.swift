import AppKit
import Combine
import SwiftUI

/// Primeira abertura: duas permissões e o primeiro gesto.
struct WelcomeView: View {
    @ObservedObject var camera: CameraService
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 96, height: 96)
            VStack(spacing: 6) {
                Text("Bem-vindo ao iGesture").font(.largeTitle.bold())
                Text("Use o Mac com gestos no ar.").font(.title3).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 18) {
                step("web.camera", "Câmera", "Para ver suas mãos. As imagens são analisadas neste Mac e descartadas.",
                     done: camera.cameraAllowed, enabled: true) { camera.askForCamera() }
                step("accessibility", "Acessibilidade", "Para clicar e rolar por você. Ligue o iGesture na lista que vai abrir.",
                     done: camera.controlAllowed, enabled: camera.cameraAllowed) { camera.askForControl() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Windows.shared.close(.welcome)
                Windows.shared.show(.tutorial)
            } label: {
                Text("Começar").frame(width: 180)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!camera.ready)
        }
        .padding(.horizontal, 44)
        .padding(.top, 44)
        .padding(.bottom, 32)
        .frame(width: 500)
        .onAppear { camera.refreshPermissions() }
        .onReceive(clock) { _ in camera.refreshPermissions() }
    }

    private func step(_ symbol: String, _ title: String, _ detail: String, done: Bool, enabled: Bool,
                      action: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title).foregroundStyle(.tint).frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if done {
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
                    .accessibilityLabel("Permitido")
            } else {
                Button("Permitir", action: action).disabled(!enabled)
            }
        }
    }
}
