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
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
                    camera.stop()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in
                    camera.stop()
                }
        }
        .defaultSize(width: 920, height: 700)
    }
}
