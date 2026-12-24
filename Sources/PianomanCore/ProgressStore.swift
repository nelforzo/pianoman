import Foundation

/// Saved progress for one drill.
public struct DrillProgress: Codable, Equatable, Sendable {
    public var stepCompleted: Bool
    public var tempoBestAccuracy: Double?
    public var tempoBestHits: Int?
    public var tempoBestTotal: Int?
    public var lastPracticed: Date?

    public init(
        stepCompleted: Bool = false,
        tempoBestAccuracy: Double? = nil,
        tempoBestHits: Int? = nil,
        tempoBestTotal: Int? = nil,
        lastPracticed: Date? = nil
    ) {
        self.stepCompleted = stepCompleted
        self.tempoBestAccuracy = tempoBestAccuracy
        self.tempoBestHits = tempoBestHits
        self.tempoBestTotal = tempoBestTotal
        self.lastPracticed = lastPracticed
    }
}

/// All saved progress, keyed by `Drill.id`.
public struct PracticeProgress: Codable, Equatable, Sendable {
    public var drills: [String: DrillProgress]

    public init(drills: [String: DrillProgress] = [:]) {
        self.drills = drills
    }

    public subscript(drillID: String) -> DrillProgress? {
        get { drills[drillID] }
        set { drills[drillID] = newValue }
    }
}

/// Reads/writes `PracticeProgress` as JSON in Application Support/Pianoman.
public struct ProgressStore: Sendable {
    public let fileURL: URL

    /// Pass `directory` in tests; app use defaults to
    /// `~/Library/Application Support/Pianoman/progress.json`.
    public init(directory: URL? = nil) {
        let base: URL
        if let directory {
            base = directory
        } else {
            let support = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first ?? FileManager.default.temporaryDirectory
            base = support.appendingPathComponent("Pianoman", isDirectory: true)
        }
        fileURL = base.appendingPathComponent("progress.json")
    }

    public func load() -> PracticeProgress {
        guard let data = try? Data(contentsOf: fileURL) else {
            return PracticeProgress()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(PracticeProgress.self, from: data)) ?? PracticeProgress()
    }

    public func save(_ progress: PracticeProgress) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(progress)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            fputs("Pianoman: could not save progress: \(error)\n", stderr)
        }
    }
}
