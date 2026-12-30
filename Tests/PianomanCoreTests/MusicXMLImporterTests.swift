import Foundation
import Testing
@testable import PianomanCore

private var odeToJoyURL: URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Examples/ode-to-joy.musicxml")
}

private let simpleTuneXML = """
<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="3.1">
  <movement-title>Test Tune</movement-title>
  <part-list>
    <score-part id="P1"><part-name>Piano</part-name></score-part>
  </part-list>
  <part id="P1">
    <measure number="1">
      <attributes>
        <divisions>2</divisions>
        <key><fifths>1</fifths></key>
        <time><beats>4</beats><beat-type>4</beat-type></time>
        <clef><sign>G</sign><line>2</line></clef>
      </attributes>
      <note><pitch><step>G</step><octave>4</octave></pitch><duration>2</duration><type>quarter</type></note>
      <note><pitch><step>F</step><alter>1</alter><octave>4</octave></pitch><duration>3</duration><type>quarter</type><dot/></note>
      <note><pitch><step>E</step><octave>4</octave></pitch><duration>1</duration><type>eighth</type></note>
      <note><rest/><duration>2</duration><type>quarter</type></note>
    </measure>
  </part>
</score-partwise>
"""

@Test func dottedAndDecomposedDurations() {
    #expect(ScoreNote(Pitch(.c, 4), .quarter, dots: 1).beats == 1.5)
    #expect(ScoreNote(Pitch(.c, 4), .quarter, dots: 2).beats == 1.75)
    #expect(ScoreNote.match(beats: 1.5)?.value == .quarter)
    #expect(ScoreNote.match(beats: 1.5)?.dots == 1)
    #expect(ScoreNote.match(beats: 0.75)?.value == .eighth)
    #expect(ScoreNote.match(beats: 0.3) == nil)

    let pieces = ScoreNote.decompose(beats: 2.5)
    #expect(abs(pieces.reduce(0.0) { $0 + ScoreNote(pitch: nil, value: $1.value, dots: $1.dots).beats } - 2.5) < 1e-9)
    #expect(pieces.first?.value == .half)
    #expect(pieces.last?.value == .eighth)
}

@Test func importsSimpleSingleStaffMusicXML() throws {
    let drills = try MusicXMLImporter.importData(Data(simpleTuneXML.utf8), fileName: "test-tune.musicxml")
    #expect(drills.count == 1)

    let drill = drills[0]
    #expect(drill.id == "import-test-tune-musicxml-P1-s1")
    #expect(drill.title == "Test Tune")
    #expect(drill.detail.contains("Imported MusicXML"))
    #expect(drill.clef == .treble)
    #expect(drill.keySignatureFifths == 1)
    #expect(drill.timeSignature == TimeSignature(beats: 4, beatUnit: 4))
    #expect(drill.measureCount == 1)
    #expect(drill.notes.count == 4)
    #expect(drill.playableNoteIndices == [0, 1, 2])
    #expect(drill.pieceID == "import-test-tune-musicxml-P1")
    #expect(drill.hand == nil)

    #expect(drill.notes[0].note.pitch == Pitch(.g, 4))
    #expect(drill.notes[0].note.value == .quarter)

    // Dotted quarter F♯4.
    #expect(drill.notes[1].note.pitch == Pitch(.f, 4, alter: 1))
    #expect(drill.notes[1].note.value == .quarter)
    #expect(drill.notes[1].note.dots == 1)
    #expect(drill.notes[1].note.beats == 1.5)
    #expect(drill.notes[1].beatInMeasure == 1.0)

    #expect(drill.notes[2].note.pitch == Pitch(.e, 4))
    #expect(drill.notes[2].note.value == .eighth)
    #expect(drill.notes[2].beatInMeasure == 2.5)

    #expect(drill.notes[3].note.isRest)
    #expect(drill.notes[3].note.value == .quarter)
    #expect(drill.notes[3].beatInMeasure == 3.0)

    // Key signature F♯: first F♯ needs no printed accidental.
    let layout = NotationLayout(drill: drill, pageWidth: 600)
    #expect(layout.layout(forNoteAt: 1)?.requiresAccidental == false)
}

@Test func importsOdeToJoyGrandStaffAsTwoHands() throws {
    let drills = try MusicXMLImporter.importFile(at: odeToJoyURL)
    #expect(drills.count == 2)

    let right = drills[0]
    let left = drills[1]

    #expect(right.title == "Ode to Joy — Right hand")
    #expect(left.title == "Ode to Joy — Left hand")
    #expect(right.id == "import-ode-to-joy-P1-s1")
    #expect(left.id == "import-ode-to-joy-P1-s2")
    #expect(right.id != left.id)
    #expect(right.pieceID == "import-ode-to-joy-P1")
    #expect(left.pieceID == "import-ode-to-joy-P1")
    #expect(right.hand == .right)
    #expect(left.hand == .left)
    #expect(right.clef == .treble)
    #expect(left.clef == .bass)
    #expect(right.measureCount == 8)
    #expect(left.measureCount == 8)
    #expect(right.notes.count == 30)
    #expect(left.notes.count == 16)
    #expect(left.notes[0].note.pitch == Pitch(.c, 3))
    #expect(left.notes[0].note.value == .half)

    // Measure 4: dotted quarter E4, eighth D4, half D4.
    let dotted = right.notes[12]
    #expect(dotted.measureIndex == 3)
    #expect(dotted.note.pitch == Pitch(.e, 4))
    #expect(dotted.note.value == .quarter)
    #expect(dotted.note.dots == 1)
    #expect(dotted.note.beats == 1.5)
    #expect(dotted.beatInMeasure == 0)

    let eighth = right.notes[13]
    #expect(eighth.note.pitch == Pitch(.d, 4))
    #expect(eighth.note.value == .eighth)
    #expect(eighth.beatInMeasure == 1.5)

    let half = right.notes[14]
    #expect(half.note.pitch == Pitch(.d, 4))
    #expect(half.note.value == .half)
    #expect(half.beatInMeasure == 2.0)

    // Every imported measure fills 4 beats.
    for drill in drills {
        for (index, measure) in drill.notesByMeasure.enumerated() {
            let total = measure.reduce(0.0) { $0 + $1.note.beats }
            #expect(abs(total - 4.0) < 1e-9, "\(drill.id) measure \(index + 1) total \(total)")
        }
    }

    // Both hands are renderable and playable.
    #expect(StepPractice(drill: right).expectedMidiNote == 64) // E4
    #expect(StepPractice(drill: left).expectedMidiNote == 48)  // C3
}

@Test func importKeepsChordsSkipsSecondVoicesAndTies() throws {
    let xml = """
    <score-partwise version="3.1">
      <part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list>
      <part id="P1">
        <measure number="1">
          <attributes>
            <divisions>1</divisions>
            <time><beats>4</beats><beat-type>4</beat-type></time>
            <clef><sign>G</sign><line>2</line></clef>
          </attributes>
          <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration><type>quarter</type></note>
          <note><chord/><pitch><step>E</step><octave>4</octave></pitch><duration>1</duration><type>quarter</type></note>
          <note><pitch><step>D</step><octave>4</octave></pitch><duration>1</duration><type>quarter</type></note>
          <note><rest/><duration>2</duration><type>half</type></note>
        </measure>
        <measure number="2">
          <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration><type>quarter</type><tie type="start"/></note>
          <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration><type>quarter</type><tie type="stop"/></note>
          <note><pitch><step>D</step><octave>4</octave></pitch><duration>1</duration><type>quarter</type></note>
          <note><pitch><step>E</step><octave>4</octave></pitch><duration>1</duration><type>quarter</type></note>
        </measure>
        <measure number="3">
          <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type></note>
          <note><pitch><step>D</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type></note>
          <note><pitch><step>E</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type></note>
          <note><pitch><step>F</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type></note>
          <backup><duration>4</duration></backup>
          <note><pitch><step>G</step><octave>4</octave></pitch><duration>4</duration><voice>2</voice><type>whole</type></note>
        </measure>
      </part>
    </score-partwise>
    """
    let drills = try MusicXMLImporter.importData(Data(xml.utf8), fileName: "voices")
    #expect(drills.count == 1)
    let drill = drills[0]
    #expect(drill.detail.contains("Piano"))

    let names = drill.notes.compactMap { $0.note.pitch?.displayName }
    #expect(names == ["C4", "D4", "C4", "D4", "E4", "C4", "D4", "E4", "F4"])

    // Measure 1: chord C4+E4 q, D4 q, half rest (chord tones are preserved).
    #expect(drill.notesByMeasure[0].map(\.note.value) == [.quarter, .quarter, .half])
    #expect(drill.notesByMeasure[0][0].note.pitches.map(\.displayName) == ["C4", "E4"])
    #expect(drill.notesByMeasure[0][2].note.isRest)

    // Measure 2: tied C4 continuation becomes a gap rest.
    #expect(drill.notesByMeasure[1].map(\.note.value) == [.quarter, .quarter, .quarter, .quarter])
    #expect(!drill.notesByMeasure[1][0].note.isRest)
    #expect(drill.notesByMeasure[1][1].note.isRest)
    #expect(drill.notesByMeasure[1][2].note.pitch == Pitch(.d, 4))

    // Measure 3: second voice G4 ignored, all four beats preserved.
    #expect(drill.notesByMeasure[2].count == 4)
    #expect(drill.notesByMeasure[2].allSatisfy { !$0.note.isRest })
}

@Test func importRejectsUnsupportedDocuments() {
    #expect(throws: MusicXMLImportError.unsupportedRoot("score-timewise")) {
        _ = try MusicXMLImporter.importData(Data("<score-timewise/>".utf8))
    }
    #expect(throws: MusicXMLImportError.invalidXML) {
        _ = try MusicXMLImporter.importData(Data("not xml".utf8))
    }
    #expect(throws: MusicXMLImportError.noNotes) {
        let empty = """
        <score-partwise><part-list><score-part id="P1"><part-name>P</part-name></score-part></part-list>
        <part id="P1"><measure number="1"><attributes><divisions>1</divisions><time><beats>4</beats><beat-type>4</beat-type></time></attributes></measure></part></score-partwise>
        """
        _ = try MusicXMLImporter.importData(Data(empty.utf8))
    }
}

@Test func importedMusicStoreCopiesAndReloads() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("PianomanImports-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = ImportedMusicStore(directory: directory)
    #expect(store.loadAll().isEmpty)

    let imported = try store.importFile(at: odeToJoyURL)
    #expect(imported.count == 2)
    #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("ode-to-joy.musicxml").path))

    let reloaded = store.loadAll()
    #expect(reloaded.map(\.id) == imported.map(\.id))
    #expect(reloaded.count == 2)

    // Re-importing the same filename replaces rather than duplicates.
    _ = try store.importFile(at: odeToJoyURL)
    #expect(store.loadAll().count == 2)

    // Deleting by piece id removes the backing MusicXML file.
    try store.removeFiles(forPieceID: "import-ode-to-joy-P1")
    #expect(store.loadAll().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("ode-to-joy.musicxml").path))
    _ = try store.importFile(at: odeToJoyURL)

    // A bad file is rejected and not copied.
    let bad = directory.deletingLastPathComponent().appendingPathComponent("bad-\(UUID().uuidString).musicxml")
    try Data("nope".utf8).write(to: bad)
    defer { try? FileManager.default.removeItem(at: bad) }
    #expect(throws: (any Error).self) {
        _ = try store.importFile(at: bad)
    }
    #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(bad.lastPathComponent).path))

    store.removeAll()
    #expect(store.loadAll().isEmpty)
}

@Test func importsCompressedMXLArchive() throws {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("PianomanMXLTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let metaDir = folder.appendingPathComponent("META-INF", isDirectory: true)
    try FileManager.default.createDirectory(at: metaDir, withIntermediateDirectories: true)

    try Data(simpleTuneXML.utf8).write(to: folder.appendingPathComponent("score.musicxml"))
    let container = """
    <?xml version="1.0" encoding="UTF-8"?>
    <container><rootfiles><rootfile full-path="score.musicxml" media-type="application/vnd.recordare.musicxml+xml"/></rootfiles></container>
    """
    try Data(container.utf8).write(to: metaDir.appendingPathComponent("container.xml"))

    let zipURL = folder.deletingLastPathComponent().appendingPathComponent("Test Archive-\(UUID().uuidString).mxl")
    defer { try? FileManager.default.removeItem(at: zipURL) }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    process.arguments = ["-q", "-r", zipURL.path, "."]
    process.currentDirectoryURL = folder
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)

    let drills = try MusicXMLImporter.importFile(at: zipURL)
    #expect(drills.count == 1)
    #expect(drills[0].title == "Test Tune")
    #expect(drills[0].notes.count == 4)
}

@Test func importsTripletsUsingDurationAsTimingTruth() throws {
    let xml = """
    <score-partwise version="3.1">
      <part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list>
      <part id="P1">
        <measure number="1">
          <attributes>
            <divisions>3</divisions>
            <time><beats>4</beats><beat-type>4</beat-type></time>
            <clef><sign>G</sign><line>2</line></clef>
          </attributes>
          <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>eighth</type><time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification></note>
          <note><pitch><step>D</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>eighth</type><time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification></note>
          <note><pitch><step>E</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>eighth</type><time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification></note>
          <note><pitch><step>F</step><octave>4</octave></pitch><duration>3</duration><voice>1</voice><type>quarter</type></note>
          <note><pitch><step>G</step><octave>4</octave></pitch><duration>3</duration><voice>1</voice><type>quarter</type></note>
          <note><pitch><step>A</step><octave>4</octave></pitch><duration>3</duration><voice>1</voice><type>quarter</type></note>
        </measure>
      </part>
    </score-partwise>
    """
    let drills = try MusicXMLImporter.importData(Data(xml.utf8), fileName: "triplets")
    #expect(drills.count == 1)
    let drill = drills[0]
    let attacks = drill.notes.filter { !$0.note.isRest }
    #expect(attacks.compactMap { $0.note.pitch?.midi } == [60, 62, 64, 65, 67, 69])
    // Triplet eighths display as eighths but sound for exactly 1/3 beat.
    #expect(attacks.prefix(3).allSatisfy { $0.note.value == .eighth })
    #expect(attacks.prefix(3).allSatisfy { abs($0.note.beats - 1.0 / 3.0) < 1e-9 })
    #expect(attacks.map(\.beatInMeasure)[0] == 0)
    #expect(abs(attacks.map(\.beatInMeasure)[1] - 1.0 / 3.0) < 1e-9)
    #expect(abs(attacks.map(\.beatInMeasure)[2] - 2.0 / 3.0) < 1e-9)
    #expect(attacks.map(\.beatInMeasure)[3] == 1)
    #expect(abs(drill.notesByMeasure[0].reduce(0.0) { $0 + $1.note.beats } - 4.0) < 1e-9)
    #expect(drill.importDiagnostics?.droppedNotes == 0)
}

@Test func importsThirtySecondNotesWithoutDropping() throws {
    let xml = """
    <score-partwise version="3.1">
      <part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list>
      <part id="P1">
        <measure number="1">
          <attributes>
            <divisions>8</divisions>
            <time><beats>4</beats><beat-type>4</beat-type></time>
            <clef><sign>G</sign><line>2</line></clef>
          </attributes>
          <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>32nd</type></note>
          <note><pitch><step>D</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>32nd</type></note>
          <note><pitch><step>E</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>32nd</type></note>
          <note><pitch><step>F</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>32nd</type></note>
          <note><pitch><step>G</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>32nd</type></note>
          <note><pitch><step>A</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>32nd</type></note>
          <note><pitch><step>B</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>32nd</type></note>
          <note><pitch><step>C</step><octave>5</octave></pitch><duration>1</duration><voice>1</voice><type>32nd</type></note>
          <note><pitch><step>D</step><octave>5</octave></pitch><duration>8</duration><voice>1</voice><type>quarter</type></note>
          <note><pitch><step>E</step><octave>5</octave></pitch><duration>8</duration><voice>1</voice><type>quarter</type></note>
          <note><pitch><step>F</step><octave>5</octave></pitch><duration>8</duration><voice>1</voice><type>quarter</type></note>
        </measure>
      </part>
    </score-partwise>
    """
    let drills = try MusicXMLImporter.importData(Data(xml.utf8), fileName: "thirty-seconds")
    #expect(drills.count == 1)
    let drill = drills[0]
    let attacks = drill.notes.filter { !$0.note.isRest }
    #expect(attacks.count == 11)
    #expect(attacks.prefix(8).allSatisfy { $0.note.value == .thirtySecond })
    #expect(attacks.prefix(8).allSatisfy { abs($0.note.beats - 0.125) < 1e-9 })
    #expect(attacks.map(\.beatInMeasure)[7] == 0.875)
    #expect(attacks.map(\.beatInMeasure)[8] == 1.0)
    #expect(abs(drill.notesByMeasure[0].reduce(0.0) { $0 + $1.note.beats } - 4.0) < 1e-9)
    #expect(drill.importDiagnostics?.droppedNotes == 0)
}

@Test func importsPickupMeasureWithoutPaddingAndAlignsNextBarline() throws {
    let xml = """
    <score-partwise version="3.1">
      <part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list>
      <part id="P1">
        <measure number="1" implicit="yes">
          <attributes>
            <divisions>1</divisions>
            <time><beats>4</beats><beat-type>4</beat-type></time>
            <clef><sign>G</sign><line>2</line></clef>
          </attributes>
          <note><pitch><step>E</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type></note>
        </measure>
        <measure number="2">
          <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type></note>
          <note><pitch><step>D</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type></note>
          <note><pitch><step>E</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type></note>
          <note><pitch><step>F</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type></note>
        </measure>
      </part>
    </score-partwise>
    """
    let drills = try MusicXMLImporter.importData(Data(xml.utf8), fileName: "pickup-xml")
    let drill = drills[0]
    #expect(drill.pickupBeats == 1)
    #expect(drill.measureCount == 2)
    #expect(drill.measureStartBeat(1) == 1)
    #expect(drill.totalBeats == 5)
    // Pickup measure is not padded with rests.
    #expect(drill.notesByMeasure[0].count == 1)
    #expect(drill.notesByMeasure[0][0].note.pitch?.midi == 64)
    #expect(drill.notesByMeasure[1].count == 4)
    #expect(drill.notesByMeasure[1][0].note.pitch?.midi == 60)
    #expect(drill.notesByMeasure[1][0].beatInMeasure == 0)
    #expect(drill.notesByMeasure[1][0].globalBeat == 1)
    #expect(drill.importDiagnostics?.pickupBeats == 1)
}
