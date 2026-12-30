import Foundation

/// Shared location for Piano Man's imported music and saved progress.
enum AppSupport {
    private static let folderName = "Piano Man"
    private static let legacyFolderName = "Pianoman"

    /// Returns `~/Library/Application Support/Piano Man`, migrating the old
    /// `Pianoman` folder on first launch so existing imports/progress survive
    /// the rename.
    static func defaultDirectory() -> URL {
        let fileManager = FileManager.default
        let support = fileManager
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? fileManager.temporaryDirectory
        let destination = support.appendingPathComponent(folderName, isDirectory: true)
        let legacy = support.appendingPathComponent(legacyFolderName, isDirectory: true)
        if !fileManager.fileExists(atPath: destination.path),
           fileManager.fileExists(atPath: legacy.path) {
            try? fileManager.moveItem(at: legacy, to: destination)
        }
        return destination
    }
}
