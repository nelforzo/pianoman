import Foundation
import Testing
@testable import PianomanCore

private func noteOn(_ midi: Int) -> NoteInputEvent {
    NoteInputEvent(kind: .noteOn, midiNote: midi, velocity: 96, source: .simulator, timestamp: 0)
}

private func noteOff(_ midi: Int) -> NoteInputEvent {
    NoteInputEvent(kind: .noteOff, midiNote: midi, velocity: 0, source: .simulator, timestamp: 0)
}

private func isHit(_ outcome: TempoOutcome, index: Int, error: TimeInterval) -> Bool {
    guard case .hit(let targetIndex, let actualError) = outcome else { return false }
    return targetIndex == index && abs(actualError - error) < 1e-9
}

private func isHitStatus(_ status: TempoNoteStatus, error: TimeInterval) -> Bool {
    guard case .hit(let actualError) = status else { return false }
    return abs(actualError - error) < 1e-9
}

@Test func tempoTimelineAndClicks() {
    // 100 BPM → 0.6 s per beat. Count-in = 1 measure = 4 beats.
    let practice = TempoPractice(
        drill: DrillLibrary.fiveFingerWalk,
        bpm: 100,
        startTime: 10,
        tolerance: 0.2
    )

    #expect(abs(practice.secondsPerBeat - 0.6) < 1e-9)
    #expect(practice.countInBeats == 4)
    #expect(abs(practice.musicStartTime - 12.4) < 1e-9)
    #expect(practice.targets.count == 11)
    #expect(practice.targets[0].midiNote == 60)
    #expect(abs(practice.targets[0].targetTime - 12.4) < 1e-9)
    #expect(abs(practice.targets[0].duration - 0.6) < 1e-9)

    // Last note is a whole note at global beat 12 (4 beats long).
    #expect(abs(practice.targets[10].targetTime - (12.4 + 12 * 0.6)) < 1e-9)
    #expect(abs(practice.targets[10].duration - 2.4) < 1e-9)
    #expect(abs(practice.endTime - (practice.targets[10].targetTime + 2.4 + 0.2)) < 1e-9)

    // 4 count-in beats + 16 music beats (last note ends at beat 16).
    #expect(practice.clicks.count == 20)
    #expect(practice.clicks[0].time == 10)
    #expect(practice.clicks[0].isAccent)
    #expect(!practice.clicks[1].isAccent)
    #expect(abs(practice.clicks[4].time - 12.4) < 1e-9)
    #expect(practice.clicks[4].isAccent)
    #expect(!practice.clicks[5].isAccent)
    #expect(practice.clicks[8].isAccent)
    #expect(abs(practice.clicks[19].time - (10 + 19 * 0.6)) < 1e-9)

    for click in practice.clicks {
        #expect(click.time >= 10)
    }
}

@Test func tempoLatencyOffsetShiftsTargetsNotClicks() {
    let base = TempoPractice(drill: DrillLibrary.fiveFingerWalk, bpm: 120, startTime: 0, tolerance: 0.2)
    let shifted = TempoPractice(
        drill: DrillLibrary.fiveFingerWalk,
        bpm: 120,
        startTime: 0,
        tolerance: 0.2,
        latencyOffset: 0.05
    )

    #expect(abs((shifted.targets[0].targetTime - base.targets[0].targetTime) - 0.05) < 1e-9)
    #expect(shifted.musicStartTime == base.musicStartTime)
    #expect(shifted.clicks[0].time == base.clicks[0].time)
    #expect(abs((shifted.endTime - base.endTime) - 0.05) < 1e-9)
}

@Test func tempoHitWithinToleranceAndExtraNote() {
    // 120 BPM → 0.5 s per beat; count-in 4 beats → music starts at 2.0 s.
    var practice = TempoPractice(drill: DrillLibrary.slowClimb, bpm: 120, startTime: 0, tolerance: 0.2)
    let first = practice.targets[0] // C4 at 2.0
    let second = practice.targets[1] // D4 at 3.0
    #expect(first.midiNote == 60)
    #expect(abs(first.targetTime - 2.0) < 1e-9)
    #expect(abs(second.targetTime - 3.0) < 1e-9)

    // On time (50 ms late is inside ±200 ms).
    #expect(isHit(practice.handle(noteOn(60), at: first.targetTime + 0.05), index: 0, error: 0.05))
    #expect(isHitStatus(practice.statuses[0], error: 0.05))

    // Wrong pitch is an extra note.
    let extra = practice.handle(noteOn(64), at: 2.4)
    #expect(extra == .extra(midiNote: 64, time: 2.4))
    #expect(practice.extras.count == 1)

    // Slightly early is a hit with negative error.
    #expect(isHit(practice.handle(noteOn(62), at: second.targetTime - 0.1), index: 1, error: -0.1))
    #expect(practice.hitTargetCount == 2)

    // Note-offs are ignored.
    #expect(practice.handle(noteOff(62), at: 3.0) == .ignored)
}

@Test func tempoMissesAfterWindowAndIgnoresLateNote() {
    var practice = TempoPractice(drill: DrillLibrary.slowClimb, bpm: 120, startTime: 0, tolerance: 0.2)
    let first = practice.targets[0]

    // Just outside the window (205 ms late) is not a hit.
    let late = practice.handle(noteOn(60), at: first.targetTime + 0.205)
    #expect(late == .extra(midiNote: 60, time: first.targetTime + 0.205))
    #expect(practice.statuses[0] == .missed)

    // Pending targets become missed once their window passes.
    let second = practice.targets[1]
    let changedEarly = practice.update(now: second.targetTime + 0.19)
    #expect(!changedEarly)
    #expect(practice.statuses[1] == .pending)
    let changedLate = practice.update(now: second.targetTime + 0.21)
    #expect(changedLate)
    #expect(practice.statuses[1] == .missed)
}

@Test func tempoNearestPendingTargetWins() {
    // 180 BPM → 0.333 s per beat; tolerance 0.2 overlaps between repeated notes.
    let drill = Drill(
        id: "repeat",
        title: "Repeat",
        measures: [[
            ScoreNote(Pitch(.c, 4), .quarter),
            ScoreNote(Pitch(.c, 4), .quarter),
        ]]
    )
    var practice = TempoPractice(drill: drill, bpm: 180, startTime: 0, tolerance: 0.2)
    let t0 = practice.targets[0].targetTime
    let t1 = practice.targets[1].targetTime
    #expect(t1 - t0 > 0.3)

    // Both targets are within tolerance at t1 - 0.17; t0 is closer.
    let playedAt = t1 - 0.17
    let outcome = practice.handle(noteOn(60), at: playedAt)
    #expect(isHit(outcome, index: 0, error: playedAt - t0))

    // Next play near t1 hits the remaining pending target.
    let second = practice.handle(noteOn(60), at: t1 + 0.02)
    #expect(isHit(second, index: 1, error: 0.02))
}

@Test func tempoSummaryAndCompletion() {
    var practice = TempoPractice(drill: DrillLibrary.slowClimb, bpm: 120, startTime: 0, tolerance: 0.2)
    let targets = practice.targets
    #expect(targets.count == 9)

    let expectedErrors: [TimeInterval] = [0, 0.1, 0.05, -0.05, 0.1, -0.1, 0.0, 0.0, 0.05]
    var actualErrors: [TimeInterval] = []
    for (index, target) in targets.enumerated() {
        let outcome = practice.handle(noteOn(target.midiNote), at: target.targetTime + expectedErrors[index])
        guard case .hit(let targetIndex, let error) = outcome else {
            Issue.record("expected hit for target \(index), got \(outcome)")
            continue
        }
        #expect(targetIndex == index)
        actualErrors.append(error)
    }
    #expect(actualErrors.count == expectedErrors.count)

    #expect(!practice.isComplete(at: practice.endTime - 0.01))
    #expect(practice.isComplete(at: practice.endTime))

    let summary = practice.summary
    #expect(summary.totalNotes == 9)
    #expect(summary.hits == 9)
    #expect(summary.missed == 0)
    #expect(summary.extras == 0)
    #expect(summary.accuracy == 1)
    #expect(summary.isPerfect)
    let expectedMean = actualErrors.reduce(0, +) / Double(actualErrors.count)
    #expect(abs((summary.meanError ?? 0) - expectedMean) < 1e-9)
    let expectedAbsMean = actualErrors.map { $0 < 0 ? -$0 : $0 }.reduce(0, +) / Double(actualErrors.count)
    #expect(abs((summary.meanAbsoluteError ?? 0) - expectedAbsMean) < 1e-9)

    // Once finished, further notes are ignored.
    #expect(practice.handle(noteOn(60), at: practice.endTime + 1) == .ignored)
}

@Test func tempoSummaryCountsMissesAndExtras() {
    var practice = TempoPractice(drill: DrillLibrary.slowClimb, bpm: 120, startTime: 0, tolerance: 0.2)
    let targets = practice.targets

    // Hit the first two, add one extra, miss the rest.
    _ = practice.handle(noteOn(targets[0].midiNote), at: targets[0].targetTime)
    _ = practice.handle(noteOn(targets[1].midiNote), at: targets[1].targetTime + 0.1)
    _ = practice.handle(noteOn(67), at: targets[1].targetTime + 0.15) // extra G4

    _ = practice.update(now: practice.endTime)

    let summary = practice.summary
    #expect(summary.totalNotes == 9)
    #expect(summary.hits == 2)
    #expect(summary.missed == 7)
    #expect(summary.extras == 1)
    #expect(abs(summary.accuracy - 2.0 / 9.0) < 1e-9)
    #expect(abs((summary.meanError ?? 0) - 0.05) < 1e-9)
    #expect(!summary.isPerfect)
}

@Test func tempoPracticeExpandsChordsIntoTargets() {
    let drill = Drill(
        id: "chord-tempo",
        title: "Chord tempo",
        measures: [[
            ScoreNote(pitches: [Pitch(.c, 4), Pitch(.e, 4), Pitch(.g, 4)], value: .quarter),
            ScoreNote(pitches: [Pitch(.c, 4), Pitch(.e, 4), Pitch(.g, 4)], value: .quarter),
        ]]
    )
    var practice = TempoPractice(drill: drill, bpm: 120, startTime: 0, tolerance: 0.2)
    #expect(practice.targets.count == 6)
    // First chord: three targets at the same time (music starts after 4 count-in beats = 2.0 s).
    let firstChord = practice.targets.prefix(3)
    #expect(abs(firstChord[0].targetTime - 2.0) < 1e-9)
    #expect(abs(firstChord[1].targetTime - 2.0) < 1e-9)
    #expect(abs(firstChord[2].targetTime - 2.0) < 1e-9)
    #expect(firstChord.map(\.midiNote) == [60, 64, 67])

    // Hit only two tones: the chord stays pending in the aggregated status.
    #expect(isHit(practice.handle(noteOn(60), at: 2.0), index: 0, error: 0))
    #expect(isHit(practice.handle(noteOn(64), at: 2.05), index: 1, error: 0.05))
    if case .pending = practice.statusByNoteIndex[0]! {
        // expected
    } else {
        Issue.record("chord should still be pending")
    }

    // Third tone completes the chord.
    _ = practice.handle(noteOn(67), at: 2.1)
    if case .hit(let error) = practice.statusByNoteIndex[0]! {
        #expect(abs(error - 0.05) < 1e-6) // average of 0, 0.05, 0.1
    } else {
        Issue.record("chord should be hit after all tones")
    }

    // Forgetting one tone of the second chord → missed chord.
    _ = practice.handle(noteOn(60), at: 2.5)
    _ = practice.handle(noteOn(67), at: 2.5)
    _ = practice.update(now: 5.0)
    #expect(practice.statusByNoteIndex[1] == .missed)
    #expect(practice.summary.hits == 5)
    #expect(practice.summary.missed == 1)
}
