import Foundation

/// Step-mode practice: the cursor waits on the expected note; playing it
/// advances to the next note, playing anything else is reported as a wrong
/// note and the cursor stays put. Pure state machine, independent of UI/audio.
public struct StepPractice: Sendable {
    public enum Outcome: Equatable, Sendable {
        case ignored
        case correct(noteIndex: Int, finished: Bool)
        case wrong(playedMidiNote: Int, expectedMidiNote: Int)
    }

    public let drill: Drill
    public private(set) var cursorIndex: Int
    public private(set) var completed = false
    public private(set) var correctCount = 0
    public private(set) var wrongCount = 0

    public init(drill: Drill) {
        self.drill = drill
        self.cursorIndex = drill.firstPlayableIndex ?? 0
    }

    /// Note currently under the cursor (the last note once completed).
    public var currentNote: DrillNote? {
        drill.notes.indices.contains(cursorIndex) ? drill.notes[cursorIndex] : nil
    }

    /// MIDI number of the note the player must play next, or `nil` when done.
    public var expectedMidiNote: Int? {
        guard !completed else { return nil }
        return currentNote?.note.pitch?.midi
    }

    /// 1-based position among the playable notes.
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
    }

    /// Manual browsing (arrow keys). Moving off the last note re-opens the drill.
    public mutating func moveCursor(by delta: Int) {
        if let next = drill.stepIndex(from: cursorIndex, by: delta) {
            cursorIndex = next
            completed = false
        }
    }

    @discardableResult
    public mutating func handle(_ event: NoteInputEvent) -> Outcome {
        guard event.kind == .noteOn, !completed else { return .ignored }
        guard let expected = expectedMidiNote else { return .ignored }

        if event.midiNote == expected {
            let noteIndex = cursorIndex
            correctCount += 1
            if let next = drill.stepIndex(from: cursorIndex, by: 1) {
                cursorIndex = next
                return .correct(noteIndex: noteIndex, finished: false)
            } else {
                completed = true
                return .correct(noteIndex: noteIndex, finished: true)
            }
        } else {
            wrongCount += 1
            return .wrong(playedMidiNote: event.midiNote, expectedMidiNote: expected)
        }
    }
}
