import Foundation

public enum Clef: String, Sendable, Codable {
    case treble, bass

    /// Diatonic index of the bottom staff line (E4 for treble, G2 for bass).
    public var bottomLineDiatonicIndex: Int {
        switch self {
        case .treble: 4 * 7 + Letter.e.rawValue
        case .bass: 2 * 7 + Letter.g.rawValue
        }
    }

    /// Unicode musical symbol (available in Apple Symbols).
    public var glyph: String {
        switch self {
        case .treble: "\u{1D11E}"
        case .bass: "\u{1D122}"
        }
    }

    public var displayName: String {
        switch self {
        case .treble: "Treble clef"
        case .bass: "Bass clef"
        }
    }
}

public enum NoteValue: String, CaseIterable, Sendable, Codable {
    case whole, half, quarter, eighth, sixteenth

    /// Duration in quarter-note beats.
    public var beats: Double {
        switch self {
        case .whole: 4
        case .half: 2
        case .quarter: 1
        case .eighth: 0.5
        case .sixteenth: 0.25
        }
    }

    public var isFilled: Bool {
        switch self {
        case .quarter, .eighth, .sixteenth: true
        case .whole, .half: false
        }
    }

    public var hasStem: Bool {
        self != .whole
    }

    public var hasFlag: Bool {
        self == .eighth || self == .sixteenth
    }

    public var displayName: String {
        switch self {
        case .whole: "whole note"
        case .half: "half note"
        case .quarter: "quarter note"
        case .eighth: "eighth note"
        case .sixteenth: "sixteenth note"
        }
    }

    /// Unicode rest glyph (available in Apple Symbols).
    public var restGlyph: String {
        switch self {
        case .whole: "\u{1D13B}"
        case .half: "\u{1D13C}"
        case .quarter: "\u{1D13D}"
        case .eighth: "\u{1D13E}"
        case .sixteenth: "\u{1D13F}"
        }
    }
}

public struct TimeSignature: Hashable, Sendable, Codable {
    public let beats: Int
    public let beatUnit: Int

    public init(beats: Int = 4, beatUnit: Int = 4) {
        self.beats = beats
        self.beatUnit = beatUnit
    }

    /// Measure length in quarter-note beats.
    public var beatsPerMeasure: Double {
        Double(beats) * 4.0 / Double(beatUnit)
    }

    public var display: String {
        "\(beats)/\(beatUnit)"
    }

    public static let common = TimeSignature(beats: 4, beatUnit: 4)
}

public struct ScoreNote: Hashable, Sendable, Codable {
    /// `nil` means a rest.
    public let pitch: Pitch?
    public let value: NoteValue

    public init(pitch: Pitch?, value: NoteValue) {
        self.pitch = pitch
        self.value = value
    }

    public init(_ pitch: Pitch, _ value: NoteValue) {
        self.init(pitch: pitch, value: value)
    }

    public static func rest(_ value: NoteValue) -> ScoreNote {
        ScoreNote(pitch: nil, value: value)
    }

    public var isRest: Bool { pitch == nil }
}

/// A score event with its position in the drill.
public struct DrillNote: Hashable, Sendable {
    /// Index into `Drill.notes` (also stable identity for the cursor).
    public let index: Int
    public let note: ScoreNote
    public let measureIndex: Int
    /// Beat within the measure (quarter-note beats, 0-based).
    public let beatInMeasure: Double
    /// Beat from the start of the drill.
    public let globalBeat: Double
}

/// A single-staff exercise: one clef, one time signature, a list of measures.
public struct Drill: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let clef: Clef
    /// Number of fifths in the key signature (0 = C major / A minor).
    public let keySignatureFifths: Int
    public let timeSignature: TimeSignature
    public let measureCount: Int
    public let notes: [DrillNote]
    public let notesByMeasure: [[DrillNote]]

    public init(
        id: String,
        title: String,
        detail: String = "",
        clef: Clef = .treble,
        keySignatureFifths: Int = 0,
        timeSignature: TimeSignature = .common,
        measures: [[ScoreNote]]
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.clef = clef
        self.keySignatureFifths = keySignatureFifths
        self.timeSignature = timeSignature
        self.measureCount = measures.count

        var flattened: [DrillNote] = []
        var grouped: [[DrillNote]] = []
        var nextIndex = 0
        let measureLength = timeSignature.beatsPerMeasure

        for (measureIndex, measure) in measures.enumerated() {
            var beatInMeasure: Double = 0
            var measureNotes: [DrillNote] = []
            for note in measure {
                let drillNote = DrillNote(
                    index: nextIndex,
                    note: note,
                    measureIndex: measureIndex,
                    beatInMeasure: beatInMeasure,
                    globalBeat: Double(measureIndex) * measureLength + beatInMeasure
                )
                measureNotes.append(drillNote)
                flattened.append(drillNote)
                beatInMeasure += note.value.beats
                nextIndex += 1
            }
            grouped.append(measureNotes)
        }

        self.notes = flattened
        self.notesByMeasure = grouped
    }

    /// Indices of notes the player is expected to perform (rests skipped).
    public var playableNoteIndices: [Int] {
        notes.filter { !$0.note.isRest }.map(\.index)
    }

    public var firstPlayableIndex: Int? {
        playableNoteIndices.first
    }

    /// Move the cursor by `delta` playable notes. Returns `nil` at the edges.
    public func stepIndex(from index: Int, by delta: Int) -> Int? {
        let playable = playableNoteIndices
        guard let position = playable.firstIndex(of: index) else { return nil }
        let target = position + delta
        guard playable.indices.contains(target) else { return nil }
        return playable[target]
    }
}
