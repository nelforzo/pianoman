import Foundation

/// How MIDI notes are divided between the two hands.
public enum MIDIHandSplit: Hashable, Sendable {
    /// Use separate tracks/channels when present (lower → left, higher → right),
    /// otherwise split at middle C (60).
    case automatic
    /// Split every note by pitch: `>= pitch` is right hand, `< pitch` is left.
    case pitch(Int)
}

/// How the start of the piece is aligned to the first barline.
public enum MIDIPickup: Hashable, Sendable {
    /// Detect a likely pickup/anacrusis (default).
    case automatic
    /// Always start measure 1 at the first note.
    case none
    /// Use a fixed pickup length in quarter-note beats (e.g. 0.5 = eighth).
    case beats(Double)
}

public struct MIDIImportOptions: Equatable, Sendable {
    public var handSplit: MIDIHandSplit
    /// Quantization grid in quarter-note beats (default = sixteenth note).
    public var grid: Double
    /// Pickup/anacrusis handling (default = automatic detection).
    public var pickup: MIDIPickup
    /// When true, start from `grid` (normally 1/16) and refine to 1/32 or
    /// 1/64 only when the source has off-grid ornaments/short notes that would
    /// otherwise be collapsed into chords.
    public var autoGrid: Bool

    public init(
        handSplit: MIDIHandSplit = .automatic,
        grid: Double = 0.25,
        pickup: MIDIPickup = .automatic,
        autoGrid: Bool = false
    ) {
        self.handSplit = handSplit
        self.grid = max(grid, 0.0625)
        self.pickup = pickup
        self.autoGrid = autoGrid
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
            let label: String
            var meanPitch: Double {
                guard !notes.isEmpty else { return 60 }
                return Double(notes.reduce(0) { $0 + $1.pitch }) / Double(notes.count)
            }
        }

        var streams: [Stream] = []
        for (trackIndex, notes) in file.tracks.enumerated() {
            let trackName = trackIndex < file.trackNames.count ? file.trackNames[trackIndex] : ""
            let grouped = Dictionary(grouping: notes, by: \.channel)
            for (channel, channelNotes) in grouped.sorted(by: { $0.key < $1.key }) where !channelNotes.isEmpty {
                let beatNotes = channelNotes.map {
                    BeatNote(
                        pitch: $0.pitch,
                        start: Double($0.startTick) / ppq,
                        end: Double($0.endTick) / ppq
                    )
                }
                let label = trackName.isEmpty
                    ? "track \(trackIndex + 1) ch \(channel + 1)"
                    : trackName
                streams.append(Stream(notes: beatNotes, name: trackName, label: label))
            }
        }

        guard !streams.isEmpty else { throw MIDIImportError.noNotes }

        // Trim leading silence once for the whole piece so both hands keep
        // their true relative timing (e.g. a left hand entering half a beat
        // after a right-hand pickup must not be shifted to beat 0).
        let rawMinStart = streams.flatMap(\.notes).map(\.start).min() ?? 0
        let grid = options.autoGrid
            ? automaticGrid(streams: streams.map(\.notes), startingAt: options.grid)
            : options.grid
        var resolvedOptions = options
        resolvedOptions.grid = grid
        let origin = (rawMinStart / grid).rounded() * grid
        let pickupBeats = resolvePickup(
            options.pickup,
            streams: streams.map(\.notes),
            origin: origin,
            grid: grid,
            measureLength: timeSignature.beatsPerMeasure
        )

        var rightNotes: [BeatNote] = []
        var leftNotes: [BeatNote] = []
        var handMapping: [String] = []

        switch options.handSplit {
        case .pitch(let splitPitch):
            splitByPitch(streams.flatMap(\.notes), threshold: splitPitch, right: &rightNotes, left: &leftNotes)
            handMapping = ["pitch split at \(Pitch.fromMIDI(splitPitch).displayName)"]

        case .automatic:
            if streams.count == 1 {
                splitByPitch(streams[0].notes, threshold: 60, right: &rightNotes, left: &leftNotes)
                handMapping = ["1 stream · pitch split at C4"]
            } else {
                var remaining: [Stream] = []
                for stream in streams {
                    let name = stream.name.lowercased()
                    if name.contains("left") || name.contains("bass") || name.contains("lh") || name.contains("lower") {
                        leftNotes.append(contentsOf: stream.notes)
                        handMapping.append("\(stream.label)→L")
                    } else if name.contains("right") || name.contains("treble") || name.contains("rh") || name.contains("upper") {
                        rightNotes.append(contentsOf: stream.notes)
                        handMapping.append("\(stream.label)→R")
                    } else {
                        remaining.append(stream)
                    }
                }

                if remaining.count == 1 && (rightNotes.isEmpty || leftNotes.isEmpty) {
                    // No confident side information: split this stream by pitch.
                    let stream = remaining[0]
                    splitByPitch(stream.notes, threshold: 60, right: &rightNotes, left: &leftNotes)
                    handMapping.append("\(stream.label)→split at C4")
                } else if !remaining.isEmpty {
                    let sorted = remaining.sorted { $0.meanPitch < $1.meanPitch }
                    let lowerCount = sorted.count / 2
                    for (index, stream) in sorted.enumerated() {
                        if index < lowerCount {
                            leftNotes.append(contentsOf: stream.notes)
                            handMapping.append("\(stream.label)→L")
                        } else if index >= sorted.count - lowerCount {
                            rightNotes.append(contentsOf: stream.notes)
                            handMapping.append("\(stream.label)→R")
                        } else if stream.meanPitch >= 60 {
                            rightNotes.append(contentsOf: stream.notes)
                            handMapping.append("\(stream.label)→R")
                        } else {
                            leftNotes.append(contentsOf: stream.notes)
                            handMapping.append("\(stream.label)→L")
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
                    handMapping = ["pitch split at C4"]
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
            pickupBeats: pickupBeats,
            baseTitle: baseTitle,
            idPrefix: idPrefix,
            detail: "MIDI import\(tempoText)",
            keySignatureFifths: keySignatureFifths,
            timeSignature: timeSignature,
            defaultBPM: file.tempoBPM,
            options: resolvedOptions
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
            pickupBeats: pickupBeats,
            baseTitle: baseTitle,
            idPrefix: idPrefix,
            detail: "MIDI import\(tempoText)",
            keySignatureFifths: keySignatureFifths,
            timeSignature: timeSignature,
            defaultBPM: file.tempoBPM,
            options: resolvedOptions
        ) {
            drills.append(drill)
        }

        guard !drills.isEmpty else { throw MIDIImportError.noNotes }

        let inputNotes = file.notes.count
        let outputNotes = drills.reduce(0) { total, drill in
            total + drill.notes.reduce(0) { sum, note in
                sum + (note.note.isRest ? 0 : note.note.pitches.count)
            }
        }
        let droppedNotes = max(0, inputNotes - outputNotes)
        var warnings: [String] = []
        if droppedNotes > 0 {
            let suggestion = grid > 0.0625 + 1e-9 ? " — try a finer MIDI grid (1/32 or 1/64)" : ""
            warnings.append("\(droppedNotes) note\(droppedNotes == 1 ? "" : "s") lost in quantization\(suggestion)")
        }
        let diagnostics = ImportDiagnostics(
            source: .midi,
            format: "format \(file.format) · \(file.tracks.count) tracks · \(file.ticksPerQuarterNote) PPQ",
            handMapping: handMapping.joined(separator: ", "),
            inputNotes: inputNotes,
            outputNotes: outputNotes,
            droppedNotes: droppedNotes,
            pickupBeats: pickupBeats,
            gridBeats: grid,
            measureCount: drills.first?.measureCount ?? 0,
            warnings: warnings
        )
        return drills.map { $0.withDiagnostics(diagnostics) }
    }

    // MARK: - Helpers

    /// Chooses the coarsest grid (from 1/16 down to 1/64) that avoids
    /// same-pitch collisions and keeps almost all onsets on-grid. Simple or
    /// slightly human-jittered MIDI stays at the requested grid; ornament-heavy
    /// notation MIDI (like the Chopin file) refines to 1/64.
    private static func automaticGrid(streams: [[BeatNote]], startingAt base: Double) -> Double {
        let notes = streams.flatMap { $0 }
        guard let minStart = notes.map(\.start).min(), !notes.isEmpty else { return base }
        let candidates = [0.25, 0.125, 0.0625].filter { $0 <= base + 1e-9 }.sorted(by: >)
        let resolvedCandidates = candidates.isEmpty ? [base] : candidates

        var fallback = resolvedCandidates.last ?? base
        for grid in resolvedCandidates {
            var collisionKeys: Set<String> = []
            var collisions = 0
            var offGrid = 0
            for note in notes {
                let relative = note.start - minStart
                let slots = relative / grid
                let rounded = slots.rounded()
                let residual = abs(slots - rounded)
                if residual > 0.2 { offGrid += 1 }
                let key = "\(Int(rounded))#\(note.pitch)"
                if !collisionKeys.insert(key).inserted {
                    collisions += 1
                }
            }
            let offFraction = Double(offGrid) / Double(notes.count)
            if collisions == 0 && offFraction <= 0.01 {
                return grid
            }
            fallback = grid
        }
        return fallback
    }

    private struct BeatNote {
        let pitch: Int
        let start: Double
        let end: Double
    }

    /// Resolves the pickup/anacrusis length in quarter-note beats.
    private static func resolvePickup(
        _ mode: MIDIPickup,
        streams: [[BeatNote]],
        origin: Double,
        grid: Double,
        measureLength: Double
    ) -> Double {
        switch mode {
        case .none:
            return 0
        case .beats(let beats):
            guard beats > 1e-9, beats < measureLength - 1e-6 else { return 0 }
            return beats
        case .automatic:
            let allStreams = streams
            // Collect (quantized relative start, pitch, stream index).
            struct Event {
                let start: Double
                let pitch: Int
                let stream: Int
            }
            var events: [Event] = []
            for (streamIndex, notes) in allStreams.enumerated() {
                for note in notes {
                    let relative = max(0, note.start - origin)
                    let quantized = (relative / grid).rounded() * grid
                    events.append(Event(start: quantized, pitch: note.pitch, stream: streamIndex))
                }
            }
            guard !events.isEmpty else { return 0 }

            // A pickup is normally at most half a measure and, in practice,
            // not longer than 1.5 beats. Requiring a structural downbeat (bass
            // entry or a second stream joining) keeps ordinary late entries
            // such as a left hand starting on beat 3 from being misread.
            let maxPickup = min(measureLength / 2, 1.5)
            let epsilon = grid / 4
            let candidateStarts = Array(Set(events.map(\.start)))
                .filter { $0 > epsilon && $0 <= maxPickup + epsilon }
                .sorted()

            for candidate in candidateStarts {
                let before = events.filter { $0.start < candidate - epsilon }
                let atCandidate = events.filter { abs($0.start - candidate) <= epsilon }
                guard !before.isEmpty, !atCandidate.isEmpty else { continue }

                let beforeMinPitch = before.map(\.pitch).min() ?? 60
                let candidateMinPitch = atCandidate.map(\.pitch).min() ?? 60
                let bassDrop = candidateMinPitch <= 55 && beforeMinPitch - candidateMinPitch >= 7
                let streamsBefore = Set(before.map(\.stream)).count
                let streamsAt = Set(atCandidate.map(\.stream)).count
                let pitchesBefore = Set(before.map(\.pitch)).count
                let multiStreamEntry = streamsBefore == 1 && streamsAt >= 2 && pitchesBefore <= 1

                if bassDrop || multiStreamEntry {
                    return candidate
                }
            }
            return 0
        }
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
        pickupBeats: Double,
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

        // Build measures. A pickup shortens only measure 0; every following
        // measure starts on the true downbeat and has full length.
        let measureLength = timeSignature.beatsPerMeasure
        let maxEnd = selected.map(\.end).max() ?? 0
        func bounds(for measureIndex: Int) -> (start: Double, end: Double) {
            if pickupBeats > 0 {
                if measureIndex == 0 {
                    return (0, pickupBeats)
                }
                let start = pickupBeats + Double(measureIndex - 1) * measureLength
                return (start, start + measureLength)
            }
            let start = Double(measureIndex) * measureLength
            return (start, start + measureLength)
        }
        let measureCount: Int
        if pickupBeats > 0 {
            let remaining = max(0, maxEnd - pickupBeats)
            measureCount = max(1, 1 + Int(ceil((remaining - 1e-9) / measureLength)))
        } else {
            measureCount = max(1, Int(ceil((maxEnd - 1e-9) / measureLength)))
        }
        var measures: [[ScoreNote]] = []

        for measureIndex in 0..<measureCount {
            let (measureStart, measureEnd) = bounds(for: measureIndex)
            let currentMeasureLength = measureEnd - measureStart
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
                    : currentMeasureLength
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

            if current < currentMeasureLength - 1e-6 {
                appendRests(&notes, beats: currentMeasureLength - current)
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
            defaultBPM: defaultBPM,
            pickupBeats: pickupBeats
        )
    }

    /// Chooses the representable note value closest to `desired` that is no
    /// longer than `maxBeats`.
    private static func bestNoteValue(
        desired: Double,
        maxBeats: Double
    ) -> (value: NoteValue, dots: Int)? {
        guard maxBeats >= NoteValue.sixtyFourth.beats - 1e-6 else { return nil }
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
