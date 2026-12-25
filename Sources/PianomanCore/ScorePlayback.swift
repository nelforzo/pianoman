import Foundation

/// Timeline for listening to one drill or several drills together (e.g. both
/// hands of an imported piece): every playable note gets an absolute start
/// time and a sounding duration at a given BPM. Independent of audio/UI so it
/// can be unit-tested.
public struct ScorePlayback: Sendable {
    public struct Note: Equatable, Sendable {
        public let drillID: String
        public let noteIndex: Int
        public let midiNote: Int
        /// Seconds from playback start (includes the lead-in).
        public let startTime: TimeInterval
        /// Sounding duration in seconds (slightly shortened for articulation).
        public let duration: TimeInterval
    }

    public let drills: [Drill]
    public let bpm: Double
    public let leadIn: TimeInterval
    /// Sorted by start time (ties: drill id, then note index).
    public let notes: [Note]
    /// Start of the last note + its duration + a short tail.
    public let totalDuration: TimeInterval

    public init(drill: Drill, bpm: Double, leadIn: TimeInterval = 0.25) {
        self.init(drills: [drill], bpm: bpm, leadIn: leadIn)
    }

    public init(drills: [Drill], bpm: Double, leadIn: TimeInterval = 0.25) {
        let safeBPM = max(bpm, 20)
        let secondsPerBeat = 60.0 / safeBPM
        let lead = max(leadIn, 0)
        self.drills = drills
        self.bpm = safeBPM
        self.leadIn = lead

        var built: [Note] = []
        var maxEnd: TimeInterval = 0

        for drill in drills {
            for drillNote in drill.notes where !drillNote.note.isRest {
                let start = lead + drillNote.globalBeat * secondsPerBeat
                // Keep a small gap between consecutive notes (important when the
                // same pitch repeats) while preserving the written duration feel.
                let sounding = max(0.05, drillNote.note.beats * secondsPerBeat * 0.92)
                for pitch in drillNote.note.pitches {
                    built.append(
                        Note(
                            drillID: drill.id,
                            noteIndex: drillNote.index,
                            midiNote: pitch.midi,
                            startTime: start,
                            duration: sounding
                        )
                    )
                }
                maxEnd = max(maxEnd, start + sounding)
            }
        }

        built.sort { a, b in
            if abs(a.startTime - b.startTime) > 1e-9 { return a.startTime < b.startTime }
            if a.drillID != b.drillID { return a.drillID < b.drillID }
            if a.noteIndex != b.noteIndex { return a.noteIndex < b.noteIndex }
            return a.midiNote < b.midiNote
        }

        self.notes = built
        self.totalDuration = built.isEmpty ? 0 : maxEnd + 0.12
    }

    public var isEmpty: Bool { notes.isEmpty }

    /// First drill (single-drill convenience; keeps `playback.drill` working).
    public var drill: Drill { drills[0] }

    /// Note from `drillID` to highlight at `elapsed` seconds: before the first
    /// onset it is that drill's first note; afterwards its last started note.
    public func noteIndex(at elapsed: TimeInterval, forDrill drillID: String) -> Int? {
        var firstIndex: Int?
        var current: Int?
        for note in notes where note.drillID == drillID {
            if firstIndex == nil { firstIndex = note.noteIndex }
            if note.startTime <= elapsed + 1e-9 {
                current = note.noteIndex
            }
        }
        return current ?? firstIndex
    }

    /// Single-drill convenience: note to highlight at `elapsed` seconds.
    public func noteIndex(at elapsed: TimeInterval) -> Int? {
        guard let first = notes.first else { return nil }
        var current = first.noteIndex
        for note in notes {
            if note.startTime <= elapsed + 1e-9 {
                current = note.noteIndex
            } else {
                break
            }
        }
        return current
    }
}
