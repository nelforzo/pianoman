import Foundation

/// Timeline for listening to a drill (the "Play" button): every playable note
/// gets an absolute start time and a sounding duration at a given BPM.
/// Independent of audio/UI so it can be unit-tested.
public struct ScorePlayback: Sendable {
    public struct Note: Equatable, Sendable {
        public let noteIndex: Int
        public let midiNote: Int
        /// Seconds from playback start (includes the lead-in).
        public let startTime: TimeInterval
        /// Sounding duration in seconds (slightly shortened for articulation).
        public let duration: TimeInterval
    }

    public let drill: Drill
    public let bpm: Double
    public let leadIn: TimeInterval
    public let notes: [Note]
    /// Start of the last note + its duration + a short tail.
    public let totalDuration: TimeInterval

    public init(drill: Drill, bpm: Double, leadIn: TimeInterval = 0.25) {
        let safeBPM = max(bpm, 20)
        let secondsPerBeat = 60.0 / safeBPM
        let lead = max(leadIn, 0)
        self.drill = drill
        self.bpm = safeBPM
        self.leadIn = lead

        var built: [Note] = []
        var maxEnd: TimeInterval = 0

        for drillNote in drill.notes {
            guard let pitch = drillNote.note.pitch else { continue }
            let start = lead + drillNote.globalBeat * secondsPerBeat
            // Keep a small gap between consecutive notes (important when the
            // same pitch repeats) while preserving the written duration feel.
            let sounding = max(0.05, drillNote.note.beats * secondsPerBeat * 0.92)
            built.append(
                Note(
                    noteIndex: drillNote.index,
                    midiNote: pitch.midi,
                    startTime: start,
                    duration: sounding
                )
            )
            maxEnd = max(maxEnd, start + sounding)
        }

        self.notes = built
        self.totalDuration = built.isEmpty ? 0 : maxEnd + 0.12
    }

    public var isEmpty: Bool { notes.isEmpty }

    /// Note to highlight at `elapsed` seconds: before the first onset it is
    /// the first note; afterwards the last note that has started.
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
