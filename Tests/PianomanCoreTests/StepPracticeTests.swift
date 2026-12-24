import Testing
@testable import PianomanCore

private func noteOn(_ midi: Int) -> NoteInputEvent {
    NoteInputEvent(kind: .noteOn, midiNote: midi, velocity: 96, source: .simulator, timestamp: 0)
}

private func noteOff(_ midi: Int) -> NoteInputEvent {
    NoteInputEvent(kind: .noteOff, midiNote: midi, velocity: 0, source: .simulator, timestamp: 0)
}

@Test func stepPracticeStartsOnFirstPlayableNote() {
    let practice = StepPractice(drill: DrillLibrary.fiveFingerWalk)
    #expect(practice.cursorIndex == 0)
    #expect(practice.expectedMidiNote == 60)
    #expect(practice.currentNote?.note.pitch == Pitch(.c, 4))
    #expect(practice.position == 1)
    #expect(practice.playableCount == 11)
    #expect(!practice.completed)
}

@Test func stepPracticeSkipsRests() {
    let drill = Drill(
        id: "rest-first",
        title: "Rest first",
        measures: [
            [ScoreNote.rest(.quarter), ScoreNote(Pitch(.c, 4), .quarter), ScoreNote.rest(.half)],
        ]
    )
    let practice = StepPractice(drill: drill)
    #expect(practice.cursorIndex == 1)
    #expect(practice.expectedMidiNote == 60)
    #expect(practice.position == 1)
    #expect(practice.playableCount == 1)
}

@Test func stepPracticeCorrectAdvancesAndWrongStays() {
    var practice = StepPractice(drill: DrillLibrary.fiveFingerWalk)

    // Wrong note: cursor stays, reported as wrong.
    #expect(practice.handle(noteOn(64)) == .wrong(playedMidiNote: 64, expectedMidiNote: 60))
    #expect(practice.cursorIndex == 0)
    #expect(practice.wrongCount == 1)

    // Note-off is ignored.
    #expect(practice.handle(noteOff(64)) == .ignored)

    // Correct note advances.
    #expect(practice.handle(noteOn(60)) == .correct(noteIndex: 0, finished: false))
    #expect(practice.cursorIndex == 1)
    #expect(practice.expectedMidiNote == 62)
    #expect(practice.position == 2)
    #expect(practice.correctCount == 1)
    #expect(!practice.completed)
}

@Test func stepPracticeCompletesAfterLastNote() {
    var practice = StepPractice(drill: DrillLibrary.fiveFingerWalk)
    let expected = DrillLibrary.fiveFingerWalk.notes.compactMap { $0.note.pitch?.midi }
    #expect(expected.count == 11)

    for (offset, midi) in expected.enumerated() {
        let outcome = practice.handle(noteOn(midi))
        let isLast = offset == expected.count - 1
        #expect(outcome == .correct(noteIndex: offset, finished: isLast))
    }

    #expect(practice.completed)
    #expect(practice.expectedMidiNote == nil)
    #expect(practice.correctCount == 11)
    #expect(practice.position == 11)

    // Further note-ons are ignored once complete.
    #expect(practice.handle(noteOn(60)) == .ignored)
}

@Test func stepPracticeRestartAndManualCursor() {
    var practice = StepPractice(drill: DrillLibrary.fiveFingerWalk)
    _ = practice.handle(noteOn(60))
    _ = practice.handle(noteOn(62))
    #expect(practice.cursorIndex == 2)

    practice.moveCursor(by: -1)
    #expect(practice.cursorIndex == 1)
    #expect(practice.expectedMidiNote == 62)

    practice.moveCursor(by: -1)
    #expect(practice.cursorIndex == 0)
    practice.moveCursor(by: -1)
    #expect(practice.cursorIndex == 0)

    practice.restart()
    #expect(practice.cursorIndex == 0)
    #expect(practice.correctCount == 0)
    #expect(practice.wrongCount == 0)
    #expect(!practice.completed)
}

@Test func stepPracticeMoveFromCompletedReopensManually() {
    var practice = StepPractice(drill: DrillLibrary.fiveFingerWalk)
    for note in DrillLibrary.fiveFingerWalk.notes {
        guard let midi = note.note.pitch?.midi else { continue }
        _ = practice.handle(noteOn(midi))
    }
    #expect(practice.completed)

    practice.moveCursor(by: -1)
    #expect(!practice.completed)
    #expect(practice.cursorIndex == 9)
    #expect(practice.expectedMidiNote == 64)
}
