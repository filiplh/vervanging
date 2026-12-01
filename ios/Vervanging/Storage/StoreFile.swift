import Foundation

/// The one way the stores write their file (ADR-002, #186): make the folder, then write atomically (a temporary file,
/// then a rename), so a crash or a force-quit mid-write never leaves half a file. `RosterStore`, `SetupStore`,
/// `MatchStore` and `HistoryStore` all call it, so a change to how a file is written is made here once.
///
/// Every write answers false when the file could not be written, and never throws.
enum StoreFile {
    /// Writes `value` as JSON with sorted keys, the shape of `roster.json`, `setup.json` and `match.json`. False when
    /// the folder cannot be made, the value cannot be encoded or the file cannot be written.
    static func writeJSON(_ value: some Encodable, to fileURL: URL) -> Bool {
        write(to: fileURL) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return try encoder.encode(value)
        }
    }

    /// Writes `text` as UTF-8, for a file whose JSON text is already made (`history.json`). False when the folder
    /// cannot be made or the file cannot be written.
    static func write(_ text: String, to fileURL: URL) -> Bool {
        write(to: fileURL) { Data(text.utf8) }
    }

    /// Makes the folder first and only then builds the bytes, in the order the stores always did it, then writes them
    /// atomically.
    private static func write(to fileURL: URL, data: () throws -> Data) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data().write(to: fileURL, options: [.atomic])
            return true
        } catch {
            return false
        }
    }
}
