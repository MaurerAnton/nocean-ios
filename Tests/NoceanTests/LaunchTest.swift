// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import NoceanCore
@testable import Nocean

/// Ports upstream `LaunchTest.kt` behavior to native iOS/AppState launch verification.
@MainActor
final class LaunchTest: XCTestCase {

    private func makeIsolatedState() -> (AppState, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nocean-launch-\(UUID().uuidString)")
        let suite = "nocean.launch.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let repo = NoteRepository(rootDirectory: dir)
        let state = AppState(
            repo: repo,
            settingsStore: SettingsStore(defaults: defaults, prefix: "t."),
            themeStore: ThemeStore(defaults: defaults, prefix: "t."),
            searchModeStore: SearchModeStore(defaults: defaults, prefix: "t."),
            backupManager: BackupManager(defaults: defaults, prefix: "t.")
        )
        return (state, dir)
    }

    func testOpenSettingsAndReturnPreservesNotesAndTheme() {
        let (state, dir) = makeIsolatedState()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sample = Note(id: "sample", title: "Saved note", createdAt: 1, updatedAt: 2)
        state.saveNote(sample)
        state.themeStore.theme = .pepper

        XCTAssertEqual(state.notes.count, 1)
        XCTAssertEqual(state.notes.first?.title, "Saved note")
        XCTAssertEqual(state.themeStore.theme, .pepper)
        XCTAssertTrue(state.themeStore.theme.followsMode)
        XCTAssertFalse(state.themeStore.theme.forceLight)
        XCTAssertFalse(state.themeStore.theme.forceDark)

        // Switching themes and back preserves state.
        state.themeStore.theme = .tokyo
        XCTAssertTrue(state.themeStore.theme.forceDark)
        state.themeStore.theme = .pepper
        XCTAssertEqual(state.themeStore.theme, .pepper)
    }

    func testInitialLaunchStartsCleanAndLoaded() {
        let (state, dir) = makeIsolatedState()
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertTrue(state.loaded)
        XCTAssertTrue(state.notes.isEmpty)
        XCTAssertFalse(state.inTrash)
        XCTAssertFalse(state.searching)
        XCTAssertEqual(state.settings, NoteSettings())
        XCTAssertEqual(state.themeStore.theme, .ocean)
        XCTAssertEqual(state.themeStore.mode, .system)
        XCTAssertEqual(state.searchModeStore.mode, .plain)
        XCTAssertFalse(state.backupManager.enabled)
    }
}
