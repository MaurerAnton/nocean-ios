// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import NoceanCore

/// Thorough tests for Nocean's rich-text span engine, attributed-string round-trips, and stats.
final class RichTextEngineTests: XCTestCase {

    func testToggleBoldSplitsMiddleAndMergesAdjacent() {
        let base = RichBody(text: "Hello world")
        let bolded = RichTextEngine.toggleBold(in: base, start: 0, end: 5)
        XCTAssertTrue(RichTextEngine.rangeFullyHas(bolded, type: "bold", start: 0, end: 5))
        XCTAssertFalse(RichTextEngine.rangeFullyHas(bolded, type: "bold", start: 6, end: 11))

        let whole = RichTextEngine.toggleBold(in: bolded, start: 5, end: 11)
        // [0,5] and [5,11] should merge into one [0,11] span.
        XCTAssertEqual(whole.spans.filter { $0.type == "bold" }.count, 1)
        XCTAssertEqual(whole.spans.first { $0.type == "bold" }, SpanData(type: "bold", start: 0, end: 11))

        // Toggling middle of bold splits it into left and right.
        let split = RichTextEngine.toggleBold(in: whole, start: 3, end: 8)
        let bolds = split.spans.filter { $0.type == "bold" }.sorted { $0.start < $1.start }
        XCTAssertEqual(bolds, [
            SpanData(type: "bold", start: 0, end: 3),
            SpanData(type: "bold", start: 8, end: 11)
        ])

        // Toggling full range clears bold completely.
        let cleared = RichTextEngine.toggleBold(in: whole, start: 0, end: 11)
        XCTAssertTrue(cleared.spans.filter { $0.type == "bold" }.isEmpty)
    }

    func testToggleItalicAndFontRemovalDefault() {
        var body = RichBody(text: "Styled paragraph")
        body = RichTextEngine.toggleItalic(in: body, start: 0, end: 6)
        XCTAssertTrue(RichTextEngine.rangeFullyHas(body, type: "italic", start: 0, end: 6))

        body = RichTextEngine.applyFont(in: body, start: 0, end: 16, fontId: "lora")
        XCTAssertEqual(RichTextEngine.fontAt(body, index: 2), "lora")
        XCTAssertEqual(RichTextEngine.fontAt(body, index: 15), "lora")

        // Applying default removes font span.
        body = RichTextEngine.applyFont(in: body, start: 0, end: 6, fontId: NoteFonts.defaultFontId)
        XCTAssertEqual(RichTextEngine.fontAt(body, index: 2), NoteFonts.defaultFontId)
        XCTAssertEqual(RichTextEngine.fontAt(body, index: 10), "lora")
    }

    func testHeadingParagraphNormalizationAndToggle() {
        var body = RichBody(text: "Heading line\nSecond line\nThird line")
        body = RichTextEngine.toggleHeading(in: body, level: 1, start: 0, end: 0)
        XCTAssertEqual(RichTextEngine.headingAt(body, pos: 3), 1)
        XCTAssertEqual(RichTextEngine.headingAt(body, pos: 15), 0)

        let paragraphs = RichTextEngine.readParagraphLevels(body)
        XCTAssertEqual(paragraphs.count, 3)
        XCTAssertEqual(paragraphs[0].level, 1)
        XCTAssertEqual(paragraphs[1].level, 0)

        // Toggling same level again clears it.
        body = RichTextEngine.toggleHeading(in: body, level: 1, start: 0, end: 0)
        XCTAssertEqual(RichTextEngine.headingAt(body, pos: 3), 0)

        // Toggling H2 across multiple paragraphs applies to all touched.
        body = RichTextEngine.toggleHeading(in: body, level: 2, start: 5, end: 18)
        let p2 = RichTextEngine.readParagraphLevels(body)
        XCTAssertEqual(p2[0].level, 2)
        XCTAssertEqual(p2[1].level, 2)
        XCTAssertEqual(p2[2].level, 0)
    }

    func testMediaOnlyParagraphNeverHasHeading() {
        let body = RichBody(
            text: MEDIA_CHAR_STRING,
            spans: [SpanData(type: "heading", start: 0, end: 1, value: "1")]
        )
        let paragraphs = RichTextEngine.readParagraphLevels(body)
        XCTAssertEqual(paragraphs.count, 1)
        XCTAssertEqual(paragraphs[0].level, 0)
    }

    func testInsertAndRemoveMedia() {
        let base = RichBody(text: "Before after")
        let inserted = RichTextEngine.insertMedia(
            in: base,
            atUTF16: 6,
            replaceEndUTF16: 6,
            kind: .image,
            fileName: "abc.png",
            label: "Sunset.png"
        )
        XCTAssertTrue(inserted.body.text.contains(MEDIA_CHAR_STRING))
        // Upstream insertMedia isolates media with newlines before and after.
        XCTAssertEqual(inserted.body.text, "Before\n\u{FFFC}\n after")
        let mediaSpan = inserted.body.spans.first { $0.type == "image" }
        XCTAssertEqual(mediaSpan?.value, "abc.png")
        XCTAssertEqual(mediaSpan?.label, "Sunset.png")
        XCTAssertEqual(inserted.cursor, 9)

        let removed = RichTextEngine.removeMedia(
            in: inserted.body,
            fileName: "abc.png",
            startUTF16: 7
        )
        // Removes the media char and its following newline, leaving the preceding newline.
        XCTAssertEqual(removed.text, "Before\n after")
        XCTAssertTrue(removed.spans.filter { $0.isMedia }.isEmpty)

        // Inserting at the start or after an existing newline does not duplicate a leading newline.
        let atNewline = RichTextEngine.insertMedia(
            in: RichBody(text: "Line\nEnd"),
            atUTF16: 5,
            replaceEndUTF16: 5,
            kind: .audio,
            fileName: "clip.m4a",
            label: "clip.m4a"
        )
        XCTAssertEqual(atNewline.body.text, "Line\n\u{FFFC}\nEnd")
    }

    func testFormatStateMatchesSelectionAndPending() {
        let body = RichBody(
            text: "Hello",
            spans: [
                SpanData(type: "bold", start: 0, end: 3),
                SpanData(type: "font", start: 0, end: 5, value: "caveat")
            ]
        )
        let stateCollapsed = RichTextEngine.formatState(for: body, start: 2, end: 2)
        XCTAssertTrue(stateCollapsed.bold)
        XCTAssertFalse(stateCollapsed.italic)
        XCTAssertEqual(stateCollapsed.fontId, "caveat")

        let stateSelection = RichTextEngine.formatState(for: body, start: 0, end: 5)
        XCTAssertFalse(stateSelection.bold)

        let statePending = RichTextEngine.formatState(
            for: body,
            start: 0,
            end: 5,
            pendingBold: true,
            pendingItalic: true,
            pendingFont: "oswald"
        )
        XCTAssertTrue(statePending.bold)
        XCTAssertTrue(statePending.italic)
        XCTAssertEqual(statePending.fontId, "oswald")
    }

    func testAttributedStringRoundTripPreservesBoldItalicHeadingFontAndMedia() {
        let body = RichBody(
            text: "Title\nBold Italic\u{FFFC}\nDone",
            spans: [
                SpanData(type: "heading", start: 0, end: 5, value: "1"),
                SpanData(type: "bold", start: 6, end: 10),
                SpanData(type: "italic", start: 11, end: 17),
                SpanData(type: "font", start: 6, end: 17, value: "lora"),
                SpanData(type: "image", start: 17, end: 18, value: "pic.png", label: "pic.png")
            ]
        )
        let attr = RichTextStyles.attributedString(from: body, baseFontSize: 17)
        let roundTripped = RichTextStyles.serializationOf(attributed: attr, baseFontSize: 17)

        XCTAssertEqual(roundTripped.text, body.text)
        XCTAssertTrue(roundTripped.spans.contains { $0.type == "heading" && $0.value == "1" && $0.start == 0 && $0.end == 5 })
        XCTAssertTrue(roundTripped.spans.contains { $0.type == "bold" && $0.start == 6 && $0.end == 10 })
        XCTAssertTrue(roundTripped.spans.contains { $0.type == "italic" && $0.start == 11 && $0.end == 17 })
        XCTAssertTrue(roundTripped.spans.contains { $0.type == "font" && $0.value == "lora" && $0.start == 6 && $0.end == 17 })
        XCTAssertTrue(roundTripped.spans.contains { $0.type == "image" && $0.value == "pic.png" && $0.start == 17 && $0.end == 18 })
    }

    func testComputeStats() {
        let body = RichBody(
            text: "Hello world\n\u{FFFC}\nSecond paragraph",
            spans: [
                SpanData(type: "heading", start: 0, end: 11),
                SpanData(type: "image", start: 12, end: 13, value: "a.jpg"),
                SpanData(type: "video", start: 12, end: 13, value: "b.mp4"),
                SpanData(type: "audio", start: 12, end: 13, value: "c.mp3")
            ]
        )
        let stats = RichTextEngine.computeStats(for: body)
        XCTAssertEqual(stats.words, 4) // Hello, world, Second, paragraph
        XCTAssertEqual(stats.paragraphs, 3)
        XCTAssertEqual(stats.headings, 1)
        XCTAssertEqual(stats.images, 1)
        XCTAssertEqual(stats.videos, 1)
        XCTAssertEqual(stats.audio, 1)
    }

    func testJSONBackwardCompatibilityDefaults() throws {
        // Legacy note JSON omitting pinned and deletedAt fields.
        let legacy = """
        {"id":"old-1","title":"Legacy","body":{"text":"Hello","spans":[{"type":"bold","start":0,"end":5}]},"createdAt":100,"updatedAt":200}
        """
        let decoded = try NoceanJSON.decodeString(Note.self, from: legacy)
        XCTAssertEqual(decoded.id, "old-1")
        XCTAssertFalse(decoded.pinned)
        XCTAssertNil(decoded.deletedAt)
        XCTAssertEqual(decoded.mediaCount, 0)
    }
}
