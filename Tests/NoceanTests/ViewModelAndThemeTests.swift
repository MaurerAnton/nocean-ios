// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import NoceanCore

/// Tests for `AppState` view-model transitions, theme resolution, font catalog, and media renderer helpers.
@MainActor
final class ViewModelAndThemeTests: XCTestCase {

    private func makeState() -> (AppState, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nocean-vm-\(UUID().uuidString)")
        let suite = "nocean.vm.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let state = AppState(
            repo: NoteRepository(rootDirectory: dir),
            settingsStore: SettingsStore(defaults: defaults, prefix: "v."),
            themeStore: ThemeStore(defaults: defaults, prefix: "v."),
            searchModeStore: SearchModeStore(defaults: defaults, prefix: "v."),
            backupManager: BackupManager(defaults: defaults, prefix: "v.")
        )
        return (state, dir)
    }

    func testTrashSwitchRestoreAndPermanentDeleteFlow() {
        let (state, dir) = makeState()
        defer { try? FileManager.default.removeItem(at: dir) }

        let note = Note(id: "n1", title: "Keep me", body: RichBody(text: "Details"), createdAt: 1, updatedAt: 2)
        state.saveNote(note)
        XCTAssertEqual(state.orderedNotes.count, 1)

        state.moveToTrash(id: "n1")
        XCTAssertEqual(state.orderedNotes.count, 0)

        state.switchList()
        XCTAssertTrue(state.inTrash)
        XCTAssertEqual(state.orderedNotes.map(\.id), ["n1"])

        state.restore(id: "n1")
        XCTAssertEqual(state.toast, "Note restored")
        state.switchList()
        XCTAssertFalse(state.inTrash)
        XCTAssertEqual(state.orderedNotes.map(\.id), ["n1"])

        state.moveToTrash(id: "n1")
        state.deleteForever(id: "n1")
        XCTAssertTrue(state.notes.isEmpty)
    }

    func testPersistEditorDraftAutoTrashesEmptyExistingNoteAndPreservesPinned() {
        let (state, dir) = makeState()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Blank new note is not saved.
        XCTAssertFalse(state.persistEditorDraft(noteId: "draft", title: "  ", body: RichBody(text: "\n"), createdAt: 10))
        XCTAssertNil(state.repo.get("draft"))

        // Save a pinned note.
        let pinned = Note(id: "p1", title: "Pinned", body: RichBody(text: "Body"), createdAt: 10, updatedAt: 12, pinned: true)
        state.saveNote(pinned)

        // Editing preserves pinned flag and updates body/timestamp.
        XCTAssertTrue(state.persistEditorDraft(noteId: "p1", title: "Pinned edited", body: RichBody(text: "New"), createdAt: 10))
        XCTAssertEqual(state.repo.get("p1")?.pinned, true)
        XCTAssertEqual(state.repo.get("p1")?.title, "Pinned edited")

        // Clearing content moves existing note to Trash.
        XCTAssertFalse(state.persistEditorDraft(noteId: "p1", title: "", body: RichBody(text: ""), createdAt: 10))
        XCTAssertNotNil(state.repo.get("p1")?.deletedAt)
    }

    func testIncomingShareCreatesAndOpensNote() {
        let (state, dir) = makeState()
        defer { try? FileManager.default.removeItem(at: dir) }

        state.incomingShare = SharedText(subject: "Shared Title", text: "Shared body text")
        let openedId = state.handleIncomingShareIfReady(openNoteId: nil)
        XCTAssertNotNil(openedId)
        let note = state.repo.get(openedId!)
        XCTAssertEqual(note?.title, "Shared Title")
        XCTAssertEqual(note?.body.text, "Shared body text")
        XCTAssertNil(state.incomingShare)
    }

    func testThemeResolutionRules() {
        // Cherry is always light
        XCTAssertFalse(AppTheme.cherry.resolveDark(systemDark: true, mode: .dark))
        XCTAssertTrue(AppTheme.cherry.forceLight)
        XCTAssertFalse(AppTheme.cherry.followsMode)
        XCTAssertEqual(AppTheme.cherry.palette(dark: false).primary, Solarized.pink)

        // Tokyo is always dark
        XCTAssertTrue(AppTheme.tokyo.resolveDark(systemDark: false, mode: .light))
        XCTAssertTrue(AppTheme.tokyo.forceDark)
        XCTAssertFalse(AppTheme.tokyo.followsMode)
        XCTAssertEqual(AppTheme.tokyo.palette(dark: true).primary, Tokyo.blue)

        // Ocean & Pepper follow system/mode
        XCTAssertTrue(AppTheme.ocean.followsMode)
        XCTAssertFalse(AppTheme.ocean.resolveDark(systemDark: false, mode: .light))
        XCTAssertTrue(AppTheme.ocean.resolveDark(systemDark: false, mode: .dark))
        XCTAssertTrue(AppTheme.ocean.resolveDark(systemDark: true, mode: .system))
        XCTAssertFalse(AppTheme.pepper.resolveDark(systemDark: true, mode: .light))
        XCTAssertTrue(AppTheme.pepper.resolveDark(systemDark: false, mode: .dark))
    }

    func testNoteFontsCatalogAndResolution() {
        XCTAssertEqual(NoteFonts.all.count, 9)
        XCTAssertEqual(NoteFonts.all.first?.id, "default")
        XCTAssertEqual(NoteFonts.all.first?.label, "System")
        XCTAssertEqual(NoteFonts.byId("lora")?.label, "Lora")
        XCTAssertEqual(NoteFonts.byId("playfair")?.label, "Playfair Display")
        XCTAssertEqual(NoteFonts.byId("geist_mono")?.label, "Geist Mono")
        XCTAssertNil(NoteFonts.byId("nonexistent"))

        let systemFont = NoteFonts.uiFont(id: "default", size: 18, bold: true)
        XCTAssertEqual(systemFont.pointSize, 18)
        XCTAssertTrue(systemFont.fontDescriptor.symbolicTraits.contains(.traitBold))

        let italicFont = NoteFonts.uiFont(id: "default", size: 16, italic: true)
        XCTAssertTrue(italicFont.fontDescriptor.symbolicTraits.contains(.traitItalic))
    }

    func testMediaFormattingHelpers() {
        XCTAssertEqual(MediaRenderer.formatClock(0), "0:00")
        XCTAssertEqual(MediaRenderer.formatClock(65), "1:05")
        XCTAssertEqual(MediaRenderer.formatClock(3661), "61:01")
        XCTAssertEqual(MediaRenderer.formatBytes(512), "512 B")
        XCTAssertEqual(MediaRenderer.formatBytes(2048), "2.0 KB")
        XCTAssertEqual(MediaRenderer.formatBytes(2 * 1024 * 1024), "2.0 MB")
    }
}
