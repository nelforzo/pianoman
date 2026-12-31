import SwiftUI
import PianoManCore

/// Standard macOS Settings window (⌘,) with categorized preferences.
struct SettingsView: View {
    @ObservedObject var model: SessionModel

    var body: some View {
        TabView {
            DisplaySettingsView(model: model)
                .tabItem { Label("Display", systemImage: "textformat") }
            ImportSettingsView(model: model)
                .tabItem { Label("Import", systemImage: "square.and.arrow.down") }
        }
        .frame(width: 520, height: 300)
    }
}

private struct DisplaySettingsView: View {
    @ObservedObject var model: SessionModel

    private var preview: String {
        [Pitch(.c, 4), Pitch(.e, 4, alter: -1), Pitch(.f, 4, alter: 1)]
            .map { $0.displayName(style: model.noteNameStyle) }
            .joined(separator: " · ")
    }

    var body: some View {
        Form {
            Section {
                Picker("Note names", selection: $model.noteNameStyle) {
                    ForEach(NoteNameStyle.allCases, id: \.self) { style in
                        Text(style.title).tag(style)
                    }
                }
                HStack {
                    Text("Preview")
                    Spacer()
                    Text(preview)
                        .foregroundStyle(.secondary)
                        .monospaced()
                }
            } header: {
                Text("Note names")
            } footer: {
                Text("Applies to the next-note display, on-screen keyboard, hints, and feedback. Accidentals keep the written spelling (for example E♭ becomes Mi♭).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ImportSettingsView: View {
    @ObservedObject var model: SessionModel

    var body: some View {
        Form {
            Section {
                Picker("MIDI hands", selection: $model.midiHandSplit) {
                    Text("Auto").tag(MIDIHandSplit.automatic)
                    Text("Split at C3").tag(MIDIHandSplit.pitch(48))
                    Text("Split at C4").tag(MIDIHandSplit.pitch(60))
                    Text("Split at C5").tag(MIDIHandSplit.pitch(72))
                }

                Picker("MIDI grid", selection: $model.midiGrid) {
                    Text("Auto").tag(0.0)
                    Text("1/8").tag(0.5)
                    Text("1/16").tag(0.25)
                    Text("1/32").tag(0.125)
                    Text("1/64").tag(0.0625)
                }

                Picker("MIDI pickup", selection: $model.midiPickup) {
                    Text("Auto").tag(MIDIPickup.automatic)
                    Text("Off").tag(MIDIPickup.none)
                    Text("½ beat").tag(MIDIPickup.beats(0.5))
                    Text("1 beat").tag(MIDIPickup.beats(1.0))
                    Text("1½ beats").tag(MIDIPickup.beats(1.5))
                    Text("2 beats").tag(MIDIPickup.beats(2.0))
                }
            } header: {
                Text("MIDI import")
            } footer: {
                Text("Changes apply immediately and re-parse your imported MIDI library. Auto grid starts at 1/16 and refines to 1/32 or 1/64 when ornaments would otherwise collapse; auto pickup detects a likely anacrusis.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
