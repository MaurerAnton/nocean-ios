// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

public enum ZipBackupError: Error, LocalizedError, Equatable {
    case notANoceanBackup

    public var errorDescription: String? {
        switch self {
        case .notANoceanBackup: return "Not a Nocean backup"
        }
    }
}

/// ZIP backup layout matching upstream `ZipBackup.kt`:
///   manifest.json
///   notes/<id>.json
///   media/<file>
public enum ZipBackup {
    public static let formatName = "nocean-backup"
    public static let currentVersion = 1
    private static let safeNamePattern = try! NSRegularExpression(pattern: "^[A-Za-z0-9._-]{1,128}$")

    public struct Manifest: Codable, Equatable, Sendable {
        public let format: String
        public let version: Int
        public let exportedAt: Int64
        public let noteCount: Int

        public init(format: String, version: Int, exportedAt: Int64, noteCount: Int) {
            self.format = format
            self.version = version
            self.exportedAt = exportedAt
            self.noteCount = noteCount
        }
    }

    public struct ImportResult: Equatable, Sendable {
        public let notesImported: Int
        public let notesSkipped: Int
        public let mediaImported: Int

        public init(notesImported: Int, notesSkipped: Int, mediaImported: Int) {
            self.notesImported = notesImported
            self.notesSkipped = notesSkipped
            self.mediaImported = mediaImported
        }
    }

    /// Exports all active (non-trashed) notes and their referenced media into a ZIP archive.
    /// Returns the number of active notes exported.
    @discardableResult
    public static func export(repo: NoteRepository, nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)) throws -> (count: Int, data: Data) {
        try repo.withDiskAccess {
            let notes = repo.notes.filter { $0.deletedAt == nil }
            var entries: [(path: String, data: Data)] = []
            entries.reserveCapacity(notes.count + 1)

            let manifest = Manifest(
                format: formatName,
                version: currentVersion,
                exportedAt: nowMillis,
                noteCount: notes.count
            )
            let manifestString = try NoceanJSON.encodeString(manifest)
            entries.append(("manifest.json", Data(manifestString.utf8)))

            for note in notes {
                let noteString = try NoceanJSON.encodeString(note)
                entries.append(("notes/\(note.id).json", Data(noteString.utf8)))
            }

            let mediaNames = Set(notes.flatMap { $0.mediaFiles() })
            for name in mediaNames.sorted() {
                let fileURL = repo.mediaFile(name)
                guard FileManager.default.fileExists(atPath: fileURL.path),
                      let data = try? Data(contentsOf: fileURL) else {
                    continue
                }
                let safe = (name as NSString).lastPathComponent
                entries.append(("media/\(safe)", data))
            }

            let archiveData = try ZipArchive.createArchive(entries: entries)
            return (notes.count, archiveData)
        }
    }

    /// Imports notes and media from a Nocean ZIP backup archive.
    /// Rejects archives without a valid `manifest.json` and blocks zip-slip path traversal.
    public static func importBackup(repo: NoteRepository, archiveData: Data) throws -> ImportResult {
        let entries = try ZipArchive.readArchive(archiveData)
        var notes: [Note] = []
        var mediaCount = 0
        var sawManifest = false

        for (entry, payload) in entries {
            if entry.isDirectory { continue }
            let path = entry.path.replacingOccurrences(of: "\\", with: "/")
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            let dir: String
            let name: String
            if let slashIdx = path.lastIndex(of: "/") {
                dir = String(path[..<slashIdx])
                name = String(path[path.index(after: slashIdx)...])
            } else {
                dir = ""
                name = path
            }

            // Only flat, well-formed names are accepted, which rules out zip-slip path traversal.
            guard isSafeName(name) else { continue }

            if path == "manifest.json" {
                if let text = String(data: payload, encoding: .utf8),
                   let manifest = try? NoceanJSON.decodeString(Manifest.self, from: text) {
                    sawManifest = (manifest.format == formatName)
                }
            } else if dir == "notes" && name.hasSuffix(".json") {
                if let text = String(data: payload, encoding: .utf8),
                   let note = try? NoceanJSON.decodeString(Note.self, from: text) {
                    notes.append(sanitize(note))
                }
            } else if dir == "media" {
                let target = repo.mediaFile(name)
                if !FileManager.default.fileExists(atPath: target.path) {
                    if (try? payload.write(to: target, options: .atomic)) != nil {
                        mediaCount += 1
                    }
                }
            }
        }

        guard sawManifest else {
            throw ZipBackupError.notANoceanBackup
        }

        let imported = repo.mergeImported(notes)
        return ImportResult(
            notesImported: imported,
            notesSkipped: notes.count - imported,
            mediaImported: mediaCount
        )
    }

    /// Convenience filename matching upstream manual export naming.
    public static func defaultExportFilename(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "nocean-backup-\(f.string(from: date)).zip"
    }

    /// Drops spans that don't fit the text so a malformed backup can't crash the editor.
    public static func sanitize(_ note: Note) -> Note {
        var copy = note
        copy.body = note.body.sanitized()
        return copy
    }

    private static func isSafeName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != ".." else { return false }
        let range = NSRange(location: 0, length: (name as NSString).length)
        return safeNamePattern.firstMatch(in: name, options: [], range: range) != nil
    }
}
