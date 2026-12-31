import SwiftUI
import PianoManCore

/// Fixed 88-key on-screen piano keyboard (A0–C8) with note names.
struct PianoKeyboardView: View {
    let pressedNotes: Set<Int>
    var wrongNotes: Set<Int> = []
    var noteNameStyle: NoteNameStyle = .letters
    let width: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    private let height: CGFloat = 104

    fileprivate static let lowestPianoNote = 21 // A0
    fileprivate static let highestPianoNote = 108 // C8
    fileprivate static let whiteMidiNotes: [Int] = (lowestPianoNote...highestPianoNote).filter { isWhiteNote($0) }
    fileprivate static let startWhite: CGFloat = 0 // first visible white key is A0

    fileprivate static func isWhiteNote(_ midi: Int) -> Bool {
        [0, 2, 4, 5, 7, 9, 11].contains(((midi % 12) + 12) % 12)
    }

    /// Number of white keys strictly below the given MIDI note.
    fileprivate static func whiteOrdinal(of midi: Int) -> CGFloat {
        var count = 0
        if midi > 0 {
            for note in 0..<midi where isWhiteNote(note) {
                count += 1
            }
        }
        return CGFloat(count)
    }

    var body: some View {
        let accent = colorScheme == .dark
            ? Color(red: 1.0, green: 0.56, blue: 0.22)
            : Color(red: 0.90, green: 0.36, blue: 0.08)
        let wrongColor = colorScheme == .dark
            ? Color(red: 1.0, green: 0.42, blue: 0.38)
            : Color(red: 0.85, green: 0.20, blue: 0.18)

        KeyboardCanvas(
            pressedNotes: pressedNotes,
            wrongNotes: wrongNotes,
            noteNameStyle: noteNameStyle,
            accent: accent,
            wrongColor: wrongColor
        )
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.08), radius: 6, y: 2)
    }
}

/// Draws the complete 88-key keyboard in a fixed layout.
private struct KeyboardCanvas: View {
    let pressedNotes: Set<Int>
    let wrongNotes: Set<Int>
    let noteNameStyle: NoteNameStyle
    let accent: Color
    let wrongColor: Color

    var body: some View {
        Canvas { context, size in
            let whites = PianoKeyboardView.whiteMidiNotes
            let visibleWhiteKeys = CGFloat(whites.count)
            let whiteWidth = size.width / visibleWhiteKeys
            guard whiteWidth > 0 else { return }

            let whiteFill = Color(red: 0.985, green: 0.98, blue: 0.965)
            let whitePressedFill = accent.opacity(0.85)
            let keyStroke = Color.black.opacity(0.22)
            let blackFill = Color(red: 0.13, green: 0.13, blue: 0.15)
            let blackPressedFill = accent

            // White keys
            for (ordinal, note) in whites.enumerated() {
                let rect = CGRect(
                    x: CGFloat(ordinal) * whiteWidth,
                    y: 0,
                    width: whiteWidth,
                    height: size.height
                )
                let pressed = pressedNotes.contains(note)
                let wrong = wrongNotes.contains(note)
                let fill = wrong ? wrongColor : (pressed ? whitePressedFill : whiteFill)
                let path = Path(rect)
                context.fill(path, with: .color(fill))
                context.stroke(path, with: .color(keyStroke), lineWidth: 1)

                let centerX = rect.midX
                let isC = note % 12 == 0
                let showLabel = whiteWidth >= 16 || isC
                if showLabel {
                    let fontSize = max(6, min(10, whiteWidth * 0.40))
                    context.draw(
                        Text(verbatim: Pitch.fromMIDI(note).displayName(style: noteNameStyle))
                            .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                            .foregroundStyle((pressed || wrong) ? Color.white : Color.black.opacity(0.5)),
                        at: CGPoint(x: centerX, y: size.height - 13),
                        anchor: .center
                    )
                }
            }

            // Black keys
            let blackWidth = whiteWidth * 0.60
            let blackHeight = size.height * 0.60

            for note in PianoKeyboardView.lowestPianoNote...PianoKeyboardView.highestPianoNote
            where !PianoKeyboardView.isWhiteNote(note) {
                guard note - 1 >= 0 else { continue }
                let whiteOrdinal = PianoKeyboardView.whiteOrdinal(of: note - 1)
                // Ordinal is measured from MIDI 0; shift by the number of white
                // keys excluded below A0 so A0 starts at index 0.
                let firstOrdinal = PianoKeyboardView.whiteOrdinal(of: PianoKeyboardView.lowestPianoNote)
                let centerX = (whiteOrdinal + 1 - firstOrdinal) * whiteWidth
                let rect = CGRect(
                    x: centerX - blackWidth / 2,
                    y: 0,
                    width: blackWidth,
                    height: blackHeight
                )
                let pressed = pressedNotes.contains(note)
                let wrong = wrongNotes.contains(note)
                let fill = wrong ? wrongColor : (pressed ? blackPressedFill : blackFill)
                let path = Path(roundedRect: rect, cornerRadius: 3)
                context.fill(path, with: .color(fill))
            }
        }
    }
}
