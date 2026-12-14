import SwiftUI
import AppKit
import ArcadeKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel? { AppModel.shared }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        configureWindow(attempt: 0)
    }

    private func configureWindow(attempt: Int) {
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain }) else {
            if attempt < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.configureWindow(attempt: attempt + 1) }
            }
            return
        }
        window.backgroundColor = .black
        window.contentMinSize = NSSize(width: 600, height: 680)
        window.titlebarAppearsTransparent = true
        window.title = "Arcade"
        window.collectionBehavior.insert(.fullScreenPrimary)
        if model?.settings.startFullscreen == true, !window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        model?.shutdown()
    }
}

@main
struct ArcadeMain: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel.shared

    init() {
        Snapshot.runIfRequested()
    }

    var body: some Scene {
        WindowGroup("Arcade") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.settings)
                .preferredColorScheme(.dark)
                .onAppear {
                    model.start()
                }
        }
        .defaultSize(width: 672, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appSettings) {
                Button("Settings...") { model.openSettings() }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("Game") {
                Button("Back to Menu") { model.exitGame() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                Button("Toggle Full Screen") { model.toggleFullscreen() }
            }
        }
    }
}
