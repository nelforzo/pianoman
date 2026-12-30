import SwiftUI
import PianoManCore

/// Colours for the sheet music, tuned for light and dark appearance.
struct NotationPalette {
    let paper: Color
    let ink: Color
    let mutedInk: Color
    let accent: Color
    let shadow: Color

    init(colorScheme: ColorScheme) {
        if colorScheme == .dark {
            paper = Color(red: 0.115, green: 0.118, blue: 0.128)
            ink = Color(red: 0.93, green: 0.92, blue: 0.88)
            mutedInk = ink.opacity(0.45)
            accent = Color(red: 1.0, green: 0.56, blue: 0.22)
            shadow = .black.opacity(0.35)
        } else {
            paper = Color(red: 0.995, green: 0.991, blue: 0.976)
            ink = Color(red: 0.11, green: 0.11, blue: 0.13)
            mutedInk = ink.opacity(0.38)
            accent = Color(red: 0.90, green: 0.36, blue: 0.08)
            shadow = .black.opacity(0.07)
        }
    }
}

/// Visual state of the cursor: normal (accent), wrong note (red) or drill
/// completed (green).
enum PracticeCursorState {
    case normal
    case wrong
    case completed
}

func practiceCursorColor(
    state: PracticeCursorState,
    palette: NotationPalette,
    colorScheme: ColorScheme
) -> Color {
    switch state {
    case .normal:
        palette.accent
    case .wrong:
        colorScheme == .dark
            ? Color(red: 1.0, green: 0.42, blue: 0.38)
            : Color(red: 0.85, green: 0.20, blue: 0.18)
    case .completed:
        colorScheme == .dark
            ? Color(red: 0.40, green: 0.85, blue: 0.52)
            : Color(red: 0.13, green: 0.60, blue: 0.29)
    }
}

/// Horizontal single-line strip for a sheet card: scrolls horizontally and
/// keeps the cursor anchor in view. Content is inset so the card shadow is
/// not clipped by the scroll view.
struct HorizontalSheetStrip<Content: View>: View {
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let cursorX: CGFloat?
    let scrollTrigger: String
    @ViewBuilder let content: () -> Content

    private let inset: CGFloat = 14

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: true) {
                ZStack(alignment: .topLeading) {
                    content()
                        .frame(width: cardWidth, height: cardHeight)
                        .padding(inset)

                    if let cursorX {
                        // Use layout width (not .offset) so ScrollViewReader knows
                        // the real horizontal position of the anchor.
                        HStack(spacing: 0) {
                            Color.clear
                                .frame(width: max(cursorX + inset, 0), height: 1)
                            Color.clear
                                .frame(width: 1, height: 1)
                                .id("cursor-anchor")
                        }
                        .frame(height: 1, alignment: .leading)
                    }
                }
                .frame(width: cardWidth + inset * 2, height: cardHeight + inset * 2, alignment: .topLeading)
            }
            .onAppear {
                scroll(proxy, animated: false)
            }
            .onChange(of: scrollTrigger) { _, _ in
                scroll(proxy, animated: true)
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool) {
        guard cursorX != nil else { return }
        guard animated else {
            DispatchQueue.main.async {
                proxy.scrollTo("cursor-anchor", anchor: .center)
            }
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            proxy.scrollTo("cursor-anchor", anchor: .center)
        }
    }
}

/// A paper card containing the engraved drill.
struct NotationSheet: View {
    let drill: Drill
    let cursorIndex: Int?
    let maxWidth: CGFloat
    var cursorState: PracticeCursorState = .normal
    /// Optional per-note colour overrides keyed by drill-note index (tempo
    /// mode uses green for hits and red for misses).
    var noteColors: [Int: Color] = [:]

    @Environment(\.colorScheme) private var colorScheme
    private let padding: CGFloat = 20

    var body: some View {
        let palette = NotationPalette(colorScheme: colorScheme)
        let viewportPageWidth = max(maxWidth - padding * 2, 300)
        let pageWidth = max(viewportPageWidth, NotationLayout.singleLineWidth(for: drill))
        let layout = NotationLayout(drill: drill, pageWidth: pageWidth)
        let cursorColor = practiceCursorColor(
            state: cursorState,
            palette: palette,
            colorScheme: colorScheme
        )
        let cardWidth = layout.size.width + padding * 2
        let cardHeight = layout.size.height + padding * 2
        let cursorX = cursorIndex.flatMap { index in
            layout.layout(forNoteAt: index).map { $0.center.x + padding }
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
                    NotationRenderer.draw(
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

/// Draws a laid-out drill into a SwiftUI graphics context.
enum NotationRenderer {
    static func draw(
        _ context: inout GraphicsContext,
        layout: NotationLayout,
        cursorIndex: Int?,
        cursorColor: Color,
        noteColors: [Int: Color] = [:],
        palette: NotationPalette,
        systemYOffsets: [CGFloat]? = nil,
        drawMeasureNumbers: Bool = true
    ) {
        for system in layout.systems {
            var sysContext = context
            if let systemYOffsets, systemYOffsets.indices.contains(system.index) {
                sysContext.translateBy(x: 0, y: systemYOffsets[system.index])
            }
            drawSystem(
                &sysContext,
                system: system,
                layout: layout,
                cursorIndex: cursorIndex,
                cursorColor: cursorColor,
                noteColors: noteColors,
                palette: palette,
                drawMeasureNumbers: drawMeasureNumbers
            )
        }
    }

    private static func drawSystem(
        _ context: inout GraphicsContext,
        system: NotationLayout.SystemLayout,
        layout: NotationLayout,
        cursorIndex: Int?,
        cursorColor: Color,
        noteColors: [Int: Color],
        palette: NotationPalette,
        drawMeasureNumbers: Bool
    ) {
        let m = layout.metrics
        let ink = palette.ink
        let drill = layout.drill
        let bottomLineIndex = drill.clef.bottomLineDiatonicIndex
        let isLastSystem = system.index == layout.systems.count - 1
            let staffRight = system.measures.last.map {
                $0.x + $0.width + (isLastSystem ? 8 : 0)
            } ?? (system.clefX + 40)

            // Staff lines
            var staffPath = Path()
            for line in 0..<5 {
                let y = system.staffTop + CGFloat(line) * m.lineSpacing
                staffPath.move(to: CGPoint(x: m.leadingMargin, y: y))
                staffPath.addLine(to: CGPoint(x: staffRight, y: y))
            }
            context.stroke(staffPath, with: .color(ink.opacity(0.72)), lineWidth: 1.0)

            // Clef
            context.draw(
                Text(verbatim: drill.clef.glyph)
                    .font(.custom("Apple Symbols", fixedSize: m.lineSpacing * 6.2))
                    .foregroundStyle(ink),
                at: CGPoint(x: system.clefX, y: system.staffBottom - m.lineSpacing * 2.05),
                anchor: .center
            )

            // Key signature
            if drill.keySignatureFifths != 0 {
                drawKeySignature(
                    &context,
                    fifths: drill.keySignatureFifths,
                    clef: drill.clef,
                    startX: system.keySignatureX,
                    staffBottom: system.staffBottom,
                    metrics: m,
                    ink: ink
                )
            }

            // Time signature
            let timeFont = Font.system(size: m.lineSpacing * 2.1, weight: .bold, design: .serif)
            context.draw(
                Text(verbatim: "\(drill.timeSignature.beats)")
                    .font(timeFont)
                    .foregroundStyle(ink),
                at: CGPoint(x: system.timeSignatureX, y: system.staffTop + m.lineSpacing),
                anchor: .center
            )
            context.draw(
                Text(verbatim: "\(drill.timeSignature.beatUnit)")
                    .font(timeFont)
                    .foregroundStyle(ink),
                at: CGPoint(x: system.timeSignatureX, y: system.staffTop + m.lineSpacing * 3),
                anchor: .center
            )

            // Measure number above the start of each system
            if drawMeasureNumbers, let firstMeasure = system.measures.first {
                context.draw(
                    Text(verbatim: "\(firstMeasure.measureIndex + 1)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.mutedInk),
                    at: CGPoint(x: firstMeasure.x, y: system.staffTop - 18),
                    anchor: .leading
                )
            }

            // Barlines
            for measure in system.measures {
                let x = measure.x + measure.width
                let isFinal = measure.measureIndex == drill.measureCount - 1

                var barPath = Path()
                barPath.move(to: CGPoint(x: x, y: system.staffTop))
                barPath.addLine(to: CGPoint(x: x, y: system.staffBottom))
                context.stroke(barPath, with: .color(ink.opacity(0.82)), lineWidth: 1.0)

                if isFinal {
                    var thickBar = Path()
                    thickBar.move(to: CGPoint(x: x + 5, y: system.staffTop))
                    thickBar.addLine(to: CGPoint(x: x + 5, y: system.staffBottom))
                    context.stroke(thickBar, with: .color(ink.opacity(0.82)), lineWidth: 3.0)
                }
            }

            // Notes
            for measure in system.measures {
                for noteLayout in measure.notes {
                    drawNote(
                        &context,
                        noteLayout: noteLayout,
                        system: system,
                        metrics: m,
                        cursorIndex: cursorIndex,
                        cursorColor: cursorColor,
                        noteColors: noteColors,
                        bottomLineIndex: bottomLineIndex,
                        palette: palette
                    )
                }
            }
    }

    /// Draws key-signature sharps or flats in standard treble/bass positions.
    private static func drawKeySignature(
        _ context: inout GraphicsContext,
        fifths: Int,
        clef: Clef,
        startX: CGFloat,
        staffBottom: CGFloat,
        metrics m: NotationMetrics,
        ink: Color
    ) {
        let count = min(abs(fifths), 7)
        guard count > 0 else { return }
        let isSharp = fifths > 0
        let glyph = isSharp ? "♯" : "♭"
        let halfStep = m.lineSpacing / 2

        // Staff-step offsets from the bottom line (0 = bottom line, 8 = top line).
        let steps: [Int]
        switch (clef, isSharp) {
        case (.treble, true):  steps = [8, 5, 9, 6, 3, 7, 4]   // F♯ C♯ G♯ D♯ A♯ E♯ B♯
        case (.treble, false): steps = [4, 7, 3, 6, 2, 5, 1]   // B♭ E♭ A♭ D♭ G♭ C♭ F♭
        case (.bass, true):    steps = [6, 3, 7, 4, 1, 5, 2]   // F♯ C♯ G♯ D♯ A♯ E♯ B♯
        case (.bass, false):   steps = [2, 5, 1, 4, 0, 3, -1]  // B♭ E♭ A♭ D♭ G♭ C♭ F♭
        }

        for index in 0..<count {
            let x = startX + CGFloat(index) * 10 + 4
            let y = staffBottom - CGFloat(steps[index]) * halfStep
            context.draw(
                Text(verbatim: glyph)
                    .font(.system(size: m.lineSpacing * 1.65, weight: .medium))
                    .foregroundStyle(ink),
                at: CGPoint(x: x, y: y - 1),
                anchor: .center
            )
        }
    }

    /// Draws rests as vector shapes (Apple Symbols has clef glyphs but not rest
    /// glyphs).
    private static func drawRest(
        _ context: inout GraphicsContext,
        value: NoteValue,
        center: CGPoint,
        ink: Color,
        metrics m: NotationMetrics
    ) {
        let x = center.x
        switch value {
        case .whole:
            // Hangs below the second line from the top.
            let rect = CGRect(x: x - 6, y: center.y - m.lineSpacing, width: 12, height: 6)
            context.fill(Path(rect), with: .color(ink))
        case .half:
            // Sits on the middle line.
            let rect = CGRect(x: x - 6, y: center.y - 6, width: 12, height: 6)
            context.fill(Path(rect), with: .color(ink))
        case .quarter:
            // Stylized zigzag with a bottom hook.
            var path = Path()
            path.move(to: CGPoint(x: x + 2, y: center.y - m.lineSpacing * 1.1))
            path.addLine(to: CGPoint(x: x - 3, y: center.y - m.lineSpacing * 0.25))
            path.addLine(to: CGPoint(x: x + 3, y: center.y + m.lineSpacing * 0.15))
            path.addLine(to: CGPoint(x: x - 2.5, y: center.y + m.lineSpacing * 0.65))
            path.addQuadCurve(
                to: CGPoint(x: x + 2, y: center.y + m.lineSpacing * 1.15),
                control: CGPoint(x: x + 6, y: center.y + m.lineSpacing * 0.9)
            )
            context.stroke(
                path,
                with: .color(ink),
                style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)
            )
        case .eighth:
            // Slanted stroke, dot and hook.
            var stroke = Path()
            stroke.move(to: CGPoint(x: x + 1, y: center.y - m.lineSpacing * 0.9))
            stroke.addLine(to: CGPoint(x: x - 2.5, y: center.y + m.lineSpacing * 0.55))
            context.stroke(stroke, with: .color(ink), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
            let dot = CGRect(x: x - 4.5, y: center.y - m.lineSpacing * 0.25, width: 3.8, height: 3.8)
            context.fill(Path(ellipseIn: dot), with: .color(ink))
            var hook = Path()
            hook.move(to: CGPoint(x: x + 1, y: center.y - m.lineSpacing * 0.9))
            hook.addQuadCurve(
                to: CGPoint(x: x + 5, y: center.y - m.lineSpacing * 0.35),
                control: CGPoint(x: x + 4.5, y: center.y - m.lineSpacing * 0.85)
            )
            context.stroke(hook, with: .color(ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        case .sixteenth, .thirtySecond, .sixtyFourth:
            let flags = value == .sixteenth ? 2 : (value == .thirtySecond ? 3 : 4)
            var stroke = Path()
            stroke.move(to: CGPoint(x: x + 1, y: center.y - m.lineSpacing * 0.95))
            stroke.addLine(to: CGPoint(x: x - 2.5, y: center.y + m.lineSpacing * 0.75))
            context.stroke(stroke, with: .color(ink), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
            let dotSpacing = m.lineSpacing * 0.4
            for index in 0..<flags {
                let dy = -0.35 + CGFloat(index) * (dotSpacing / m.lineSpacing)
                let dot = CGRect(x: x - 4.5, y: center.y + m.lineSpacing * dy, width: 3.2, height: 3.2)
                context.fill(Path(ellipseIn: dot), with: .color(ink))
            }
            for index in 0..<flags {
                let dy = -0.95 + CGFloat(index) * (dotSpacing / m.lineSpacing)
                var hook = Path()
                hook.move(to: CGPoint(x: x + 1, y: center.y + m.lineSpacing * dy))
                hook.addQuadCurve(
                    to: CGPoint(x: x + 5, y: center.y + m.lineSpacing * (dy + 0.55)),
                    control: CGPoint(x: x + 4.5, y: center.y + m.lineSpacing * (dy + 0.05))
                )
                context.stroke(hook, with: .color(ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
        }
    }

    private static func drawNote(
        _ context: inout GraphicsContext,
        noteLayout: NotationLayout.NoteLayout,
        system: NotationLayout.SystemLayout,
        metrics m: NotationMetrics,
        cursorIndex: Int?,
        cursorColor: Color,
        noteColors: [Int: Color],
        bottomLineIndex: Int,
        palette: NotationPalette
    ) {
        let isCursor = noteLayout.noteIndex == cursorIndex
        let ink = isCursor ? cursorColor : (noteColors[noteLayout.noteIndex] ?? palette.ink)
        let center = noteLayout.center
        let note = noteLayout.note.note
        let heads = noteLayout.heads

        // Cursor highlight band behind the note or chord.
        if isCursor {
            var bandTop = system.staffTop - 6
            var bandBottom = system.staffBottom + 6
            bandTop = min(bandTop, center.y - 15)
            bandBottom = max(bandBottom, center.y + 15)
            for head in heads {
                bandTop = min(bandTop, head.center.y - 15)
                bandBottom = max(bandBottom, head.center.y + 15)
                for ledgerY in head.ledgerYs {
                    bandTop = min(bandTop, ledgerY - 8)
                    bandBottom = max(bandBottom, ledgerY + 8)
                }
            }
            let bandRect = CGRect(
                x: center.x - 17,
                y: bandTop,
                width: 34,
                height: bandBottom - bandTop
            )
            context.fill(
                Path(roundedRect: bandRect, cornerRadius: 8, style: .continuous),
                with: .color(cursorColor.opacity(0.15))
            )
        }

        if note.isRest {
            drawRest(&context, value: note.value, center: center, ink: ink, metrics: m)
            drawDots(
                &context,
                count: note.dots,
                origin: CGPoint(x: center.x + 10, y: center.y - m.lineSpacing * 0.5),
                ink: ink
            )
            return
        }

        // Ledger lines for every head.
        var ledgerPath = Path()
        for head in heads {
            for y in head.ledgerYs {
                ledgerPath.move(to: CGPoint(x: center.x - 10, y: y))
                ledgerPath.addLine(to: CGPoint(x: center.x + 10, y: y))
            }
        }
        context.stroke(ledgerPath, with: .color(palette.ink.opacity(0.82)), lineWidth: 1.1)

        // Accidentals for every head that needs one.
        for head in heads where head.requiresAccidental {
            let glyph = head.pitch.alter > 0 ? "♯" : (head.pitch.alter < 0 ? "♭" : "♮")
            context.draw(
                Text(verbatim: glyph)
                    .font(.system(size: m.lineSpacing * 1.75, weight: .medium))
                    .foregroundStyle(ink),
                at: CGPoint(x: center.x + head.accidentalXOffset, y: head.center.y - 1),
                anchor: .center
            )
        }

        let isWhole = note.value == .whole
        let rx: CGFloat = isWhole ? 7.6 : 6.5
        let ry: CGFloat = isWhole ? 4.9 : 4.7
        let topY = heads.map(\.center.y).min() ?? center.y
        let bottomY = heads.map(\.center.y).max() ?? center.y

        // Stem (connects the outer heads of a chord) and flag.
        if note.value.hasStem {
            let stemLength = m.lineSpacing * 3.3
            let stemX: CGFloat
            let stemStart: CGFloat
            let stemEnd: CGFloat

            switch noteLayout.stemDirection {
            case .up:
                stemX = center.x + rx * 0.92
                stemStart = bottomY + 0.5
                stemEnd = topY - stemLength
            case .down:
                stemX = center.x - rx * 0.92
                stemStart = topY - 0.5
                stemEnd = bottomY + stemLength
            }

            var stem = Path()
            stem.move(to: CGPoint(x: stemX, y: stemStart))
            stem.addLine(to: CGPoint(x: stemX, y: stemEnd))
            context.stroke(stem, with: .color(ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

            if note.value.hasFlag {
                let direction: CGFloat = noteLayout.stemDirection == .up ? 1 : -1
                let flagCount = note.value.flagCount
                for flagIndex in 0..<flagCount {
                    let tip = CGPoint(x: stemX, y: stemEnd + CGFloat(flagIndex) * 7 * direction)
                    var flag = Path()
                    flag.move(to: tip)
                    flag.addCurve(
                        to: CGPoint(x: tip.x + 11, y: tip.y + 18 * direction),
                        control1: CGPoint(x: tip.x + 11, y: tip.y + 4 * direction),
                        control2: CGPoint(x: tip.x + 12, y: tip.y + 10 * direction)
                    )
                    flag.addCurve(
                        to: CGPoint(x: tip.x, y: tip.y + 12 * direction),
                        control1: CGPoint(x: tip.x + 7, y: tip.y + 12 * direction),
                        control2: CGPoint(x: tip.x + 3, y: tip.y + 12 * direction)
                    )
                    flag.closeSubpath()
                    context.fill(flag, with: .color(ink))
                }
            }
        }

        // Noteheads (rotated ellipses), one per pitch.
        for headLayout in heads {
            var head = context
            head.translateBy(x: headLayout.center.x, y: headLayout.center.y)
            head.rotate(by: .degrees(isWhole ? -8 : -22))
            let headRect = CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)
            let headPath = Path(ellipseIn: headRect)
            if note.value.isFilled {
                head.fill(headPath, with: .color(ink))
            } else {
                head.stroke(headPath, with: .color(ink), lineWidth: 1.9)
            }
        }

        // Augmentation dots: on a line the dot sits in the space above.
        if note.dots > 0 {
            for head in heads {
                let delta = head.pitch.diatonicIndex - bottomLineIndex
                let dotY = (delta % 2 == 0) ? head.center.y - m.lineSpacing / 2 : head.center.y
                drawDots(
                    &context,
                    count: note.dots,
                    origin: CGPoint(x: head.center.x + rx + 6, y: dotY),
                    ink: ink
                )
            }
        }
    }

    private static func drawDots(
        _ context: inout GraphicsContext,
        count: Int,
        origin: CGPoint,
        ink: Color
    ) {
        guard count > 0 else { return }
        for index in 0..<count {
            let x = origin.x + CGFloat(index) * 5.5
            let rect = CGRect(x: x - 2.1, y: origin.y - 2.1, width: 4.2, height: 4.2)
            context.fill(Path(ellipseIn: rect), with: .color(ink))
        }
    }
}
