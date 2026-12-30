import Foundation

public enum TempoNoteStatus: Equatable, Sendable {
    case pending
    case hit(error: TimeInterval)
    case missed
}

public struct TempoClick: Equatable, Sendable {
    public let time: TimeInterval
    public let isAccent: Bool

    public init(time: TimeInterval, isAccent: Bool) {
        self.time = time
        self.isAccent = isAccent
    }
}

public struct TempoTarget: Equatable, Sendable {
    /// Index into `Drill.notes`.
    public let noteIndex: Int
    public let midiNote: Int
    /// Absolute clock time (same clock as `startTime`) when the note should start.
    public let targetTime: TimeInterval
    /// Nominal sounding duration in seconds.
    public let duration: TimeInterval
}

public struct TempoExtra: Equatable, Sendable {
    public let midiNote: Int
    public let time: TimeInterval
}

public struct TempoSummary: Equatable, Sendable {
    public let totalNotes: Int
    public let hits: Int
    public let missed: Int
    public let extras: Int
    public let accuracy: Double
    /// Average signed timing error of hit notes (positive = late).
    public let meanError: TimeInterval?
    /// Average absolute timing error of hit notes.
    public let meanAbsoluteError: TimeInterval?

    public var isPerfect: Bool {
        missed == 0 && extras == 0 && hits == totalNotes
    }
}

public enum TempoOutcome: Equatable, Sendable {
    case ignored
    case hit(targetIndex: Int, error: TimeInterval)
    case extra(midiNote: Int, time: TimeInterval)
}

/// Tempo mode: a fixed timeline (count-in + notes at BPM) that never waits for
/// the player. Pure state machine driven by a caller-supplied clock (`now`,
/// in seconds on any monotonic clock); UI and audio scheduling use the same
/// clock values.
public struct TempoPractice: Sendable {
    public let drill: Drill
    public let bpm: Double
    public let tolerance: TimeInterval
    /// Added to every target time to compensate for output/input latency.
    public let latencyOffset: TimeInterval
    public let countInBeats: Int
    /// Clock time of beat 0 of the count-in.
    public let startTime: TimeInterval
    public let secondsPerBeat: Double
    /// Clock time when the first note's beat begins (after the count-in).
    public let musicStartTime: TimeInterval
    /// Clock time at which the run is considered finished.
    public let endTime: TimeInterval
    public let targets: [TempoTarget]
    public let clicks: [TempoClick]
    public private(set) var statuses: [TempoNoteStatus]
    public private(set) var extras: [TempoExtra] = []

    public init(
        drill: Drill,
        bpm: Double,
        startTime: TimeInterval,
        tolerance: TimeInterval = 0.22,
        latencyOffset: TimeInterval = 0,
        countInBeats: Int? = nil
    ) {
        let safeBPM = max(bpm, 20)
        let secondsPerBeat = 60.0 / safeBPM
        let measuresInCountIn = countInBeats ?? max(1, Int(drill.timeSignature.beatsPerMeasure.rounded()))

        self.drill = drill
        self.bpm = safeBPM
        self.tolerance = max(tolerance, 0)
        self.latencyOffset = latencyOffset
        self.countInBeats = measuresInCountIn
        self.startTime = startTime
        self.secondsPerBeat = secondsPerBeat

        let musicStart = startTime + Double(measuresInCountIn) * secondsPerBeat
        self.musicStartTime = musicStart

        var builtTargets: [TempoTarget] = []
        var maxEndBeat = 0.0
        for note in drill.notes where !note.note.isRest {
            let targetTime = musicStart + note.globalBeat * secondsPerBeat + latencyOffset
            let duration = note.note.beats * secondsPerBeat
            for pitch in note.note.pitches {
                builtTargets.append(
                    TempoTarget(
                        noteIndex: note.index,
                        midiNote: pitch.midi,
                        targetTime: targetTime,
                        duration: duration
                    )
                )
            }
            maxEndBeat = max(maxEndBeat, note.globalBeat + note.note.beats)
        }

        self.targets = builtTargets
        self.statuses = Array(repeating: .pending, count: builtTargets.count)

        let lastTarget = builtTargets.last
        let lastEnd = lastTarget.map { $0.targetTime + $0.duration } ?? musicStart
        self.endTime = max(lastEnd, lastTarget?.targetTime ?? musicStart) + self.tolerance

        // Metronome clicks over the count-in and every beat of the music.
        let musicBeatCount = max(1, Int(ceil(maxEndBeat - 1e-9)))
        let totalBeats = measuresInCountIn + musicBeatCount
        let beatsPerMeasure = drill.timeSignature.beatsPerMeasure
        var builtClicks: [TempoClick] = []
        for beat in 0..<max(totalBeats, 1) {
            let time: TimeInterval
            if beat < measuresInCountIn {
                time = startTime + Double(beat) * secondsPerBeat
            } else {
                time = musicStart + Double(beat - measuresInCountIn) * secondsPerBeat
            }
            let remainder = Double(beat).truncatingRemainder(dividingBy: beatsPerMeasure)
            let isAccent = remainder < 1e-9 || (beatsPerMeasure - remainder) < 1e-9
            builtClicks.append(TempoClick(time: time, isAccent: isAccent))
        }
        self.clicks = builtClicks
    }

    // MARK: - Queries

    public func targetIndex(forNoteIndex noteIndex: Int) -> Int? {
        targets.firstIndex { $0.noteIndex == noteIndex }
    }

    public func status(forNoteIndex noteIndex: Int) -> TempoNoteStatus? {
        guard let index = targetIndex(forNoteIndex: noteIndex) else { return nil }
        return statuses[index]
    }

    /// Aggregated status per drill-note index: chord tones are combined into
    /// one status (pending while any tone is pending, missed if any is missed,
    /// otherwise hit with the mean timing error).
    public var statusByNoteIndex: [Int: TempoNoteStatus] {
        struct Aggregate {
            var errors: [TimeInterval] = []
            var missed = false
            var pending = false
        }

        var groups: [Int: Aggregate] = [:]
        for (index, target) in targets.enumerated() where statuses.indices.contains(index) {
            var aggregate = groups[target.noteIndex] ?? Aggregate()
            switch statuses[index] {
            case .pending:
                aggregate.pending = true
            case .missed:
                aggregate.missed = true
            case .hit(let error):
                aggregate.errors.append(error)
            }
            groups[target.noteIndex] = aggregate
        }

        var result: [Int: TempoNoteStatus] = [:]
        for (noteIndex, aggregate) in groups {
            if aggregate.pending {
                result[noteIndex] = .pending
            } else if aggregate.missed {
                result[noteIndex] = .missed
            } else {
                let mean = aggregate.errors.isEmpty
                    ? 0
                    : aggregate.errors.reduce(0, +) / Double(aggregate.errors.count)
                result[noteIndex] = .hit(error: mean)
            }
        }
        return result
    }

    /// Earliest target that has not been hit or missed yet.
    public var nextPendingTarget: TempoTarget? {
        for (index, status) in statuses.enumerated() where status == .pending {
            return targets[index]
        }
        return nil
    }

    public var hitTargetCount: Int {
        statuses.filter { if case .hit = $0 { return true } else { return false } }.count
    }

    // MARK: - Timeline

    /// Turns any pending target whose window has passed into a miss.
    /// Returns true if at least one status changed.
    @discardableResult
    public mutating func update(now: TimeInterval) -> Bool {
        var changed = false
        for index in statuses.indices where statuses[index] == .pending {
            if now > targets[index].targetTime + tolerance {
                statuses[index] = .missed
                changed = true
            }
        }
        return changed
    }

    public func isComplete(at now: TimeInterval) -> Bool {
        now >= endTime
    }

    /// Judge a played note at clock time `now`. Note-offs are ignored.
    @discardableResult
    public mutating func handle(_ event: NoteInputEvent, at now: TimeInterval) -> TempoOutcome {
        guard event.kind == .noteOn, now <= endTime else { return .ignored }
        _ = update(now: now)

        var bestIndex: Int?
        var bestAbsError = TimeInterval.greatestFiniteMagnitude
        for index in statuses.indices where statuses[index] == .pending {
            let target = targets[index]
            guard target.midiNote == event.midiNote else { continue }
            let error = now - target.targetTime
            guard abs(error) <= tolerance else { continue }
            if abs(error) < bestAbsError {
                bestAbsError = abs(error)
                bestIndex = index
            }
        }

        if let index = bestIndex {
            let error = now - targets[index].targetTime
            statuses[index] = .hit(error: error)
            return .hit(targetIndex: index, error: error)
        }

        extras.append(TempoExtra(midiNote: event.midiNote, time: now))
        return .extra(midiNote: event.midiNote, time: now)
    }

    public var summary: TempoSummary {
        var errors: [TimeInterval] = []
        var hits = 0
        var missed = 0

        for status in statuses {
            switch status {
            case .hit(let error):
                hits += 1
                errors.append(error)
            case .missed:
                missed += 1
            case .pending:
                missed += 1
            }
        }

        let mean = errors.isEmpty ? nil : errors.reduce(0, +) / Double(errors.count)
        let meanAbs = errors.isEmpty ? nil : errors.map(abs).reduce(0, +) / Double(errors.count)
        let total = targets.count

        return TempoSummary(
            totalNotes: total,
            hits: hits,
            missed: missed,
            extras: extras.count,
            accuracy: total > 0 ? Double(hits) / Double(total) : 1,
            meanError: mean,
            meanAbsoluteError: meanAbs
        )
    }
}
