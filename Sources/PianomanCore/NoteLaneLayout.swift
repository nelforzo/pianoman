import CoreGraphics
import Foundation

/// Geometry for the piano-roll ("note lane") view of a drill: time runs left
/// to right, pitch runs top to bottom, and each playable note becomes a bar.
public struct NoteLaneLayout: Sendable {
    public struct NoteBar: Sendable {
        public let noteIndex: Int
        public let note: DrillNote
        public let rect: CGRect
        public let centerY: CGFloat
    }

    public let drill: Drill
    public let pageWidth: CGFloat
    public let size: CGSize
    public let leftMargin: CGFloat
    public let rightMargin: CGFloat
    public let topMargin: CGFloat
    public let bottomMargin: CGFloat
    public let measureCount: Int
    public let measureStartBeats: [Double]
    public let totalBeats: Double
    public let lowestMidi: Int
    public let highestMidi: Int
    public let rowHeight: CGFloat
    public let bars: [NoteBar]

    public init(drill: Drill, pageWidth: CGFloat) {
        self.drill = drill
        let width = max(pageWidth, 300)
        self.pageWidth = width
        self.leftMargin = 36
        self.rightMargin = 14
        self.topMargin = 28
        self.bottomMargin = 16

        var maxEnd = drill.totalBeats > 0 ? drill.totalBeats : max(drill.timeSignature.beatsPerMeasure, 0.25)
        var lowest: Int?
        var highest: Int?
        for note in drill.notes {
            guard let midi = note.note.pitch?.midi else { continue }
            maxEnd = max(maxEnd, note.globalBeat + note.note.beats)
            lowest = min(lowest ?? midi, midi)
            highest = max(highest ?? midi, midi)
        }

        let measures = max(drill.measureCount, 1)
        self.measureCount = measures
        let starts = (0..<measures).map { drill.measureStartBeat($0) }
        self.measureStartBeats = starts
        self.totalBeats = max(maxEnd, drill.totalBeats, drill.timeSignature.beatsPerMeasure)

        let low = (lowest ?? 48) - 1
        let high = (highest ?? 72) + 1
        self.lowestMidi = low
        self.highestMidi = high

        let rows = max(high - low + 1, 1)
        let preferredRowHeight: CGFloat = 12
        let rowHeight: CGFloat = rows <= 14
            ? preferredRowHeight
            : max(5, min(preferredRowHeight, 240 / CGFloat(rows)))
        self.rowHeight = rowHeight

        let contentHeight = max(CGFloat(rows) * rowHeight, 96)
        self.size = CGSize(width: width, height: topMargin + contentHeight + bottomMargin)

        let drawWidth = max(width - leftMargin - rightMargin, 1)
        var builtBars: [NoteBar] = []
        for note in drill.notes {
            guard let midi = note.note.pitch?.midi else { continue }
            let x = leftMargin + CGFloat(note.globalBeat / totalBeats) * drawWidth
            let barWidth = max(3, CGFloat(note.note.beats / totalBeats) * drawWidth)
            let centerY = topMargin + (CGFloat(high - midi) + 0.5) * rowHeight
            let barHeight = max(3, rowHeight - 2)
            let rect = CGRect(x: x, y: centerY - barHeight / 2, width: barWidth, height: barHeight)
            builtBars.append(NoteBar(noteIndex: note.index, note: note, rect: rect, centerY: centerY))
        }
        self.bars = builtBars
    }

    /// Preferred single-line width for a note-lane strip (enough room per beat
    /// to be readable; the view scrolls horizontally when wider than available).
    public static func preferredWidth(for drill: Drill, beatWidth: CGFloat = 40) -> CGFloat {
        let totalBeats = max(drill.totalBeats, drill.timeSignature.beatsPerMeasure, 0.25)
        return 36 + 14 + CGFloat(totalBeats) * beatWidth + 1
    }

    public func x(forBeat beat: Double) -> CGFloat {
        let drawWidth = max(pageWidth - leftMargin - rightMargin, 1)
        return leftMargin + CGFloat(beat / totalBeats) * drawWidth
    }

    public func centerY(forMidi midi: Int) -> CGFloat {
        topMargin + (CGFloat(highestMidi - midi) + 0.5) * rowHeight
    }
}
