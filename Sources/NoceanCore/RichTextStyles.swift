// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import UIKit

/// Custom `NSTextAttachment` representing an inline image, video, or audio item.
public final class MediaAttachment: NSTextAttachment {
    public let kind: MediaKind
    public let fileName: String
    public let label: String?
    public let renderKey: String

    public init(kind: MediaKind, fileName: String, label: String?, image: UIImage) {
        self.kind = kind
        self.fileName = fileName
        self.label = label
        self.renderKey = "\(kind.rawValue):\(fileName):\(label ?? "")"
        super.init(data: nil, ofType: nil)
        self.image = image
        self.bounds = CGRect(origin: .zero, size: image.size)
    }

    required init?(coder: NSCoder) {
        self.kind = .image
        self.fileName = ""
        self.label = nil
        self.renderKey = ""
        super.init(coder: coder)
    }
}

/// Explicit custom attributes attached alongside `UIFont` so rich text round-trips preserve
/// every Nocean span (`bold`, `italic`, `font`, `heading`, media) even when a custom font lacks
/// native bold/italic faces.
public extension NSAttributedString.Key {
    static let noceanBold = NSAttributedString.Key("app.auriel.nocean.bold")
    static let noceanItalic = NSAttributedString.Key("app.auriel.nocean.italic")
    static let noceanFontId = NSAttributedString.Key("app.auriel.nocean.fontId")
}

/// Converts `RichBody` to/from `NSAttributedString` using Nocean's exact span model,
/// bundled Google Fonts, heading scales (1.75 / 1.45 / 1.2), bold/italic traits, and inline media attachments.
public enum RichTextStyles {

    public static let lineSpacing: CGFloat = 6

    /// Default paragraph style used in the rich-text editor.
    public static func baseParagraphStyle() -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        return style
    }

    /// Builds an `NSAttributedString` from `RichBody`, matching how upstream `RichEditText.setBody` applies spans.
    public static func attributedString(
        from body: RichBody,
        baseFontSize: CGFloat = 17,
        textColor: UIColor = .label,
        darkMedia: Bool = false,
        accentColor: UIColor = UIColor(red: 0x0F / 255.0, green: 0x62 / 255.0, blue: 0xFE / 255.0, alpha: 1),
        mediaWidth: CGFloat = 320,
        mediaImageProvider: ((MediaKind, String, String?) -> UIImage?)? = nil
    ) -> NSAttributedString {
        let mutable = NSMutableAttributedString(string: body.text)
        let len = mutable.length
        let paragraph = baseParagraphStyle()

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: NoteFonts.uiFont(id: NoteFonts.defaultFontId, size: baseFontSize),
            .foregroundColor: textColor,
            .paragraphStyle: paragraph,
            .noceanBold: false,
            .noceanItalic: false,
            .noceanFontId: NoteFonts.defaultFontId
        ]
        mutable.addAttributes(baseAttrs, range: NSRange(location: 0, length: len))

        let validSpans = body.spans.filter { $0.isValid(forUTF16Length: len) }

        // Compute bold/italic coverage per UTF-16 offset so font + heading spans preserve them.
        let boldSpans = validSpans.filter { $0.type == "bold" && $0.end > $0.start }
        let italicSpans = validSpans.filter { $0.type == "italic" && $0.end > $0.start }
        let fontSpans = validSpans.filter { $0.type == "font" && $0.end > $0.start && NoteFonts.isValidEditorFont($0.value) }
        let headingSpans = validSpans.filter { span in
            guard span.type == "heading", let raw = span.value, let lvl = Int(raw), (1...3).contains(lvl) else { return false }
            return true
        }
        let mediaSpans = validSpans.filter { span in
            guard span.mediaKind != nil, span.value != nil, span.end == span.start + 1 else { return false }
            return span.start < len
        }

        // Apply heading fonts first (scale + bold), then font spans, preserving bold/italic.
        for span in headingSpans {
            let level = Int(span.value ?? "3") ?? 3
            let scale = RichTextEngine.headingScale(for: level)
            let size = baseFontSize * scale
            let range = NSRange(location: span.start, length: span.end - span.start)
            let font = NoteFonts.uiFont(id: NoteFonts.defaultFontId, size: size, bold: true, italic: false)
            mutable.addAttribute(.font, value: font, range: range)
        }

        for span in fontSpans {
            let fontId = span.value ?? NoteFonts.defaultFontId
            let range = NSRange(location: span.start, length: span.end - span.start)
            let headingLevel = RichTextEngine.headingAt(body, pos: span.start)
            let scale = headingLevel > 0 ? RichTextEngine.headingScale(for: headingLevel) : 1.0
            let size = baseFontSize * scale
            let isBold = headingLevel > 0 || boldSpans.contains { $0.start <= span.start && $0.end >= span.end }
            let isItalic = italicSpans.contains { $0.start <= span.start && $0.end >= span.end }
            let font = NoteFonts.uiFont(id: fontId, size: size, bold: isBold, italic: isItalic)
            mutable.addAttributes([
                .font: font,
                .noceanFontId: fontId
            ], range: range)
        }

        // Apply bold and italic traits spanning across ranges (including across font boundaries).
        for span in boldSpans {
            let range = NSRange(location: span.start, length: span.end - span.start)
            mutable.addAttribute(.noceanBold, value: true, range: range)
            applyTrait(.traitBold, to: mutable, range: range, baseFontSize: baseFontSize)
        }
        for span in italicSpans {
            let range = NSRange(location: span.start, length: span.end - span.start)
            mutable.addAttribute(.noceanItalic, value: true, range: range)
            applyTrait(.traitItalic, to: mutable, range: range, baseFontSize: baseFontSize)
        }

        // Replace each MEDIA_CHAR with an NSTextAttachment carrying media metadata.
        for span in mediaSpans.reversed() {
            guard let kind = span.mediaKind, let fileName = span.value else { continue }
            let image = mediaImageProvider?(kind, fileName, span.label)
                ?? MediaRenderer.placeholderImage(kind: kind, width: mediaWidth, dark: darkMedia, accent: accentColor)
            let attachment = MediaAttachment(kind: kind, fileName: fileName, label: span.label, image: image)
            let attachmentString = NSMutableAttributedString(attachment: attachment)
            attachmentString.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: attachmentString.length))
            let range = NSRange(location: span.start, length: min(1, len - span.start))
            mutable.replaceCharacters(in: range, with: attachmentString)
        }

        return mutable
    }

    /// Extracts all `MediaAttachment` ranges from an attributed string for tap hit-testing or refresh.
    public static func mediaAttachments(in attributed: NSAttributedString) -> [(attachment: MediaAttachment, range: NSRange)] {
        var result: [(MediaAttachment, NSRange)] = []
        var index = 0
        while index < attributed.length {
            var effective = NSRange(location: index, length: 1)
            if let att = attributed.attribute(.attachment, at: index, effectiveRange: &effective) as? MediaAttachment {
                result.append((att, effective))
                index = max(index + 1, effective.location + effective.length)
            } else {
                index += max(1, effective.length)
            }
        }
        return result
    }

    /// Serializes an `NSAttributedString` back to `RichBody`, preserving all bold, italic, font, heading, and media spans.
    public static func serializationOf(
        attributed: NSAttributedString,
        baseFontSize: CGFloat = 17
    ) -> RichBody {
        let plainText = attributed.string
        let len = attributed.length
        var spans: [SpanData] = []
        var occupiedMediaStarts: Set<Int> = []

        attributed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: len)) { value, range, _ in
            if let att = value as? MediaAttachment {
                occupiedMediaStarts.insert(range.location)
                spans.append(SpanData(type: att.kind.typeName, start: range.location, end: range.location + 1, value: att.fileName, label: att.label))
            }
        }

        // Detect bold/italic via symbolic traits and custom fonts.
        var currentBoldStart: Int?
        var currentItalicStart: Int?
        var currentFontId: String?
        var currentFontStart: Int?
        var currentHeadingLevel: Int = 0
        var currentHeadingStart: Int?

        func flushBold(_ end: Int) {
            if let start = currentBoldStart, end > start {
                spans.append(SpanData(type: "bold", start: start, end: end))
            }
            currentBoldStart = nil
        }
        func flushItalic(_ end: Int) {
            if let start = currentItalicStart, end > start {
                spans.append(SpanData(type: "italic", start: start, end: end))
            }
            currentItalicStart = nil
        }
        func flushFont(_ end: Int) {
            if let start = currentFontStart, let id = currentFontId, id != NoteFonts.defaultFontId, end > start {
                spans.append(SpanData(type: "font", start: start, end: end, value: id))
            }
            currentFontStart = nil
            currentFontId = nil
        }

        let ns = plainText as NSString
        var idx = 0
        while idx < len {
            if occupiedMediaStarts.contains(idx) {
                flushBold(idx)
                flushItalic(idx)
                flushFont(idx)
                if let start = currentHeadingStart, idx > start, currentHeadingLevel > 0 {
                    spans.append(SpanData(type: "heading", start: start, end: idx, value: String(currentHeadingLevel)))
                }
                currentHeadingStart = nil
                currentHeadingLevel = 0
                idx += 1
                continue
            }
            let attrs = attributed.attributes(at: idx, effectiveRange: nil)
            let font = attrs[.font] as? UIFont
            let isMediaChar = false

            let explicitBold = attrs[.noceanBold] as? Bool
            let explicitItalic = attrs[.noceanItalic] as? Bool
            let explicitFontId = attrs[.noceanFontId] as? String

            let isBold = explicitBold ?? (font.map { NoteFonts.isBold($0) } ?? false)
            let isItalic = explicitItalic ?? (font.map { NoteFonts.isItalic($0) } ?? false)
            let matchedFontId = explicitFontId ?? matchNoteFontId(font: font)
            let isNewline = UnicodeScalar(ns.character(at: idx)) == "\n"

            // Heading detection: font size relative to baseFontSize >= 1.15x.
            let headingLevel: Int
            if let size = font?.pointSize, !isMediaChar {
                let ratio = size / max(baseFontSize, 1)
                if ratio >= 1.62 { headingLevel = 1 }
                else if ratio >= 1.34 { headingLevel = 2 }
                else if ratio >= 1.12 { headingLevel = 3 }
                else { headingLevel = 0 }
            } else {
                headingLevel = 0
            }

            if isBold {
                if currentBoldStart == nil { currentBoldStart = idx }
            } else {
                flushBold(idx)
            }
            if isItalic {
                if currentItalicStart == nil { currentItalicStart = idx }
            } else {
                flushItalic(idx)
            }

            if let fid = matchedFontId, fid != NoteFonts.defaultFontId {
                if currentFontId != fid {
                    flushFont(idx)
                    currentFontId = fid
                    currentFontStart = idx
                }
            } else {
                flushFont(idx)
            }

            if headingLevel > 0 && !isNewline {
                if currentHeadingLevel != headingLevel {
                    if let start = currentHeadingStart, idx > start {
                        spans.append(SpanData(type: "heading", start: start, end: idx, value: String(currentHeadingLevel)))
                    }
                    currentHeadingLevel = headingLevel
                    currentHeadingStart = idx
                }
            } else {
                if let start = currentHeadingStart, idx > start, currentHeadingLevel > 0 {
                    spans.append(SpanData(type: "heading", start: start, end: idx, value: String(currentHeadingLevel)))
                }
                currentHeadingStart = nil
                currentHeadingLevel = 0
            }

            idx += 1
        }

        flushBold(len)
        flushItalic(len)
        flushFont(len)
        if let start = currentHeadingStart, len > start, currentHeadingLevel > 0 {
            spans.append(SpanData(type: "heading", start: start, end: len, value: String(currentHeadingLevel)))
        }

        return RichTextEngine.normalize(RichBody(text: plainText, spans: spans))
    }

    private static func matchNoteFontId(font: UIFont?) -> String? {
        guard let font = font else { return nil }
        let ps = font.fontName.lowercased()
        for item in NoteFonts.all where !item.isSystem {
            if let expected = item.postScriptName?.lowercased(), ps.hasPrefix(expected) {
                return item.id
            }
            if let family = item.familyName?.lowercased(), ps.contains(family.replacingOccurrences(of: " ", with: "")) {
                return item.id
            }
            if ps.contains(item.id.lowercased()) {
                return item.id
            }
        }
        return NoteFonts.defaultFontId
    }

    private static func applyTrait(
        _ trait: UIFontDescriptor.SymbolicTraits,
        to mutable: NSMutableAttributedString,
        range: NSRange,
        baseFontSize: CGFloat
    ) {
        guard range.length > 0, range.location >= 0, range.location + range.length <= mutable.length else { return }
        mutable.enumerateAttribute(.font, in: range, options: []) { value, subRange, _ in
            let existing = value as? UIFont
            let size = existing?.pointSize ?? baseFontSize
            let existingBold = (mutable.attribute(.noceanBold, at: subRange.location, effectiveRange: nil) as? Bool)
                ?? (existing.map { NoteFonts.isBold($0) } ?? false)
            let existingItalic = (mutable.attribute(.noceanItalic, at: subRange.location, effectiveRange: nil) as? Bool)
                ?? (existing.map { NoteFonts.isItalic($0) } ?? false)
            let wantBold = existingBold || trait.contains(.traitBold)
            let wantItalic = existingItalic || trait.contains(.traitItalic)

            let explicitId = mutable.attribute(.noceanFontId, at: subRange.location, effectiveRange: nil) as? String
            var resolvedId = explicitId ?? NoteFonts.defaultFontId
            if explicitId == nil, let existing = existing {
                let matched = matchNoteFontId(font: existing) ?? NoteFonts.defaultFontId
                if matched != NoteFonts.defaultFontId {
                    resolvedId = matched
                }
            }
            let updatedFont = NoteFonts.uiFont(id: resolvedId, size: size, bold: wantBold, italic: wantItalic)
            mutable.addAttribute(.font, value: updatedFont, range: subRange)
        }
    }
}
