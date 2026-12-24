import Foundation

public enum DrillLibrary {
    /// Right hand in C position, quarter notes, ending with half and whole notes.
    public static let fiveFingerWalk = Drill(
        id: "five-finger-walk",
        title: "Five-finger walk",
        detail: "Right hand · C position · quarter, half and whole notes",
        clef: .treble,
        timeSignature: .common,
        measures: [
            [
                ScoreNote(Pitch(.c, 4), .quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
                ScoreNote(Pitch(.e, 4), .quarter),
                ScoreNote(Pitch(.f, 4), .quarter),
            ],
            [
                ScoreNote(Pitch(.g, 4), .quarter),
                ScoreNote(Pitch(.f, 4), .quarter),
                ScoreNote(Pitch(.e, 4), .quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
            ],
            [
                ScoreNote(Pitch(.c, 4), .half),
                ScoreNote(Pitch(.e, 4), .half),
            ],
            [
                ScoreNote(Pitch(.c, 4), .whole),
            ],
        ]
    )

    /// Half notes only; five measures so it wraps onto two systems at normal widths.
    public static let slowClimb = Drill(
        id: "slow-climb",
        title: "Slow climb",
        detail: "Right hand · C position · half notes, five measures",
        clef: .treble,
        timeSignature: .common,
        measures: [
            [ScoreNote(Pitch(.c, 4), .half), ScoreNote(Pitch(.d, 4), .half)],
            [ScoreNote(Pitch(.e, 4), .half), ScoreNote(Pitch(.f, 4), .half)],
            [ScoreNote(Pitch(.g, 4), .half), ScoreNote(Pitch(.f, 4), .half)],
            [ScoreNote(Pitch(.e, 4), .half), ScoreNote(Pitch(.d, 4), .half)],
            [ScoreNote(Pitch(.c, 4), .whole)],
        ]
    )

    public static let all: [Drill] = [fiveFingerWalk, slowClimb]
}
