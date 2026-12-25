import Foundation
import Testing
@testable import PianomanCore

@Test func playbackTimelineForFiveFingerWalk() {
    // 120 BPM → 0.5 s per beat; lead-in 0.25 s.
    let drill = DrillLibrary.fiveFingerWalk
    let playback = ScorePlayback(drill: drill, bpm: 120, leadIn: 0.25)

    #expect(playback.notes.count == 11)
    #expect(playback.drill.id == drill.id)

    let first = playback.notes[0]
    #expect(first.noteIndex == 0)
    #expect(first.midiNote == 60)
    #expect(abs(first.startTime - 0.25) < 1e-9)
    #expect(abs(first.duration - 0.46) < 1e-6) // 1 beat * 0.5 s * 0.92

    let second = playback.notes[1]
    #expect(second.midiNote == 62)
    #expect(abs(second.startTime - 0.75) < 1e-9)

    let last = playback.notes[10]
    #expect(last.noteIndex == 10)
    #expect(last.midiNote == 60)
    #expect(abs(last.startTime - (0.25 + 12 * 0.5)) < 1e-9)
    #expect(abs(last.duration - (4 * 0.5 * 0.92)) < 1e-6)
    #expect(abs(playback.totalDuration - (last.startTime + last.duration + 0.12)) < 1e-9)

    #expect(playback.noteIndex(at: 0) == 0)
    #expect(playback.noteIndex(at: 0.25) == 0)
    #expect(playback.noteIndex(at: 0.74) == 0)
    #expect(playback.noteIndex(at: 0.75) == 1)
    #expect(playback.noteIndex(at: 100) == 10)
}

@Test func playbackSkipsRestsAndKeepsOffsets() {
    let drill = DrillLibrary.restsAndBreathing
    let playback = ScorePlayback(drill: drill, bpm: 60, leadIn: 0)

    // Playable notes: C4 (beat 0), D4 (2), E4 (4), F4 (5), G4 (8), C4 (12).
    #expect(playback.notes.map(\.noteIndex) == [0, 2, 4, 5, 7, 9])
    #expect(abs(playback.notes[1].startTime - 2.0) < 1e-9)
    #expect(abs(playback.notes[4].startTime - 8.0) < 1e-9)
    #expect(abs(playback.notes[5].startTime - 12.0) < 1e-9)
    #expect(abs(playback.notes[5].duration - (4 * 0.92)) < 1e-6)
    #expect(playback.noteIndex(at: 1.9) == 0)
    #expect(playback.noteIndex(at: 2.0) == 2)
    #expect(playback.noteIndex(at: 11.9) == 7)
    #expect(playback.noteIndex(at: 12) == 9)
}

@Test func playbackOfEmptyDrill() {
    let drill = Drill(
        id: "all-rests",
        title: "All rests",
        measures: [[ScoreNote.rest(.whole)]]
    )
    let playback = ScorePlayback(drill: drill, bpm: 100)
    #expect(playback.isEmpty)
    #expect(playback.notes.isEmpty)
    #expect(playback.totalDuration == 0)
    #expect(playback.noteIndex(at: 0) == nil)
}

@Test func combinedPlaybackMergesHandsAndTiming() {
    let right = Drill(
        id: "rh",
        title: "Right",
        measures: [[
            ScoreNote.rest(.half),
            ScoreNote(Pitch(.e, 4), .half),
        ]]
    )
    let left = Drill(
        id: "lh",
        title: "Left",
        measures: [[
            ScoreNote(Pitch(.c, 3), .whole),
        ]]
    )
    let playback = ScorePlayback(drills: [right, left], bpm: 60, leadIn: 0)

    #expect(playback.notes.count == 2)
    let first = playback.notes[0]
    #expect(first.drillID == "lh")
    #expect(first.midiNote == 48)
    #expect(abs(first.startTime - 0) < 1e-9)
    #expect(abs(first.duration - 4 * 0.92) < 1e-6)

    let second = playback.notes[1]
    #expect(second.drillID == "rh")
    #expect(second.noteIndex == 1)
    #expect(second.midiNote == 64)
    #expect(abs(second.startTime - 2) < 1e-9)
    #expect(abs(second.duration - 2 * 0.92) < 1e-6)
    #expect(abs(playback.totalDuration - (2 + 2 * 0.92 + 0.12)) < 1e-6)

    // Cursor follows the displayed hand only.
    #expect(playback.noteIndex(at: 0, forDrill: "rh") == 1)
    #expect(playback.noteIndex(at: 1.9, forDrill: "rh") == 1)
    #expect(playback.noteIndex(at: 2.0, forDrill: "rh") == 1)
    #expect(playback.noteIndex(at: 0, forDrill: "lh") == 0)
    #expect(playback.noteIndex(at: 100, forDrill: "lh") == 0)
    #expect(playback.noteIndex(at: 0, forDrill: "missing") == nil)
}

@Test func combinedPlaybackStartsSimultaneousNotesTogether() {
    let right = Drill(id: "rh", title: "Right", measures: [[ScoreNote(Pitch(.e, 4), .whole)]])
    let left = Drill(id: "lh", title: "Left", measures: [[ScoreNote(Pitch(.c, 3), .whole)]])
    let playback = ScorePlayback(drills: [right, left], bpm: 120, leadIn: 0.25)

    #expect(playback.notes.count == 2)
    #expect(abs(playback.notes[0].startTime - playback.notes[1].startTime) < 1e-9)
    #expect(abs(playback.notes[0].startTime - 0.25) < 1e-9)
    #expect(Set(playback.notes.map(\.midiNote)) == [48, 64])
    #expect(playback.notes.map(\.drillID) == ["lh", "rh"]) // ties ordered by drill id
}

@Test func playbackExpandsChords() {
    let drill = Drill(
        id: "chord",
        title: "Chord",
        measures: [[
            ScoreNote(pitches: [Pitch(.c, 4), Pitch(.e, 4), Pitch(.g, 4)], value: .quarter),
            ScoreNote(Pitch(.c, 4), .quarter),
            ScoreNote.rest(.half),
        ]]
    )
    let playback = ScorePlayback(drill: drill, bpm: 120, leadIn: 0.25)
    #expect(playback.notes.count == 4)
    let firstChord = playback.notes.filter { $0.noteIndex == 0 }
    #expect(firstChord.map(\.midiNote) == [60, 64, 67])
    #expect(firstChord.allSatisfy { abs($0.startTime - 0.25) < 1e-9 })
    let next = playback.notes.first { $0.noteIndex == 1 }
    #expect(next?.midiNote == 60)
    #expect(abs((next?.startTime ?? 0) - 0.75) < 1e-9)
    #expect(playback.noteIndex(at: 0.5) == 0)
    #expect(playback.noteIndex(at: 0.8) == 1)
}
