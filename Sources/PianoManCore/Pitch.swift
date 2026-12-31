import Foundation

/// A diatonic note letter. Raw value doubles as the letter's position in the
/// C-based diatonic scale (C = 0 … B = 6).
public enum Letter: Int, CaseIterable, Sendable, Codable {
    case c = 0, d, e, f, g, a, b

    /// Semitones above C within an octave.
    public var semitone: Int {
        switch self {
        case .c: 0
        case .d: 2
        case .e: 4
        case .f: 5
        case .g: 7
        case .a: 9
        case .b: 11
        }
    }

    public var name: String {
        switch self {
        case .c: "C"
        case .d: "D"
        case .e: "E"
        case .f: "F"
        case .g: "G"
        case .a: "A"
        case .b: "B"
        }
    }
}

/// How note names are displayed in the app.
public enum NoteNameStyle: String, CaseIterable, Codable, Sendable {
    /// C, D, E, F, G, A, B
    case letters
    /// Fixed-do solfège: Do, Re, Mi, Fa, Sol, La, Si
    case solfege
    /// Japanese katakana fixed-do: ド, レ, ミ, ファ, ソ, ラ, シ
    case japanese

    public var title: String {
        switch self {
        case .letters: "Letters (C D E)"
        case .solfege: "Solfège (Do Re Mi)"
        case .japanese: "Japanese (ド レ ミ)"
        }
    }

    public func name(for letter: Letter) -> String {
        switch self {
        case .letters:
            return letter.name
        case .solfege:
            switch letter {
            case .c: return "Do"
            case .d: return "Re"
            case .e: return "Mi"
            case .f: return "Fa"
            case .g: return "Sol"
            case .a: return "La"
            case .b: return "Si"
            }
        case .japanese:
            switch letter {
            case .c: return "ド"
            case .d: return "レ"
            case .e: return "ミ"
            case .f: return "ファ"
            case .g: return "ソ"
            case .a: return "ラ"
            case .b: return "シ"
            }
        }
    }
}

/// A spelled pitch: letter + octave + chromatic alteration.
/// Keeping the spelling (rather than only a MIDI number) is what lets the
/// notation view place a note on the right line/space and draw accidentals.
public struct Pitch: Hashable, Sendable, Codable {
    public let letter: Letter
    public let octave: Int
    /// -1 flat, 0 natural, +1 sharp, …
    public let alter: Int

    public init(_ letter: Letter, _ octave: Int, alter: Int = 0) {
        self.letter = letter
        self.octave = octave
        self.alter = alter
    }

    /// MIDI note number (C4 = 60, A4 = 69).
    public var midi: Int {
        (octave + 1) * 12 + letter.semitone + alter
    }

    /// Position on a C-based diatonic scale, ignoring accidentals. Each step is
    /// a line/space step on the staff (C4 = 28, E4 = 30, …).
    public var diatonicIndex: Int {
        octave * 7 + letter.rawValue
    }

    /// Build a pitch from a MIDI note number, spelling black keys as sharps
    /// (or flats when `preferSharps` is false). C4 = 60.
    public static func fromMIDI(_ midi: Int, preferSharps: Bool = true) -> Pitch {
        let names: [(Letter, Int)] = preferSharps
            ? [(.c, 0), (.c, 1), (.d, 0), (.d, 1), (.e, 0), (.f, 0),
               (.f, 1), (.g, 0), (.g, 1), (.a, 0), (.a, 1), (.b, 0)]
            : [(.c, 0), (.d, -1), (.d, 0), (.e, -1), (.e, 0), (.f, 0),
               (.g, -1), (.g, 0), (.a, -1), (.a, 0), (.b, -1), (.b, 0)]
        let semitone = ((midi % 12) + 12) % 12
        let octave = Int(floor(Double(midi) / 12.0)) - 1
        let (letter, alter) = names[semitone]
        return Pitch(letter, octave, alter: alter)
    }

    /// Human-readable name, e.g. "C4", "F♯4".
    public var displayName: String {
        displayName(style: .letters)
    }

    /// Human-readable name using the selected note-name style, e.g. "Do4".
    public func displayName(style: NoteNameStyle) -> String {
        let accidental: String
        if alter > 0 {
            accidental = String(repeating: "♯", count: alter)
        } else if alter < 0 {
            accidental = String(repeating: "♭", count: -alter)
        } else {
            accidental = ""
        }
        return "\(style.name(for: letter))\(accidental)\(octave)"
    }
}
