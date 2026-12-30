import SwiftUI
import PianomanCore

/// Paper card showing a drill as a piano-roll note lane instead of staff
/// notation. Useful for dense rhythms or MIDI imports where engraving a full
/// staff is less useful.
struct NoteLaneSheet: View {
    let drill: Drill
    let cursorIndex: Int?
    let maxWidth: CGFloat
    var cursorState: PracticeCursorState = .normal
    var noteColors: [Int: Color] = [:]

    @Environment(\.colorScheme) private var colorScheme
    private let padding: CGFloat = 20

    var body: some View {
        let palette = NotationPalette(colorScheme: colorScheme)
        let viewportPageWidth = max(maxWidth - padding * 2, 300)
        let pageWidth = max(viewportPageWidth, NoteLaneLayout.preferredWidth(for: drill))
        let layout = NoteLaneLayout(drill: drill, pageWidth: pageWidth)
        let cursorColor = practiceCursorColor(state: cursorState, palette: palette, colorScheme: colorScheme)
        let cardWidth = layout.size.width + padding * 2
        let cardHeight = layout.size.height + padding * 2
        let cursorX = cursorIndex.flatMap { index in
            layout.bars.first(where: { $0.noteIndex == index }).map { $0.rect.midX + padding }
        }

        HorizontalSheetStrip(
            cardWidth: cardWidth,
            cardHeight: cardHeight,
            cursorX: cursorX,
            scrollTrigger: "\(drill.id)-\(cursorIndex ?? -1)"
        ) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(palette.paper)

                Canvas { context, _ in
                    NoteLaneRenderer.draw(
                        &context,
                        layout: layout,
                        cursorIndex: cursorIndex,
                        cursorColor: cursorColor,
                        noteColors: noteColors,
                        palette: palette
                    )
                }
                .frame(width: layout.size.width, height: layout.size.height)
                .padding(padding)
            }
            .frame(width: cardWidth, height: cardHeight)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(palette.ink.opacity(0.09), lineWidth: 1)
            )
            .shadow(color: palette.shadow, radius: 12, y: 4)
        }
        .frame(width: maxWidth)
    }
}

enum NoteLaneRenderer {
    static func draw(
        _ context: inout GraphicsContext,
        layout: NoteLaneLayout,
        cursorIndex: Int?,
        cursorColor: Color,
        noteColors: [Int: Color],
        palette: NotationPalette
    ) {
        let ink = palette.ink
        let left = layout.leftMargin
        let right = layout.pageWidth - layout.rightMargin
        let top = layout.topMargin
        let bottom = layout.size.height - layout.bottomMargin

        // Black-key rows as faint stripes.
        if layout.highestMidi >= layout.lowestMidi {
            for midi in layout.lowestMidi...layout.highestMidi where isBlackKey(midi) {
                let y = layout.centerY(forMidi: midi) - layout.rowHeight / 2
                let rect = CGRect(x: left, y: y, width: max(right - left, 1), height: layout.rowHeight)
                context.fill(Path(rect), with: .color(ink.opacity(0.04)))
            }

            // C lines and octave labels.
            for midi in layout.lowestMidi...layout.highestMidi where midi % 12 == 0 {
                let centerY = layout.centerY(forMidi: midi)
                var line = Path()
                line.move(to: CGPoint(x: left, y: centerY))
                line.addLine(to: CGPoint(x: right, y: centerY))
                context.stroke(line, with: .color(ink.opacity(0.16)), lineWidth: 1)
                context.draw(
                    Text(verbatim: "C\(midi / 12 - 1)")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(palette.mutedInk),
                    at: CGPoint(x: left - 6, y: centerY),
                    anchor: .trailing
                )
            }
        }

        // Measure lines and numbers (honours a shorter pickup measure).
        for (measure, startBeat) in layout.measureStartBeats.enumerated() {
            let x = layout.x(forBeat: startBeat)
            var line = Path()
            line.move(to: CGPoint(x: x, y: top - 4))
            line.addLine(to: CGPoint(x: x, y: bottom))
            context.stroke(line, with: .color(ink.opacity(measure == 0 ? 0.30 : 0.16)), lineWidth: 1)
            context.draw(
                Text(verbatim: "\(measure + 1)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.mutedInk),
                at: CGPoint(x: x + 4, y: top - 16),
                anchor: .leading
            )
        }
        let endX = layout.x(forBeat: layout.totalBeats)
        var endLine = Path()
        endLine.move(to: CGPoint(x: endX, y: top - 4))
        endLine.addLine(to: CGPoint(x: endX, y: bottom))
        context.stroke(endLine, with: .color(ink.opacity(0.16)), lineWidth: 1)

        // Note bars.
        for bar in layout.bars {
            let isCursor = bar.noteIndex == cursorIndex
            let fill = isCursor ? cursorColor : (noteColors[bar.noteIndex] ?? ink.opacity(0.82))

            if isCursor {
                let band = bar.rect.insetBy(dx: -4, dy: -3)
                context.fill(
                    Path(roundedRect: band, cornerRadius: 6, style: .continuous),
                    with: .color(cursorColor.opacity(0.16))
                )
            }

            let corner = min(3.5, bar.rect.height / 2)
            context.fill(
                Path(roundedRect: bar.rect, cornerRadius: corner, style: .continuous),
                with: .color(fill)
            )
        }
    }

    private static func isBlackKey(_ midi: Int) -> Bool {
        [1, 3, 6, 8, 10].contains(((midi % 12) + 12) % 12)
    }
}
