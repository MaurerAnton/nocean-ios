// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import NoceanCore

/// Tests for Plain, Fuzzy, and Regex search modes, ranking, and inline regex error surfacing.
final class NoteSearchTests: XCTestCase {

    private let harbor = Note(
        id: "harbor",
        title: "Harbor journal",
        body: RichBody(text: "Evening at the pier, copper water."),
        createdAt: 10,
        updatedAt: 30
    )
    private let recipe = Note(
        id: "recipe",
        title: "Tomato soup",
        body: RichBody(text: "Simmer slowly with garlic and basil."),
        createdAt: 20,
        updatedAt: 20
    )
    private let pinnedNotes = Note(
        id: "pinned",
        title: "Pinned checklist",
        body: RichBody(text: "Harbor photos and receipts"),
        createdAt: 5,
        updatedAt: 5,
        pinned: true
    )

    private var sample: [Note] { [pinnedNotes, harbor, recipe] }

    func testBlankQueryReturnsAllNotesInOrder() {
        let result = searchNotes(notes: sample, query: "   ", mode: .plain)
        XCTAssertEqual(result.notes, sample)
        XCTAssertNil(result.error)
    }

    func testPlainCaseInsensitiveSubstring() {
        let result = searchNotes(notes: sample, query: "HARBOR", mode: .plain)
        XCTAssertEqual(result.notes.map(\.id), ["pinned", "harbor"])

        let bodyHit = searchNotes(notes: sample, query: "garlic", mode: .plain)
        XCTAssertEqual(bodyHit.notes.map(\.id), ["recipe"])
    }

    func testFuzzySubsequenceFindsHarborJournalAndRespectsPinAndTitleBonus() {
        // Upstream example: `hrbrjrnl` finds Harbor journal.
        let result = searchNotes(notes: sample, query: "hrbrjrnl", mode: .fuzzy)
        XCTAssertEqual(result.notes.map(\.id), ["harbor"])

        // Fuzzy match with pinned note still keeps pinned first.
        let pinnedHit = searchNotes(notes: sample, query: "hrbr", mode: .fuzzy)
        XCTAssertEqual(pinnedHit.notes.map(\.id), ["pinned", "harbor"])

        // Title hit scores higher than body-only hit when unpinned.
        let unpinned = [harbor, recipe]
        let titleRanked = searchNotes(notes: unpinned, query: "soup", mode: .fuzzy)
        XCTAssertEqual(titleRanked.notes.map(\.id), ["recipe"])
    }

    func testRegexModeMatchesCaseInsensitiveAndReportsIncompletePattern() {
        let valid = searchNotes(notes: sample, query: "tomato|copper", mode: .regex)
        XCTAssertEqual(Set(valid.notes.map(\.id)), ["harbor", "recipe"])
        XCTAssertNil(valid.error)

        let invalid = searchNotes(notes: sample, query: "[unclosed", mode: .regex)
        XCTAssertTrue(invalid.notes.isEmpty)
        XCTAssertEqual(invalid.error, "Invalid pattern")
    }

    func testModeCyclingAndPersistence() {
        let mode = NoteSearchMode.plain
        XCTAssertEqual(mode.next(), .fuzzy)
        XCTAssertEqual(mode.next().next(), .regex)
        XCTAssertEqual(mode.next().next().next(), .plain)

        let suite = "nocean.search.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SearchModeStore(defaults: defaults, prefix: "s.")
        XCTAssertEqual(store.mode, .plain)
        store.cycle()
        store.cycle()
        XCTAssertEqual(store.mode, .regex)

        let reloaded = SearchModeStore(defaults: defaults, prefix: "s.")
        XCTAssertEqual(reloaded.mode, .regex)
    }
}
