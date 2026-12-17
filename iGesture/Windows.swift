import AppKit
import SwiftUI

/// Abre e fecha as janelas. O app vive na barra de menus e só cria uma janela quando ela é pedida.
@MainActor
final class Windows: NSObject, NSWindowDelegate {
    enum Kind: String { case settings, welcome, tutorial, dev }
    static let shared = Windows()
    private var open: [Kind: NSWindow] = [:]

    func show(_ kind: Kind) {
        let window = open[kind] ?? make(kind)
        open[kind] = window
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        guard kind == .dev || kind == .tutorial else { return }
        CameraService.shared.windowOpen = true
        if kind == .tutorial { CameraService.shared.startPractice() }
    }

    func close(_ kind: Kind) { open[kind]?.close() }

    private func make(_ kind: Kind) -> NSWindow {
        let camera = CameraService.shared
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        switch kind {
        case .settings:
            window.title = "Ajustes do iGesture"
            window.styleMask.insert([.resizable, .fullSizeContentView])
            window.contentViewController = NSHostingController(rootView: SettingsView(camera: camera))
            window.setContentSize(NSSize(width: 720, height: 500))
        case .welcome:
            window.title = "iGesture"
            window.styleMask.insert(.fullSizeContentView)
            window.styleMask.remove(.miniaturizable)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.contentViewController = NSHostingController(rootView: WelcomeView(camera: camera))
        case .tutorial:
            window.title = "Tutorial do iGesture"
            window.styleMask.insert(.fullSizeContentView)
            window.styleMask.remove(.miniaturizable)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.contentViewController = NSHostingController(rootView: TutorialView(camera: camera, live: camera.live))
        case .dev:
            window.title = "iGesture · Desenvolvimento"
            window.styleMask.insert(.resizable)
            window.contentViewController = NSHostingController(rootView: ContentView(camera: camera))
            window.setContentSize(NSSize(width: 1060, height: 780))
        }
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let kind = open.first(where: { $0.value === window })?.key else { return }
        open[kind] = nil
        if kind == .dev || kind == .tutorial {
            CameraService.shared.windowOpen = false
            if !CameraService.shared.global { CameraService.shared.stop() }
        }
        // Libera a interface inteira da memória.
        DispatchQueue.main.async { window.contentViewController = nil }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === open[.dev] || window === open[.tutorial] else { return }
        CameraService.shared.windowOpen = window.occlusionState.contains(.visible)
    }
}
