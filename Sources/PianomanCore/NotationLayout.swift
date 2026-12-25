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

    /// Width needed to lay every measure out on one continuous horizontal line.
    public static func singleLineWidth(
        for drill: Drill,
        metrics: NotationMetrics = NotationMetrics()
    ) -> CGFloat {
        let measures = max(drill.measureCount, 1)
        let beats = max(drill.timeSignature.beatsPerMeasure, 0.25)
        return metrics.leadingMargin + metrics.trailingMargin
            + metrics.clefWidth + metrics.timeSignatureWidth
            + CGFloat(measures) * metrics.measureWidth(beats: beats) + 1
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

    public init(drill: Drill, pageWidth: CGFloat, metrics: NotationMetrics = NotationMetrics()) {
        self.drill = drill
        self.metrics = metrics
        let width = max(pageWidth, metrics.leadingMargin + metrics.trailingMargin + metrics.clefWidth + metrics.timeSignatureWidth + 60)
        self.pageWidth = width

        let beatsPerMeasure = drill.timeSignature.beatsPerMeasure
        let measureWidth = metrics.measureWidth(beats: beatsPerMeasure)
        let measuresAreaWidth = width - metrics.leadingMargin - metrics.trailingMargin
            - metrics.clefWidth - metrics.timeSignatureWidth
        let measuresPerSystem = max(1, Int(floor((measuresAreaWidth + 0.001) / measureWidth)))

        // Greedy line breaking.
        var systemMeasureRanges: [Range<Int>] = []
        var start = 0
        while start < drill.measureCount {
            let end = min(start + measuresPerSystem, drill.measureCount)
            systemMeasureRanges.append(start..<end)
            start = end
        }

        let measuresStartX = metrics.leadingMargin + metrics.clefWidth + metrics.timeSignatureWidth
        let halfStep = metrics.lineSpacing / 2
        let bottomLineIndex = drill.clef.bottomLineDiatonicIndex

        var builtSystems: [SystemLayout] = []
        var builtNoteLayouts: [NoteLayout] = []
        var noteLayoutByIndex: [Int: NoteLayout] = [:]

        for (systemIndex, range) in systemMeasureRanges.enumerated() {
            let systemY = metrics.pageTopPadding + CGFloat(systemIndex) * metrics.systemHeight
            let staffTop = systemY + metrics.systemTopPadding
            let staffBottom = staffTop + metrics.staffHeight
            var cursorX = measuresStartX
            var builtMeasures: [MeasureLayout] = []

            for measureIndex in range {
                let measureX = cursorX
                let contentWidth = metrics.measureContentWidth(beats: beatsPerMeasure)
                let contentStartX = measureX + metrics.measureLeadingPadding
                var builtNotes: [NoteLayout] = []
                var seenAccidentals: Set<String> = []

                for drillNote in drill.notesByMeasure[measureIndex] {
                    let beats = drillNote.note.beats
                    let centerBeat = drillNote.beatInMeasure + beats / 2
                    let centerX = contentStartX + CGFloat(centerBeat) * metrics.beatWidth

                    var heads: [NoteHead] = []
                    var deltas: [Int] = []

                    for pitch in drillNote.note.pitches {
                        let delta = pitch.diatonicIndex - bottomLineIndex
                        deltas.append(delta)
                        let centerY = staffBottom - CGFloat(delta) * halfStep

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
                        if requiresAccidental {
                            seenAccidentals.insert(accidentalKey)
                        }

                        heads.append(
                            NoteHead(
                                pitch: pitch,
                                center: CGPoint(x: centerX, y: centerY),
                                ledgerYs: ledgerYs,
                                requiresAccidental: requiresAccidental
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
                    clefX: metrics.leadingMargin + metrics.clefWidth / 2,
                    timeSignatureX: metrics.leadingMargin + metrics.clefWidth + metrics.timeSignatureWidth / 2,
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
            ? metrics.systemHeight
            : metrics.pageTopPadding + CGFloat(systems.count) * metrics.systemHeight
        self.size = CGSize(width: width, height: height)
    }
}
