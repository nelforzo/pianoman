import AppKit
import SwiftUI
import PianomanCore

/// Watches key-down/key-up for the computer-keyboard simulator, arrow keys for
/// browsing, and Space for Play/Stop. Consumes only the keys it uses, so menu
/// shortcuts and other controls keep working.
struct KeyboardMonitor: NSViewRepresentable {
    let onKeyDown: @MainActor (String) -> Void
    let onKeyUp: @MainActor (String) -> Void
    let onArrow: @MainActor (Int) -> Void
    let onSpace: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onKeyDown: onKeyDown, onKeyUp: onKeyUp, onArrow: onArrow, onSpace: onSpace)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.hostView = view
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.onKeyDown = onKeyDown
        context.coordinator.onKeyUp = onKeyUp
        context.coordinator.onArrow = onArrow
        context.coordinator.onSpace = onSpace
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    @MainActor
    final class Coordinator {
        var onKeyDown: @MainActor (String) -> Void
        var onKeyUp: @MainActor (String) -> Void
        var onArrow: @MainActor (Int) -> Void
        var onSpace: @MainActor () -> Void
        weak var hostView: NSView?
        private var monitor: Any?

        init(
            onKeyDown: @escaping @MainActor (String) -> Void,
            onKeyUp: @escaping @MainActor (String) -> Void,
            onArrow: @escaping @MainActor (Int) -> Void,
            onSpace: @escaping @MainActor () -> Void
        ) {
            self.onKeyDown = onKeyDown
            self.onKeyUp = onKeyUp
            self.onArrow = onArrow
            self.onSpace = onSpace
        }

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                // Leave events for other windows alone (file picker, alerts, …).
                if let self, let hostWindow = self.hostView?.window,
                   let eventWindow = event.window, eventWindow !== hostWindow {
                    return event
                }

                let modifiers = event.modifierFlags.intersection([.command, .control, .option])
                guard modifiers.isEmpty else { return event }

                // Space toggles Play/Stop.
                if event.keyCode == 49 {
                    if event.type == .keyDown, !event.isARepeat {
                        MainActor.assumeIsolated {
                            self?.onSpace()
                        }
                    }
                    return nil
                }

                // Left/right arrows browse the sheet.
                if event.keyCode == 123 || event.keyCode == 124 {
                    if event.type == .keyDown, !event.isARepeat {
                        let delta = event.keyCode == 123 ? -1 : 1
                        MainActor.assumeIsolated {
                            self?.onArrow(delta)
                        }
                    }
                    return nil
                }

                // Letter keys simulate piano keys.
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
