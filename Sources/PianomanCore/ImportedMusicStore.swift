import Foundation

/// Manages the user's imported MusicXML files: copies them into
/// `Application Support/Pianoman/Imported` and re-parses them on launch.
public struct ImportedMusicStore: Sendable {
    public let directory: URL

    public static let supportedExtensions: Set<String> = ["musicxml", "xml", "mxl"]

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

    /// Parses the file and, if valid, copies it into the imported library so
    /// it is available on the next launch.
    @discardableResult
    public func importFile(at url: URL) throws -> [Drill] {
        let drills = try MusicXMLImporter.importFile(at: url)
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
    public func loadAll() -> [Drill] {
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
        return files.flatMap { (try? MusicXMLImporter.importFile(at: $0)) ?? [] }
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }
}
