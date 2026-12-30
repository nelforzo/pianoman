import CoreGraphics
import Foundation

/// Visual constants for the notation renderer. All values are in points.
public struct NotationMetrics: Sendable {
    /// Distance between adjacent staff lines.
    public var lineSpacing: CGFloat = 12
    public var staffHeight: CGFloat { lineSpacing * 4 }
    /// Space above the staff inside one system (room for noteheads above the staff).
    public var systemTopPadding: CGFloat = 28
    /// Space below the staff inside one system (note name labels, low ledger lines).
    public var systemBottomPadding: CGFloat = 42
    public var pageTopPadding: CGFloat = 6
    public var leadingMargin: CGFloat = 20
    public var trailingMargin: CGFloat = 20
    public var clefWidth: CGFloat = 42
    public var timeSignatureWidth: CGFloat = 26
    public var measureLeadingPadding: CGFloat = 14
    public var measureTrailingPadding: CGFloat = 10
    /// Horizontal space allocated to one quarter-note beat.
    public var beatWidth: CGFloat = 34

    public init() {}

    public var systemHeight: CGFloat {
        systemTopPadding + staffHeight + systemBottomPadding
    }

    public func keySignatureWidth(fifths: Int) -> CGFloat {
        let count = min(abs(fifths), 7)
        return count > 0 ? CGFloat(count) * 10 + 6 : 0
    }

    public func timeSignatureWidth(for timeSignature: TimeSignature) -> CGFloat {
        (timeSignature.beats >= 10 || timeSignature.beatUnit >= 10) ? 34 : timeSignatureWidth
    }

    public func measureContentWidth(beats: Double) -> CGFloat {
        CGFloat(beats) * beatWidth
    }

    public func measureWidth(beats: Double) -> CGFloat {
        measureLeadingPadding + measureContentWidth(beats: beats) + measureTrailingPadding
    }
}

public enum StemDirection: Sendable {
    case up, down
}

/// Computed geometry for one rendered drill. Pure math: no SwiftUI/AppKit, so it
/// can be unit-tested.
public struct NotationLayout: Sendable {
    public struct NoteHead: Sendable {
        public let pitch: Pitch
        public let center: CGPoint
        public let ledgerYs: [CGFloat]
        public let requiresAccidental: Bool
        /// Horizontal offset for the accidental relative to `center.x` (staggered in chords).
        public let accidentalXOffset: CGFloat
    }

    public struct NoteLayout: Sendable {
        public let noteIndex: Int
        public let note: DrillNote
        /// Centre of the primary notehead (or the rest glyph).
        public let center: CGPoint
        public let stemDirection: StemDirection
        /// One head per pitch (empty for rests).
        public let heads: [NoteHead]

        /// First head's ledger lines / accidental (single-note convenience).
        public var ledgerYs: [CGFloat] { heads.first?.ledgerYs ?? [] }
        public var requiresAccidental: Bool { heads.first?.requiresAccidental ?? false }
    }

    public struct MeasureLayout: Sendable {
        public let measureIndex: Int
        public let x: CGFloat
        public let width: CGFloat
        public let contentStartX: CGFloat
        public let contentWidth: CGFloat
        public let notes: [NoteLayout]
    }

    public struct SystemLayout: Sendable {
        public let index: Int
        public let y: CGFloat
        public let staffTop: CGFloat
        public let staffBottom: CGFloat
        public let clefX: CGFloat
        public let keySignatureX: CGFloat
        public let timeSignatureX: CGFloat
        public let measures: [MeasureLayout]
    }

    public let drill: Drill
    public let metrics: NotationMetrics
    public let pageWidth: CGFloat
    public let size: CGSize
    public let systems: [SystemLayout]
    /// Note layouts in drill-note index order.
    public let noteLayouts: [NoteLayout]

    public func layout(forNoteAt index: Int) -> NoteLayout? {
        guard noteLayouts.indices.contains(index), noteLayouts[index].noteIndex == index else {
            return nil
        }
        return noteLayouts[index]
    }

    /// Per-measure horizontal placement. Dense passages get local extra space
    /// (minimum spacing between noteheads) instead of stretching the whole
    /// measure; grand-staff layouts compute one shared mapping so both hands
    /// still line up vertically at the same beat.
    public struct MeasureSpacing: Sendable {
        public let contentWidth: CGFloat
        fileprivate let offsets: [Int: CGFloat]

        fileprivate func offset(forCenterBeat beat: Double) -> CGFloat? {
            offsets[Self.key(beat)]
        }

        fileprivate static func key(_ beat: Double) -> Int {
            Int((beat * 1_000_000).rounded())
        }
    }

    public static func measureSpacings(
        for drills: [Drill],
        measureCount: Int,
        metrics: NotationMetrics = NotationMetrics()
    ) -> [MeasureSpacing] {
        let minCenterSpacing: CGFloat = 14
        guard measureCount > 0 else { return [] }
        return (0..<measureCount).map { measureIndex in
            var beatByKey: [Int: Double] = [:]
            var measureBeats = 0.25
            for drill in drills {
                if measureIndex < drill.measureCount {
                    measureBeats = max(measureBeats, drill.measureDuration(at: measureIndex))
                } else {
                    measureBeats = max(measureBeats, drill.timeSignature.beatsPerMeasure)
                }
                guard measureIndex < drill.notesByMeasure.count else { continue }
                for event in drill.notesByMeasure[measureIndex] {
                    let center = event.beatInMeasure + event.note.beats / 2
                    beatByKey[MeasureSpacing.key(center)] = center
                }
            }

            let sortedBeats = beatByKey.values.sorted()
            var offsets: [Int: CGFloat] = [:]
            var previousX: CGFloat = 0
            var hasPrevious = false
            var maxX: CGFloat = 0
            for beat in sortedBeats {
                var x = CGFloat(beat) * metrics.beatWidth
                if hasPrevious {
                    x = max(x, previousX + minCenterSpacing)
                }
                offsets[MeasureSpacing.key(beat)] = x
                previousX = x
                hasPrevious = true
                maxX = max(maxX, x)
            }
            let baseContent = CGFloat(measureBeats) * metrics.beatWidth
            // Leave a little room after the final notehead/flag.
            let contentWidth = max(baseContent, maxX + 10)
            return MeasureSpacing(contentWidth: contentWidth, offsets: offsets)
        }
    }

    /// Width needed to lay every measure out on one continuous horizontal line.
    public static func singleLineWidth(
        for drill: Drill,
        metrics: NotationMetrics = NotationMetrics()
    ) -> CGFloat {
        let measures = max(drill.measureCount, 1)
        let spacings = measureSpacings(for: [drill], measureCount: measures, metrics: metrics)
        let measureWidth: CGFloat = spacings.reduce(0) { total, spacing in
            total + metrics.measureLeadingPadding + spacing.contentWidth + metrics.measureTrailingPadding
        }
        return metrics.leadingMargin + metrics.trailingMargin
            + metrics.clefWidth
            + metrics.keySignatureWidth(fifths: drill.keySignatureFifths)
            + metrics.timeSignatureWidth(for: drill.timeSignature)
            + measureWidth + 1
    }

    /// Alteration implied by the key signature for a given letter.
    public static func keySignatureAlter(for letter: Letter, fifths: Int) -> Int {
        let sharpsOrder: [Letter] = [.f, .c, .g, .d, .a, .e, .b]
        let flatsOrder: [Letter] = [.b, .e, .a, .d, .g, .c, .f]
        if fifths > 0 {
            return sharpsOrder.prefix(min(fifths, 7)).contains(letter) ? 1 : 0
        }
        if fifths < 0 {
            return flatsOrder.prefix(min(-fifths, 7)).contains(letter) ? -1 : 0
        }
        return 0
    }

    public init(
        drill: Drill,
        pageWidth: CGFloat,
        metrics: NotationMetrics = NotationMetrics(),
        measureSpacings: [MeasureSpacing]? = nil
    ) {
        self.drill = drill
        var adjustedMetrics = metrics
        let bottomLineIndex = drill.clef.bottomLineDiatonicIndex
        let halfStep = metrics.lineSpacing / 2

        // Expand top/bottom padding only when notes extend beyond the default
        // padding, so high/low ledger-line notes never clip.
        var maxDelta = 8
        var minDelta = 0
        for drillNote in drill.notes {
            for pitch in drillNote.note.pitches {
                let delta = pitch.diatonicIndex - bottomLineIndex
                maxDelta = max(maxDelta, delta)
                minDelta = min(minDelta, delta)
            }
        }
        if maxDelta > 10 {
            let neededTop = CGFloat(maxDelta - 8) * halfStep + 18
            adjustedMetrics.systemTopPadding = max(adjustedMetrics.systemTopPadding, neededTop)
        }
        if minDelta < -4 {
            let neededBottom = CGFloat(-minDelta) * halfStep + 18
            adjustedMetrics.systemBottomPadding = max(adjustedMetrics.systemBottomPadding, neededBottom)
        }
        self.metrics = adjustedMetrics

        let keySigWidth = adjustedMetrics.keySignatureWidth(fifths: drill.keySignatureFifths)
        let timeSigWidth = adjustedMetrics.timeSignatureWidth(for: drill.timeSignature)
        let width = max(
            pageWidth,
            adjustedMetrics.leadingMargin + adjustedMetrics.trailingMargin
                + adjustedMetrics.clefWidth + keySigWidth + timeSigWidth + 60
        )
        self.pageWidth = width

        let measureCount = max(drill.measureCount, 1)
        let measureBeats: [Double] = (0..<measureCount).map {
            max(drill.measureDuration(at: $0), 0.25)
        }
        let resolvedSpacings: [MeasureSpacing]
        if let measureSpacings, measureSpacings.count >= measureCount {
            resolvedSpacings = Array(measureSpacings.prefix(measureCount))
        } else {
            resolvedSpacings = Self.measureSpacings(for: [drill], measureCount: measureCount, metrics: adjustedMetrics)
        }
        let measureWidths: [CGFloat] = resolvedSpacings.map { spacing in
            adjustedMetrics.measureLeadingPadding
                + spacing.contentWidth
                + adjustedMetrics.measureTrailingPadding
        }
        let measuresAreaWidth = width - adjustedMetrics.leadingMargin - adjustedMetrics.trailingMargin
            - adjustedMetrics.clefWidth - keySigWidth - timeSigWidth

        // Greedy line breaking using the actual (possibly pickup) measure widths.
        var systemMeasureRanges: [Range<Int>] = []
        var start = 0
        while start < drill.measureCount {
            var end = start
            var usedWidth: CGFloat = 0
            while end < drill.measureCount {
                let nextWidth = measureWidths[end]
                if end > start && usedWidth + nextWidth > measuresAreaWidth + 0.001 {
                    break
                }
                usedWidth += nextWidth
                end += 1
            }
            systemMeasureRanges.append(start..<end)
            start = end
        }

        let measuresStartX = adjustedMetrics.leadingMargin + adjustedMetrics.clefWidth + keySigWidth + timeSigWidth

        var builtSystems: [SystemLayout] = []
        var builtNoteLayouts: [NoteLayout] = []
        var noteLayoutByIndex: [Int: NoteLayout] = [:]

        for (systemIndex, range) in systemMeasureRanges.enumerated() {
            let systemY = adjustedMetrics.pageTopPadding + CGFloat(systemIndex) * adjustedMetrics.systemHeight
            let staffTop = systemY + adjustedMetrics.systemTopPadding
            let staffBottom = staffTop + adjustedMetrics.staffHeight
            var cursorX = measuresStartX
            var builtMeasures: [MeasureLayout] = []

            for measureIndex in range {
                let measureX = cursorX
                let measureWidth = measureWidths[measureIndex]
                let spacing = resolvedSpacings[measureIndex]
                let contentWidth = spacing.contentWidth
                let contentStartX = measureX + adjustedMetrics.measureLeadingPadding
                var builtNotes: [NoteLayout] = []
                var seenAccidentals: Set<String> = []

                for drillNote in drill.notesByMeasure[measureIndex] {
                    let beats = drillNote.note.beats
                    let centerBeat = drillNote.beatInMeasure + beats / 2
                    let offsetX = spacing.offset(forCenterBeat: centerBeat)
                        ?? CGFloat(centerBeat) * adjustedMetrics.beatWidth
                    let centerX = contentStartX + offsetX

                    var heads: [NoteHead] = []
                    var deltas: [Int] = []
                    var accidentalColumn = 0
                    var previousDelta: Int?
                    var previousShifted = false

                    for pitch in drillNote.note.pitches {
                        let delta = pitch.diatonicIndex - bottomLineIndex
                        deltas.append(delta)
                        let centerY = staffBottom - CGFloat(delta) * halfStep

                        // Offset the upper notehead of a second (1 diatonic step)
                        // so adjacent noteheads in a chord do not overlap.
                        let shiftRight: Bool
                        if let prev = previousDelta, delta - prev <= 1, !previousShifted {
                            shiftRight = true
                        } else {
                            shiftRight = false
                        }
                        previousDelta = delta
                        previousShifted = shiftRight
                        let headX = centerX + (shiftRight ? 12 : 0)

                        var steps: [Int] = []
                        if delta < 0 {
                            steps = Array(stride(from: -2, through: delta, by: -2))
                        } else if delta > 8 {
                            steps = Array(stride(from: 10, through: delta, by: 2))
                        }
                        let ledgerYs = steps.map { staffBottom - CGFloat($0) * halfStep }

                        // Accidental needed when the pitch differs from the key and
                        // is not already shown for this pitch in the measure.
                        let keyAlter = Self.keySignatureAlter(
                            for: pitch.letter,
                            fifths: drill.keySignatureFifths
                        )
                        let accidentalKey = "\(pitch.letter.name)\(pitch.octave)-\(pitch.alter)"
                        let differsFromKey = pitch.alter != keyAlter
                        let requiresAccidental = differsFromKey && !seenAccidentals.contains(accidentalKey)
                        let accidentalXOffset: CGFloat
                        if requiresAccidental {
                            seenAccidentals.insert(accidentalKey)
                            accidentalXOffset = -15 - CGFloat(accidentalColumn) * 9
                            accidentalColumn += 1
                        } else {
                            accidentalXOffset = -15
                        }

                        heads.append(
                            NoteHead(
                                pitch: pitch,
                                center: CGPoint(x: headX, y: centerY),
                                ledgerYs: ledgerYs,
                                requiresAccidental: requiresAccidental,
                                accidentalXOffset: accidentalXOffset
                            )
                        )
                    }

                    let centerY: CGFloat
                    let stemDirection: StemDirection
                    if heads.isEmpty {
                        // Rest: middle line.
                        centerY = staffBottom - 2 * metrics.lineSpacing
                        stemDirection = .up
                    } else {
                        centerY = heads[0].center.y
                        // Stem direction follows the middle of the chord;
                        // notes on/below the middle line get stems up.
                        let highestDelta = deltas.max() ?? 0
                        let lowestDelta = deltas.min() ?? 0
                        let midDelta = Double(highestDelta + lowestDelta) / 2
                        stemDirection = midDelta < 4 ? .up : .down
                    }

                    let noteLayout = NoteLayout(
                        noteIndex: drillNote.index,
                        note: drillNote,
                        center: CGPoint(x: centerX, y: centerY),
                        stemDirection: stemDirection,
                        heads: heads
                    )
                    builtNotes.append(noteLayout)
                    noteLayoutByIndex[drillNote.index] = noteLayout
                }

                builtMeasures.append(
                    MeasureLayout(
                        measureIndex: measureIndex,
                        x: measureX,
                        width: measureWidth,
                        contentStartX: contentStartX,
                        contentWidth: contentWidth,
                        notes: builtNotes
                    )
                )
                cursorX += measureWidth
            }

            builtSystems.append(
                SystemLayout(
                    index: systemIndex,
                    y: systemY,
                    staffTop: staffTop,
                    staffBottom: staffBottom,
                    clefX: adjustedMetrics.leadingMargin + adjustedMetrics.clefWidth / 2,
                    keySignatureX: adjustedMetrics.leadingMargin + adjustedMetrics.clefWidth + 3,
                    timeSignatureX: adjustedMetrics.leadingMargin + adjustedMetrics.clefWidth + keySigWidth + timeSigWidth / 2,
                    measures: builtMeasures
                )
            )
        }

        for index in drill.notes.indices {
            if let layout = noteLayoutByIndex[index] {
                builtNoteLayouts.append(layout)
            }
        }
        self.noteLayouts = builtNoteLayouts
        self.systems = builtSystems
        let height: CGFloat = systems.isEmpty
            ? adjustedMetrics.systemHeight
            : adjustedMetrics.pageTopPadding + CGFloat(systems.count) * adjustedMetrics.systemHeight
        self.size = CGSize(width: width, height: height)
    }
}
