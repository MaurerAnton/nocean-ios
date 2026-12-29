// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import NoceanCore

/// Tests for `NoteRepository` CRUD, atomic persistence, pinning semantics, and media import.
final class NoteRepositoryTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        super.setUp()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("nocean-repo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    func testSaveGetAndReloadFromDisk() {
        let repo = NoteRepository(rootDirectory: dir)
        XCTAssertTrue(repo.loaded)
        XCTAssertTrue(repo.notes.isEmpty)

        let note1 = Note(id: "n1", title: "First", body: RichBody(text: "Alpha"), createdAt: 100, updatedAt: 200)
        let note2 = Note(id: "n2", title: "Second", body: RichBody(text: "Beta"), createdAt: 110, updatedAt: 150)
        repo.save(note1)
        repo.save(note2)

        XCTAssertEqual(repo.notes.map(\.id), ["n1", "n2"])

        let reloaded = NoteRepository(rootDirectory: dir)
        XCTAssertEqual(reloaded.notes.map(\.id), ["n1", "n2"])
        XCTAssertEqual(reloaded.get("n1"), note1)
        XCTAssertEqual(reloaded.get("n2"), note2)
    }

    func testPinnedSortsFirstWithoutChangingUpdatedAt() {
        let repo = NoteRepository(rootDirectory: dir)
        let older = Note(id: "older", title: "Older", createdAt: 1, updatedAt: 10)
        let newer = Note(id: "newer", title: "Newer", createdAt: 2, updatedAt: 20)
        repo.save(older)
        repo.save(newer)
        XCTAssertEqual(repo.notes.map(\.id), ["newer", "older"])

        repo.setPinned(id: "older", pinned: true)
        XCTAssertEqual(repo.notes.map(\.id), ["older", "newer"])
        XCTAssertEqual(repo.get("older")?.updatedAt, 10)
        XCTAssertTrue(repo.get("older")?.pinned == true)

        repo.setPinned(id: "older", pinned: false)
        XCTAssertEqual(repo.notes.map(\.id), ["newer", "older"])
    }

    func testMediaFilePathSanitizationAndImport() throws {
        let repo = NoteRepository(rootDirectory: dir)
        let traversal = repo.mediaFile("../../etc/passwd")
        XCTAssertTrue(traversal.path.hasPrefix(repo.mediaDirectory.path))
        XCTAssertEqual(traversal.lastPathComponent, "passwd")

        let src = dir.appendingPathComponent("sample.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: src)
        let imported = repo.importMedia(from: src, preferredName: "MyPhoto.png", mimeType: "image/png")
        XCTAssertNotNil(imported)
        XCTAssertEqual(imported?.kind, .image)
        XCTAssertEqual(imported?.displayName, "MyPhoto.png")
        XCTAssertTrue(imported?.fileName.hasSuffix(".png") == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: repo.mediaFile(imported!.fileName).path))

        // Unsupported file extension returns nil.
        let txt = dir.appendingPathComponent("readme.txt")
        try Data("text".utf8).write(to: txt)
        XCTAssertNil(repo.importMedia(from: txt, preferredName: "readme.txt", mimeType: "text/plain"))
    }
}
