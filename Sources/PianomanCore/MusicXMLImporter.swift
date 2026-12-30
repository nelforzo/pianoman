import Foundation

public enum MusicXMLImportError: Error, LocalizedError, Equatable {
    case unreadableFile(String)
    case invalidXML
    case unsupportedRoot(String)
    case noParts
    case noNotes
    case unsupportedArchive

    public var errorDescription: String? {
        switch self {
        case .unreadableFile(let name):
            "Could not read \(name)."
        case .invalidXML:
            "That file is not valid MusicXML."
        case .unsupportedRoot(let root):
            "Unsupported MusicXML root element “\(root)”. Only score-partwise files are supported."
        case .noParts:
            "No parts were found in the MusicXML file."
        case .noNotes:
            "No playable notes were found in the MusicXML file."
        case .unsupportedArchive:
            "Could not open the compressed .mxl archive."
        }
    }
}

/// Parses MusicXML (score-partwise, `.musicxml`/`.xml`/`.mxl`) into single-staff
/// `Drill`s:
///
/// - Each part is split by `<staff>`; a two-staff piano part yields a Right
///   hand (treble) and Left hand (bass) drill.
/// - Only the first `<voice>` of each staff is kept.
/// - Chord notes after the first are ignored; grace notes are ignored; tied
///   continuations become rests so timing stays intact (the note is expected
///   once, at the tie start).
/// - Notes are matched to standard/dotted note values; unsupported durations
///   (e.g. triplets) are approximated and gaps/incomplete measures are padded
///   with rests.
public enum MusicXMLImporter {
    // MARK: - Public API

    public static func importFile(at url: URL) throws -> [Drill] {
        let fallback = url.deletingPathExtension().lastPathComponent
        let prefix = slug(fallback)
        let data: Data

        if url.pathExtension.lowercased() == "mxl" {
            data = try extractMXL(at: url)
        } else {
            guard let fileData = try? Data(contentsOf: url) else {
                throw MusicXMLImportError.unreadableFile(url.lastPathComponent)
            }
            data = fileData
        }
        return try parse(data: data, fallbackTitle: fallback, idPrefix: prefix)
    }

    public static func importData(_ data: Data, fileName: String = "Imported") throws -> [Drill] {
        try parse(data: data, fallbackTitle: fileName, idPrefix: slug(fileName))
    }

    // MARK: - Parsing

    private struct RawNote {
        let onset: Double
        let value: NoteValue
        let dots: Int
        /// Exact duration when it differs from the notated value (tuplets).
        let durationBeats: Double?
        let pitches: [Pitch]
        let order: Int
    }

    private static func parse(data: Data, fallbackTitle: String, idPrefix: String) throws -> [Drill] {
        let document: XMLDocument
        do {
            document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        } catch {
            throw MusicXMLImportError.invalidXML
        }
        guard let root = document.rootElement() else {
            throw MusicXMLImportError.invalidXML
        }
        guard localName(root) == "score-partwise" else {
            throw MusicXMLImportError.unsupportedRoot(localName(root))
        }

        let workTitle = child(root, "work").flatMap { child($0, "work-title") }?.trimmedText
        let movementTitle = child(root, "movement-title")?.trimmedText
        let baseTitle = [workTitle, movementTitle]
            .compactMap { $0 }
            .first(where: { !$0.isEmpty }) ?? fallbackTitle

        var partNames: [String: String] = [:]
        if let partList = child(root, "part-list") {
            for scorePart in children(partList, "score-part") {
                let id = scorePart.attribute(forName: "id")?.stringValue ?? ""
                partNames[id] = child(scorePart, "part-name")?.trimmedText ?? ""
            }
        }

        let parts = children(root, "part")
        guard !parts.isEmpty else { throw MusicXMLImportError.noParts }
        let multipleParts = parts.count > 1

        var drills: [Drill] = []
        for part in parts {
            let partID = part.attribute(forName: "id")?.stringValue ?? "P1"
            let partName = partNames[partID] ?? ""
            drills.append(
                contentsOf: try parsePart(
                    part,
                    partID: partID,
                    partName: partName,
                    baseTitle: baseTitle,
                    idPrefix: idPrefix,
                    multipleParts: multipleParts,
                    partCount: parts.count
                )
            )
        }

        guard !drills.isEmpty else { throw MusicXMLImportError.noNotes }
        return drills
    }

    private static func parsePart(
        _ part: XMLElement,
        partID: String,
        partName: String,
        baseTitle: String,
        idPrefix: String,
        multipleParts: Bool,
        partCount: Int
    ) throws -> [Drill] {
        var divisions: Double = 1
        var timeSignature = TimeSignature.common
        var fifths = 0
        var stavesCount = 1
        var clefs: [Int: Clef] = [:]
        var primaryVoice: [Int: String] = [:]
        var staffMeasures: [Int: [[ScoreNote]]] = [:]
        var pickupBeats: Double = 0
        var sourcePitchNotes = 0
        var repeatCount = 0

        for (measureIndex, measure) in children(part, "measure").enumerated() {
            var cursor: Double = 0 // in divisions
            var cursorMax: Double = 0
            var rawByStaff: [Int: [RawNote]] = [:]
            var order = 0

            for element in elementChildren(measure) {
                switch localName(element) {
                case "attributes":
                    if let text = child(element, "divisions")?.trimmedText, let value = Double(text), value > 0 {
                        divisions = value
                    }
                    if let value = child(element, "key")?.firstChildText("fifths"), let intValue = Int(value) {
                        fifths = intValue
                    }
                    if let time = child(element, "time"),
                       let beatsText = child(time, "beats")?.trimmedText,
                       let beatTypeText = child(time, "beat-type")?.trimmedText,
                       let beats = Int(beatsText), let beatType = Int(beatTypeText), beats > 0, beatType > 0 {
                        timeSignature = TimeSignature(beats: beats, beatUnit: beatType)
                    }
                    if let text = child(element, "staves")?.trimmedText, let value = Int(text), value > 0 {
                        stavesCount = max(stavesCount, value)
                    }
                    for clefElement in children(element, "clef") {
                        let number = Int(clefElement.attribute(forName: "number")?.stringValue ?? "1") ?? 1
                        let sign = child(clefElement, "sign")?.trimmedText?.uppercased() ?? "G"
                        clefs[number] = sign == "F" ? .bass : .treble
                    }

                case "backup":
                    if let text = child(element, "duration")?.trimmedText, let value = Double(text) {
                        cursor -= value
                    }

                case "forward":
                    if let text = child(element, "duration")?.trimmedText, let value = Double(text) {
                        cursor += value
                        cursorMax = max(cursorMax, cursor)
                    }

                case "barline":
                    if child(element, "repeat") != nil {
                        repeatCount += 1
                    }

                case "note":
                    let isChord = child(element, "chord") != nil
                    let isGrace = child(element, "grace") != nil
                    let isRest = child(element, "rest") != nil
                    if isGrace { continue }

                    let typeName = child(element, "type")?.trimmedText?.lowercased()
                    var dots = min(children(element, "dot").count, 2)
                    let durationText = child(element, "duration")?.trimmedText ?? ""
                    let durationDivisions = Double(durationText) ?? 0
                    var beats = divisions > 0 ? durationDivisions / divisions : 0

                    // `<duration>` is the timing truth. `<type>`/`<dot>` are the
                    // notation preference; if they disagree (e.g. a triplet
                    // eighth), keep the exact duration as an override so no
                    // following notes are treated as overlapping and dropped.
                    var resolvedValue: NoteValue?
                    if let typeName, let typed = noteValue(fromXMLType: typeName) {
                        resolvedValue = typed
                    } else if beats > 0, let match = ScoreNote.match(beats: beats) {
                        resolvedValue = match.value
                        dots = match.dots
                    } else if beats > 0 {
                        resolvedValue = NoteValue.allCases.min {
                            abs($0.beats - beats) < abs($1.beats - beats)
                        } ?? .quarter
                        dots = 0
                    }
                    guard let value = resolvedValue else { continue }
                    if beats <= 0 {
                        beats = ScoreNote(pitch: nil, value: value, dots: dots).beats
                    }
                    let nominalBeats = ScoreNote(pitch: nil, value: value, dots: dots).beats
                    let durationBeats: Double? = abs(beats - nominalBeats) > 1e-6 ? beats : nil

                    let staff = Int(child(element, "staff")?.trimmedText ?? "1") ?? 1
                    let voice = child(element, "voice")?.trimmedText ?? "1"
                    if primaryVoice[staff] == nil {
                        primaryVoice[staff] = voice
                    }
                    let isPrimaryVoice = primaryVoice[staff] == voice

                    var pitch: Pitch?
                    if !isRest, let pitchElement = child(element, "pitch") {
                        let stepText = child(pitchElement, "step")?.trimmedText?.uppercased() ?? "C"
                        let octave = Int(child(pitchElement, "octave")?.trimmedText ?? "4") ?? 4
                        let alter = Int(child(pitchElement, "alter")?.trimmedText ?? "0") ?? 0
                        let letter: Letter = switch stepText {
                        case "D": .d
                        case "E": .e
                        case "F": .f
                        case "G": .g
                        case "A": .a
                        case "B": .b
                        default: .c
                        }
                        pitch = Pitch(letter, octave, alter: alter)
                    }
                    if pitch != nil { sourcePitchNotes += 1 }

                    // Chord notes share the onset of the preceding note.
                    if isChord {
                        guard isPrimaryVoice, let pitch else { continue }
                        if var list = rawByStaff[staff], let last = list.last {
                            list[list.count - 1] = RawNote(
                                onset: last.onset,
                                value: last.value,
                                dots: last.dots,
                                durationBeats: last.durationBeats,
                                pitches: last.pitches + [pitch],
                                order: last.order
                            )
                            rawByStaff[staff] = list
                        }
                        continue
                    }

                    let onset = cursor / max(divisions, 1)
                    cursor += beats * divisions
                    cursorMax = max(cursorMax, cursor)
                    guard isPrimaryVoice else { continue }
                    if !isRest && pitch == nil { continue }

                    // A tied continuation becomes a gap (rest) in the timeline.
                    let tieTypes = children(element, "tie").compactMap {
                        $0.attribute(forName: "type")?.stringValue
                    } + (child(element, "notations").map { notation in
                        children(notation, "tied").compactMap { $0.attribute(forName: "type")?.stringValue }
                    } ?? [])
                    if tieTypes.contains("stop") { continue }

                    rawByStaff[staff, default: []].append(
                        RawNote(
                            onset: onset,
                            value: value,
                            dots: dots,
                            durationBeats: durationBeats,
                            pitches: pitch.map { [$0] } ?? [],
                            order: order
                        )
                    )
                    order += 1

                default:
                    break
                }
            }

            // A shorter first measure is an anacrusis/pickup. Keep its real
            // length instead of padding it to a full measure (which would shift
            // every following barline).
            if measureIndex == 0 {
                let measuredBeats = cursorMax / max(divisions, 1)
                let fullBeats = timeSignature.beatsPerMeasure
                if measuredBeats > 1e-6 && measuredBeats < fullBeats - 1e-6 {
                    pickupBeats = measuredBeats
                }
            }
            let beatsPerMeasure = (measureIndex == 0 && pickupBeats > 0)
                ? pickupBeats
                : timeSignature.beatsPerMeasure
            for staff in 1...max(stavesCount, 1) {
                let notes = buildMeasureNotes(
                    rawByStaff[staff] ?? [],
                    beatsPerMeasure: beatsPerMeasure
                )
                staffMeasures[staff, default: []].append(notes)
            }
        }

        var drills: [Drill] = []
        for staff in 1...max(stavesCount, 1) {
            guard let measures = staffMeasures[staff], !measures.isEmpty else { continue }
            let hasPlayableNotes = measures.contains { measure in
                measure.contains { !$0.isRest }
            }
            guard hasPlayableNotes else { continue }

            let clef = clefs[staff] ?? (stavesCount > 1 ? (staff == 1 ? .treble : .bass) : .treble)
            let handSuffix: String?
            if stavesCount > 1 {
                handSuffix = staff == 1 ? "Right hand" : (staff == 2 ? "Left hand" : "Staff \(staff)")
            } else {
                handSuffix = nil
            }

            var title = baseTitle
            if let handSuffix {
                title += " — \(handSuffix)"
            } else if multipleParts, !partName.isEmpty {
                title += " — \(partName)"
            }

            var detailParts = ["Imported MusicXML"]
            if !partName.isEmpty { detailParts.append(partName) }
            if let handSuffix { detailParts.append(handSuffix.lowercased()) }

            let pieceID = "import-\(idPrefix)-\(partID)"
            let hand: DrillHand?
            if stavesCount > 1 {
                hand = staff == 1 ? .right : (staff == 2 ? .left : nil)
            } else {
                hand = nil
            }

            drills.append(
                Drill(
                    id: "import-\(idPrefix)-\(partID)-s\(staff)",
                    title: title,
                    detail: detailParts.joined(separator: " · "),
                    clef: clef,
                    keySignatureFifths: fifths,
                    timeSignature: timeSignature,
                    measures: measures,
                    pieceID: pieceID,
                    hand: hand,
                    pickupBeats: pickupBeats
                )
            )
        }

        guard !drills.isEmpty else { return drills }

        let outputPitchNotes = drills.reduce(0) { total, drill in
            total + drill.notes.reduce(0) { sum, note in
                sum + (note.note.isRest ? 0 : note.note.pitches.count)
            }
        }
        let droppedNotes = max(0, sourcePitchNotes - outputPitchNotes)
        var warnings: [String] = []
        if droppedNotes > 0 {
            warnings.append("\(droppedNotes) source note\(droppedNotes == 1 ? "" : "s") omitted (voices/ties/overlaps)")
        }
        if repeatCount > 0 {
            warnings.append("\(repeatCount) repeat sign\(repeatCount == 1 ? "" : "s") not expanded")
        }
        let partWord = partCount == 1 ? "part" : "\(partCount) parts"
        let staffWord = stavesCount == 1 ? "1 staff" : "\(stavesCount) staves"
        let diagnostics = ImportDiagnostics(
            source: .musicXML,
            format: "score-partwise · \(partWord) · \(staffWord)",
            handMapping: nil,
            inputNotes: sourcePitchNotes,
            outputNotes: outputPitchNotes,
            droppedNotes: droppedNotes,
            pickupBeats: pickupBeats,
            gridBeats: nil,
            measureCount: drills.first?.measureCount ?? 0,
            warnings: warnings
        )
        return drills.map { $0.withDiagnostics(diagnostics) }
    }

    private static func noteValue(fromXMLType type: String) -> NoteValue? {
        switch type {
        case "whole": .whole
        case "half": .half
        case "quarter": .quarter
        case "eighth": .eighth
        case "16th", "sixteenth": .sixteenth
        case "32nd", "thirty-second": .thirtySecond
        case "64th", "sixty-fourth": .sixtyFourth
        default: nil
        }
    }

    private static func buildMeasureNotes(_ raws: [RawNote], beatsPerMeasure: Double) -> [ScoreNote] {
        let sorted = raws.sorted {
            if abs($0.onset - $1.onset) > 1e-9 { return $0.onset < $1.onset }
            return $0.order < $1.order
        }

        var notes: [ScoreNote] = []
        var current = 0.0

        for raw in sorted {
            if raw.onset > current + 1e-6 {
                appendRests(&notes, beats: raw.onset - current)
                current = raw.onset
            } else if raw.onset < current - 1e-6 {
                continue // overlapping note (e.g. a second voice) — ignore
            }
            let note = ScoreNote(
                pitches: raw.pitches,
                value: raw.value,
                dots: raw.dots,
                durationBeats: raw.durationBeats
            )
            notes.append(note)
            current = raw.onset + note.beats
        }

        if current < beatsPerMeasure - 1e-6 {
            appendRests(&notes, beats: beatsPerMeasure - current)
        }
        return notes
    }

    private static func appendRests(_ notes: inout [ScoreNote], beats: Double) {
        guard beats > 1e-6 else { return }
        for piece in ScoreNote.decompose(beats: beats) {
            notes.append(ScoreNote.rest(piece.value, dots: piece.dots))
        }
    }

    // MARK: - .mxl (compressed) support

    private static func extractMXL(at url: URL) throws -> Data {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("PianomanMXL-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-o", "-q", url.path, "-d", temp.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            throw MusicXMLImportError.unsupportedArchive
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw MusicXMLImportError.unsupportedArchive
        }

        // Prefer the rootfile named in META-INF/container.xml.
        var relativeRoot: String?
        let containerURL = temp.appendingPathComponent("META-INF/container.xml")
        if let containerData = try? Data(contentsOf: containerURL),
           let document = try? XMLDocument(data: containerData, options: [.nodeLoadExternalEntitiesNever]),
           let root = document.rootElement(),
           let rootFiles = descendant(root, named: "rootfile"),
           let path = rootFiles.attribute(forName: "full-path")?.stringValue {
            relativeRoot = path
        }

        let candidate: URL
        if let relativeRoot {
            candidate = temp.appendingPathComponent(relativeRoot)
        } else if let found = firstMusicXMLFile(in: temp) {
            candidate = found
        } else {
            throw MusicXMLImportError.unsupportedArchive
        }

        guard let data = try? Data(contentsOf: candidate) else {
            throw MusicXMLImportError.unsupportedArchive
        }
        return data
    }

    private static func firstMusicXMLFile(in directory: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else {
            return nil
        }
        while let file = enumerator.nextObject() as? URL {
            let ext = file.pathExtension.lowercased()
            if (ext == "musicxml" || ext == "xml"), file.lastPathComponent != "container.xml" {
                return file
            }
        }
        return nil
    }

    // MARK: - XML helpers

    private static func localName(_ node: XMLNode) -> String {
        if let element = node as? XMLElement, let local = element.localName, !local.isEmpty {
            return local
        }
        return node.name ?? ""
    }

    private static func elementChildren(_ element: XMLElement) -> [XMLElement] {
        (element.children ?? []).compactMap { $0 as? XMLElement }
    }

    private static func children(_ element: XMLElement, _ name: String) -> [XMLElement] {
        elementChildren(element).filter { localName($0) == name }
    }

    private static func child(_ element: XMLElement, _ name: String) -> XMLElement? {
        elementChildren(element).first { localName($0) == name }
    }

    private static func descendant(_ element: XMLElement, named name: String) -> XMLElement? {
        if localName(element) == name { return element }
        for sub in elementChildren(element) {
            if let found = descendant(sub, named: name) { return found }
        }
        return nil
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

private extension XMLElement {
    var trimmedText: String? {
        stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func firstChildText(_ name: String) -> String? {
        (children ?? [])
            .compactMap { $0 as? XMLElement }
            .first { ($0.localName ?? $0.name) == name }?
            .stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
