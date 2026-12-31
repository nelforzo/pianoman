import AppKit
import SwiftUI

extension Notification.Name {
    static let pianoManImportScore = Notification.Name("PianoMan.importScore")
}

private func openMusicLink(_ string: String) {
    guard let url = URL(string: string) else { return }
    NSWorkspace.shared.open(url)
}

@main
struct PianoManApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model: SessionModel

    @MainActor
    init() {
        // Dev aid: `PianoMan --snapshot out.png [--width 900] [--drill 0] [--cursor 2]`
        if SnapshotMode.runIfRequested() {
            exit(0)
        }
        _model = StateObject(wrappedValue: SessionModel())
    }

    var body: some Scene {
        Window("Piano Man", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 920, minHeight: 620)
        }
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Find Music") {
                Button("Import Score…") {
                    NotificationCenter.default.post(name: .pianoManImportScore, object: nil)
                }
                .keyboardShortcut("i", modifiers: .command)

                Divider()

                Menu("Classical MIDI") {
                    Button("Piano MIDI (piano-midi.de)") {
                        openMusicLink("https://www.piano-midi.de/")
                    }
                    Button("Kunst der Fuge") {
                        openMusicLink("https://www.kunstderfuge.com/")
                    }
                    Button("Classical Archives") {
                        openMusicLink("https://www.classicalarchives.com/")
                    }
                    Button("Mutopia Project (public domain)") {
                        openMusicLink("https://www.mutopiaproject.org/")
                    }
                }

                Menu("Contemporary & General MIDI") {
                    Button("BitMidi") {
                        openMusicLink("https://bitmidi.com/")
                    }
                    Button("MIDIWorld") {
                        openMusicLink("https://www.midiworld.com/")
                    }
                    Button("FreeMIDI") {
                        openMusicLink("https://freemidi.org/")
                    }
                }

                Menu("Scores & MusicXML") {
                    Button("MuseScore") {
                        openMusicLink("https://musescore.com/")
                    }
                    Button("OpenScore (public domain, CC)") {
                        openMusicLink("https://github.com/OpenScore")
                    }
                    Button("IMSLP (sheet music PDFs)") {
                        openMusicLink("https://imslp.org/")
                    }
                }
            }
        }

        Settings {
            SettingsView(model: model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
