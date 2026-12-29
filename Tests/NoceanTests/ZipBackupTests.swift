// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import NoceanCore

/// Tests for pure-Swift RFC-1951 ZIP archive reader/writer, `ZipBackup` export/import,
/// zip-slip rejection, corruption handling, malformed span sanitization, and automatic backup rotation.
final class ZipBackupTests: XCTestCase {
    private var rootA: URL!
    private var rootB: URL!

    override func setUp() {
        super.setUp()
        rootA = FileManager.default.temporaryDirectory.appendingPathComponent("nocean-zip-a-\(UUID().uuidString)")
        rootB = FileManager.default.temporaryDirectory.appendingPathComponent("nocean-zip-b-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: rootA)
        try? FileManager.default.removeItem(at: rootB)
        super.tearDown()
    }

    func testCRC32KnownVector() {
        let data = Data("123456789".utf8)
        XCTAssertEqual(ZipArchive.crc32(of: data), 0xCBF43926)
    }

    func testZipArchiveRoundTripStoredAndDeflated() throws {
        let repetitive = Data(String(repeating: "Nocean offline note content! ", count: 200).utf8)
        let tiny = Data([0x01, 0x02, 0x03])
        let entries: [(path: String, data: Data)] = [
            ("manifest.json", Data("{\"format\":\"nocean-backup\"}".utf8)),
            ("notes/note1.json", repetitive),
            ("media/tiny.bin", tiny),
        ]
        let archive = try ZipArchive.createArchive(entries: entries)
        let readBack = try ZipArchive.readArchive(archive)

        XCTAssertEqual(readBack.count, 3)
        XCTAssertEqual(readBack[0].entry.path, "manifest.json")
        XCTAssertEqual(readBack[0].data, entries[0].data)
        XCTAssertEqual(readBack[1].entry.path, "notes/note1.json")
        XCTAssertEqual(readBack[1].entry.compressionMethod, 8, "Repetitive data should use DEFLATE")
        XCTAssertEqual(readBack[1].data, repetitive)
        XCTAssertEqual(readBack[2].entry.path, "media/tiny.bin")
        XCTAssertEqual(readBack[2].data, tiny)
    }

    func testZipArchiveCorruptionAndInvalidHeadersThrows() {
        XCTAssertThrowsError(try ZipArchive.readArchive(Data([1, 2, 3])))
        XCTAssertThrowsError(try ZipArchive.readArchive(Data(repeating: 0, count: 64)))

        // Corrupt CRC in a valid archive should throw crcMismatch.
        guard let valid = try? ZipArchive.createArchive(entries: [("a.txt", Data("hello world".utf8))]) else {
            XCTFail("Failed to build archive")
            return
        }
        var corrupted = valid
        // Flip a byte in the stored payload near offset 40 (name is 5 bytes, header is 30 bytes).
        if corrupted.count > 36 {
            corrupted[35] ^= 0xFF
        }
        XCTAssertThrowsError(try ZipArchive.readArchive(corrupted))
    }

    func testZipBackupFullExportAndImportRoundTripWithMedia() throws {
        let repoA = NoteRepository(rootDirectory: rootA)
        let photoBytes = Data((0..<1024).map { UInt8($0 % 251) })
        XCTAssertTrue(repoA.writeMediaData(photoBytes, fileName: "sunset.png"))

        let activeNote = Note(
            id: "active-1",
            title: "Harbor journal",
            body: RichBody(
                text: "Evening at the pier\n\u{FFFC}",
                spans: [
                    SpanData(type: "heading", start: 0, end: 18, value: "1"),
                    SpanData(type: "bold", start: 19, end: 25),
                    SpanData(type: "image", start: 31, end: 32, value: "sunset.png", label: "sunset.png")
                ]
            ),
            createdAt: 1000,
            updatedAt: 2000,
            pinned: true
        )
        let trashedNote = Note(id: "trashed-1", title: "Old", createdAt: 100, updatedAt: 100, deletedAt: 500)
        repoA.save(activeNote)
        repoA.save(trashedNote)

        let exported = try ZipBackup.export(repo: repoA, nowMillis: 5000)
        XCTAssertEqual(exported.count, 1)

        let repoB = NoteRepository(rootDirectory: rootB)
        let imported = try ZipBackup.importBackup(repo: repoB, archiveData: exported.data)
        XCTAssertEqual(imported.notesImported, 1)
        XCTAssertEqual(imported.notesSkipped, 0)
        XCTAssertEqual(imported.mediaImported, 1)

        XCTAssertNil(repoB.get("trashed-1"))
        XCTAssertEqual(repoB.get("active-1"), activeNote)
        let restoredPhoto = repoB.mediaFile("sunset.png")
        XCTAssertEqual(try Data(contentsOf: restoredPhoto), photoBytes)

        // Importing again with same/older timestamp skips existing note.
        let secondImport = try ZipBackup.importBackup(repo: repoB, archiveData: exported.data)
        XCTAssertEqual(secondImport.notesImported, 0)
        XCTAssertEqual(secondImport.notesSkipped, 1)
    }

    func testZipBackupRejectsNonNoceanArchiveAndBlocksZipSlip() throws {
        let repo = NoteRepository(rootDirectory: rootB)

        // Missing manifest rejected.
        let plainZip = try ZipArchive.createArchive(entries: [("notes/x.json", Data("{}".utf8))])
        XCTAssertThrowsError(try ZipBackup.importBackup(repo: repo, archiveData: plainZip)) { error in
            XCTAssertEqual(error as? ZipBackupError, .notANoceanBackup)
        }

        // Zip-slip traversal path names must be ignored while manifest is accepted.
        let manifest = ZipBackup.Manifest(format: ZipBackup.formatName, version: 1, exportedAt: 1, noteCount: 0)
        let manifestData = Data(try NoceanJSON.encodeString(manifest).utf8)
        let evilArchive = try ZipArchive.createArchive(entries: [
            ("manifest.json", manifestData),
            ("media/../../evil.png", Data("bad".utf8)),
            ("../escape.json", Data("{}".utf8)),
        ])
        let result = try ZipBackup.importBackup(repo: repo, archiveData: evilArchive)
        XCTAssertEqual(result.mediaImported, 0)
        XCTAssertEqual(result.notesImported, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.rootDirectory.appendingPathComponent("evil.png").path))
    }

    func testMalformedSpansAreSanitizedOnImport() throws {
        let repo = NoteRepository(rootDirectory: rootB)
        let malformed = Note(
            id: "bad",
            title: "Malformed",
            body: RichBody(text: "abc", spans: [
                SpanData(type: "bold", start: 0, end: 3),
                SpanData(type: "bold", start: 2, end: 99),
                SpanData(type: "italic", start: -1, end: 2),
                SpanData(type: "heading", start: 5, end: 1, value: "1")
            ]),
            createdAt: 10,
            updatedAt: 20
        )
        let archive = try ZipArchive.createArchive(entries: [
            ("manifest.json", Data(try NoceanJSON.encodeString(ZipBackup.Manifest(format: ZipBackup.formatName, version: 1, exportedAt: 1, noteCount: 1)).utf8)),
            ("notes/bad.json", Data(try NoceanJSON.encodeString(malformed).utf8))
        ])
        let result = try ZipBackup.importBackup(repo: repo, archiveData: archive)
        XCTAssertEqual(result.notesImported, 1)
        let stored = repo.get("bad")
        XCTAssertEqual(stored?.body.spans.count, 1)
        XCTAssertEqual(stored?.body.spans.first, SpanData(type: "bold", start: 0, end: 3))
    }

    func testAutomaticBackupRotationAndHistory() async throws {
        let backupDir = rootB.appendingPathComponent("auto-backups", isDirectory: true)
        let suite = "nocean.backup.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let repo = NoteRepository(rootDirectory: rootA)
        repo.save(Note(id: "1", title: "Auto", createdAt: 1, updatedAt: 2))

        let manager = BackupManager(defaults: defaults, prefix: "b.")
        manager.setFolder(backupDir.path)
        manager.setKeep(2)
        XCTAssertTrue(manager.enabled)

        let t1: Int64 = 1_000_000
        let t2: Int64 = 2_000_000
        let t3: Int64 = 3_000_000
        let ok1 = await manager.runAutomaticBackupIfNeeded(repo: repo, nowMillis: t1)
        let ok2 = await manager.runAutomaticBackupIfNeeded(repo: repo, nowMillis: t2)
        let ok3 = await manager.runAutomaticBackupIfNeeded(repo: repo, nowMillis: t3)
        XCTAssertTrue(ok1)
        XCTAssertTrue(ok2)
        XCTAssertTrue(ok3)
        XCTAssertEqual(manager.lastBackup, t3)
        XCTAssertNil(manager.lastError)

        let files = (try? FileManager.default.contentsOfDirectory(atPath: backupDir.path)) ?? []
        XCTAssertEqual(files.count, 2, "Keep=2 should rotate oldest automatic archive")
        XCTAssertFalse(files.contains { $0.contains("\(t1)") })
        XCTAssertTrue(files.contains { $0.contains("\(t2)") })
        XCTAssertTrue(files.contains { $0.contains("\(t3)") })
    }
}
