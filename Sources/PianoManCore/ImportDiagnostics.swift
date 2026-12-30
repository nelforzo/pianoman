import Foundation

/// Summary of what happened during an import (attached to imported `Drill`s).
/// Kept in the core so importers can report quantization losses, hand mapping
/// and pickup detection without the UI re-deriving them.
public struct ImportDiagnostics: Equatable, Sendable {
    public enum Source: String, Sendable {
        case midi = "MIDI"
        case musicXML = "MusicXML"
    }

    public let source: Source
    /// Format details, e.g. "format 1 · 3 tracks · 384 PPQ".
    public let format: String
    /// How streams/parts were mapped to hands, when applicable.
    public let handMapping: String?
    /// Number of input note tones (chord tones counted individually).
    public let inputNotes: Int
    /// Number of pitch instances present in the imported drills.
    public let outputNotes: Int
    /// Input notes that did not survive import (collisions, ignored voices, …).
    public let droppedNotes: Int
    /// Length of the first (pickup) measure in beats, 0 when there is none.
    public let pickupBeats: Double
    /// MIDI quantization grid in quarter-note beats, if applicable.
    public let gridBeats: Double?
    public let measureCount: Int
    public let warnings: [String]

    public init(
        source: Source,
        format: String,
        handMapping: String? = nil,
        inputNotes: Int,
        outputNotes: Int,
        droppedNotes: Int? = nil,
        pickupBeats: Double = 0,
        gridBeats: Double? = nil,
        measureCount: Int = 0,
        warnings: [String] = []
    ) {
        self.source = source
        self.format = format
        self.handMapping = handMapping
        self.inputNotes = inputNotes
        self.outputNotes = outputNotes
        self.droppedNotes = droppedNotes ?? max(0, inputNotes - outputNotes)
        self.pickupBeats = pickupBeats
        self.gridBeats = gridBeats
        self.measureCount = measureCount
        self.warnings = warnings
    }

    public var gridLabel: String? {
        guard let gridBeats else { return nil }
        return Self.label(forGrid: gridBeats)
    }

    private static func label(forGrid grid: Double) -> String {
        switch grid {
        case 0.5: "1/8"
        case 0.25: "1/16"
        case 0.125: "1/32"
        case 0.0625: "1/64"
        default: String(format: "%.3g beat", grid)
        }
    }

    private static func label(forPickup beats: Double) -> String {
        let trimmed = String(format: "%.3g", beats)
        return "pickup \(trimmed) beat\(abs(beats - 1) < 1e-9 ? "" : "s")"
    }

    /// One-line summary shown under the drill title.
    public var summary: String {
        var parts: [String] = ["\(source.rawValue) · \(format)"]
        if let handMapping, !handMapping.isEmpty {
            parts.append(handMapping)
        }
        if inputNotes == outputNotes {
            parts.append("\(inputNotes) notes")
        } else {
            parts.append("\(outputNotes)/\(inputNotes) notes")
        }
        if pickupBeats > 0 {
            parts.append(Self.label(forPickup: pickupBeats))
        }
        if let gridLabel {
            parts.append("grid \(gridLabel)")
        }
        if measureCount > 0 {
            parts.append("\(measureCount) measures")
        }
        if !warnings.isEmpty {
            parts.append("⚠ " + warnings.joined(separator: "; "))
        }
        return parts.joined(separator: " · ")
    }
}
