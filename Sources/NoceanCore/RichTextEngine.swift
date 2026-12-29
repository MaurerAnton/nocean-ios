// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import UIKit

/// Formatting state published by the rich-text editor toolbar, matching `RichEditText.FormatState`.
public struct FormatState: Equatable, Sendable {
    public var bold: Bool
    public var italic: Bool
    public var heading: Int
    public var fontId: String

    public init(
        bold: Bool = false,
        italic: Bool = false,
        heading: Int = 0,
        fontId: String = NoteFonts.defaultFontId
    ) {
        self.bold = bold
        self.italic = italic
        self.heading = heading
        self.fontId = fontId
    }
}

/// One paragraph slice within a body's UTF-16 offsets, matching `RichEditText.Paragraph`.
public struct ParagraphRange: Equatable, Sendable {
    public let start: Int
    public let end: Int
    public var level: Int

    public init(start: Int, end: Int, level: Int) {
        self.start = start
        self.end = end
        self.level = level
    }
}

/// Pure-Swift rich-text span manipulation engine mirroring every operation of `RichEditText.kt`.
/// Operates on `RichBody` using UTF-16 offsets so Android/Kotlin JSON span offsets map identically.
public enum RichTextEngine {

    /// Heading scale multipliers matching upstream `HeadingSpan`.
    public static func headingScale(for level: Int) -> CGFloat {
        switch level {
        case 1: return 1.75
        case 2: return 1.45
        default: return 1.2
        }
    }

    /// Sorts spans by `(start, type)`, matching upstream `RichEditText.body()`.
    public static func sortSpans(_ spans: [SpanData]) -> [SpanData] {
        spans.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.type < rhs.type
        }
    }

    /// Normalizes a body by removing invalid spans, tracking empty inline spans out when needed.
    public static func normalize(_ body: RichBody) -> RichBody {
        let len = body.text.utf16.count
        let valid = body.spans.filter { span in
            guard span.isValid(forUTF16Length: len) else { return false }
            switch span.type {
            case "bold", "italic", "font":
                return span.end > span.start
            case "heading":
                return true
            default:
                if let _ = span.mediaKind {
                    return span.value != nil && span.end == span.start + 1
                }
                return false
            }
        }
        return RichBody(text: body.text, spans: sortSpans(valid))
    }

    /// Checks if a span type is present covering the single UTF-16 unit at `index`.
    public static func hasSpanAt(_ body: RichBody, type: String, index: Int, value: String? = nil) -> Bool {
        guard index >= 0, index < body.text.utf16.count else { return false }
        return body.spans.contains { span in
            guard span.type == type else { return false }
            if let value = value, span.value != value { return false }
            return span.start <= index && span.end > index
        }
    }

    /// Gets the font id active at `index`, defaulting to `"default"`.
    public static func fontAt(_ body: RichBody, index: Int) -> String {
        guard index >= 0, index < body.text.utf16.count else { return NoteFonts.defaultFontId }
        if let span = body.spans.first(where: { $0.type == "font" && $0.start <= index && $0.end > index }),
           let value = span.value {
            return value
        }
        return NoteFonts.defaultFontId
    }

    /// Returns true if `[start, end)` is completely covered by one or more spans of `type`.
    public static func rangeFullyHas(_ body: RichBody, type: String, start: Int, end: Int) -> Bool {
        guard start < end else { return false }
        let ranges = body.spans
            .filter { $0.type == type }
            .map { ($0.start, $0.end) }
            .sorted { $0.0 < $1.0 }
        var covered = start
        for (a, b) in ranges {
            if a > covered { break }
            covered = max(covered, b)
        }
        return covered >= end
    }

    /// Removes all spans of `type` intersecting `[start, end)`, splitting spans extending beyond either edge.
    public static func removeRange(
        from body: RichBody,
        type: String,
        start: Int,
        end: Int,
        keepValue: ((SpanData) -> SpanData)? = nil
    ) -> RichBody {
        guard start < end else { return body }
        var result: [SpanData] = []
        result.reserveCapacity(body.spans.count + 2)
        for span in body.spans {
            guard span.type == type else {
                result.append(span)
                continue
            }
            if span.end <= start || span.start >= end {
                result.append(span)
                continue
            }
            let copy = keepValue ?? { $0 }
            if span.start < start {
                result.append(SpanData(
                    type: span.type,
                    start: span.start,
                    end: start,
                    value: copy(span).value,
                    label: copy(span).label
                ))
            }
            if span.end > end {
                result.append(SpanData(
                    type: span.type,
                    start: end,
                    end: span.end,
                    value: copy(span).value,
                    label: copy(span).label
                ))
            }
        }
        return RichBody(text: body.text, spans: result)
    }

    /// Merges touching spans of `type` around `[from, to)` when `same` returns true.
    public static func mergeAdjacent(
        in body: RichBody,
        type: String,
        from: Int,
        to: Int,
        same: (SpanData, SpanData) -> Bool
    ) -> RichBody {
        let len = body.text.utf16.count
        let windowStart = max(0, from - 1)
        let windowEnd = min(len, to + 1)
        let sorted = body.spans
            .filter { $0.type == type && $0.end >= windowStart && $0.start <= windowEnd }
            .sorted { $0.start < $1.start }

        var merged: [SpanData] = []
        for span in sorted {
            if let last = merged.last,
               span.start <= last.end,
               same(last, span) {
                let combined = SpanData(
                    type: last.type,
                    start: last.start,
                    end: max(last.end, span.end),
                    value: last.value,
                    label: last.label
                )
                merged[merged.count - 1] = combined
            } else {
                merged.append(span)
            }
        }

        let untouched = body.spans.filter { span in
            !(span.type == type && span.end >= windowStart && span.start <= windowEnd)
        }
        return RichBody(text: body.text, spans: untouched + merged)
    }

    /// Sets or clears an inline span (`bold` or `italic`) on `[start, end)`.
    public static func setInline(
        in body: RichBody,
        type: String,
        start: Int,
        end: Int,
        on: Bool
    ) -> RichBody {
        guard end > start else { return body }
        var updated = removeRange(from: body, type: type, start: start, end: end)
        if on {
            updated.spans.append(SpanData(type: type, start: start, end: end))
        }
        updated = mergeAdjacent(in: updated, type: type, from: start, to: end) { _, _ in true }
        return updated
    }

    /// Applies a font id across `[start, end)`.
    public static func applyFont(
        in body: RichBody,
        start: Int,
        end: Int,
        fontId: String
    ) -> RichBody {
        guard end > start else { return body }
        var updated = removeRange(from: body, type: "font", start: start, end: end)
        if fontId != NoteFonts.defaultFontId {
            updated.spans.append(SpanData(type: "font", start: start, end: end, value: fontId))
        }
        updated = mergeAdjacent(in: updated, type: "font", from: start, to: end) { a, b in
            a.value == b.value
        }
        return updated
    }

    /// Toggles bold on `[start, end)`. If the entire range is bold, turns it off; otherwise turns it on.
    public static func toggleBold(in body: RichBody, start: Int, end: Int) -> RichBody {
        guard end > start else { return body }
        let on = !rangeFullyHas(body, type: "bold", start: start, end: end)
        return setInline(in: body, type: "bold", start: start, end: end, on: on)
    }

    /// Toggles italic on `[start, end)`. If the entire range is italic, turns it off; otherwise turns it on.
    public static func toggleItalic(in body: RichBody, start: Int, end: Int) -> RichBody {
        guard end > start else { return body }
        let on = !rangeFullyHas(body, type: "italic", start: start, end: end)
        return setInline(in: body, type: "italic", start: start, end: end, on: on)
    }

    /// Reads heading levels for every paragraph in the body, matching upstream `readParagraphLevels`.
    public static func readParagraphLevels(_ body: RichBody) -> [ParagraphRange] {
        let ns = body.text as NSString
        let len = ns.length
        let headingRanges = body.spans
            .filter { $0.type == "heading" }
            .compactMap { span -> (Int, Int, Int)? in
                guard let raw = span.value, let level = Int(raw), (1...3).contains(level) else { return nil }
                return (span.start, span.end, level)
            }

        var out: [ParagraphRange] = []
        var start = 0
        while start <= len {
            let searchRange = NSRange(location: start, length: max(0, len - start))
            let nl = ns.range(of: "\n", options: [], range: searchRange).location
            let end = (nl == NSNotFound) ? len : nl
            let level = headingRanges.first(where: { ss, se, _ in
                ss <= end && se >= start && !(se == start && ss < start)
            })?.2 ?? 0
            let mediaOnly: Bool
            if end - start == 1, let scalar = UnicodeScalar(ns.character(at: start)),
               scalar == UnicodeScalar(0xFFFC) {
                mediaOnly = true
            } else {
                mediaOnly = false
            }
            out.append(ParagraphRange(start: start, end: end, level: mediaOnly ? 0 : level))
            if nl == NSNotFound { break }
            start = nl + 1
        }
        return out
    }

    /// Fast heading level lookup at `pos` without walking the entire document.
    public static func headingAt(_ body: RichBody, pos: Int) -> Int {
        let ns = body.text as NSString
        let len = ns.length
        let safePos = min(max(pos, 0), len)
        let start: Int
        if safePos <= 0 {
            start = 0
        } else {
            let searchRange = NSRange(location: 0, length: safePos)
            let lastNL = ns.range(of: "\n", options: [.backwards], range: searchRange).location
            start = (lastNL == NSNotFound) ? 0 : lastNL + 1
        }
        let endRange = NSRange(location: safePos, length: len - safePos)
        let nextNL = ns.range(of: "\n", options: [], range: endRange).location
        let end = (nextNL == NSNotFound) ? len : nextNL
        return body.spans.first(where: { span in
            guard span.type == "heading" else { return false }
            return span.start <= end && span.end >= start && !(span.end == start && span.start < start)
        }).flatMap { $0.value }.flatMap(Int.init) ?? 0
    }

    /// Replaces heading spans with the supplied paragraph levels, preserving media-only rules.
    public static func writeParagraphLevels(_ body: RichBody, paragraphs: [ParagraphRange]) -> RichBody {
        let existing = body.spans.filter { $0.type == "heading" }
        let active = paragraphs.filter { $0.level > 0 }
        let unchanged = existing.count == active.count && active.allSatisfy { p in
            existing.contains { span in
                span.start == p.start && span.end == p.end && span.value == String(p.level)
            }
        }
        if unchanged { return body }
        let nonHeadings = body.spans.filter { $0.type != "heading" }
        let headings = active.map { p in
            SpanData(type: "heading", start: p.start, end: p.end, value: String(p.level))
        }
        return RichBody(text: body.text, spans: sortSpans(nonHeadings + headings))
    }

    /// Applies or clears heading `level` for every paragraph touched by `[start, end)`.
    /// If every touched paragraph already has `level`, clears them to 0.
    public static func toggleHeading(in body: RichBody, level: Int, start: Int, end: Int) -> RichBody {
        let paragraphs = readParagraphLevels(body)
        let touched = paragraphs.filter { $0.end >= start && $0.start <= end }
        let newLevel = (!touched.isEmpty && touched.allSatisfy { $0.level == level }) ? 0 : level
        let updated = paragraphs.map { p -> ParagraphRange in
            if p.end >= start && p.start <= end {
                return ParagraphRange(start: p.start, end: p.end, level: newLevel)
            }
            return p
        }
        return writeParagraphLevels(body, paragraphs: updated)
    }

    /// Inserts an inline media placeholder with newline isolation, matching `RichEditText.insertMedia`.
    /// Returns the updated body and the cursor UTF-16 offset immediately after insertion.
    public static func insertMedia(
        in body: RichBody,
        atUTF16 start: Int,
        replaceEndUTF16 end: Int,
        kind: MediaKind,
        fileName: String,
        label: String?
    ) -> (body: RichBody, cursor: Int) {
        let ns = body.text as NSString
        let len = ns.length
        let s = min(max(start, 0), len)
        let e = min(max(end, s), len)

        var insertion = ""
        if s > 0 {
            let prev = ns.character(at: s - 1)
            if prev != 0x000A {
                insertion += "\n"
            }
        }
        let mediaStartInInsert = (insertion as NSString).length
        insertion += MEDIA_CHAR_STRING + "\n"
        let insertLen = (insertion as NSString).length
        let insertedMediaStart = s + mediaStartInInsert

        let delta = insertLen - (e - s)
        let shiftedSpans = shiftSpans(body.spans, editStart: s, replacedLength: e - s, insertedLength: insertLen)

        let newText = ns.replacingCharacters(in: NSRange(location: s, length: e - s), with: insertion)
        let mediaSpan = SpanData(type: kind.typeName, start: insertedMediaStart, end: insertedMediaStart + 1, value: fileName, label: label)
        let newBody = normalize(RichBody(text: newText, spans: shiftedSpans + [mediaSpan]))
        let cursor = min(s + insertLen, len + delta)
        return (newBody, cursor)
    }

    /// Removes a media span and a following newline if present, matching `RichEditText.removeMedia`.
    public static func removeMedia(in body: RichBody, fileName: String, startUTF16: Int) -> RichBody {
        let ns = body.text as NSString
        let len = ns.length
        guard startUTF16 >= 0, startUTF16 < len else { return body }
        let mediaSpan = body.spans.first { span in
            span.isMedia && span.value == fileName && span.start == startUTF16
        }
        guard let media = mediaSpan else { return body }
        var end = media.end
        if end < len, ns.character(at: end) == 0x000A {
            end += 1
        }
        let deleteRange = NSRange(location: media.start, length: end - media.start)
        let newText = ns.replacingCharacters(in: deleteRange, with: "")
        let remaining = body.spans.filter { $0 != media }
        let adjusted = shiftSpansAfterDeletion(remaining, deleteStart: media.start, deleteEnd: end)
        return normalize(RichBody(text: newText, spans: adjusted))
    }

    /// Shifts existing span offsets when replacing `[editStart, editStart + replacedLength)` with `insertedLength`.
    public static func shiftSpans(
        _ spans: [SpanData],
        editStart: Int,
        replacedLength: Int,
        insertedLength: Int
    ) -> [SpanData] {
        let editEnd = editStart + replacedLength
        let delta = insertedLength - replacedLength
        return spans.compactMap { span in
            if span.end <= editStart {
                return span
            }
            if span.start >= editEnd {
                return SpanData(
                    type: span.type,
                    start: span.start + delta,
                    end: span.end + delta,
                    value: span.value,
                    label: span.label
                )
            }
            if span.type == "heading" {
                let newEnd = max(span.start, span.end + delta)
                return SpanData(type: span.type, start: span.start, end: newEnd, value: span.value, label: span.label)
            }
            // Inline/media span inside replaced region is overwritten.
            return nil
        }
    }

    private static func shiftSpansAfterDeletion(_ spans: [SpanData], deleteStart: Int, deleteEnd: Int) -> [SpanData] {
        let delta = deleteEnd - deleteStart
        return spans.compactMap { span in
            if span.end <= deleteStart {
                return span
            }
            if span.start >= deleteEnd {
                return SpanData(
                    type: span.type,
                    start: span.start - delta,
                    end: span.end - delta,
                    value: span.value,
                    label: span.label
                )
            }
            // Overlapping span: clamp or drop if empty.
            let newStart = span.start < deleteStart ? span.start : deleteStart
            let newEnd = span.end > deleteEnd ? span.end - delta : deleteStart
            if span.type == "heading" {
                return SpanData(type: span.type, start: newStart, end: max(newStart, newEnd), value: span.value, label: span.label)
            }
            if newEnd > newStart {
                return SpanData(type: span.type, start: newStart, end: newEnd, value: span.value, label: span.label)
            }
            return nil
        }
    }

    /// Computes toolbar `FormatState` for a given selection range.
    public static func formatState(for body: RichBody, start: Int, end: Int, pendingBold: Bool? = nil, pendingItalic: Bool? = nil, pendingFont: String? = nil) -> FormatState {
        let collapsed = start == end
        let bold: Bool
        if let pending = pendingBold {
            bold = pending
        } else if collapsed {
            bold = hasSpanAt(body, type: "bold", index: start - 1)
        } else {
            bold = rangeFullyHas(body, type: "bold", start: start, end: end)
        }
        let italic: Bool
        if let pending = pendingItalic {
            italic = pending
        } else if collapsed {
            italic = hasSpanAt(body, type: "italic", index: start - 1)
        } else {
            italic = rangeFullyHas(body, type: "italic", start: start, end: end)
        }
        let fontId = pendingFont ?? fontAt(body, index: collapsed ? start - 1 : start)
        return FormatState(
            bold: bold,
            italic: italic,
            heading: headingAt(body, pos: start),
            fontId: fontId
        )
    }

    /// Computes note statistics matching upstream `InfoScreen.NoteStats`.
    public static func computeStats(for body: RichBody) -> NoteStats {
        let plain = body.text.replacingOccurrences(of: MEDIA_CHAR_STRING, with: " ")
        let words = plain.split(whereSeparator: { $0.isWhitespace }).count
        let characters = plain.filter { !$0.isWhitespace }.count
        let paragraphs = body.text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .count
        let headings = body.spans.filter { $0.type == "heading" }.count
        let media = body.spans.compactMap { MediaKind.fromTypeName($0.type) }
        let images = media.filter { $0 == .image }.count
        let videos = media.filter { $0 == .video }.count
        let audio = media.filter { $0 == .audio }.count
        return NoteStats(
            words: words,
            characters: characters,
            paragraphs: paragraphs,
            headings: headings,
            images: images,
            videos: videos,
            audio: audio
        )
    }
}

/// Aggregated statistics for a note displayed in `InfoScreen`.
public struct NoteStats: Equatable, Sendable {
    public let words: Int
    public let characters: Int
    public let paragraphs: Int
    public let headings: Int
    public let images: Int
    public let videos: Int
    public let audio: Int

    public init(words: Int, characters: Int, paragraphs: Int, headings: Int, images: Int, videos: Int, audio: Int) {
        self.words = words
        self.characters = characters
        self.paragraphs = paragraphs
        self.headings = headings
        self.images = images
        self.videos = videos
        self.audio = audio
    }
}
