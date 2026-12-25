import SwiftUI
import PianomanCore

/// Paper card showing both hands of an imported piece on a single grand staff
/// (treble + bass joined by a brace, shared barlines and line breaks).
struct GrandStaffSheet: View {
    let rightDrill: Drill
    let leftDrill: Drill
    let activeHand: DrillHand?
    let cursorIndex: Int?
    let maxWidth: CGFloat
    var cursorState: PracticeCursorState = .normal
    var noteColors: [Int: Color] = [:]

    @Environment(\.colorScheme) private var colorScheme
    private let padding: CGFloat = 20

    var body: some View {
        let palette = NotationPalette(colorScheme: colorScheme)
        let viewportPageWidth = max(maxWidth - padding * 2, 300)
        let pageWidth = max(
            viewportPageWidth,
            GrandStaffLayout.singleLineWidth(rightDrill: rightDrill, leftDrill: leftDrill)
        )
        let layout = GrandStaffLayout(
            rightDrill: rightDrill,
            leftDrill: leftDrill,
            pageWidth: pageWidth
        )
        let cursorColor = practiceCursorColor(
            state: cursorState,
            palette: palette,
            colorScheme: colorScheme
        )
        let cardWidth = layout.size.width + padding * 2
        let cardHeight = layout.size.height + padding * 2
        let cursorLayout = activeHand == .left ? layout.leftLayout : layout.rightLayout
        let cursorX = cursorIndex.flatMap { index in
            cursorLayout.layout(forNoteAt: index).map { $0.center.x + padding }
        }

        HorizontalSheetStrip(
            cardWidth: cardWidth,
            cardHeight: cardHeight,
            cursorX: cursorX,
            scrollTrigger: "\(rightDrill.id)-\(activeHand?.rawValue ?? "")-\(cursorIndex ?? -1)"
        ) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(palette.paper)

                Canvas { context, _ in
                    GrandStaffRenderer.draw(
                        &context,
                        layout: layout,
                        activeHand: activeHand,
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

enum GrandStaffRenderer {
    static func draw(
        _ context: inout GraphicsContext,
        layout: GrandStaffLayout,
        activeHand: DrillHand?,
        cursorIndex: Int?,
        cursorColor: Color,
        noteColors: [Int: Color],
        palette: NotationPalette
    ) {
        let activeIsLeft = activeHand == .left

        // Right hand (treble)
        NotationRenderer.draw(
            &context,
            layout: layout.rightLayout,
            cursorIndex: activeIsLeft ? nil : cursorIndex,
            cursorColor: cursorColor,
            noteColors: activeIsLeft ? [:] : noteColors,
            palette: palette,
            systemYOffsets: layout.rightSystemOffsets,
            drawMeasureNumbers: true
        )

        // Left hand (bass)
        NotationRenderer.draw(
            &context,
            layout: layout.leftLayout,
            cursorIndex: activeIsLeft ? cursorIndex : nil,
            cursorColor: cursorColor,
            noteColors: activeIsLeft ? noteColors : [:],
            palette: palette,
            systemYOffsets: layout.leftSystemOffsets,
            drawMeasureNumbers: false
        )

        let ink = palette.ink

        for system in layout.systems {
            let top = system.rightStaffTop
            let bottom = system.leftStaffBottom
            let mid = (top + bottom) / 2
            let x = layout.braceX

            // A simple brace linking the two staves.
            var brace = Path()
            brace.move(to: CGPoint(x: x + 7, y: top))
            brace.addCurve(
                to: CGPoint(x: x, y: mid),
                control1: CGPoint(x: x - 2, y: top + 10),
                control2: CGPoint(x: x - 2, y: mid - 12)
            )
            brace.addCurve(
                to: CGPoint(x: x + 7, y: bottom),
                control1: CGPoint(x: x - 2, y: mid + 12),
                control2: CGPoint(x: x - 2, y: bottom - 10)
            )
            context.stroke(
                brace,
                with: .color(ink.opacity(0.75)),
                style: StrokeStyle(lineWidth: 1.6, lineCap: .round)
            )

            // Barlines connecting the two staves across the gap.
            for bar in system.measureBarlines {
                var line = Path()
                line.move(to: CGPoint(x: bar.x, y: top))
                line.addLine(to: CGPoint(x: bar.x, y: bottom))
                context.stroke(line, with: .color(ink.opacity(0.82)), lineWidth: 1.0)

                if bar.isFinal {
                    var thick = Path()
                    thick.move(to: CGPoint(x: bar.x + 5, y: top))
                    thick.addLine(to: CGPoint(x: bar.x + 5, y: bottom))
                    context.stroke(thick, with: .color(ink.opacity(0.82)), lineWidth: 3.0)
                }
            }
        }
    }
}
