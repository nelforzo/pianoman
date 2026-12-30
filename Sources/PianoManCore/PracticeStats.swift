import Foundation

/// Identity of a MIDI piano/keyboard, used to break practice statistics down
/// per instrument. `uniqueID` comes from CoreMIDI; maker/model come from the
/// USB/CoreMIDI device properties and may be missing on generic adapters.
public struct PianoInstrument: Codable, Equatable, Hashable, Sendable {
    public let uniqueID: Int?
    public let displayName: String
    public let manufacturer: String?
    public let model: String?

    public init(
        uniqueID: Int? = nil,
        displayName: String,
        manufacturer: String? = nil,
        model: String? = nil
    ) {
        self.uniqueID = uniqueID
        self.displayName = displayName
        self.manufacturer = manufacturer
        self.model = model
    }

    /// Friendly name for charts/labels: "CASIO CDP-S110" when available,
    /// otherwise whichever of model/displayName/manufacturer is informative.
    public var label: String {
        let maker = manufacturer?.trimmingCharacters(in: .whitespacesAndNewlines)
        let mdl = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let maker, !maker.isEmpty, let mdl, !mdl.isEmpty,
           !mdl.localizedCaseInsensitiveContains(maker) {
            return "\(maker) \(mdl)"
        }
        if let mdl, !mdl.isEmpty { return mdl }
        if !display.isEmpty { return display }
        if let maker, !maker.isEmpty { return maker }
        return "MIDI keyboard"
    }
}

/// One continuous stretch of active playing on one instrument.
public struct PracticeSession: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let startedAt: Date
    /// Time of the most recent note-on in the session.
    public var endedAt: Date
    /// Elapsed time from first to last note-on; trailing idle time is excluded.
    public var activeSeconds: Double
    public let instrument: PianoInstrument?
    public var notesPlayed: Int

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        endedAt: Date,
        activeSeconds: Double,
        instrument: PianoInstrument? = nil,
        notesPlayed: Int
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.activeSeconds = activeSeconds
        self.instrument = instrument
        self.notesPlayed = notesPlayed
    }

    public var activeMinutes: Double { activeSeconds / 60 }
}

/// Pure session detector: starts on the first note-on, ends after `idleTimeout`
/// seconds without another note-on, and splits when the instrument changes.
public struct PracticeSessionTracker: Sendable {
    public let idleTimeout: TimeInterval
    public private(set) var current: PracticeSession?

    public init(idleTimeout: TimeInterval = 90) {
        self.idleTimeout = max(idleTimeout, 1)
    }

    /// Records a note-on and returns a session that was finalized because the
    /// idle timeout elapsed or the instrument changed.
    @discardableResult
    public mutating func recordNoteOn(
        at date: Date,
        instrument: PianoInstrument?
    ) -> PracticeSession? {
        var finalized: PracticeSession?
        if let active = current {
            let gap = date.timeIntervalSince(active.endedAt)
            if gap >= idleTimeout || active.instrument != instrument {
                finalized = active
                current = nil
            }
        }

        if var active = current {
            if date >= active.endedAt {
                active.endedAt = date
            }
            active.notesPlayed += 1
            active.activeSeconds = max(0, active.endedAt.timeIntervalSince(active.startedAt))
            current = active
        } else {
            current = PracticeSession(
                startedAt: date,
                endedAt: date,
                activeSeconds: 0,
                instrument: instrument,
                notesPlayed: 1
            )
        }
        return finalized
    }

    /// Finalizes the open session when it has been idle for at least the timeout.
    public mutating func finalizeIfIdle(now: Date) -> PracticeSession? {
        guard let active = current,
              now.timeIntervalSince(active.endedAt) >= idleTimeout else {
            return nil
        }
        current = nil
        return active
    }

    /// Finalizes the open session regardless of idle time (e.g. app quit).
    public mutating func finish() -> PracticeSession? {
        guard let active = current else { return nil }
        current = nil
        return active
    }
}

/// Reads/writes practice sessions as JSON in Application Support/Piano Man.
public struct PracticeStatsStore: Sendable {
    public let fileURL: URL

    private struct StatsFile: Codable {
        var version: Int
        var sessions: [PracticeSession]
    }

    public init(directory: URL? = nil) {
        let base = directory ?? AppSupport.defaultDirectory()
        fileURL = base.appendingPathComponent("stats.json")
    }

    public func load() -> [PracticeSession] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let file = try? decoder.decode(StatsFile.self, from: data) {
            return file.sessions
        }
        // Backwards-friendly fallback if the file is a bare array.
        return (try? decoder.decode([PracticeSession].self, from: data)) ?? []
    }

    public func save(_ sessions: [PracticeSession]) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let file = StatsFile(version: 1, sessions: sessions)
            let data = try encoder.encode(file)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            fputs("Piano Man: could not save practice stats: \(error)\n", stderr)
        }
    }
}
