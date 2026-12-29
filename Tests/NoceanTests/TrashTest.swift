// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import NoceanCore

/// Ports upstream `TrashTest.kt` plus orphan media cleanup and backup exclusion assertions.
final class TrashTest: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("nocean-trash-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    private func open() -> NoteRepository {
        NoteRepository(rootDirectory: tempDir)
    }

    private let note = Note(
        id: "a",
        title: "Title",
        body: RichBody(
            text: MEDIA_CHAR_STRING,
            spans: [SpanData(type: "image", start: 0, end: 1, value: "photo.jpg")]
        ),
        createdAt: 1,
        updatedAt: 2,
        pinned: true
    )

    func testTrashSurvivesRestartAndRestorePreservesContent() throws {
        let repo = open()
        try "photo".write(to: repo.mediaFile("photo.jpg"), atomically: true, encoding: .utf8)
        repo.save(note)
        XCTAssertTrue(repo.moveToTrash(id: note.id))

        let reopened = open()
        XCTAssertNotNil(reopened.get(note.id)?.deletedAt)
        let exportWhileTrashed = try ZipBackup.export(repo: reopened)
        XCTAssertEqual(exportWhileTrashed.count, 0)
        XCTAssertEqual(reopened.mergeImported([note.withUpdatedAt(3)]), 0)

        reopened.restore(id: note.id)
        XCTAssertEqual(reopened.get(note.id), note)
        XCTAssertEqual(try String(contentsOf: reopened.mediaFile("photo.jpg"), encoding: .utf8), "photo")
        let exportRestored = try ZipBackup.export(repo: reopened)
        XCTAssertEqual(exportRestored.count, 1)
    }

    func testPermanentDeletionRequiresTrashAndProtectsSharedMedia() throws {
        let repo = open()
        let photo = repo.mediaFile("photo.jpg")
        try "photo".write(to: photo, atomically: true, encoding: .utf8)
        repo.save(note)

        // Active note cannot be permanently deleted.
        repo.deleteForever(id: "a")
        XCTAssertEqual(repo.get("a"), note)

        // Add second note referencing the same media.
        var second = note
        second = Note(id: "b", title: note.title, body: note.body, createdAt: note.createdAt, updatedAt: note.updatedAt, pinned: note.pinned)
        repo.save(second)
        XCTAssertTrue(repo.moveToTrash(id: "a"))
        XCTAssertTrue(repo.moveToTrash(id: "b"))

        // Deleting "a" keeps shared photo because "b" still references it.
        repo.deleteForever(id: "a")
        XCTAssertTrue(FileManager.default.fileExists(atPath: photo.path))

        // Deleting "b" removes the now-unreferenced media.
        repo.deleteForever(id: "b")
        XCTAssertFalse(FileManager.default.fileExists(atPath: photo.path))
        XCTAssertTrue(open().notes.isEmpty)
    }

    func testOrphanCleanupRemovesOldUnusedMediaOnly() throws {
        let fixedNow: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
        let repo = NoteRepository(rootDirectory: tempDir, clock: { fixedNow })
        let oldOrphan = repo.mediaFile("old_orphan.jpg")
        let recentOrphan = repo.mediaFile("recent_orphan.jpg")
        let usedMedia = repo.mediaFile("photo.jpg")

        try Data("old".utf8).write(to: oldOrphan)
        try Data("recent".utf8).write(to: recentOrphan)
        try Data("used".utf8).write(to: usedMedia)

        // Set old modification time > 2 hours ago.
        let past = Date(timeIntervalSince1970: Double(fixedNow) / 1000.0 - 7200)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: oldOrphan.path)

        repo.save(note)
        repo.collectUnusedMedia()

        XCTAssertFalse(FileManager.default.fileExists(atPath: oldOrphan.path), "Old orphan should be removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentOrphan.path), "Recent orphan must be kept")
        XCTAssertTrue(FileManager.default.fileExists(atPath: usedMedia.path), "Referenced media must be kept")
    }

    func testMovingAlreadyTrashedNoteIsNoOp() {
        let repo = open()
        repo.save(note)
        XCTAssertTrue(repo.moveToTrash(id: "a"))
        let firstDeleted = repo.get("a")?.deletedAt
        XCTAssertFalse(repo.moveToTrash(id: "a"))
        XCTAssertEqual(repo.get("a")?.deletedAt, firstDeleted)
        XCTAssertFalse(repo.moveToTrash(id: "missing"))
    }
}

private extension Note {
    func withUpdatedAt(_ ts: Int64) -> Note {
        var copy = self
        copy.updatedAt = ts
        return copy
    }
}
