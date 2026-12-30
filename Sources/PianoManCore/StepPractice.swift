import Foundation

/// Step-mode practice: the cursor waits on the expected note (or chord);
/// playing it advances to the next event, playing anything else is reported as
/// a wrong note and the cursor stays put. For chords, all pitches must be
/// played (in any order; arpeggiating a chord works). Pure state machine,
/// independent of UI/audio.
public struct StepPractice: Sendable {
    public enum Outcome: Equatable, Sendable {
        case ignored
        case correct(noteIndex: Int, finished: Bool)
        case wrong(playedMidiNote: Int, expectedMidiNote: Int)
        /// Some notes of a chord were played; the rest are still needed.
        case chordProgress(noteIndex: Int, remainingMidiNotes: [Int])
    }

    public let drill: Drill
    public private(set) var cursorIndex: Int
    public private(set) var completed = false
    public private(set) var correctCount = 0
    public private(set) var wrongCount = 0
    /// Pitch set of the current event that still needs to be played.
    public private(set) var remainingChordNotes: Set<Int> = []

    public init(drill: Drill) {
        self.drill = drill
        let start = drill.firstPlayableIndex ?? 0
        self.cursorIndex = start
        if drill.notes.indices.contains(start) {
            self.remainingChordNotes = Set(drill.notes[start].note.midiNotes)
        }
    }

    /// Note currently under the cursor (the last note once completed).
    public var currentNote: DrillNote? {
        drill.notes.indices.contains(cursorIndex) ? drill.notes[cursorIndex] : nil
    }

    /// MIDI numbers of the event the player must play next (empty when done).
    public var expectedMidiNotes: [Int] {
        guard !completed, let currentNote else { return [] }
        return currentNote.note.midiNotes
    }

    /// Single-note convenience: first expected pitch.
    public var expectedMidiNote: Int? {
        expectedMidiNotes.first
    }

    /// 1-based position among the playable events.
    public var position: Int {
        (drill.playableNoteIndices.firstIndex(of: cursorIndex) ?? 0) + 1
    }

    public var playableCount: Int {
        drill.playableNoteIndices.count
    }

    public mutating func restart() {
        cursorIndex = drill.firstPlayableIndex ?? 0
        completed = false
        correctCount = 0
        wrongCount = 0
        remainingChordNotes = Set(currentNote?.note.midiNotes ?? [])
    }

    /// Manual browsing (arrow keys). Moving off the last note re-opens the drill.
    public mutating func moveCursor(by delta: Int) {
        if let next = drill.stepIndex(from: cursorIndex, by: delta) {
            cursorIndex = next
            completed = false
            remainingChordNotes = Set(currentNote?.note.midiNotes ?? [])
        }
    }

    @discardableResult
    public mutating func handle(_ event: NoteInputEvent) -> Outcome {
        guard event.kind == .noteOn, !completed else { return .ignored }
        let expected = expectedMidiNotes
        guard !expected.isEmpty else { return .ignored }

        if expected.count == 1 {
            guard event.midiNote == expected[0] else {
                wrongCount += 1
                return .wrong(playedMidiNote: event.midiNote, expectedMidiNote: expected[0])
            }
            return advanceAfterCorrect()
        }

        // Chord: accept its notes in any order, one at a time or together.
        if remainingChordNotes.contains(event.midiNote) {
            remainingChordNotes.remove(event.midiNote)
            if remainingChordNotes.isEmpty {
                return advanceAfterCorrect()
            }
            return .chordProgress(
                noteIndex: cursorIndex,
                remainingMidiNotes: remainingChordNotes.sorted()
            )
        }
        if expected.contains(event.midiNote) {
            return .ignored // this chord tone was already played
        }
        wrongCount += 1
        return .wrong(playedMidiNote: event.midiNote, expectedMidiNote: expected[0])
    }

    private mutating func advanceAfterCorrect() -> Outcome {
        let noteIndex = cursorIndex
        correctCount += 1
        if let next = drill.stepIndex(from: cursorIndex, by: 1) {
            cursorIndex = next
            remainingChordNotes = Set(currentNote?.note.midiNotes ?? [])
            return .correct(noteIndex: noteIndex, finished: false)
        } else {
            completed = true
            remainingChordNotes = []
            return .correct(noteIndex: noteIndex, finished: true)
        }
    }
}
