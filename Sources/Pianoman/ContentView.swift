import Combine
import Foundation
import SwiftUI
import PianomanCore
import PianomanMedia

/// Holds the current drill, cursor position and live input state. A plain
/// `ObservableObject` (not `@State`-based) because the Command Line Tools SDK
/// does not ship the SwiftUI macro plugin.
@MainActor
final class SessionModel: ObservableObject {
    let drills = DrillLibrary.all

    @Published var drillIndex = 0 {
        didSet {
            guard drills.indices.contains(drillIndex) else { return }
            cursorIndex = drills[drillIndex].firstPlayableIndex ?? 0
        }
    }

    @Published var cursorIndex = 0

    // Live input
    @Published private(set) var pressedNotes: Set<Int> = []
    @Published private(set) var lastEvent: NoteInputEvent?
    @Published private(set) var midiSources: [MIDIDevice] = []
    @Published private(set) var midiDestinations: [MIDIDevice] = []
    @Published private(set) var midiAvailable = false

    private var midiNotes: Set<Int> = []
    private var simulatorNotes: Set<Int> = []
    private let midi = MIDIService()

    init() {
        midi.setEventHandler { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event)
            }
        }
        midi.setDevicesHandler { [weak self] sources, destinations in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.midiSources = sources
                self.midiDestinations = destinations
                if sources.isEmpty {
                    self.midiNotes.removeAll()
                    self.pressedNotes = self.midiNotes.union(self.simulatorNotes)
                }
            }
        }
        midiAvailable = midi.start()
    }

    deinit {
        midi.stop()
    }

    var drill: Drill { drills[drillIndex] }

    var inputStatusText: String {
        if midiSources.isEmpty {
            return midiAvailable ? "Keyboard simulator" : "Keyboard simulator (MIDI unavailable)"
        }
        return midiSources.map(\.name).joined(separator: ", ")
    }

    var hasMIDIInput: Bool { !midiSources.isEmpty }

    var outputStatusText: String? {
        guard !midiDestinations.isEmpty else { return nil }
        return "Echoing keys to \(midiDestinations.map(\.name).joined(separator: ", "))"
    }

    var lastNoteText: String? {
        guard let lastEvent else { return nil }
        return "\(lastEvent.pitch.displayName) · vel \(lastEvent.velocity)"
    }

    func moveCursor(by delta: Int) {
        if let next = drill.stepIndex(from: cursorIndex, by: delta) {
            cursorIndex = next
        }
    }

    func resetCursor() {
        cursorIndex = drill.firstPlayableIndex ?? 0
    }

    // MARK: - Keyboard simulator

    func simulatorKeyDown(_ key: String) {
        guard let midiNote = KeyboardSimulator.midiNote(for: key) else { return }
        guard !simulatorNotes.contains(midiNote) else { return }
        midi.sendNoteOn(midiNote: midiNote, velocity: 96)
        handle(
            NoteInputEvent(
                kind: .noteOn,
                midiNote: midiNote,
                velocity: 96,
                source: .simulator,
                timestamp: Date().timeIntervalSinceReferenceDate
            )
        )
    }

    func simulatorKeyUp(_ key: String) {
        guard let midiNote = KeyboardSimulator.midiNote(for: key) else { return }
        guard simulatorNotes.contains(midiNote) else { return }
        midi.sendNoteOff(midiNote: midiNote)
        handle(
            NoteInputEvent(
                kind: .noteOff,
                midiNote: midiNote,
                velocity: 0,
                source: .simulator,
                timestamp: Date().timeIntervalSinceReferenceDate
            )
        )
    }

    // MARK: - Input handling

    private func handle(_ event: NoteInputEvent) {
        var notes = event.source == .midi ? midiNotes : simulatorNotes
        switch event.kind {
        case .noteOn:
            notes.insert(event.midiNote)
        case .noteOff:
            notes.remove(event.midiNote)
        }
        if event.source == .midi {
            midiNotes = notes
        } else {
            simulatorNotes = notes
        }
        pressedNotes = midiNotes.union(simulatorNotes)
        if event.kind == .noteOn {
            lastEvent = event
        }
    }
}

struct ContentView: View {
    @StateObject private var model = SessionModel()
    @FocusState private var isFocused: Bool

    private var drill: Drill { model.drill }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            GeometryReader { geometry in
                let sheetWidth = min(max(geometry.size.width - 64, 360), 900)

                ScrollView {
                    VStack(spacing: 16) {
                        drillHeader(width: sheetWidth)
                        NotationSheet(drill: drill, cursorIndex: model.cursorIndex, maxWidth: sheetWidth)
                        inputPanel(width: sheetWidth)
                        controls(width: sheetWidth)
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .background(
            KeyboardMonitor(
                onKeyDown: { model.simulatorKeyDown($0) },
                onKeyUp: { model.simulatorKeyUp($0) }
            )
            .frame(width: 0, height: 0)
        )
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.leftArrow) {
            model.moveCursor(by: -1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            model.moveCursor(by: 1)
            return .handled
        }
        .onAppear {
            model.resetCursor()
            isFocused = true
        }
        .onChange(of: model.drillIndex) { _, _ in
            isFocused = true
        }
    }

    private var topBar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "pianokeys")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Pianoman")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("Learn piano, one note at a time")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Picker("Drill", selection: $model.drillIndex) {
                ForEach(Array(model.drills.enumerated()), id: \.offset) { index, drill in
                    Text(drill.title).tag(index)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)
        }
        .padding(.horizontal, 32)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private func drillHeader(width: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(drill.title)
                    .font(.title2.weight(.semibold))
                Text(drill.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                chip(drill.clef.displayName)
                chip(drill.timeSignature.display)
            }
        }
        .frame(width: width)
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private func inputPanel(width: CGFloat) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(model.hasMIDIInput ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 8, height: 8)

                Text("Input: \(model.inputStatusText)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                if let last = model.lastNoteText {
                    Text("· Last: \(last)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer()

                if let output = model.outputStatusText {
                    Text(output)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Play with A W S E D F T G Y H U J K")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: width)

            PianoKeyboardView(pressedNotes: model.pressedNotes, width: min(width, 600))
        }
        .padding(.top, 2)
    }

    private func controls(width: CGFloat) -> some View {
        let cursorIndex = model.cursorIndex
        let note = drill.notes.indices.contains(cursorIndex) ? drill.notes[cursorIndex] : nil
        let position = drill.playableNoteIndices.firstIndex(of: cursorIndex).map { $0 + 1 } ?? 0
        let playableCount = drill.playableNoteIndices.count

        return HStack(spacing: 12) {
            Button {
                model.moveCursor(by: -1)
            } label: {
                Label("Previous", systemImage: "chevron.left")
            }
            .disabled(drill.stepIndex(from: cursorIndex, by: -1) == nil)

            Button {
                model.moveCursor(by: 1)
            } label: {
                Label("Next", systemImage: "chevron.right")
            }
            .buttonStyle(.borderedProminent)
            .disabled(drill.stepIndex(from: cursorIndex, by: 1) == nil)

            Spacer()

            if let note, let pitch = note.note.pitch {
                HStack(spacing: 8) {
                    Text(pitch.displayName)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospaced()
                    Text("\(note.note.value.displayName) · \(position) of \(playableCount)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Text("A–K play · ← → step")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(width: width)
        .padding(.top, 2)
    }
}
