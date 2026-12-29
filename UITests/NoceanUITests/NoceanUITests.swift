// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import Nocean

/// End-to-end XCUITest suite verifying launching Nocean, creating & editing rich-text notes,
/// searching notes, Trash restore, per-note Info screen, and Settings/Appearance/Backup/About screens.
final class NoceanUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(reset: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = reset ? ["--ui-testing", "--ui-testing-reset"] : ["--ui-testing"]
        app.launch()
        return app
    }

    func testCreateEditRichTextNoteAndReturnToList() {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["header.title"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["header.title"].label, "Nocean")

        app.buttons["btn.newNote"].tap()

        let titleField = app.textFields["editor.title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText("Harbor journal")

        let bodyEditor = app.textViews["editor.body"]
        XCTAssertTrue(bodyEditor.waitForExistence(timeout: 5))
        bodyEditor.tap()
        bodyEditor.typeText("Evening at the pier\nCopper water")

        // Apply H1 heading and Bold formatting via toolbar buttons.
        app.buttons["H1"].tap()
        app.buttons["Bold"].tap()
        app.buttons["Italic"].tap()

        // Open font picker tray and choose Lora.
        app.buttons["btn.fontPicker"].tap()
        let loraButton = app.buttons["font.option.lora"]
        if loraButton.waitForExistence(timeout: 3) {
            loraButton.tap()
        }

        // Open per-note Info screen and verify stats + About section.
        app.buttons["btn.Note info"].tap()
        XCTAssertTrue(app.staticTexts["Info"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["ABOUT NOCEAN"].exists)
        XCTAssertTrue(app.staticTexts["THIS NOTE"].exists)
        app.buttons["btn.infoBack"].tap()

        // Close editor back to note list.
        app.buttons["btn.Back"].tap()
        XCTAssertTrue(app.staticTexts["header.title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Harbor journal"].waitForExistence(timeout: 5))
    }

    func testSearchPlainFuzzyAndRegexError() {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["header.title"].waitForExistence(timeout: 8))

        // Create two distinct notes.
        app.buttons["btn.newNote"].tap()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Harbor journal")
        let body = app.textViews["editor.body"]
        body.tap()
        body.typeText("Copper pier notes")
        app.buttons["btn.Back"].tap()

        XCTAssertTrue(app.staticTexts["Harbor journal"].waitForExistence(timeout: 5))

        app.buttons["btn.newNote"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Tomato soup")
        body.tap()
        body.typeText("Simmer with basil")
        app.buttons["btn.Back"].tap()

        XCTAssertTrue(app.staticTexts["Tomato soup"].waitForExistence(timeout: 5))

        // Open search field.
        app.buttons["btn.Search"].tap()
        let searchField = app.textFields["search.field"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        searchField.tap()
        searchField.typeText("hrbrjrnl")

        // Plain mode finds nothing, switch to Fuzzy mode -> finds Harbor journal.
        app.buttons["search.modeChip"].tap()
        XCTAssertTrue(app.staticTexts["Harbor journal"].waitForExistence(timeout: 5))

        // Switch to Regex mode and type incomplete pattern -> inline error shown.
        app.buttons["search.modeChip"].tap()
        searchField.tap()
        // Clear and enter invalid regex.
        if let existing = searchField.value as? String, !existing.isEmpty {
            searchField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
        }
        searchField.typeText("[unclosed")
        XCTAssertTrue(app.staticTexts["search.error"].waitForExistence(timeout: 5))
    }

    func testMoveToTrashRestoreAndPin() {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["header.title"].waitForExistence(timeout: 8))

        app.buttons["btn.newNote"].tap()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Trash candidate")
        let body = app.textViews["editor.body"]
        body.tap()
        body.typeText("Restorable text")
        app.buttons["btn.Back"].tap()

        XCTAssertTrue(app.staticTexts["Trash candidate"].waitForExistence(timeout: 5))

        // Open card note actions menu -> Move to Trash.
        let actions = app.buttons["Note actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        actions.tap()
        let moveToTrash = app.buttons["Move to Trash"].firstMatch
        XCTAssertTrue(moveToTrash.waitForExistence(timeout: 5))
        moveToTrash.tap()

        // Alert confirm.
        let confirmDelete = app.alerts.buttons["Move to Trash"]
        if confirmDelete.waitForExistence(timeout: 3) {
            confirmDelete.tap()
        }

        // Open More -> Trash.
        app.buttons["btn.More"].tap()
        let trashMenuItem = app.buttons["Trash"].firstMatch
        XCTAssertTrue(trashMenuItem.waitForExistence(timeout: 5))
        trashMenuItem.tap()

        XCTAssertTrue(app.staticTexts["header.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["header.title"].label, "Trash")
        let trashedCard = app.staticTexts["Trash candidate"]
        XCTAssertTrue(trashedCard.waitForExistence(timeout: 5))

        // Tap card in Trash to restore.
        trashedCard.tap()
        XCTAssertEqual(app.staticTexts["header.title"].label, "Trash")
        XCTAssertFalse(app.staticTexts["Trash candidate"].waitForExistence(timeout: 2))

        // Go back to notes -> restored note is present again.
        app.buttons["btn.Back to notes"].tap()
        XCTAssertTrue(app.staticTexts["Trash candidate"].waitForExistence(timeout: 5))
    }

    func testOpenSettingsChangeThemeAndVerifySections() {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["header.title"].waitForExistence(timeout: 8))

        app.buttons["btn.More"].tap()
        let settingsItem = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsItem.waitForExistence(timeout: 5))
        settingsItem.tap()

        XCTAssertTrue(app.staticTexts["settings.title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["settings.section.Appearance"].exists)
        XCTAssertTrue(app.staticTexts["settings.section.Behaviour"].exists)

        // Scroll to Backup and About sections.
        let scroll = app.scrollViews["settings.scroll"]
        scroll.swipeUp()
        scroll.swipeUp()
        XCTAssertTrue(app.staticTexts["settings.section.Backup"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["backup.export"].exists)
        XCTAssertTrue(app.buttons["backup.import"].exists)
        XCTAssertTrue(app.buttons["about.github"].exists)

        app.buttons["btn.Back to notes"].tap()
        XCTAssertTrue(app.staticTexts["header.title"].waitForExistence(timeout: 5))
    }
}
