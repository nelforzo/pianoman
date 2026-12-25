import CoreGraphics
import Testing
@testable import PianomanCore

@Test func pitchMidiNumbers() {
    #expect(Pitch(.c, 4).midi == 60)
    #expect(Pitch(.a, 4).midi == 69)
    #expect(Pitch(.b, 3).midi == 59)
    #expect(Pitch(.c, 4, alter: 1).midi == 61)
    #expect(Pitch(.d, 4, alter: -1).midi == 61)
    #expect(Pitch(.c, 4, alter: 1).displayName == "C♯4")
}

@Test func drillFlattening() {
    let drill = DrillLibrary.fiveFingerWalk
    #expect(drill.notes.count == 11)
    #expect(drill.measureCount == 4)
    #expect(drill.notesByMeasure.map(\.count) == [4, 4, 2, 1])

    // First note of measure 2 is G4 on beat 0 of measure 2.
    let firstOfMeasure2 = drill.notesByMeasure[1][0]
    #expect(firstOfMeasure2.note.pitch == Pitch(.g, 4))
    #expect(firstOfMeasure2.beatInMeasure == 0)
    #expect(firstOfMeasure2.globalBeat == 4)

    // Whole note starts on beat 12.
    let last = drill.notes[10]
    #expect(last.note.value == .whole)
    #expect(last.globalBeat == 12)
    #expect(last.beatInMeasure == 0)

    #expect(drill.playableNoteIndices == Array(0..<11))
    #expect(drill.firstPlayableIndex == 0)
    #expect(drill.stepIndex(from: 0, by: 1) == 1)
    #expect(drill.stepIndex(from: 10, by: 1) == nil)
    #expect(drill.stepIndex(from: 0, by: -1) == nil)
}

@Test func restRenderingModel() {
    let drill = Drill(
        id: "rests",
        title: "Rests",
        measures: [
            [
                ScoreNote.rest(.quarter),
                ScoreNote(Pitch(.c, 4), .quarter),
                ScoreNote.rest(.half),
            ],
        ]
    )
    #expect(drill.notes.count == 3)
    #expect(drill.playableNoteIndices == [1])
    #expect(drill.notes[1].beatInMeasure == 1)
}

@Test func layoutPositionsForCPosition() {
    let drill = DrillLibrary.fiveFingerWalk
    let layout = NotationLayout(drill: drill, pageWidth: 824)
    let system = layout.systems[0]

    // C4 (index 0): one ledger line, one half-step below the staff, stem up.
    let c4 = layout.layout(forNoteAt: 0)!
    #expect(c4.center.y == system.staffBottom + 12)
    #expect(c4.ledgerYs == [system.staffBottom + 12])
    #expect(c4.stemDirection == .up)

    // D4 (index 1): in the space just below the staff, no ledger line.
    let d4 = layout.layout(forNoteAt: 1)!
    #expect(d4.center.y == system.staffBottom + 6)
    #expect(d4.ledgerYs.isEmpty)

    // E4 (index 2): bottom line.
    let e4 = layout.layout(forNoteAt: 2)!
    #expect(e4.center.y == system.staffBottom)

    // G4 (index 4): second line from the bottom.
    let g4 = layout.layout(forNoteAt: 4)!
    #expect(g4.center.y == system.staffBottom - 12)

    // Notes are ordered left-to-right within a measure.
    let xs = (0..<4).map { layout.layout(forNoteAt: $0)!.center.x }
    #expect(xs == xs.sorted())
    #expect(xs[1] - xs[0] == 34)

    #expect(layout.noteLayouts.count == drill.notes.count)
    #expect(layout.systems.count == 1)
}

@Test func layoutWrapsMeasuresOntoNewSystems() {
    let drill = DrillLibrary.slowClimb
    let layout = NotationLayout(drill: drill, pageWidth: 824)

    #expect(layout.systems.count == 2)
    #expect(layout.systems[0].measures.map(\.measureIndex) == [0, 1, 2, 3])
    #expect(layout.systems[1].measures.map(\.measureIndex) == [4])

    // Second system sits one system height lower and repeats clef/time signature.
    let first = layout.systems[0]
    let second = layout.systems[1]
    #expect(second.staffTop - first.staffTop == layout.metrics.systemHeight)
    #expect(second.clefX == first.clefX)
    #expect(second.timeSignatureX == first.timeSignatureX)

    // Whole note in the last measure is centred in its measure.
    let last = layout.layout(forNoteAt: drill.notes.count - 1)!
    let measure = second.measures[0]
    #expect(abs(last.center.x - (measure.contentStartX + measure.contentWidth / 2)) < 0.001)
}

@Test func stemDirectionsAtMiddleLine() {
    let drill = Drill(
        id: "stems",
        title: "Stems",
        measures: [
            [
                ScoreNote(Pitch(.b, 4), .quarter), // middle line: stem down
                ScoreNote(Pitch(.a, 4), .quarter), // space below: stem up? (G4 is delta 2, A4 is delta 3)
                ScoreNote(Pitch(.c, 4), .quarter),
                ScoreNote(Pitch(.c, 6), .quarter), // two ledger lines above the staff
            ],
        ]
    )
    let layout = NotationLayout(drill: drill, pageWidth: 500)
    #expect(layout.layout(forNoteAt: 0)!.stemDirection == .down)
    #expect(layout.layout(forNoteAt: 1)!.stemDirection == .up)
    #expect(layout.layout(forNoteAt: 3)!.ledgerYs.count == 2)
}

@Test func layoutBuildsChordHeads() {
    let drill = Drill(
        id: "chord-layout",
        title: "Chord layout",
        measures: [[
            ScoreNote(pitches: [Pitch(.c, 4), Pitch(.e, 4), Pitch(.g, 4)], value: .whole),
            ScoreNote(pitches: [Pitch(.c, 6), Pitch(.e, 6)], value: .whole),
        ]]
    )
    let layout = NotationLayout(drill: drill, pageWidth: 600)
    let system = layout.systems[0]

    let first = layout.layout(forNoteAt: 0)!
    #expect(first.heads.count == 3)
    #expect(first.heads.map(\.pitch.midi) == [60, 64, 67])
    // C4 has one ledger line; E4 and G4 are inside the staff.
    #expect(first.heads[0].ledgerYs.count == 1)
    #expect(first.heads[1].ledgerYs.isEmpty)
    #expect(first.heads[2].ledgerYs.isEmpty)
    #expect(first.center.y == first.heads[0].center.y)
    #expect(first.center.y == system.staffBottom + 12)
    // Higher pitch sits higher (smaller y).
    #expect(first.heads[1].center.y < first.heads[0].center.y)
    #expect(first.heads[2].center.y < first.heads[1].center.y)

    let second = layout.layout(forNoteAt: 1)!
    #expect(second.heads.count == 2)
    #expect(second.heads[0].pitch.displayName == "C6")
    #expect(second.heads[1].pitch.displayName == "E6")
    // Above the staff: both heads need ledger lines.
    #expect(!second.heads[0].ledgerYs.isEmpty)
    #expect(!second.heads[1].ledgerYs.isEmpty)
}

@Test func layoutHandlesKeySignatureDynamicPaddingAndChordSeconds() {
    let drill = Drill(
        id: "ks-chords",
        title: "KeySig & Chords",
        clef: .treble,
        keySignatureFifths: -3,
        timeSignature: TimeSignature(beats: 12, beatUnit: 8),
        measures: [[
            // Adjacent second (C4 + D4) with accidentals, plus a very high note (E6).
            ScoreNote(pitches: [Pitch(.c, 4, alter: 1), Pitch(.d, 4, alter: 1)], value: .quarter),
            ScoreNote(Pitch(.e, 6), .quarter),
        ]]
    )
    let layout = NotationLayout(drill: drill, pageWidth: 600)
    let system = layout.systems[0]

    // Key signature shifts time signature right.
    #expect(system.timeSignatureX > system.keySignatureX + 30)
    // Dynamic top padding prevents E6 from clipping above y = 0.
    let e6 = layout.layout(forNoteAt: 1)!
    #expect(e6.heads[0].center.y > 10)

    // Adjacent second offsets the upper notehead and staggers accidentals.
    let chord = layout.layout(forNoteAt: 0)!
    #expect(chord.heads.count == 2)
    #expect(chord.heads[1].center.x > chord.heads[0].center.x)
    #expect(chord.heads[1].accidentalXOffset < chord.heads[0].accidentalXOffset)
}
