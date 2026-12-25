import CoreGraphics
import Testing
@testable import PianomanCore

@Test func grandStaffLayoutPairsStavesAndAlignsBarlines() {
    let right = Drill(
        id: "piece-rh",
        title: "Right",
        clef: .treble,
        measures: [
            [ScoreNote(Pitch(.e, 4), .whole)],
            [ScoreNote(Pitch(.d, 4), .whole)],
        ],
        pieceID: "piece",
        hand: .right
    )
    let left = Drill(
        id: "piece-lh",
        title: "Left",
        clef: .bass,
        measures: [
            [ScoreNote(Pitch(.c, 3), .whole)],
            [ScoreNote(Pitch(.g, 2), .whole)],
        ],
        pieceID: "piece",
        hand: .left
    )

    let layout = GrandStaffLayout(rightDrill: right, leftDrill: left, pageWidth: 600)
    #expect(layout.systems.count == 1)
    #expect(layout.size.width == layout.rightLayout.size.width)

    let system = layout.systems[0]
    #expect(system.rightStaffTop == 24)
    #expect(system.rightStaffBottom - system.rightStaffTop == layout.rightLayout.metrics.staffHeight)
    #expect(system.leftStaffTop - system.rightStaffBottom == 50)
    #expect(system.leftStaffBottom - system.leftStaffTop == layout.leftLayout.metrics.staffHeight)
    #expect(layout.size.height == system.leftStaffBottom + 18)

    // Applying the per-system offsets lands each staff at the grand positions.
    let rightOriginal = layout.rightLayout.systems[0]
    let leftOriginal = layout.leftLayout.systems[0]
    #expect(abs((rightOriginal.staffTop + layout.rightSystemOffsets[0]) - system.rightStaffTop) < 1e-9)
    #expect(abs((leftOriginal.staffTop + layout.leftSystemOffsets[0]) - system.leftStaffTop) < 1e-9)

    // Barlines line up with the right layout's measures.
    #expect(system.measureBarlines.count == 2)
    #expect(abs(system.measureBarlines[0].x - (rightOriginal.measures[0].x + rightOriginal.measures[0].width)) < 1e-9)
    #expect(abs(system.measureBarlines[1].x - (rightOriginal.measures[1].x + rightOriginal.measures[1].width)) < 1e-9)
    #expect(system.measureBarlines[0].isFinal == false)
    #expect(system.measureBarlines[1].isFinal == true)

    // Both hands' notes start at the same x positions (time alignment).
    let rightNote = layout.rightLayout.layout(forNoteAt: 0)!
    let leftNote = layout.leftLayout.layout(forNoteAt: 0)!
    #expect(abs(rightNote.center.x - leftNote.center.x) < 1e-9)
}

@Test func grandStaffLayoutPadsShorterHandPreservingNoteIndices() {
    let right = Drill(
        id: "piece-rh",
        title: "Right",
        clef: .treble,
        timeSignature: .common,
        measures: [
            [ScoreNote(Pitch(.c, 4), .quarter), ScoreNote(Pitch(.d, 4), .quarter), ScoreNote(Pitch(.e, 4), .half)],
            [ScoreNote(Pitch(.c, 4), .whole)],
            [ScoreNote(Pitch(.c, 4), .whole)],
        ],
        pieceID: "piece",
        hand: .right
    )
    let left = Drill(
        id: "piece-lh",
        title: "Left",
        clef: .bass,
        timeSignature: .common,
        measures: [
            [ScoreNote(Pitch(.c, 3), .whole)],
        ],
        pieceID: "piece",
        hand: .left
    )

    let layout = GrandStaffLayout(rightDrill: right, leftDrill: left, pageWidth: 900)
    #expect(layout.rightLayout.drill.measureCount == 3)
    #expect(layout.leftLayout.drill.measureCount == 3)
    // Original left-hand note index 0 is preserved; extra measures are rests.
    #expect(layout.leftLayout.layout(forNoteAt: 0)?.note.note.pitch == Pitch(.c, 3))
    #expect(layout.leftLayout.drill.notesByMeasure[1].allSatisfy { $0.note.isRest })
    #expect(layout.leftLayout.drill.notesByMeasure[2].allSatisfy { $0.note.isRest })
    #expect(layout.leftLayout.drill.notesByMeasure[1].reduce(0.0) { $0 + $1.note.beats } == 4)
    #expect(layout.leftLayout.drill.notesByMeasure[2].reduce(0.0) { $0 + $1.note.beats } == 4)
    #expect(layout.systems.count == layout.rightLayout.systems.count)
    #expect(layout.systems.count == layout.leftLayout.systems.count)
}

@Test func paddedMeasuresLeavesCompleteDrillsUnchanged() {
    let drill = DrillLibrary.fiveFingerWalk
    let same = drill.paddedMeasures(to: drill.measureCount)
    #expect(same.measureCount == drill.measureCount)
    #expect(same.notes.count == drill.notes.count)

    let padded = drill.paddedMeasures(to: drill.measureCount + 2)
    #expect(padded.measureCount == drill.measureCount + 2)
    #expect(padded.notes.count > drill.notes.count)
    #expect(padded.playableNoteIndices == drill.playableNoteIndices)
    #expect(padded.notesByMeasure[drill.measureCount].allSatisfy { $0.note.isRest })
}

@Test func singleLineWidthsKeepLayoutsOnOneSystem() {
    let drill = DrillLibrary.slowClimb
    let width = NotationLayout.singleLineWidth(for: drill)
    let layout = NotationLayout(drill: drill, pageWidth: width)
    #expect(layout.systems.count == 1)
    #expect(layout.systems[0].measures.count == drill.measureCount)
    #expect(layout.pageWidth == width)

    // A wrapped layout at a smaller width still uses multiple systems.
    let narrow = NotationLayout(drill: drill, pageWidth: 600)
    #expect(narrow.systems.count > 1)
}

@Test func grandStaffSingleLineWidthKeepsBothStavesOnOneSystem() {
    let right = Drill(
        id: "rh",
        title: "R",
        clef: .treble,
        measures: (0..<8).map { _ in [ScoreNote(Pitch(.c, 5), .whole)] },
        pieceID: "p",
        hand: .right
    )
    let left = Drill(
        id: "lh",
        title: "L",
        clef: .bass,
        measures: (0..<8).map { _ in [ScoreNote(Pitch(.c, 3), .whole)] },
        pieceID: "p",
        hand: .left
    )
    let width = GrandStaffLayout.singleLineWidth(rightDrill: right, leftDrill: left)
    let layout = GrandStaffLayout(rightDrill: right, leftDrill: left, pageWidth: width)
    #expect(layout.systems.count == 1)
    #expect(layout.rightLayout.systems.count == 1)
    #expect(layout.leftLayout.systems.count == 1)
    #expect(layout.rightLayout.systems[0].measures.count == 8)
    #expect(abs(layout.size.width - layout.rightLayout.size.width) < 1e-9)
}

@Test func noteLanePreferredWidthScalesWithLength() {
    let short = NoteLaneLayout.preferredWidth(for: DrillLibrary.fiveFingerWalk)
    let long = NoteLaneLayout.preferredWidth(for: DrillLibrary.slowClimb)
    #expect(long > short)
    #expect(short > 300)
    let layout = NoteLaneLayout(drill: DrillLibrary.fiveFingerWalk, pageWidth: short)
    #expect(layout.measureCount == 4)
    #expect(layout.size.width == short)
}
