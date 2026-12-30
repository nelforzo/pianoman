import CoreGraphics
import Foundation

extension Drill {
    /// Returns a copy with extra full-measure rests appended up to `count`
    /// measures. Existing note indices are preserved because only rests are
    /// appended after the last existing note.
    public func paddedMeasures(to count: Int) -> Drill {
        guard measureCount < count else { return self }
        var copiedMeasures: [[ScoreNote]] = notesByMeasure.map { measure in
            measure.map {
                ScoreNote(
                    pitches: $0.note.pitches,
                    value: $0.note.value,
                    dots: $0.note.dots,
                    durationBeats: $0.note.durationBeats
                )
            }
        }
        let restPieces = ScoreNote.decompose(beats: timeSignature.beatsPerMeasure)
        let restMeasure = restPieces.map { ScoreNote.rest($0.value, dots: $0.dots) }
        for _ in measureCount..<count {
            copiedMeasures.append(restMeasure)
        }
        return Drill(
            id: id,
            title: title,
            detail: detail,
            clef: clef,
            keySignatureFifths: keySignatureFifths,
            timeSignature: timeSignature,
            measures: copiedMeasures,
            pieceID: pieceID,
            hand: hand,
            defaultBPM: defaultBPM,
            pickupBeats: pickupBeats,
            importDiagnostics: importDiagnostics
        )
    }
}

/// Layout for a piano grand staff: the right-hand (treble) and left-hand (bass)
/// drills are laid out side by side on the same systems, with the two staves
/// vertically paired per system (brace and connecting barlines are drawn by
/// the renderer). Uses two `NotationLayout`s — one per staff — with shared
/// horizontal measure positions so notes line up in time.
public struct GrandStaffLayout: Sendable {
    public struct SystemGeometry: Sendable {
        public let index: Int
        public let rightStaffTop: CGFloat
        public let rightStaffBottom: CGFloat
        public let leftStaffTop: CGFloat
        public let leftStaffBottom: CGFloat
        public let measureBarlines: [(x: CGFloat, isFinal: Bool)]

        public init(
            index: Int,
            rightStaffTop: CGFloat,
            rightStaffBottom: CGFloat,
            leftStaffTop: CGFloat,
            leftStaffBottom: CGFloat,
            measureBarlines: [(x: CGFloat, isFinal: Bool)]
        ) {
            self.index = index
            self.rightStaffTop = rightStaffTop
            self.rightStaffBottom = rightStaffBottom
            self.leftStaffTop = leftStaffTop
            self.leftStaffBottom = leftStaffBottom
            self.measureBarlines = measureBarlines
        }
    }

    public let rightDrill: Drill
    public let leftDrill: Drill
    public let rightLayout: NotationLayout
    public let leftLayout: NotationLayout
    public let rightSystemOffsets: [CGFloat]
    public let leftSystemOffsets: [CGFloat]
    public let systems: [SystemGeometry]
    public let pageWidth: CGFloat
    public let size: CGSize
    public let braceX: CGFloat

    /// Width needed to lay both staves out on one continuous horizontal line.
    public static func singleLineWidth(
        rightDrill: Drill,
        leftDrill: Drill,
        metrics: NotationMetrics = NotationMetrics()
    ) -> CGFloat {
        let measures = max(rightDrill.measureCount, leftDrill.measureCount, 1)
        let keySigWidth = max(
            metrics.keySignatureWidth(fifths: rightDrill.keySignatureFifths),
            metrics.keySignatureWidth(fifths: leftDrill.keySignatureFifths)
        )
        let timeSigWidth = max(
            metrics.timeSignatureWidth(for: rightDrill.timeSignature),
            metrics.timeSignatureWidth(for: leftDrill.timeSignature)
        )
        let spacings = NotationLayout.measureSpacings(
            for: [rightDrill, leftDrill],
            measureCount: measures,
            metrics: metrics
        )
        let measureWidth: CGFloat = spacings.reduce(0) { total, spacing in
            total + metrics.measureLeadingPadding
                + spacing.contentWidth + metrics.measureTrailingPadding
        }
        return metrics.leadingMargin + metrics.trailingMargin
            + metrics.clefWidth + keySigWidth + timeSigWidth
            + measureWidth + 1
    }

    public init(
        rightDrill: Drill,
        leftDrill: Drill,
        pageWidth: CGFloat,
        metrics: NotationMetrics = NotationMetrics()
    ) {
        self.rightDrill = rightDrill
        self.leftDrill = leftDrill

        let targetMeasures = max(rightDrill.measureCount, leftDrill.measureCount)
        let rightPadded = rightDrill.paddedMeasures(to: targetMeasures)
        let leftPadded = leftDrill.paddedMeasures(to: targetMeasures)
        let sharedSpacings = NotationLayout.measureSpacings(
            for: [rightPadded, leftPadded],
            measureCount: targetMeasures,
            metrics: metrics
        )
        let rightLayout = NotationLayout(
            drill: rightPadded,
            pageWidth: pageWidth,
            metrics: metrics,
            measureSpacings: sharedSpacings
        )
        let leftLayout = NotationLayout(
            drill: leftPadded,
            pageWidth: pageWidth,
            metrics: metrics,
            measureSpacings: sharedSpacings
        )
        self.rightLayout = rightLayout
        self.leftLayout = leftLayout
        self.pageWidth = rightLayout.pageWidth

        let systemCount = min(rightLayout.systems.count, leftLayout.systems.count)
        let firstRightStaffTop: CGFloat = max(24, rightLayout.metrics.systemTopPadding - 4)
        let gapBetweenStaves: CGFloat = 50
        let systemBreathingRoom: CGFloat = 32
        let bottomMargin: CGFloat = max(18, leftLayout.metrics.systemBottomPadding - 24)
        let grandSystemHeight = metrics.staffHeight + gapBetweenStaves + metrics.staffHeight + systemBreathingRoom
        self.braceX = 9

        var rOffsets: [CGFloat] = []
        var lOffsets: [CGFloat] = []
        var geometries: [SystemGeometry] = []

        for index in 0..<systemCount {
            let right = rightLayout.systems[index]
            let left = leftLayout.systems[index]
            let targetRightTop = firstRightStaffTop + CGFloat(index) * grandSystemHeight
            let targetLeftTop = targetRightTop + metrics.staffHeight + gapBetweenStaves
            rOffsets.append(targetRightTop - right.staffTop)
            lOffsets.append(targetLeftTop - left.staffTop)

            var barlines: [(x: CGFloat, isFinal: Bool)] = []
            for measure in right.measures {
                barlines.append((
                    x: measure.x + measure.width,
                    isFinal: measure.measureIndex == targetMeasures - 1
                ))
            }
            geometries.append(
                SystemGeometry(
                    index: index,
                    rightStaffTop: targetRightTop,
                    rightStaffBottom: targetRightTop + metrics.staffHeight,
                    leftStaffTop: targetLeftTop,
                    leftStaffBottom: targetLeftTop + metrics.staffHeight,
                    measureBarlines: barlines
                )
            )
        }

        self.rightSystemOffsets = rOffsets
        self.leftSystemOffsets = lOffsets
        self.systems = geometries

        let lastBottom = geometries.last?.leftStaffBottom
            ?? (firstRightStaffTop + 2 * metrics.staffHeight)
        self.size = CGSize(width: rightLayout.size.width, height: lastBottom + bottomMargin)
    }
}
