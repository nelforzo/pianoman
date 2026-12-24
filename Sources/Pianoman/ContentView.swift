import Combine
import Foundation
import SwiftUI
import PianomanCore
import PianomanMedia

enum SessionFeedback: Equatable {
    case none
    case correct(noteName: String)
    case wrong(playedMidi: Int, playedName: String, expectedMidi: Int, expectedName: String)
    case completed
}

/// Holds the drill, step-mode practice state, live input and audio. A plain
/// `ObservableObject` (not `@State`-based) because the Command Line Tools SDK
/// does not ship the SwiftUI macro plugin.
@MainActor
final class SessionModel: ObservableObject {
    let drills = DrillLibrary.all

    @Published var drillIndex = 0 {
        didSet {
            guard drillIndex != oldValue, drills.indices.contains(drillIndex) else { return }
            resetPractice()
        }
    }

    @Published private(set) var cursorIndex = 0
    @Published private(set) var completed = false
    @Published private(set) var feedback: SessionFeedback = .none

    // Live input
    @Published private(set) var pressedNotes: Set<Int> = []
    @Published private(set) var lastEvent: NoteInputEvent?
    @Published private(set) var midiSources: [MIDIDevice] = []
    @Published private(set) var midiDestinations: [MIDIDevice] = []
    @Published private(set) var midiAvailable = false
    @Published private(set) var audioAvailable = true
    @Published private(set) var audioIssue: String?

    private var practice: StepPractice
    private var midiNotes: Set<Int> = []
    private var simulatorNotes: Set<Int> = []
    private let midi = MIDIService()
    private let sampler = PianoSampler()
    private var feedbackTask: Task<Void, Never>?

    init() {
        practice = StepPractice(drill: drills[0])
        cursorIndex = practice.cursorIndex

        audioAvailable = sampler.ensureRunning()
        audioIssue = sampler.loadError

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

    // MARK: - Derived state

    var drill: Drill { drills[drillIndex] }
    var currentNote: DrillNote? { practice.currentNote }
    var position: Int { practice.position }
    var playableCount: Int { practice.playableCount }
    var expectedMidiNote: Int? { practice.expectedMidiNote }

    var cursorState: PracticeCursorState {
        if completed { return .completed }
        if case .wrong = feedback { return .wrong }
        return .normal
    }

    var wrongNotes: Set<Int> {
        if case .wrong(let playedMidi, _, _, _) = feedback {
            return [playedMidi]
        }
        return []
    }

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

    // MARK: - Navigation / practice controls

    func moveCursor(by delta: Int) {
        practice.moveCursor(by: delta)
        syncFromPractice()
        cancelTransientFeedback()
        feedback = completed ? .completed : .none
    }

    func restart() {
        practice.restart()
        syncFromPractice()
        cancelTransientFeedback()
        feedback = .none
    }

    func playHint() {
        guard let midiNote = practice.expectedMidiNote else { return }
        sampler.playNote(midiNote: midiNote, velocity: 90, duration: 0.7)
        midi.sendNoteOn(midiNote: midiNote, velocity: 90)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(0.7))
            self?.midi.sendNoteOff(midiNote: midiNote)
        }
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

    // MARK: - Input handling and judging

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

        // Simulated keys have no piano behind them, so the app sounds them.
        if event.source == .simulator {
            switch event.kind {
            case .noteOn:
                sampler.noteOn(midiNote: event.midiNote, velocity: event.velocity)
            case .noteOff:
                sampler.noteOff(midiNote: event.midiNote)
            }
        }

        guard event.kind == .noteOn else { return }
        lastEvent = event

        switch practice.handle(event) {
        case .ignored:
            break
        case .correct(let noteIndex, let finished):
            syncFromPractice()
            if finished {
                cancelTransientFeedback()
                feedback = .completed
            } else {
                let name = drill.notes.indices.contains(noteIndex)
                    ? (drill.notes[noteIndex].note.pitch?.displayName ?? event.pitch.displayName)
                    : event.pitch.displayName
                setTransientFeedback(.correct(noteName: name), clearAfter: 0.65)
            }
        case .wrong(let played, let expected):
            setTransientFeedback(
                .wrong(
                    playedMidi: played,
                    playedName: Pitch.fromMIDI(played).displayName,
                    expectedMidi: expected,
                    expectedName: Pitch.fromMIDI(expected).displayName
                ),
                clearAfter: 1.6
            )
        }
    }

    private func syncFromPractice() {
        cursorIndex = practice.cursorIndex
        completed = practice.completed
    }

    private func resetPractice() {
        cancelTransientFeedback()
        practice = StepPractice(drill: drill)
        syncFromPractice()
        feedback = .none
    }

    private func setTransientFeedback(_ newFeedback: SessionFeedback, clearAfter seconds: TimeInterval) {
        feedbackTask?.cancel()
        feedback = newFeedback
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            if self.feedback == newFeedback {
                self.feedback = .none
            }
        }
    }

    private func cancelTransientFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
    }
}

struct ContentView: View {
    @StateObject private var model = SessionModel()

    private var drill: Drill { model.drill }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            GeometryReader { geometry in
                let sheetWidth = min(max(geometry.size.width - 64, 360), 900)

                ScrollView {
                    VStack(spacing: 16) {
                        drillHeader(width: sheetWidth)
                        NotationSheet(
                            drill: drill,
                            cursorIndex: model.cursorIndex,
                            maxWidth: sheetWidth,
                            cursorState: model.cursorState
                        )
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
                onKeyUp: { model.simulatorKeyUp($0) },
                onArrow: { model.moveCursor(by: $0) }
            )
            .frame(width: 0, height: 0)
        )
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

                if let audioIssue = model.audioIssue {
                    Text("Audio: \(audioIssue)")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                } else if let output = model.outputStatusText {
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

            PianoKeyboardView(
                pressedNotes: model.pressedNotes,
                wrongNotes: model.wrongNotes,
                width: min(width, 600)
            )
        }
        .padding(.top, 2)
    }

    private func controls(width: CGFloat) -> some View {
        let note = model.currentNote
        let position = model.position
        let count = model.playableCount

        return HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    model.playHint()
                } label: {
                    Label("Hear it", systemImage: "speaker.wave.2.fill")
                }
                .disabled(model.completed || model.expectedMidiNote == nil)

                Button {
                    model.restart()
                } label: {
                    Label("Restart", systemImage: "arrow.counterclockwise")
                }
            }

            Spacer()

            VStack(spacing: 2) {
                if let note, let pitch = note.note.pitch {
                    HStack(spacing: 8) {
                        Text(pitch.displayName)
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .monospaced()
                        Text("\(note.note.value.displayName) · \(position) of \(count)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                feedbackLine
            }

            Spacer()

            Text(model.completed ? "Restart or pick another drill" : "← → browse")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(width: width)
        .padding(.top, 2)
    }

    @ViewBuilder
    private var feedbackLine: some View {
        switch model.feedback {
        case .none:
            if let midi = model.expectedMidiNote {
                Text("Play \(Pitch.fromMIDI(midi).displayName) to continue")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
            } else {
                Text(" ")
                    .font(.callout)
            }
        case .correct(let noteName):
            Text("✓ \(noteName) — correct")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.green)
        case .wrong(_, let playedName, _, let expectedName):
            Text("✗ Heard \(playedName) — play \(expectedName)")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.red)
        case .completed:
            Text("✓ Drill complete — nice work!")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.green)
        }
    }
}
