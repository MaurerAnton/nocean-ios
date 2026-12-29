// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import UniformTypeIdentifiers

/// Imported media metadata returned after copying a picked file into private storage.
public struct ImportedMedia: Equatable, Sendable {
    public let fileName: String
    public let displayName: String
    public let kind: MediaKind

    public init(fileName: String, displayName: String, kind: MediaKind) {
        self.fileName = fileName
        self.displayName = displayName
        self.kind = kind
    }
}

/// Offline repository storing each note as a JSON file in `notes/` and media files in `media/`.
/// Mirrors upstream `NoteRepository.kt`, including pinned-first ordering, trash semantics,
/// atomic note writes, import media sanitization, and orphan media cleanup.
public final class NoteRepository: @unchecked Sendable {
    public let rootDirectory: URL
    public let notesDirectory: URL
    public let mediaDirectory: URL

    private let syncQueue = DispatchQueue(label: "com.maureranton.nocean.repository", qos: .userInitiated)
    private let lock = NSRecursiveLock()
    private var _notes: [Note] = []
    private var _loaded: Bool = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let clock: @Sendable () -> Int64

    public var notes: [Note] {
        lock.lock()
        defer { lock.unlock() }
        return _notes
    }

    public var loaded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _loaded
    }

    public init(
        rootDirectory: URL,
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000.0) }
    ) {
        self.rootDirectory = rootDirectory
        self.notesDirectory = rootDirectory.appendingPathComponent("notes", isDirectory: true)
        self.mediaDirectory = rootDirectory.appendingPathComponent("media", isDirectory: true)
        self.clock = clock
        try? FileManager.default.createDirectory(at: notesDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        loadFromDisk()
    }

    /// Loads all note JSON files from disk synchronously during initialization and collects unused media.
    public func loadFromDisk() {
        syncQueue.sync {
            let fm = FileManager.default
            let urls = (try? fm.contentsOfDirectory(
                at: notesDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            var onDisk: [Note] = []
            for url in urls where url.pathExtension.lowercased() == "json" {
                if let data = try? Data(contentsOf: url),
                   let note = try? NoceanJSON.decodeNote(from: data) {
                    onDisk.append(note)
                }
            }
            lock.lock()
            let existingIds = Set(_notes.map(\.id))
            let merged = _notes + onDisk.filter { !existingIds.contains($0.id) }
            _notes = Self.listOrder.sort(merged)
            _loaded = true
            lock.unlock()
            collectUnusedMedia()
            resumeWaiters()
        }
    }

    /// Awaits repository load completion (resolves immediately if already loaded).
    public func waitUntilLoaded() async {
        if loaded { return }
        await withCheckedContinuation { continuation in
            lock.lock()
            if _loaded {
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }

    private func resumeWaiters() {
        lock.lock()
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in pending {
            waiter.resume()
        }
    }

    public func get(_ id: String) -> Note? {
        lock.lock()
        defer { lock.unlock() }
        return _notes.first { $0.id == id }
    }

    /// Updates memory immediately and persists atomically to disk.
    @discardableResult
    public func save(_ note: Note) -> Bool {
        lock.lock()
        let filtered = _notes.filter { $0.id != note.id }
        _notes = Self.listOrder.sort(filtered + [note])
        let isStillCurrent = (_notes.first { $0.id == note.id } == note)
        lock.unlock()
        guard isStillCurrent else { return false }
        syncQueue.sync {
            writeNoteLocked(note)
        }
        return true
    }

    /// Toggles the pin without touching `updatedAt`, so pinning never reorders the note by date.
    public func setPinned(id: String, pinned: Bool) {
        guard let note = get(id), note.pinned != pinned else { return }
        var updated = note
        updated.pinned = pinned
        save(updated)
    }

    /// Soft-deletes a note by setting `deletedAt`. No-op if missing or already trashed.
    @discardableResult
    public func moveToTrash(id: String) -> Bool {
        guard let note = get(id), note.deletedAt == nil else { return false }
        var updated = note
        updated.deletedAt = clock()
        save(updated)
        return true
    }

    /// Restores a trashed note to the active list while preserving original content and timestamps.
    public func restore(id: String) {
        guard let note = get(id), note.deletedAt != nil else { return }
        var updated = note
        updated.deletedAt = nil
        save(updated)
    }

    /// Permanently deletes a trashed note and cleans up unreferenced media files.
    /// Refuses to delete active notes that have not been moved to Trash first.
    public func deleteForever(id: String) {
        syncQueue.sync {
            lock.lock()
            guard let removed = _notes.first(where: { $0.id == id }),
                  removed.deletedAt != nil else {
                lock.unlock()
                return
            }
            let file = notesDirectory.appendingPathComponent("\(id).json")
            if FileManager.default.fileExists(atPath: file.path) {
                do {
                    try FileManager.default.removeItem(at: file)
                } catch {
                    lock.unlock()
                    return
                }
            }
            _notes.removeAll { $0.id == id }
            let stillUsed = Set(_notes.flatMap { $0.mediaFiles() })
            let unused = removed.mediaFiles().filter { !stillUsed.contains($0) }
            lock.unlock()

            for mediaName in unused {
                try? FileManager.default.removeItem(at: mediaFile(mediaName))
            }
        }
    }

    /// Returns the private file URL for a stored media file name, stripping path traversal segments.
    public func mediaFile(_ name: String) -> URL {
        let safeName = (name as NSString).lastPathComponent
        return mediaDirectory.appendingPathComponent(safeName)
    }

    /// Copies a local file URL into private media storage, inferring kind and display name.
    public func importMedia(from sourceURL: URL, preferredName: String? = nil, mimeType: String? = nil) -> ImportedMedia? {
        let access = sourceURL.startAccessingSecurityScopedResource()
        defer { if access { sourceURL.stopAccessingSecurityScopedResource() } }

        let resolvedMime = mimeType ?? UTType(filenameExtension: sourceURL.pathExtension)?.preferredMIMEType
        let displayName = (preferredName?.isEmpty == false ? preferredName : nil)
            ?? sourceURL.lastPathComponent
        let kind = MediaKind.fromMime(resolvedMime)
            ?? MediaKind.fromExtension(sourceURL.pathExtension)
        guard let resolvedKind = kind else { return nil }

        let ext: String
        if let mimeExt = Self.extensionForMime(resolvedMime) {
            ext = mimeExt
        } else {
            let pathExt = (displayName as NSString).pathExtension
            ext = pathExt.isEmpty ? "bin" : pathExt.lowercased()
        }

        let fileName = "\(UUID().uuidString.lowercased()).\(ext)"
        let destination = mediaDirectory.appendingPathComponent(fileName)
        do {
            let data = try Data(contentsOf: sourceURL)
            try data.write(to: destination, options: .atomic)
            return ImportedMedia(fileName: fileName, displayName: displayName, kind: resolvedKind)
        } catch {
            return nil
        }
    }

    /// Writes raw bytes directly into `media/` (used by backup import and deterministic tests).
    @discardableResult
    public func writeMediaData(_ data: Data, fileName: String) -> Bool {
        let safeName = (fileName as NSString).lastPathComponent
        guard !safeName.isEmpty else { return false }
        let target = mediaDirectory.appendingPathComponent(safeName)
        do {
            try data.write(to: target, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Merges notes from a backup; replaces an existing note only if it is active and strictly older.
    @discardableResult
    public func mergeImported(_ imported: [Note]) -> Int {
        syncQueue.sync {
            var count = 0
            lock.lock()
            for note in imported {
                if let existing = _notes.first(where: { $0.id == note.id }) {
                    if existing.deletedAt != nil || existing.updatedAt >= note.updatedAt {
                        continue
                    }
                }
                _notes = _notes.filter { $0.id != note.id } + [note]
                writeNoteLocked(note)
                count += 1
            }
            _notes = Self.listOrder.sort(_notes)
            lock.unlock()
            return count
        }
    }

    /// Removes unreferenced media files older than 1 hour (leaving recent files alone).
    public func collectUnusedMedia() {
        syncQueue.sync {
            lock.lock()
            let used = Set(_notes.flatMap { $0.mediaFiles() })
            lock.unlock()

            let cutoff = Date(timeIntervalSince1970: Double(clock()) / 1000.0).addingTimeInterval(-3600)
            let fm = FileManager.default
            let files = (try? fm.contentsOfDirectory(
                at: mediaDirectory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for file in files {
                if used.contains(file.lastPathComponent) { continue }
                let values = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                let modDate = values?.contentModificationDate ?? Date.distantFuture
                if modDate < cutoff {
                    try? fm.removeItem(at: file)
                }
            }
        }
    }

    /// Produces a snapshot of notes and media under the disk serialization queue.
    public func withDiskAccess<T>(_ block: () throws -> T) rethrows -> T {
        try syncQueue.sync {
            try block()
        }
    }

    private func writeNoteLocked(_ note: Note) {
        guard let data = try? NoceanJSON.encodeNote(note) else { return }
        let target = notesDirectory.appendingPathComponent("\(note.id).json")
        let temp = notesDirectory.appendingPathComponent("\(note.id).json.tmp")
        do {
            try data.write(to: temp, options: .atomic)
            if FileManager.default.fileExists(atPath: target.path) {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: temp)
            } else {
                try FileManager.default.moveItem(at: temp, to: target)
            }
        } catch {
            try? data.write(to: target, options: .atomic)
            try? FileManager.default.removeItem(at: temp)
        }
    }

    private static func extensionForMime(_ mime: String?) -> String? {
        guard let mime = mime?.lowercased() else { return nil }
        switch mime {
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/png": return "png"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/heic", "image/heif": return "heic"
        case "video/mp4": return "mp4"
        case "video/quicktime": return "mov"
        case "video/x-m4v": return "m4v"
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/mp4", "audio/m4a", "audio/x-m4a": return "m4a"
        case "audio/wav", "audio/x-wav": return "wav"
        case "audio/aac": return "aac"
        case "audio/ogg": return "ogg"
        default: return nil
        }
    }

    /// Pinned first, then most recently edited.
    public static let listOrder = NoteOrderComparator.pinnedThenUpdated

    private enum NoteOrderComparator {
        static func pinnedThenUpdated(_ lhs: Note, _ rhs: Note) -> Bool {
            if lhs.pinned != rhs.pinned {
                return lhs.pinned && !rhs.pinned
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.id < rhs.id
        }
    }
}

private extension MediaKind {
    static func fromExtension(_ ext: String) -> MediaKind? {
        switch ext.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif":
            return .image
        case "mp4", "mov", "m4v", "avi", "mkv", "webm":
            return .video
        case "mp3", "m4a", "wav", "aac", "ogg", "flac", "aiff", "aif", "caf":
            return .audio
        default:
            return nil
        }
    }
}
