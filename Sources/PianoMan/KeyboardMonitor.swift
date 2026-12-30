import AppKit
import SwiftUI

/// Watches arrow keys for browsing, Space for Listen/Stop and R for resetting
/// the practice pointer. Consumes only the keys it uses, so menu shortcuts and
/// other controls keep working.
struct KeyboardMonitor: NSViewRepresentable {
    let onArrow: @MainActor (Int) -> Void
    let onSpace: @MainActor () -> Void
    let onReset: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onArrow: onArrow, onSpace: onSpace, onReset: onReset)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.hostView = view
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.onArrow = onArrow
        context.coordinator.onSpace = onSpace
        context.coordinator.onReset = onReset
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    @MainActor
    final class Coordinator {
        var onArrow: @MainActor (Int) -> Void
        var onSpace: @MainActor () -> Void
        var onReset: @MainActor () -> Void
        weak var hostView: NSView?
        private var monitor: Any?

        init(
            onArrow: @escaping @MainActor (Int) -> Void,
            onSpace: @escaping @MainActor () -> Void,
            onReset: @escaping @MainActor () -> Void
        ) {
            self.onArrow = onArrow
            self.onSpace = onSpace
            self.onReset = onReset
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

                // Space toggles Listen/Stop.
                if event.keyCode == 49 {
                    if event.type == .keyDown, !event.isARepeat {
                        MainActor.assumeIsolated {
                            self?.onSpace()
                        }
                    }
                    return nil
                }

                // R resets the practice pointer to the first note.
                if event.type == .keyDown, !event.isARepeat,
                   event.charactersIgnoringModifiers?.lowercased() == "r" {
                    MainActor.assumeIsolated {
                        self?.onReset()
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
