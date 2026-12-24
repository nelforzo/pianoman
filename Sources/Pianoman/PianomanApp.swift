import AppKit
import SwiftUI

@main
struct PianomanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @MainActor
    init() {
        // Dev aid: `Pianoman --snapshot out.png [--width 900] [--drill 0] [--cursor 2]`
        if SnapshotMode.runIfRequested() {
            exit(0)
        }
    }

    var body: some Scene {
        Window("Pianoman", id: "main") {
            ContentView()
                .frame(minWidth: 920, minHeight: 560)
        }
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
