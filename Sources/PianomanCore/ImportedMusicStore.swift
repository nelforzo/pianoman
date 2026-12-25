import Foundation

/// Manages the user's imported MusicXML files: copies them into
/// `Application Support/Pianoman/Imported` and re-parses them on launch.
public struct ImportedMusicStore: Sendable {
    public let directory: URL

    public static let supportedExtensions: Set<String> = ["musicxml", "xml", "mxl", "mid", "midi"]

    public init(directory: URL? = nil) {
        let base: URL
        if let directory {
            base = directory
        } else {
            let support = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first ?? FileManager.default.temporaryDirectory
            base = support
                .appendingPathComponent("Pianoman", isDirectory: true)
                .appendingPathComponent("Imported", isDirectory: true)
        }
        self.directory = base
    }

    /// Parses the file (MusicXML or MIDI, chosen by extension) and, if valid,
    /// copies it into the imported library so it is available on the next launch.
    @discardableResult
    public func importFile(
        at url: URL,
        midiOptions: MIDIImportOptions = MIDIImportOptions()
    ) throws -> [Drill] {
        let drills = try Self.parse(url: url, midiOptions: midiOptions)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(url.lastPathComponent)
        if destination.standardizedFileURL != url.standardizedFileURL {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: url, to: destination)
        }
        return drills
    }

    /// Parses every stored file in filename order. Files that no longer parse
    /// are skipped.
    public func loadAll(midiOptions: MIDIImportOptions = MIDIImportOptions()) -> [Drill] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }
        let files = urls
            .filter { Self.supportedExtensions.contains($0.pathExtension.lowercased()) }
            .sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
        return files.flatMap { (try? Self.parse(url: $0, midiOptions: midiOptions)) ?? [] }
    }

    private static func parse(url: URL, midiOptions: MIDIImportOptions) throws -> [Drill] {
        let ext = url.pathExtension.lowercased()
        if ext == "mid" || ext == "midi" {
            return try MIDIImporter.importFile(at: url, options: midiOptions)
        }
        return try MusicXMLImporter.importFile(at: url)
    }

    /// Deletes stored files that produce the given piece id. Files whose
    /// drills belong to other pieces are left alone.
    public func removeFiles(
        forPieceID pieceID: String,
        midiOptions: MIDIImportOptions = MIDIImportOptions()
    ) throws {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else {
            return
        }
        for url in urls where Self.supportedExtensions.contains(url.pathExtension.lowercased()) {
            guard let drills = try? Self.parse(url: url, midiOptions: midiOptions),
                  drills.contains(where: { $0.pieceID == pieceID }) else {
                continue
            }
            try FileManager.default.removeItem(at: url)
        }
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }
}
