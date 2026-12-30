import Foundation

public struct DrillChapter: Identifiable, Sendable {
    public let id: String
    public let number: Int
    public let title: String
    public let subtitle: String
    public let drills: [Drill]

    public init(id: String, number: Int, title: String, subtitle: String, drills: [Drill]) {
        self.id = id
        self.number = number
        self.title = title
        self.subtitle = subtitle
        self.drills = drills
    }
}

public enum DrillLibrary {
    // MARK: - Chapter 1: Right hand in C position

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

    /// Intervals of a second and a third inside the five-finger position.
    public static let stepsAndSkips = Drill(
        id: "steps-and-skips",
        title: "Steps and skips",
        detail: "Right hand · C position · steps and skips",
        clef: .treble,
        timeSignature: .common,
        measures: [
            [
                ScoreNote(Pitch(.c, 4), .quarter),
                ScoreNote(Pitch(.e, 4), .quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
                ScoreNote(Pitch(.f, 4), .quarter),
            ],
            [
                ScoreNote(Pitch(.e, 4), .quarter),
                ScoreNote(Pitch(.g, 4), .quarter),
                ScoreNote(Pitch(.f, 4), .quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
            ],
            [
                ScoreNote(Pitch(.c, 4), .half),
                ScoreNote(Pitch(.g, 4), .half),
            ],
            [
                ScoreNote(Pitch(.c, 4), .whole),
            ],
        ]
    )

    /// Introduces quarter and half rests: play, then leave silence.
    public static let restsAndBreathing = Drill(
        id: "rests-and-breathing",
        title: "Rest and breathe",
        detail: "Right hand · C position · quarter and half rests",
        clef: .treble,
        timeSignature: .common,
        measures: [
            [
                ScoreNote(Pitch(.c, 4), .quarter),
                ScoreNote.rest(.quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
                ScoreNote.rest(.quarter),
            ],
            [
                ScoreNote(Pitch(.e, 4), .quarter),
                ScoreNote(Pitch(.f, 4), .quarter),
                ScoreNote.rest(.half),
            ],
            [
                ScoreNote(Pitch(.g, 4), .half),
                ScoreNote.rest(.half),
            ],
            [
                ScoreNote(Pitch(.c, 4), .whole),
            ],
        ]
    )

    /// Mixed note values in C position.
    public static let cPositionReview = Drill(
        id: "c-position-review",
        title: "C position review",
        detail: "Right hand · C position · mixed note values",
        clef: .treble,
        timeSignature: .common,
        measures: [
            [
                ScoreNote(Pitch(.c, 4), .half),
                ScoreNote(Pitch(.e, 4), .quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
            ],
            [
                ScoreNote(Pitch(.f, 4), .quarter),
                ScoreNote(Pitch(.g, 4), .half),
                ScoreNote.rest(.quarter),
            ],
            [
                ScoreNote(Pitch(.e, 4), .quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
                ScoreNote(Pitch(.c, 4), .half),
            ],
            [
                ScoreNote(Pitch(.c, 4), .whole),
            ],
        ]
    )

    // MARK: - Chapter 2: Left hand in C position

    public static let leftHandWalk = Drill(
        id: "left-hand-walk",
        title: "Left hand walk",
        detail: "Left hand · C position · quarter, half and whole notes",
        clef: .bass,
        timeSignature: .common,
        measures: [
            [
                ScoreNote(Pitch(.c, 3), .quarter),
                ScoreNote(Pitch(.d, 3), .quarter),
                ScoreNote(Pitch(.e, 3), .quarter),
                ScoreNote(Pitch(.f, 3), .quarter),
            ],
            [
                ScoreNote(Pitch(.g, 3), .quarter),
                ScoreNote(Pitch(.f, 3), .quarter),
                ScoreNote(Pitch(.e, 3), .quarter),
                ScoreNote(Pitch(.d, 3), .quarter),
            ],
            [
                ScoreNote(Pitch(.c, 3), .half),
                ScoreNote(Pitch(.e, 3), .half),
            ],
            [
                ScoreNote(Pitch(.c, 3), .whole),
            ],
        ]
    )

    public static let leftHandSlowClimb = Drill(
        id: "left-hand-slow-climb",
        title: "Left hand slow climb",
        detail: "Left hand · C position · half notes",
        clef: .bass,
        timeSignature: .common,
        measures: [
            [ScoreNote(Pitch(.c, 3), .half), ScoreNote(Pitch(.d, 3), .half)],
            [ScoreNote(Pitch(.e, 3), .half), ScoreNote(Pitch(.f, 3), .half)],
            [ScoreNote(Pitch(.g, 3), .half), ScoreNote(Pitch(.e, 3), .half)],
            [ScoreNote(Pitch(.c, 3), .whole)],
        ]
    )

    public static let leftHandStepsAndSkips = Drill(
        id: "left-hand-steps-and-skips",
        title: "Left hand steps and skips",
        detail: "Left hand · C position · steps and skips",
        clef: .bass,
        timeSignature: .common,
        measures: [
            [
                ScoreNote(Pitch(.c, 3), .quarter),
                ScoreNote(Pitch(.e, 3), .quarter),
                ScoreNote(Pitch(.d, 3), .quarter),
                ScoreNote(Pitch(.f, 3), .quarter),
            ],
            [
                ScoreNote(Pitch(.e, 3), .quarter),
                ScoreNote(Pitch(.g, 3), .quarter),
                ScoreNote(Pitch(.f, 3), .quarter),
                ScoreNote(Pitch(.d, 3), .quarter),
            ],
            [
                ScoreNote(Pitch(.c, 3), .half),
                ScoreNote(Pitch(.g, 3), .half),
            ],
            [
                ScoreNote(Pitch(.c, 3), .whole),
            ],
        ]
    )

    public static let leftHandRests = Drill(
        id: "left-hand-rests",
        title: "Left hand rests",
        detail: "Left hand · C position · quarter and half rests",
        clef: .bass,
        timeSignature: .common,
        measures: [
            [
                ScoreNote(Pitch(.c, 3), .quarter),
                ScoreNote.rest(.quarter),
                ScoreNote(Pitch(.d, 3), .quarter),
                ScoreNote.rest(.quarter),
            ],
            [
                ScoreNote(Pitch(.e, 3), .quarter),
                ScoreNote(Pitch(.f, 3), .quarter),
                ScoreNote.rest(.half),
            ],
            [
                ScoreNote(Pitch(.g, 3), .half),
                ScoreNote.rest(.half),
            ],
            [
                ScoreNote(Pitch(.c, 3), .whole),
            ],
        ]
    )

    // MARK: - Chapter 3: Rhythm and three-four

    public static let waltzInC = Drill(
        id: "three-four-waltz",
        title: "Three-four waltz",
        detail: "Right hand · C position · 3/4 time",
        clef: .treble,
        timeSignature: TimeSignature(beats: 3, beatUnit: 4),
        measures: [
            [
                ScoreNote(Pitch(.c, 4), .quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
                ScoreNote(Pitch(.e, 4), .quarter),
            ],
            [
                ScoreNote(Pitch(.f, 4), .quarter),
                ScoreNote(Pitch(.e, 4), .quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
            ],
            [
                ScoreNote(Pitch(.c, 4), .half),
                ScoreNote(Pitch(.g, 4), .quarter),
            ],
            [
                ScoreNote(Pitch(.c, 4), .half),
                ScoreNote.rest(.quarter),
            ],
        ]
    )

    public static let bassWaltz = Drill(
        id: "bass-three-four",
        title: "Three-four bass",
        detail: "Left hand · C position · 3/4 time",
        clef: .bass,
        timeSignature: TimeSignature(beats: 3, beatUnit: 4),
        measures: [
            [
                ScoreNote(Pitch(.c, 3), .quarter),
                ScoreNote(Pitch(.d, 3), .quarter),
                ScoreNote(Pitch(.e, 3), .quarter),
            ],
            [
                ScoreNote(Pitch(.f, 3), .quarter),
                ScoreNote(Pitch(.e, 3), .quarter),
                ScoreNote(Pitch(.d, 3), .quarter),
            ],
            [
                ScoreNote(Pitch(.c, 3), .half),
                ScoreNote(Pitch(.g, 3), .quarter),
            ],
            [
                ScoreNote(Pitch(.c, 3), .half),
                ScoreNote.rest(.quarter),
            ],
        ]
    )

    /// Eight measures, so it spans two systems at normal widths.
    public static let longPhrase = Drill(
        id: "long-phrase",
        title: "Longer phrase",
        detail: "Right hand · C position · eight measures",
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
                ScoreNote(Pitch(.g, 4), .half),
                ScoreNote(Pitch(.e, 4), .half),
            ],
            [
                ScoreNote(Pitch(.f, 4), .quarter),
                ScoreNote(Pitch(.e, 4), .quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
                ScoreNote(Pitch(.c, 4), .quarter),
            ],
            [
                ScoreNote(Pitch(.d, 4), .half),
                ScoreNote.rest(.half),
            ],
            [
                ScoreNote(Pitch(.e, 4), .quarter),
                ScoreNote(Pitch(.f, 4), .quarter),
                ScoreNote(Pitch(.g, 4), .quarter),
                ScoreNote(Pitch(.e, 4), .quarter),
            ],
            [
                ScoreNote(Pitch(.f, 4), .quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
                ScoreNote(Pitch(.c, 4), .half),
            ],
            [
                ScoreNote(Pitch(.e, 4), .quarter),
                ScoreNote(Pitch(.d, 4), .quarter),
                ScoreNote(Pitch(.c, 4), .quarter),
                ScoreNote.rest(.quarter),
            ],
            [
                ScoreNote(Pitch(.c, 4), .whole),
            ],
        ]
    )

    // MARK: - Chapters

    public static let chapters: [DrillChapter] = [
        DrillChapter(
            id: "rh-c-position",
            number: 1,
            title: "Right hand in C position",
            subtitle: "Treble clef · C4–G4 · steps, skips and rests",
            drills: [fiveFingerWalk, slowClimb, stepsAndSkips, restsAndBreathing, cPositionReview]
        ),
        DrillChapter(
            id: "lh-c-position",
            number: 2,
            title: "Left hand in C position",
            subtitle: "Bass clef · C3–G3 · the same shapes an octave lower",
            drills: [leftHandWalk, leftHandSlowClimb, leftHandStepsAndSkips, leftHandRests]
        ),
        DrillChapter(
            id: "rhythm-three-four",
            number: 3,
            title: "Rhythm and three-four",
            subtitle: "3/4 time, rests and a longer phrase",
            drills: [waltzInC, bassWaltz, longPhrase]
        ),
    ]

    public static let all: [Drill] = chapters.flatMap(\.drills)
}
