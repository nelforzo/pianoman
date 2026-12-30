import Foundation
import Testing
@testable import PianomanCore

// MARK: - SMF byte builders

private func varLen(_ value: Int) -> [UInt8] {
    var v = value
    var bytes: [UInt8] = [UInt8(v & 0x7F)]
    v >>= 7
    while v > 0 {
        bytes.insert(UInt8((v & 0x7F) | 0x80), at: 0)
        v >>= 7
    }
    return bytes
}

private typealias MIDIEvent = (delta: Int, bytes: [UInt8])

private func trackChunk(_ events: [MIDIEvent]) -> [UInt8] {
    var data: [UInt8] = []
    for event in events {
        data += varLen(event.delta)
        data += event.bytes
    }
    data += [0x00, 0xFF, 0x2F, 0x00] // end of track
    let length = UInt32(data.count)
    var chunk = Array("MTrk".utf8)
    chunk += [UInt8((length >> 24) & 0xFF), UInt8((length >> 16) & 0xFF), UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)]
    chunk += data
    return chunk
}

private func smf(format: Int = 0, ppq: Int = 480, tracks: [[MIDIEvent]]) -> Data {
    var bytes = Array("MThd".utf8)
    let count = tracks.count
    bytes += [
        0x00, 0x00, 0x00, 0x06,
        UInt8((format >> 8) & 0xFF), UInt8(format & 0xFF),
        UInt8((count >> 8) & 0xFF), UInt8(count & 0xFF),
        UInt8((ppq >> 8) & 0xFF), UInt8(ppq & 0xFF),
    ]
    for track in tracks {
        bytes += trackChunk(track)
    }
    return Data(bytes)
}

private func mOn(_ pitch: Int, velocity: Int = 100, channel: Int = 0) -> [UInt8] {
    [UInt8(0x90 | channel), UInt8(pitch), UInt8(velocity)]
}

private func mOff(_ pitch: Int, channel: Int = 0) -> [UInt8] {
    [UInt8(0x80 | channel), UInt8(pitch), 0]
}

private let tempo120: [UInt8] = [0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20]
private let timeSig44: [UInt8] = [0xFF, 0x58, 0x04, 0x04, 0x02, 0x18, 0x08]
private let timeSig34: [UInt8] = [0xFF, 0x58, 0x04, 0x03, 0x02, 0x18, 0x08]

private func trackName(_ name: String) -> [UInt8] {
    let bytes = Array(name.utf8)
    return [0xFF, 0x03, UInt8(bytes.count)] + bytes
}

// MARK: - Parser tests

@Test func midiParserReadsNotesMetaAndRunningStatus() throws {
    let track: [MIDIEvent] = [
        (0, tempo120),
        (0, timeSig44),
        (0, trackName("Piano")),
        (0, mOn(60, velocity: 100)),
        (480, mOff(60)),
        (0, mOn(64, velocity: 80)),
        (240, [0x40, 0x00]), // running status note-on E4, velocity 0 = note off
    ]
    let info = try MIDIFileParser.parse(data: smf(format: 0, ppq: 480, tracks: [track]))

    #expect(info.format == 0)
    #expect(info.ticksPerQuarterNote == 480)
    #expect(abs((info.tempoBPM ?? 0) - 120) < 1e-9)
    #expect(info.timeSignature == TimeSignature(beats: 4, beatUnit: 4))
    #expect(info.trackNames == ["Piano"])
    #expect(info.notes.count == 2)

    let c4 = try #require(info.notes.first { $0.pitch == 60 })
    #expect(c4.startTick == 0)
    #expect(c4.endTick == 480)
    #expect(c4.velocity == 100)
    #expect(c4.channel == 0)

    let e4 = try #require(info.notes.first { $0.pitch == 64 })
    #expect(e4.startTick == 480)
    #expect(e4.endTick == 720)
    #expect(e4.velocity == 80)
}

@Test func midiParserMultiByteDeltasAndPercussionSkipped() throws {
    // ppq 480; delta 480 = 0x83 0x60.
    let track: [MIDIEvent] = [
        (0, mOn(60)),
        (480, mOff(60)),
        (0, mOn(36, channel: 9)), // percussion channel → ignored
        (480, mOff(36, channel: 9)),
    ]
    let info = try MIDIFileParser.parse(data: smf(format: 0, ppq: 480, tracks: [track]))
    #expect(info.notes.count == 1)
    #expect(info.notes[0].pitch == 60)
    #expect(info.notes[0].startTick == 0)
    #expect(info.notes[0].endTick == 480)
}

@Test func midiParserRejectsBadFiles() {
    #expect(throws: MIDIImportError.invalidMIDI) {
        _ = try MIDIFileParser.parse(data: Data("not a midi file".utf8))
    }
    #expect(throws: MIDIImportError.unsupportedFormat(2)) {
        _ = try MIDIFileParser.parse(data: smf(format: 2, ppq: 480, tracks: [[(0, mOn(60))]]))
    }
    #expect(throws: MIDIImportError.noNotes) {
        let empty: [MIDIEvent] = [(0, trackName("Empty"))]
        _ = try MIDIImporter.importData(smf(format: 0, ppq: 480, tracks: [empty]), fileName: "empty")
    }
}

// MARK: - Importer tests

@Test func midiImportSplitsTwoTracksIntoHands() throws {
    // ppq 4 → one tick = one sixteenth (0.25 beat); 16 ticks = 4 beats.
    let rightTrack: [MIDIEvent] = [
        (0, tempo120),
        (0, timeSig44),
        (0, mOn(64)),
        (4, mOff(64)),
        (0, mOn(62)),
        (4, mOff(62)),
        (0, mOn(64)),
        (4, mOff(64)),
        (0, mOn(60)),
        (4, mOff(60)),
    ]
    let leftTrack: [MIDIEvent] = [
        (0, mOn(48)),
        (8, mOff(48)),
        (0, mOn(48)),
        (8, mOff(48)),
    ]
    let drills = try MIDIImporter.importData(
        smf(format: 1, ppq: 4, tracks: [rightTrack, leftTrack]),
        fileName: "Test Piece.mid"
    )
    #expect(drills.count == 2)

    let right = drills[0]
    let left = drills[1]

    #expect(right.id == "import-midi-test-piece-right")
    #expect(left.id == "import-midi-test-piece-left")
    #expect(right.title == "Test Piece — Right hand")
    #expect(left.title == "Test Piece — Left hand")
    #expect(right.detail == "MIDI import · ♩ = 120")
    #expect(right.pieceID == "import-midi-test-piece")
    #expect(left.pieceID == "import-midi-test-piece")
    #expect(right.hand == .right)
    #expect(left.hand == .left)
    #expect(right.clef == .treble)
    #expect(left.clef == .bass)
    #expect(right.measureCount == 1)
    #expect(left.measureCount == 1)

    #expect(right.notes.compactMap { $0.note.pitch?.displayName } == ["E4", "D4", "E4", "C4"])
    #expect(right.notes.allSatisfy { $0.note.value == .quarter })
    #expect(right.notes.map(\.beatInMeasure) == [0, 1, 2, 3])

    #expect(left.notes.compactMap { $0.note.pitch?.displayName } == ["C3", "C3"])
    #expect(left.notes.allSatisfy { $0.note.value == .half })
    #expect(left.notes.map(\.beatInMeasure) == [0, 2])
}

@Test func midiImportPitchSplitAndAdjustableSplitPoint() throws {
    // Single stream crossing middle C: E3, C4, G4, E3 (quarters).
    // ppq 4, one tick = 0.25 beat.
    let track: [MIDIEvent] = [
        (0, mOn(52)), (4, mOff(52)),
        (0, mOn(60)), (4, mOff(60)),
        (0, mOn(67)), (4, mOff(67)),
        (0, mOn(52)), (4, mOff(52)),
    ]
    let data = smf(format: 0, ppq: 4, tracks: [track])

    // Automatic on a single stream → split at C4 (60).
    let auto = try MIDIImporter.importData(data, fileName: "split-test")
    #expect(auto.count == 2)
    let right = auto[0]
    let left = auto[1]
    #expect(right.title == "Split Test — Right hand")
    #expect(left.title == "Split Test — Left hand")

    // Right: leading silence belongs to the shared piece timeline, so C4 stays
    // at beat 1 and G4 at beat 2 (quarter rest before, quarter rest after).
    #expect(right.notes.map(\.note.isRest) == [true, false, false, true])
    #expect(right.notes.compactMap { $0.note.pitch?.displayName } == ["C4", "G4"])
    #expect(right.notes[0].note.value == .quarter)
    #expect(right.notes[1].beatInMeasure == 1)
    #expect(right.notes[2].beatInMeasure == 2)
    #expect(right.notes[3].note.value == .quarter)
    #expect(right.notes[3].beatInMeasure == 3)

    // Left: E3 at 0 and 3, with a half rest between.
    #expect(left.notes.map(\.note.isRest) == [false, true, false])
    #expect(left.notes.compactMap { $0.note.pitch?.displayName } == ["E3", "E3"])
    #expect(left.notes[1].note.value == .half)
    #expect(left.notes[2].beatInMeasure == 3)

    // Adjust the split point to C3 (48): every note is now right hand.
    let shifted = try MIDIImporter.importData(
        data,
        fileName: "split-test",
        options: MIDIImportOptions(handSplit: .pitch(48))
    )
    #expect(shifted.count == 1)
    #expect(shifted[0].id == "import-midi-split-test-right")
    #expect(shifted[0].pieceID == "import-midi-split-test")
    #expect(shifted[0].hand == .right)
    #expect(shifted[0].notes.compactMap { $0.note.pitch?.displayName } == ["E3", "C4", "G4", "E3"])
    #expect(shifted[0].notes.map(\.beatInMeasure) == [0, 1, 2, 3])
}

@Test func midiImportKeepsChordsAndQuantizesDurations() throws {
    // ppq 480, grid 0.25 beat. RH: chord at tick 0 lasting 200 ticks
    // (0.4167 beat → 0.5), then D4 at tick 480 lasting 480 (1 beat).
    // LH: C3 at 0 (2 beats), G2 at 960 (2 beats).
    let track: [MIDIEvent] = [
        (0, tempo120),
        (0, timeSig44),
        (0, mOn(60)), (0, mOn(64)), (0, mOn(67)),
        (200, mOff(60)), (0, mOff(64)), (0, mOff(67)),
        (280, mOn(62)),
        (480, mOff(62)),
        (0, mOn(48)),
        (960, mOff(48)),
        (0, mOn(43)),
        (960, mOff(43)),
    ]
    let drills = try MIDIImporter.importData(
        smf(format: 0, ppq: 480, tracks: [track]),
        fileName: "chord-test.mid"
    )
    #expect(drills.count == 2)

    let right = drills[0]
    // The chord keeps all three pitches (sorted low→high), quantized to an
    // eighth; gap eighth rest; D4 quarter at beat 1; half rest fills the measure.
    #expect(right.notes.map(\.note.isRest) == [false, true, false, true])
    #expect(right.notes[0].note.pitches.map(\.displayName) == ["C4", "E4", "G4"])
    #expect(right.notes[0].note.value == .eighth)
    #expect(right.notes[1].note.value == .eighth)
    #expect(right.notes[2].note.pitch?.displayName == "D4")
    #expect(right.notes[2].note.value == .quarter)
    #expect(right.notes[2].beatInMeasure == 1)
    #expect(right.notes[3].note.value == .half)
    #expect(abs(right.notesByMeasure[0].reduce(0.0) { $0 + $1.note.beats } - 4.0) < 1e-9)

    let left = drills[1]
    // Left hand enters at beat 2 (shared piece origin), not shifted to beat 0.
    #expect(left.notes.first?.note.isRest == true)
    #expect(left.notes.first?.note.value == .half)
    let leftAttacks = left.notes.filter { !$0.note.isRest }
    #expect(leftAttacks.compactMap { $0.note.pitch?.displayName } == ["C3", "G2"])
    #expect(leftAttacks.map(\.note.value) == [.half, .half])
    #expect(leftAttacks.map(\.beatInMeasure) == [2, 0])
    #expect(left.notesByMeasure[0].count == 2)
    #expect(left.notesByMeasure[1].count == 2)
}

@Test func midiImportUsesTrackNameHintsAndTimeSignature() throws {
    // 3/4 time, ppq 4 (1 tick = 0.25 beat; 3 beats = 12 ticks).
    let rightTrack: [MIDIEvent] = [
        (0, timeSig34),
        (0, trackName("Right Hand")),
        (0, mOn(64)), (4, mOff(64)),
        (0, mOn(62)), (4, mOff(62)),
        (0, mOn(60)), (4, mOff(60)),
    ]
    let leftTrack: [MIDIEvent] = [
        (0, trackName("Left Hand")),
        (0, mOn(48)), (12, mOff(48)),
    ]
    let drills = try MIDIImporter.importData(
        smf(format: 1, ppq: 4, tracks: [rightTrack, leftTrack]),
        fileName: "waltz.mid"
    )
    #expect(drills.count == 2)
    #expect(drills[0].timeSignature == TimeSignature(beats: 3, beatUnit: 4))
    #expect(drills[1].timeSignature == TimeSignature(beats: 3, beatUnit: 4))
    #expect(drills[0].notes.compactMap { $0.note.pitch?.displayName } == ["E4", "D4", "C4"])
    #expect(drills[0].notes.map(\.beatInMeasure) == [0, 1, 2])
    #expect(drills[1].notes.count == 1)
    #expect(drills[1].notes[0].note.pitch?.displayName == "C3")
    #expect(drills[1].notes[0].note.value == .half)
    #expect(drills[1].notes[0].note.dots == 1)
    #expect(drills[1].notes[0].note.beats == 3)

    // The 3/4 drill lays out with the correct measure width and step practice works.
    let layout = NotationLayout(drill: drills[0], pageWidth: 600)
    #expect(layout.systems[0].measures.count == 1)
    #expect(StepPractice(drill: drills[0]).expectedMidiNote == 64)
}

@Test func importedStoreHandlesMIDIAndSplitOptions() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("PianomanMIDIStore-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let sourceFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("PianomanMIDISource-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: sourceFolder) }
    try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)

    let track: [MIDIEvent] = [
        (0, timeSig44),
        (0, mOn(52)), (4, mOff(52)),
        (0, mOn(60)), (4, mOff(60)),
        (0, mOn(67)), (4, mOff(67)),
    ]
    let sourceURL = sourceFolder.appendingPathComponent("little-song.mid")
    try smf(format: 0, ppq: 4, tracks: [track]).write(to: sourceURL)

    let store = ImportedMusicStore(directory: directory)
    let imported = try store.importFile(at: sourceURL)
    #expect(imported.count == 2)
    #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("little-song.mid").path))

    // Default load: two hand drills.
    #expect(store.loadAll().map(\.id) == ["import-midi-little-song-right", "import-midi-little-song-left"])

    // Load with a different split point: one right-hand drill only.
    let shifted = store.loadAll(midiOptions: MIDIImportOptions(handSplit: .pitch(48)))
    #expect(shifted.count == 1)
    #expect(shifted[0].id == "import-midi-little-song-right")

    // Deleting by piece id removes the stored MIDI file.
    try store.removeFiles(forPieceID: "import-midi-little-song")
    #expect(store.loadAll().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("little-song.mid").path))

    store.removeAll()
    #expect(store.loadAll().isEmpty)
}

@Test func midiImportKeepsNonASCIIFileNamesDistinct() throws {
    let track: [MIDIEvent] = [
        (0, timeSig44),
        (0, mOn(64)), (4, mOff(64)),
        (0, mOn(67)), (4, mOff(67)),
        (0, mOn(72)), (4, mOff(72)),
        (0, mOn(76)), (4, mOff(76)),
    ]
    let data = smf(format: 0, ppq: 4, tracks: [track])
    let first = try MIDIImporter.importData(data, fileName: "练习曲.mid")
    let second = try MIDIImporter.importData(data, fileName: "前奏曲.mid")
    #expect(!first.isEmpty)
    #expect(!second.isEmpty)
    #expect(first[0].pieceID != nil)
    #expect(first[0].pieceID != second[0].pieceID)
    #expect(first[0].id != second[0].id)
}

@Test func midiImportParsesKeySignatureDefaultBPMAndUpperLowerNames() throws {
    // E♭ major: 3 flats (0xFD = -3 as Int8), major (0x00).
    let keySigEbMajor: [UInt8] = [0xFF, 0x59, 0x02, 0xFD, 0x00]
    let upperTrack: [MIDIEvent] = [
        (0, tempo120),
        (0, timeSig44),
        (0, keySigEbMajor),
        (0, trackName("upper")),
        (0, mOn(63)), (4, mOff(63)), // E♭4
        (0, mOn(70)), (4, mOff(70)), // B♭4
    ]
    let lowerTrack: [MIDIEvent] = [
        (0, trackName("lower")),
        (0, mOn(51)), (8, mOff(51)), // E♭3
    ]
    let drills = try MIDIImporter.importData(
        smf(format: 1, ppq: 4, tracks: [upperTrack, lowerTrack]),
        fileName: "eb-piece.mid"
    )
    #expect(drills.count == 2)
    let right = drills[0]
    let left = drills[1]
    #expect(right.keySignatureFifths == -3)
    #expect(left.keySignatureFifths == -3)
    #expect(abs((right.defaultBPM ?? 0) - 120) < 1e-6)
    #expect(right.notes[0].note.pitch == Pitch(.e, 4, alter: -1))
    #expect(right.notes[1].note.pitch == Pitch(.b, 4, alter: -1))
    #expect(left.notes[0].note.pitch == Pitch(.e, 3, alter: -1))
}

@Test func midiImportKeepsHandsAlignedWhenOneStartsLater() throws {
    // Right hand starts at beat 0; left hand enters exactly 0.5 beat later,
    // like the Chopin Nocturne pickup (ppq 4 → 1 tick = 0.25 beat).
    let rightTrack: [MIDIEvent] = [
        (0, timeSig44),
        (0, trackName("Right Hand")),
        (0, mOn(70)), (2, mOff(70)),
        (0, mOn(79)), (8, mOff(79)),
    ]
    let leftTrack: [MIDIEvent] = [
        (0, trackName("Left Hand")),
        (2, mOn(39)), (2, mOff(39)), // starts at tick 2 = 0.5 beat
        (0, mOn(55)), (4, mOff(55)),
        (0, mOn(63)), (4, mOff(63)),
    ]
    let drills = try MIDIImporter.importData(
        smf(format: 1, ppq: 4, tracks: [rightTrack, leftTrack]),
        fileName: "pickup.mid",
        options: MIDIImportOptions(pickup: .none)
    )
    #expect(drills.count == 2)
    let right = drills[0]
    let left = drills[1]
    #expect(right.pickupBeats == 0)
    #expect(left.pickupBeats == 0)

    // Right starts at beat 0 with an eighth note.
    #expect(right.notes[0].note.isRest == false)
    #expect(right.notes[0].note.pitch?.midi == 70)
    #expect(right.notes[0].beatInMeasure == 0)
    #expect(right.notes[0].note.value == .eighth)

    // Left keeps its 0.5-beat late entry: eighth rest first, then the bass note.
    #expect(left.notes[0].note.isRest == true)
    #expect(left.notes[0].beatInMeasure == 0)
    #expect(left.notes[0].note.value == .eighth)
    #expect(left.notes[1].note.pitch?.midi == 39)
    #expect(left.notes[1].beatInMeasure == 0.5)
    #expect(left.notes[1].note.value == .eighth)

    // Combined playback starts the right hand 0.5 beat before the left.
    let playback = ScorePlayback(drills: [right, left], bpm: 60, leadIn: 0)
    let firstRight = playback.notes.first { $0.drillID == right.id }
    let firstLeft = playback.notes.first { $0.drillID == left.id }
    #expect(firstRight?.startTime == 0)
    #expect(firstLeft?.startTime == 0.5)
}

@Test func midiImportAutoDetectsPickupAndDiagnostics() throws {
    // Same shape as the Chopin opening: a single high eighth pickup, then the
    // left hand and a fuller right-hand entry on beat 0.5.
    let rightTrack: [MIDIEvent] = [
        (0, timeSig44),
        (0, trackName("upper")),
        (0, mOn(70)), (2, mOff(70)),
        (0, mOn(79)), (8, mOff(79)),
    ]
    let leftTrack: [MIDIEvent] = [
        (0, trackName("lower")),
        (2, mOn(39)), (2, mOff(39)),
        (0, mOn(55)), (4, mOff(55)),
        (0, mOn(63)), (4, mOff(63)),
    ]
    let drills = try MIDIImporter.importData(
        smf(format: 1, ppq: 4, tracks: [rightTrack, leftTrack]),
        fileName: "pickup-auto.mid"
    )
    #expect(drills.count == 2)
    let right = drills[0]
    let left = drills[1]

    // Both hands share the detected 0.5-beat pickup origin, so the first
    // measure is an eighth-long anacrusis and measure 2 starts at beat 0.5.
    #expect(right.pickupBeats == 0.5)
    #expect(left.pickupBeats == 0.5)
    #expect(right.measureCount == 2)
    #expect(left.measureCount == 2)
    #expect(right.measureDuration(at: 0) == 0.5)
    #expect(right.measureStartBeat(1) == 0.5)
    #expect(right.notesByMeasure[0].count == 1)
    #expect(right.notesByMeasure[0][0].note.pitch?.midi == 70)
    #expect(right.notesByMeasure[1][0].note.pitch?.midi == 79)
    #expect(right.notesByMeasure[1][0].beatInMeasure == 0)

    // The left hand rests during the pickup, then enters cleanly on beat 0 of
    // measure 2.
    #expect(left.notesByMeasure[0].map(\.note.isRest) == [true])
    #expect(left.notesByMeasure[0][0].note.value == .eighth)
    #expect(left.notesByMeasure[1][0].note.pitch?.midi == 39)
    #expect(left.notesByMeasure[1][0].beatInMeasure == 0)

    // Playback timing is unchanged: right pickup at 0, left entry at 0.5.
    let playback = ScorePlayback(drills: [right, left], bpm: 60, leadIn: 0)
    #expect(playback.notes.first { $0.drillID == right.id }?.startTime == 0)
    #expect(playback.notes.first { $0.drillID == left.id }?.startTime == 0.5)

    // Manual override and diagnostics.
    let forced = try MIDIImporter.importData(
        smf(format: 1, ppq: 4, tracks: [rightTrack, leftTrack]),
        fileName: "pickup-auto.mid",
        options: MIDIImportOptions(pickup: .beats(1.0))
    )
    #expect(forced[0].pickupBeats == 1.0)

    let diagnostics = try #require(right.importDiagnostics)
    #expect(diagnostics.source == .midi)
    #expect(diagnostics.inputNotes == 5)
    #expect(diagnostics.outputNotes == 5)
    #expect(diagnostics.droppedNotes == 0)
    #expect(diagnostics.pickupBeats == 0.5)
    #expect(diagnostics.gridBeats == 0.25)
    #expect(diagnostics.handMapping?.contains("upper→R") == true)
    #expect(diagnostics.handMapping?.contains("lower→L") == true)
}

@Test func midiImportThirtySecondGridKeepsShortNotes() throws {
    // ppq 8 → one tick = 0.125 beat = a 32nd note.
    let track: [MIDIEvent] = [
        (0, timeSig44),
        (0, mOn(60)), (1, mOff(60)),
        (0, mOn(62)), (1, mOff(62)),
        (0, mOn(64)), (1, mOff(64)),
        (0, mOn(65)), (1, mOff(65)),
    ]
    let drills = try MIDIImporter.importData(
        smf(format: 0, ppq: 8, tracks: [track]),
        fileName: "ornaments.mid",
        options: MIDIImportOptions(grid: 0.125)
    )
    let right = drills[0]
    let attacks = right.notes.filter { !$0.note.isRest }
    #expect(attacks.compactMap { $0.note.pitch?.midi } == [60, 62, 64, 65])
    #expect(attacks.allSatisfy { $0.note.value == .thirtySecond })
    #expect(attacks.map(\.beatInMeasure) == [0, 0.125, 0.25, 0.375])
    #expect(abs(right.notesByMeasure[0].reduce(0.0) { $0 + $1.note.beats } - 4.0) < 1e-9)
    #expect(right.importDiagnostics?.droppedNotes == 0)
}

@Test func midiImportAutoGridRefinesForFastGraceNotes() throws {
    // ppq 16 → 1 tick = 0.0625 beat (a 64th note). Onsets 0, 0.0625, 0.125
    // are off-grid at 1/16 and 1/32, so Auto must refine to 1/64.
    let track: [MIDIEvent] = [
        (0, timeSig44),
        (0, mOn(60)), (1, mOff(60)),
        (0, mOn(62)), (1, mOff(62)),
        (0, mOn(64)), (2, mOff(64)),
    ]
    let drills = try MIDIImporter.importData(
        smf(format: 0, ppq: 16, tracks: [track]),
        fileName: "grace-auto.mid",
        options: MIDIImportOptions(autoGrid: true)
    )
    let right = drills[0]
    let attacks = right.notes.filter { !$0.note.isRest }
    #expect(attacks.compactMap { $0.note.pitch?.midi } == [60, 62, 64])
    #expect(attacks.map(\.note.value) == [.sixtyFourth, .sixtyFourth, .thirtySecond])
    #expect(attacks.map(\.beatInMeasure) == [0, 0.0625, 0.125])
    #expect(right.importDiagnostics?.gridBeats == 0.0625)
    #expect(right.importDiagnostics?.droppedNotes == 0)

    // The same file with a fixed 1/16 grid collapses the grace notes, which is
    // exactly what Auto is meant to avoid.
    let fixed = try MIDIImporter.importData(
        smf(format: 0, ppq: 16, tracks: [track]),
        fileName: "grace-auto.mid",
        options: MIDIImportOptions(grid: 0.25)
    )
    #expect(fixed[0].importDiagnostics?.gridBeats == 0.25)
    let fixedAttacks = fixed[0].notes.filter { !$0.note.isRest }
    #expect(fixedAttacks.count < 3)
}
