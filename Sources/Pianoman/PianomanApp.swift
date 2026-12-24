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
                .frame(minWidth: 760, minHeight: 440)
        }
        .defaultSize(width: 940, height: 600)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
