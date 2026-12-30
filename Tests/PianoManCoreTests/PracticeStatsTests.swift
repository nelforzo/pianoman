import Foundation
import Testing
@testable import PianoManCore

@Test func instrumentLabelPrefersMakerAndModel() {
    let casio = PianoInstrument(
        uniqueID: 1,
        displayName: "CASIO USB-MIDI",
        manufacturer: "CASIO",
        model: "CDP-S110"
    )
    #expect(casio.label == "CASIO CDP-S110")

    let generic = PianoInstrument(uniqueID: 2, displayName: "USB MIDI Device")
    #expect(generic.label == "USB MIDI Device")

    let makerOnly = PianoInstrument(
        uniqueID: 3,
        displayName: "Yamaha Digital Piano",
        manufacturer: "Yamaha"
    )
    #expect(makerOnly.label == "Yamaha Digital Piano")
}

@Test func sessionTrackerStartsUpdatesAndSplitsOnIdle() {
    var tracker = PracticeSessionTracker(idleTimeout: 90)
    let piano = PianoInstrument(uniqueID: 1, displayName: "CASIO", manufacturer: "CASIO", model: "CDP-S110")
    let base = Date(timeIntervalSince1970: 1_700_000_000)

    #expect(tracker.recordNoteOn(at: base, instrument: piano) == nil)
    #expect(tracker.current?.notesPlayed == 1)
    #expect(tracker.recordNoteOn(at: base.addingTimeInterval(30), instrument: piano) == nil)
    #expect(tracker.current?.notesPlayed == 2)
    #expect(tracker.current?.activeSeconds == 30)
    #expect(tracker.current?.instrument == piano)

    // Not idle yet at 89 s after last note.
    #expect(tracker.finalizeIfIdle(now: base.addingTimeInterval(119)) == nil)
    // Idle at 90 s after last note.
    let finished = tracker.finalizeIfIdle(now: base.addingTimeInterval(120))
    #expect(finished?.notesPlayed == 2)
    #expect(finished?.startedAt == base)
    #expect(finished?.endedAt == base.addingTimeInterval(30))
    #expect(tracker.current == nil)

    // A note after an idle gap finalizes the old session and starts a new one.
    #expect(tracker.recordNoteOn(at: base.addingTimeInterval(1000), instrument: piano) == nil)
    let old = tracker.recordNoteOn(at: base.addingTimeInterval(1200), instrument: piano)
    #expect(old?.notesPlayed == 1)
    #expect(tracker.current?.notesPlayed == 1)
    #expect(tracker.current?.startedAt == base.addingTimeInterval(1200))
}

@Test func sessionTrackerSplitsWhenInstrumentChanges() {
    var tracker = PracticeSessionTracker(idleTimeout: 90)
    let casio = PianoInstrument(uniqueID: 1, displayName: "CASIO", manufacturer: "CASIO", model: "CDP-S110")
    let yamaha = PianoInstrument(uniqueID: 2, displayName: "Yamaha", manufacturer: "Yamaha", model: "P-125")
    let base = Date(timeIntervalSince1970: 1_700_000_000)

    #expect(tracker.recordNoteOn(at: base, instrument: casio) == nil)
    #expect(tracker.recordNoteOn(at: base.addingTimeInterval(10), instrument: casio) == nil)
    let finished = tracker.recordNoteOn(at: base.addingTimeInterval(20), instrument: yamaha)
    #expect(finished?.instrument == casio)
    #expect(finished?.notesPlayed == 2)
    #expect(tracker.current?.instrument == yamaha)
    #expect(tracker.current?.notesPlayed == 1)
}

@Test func statsStoreRoundTripAndCorruptFallback() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("PianoManStats-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PracticeStatsStore(directory: directory)
    #expect(store.load().isEmpty)

    let instrument = PianoInstrument(
        uniqueID: 42,
        displayName: "CASIO USB-MIDI",
        manufacturer: "CASIO",
        model: "CDP-S110"
    )
    let sessions = [
        PracticeSession(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            endedAt: Date(timeIntervalSince1970: 1_700_000_180),
            activeSeconds: 180,
            instrument: instrument,
            notesPlayed: 120
        ),
        PracticeSession(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            startedAt: Date(timeIntervalSince1970: 1_700_100_000),
            endedAt: Date(timeIntervalSince1970: 1_700_100_060),
            activeSeconds: 60,
            instrument: nil,
            notesPlayed: 20
        ),
    ]
    store.save(sessions)
    #expect(store.load() == sessions)

    try Data("not json".utf8).write(to: store.fileURL)
    #expect(store.load().isEmpty)
}
