import Foundation

/// How MIDI notes are divided between the two hands.
public enum MIDIHandSplit: Hashable, Sendable {
    /// Use separate tracks/channels when present (lower → left, higher → right),
    /// otherwise split at middle C (60).
    case automatic
    /// Split every note by pitch: `>= pitch` is right hand, `< pitch` is left.
    case pitch(Int)
}

public struct MIDIImportOptions: Equatable, Sendable {
    public var handSplit: MIDIHandSplit
    /// Quantization grid in quarter-note beats (default = sixteenth note).
    public var grid: Double

    public init(handSplit: MIDIHandSplit = .automatic, grid: Double = 0.25) {
        self.handSplit = handSplit
        self.grid = max(grid, 0.0625)
    }
}

/// Converts Standard MIDI Files into single-staff `Drill`s:
///
/// - Tracks/channels are split into a Right hand (treble) and Left hand (bass)
///   drill; when a file has one stream only (or `handSplit` is `.pitch`),
///   notes are split at the given pitch (default middle C = 60).
/// - Onsets and durations are quantized to `options.grid` beats; leading
///   silence is trimmed; overlaps are reduced to a monophonic line (highest
///   note at each onset for the right hand, lowest for the left).
/// - Measures are filled with rests and padded to the time signature (from the
///   MIDI time-signature meta event, default 4/4). Pitch spelling uses sharps.
/// - Drills are titled from the file name with a hand suffix and get stable
///   ids `import-midi-<name>-right` / `-left`.
public enum MIDIImporter {
    public static func importFile(at url: URL, options: MIDIImportOptions = MIDIImportOptions()) throws -> [Drill] {
        guard let data = try? Data(contentsOf: url) else {
            throw MIDIImportError.unreadableFile(url.lastPathComponent)
        }
        let baseName = url.deletingPathExtension().lastPathComponent
        return try importData(data, fileName: baseName, options: options)
    }

    public static func importData(
        _ data: Data,
        fileName: String = "Imported",
        options: MIDIImportOptions = MIDIImportOptions()
    ) throws -> [Drill] {
        let file = try MIDIFileParser.parse(data: data)
        let ppq = Double(file.ticksPerQuarterNote)
        let baseName = (fileName as NSString).deletingPathExtension
        let baseTitle = displayTitle(from: baseName)
        let idPrefix = "import-midi-\(slug(baseName))"
        let timeSignature = file.timeSignature ?? .common
        let keySignatureFifths = file.keySignatureFifths ?? 0

        struct Stream {
            let notes: [BeatNote]
            let name: String
            var meanPitch: Double {
                guard !notes.isEmpty else { return 60 }
                return Double(notes.reduce(0) { $0 + $1.pitch }) / Double(notes.count)
            }
        }

        var streams: [Stream] = []
        for (trackIndex, notes) in file.tracks.enumerated() {
            let trackName = trackIndex < file.trackNames.count ? file.trackNames[trackIndex] : ""
            let grouped = Dictionary(grouping: notes, by: \.channel)
            for (_, channelNotes) in grouped.sorted(by: { $0.key < $1.key }) where !channelNotes.isEmpty {
                let beatNotes = channelNotes.map {
                    BeatNote(
                        pitch: $0.pitch,
                        start: Double($0.startTick) / ppq,
                        end: Double($0.endTick) / ppq
                    )
                }
                streams.append(Stream(notes: beatNotes, name: trackName))
            }
        }

        guard !streams.isEmpty else { throw MIDIImportError.noNotes }

        // Trim leading silence once for the whole piece so both hands keep
        // their true relative timing (e.g. a left hand entering half a beat
        // after a right-hand pickup must not be shifted to beat 0).
        let grid = options.grid
        let rawMinStart = streams.flatMap(\.notes).map(\.start).min() ?? 0
        let origin = (rawMinStart / grid).rounded() * grid

        var rightNotes: [BeatNote] = []
        var leftNotes: [BeatNote] = []

        switch options.handSplit {
        case .pitch(let splitPitch):
            splitByPitch(streams.flatMap(\.notes), threshold: splitPitch, right: &rightNotes, left: &leftNotes)

        case .automatic:
            if streams.count == 1 {
                splitByPitch(streams[0].notes, threshold: 60, right: &rightNotes, left: &leftNotes)
            } else {
                var remaining: [Stream] = []
                for stream in streams {
                    let name = stream.name.lowercased()
                    if name.contains("left") || name.contains("bass") || name.contains("lh") || name.contains("lower") {
                        leftNotes.append(contentsOf: stream.notes)
                    } else if name.contains("right") || name.contains("treble") || name.contains("rh") || name.contains("upper") {
                        rightNotes.append(contentsOf: stream.notes)
                    } else {
                        remaining.append(stream)
                    }
                }

                if remaining.count == 1 && (rightNotes.isEmpty || leftNotes.isEmpty) {
                    // No confident side information: split this stream by pitch.
                    splitByPitch(remaining[0].notes, threshold: 60, right: &rightNotes, left: &leftNotes)
                } else if !remaining.isEmpty {
                    let sorted = remaining.sorted { $0.meanPitch < $1.meanPitch }
                    let lowerCount = sorted.count / 2
                    for (index, stream) in sorted.enumerated() {
                        if index < lowerCount {
                            leftNotes.append(contentsOf: stream.notes)
                        } else if index >= sorted.count - lowerCount {
                            rightNotes.append(contentsOf: stream.notes)
                        } else if stream.meanPitch >= 60 {
                            rightNotes.append(contentsOf: stream.notes)
                        } else {
                            leftNotes.append(contentsOf: stream.notes)
                        }
                    }
                }

                // Fall back to a pitch split if one side stayed empty while the
                // other has notes (e.g. two equal-pitch streams).
                if rightNotes.isEmpty || leftNotes.isEmpty {
                    let all = streams.flatMap(\.notes)
                    rightNotes = []
                    leftNotes = []
                    splitByPitch(all, threshold: 60, right: &rightNotes, left: &leftNotes)
                }
            }
        }

        var drills: [Drill] = []
        let tempoText = file.tempoBPM.map { String(format: " · ♩ = %.0f", $0) } ?? ""

        if let drill = makeDrill(
            notes: rightNotes,
            handTitle: "Right hand",
            handKey: "right",
            hand: .right,
            clef: .treble,
            origin: origin,
            baseTitle: baseTitle,
            idPrefix: idPrefix,
            detail: "MIDI import\(tempoText)",
            keySignatureFifths: keySignatureFifths,
            timeSignature: timeSignature,
            defaultBPM: file.tempoBPM,
            options: options
        ) {
            drills.append(drill)
        }

        if let drill = makeDrill(
            notes: leftNotes,
            handTitle: "Left hand",
            handKey: "left",
            hand: .left,
            clef: .bass,
            origin: origin,
            baseTitle: baseTitle,
            idPrefix: idPrefix,
            detail: "MIDI import\(tempoText)",
            keySignatureFifths: keySignatureFifths,
            timeSignature: timeSignature,
            defaultBPM: file.tempoBPM,
            options: options
        ) {
            drills.append(drill)
        }

        guard !drills.isEmpty else { throw MIDIImportError.noNotes }
        return drills
    }

    // MARK: - Helpers

    private struct BeatNote {
        let pitch: Int
        let start: Double
        let end: Double
    }

    private static func splitByPitch(
        _ notes: [BeatNote],
        threshold: Int,
        right: inout [BeatNote],
        left: inout [BeatNote]
    ) {
        for note in notes {
            if note.pitch >= threshold {
                right.append(note)
            } else {
                left.append(note)
            }
        }
    }

    private static func makeDrill(
        notes input: [BeatNote],
        handTitle: String,
        handKey: String,
        hand: DrillHand,
        clef: Clef,
        origin: Double,
        baseTitle: String,
        idPrefix: String,
        detail: String,
        keySignatureFifths: Int,
        timeSignature: TimeSignature,
        defaultBPM: Double?,
        options: MIDIImportOptions
    ) -> Drill? {
        guard !input.isEmpty else { return nil }

        let grid = options.grid
        var quantized = input.map { note in
            let start = max(0, ((note.start - origin) / grid).rounded() * grid)
            var end = ((note.end - origin) / grid).rounded() * grid
            if end <= start + 1e-9 {
                end = start + grid
            }
            return BeatNote(pitch: note.pitch, start: start, end: end)
        }

        // Sort by onset and group simultaneous notes into chords so every
        // pitch is preserved (no note is dropped for being part of a chord).
        quantized.sort { a, b in
            if abs(a.start - b.start) > 1e-9 { return a.start < b.start }
            return a.pitch < b.pitch
        }

        struct ChordEvent {
            let start: Double
            var end: Double
            var pitches: [Int]
        }

        var groups: [ChordEvent] = []
        for note in quantized {
            if let last = groups.indices.last, abs(groups[last].start - note.start) < 1e-9 {
                groups[last].pitches.append(note.pitch)
                groups[last].end = max(groups[last].end, note.end)
            } else {
                groups.append(ChordEvent(start: note.start, end: note.end, pitches: [note.pitch]))
            }
        }
        for index in groups.indices {
            if index + 1 < groups.count {
                groups[index].end = min(groups[index].end, groups[index + 1].start)
            }
            groups[index].pitches = Array(Set(groups[index].pitches)).sorted()
        }
        let selected = groups.filter { $0.end > $0.start + 1e-9 }
        guard !selected.isEmpty else { return nil }

        // Build measures.
        let measureLength = timeSignature.beatsPerMeasure
        let maxEnd = selected.map(\.end).max() ?? 0
        let measureCount = max(1, Int(ceil((maxEnd - 1e-9) / measureLength)))
        var measures: [[ScoreNote]] = []

        for measureIndex in 0..<measureCount {
            let measureStart = Double(measureIndex) * measureLength
            let measureEnd = measureStart + measureLength
            let inMeasure = selected.filter {
                $0.start >= measureStart - 1e-9 && $0.start < measureEnd - 1e-9
            }

            var notes: [ScoreNote] = []
            var current = 0.0 // beats relative to measure start

            for (eventIndex, event) in inMeasure.enumerated() {
                let relativeStart = event.start - measureStart
                if relativeStart > current + 1e-6 {
                    appendRests(&notes, beats: relativeStart - current)
                    current = relativeStart
                } else if relativeStart < current - 1e-6 {
                    continue
                }

                let nextStart = eventIndex + 1 < inMeasure.count
                    ? inMeasure[eventIndex + 1].start - measureStart
                    : measureLength
                let maxBeats = max(0, min(event.end - event.start, nextStart - relativeStart))
                let desired = event.end - event.start
                guard let chosen = bestNoteValue(desired: desired, maxBeats: maxBeats) else {
                    continue
                }

                let preferSharps = keySignatureFifths >= 0
                let scoreNote = ScoreNote(
                    pitches: event.pitches.map { Pitch.fromMIDI($0, preferSharps: preferSharps) },
                    value: chosen.value,
                    dots: chosen.dots
                )
                notes.append(scoreNote)
                current = relativeStart + scoreNote.beats
            }

            if current < measureLength - 1e-6 {
                appendRests(&notes, beats: measureLength - current)
            }
            measures.append(notes)
        }

        return Drill(
            id: "\(idPrefix)-\(handKey)",
            title: "\(baseTitle) — \(handTitle)",
            detail: detail,
            clef: clef,
            keySignatureFifths: keySignatureFifths,
            timeSignature: timeSignature,
            measures: measures,
            pieceID: idPrefix,
            hand: hand,
            defaultBPM: defaultBPM
        )
    }

    /// Chooses the representable note value closest to `desired` that is no
    /// longer than `maxBeats`.
    private static func bestNoteValue(
        desired: Double,
        maxBeats: Double
    ) -> (value: NoteValue, dots: Int)? {
        guard maxBeats >= 0.25 - 1e-6 else { return nil }
        var best: (value: NoteValue, dots: Int, beats: Double, difference: Double)?
        for dots in 0...2 {
            for value in NoteValue.allCases {
                let beats = ScoreNote(pitch: nil, value: value, dots: dots).beats
                guard beats <= maxBeats + 1e-6 else { continue }
                let difference = abs(beats - desired)
                if best == nil || difference < best!.difference - 1e-9 {
                    best = (value, dots, beats, difference)
                }
            }
        }
        guard let best else { return nil }
        return (best.value, best.dots)
    }

    private static func appendRests(_ notes: inout [ScoreNote], beats: Double) {
        guard beats > 1e-6 else { return }
        for piece in ScoreNote.decompose(beats: beats) {
            notes.append(ScoreNote.rest(piece.value, dots: piece.dots))
        }
    }

    private static func displayTitle(from name: String) -> String {
        let words = name.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
        let titled = words.map { word -> String in
            guard let first = word.first else { return "" }
            return first.uppercased() + word.dropFirst()
        }
        return titled.isEmpty ? "Imported MIDI" : titled.joined(separator: " ")
    }

    private static func slug(_ text: String) -> String {
        let mapped = text.lowercased().map { character -> Character in
            if character.isLetter || character.isNumber {
                return character
            }
            return "-"
        }
        let collapsed = String(mapped).split(separator: "-").joined(separator: "-")
        if !collapsed.isEmpty { return collapsed }
        // Names made only of punctuation/symbols: use a stable FNV-1a hash so
        // distinct files never share imported piece ids.
        var hash: UInt32 = 2_166_136_261
        for byte in text.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16_777_619
        }
        return "score-" + String(hash, radix: 16)
    }
}
