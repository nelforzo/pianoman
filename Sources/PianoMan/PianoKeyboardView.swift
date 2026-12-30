import SwiftUI
import PianoManCore

/// Dynamic on-screen keyboard showing roughly three octaves around the
/// current/expected note (or a key being pressed), with note names.
struct PianoKeyboardView: View {
    let pressedNotes: Set<Int>
    var wrongNotes: Set<Int> = []
    /// MIDI note to keep in view; when nil, defaults to C3–C6.
    var focusNote: Int? = nil
    let width: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    private let height: CGFloat = 104
    private let windowSemitones = 36 // three octaves

    private var noteRange: ClosedRange<Int> {
        let lowestPianoNote = 21 // A0
        let highestPianoNote = 108 // C8
        guard let focusNote else {
            return 48...84 // C3–C6
        }
        let clampedFocus = min(max(focusNote, lowestPianoNote), highestPianoNote)
        let octave = Int(floor(Double(clampedFocus) / 12.0))
        var low = octave * 12 - 12
        low = max(lowestPianoNote, min(low, highestPianoNote - windowSemitones))
        return low...(low + windowSemitones)
    }

    private var whiteNotes: [Int] {
        Array(noteRange).filter { note in
            [0, 2, 4, 5, 7, 9, 11].contains(((note % 12) + 12) % 12)
        }
    }

    private var blackNotes: [Int] {
        Array(noteRange).filter { note in
            [1, 3, 6, 8, 10].contains(((note % 12) + 12) % 12)
        }
    }

    var body: some View {
        let accent = colorScheme == .dark
            ? Color(red: 1.0, green: 0.56, blue: 0.22)
            : Color(red: 0.90, green: 0.36, blue: 0.08)
        let wrongColor = colorScheme == .dark
            ? Color(red: 1.0, green: 0.42, blue: 0.38)
            : Color(red: 0.85, green: 0.20, blue: 0.18)

        Canvas { context, size in
            let whites = whiteNotes
            let whiteWidth = size.width / CGFloat(whites.count)
            let whiteFill = Color(red: 0.985, green: 0.98, blue: 0.965)
            let whitePressedFill = accent.opacity(0.85)
            let keyStroke = Color.black.opacity(0.22)
            let blackFill = Color(red: 0.13, green: 0.13, blue: 0.15)
            let blackPressedFill = accent

            guard !whites.isEmpty else { return }

            // White keys
            for (index, note) in whites.enumerated() {
                let rect = CGRect(
                    x: CGFloat(index) * whiteWidth,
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
                    let fontSize = max(7, min(10, whiteWidth * 0.40))
                    context.draw(
                        Text(verbatim: Pitch.fromMIDI(note).displayName)
                            .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                            .foregroundStyle((pressed || wrong) ? Color.white : Color.black.opacity(0.5)),
                        at: CGPoint(x: centerX, y: size.height - 13),
                        anchor: .center
                    )
                }
            }

            // Black keys, drawn on top straddling the boundary after their
            // lower white neighbour (C♯ sits above C, etc.).
            let blackWidth = whiteWidth * 0.60
            let blackHeight = size.height * 0.60

            for note in blackNotes {
                guard let whiteIndex = whites.firstIndex(of: note - 1) else { continue }
                let centerX = CGFloat(whiteIndex + 1) * whiteWidth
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
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.08), radius: 6, y: 2)
    }
}
