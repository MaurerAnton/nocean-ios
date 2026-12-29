// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import NoceanCore

/// Ports upstream `SettingsTest.kt` plus full settings persistence and formatting coverage.
final class SettingsTest: XCTestCase {

    private let a = Note(id: "a", title: "alpha", body: RichBody(text: "note"), createdAt: 1, updatedAt: 4)
    private let b = Note(id: "b", title: "Beta", createdAt: 2, updatedAt: 3)
    private let pinned = Note(id: "p", title: "Z", createdAt: 0, updatedAt: 0, pinned: true)

    func testSortKeepsPinsFirst() {
        let notes = [b, pinned, a]
        XCTAssertEqual(
            notes.sorted { NoteOrder.edited.compare($0, $1) }.map(\.id),
            [pinned.id, a.id, b.id]
        )
        XCTAssertEqual(
            notes.sorted { NoteOrder.created.compare($0, $1) }.map(\.id),
            [pinned.id, b.id, a.id]
        )
        XCTAssertEqual(
            notes.sorted { NoteOrder.oldest.compare($0, $1) }.map(\.id),
            [pinned.id, a.id, b.id]
        )
        XCTAssertEqual(
            notes.sorted { NoteOrder.title.compare($0, $1) }.map(\.id),
            [pinned.id, a.id, b.id]
        )
    }

    func testPromptOnlyForChangedContent() {
        XCTAssertFalse(NoteSettings().prompt)
        XCTAssertFalse(hasChanges(saved: nil, title: " ", body: RichBody()))
        XCTAssertFalse(hasChanges(saved: a, title: a.title, body: a.body))
        XCTAssertTrue(hasChanges(saved: nil, title: "new", body: RichBody()))
        XCTAssertTrue(hasChanges(saved: a, title: "", body: RichBody()))
        XCTAssertTrue(hasChanges(
            saved: a,
            title: a.title,
            body: RichBody(text: "note", spans: [SpanData(type: "bold", start: 0, end: 4)])
        ))
    }

    func testRetentionPreservesNewestArchive() {
        let history = ["old", "previous", "latest"]
        XCTAssertEqual(BackupManager.expiredBackups(history: history, keep: 5), [])
        XCTAssertEqual(BackupManager.expiredBackups(history: history, keep: 2), ["old"])
        XCTAssertEqual(BackupManager.expiredBackups(history: history, keep: 0), ["old", "previous"])
    }

    func testSettingsStorePersistsAllFields() {
        let suite = "nocean.settings.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, prefix: "test.")

        XCTAssertEqual(store.loadSettings(), NoteSettings())

        let custom = NoteSettings(
            list: true,
            textSize: 22,
            date: .iso,
            prompt: true,
            order: .title,
            titleLines: 4,
            previewLines: 10
        )
        store.saveSettings(custom)
        XCTAssertEqual(store.loadSettings(), custom)
    }

    func testSettingsClamping() {
        let extreme = NoteSettings(
            list: false,
            textSize: 999,
            date: .day,
            prompt: false,
            order: .oldest,
            titleLines: 0,
            previewLines: 99
        ).clamped()
        XCTAssertEqual(extreme.textSize, 25)
        XCTAssertEqual(extreme.titleLines, 1)
        XCTAssertEqual(extreme.previewLines, 15)
    }

    func testCardDateFormats() {
        // 2026-03-15 14:30:00 UTC
        let millis: Int64 = 1_773_585_000_000
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(CardDate.day.format(timeMillis: millis, locale: Locale(identifier: "en_US_POSIX"), timeZone: utc), "15/03/2026")
        XCTAssertEqual(CardDate.month.format(timeMillis: millis, locale: Locale(identifier: "en_US_POSIX"), timeZone: utc), "03/15/2026")
        XCTAssertEqual(CardDate.iso.format(timeMillis: millis, locale: Locale(identifier: "en_US_POSIX"), timeZone: utc), "2026-03-15")
        let smart = CardDate.smart.format(timeMillis: millis, locale: Locale(identifier: "en_US_POSIX"), timeZone: utc)
        XCTAssertTrue(smart.contains("MAR 15"))
    }

    func testSmartTimeTodayFormatting() {
        let now: Int64 = 1_773_585_000_000
        let formatted = formatNoceanTime(timeMillis: now, nowMillis: now, locale: Locale(identifier: "en_US_POSIX"), timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertTrue(formatted.hasPrefix("TODAY "))
    }
}
