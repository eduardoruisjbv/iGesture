import AppIntents
import AppKit

/// Siri, Spotlight e Atalhos. "Ligar o iGesture", "Mostrar a mesa com o iGesture".
struct TurnOnIntent: AppIntent {
    static let title: LocalizedStringResource = "Ligar o iGesture"
    static let description = IntentDescription("Liga a câmera e o controle por gestos.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let camera = CameraService.shared
        camera.refreshPermissions()
        guard camera.ready else {
            Windows.shared.show(.welcome)
            return .result(dialog: "Falta concluir a configuração do iGesture.")
        }
        camera.startControl()
        return .result(dialog: "iGesture ligado. Mostre a palma para começar.")
    }
}

struct TurnOffIntent: AppIntent {
    static let title: LocalizedStringResource = "Desligar o iGesture"
    static let description = IntentDescription("Desliga a câmera e o controle por gestos.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        CameraService.shared.stop()
        return .result(dialog: "iGesture desligado.")
    }
}

struct ShowDesktopIntent: AppIntent {
    static let title: LocalizedStringResource = "Mostrar a mesa"
    static let description = IntentDescription("Afasta as janelas, ou traz de volta.")

    @MainActor func perform() async throws -> some IntentResult {
        PointerOutput.showDesktop()
        return .result()
    }
}

struct TutorialIntent: AppIntent {
    static let title: LocalizedStringResource = "Abrir o tutorial do iGesture"
    static let description = IntentDescription("Pratica os gestos sem afetar o Mac.")

    @MainActor func perform() async throws -> some IntentResult {
        Windows.shared.show(.tutorial)
        return .result()
    }
}

struct SpeedIntent: AppIntent {
    static let title: LocalizedStringResource = "Ajustar a velocidade do cursor"
    static let description = IntentDescription("De 1, lenta, a 10, rápida.")

    @Parameter(title: "Velocidade", inclusiveRange: (1, 10)) var speed: Int

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        CameraService.shared.settings.sensitivity = 0.4 + Double(speed - 1) * (2.1 / 9)
        return .result(dialog: "Velocidade em \(speed).")
    }
}

struct GestureShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TurnOnIntent(), phrases: ["Ligar o \(.applicationName)", "Ativar \(.applicationName)"],
                    shortTitle: "Ligar", systemImageName: "hand.raised")
        AppShortcut(intent: TurnOffIntent(), phrases: ["Desligar o \(.applicationName)", "Desativar \(.applicationName)"],
                    shortTitle: "Desligar", systemImageName: "hand.raised.slash")
        AppShortcut(intent: ShowDesktopIntent(), phrases: ["Mostrar a mesa com \(.applicationName)"],
                    shortTitle: "Mostrar a mesa", systemImageName: "macwindow.on.rectangle")
        AppShortcut(intent: TutorialIntent(), phrases: ["Abrir o tutorial do \(.applicationName)"],
                    shortTitle: "Tutorial", systemImageName: "graduationcap")
        AppShortcut(intent: SpeedIntent(), phrases: ["Ajustar a velocidade do \(.applicationName)"],
                    shortTitle: "Velocidade", systemImageName: "gauge.with.needle")
    }
}
