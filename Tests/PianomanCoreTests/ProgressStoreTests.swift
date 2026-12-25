import Foundation
import Testing
@testable import PianomanCore

@Test func curriculumChaptersAndUniqueDrills() {
    let chapters = DrillLibrary.chapters
    #expect(chapters.count == 3)
    #expect(chapters.map(\.number) == [1, 2, 3])
    #expect(chapters.map(\.drills.count) == [5, 4, 3])
    #expect(DrillLibrary.all.count == 12)

    let ids = DrillLibrary.all.map(\.id)
    #expect(Set(ids).count == ids.count)

    // The original two drills keep their positions and ids for tests/CLI flags.
    #expect(DrillLibrary.all[0].id == "five-finger-walk")
    #expect(DrillLibrary.all[1].id == "slow-climb")

    // Every drill has at least one playable note and a valid clef/time signature.
    for drill in DrillLibrary.all {
        #expect(!drill.playableNoteIndices.isEmpty)
        #expect(drill.measureCount > 0)
        #expect(drill.pieceID == nil)
        #expect(drill.hand == nil)
    }
}

@Test func curriculumMeasuresFillTimeSignature() {
    for drill in DrillLibrary.all {
        let expectedBeats = drill.timeSignature.beatsPerMeasure
        for (measureIndex, measure) in drill.notesByMeasure.enumerated() {
            let total = measure.reduce(0.0) { $0 + $1.note.value.beats }
            #expect(
                abs(total - expectedBeats) < 1e-9,
                "\(drill.id) measure \(measureIndex + 1) has \(total) beats, expected \(expectedBeats)"
            )
        }
    }
}

@Test func bassClefLayoutPlacesC3Correctly() {
    let drill = DrillLibrary.leftHandWalk
    let layout = NotationLayout(drill: drill, pageWidth: 824)
    let system = layout.systems[0]

    // Bass clef bottom line is G2; C3 is a third above → two spaces? C3 sits in
    // the space between the B2 line (step 2) and D3 line (step 4), i.e. delta 3.
    let c3 = layout.layout(forNoteAt: 0)!
    #expect(c3.center.y == system.staffBottom - 18)
    #expect(c3.ledgerYs.isEmpty)
    #expect(c3.stemDirection == .up)

    let g3 = layout.layout(forNoteAt: 4)!
    #expect(g3.center.y == system.staffBottom - 42)
}

@Test func restLayoutAndPlayableNotes() {
    let drill = DrillLibrary.restsAndBreathing
    #expect(drill.playableNoteIndices == [0, 2, 4, 5, 7, 9])

    let layout = NotationLayout(drill: drill, pageWidth: 824)
    let system = layout.systems[0]
    // Note index 1 is the quarter rest: drawn on the middle line, no stem.
    let rest = layout.layout(forNoteAt: 1)!
    #expect(rest.center.y == system.staffBottom - 24)

    let practice = StepPractice(drill: drill)
    #expect(practice.cursorIndex == 0)
    #expect(practice.expectedMidiNote == 60)
}

@Test func progressStoreRoundTrip() {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("PianomanTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = ProgressStore(directory: directory)

    // Missing file → empty progress.
    #expect(store.load() == PracticeProgress())

    var progress = PracticeProgress()
    progress["five-finger-walk"] = DrillProgress(
        stepCompleted: true,
        tempoBestAccuracy: 0.9,
        tempoBestHits: 9,
        tempoBestTotal: 10,
        lastPracticed: Date(timeIntervalSince1970: 1_700_000_000)
    )
    progress["slow-climb"] = DrillProgress(stepCompleted: false, tempoBestAccuracy: 0.5)
    store.save(progress)

    #expect(FileManager.default.fileExists(atPath: store.fileURL.path))
    let loaded = store.load()
    #expect(loaded == progress)
    #expect(loaded["five-finger-walk"]?.stepCompleted == true)
    #expect(loaded["five-finger-walk"]?.tempoBestHits == 9)
    #expect(loaded["missing"] == nil)

    // Corrupt data falls back to empty rather than crashing.
    try? Data("not json".utf8).write(to: store.fileURL)
    #expect(store.load() == PracticeProgress())
}
