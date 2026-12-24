import AppKit
import SwiftUI
import PianomanCore

/// Watches key-down/key-up for the computer-keyboard simulator and consumes
/// only the keys that map to piano notes, so arrow keys and menu shortcuts
/// keep working.
struct KeyboardMonitor: NSViewRepresentable {
    let onKeyDown: @MainActor (String) -> Void
    let onKeyUp: @MainActor (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onKeyDown: onKeyDown, onKeyUp: onKeyUp)
    }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.install()
        return NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onKeyDown = onKeyDown
        context.coordinator.onKeyUp = onKeyUp
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    @MainActor
    final class Coordinator {
        var onKeyDown: @MainActor (String) -> Void
        var onKeyUp: @MainActor (String) -> Void
        private var monitor: Any?

        init(
            onKeyDown: @escaping @MainActor (String) -> Void,
            onKeyUp: @escaping @MainActor (String) -> Void
        ) {
            self.onKeyDown = onKeyDown
            self.onKeyUp = onKeyUp
        }

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                let modifiers = event.modifierFlags.intersection([.command, .control, .option])
                guard modifiers.isEmpty else { return event }
                guard let key = event.charactersIgnoringModifiers?.lowercased(),
                      KeyboardSimulator.midiNote(for: key) != nil else { return event }

                if event.type == .keyDown {
                    guard !event.isARepeat else { return nil }
                    MainActor.assumeIsolated {
                        self?.onKeyDown(key)
                    }
                    return nil
                }

                if event.type == .keyUp {
                    MainActor.assumeIsolated {
                        self?.onKeyUp(key)
                    }
                    return nil
                }

                return event
            }
        }

        func uninstall() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }
    }
}
