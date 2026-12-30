import Foundation

public enum InputSource: String, Sendable, Hashable {
    case midi
    case simulator

    public var displayName: String {
        switch self {
        case .midi: "MIDI"
        case .simulator: "Keyboard simulator"
        }
    }
}

/// A normalized note-on/note-off event from any input source.
public struct NoteInputEvent: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case noteOn
        case noteOff
    }

    public let kind: Kind
    public let midiNote: Int
    /// 1…127 for note-on; 0 for note-off.
    public let velocity: Int
    /// 0-based MIDI channel.
    public let channel: Int
    public let source: InputSource
    public let timestamp: TimeInterval
    /// Source instrument when known (from CoreMIDI device metadata).
    public let instrument: PianoInstrument?

    public init(
        kind: Kind,
        midiNote: Int,
        velocity: Int,
        channel: Int = 0,
        source: InputSource,
        timestamp: TimeInterval,
        instrument: PianoInstrument? = nil
    ) {
        self.kind = kind
        self.midiNote = midiNote
        self.velocity = velocity
        self.channel = channel
        self.source = source
        self.timestamp = timestamp
        self.instrument = instrument
    }

    public var isNoteOn: Bool { kind == .noteOn }

    public var pitch: Pitch { Pitch.fromMIDI(midiNote) }
}

/// Maps the Mac's letter keys to one octave around middle C, and back, so the
/// on-screen keyboard can show which computer key plays which note.
///
/// White keys: A S D F G H J K → C4 D4 E4 F4 G4 A4 B4 C5
/// Black keys: W E   T Y U   → C♯4 D♯4 F♯4 G♯4 A♯4
public enum KeyboardSimulator {
    public static let noteMap: [Character: Int] = [
        "a": 60, "w": 61,
        "s": 62, "e": 63,
        "d": 64,
        "f": 65, "t": 66,
        "g": 67, "y": 68,
        "h": 69, "u": 70,
        "j": 71,
        "k": 72,
    ]

    public static let lowestNote = 60
    public static let highestNote = 72

    public static func midiNote(for key: String) -> Int? {
        guard let character = key.lowercased().first else { return nil }
        return noteMap[character]
    }

    public static func keyLabel(for midiNote: Int) -> String? {
        guard let entry = noteMap.first(where: { $0.value == midiNote }) else { return nil }
        return String(entry.key).uppercased()
    }
}
