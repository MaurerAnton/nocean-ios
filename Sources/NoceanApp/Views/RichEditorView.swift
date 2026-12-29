// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import UIKit
import NoceanCore

/// Imperative bridge exposed to `EditorScreen` for formatting, media, body access, and focus.
final class RichEditorController {
    weak var textView: RichEditorTextView?

    func setBody(_ body: RichBody) {
        textView?.setBody(body)
    }

    func body() -> RichBody {
        textView?.body() ?? RichBody()
    }

    func toggleBold() {
        textView?.toggleBold()
    }

    func toggleItalic() {
        textView?.toggleItalic()
    }

    func setFont(_ fontId: String) {
        textView?.setFont(fontId)
    }

    func toggleHeading(_ level: Int) {
        textView?.toggleHeading(level)
    }

    func insertMedia(kind: MediaKind, fileName: String, label: String?) {
        textView?.insertMedia(kind: kind, fileName: fileName, label: label)
    }

    func removeMedia(fileName: String, startUTF16: Int) {
        textView?.removeMedia(fileName: fileName, startUTF16: startUTF16)
    }

    func focusAndShowKeyboard() {
        textView?.focusAndShowKeyboard()
    }

    func dismissKeyboard() {
        textView?.resignFirstResponder()
    }
}

/// Custom `UITextView` implementing Nocean's span-based rich text editing model:
/// bold, italic, per-range bundled fonts, paragraph headings (H1–H3), and inline media attachments.
final class RichEditorTextView: UITextView, UITextViewDelegate, UIGestureRecognizerDelegate {

    var onFormatStateChanged: ((FormatState) -> Void)?
    var onUserEdit: (() -> Void)?
    var onMediaClick: ((MediaAttachment, Int) -> Void)?
    var resolveMediaFile: ((String) -> URL)?

    var baseFontSize: CGFloat = 17 {
        didSet {
            if oldValue != baseFontSize {
                reapplyBaseFontSize()
            }
        }
    }

    var darkMedia: Bool = false
    var accentColor: UIColor = UIColor(red: 0x0F / 255.0, green: 0x62 / 255.0, blue: 0xFE / 255.0, alpha: 1)
    var textColorOverride: UIColor = .label
    var placeholderText: String = "Start writing…" {
        didSet { setNeedsLayout() }
    }

    private var loading = false
    private var inTextChange = false
    private var skipTypingStyles = false
    private var pendingBold: Bool?
    private var pendingItalic: Bool?
    private var pendingFont: String?
    private var lastState: FormatState?

    private var pendingTypingBold = false
    private var pendingTypingItalic = false
    private var pendingTypingFont = NoteFonts.defaultFontId
    private var changedRange: NSRange = NSRange(location: 0, length: 0)

    private lazy var mediaTapRecognizer: UITapGestureRecognizer = {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        return tap
    }()

    private let placeholderLabel: UILabel = {
        let lbl = UILabel()
        lbl.numberOfLines = 0
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.isAccessibilityElement = false
        return lbl
    }()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        backgroundColor = .clear
        delegate = self
        isEditable = true
        isSelectable = true
        isScrollEnabled = true
        alwaysBounceVertical = true
        autocapitalizationType = .sentences
        autocorrectionType = .yes
        spellCheckingType = .default
        keyboardDismissMode = .interactive
        textContainerInset = UIEdgeInsets(top: 8, left: 20, bottom: 120, right: 20)
        adjustsFontForContentSizeCategory = false
        typingAttributes = baseAttributes(font: NoteFonts.uiFont(id: NoteFonts.defaultFontId, size: baseFontSize))
        addGestureRecognizer(mediaTapRecognizer)
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor, constant: 12),
            placeholderLabel.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor, constant: -12),
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
        ])
        accessibilityIdentifier = "editor.body"
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeholderLabel.font = NoteFonts.uiFont(id: NoteFonts.defaultFontId, size: baseFontSize)
        placeholderLabel.textColor = textColorOverride.withAlphaComponent(0.45)
        placeholderLabel.isHidden = !text.isEmpty || loading
    }

    // MARK: - Public API

    func setBody(_ body: RichBody) {
        loading = true
        let savedSelection = selectedRange
        let width = max(240, bounds.width - textContainerInset.left - textContainerInset.right)
        let attributed = RichTextStyles.attributedString(
            from: body,
            baseFontSize: baseFontSize,
            textColor: textColorOverride,
            darkMedia: darkMedia,
            accentColor: accentColor,
            mediaWidth: width
        )
        attributedText = attributed
        typingAttributes = baseAttributes(font: NoteFonts.uiFont(id: NoteFonts.defaultFontId, size: baseFontSize))
        if savedSelection.location <= attributed.length {
            selectedRange = NSRange(location: savedSelection.location, length: min(savedSelection.length, attributed.length - savedSelection.location))
        }
        loading = false
        pendingBold = nil
        pendingItalic = nil
        pendingFont = nil
        placeholderLabel.isHidden = !text.isEmpty
        publishState()
        loadMediaPreviewsAsync(width: width)
    }

    /// Restores a body while placing the caret at an explicit UTF-16 cursor offset.
    func setBody(_ body: RichBody, cursorUTF16: Int) {
        loading = true
        let width = max(240, bounds.width - textContainerInset.left - textContainerInset.right)
        let attributed = RichTextStyles.attributedString(
            from: body,
            baseFontSize: baseFontSize,
            textColor: textColorOverride,
            darkMedia: darkMedia,
            accentColor: accentColor,
            mediaWidth: width
        )
        attributedText = attributed
        let clamped = min(max(cursorUTF16, 0), attributed.length)
        selectedRange = NSRange(location: clamped, length: 0)
        loading = false
        pendingBold = nil
        pendingItalic = nil
        pendingFont = nil
        placeholderLabel.isHidden = !text.isEmpty
        publishState()
        loadMediaPreviewsAsync(width: width)
    }

    func body() -> RichBody {
        RichTextStyles.serializationOf(attributed: attributedText, baseFontSize: baseFontSize)
    }

    func toggleBold() {
        toggleInlineTrait(.traitBold, isBold: true)
    }

    func toggleItalic() {
        toggleInlineTrait(.traitItalic, isBold: false)
    }

    func setFont(_ fontId: String) {
        let range = selectedRange
        if range.length == 0 {
            pendingFont = fontId
            publishState()
            return
        }
        applyFontToRange(range, fontId: fontId)
        onUserEdit?()
        publishState()
    }

    func toggleHeading(_ level: Int) {
        let range = selectedRange
        let start = range.location
        let end = range.location + range.length
        let serialized = body()

        // Paragraphs touched by selection (collapsed caret touches paragraph containing cursor).
        let paragraphs = RichTextEngine.readParagraphLevels(serialized)
        let touched = paragraphs.filter { $0.end >= start && $0.start <= end }
        let newLevel = (!touched.isEmpty && touched.allSatisfy { $0.level == level }) ? 0 : level

        // Update each paragraph in textStorage preserving custom fonts, bold, italic.
        let storage = textStorage
        loading = true
        for p in touched {
            let nsRange = NSRange(location: p.start, length: p.end - p.start)
            guard nsRange.location + nsRange.length <= storage.length else { continue }
            let scale = newLevel > 0 ? RichTextEngine.headingScale(for: newLevel) : 1.0
            let targetSize = baseFontSize * scale

            storage.beginEditing()
            storage.enumerateAttribute(.font, in: nsRange, options: []) { value, subRange, _ in
                let existing = value as? UIFont
                let existingBold = (storage.attribute(.noceanBold, at: subRange.location, effectiveRange: nil) as? Bool)
                    ?? (existing.map { NoteFonts.isBold($0) } ?? false)
                let existingItalic = (storage.attribute(.noceanItalic, at: subRange.location, effectiveRange: nil) as? Bool)
                    ?? (existing.map { NoteFonts.isItalic($0) } ?? false)
                let familyId = (storage.attribute(.noceanFontId, at: subRange.location, effectiveRange: nil) as? String)
                    ?? Self.matchFontId(font: existing)
                let wantBold = newLevel > 0 || existingBold
                let wantItalic = existingItalic
                let newFont = NoteFonts.uiFont(id: familyId, size: targetSize, bold: wantBold, italic: wantItalic)
                storage.addAttributes([
                    .font: newFont,
                    .noceanBold: wantBold,
                    .noceanItalic: wantItalic,
                    .noceanFontId: familyId
                ], range: subRange)
            }
            storage.endEditing()
        }
        loading = false
        // Update typing attributes at caret to match new heading level.
        updateTypingAttributesFromCaret()
        onUserEdit?()
        publishState()
    }

    func insertMedia(kind: MediaKind, fileName: String, label: String?) {
        let range = selectedRange
        let current = body()
        let inserted = RichTextEngine.insertMedia(
            in: current,
            atUTF16: range.location,
            replaceEndUTF16: range.location + range.length,
            kind: kind,
            fileName: fileName,
            label: label
        )
        setBody(inserted.body, cursorUTF16: inserted.cursor)
        onUserEdit?()
    }

    func removeMedia(fileName: String, startUTF16: Int) {
        let current = body()
        let updated = RichTextEngine.removeMedia(in: current, fileName: fileName, startUTF16: startUTF16)
        let savedPos = min(selectedRange.location, updated.text.utf16.count)
        setBody(updated, cursorUTF16: savedPos)
        onUserEdit?()
    }

    func focusAndShowKeyboard() {
        _ = becomeFirstResponder()
    }

    // MARK: - Inline Formatting

    private func toggleInlineTrait(_ trait: UIFontDescriptor.SymbolicTraits, isBold: Bool) {
        let range = selectedRange
        if range.length == 0 {
            let probe = range.location - 1
            let current: Bool
            if isBold {
                current = pendingBold ?? hasTraitAtCaret(trait, probeIndex: probe)
                pendingBold = !current
            } else {
                current = pendingItalic ?? hasTraitAtCaret(trait, probeIndex: probe)
                pendingItalic = !current
            }
            publishState()
            return
        }

        let allHave = rangeFullyHasTrait(trait, range: range)
        let turnOn = !allHave
        let storage = textStorage
        loading = true
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range, options: []) { value, subRange, _ in
            let existing = value as? UIFont
            let existingBold = (storage.attribute(.noceanBold, at: subRange.location, effectiveRange: nil) as? Bool)
                ?? (existing.map { NoteFonts.isBold($0) } ?? false)
            let existingItalic = (storage.attribute(.noceanItalic, at: subRange.location, effectiveRange: nil) as? Bool)
                ?? (existing.map { NoteFonts.isItalic($0) } ?? false)
            let size = existing?.pointSize ?? baseFontSize
            let familyId = (storage.attribute(.noceanFontId, at: subRange.location, effectiveRange: nil) as? String)
                ?? Self.matchFontId(font: existing)
            let wantBold: Bool
            let wantItalic: Bool
            if isBold {
                wantBold = turnOn
                wantItalic = existingItalic
            } else {
                wantBold = existingBold
                wantItalic = turnOn
            }
            let newFont = NoteFonts.uiFont(id: familyId, size: size, bold: wantBold, italic: wantItalic)
            storage.addAttributes([
                .font: newFont,
                .noceanBold: wantBold,
                .noceanItalic: wantItalic,
                .noceanFontId: familyId
            ], range: subRange)
        }
        storage.endEditing()
        loading = false
        updateTypingAttributesFromCaret()
        onUserEdit?()
        publishState()
    }

    private func applyFontToRange(_ range: NSRange, fontId: String) {
        let storage = textStorage
        loading = true
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range, options: []) { value, subRange, _ in
            let existing = value as? UIFont
            let existingBold = (storage.attribute(.noceanBold, at: subRange.location, effectiveRange: nil) as? Bool)
                ?? (existing.map { NoteFonts.isBold($0) } ?? false)
            let existingItalic = (storage.attribute(.noceanItalic, at: subRange.location, effectiveRange: nil) as? Bool)
                ?? (existing.map { NoteFonts.isItalic($0) } ?? false)
            let size = existing?.pointSize ?? baseFontSize
            let newFont = NoteFonts.uiFont(id: fontId, size: size, bold: existingBold, italic: existingItalic)
            storage.addAttributes([
                .font: newFont,
                .noceanFontId: fontId,
                .noceanBold: existingBold,
                .noceanItalic: existingItalic
            ], range: subRange)
        }
        storage.endEditing()
        loading = false
        updateTypingAttributesFromCaret()
    }

    private func hasTraitAtCaret(_ trait: UIFontDescriptor.SymbolicTraits, probeIndex: Int) -> Bool {
        guard probeIndex >= 0, probeIndex < attributedText.length else { return false }
        if trait == .traitBold, let flag = attributedText.attribute(.noceanBold, at: probeIndex, effectiveRange: nil) as? Bool {
            return flag
        }
        if trait == .traitItalic, let flag = attributedText.attribute(.noceanItalic, at: probeIndex, effectiveRange: nil) as? Bool {
            return flag
        }
        if let font = attributedText.attribute(.font, at: probeIndex, effectiveRange: nil) as? UIFont {
            return trait == .traitBold ? NoteFonts.isBold(font) : NoteFonts.isItalic(font)
        }
        return false
    }

    private func rangeFullyHasTrait(_ trait: UIFontDescriptor.SymbolicTraits, range: NSRange) -> Bool {
        guard range.length > 0, range.location + range.length <= attributedText.length else { return false }
        var allHave = true
        let flagKey: NSAttributedString.Key = (trait == .traitBold) ? .noceanBold : .noceanItalic
        attributedText.enumerateAttributes(in: range, options: []) { attrs, _, stop in
            if let flag = attrs[flagKey] as? Bool {
                if !flag {
                    allHave = false
                    stop.pointee = true
                }
                return
            }
            if let font = attrs[.font] as? UIFont {
                let has = (trait == .traitBold) ? NoteFonts.isBold(font) : NoteFonts.isItalic(font)
                if !has {
                    allHave = false
                    stop.pointee = true
                }
            } else {
                allHave = false
                stop.pointee = true
            }
        }
        return allHave
    }

    // MARK: - UITextViewDelegate

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        if loading || skipTypingStyles { return true }
        inTextChange = true
        let probe = range.length > 0 ? range.location : range.location - 1
        if probe >= 0, probe < attributedText.length {
            let probeBold = (attributedText.attribute(.noceanBold, at: probe, effectiveRange: nil) as? Bool)
                ?? NoteFonts.isBold(attributedText.attribute(.font, at: probe, effectiveRange: nil) as? UIFont ?? UIFont.systemFont(ofSize: baseFontSize))
            let probeItalic = (attributedText.attribute(.noceanItalic, at: probe, effectiveRange: nil) as? Bool)
                ?? NoteFonts.isItalic(attributedText.attribute(.font, at: probe, effectiveRange: nil) as? UIFont ?? UIFont.systemFont(ofSize: baseFontSize))
            pendingTypingBold = pendingBold ?? probeBold
            pendingTypingItalic = pendingItalic ?? probeItalic
            pendingTypingFont = pendingFont ?? ((attributedText.attribute(.noceanFontId, at: probe, effectiveRange: nil) as? String) ?? Self.matchFontId(font: attributedText.attribute(.font, at: probe, effectiveRange: nil) as? UIFont))
        } else {
            pendingTypingBold = pendingBold ?? false
            pendingTypingItalic = pendingItalic ?? false
            pendingTypingFont = pendingFont ?? NoteFonts.defaultFontId
        }
        changedRange = NSRange(location: range.location, length: (text as NSString).length)
        return true
    }

    func textViewDidChange(_ textView: UITextView) {
        if loading { return }
        let insertedRange = changedRange
        let storage = textStorage
        if insertedRange.length > 0 && !skipTypingStyles,
           insertedRange.location + insertedRange.length <= storage.length {
            loading = true
            storage.beginEditing()
            storage.enumerateAttribute(.font, in: insertedRange, options: []) { value, subRange, _ in
                let existing = value as? UIFont
                let size = existing?.pointSize ?? baseFontSize
                let newFont = NoteFonts.uiFont(
                    id: pendingTypingFont,
                    size: size,
                    bold: pendingTypingBold,
                    italic: pendingTypingItalic
                )
                storage.addAttributes([
                    .font: newFont,
                    .noceanBold: pendingTypingBold,
                    .noceanItalic: pendingTypingItalic,
                    .noceanFontId: pendingTypingFont
                ], range: subRange)
            }
            storage.endEditing()
            loading = false
        }

        // Keep paragraph font sizes normalized if any heading or heading-adjacent edit occurred.
        if hasAnyScaledFont() {
            normalizeHeadingFontsInStorage(storage)
        }

        pendingBold = nil
        pendingItalic = nil
        pendingFont = nil
        inTextChange = false
        changedRange = NSRange(location: 0, length: 0)
        placeholderLabel.isHidden = !text.isEmpty
        onUserEdit?()
        publishState()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !loading, !inTextChange else { return }
        pendingBold = nil
        pendingItalic = nil
        pendingFont = nil
        updateTypingAttributesFromCaret()
        publishState()
    }

    // MARK: - Media Tap Handling

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        let point = gesture.location(in: self)
        let containerPoint = CGPoint(
            x: point.x - textContainerInset.left + contentOffset.x,
            y: point.y - textContainerInset.top + contentOffset.y
        )
        let attachments = RichTextStyles.mediaAttachments(in: attributedText)
        guard !attachments.isEmpty else { return }

        let layout = layoutManager
        for item in attachments {
            let glyphRange = layout.glyphRange(forCharacterRange: item.range, actualCharacterRange: nil)
            var rect = layout.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            rect.origin.x += textContainerInset.left - contentOffset.x
            rect.origin.y += textContainerInset.top - contentOffset.y
            // Slightly expand tap target vertically for comfortable touch.
            let hitRect = rect.insetBy(dx: -4, dy: -4)
            if hitRect.contains(point) {
                _ = containerPoint
                selectedRange = NSRange(location: item.range.location + item.range.length, length: 0)
                onMediaClick?(item.attachment, item.range.location)
                return
            }
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    // MARK: - JSON Round-trip Body Parsing Helpers

    private func fontTraitsAt(_ index: Int) -> UIFontDescriptor.SymbolicTraits {
        guard index >= 0, index < attributedText.length else { return [] }
        if let font = attributedText.attribute(.font, at: index, effectiveRange: nil) as? UIFont {
            return font.fontDescriptor.symbolicTraits
        }
        return []
    }

    private func fontIdAt(_ index: Int) -> String {
        guard index >= 0, index < attributedText.length else { return NoteFonts.defaultFontId }
        if let font = attributedText.attribute(.font, at: index, effectiveRange: nil) as? UIFont {
            return Self.matchFontId(font: font)
        }
        return NoteFonts.defaultFontId
    }

    private static func matchFontId(font: UIFont?) -> String {
        guard let font = font else { return NoteFonts.defaultFontId }
        let ps = font.fontName.lowercased()
        for item in NoteFonts.all where !item.isSystem {
            if let expected = item.postScriptName?.lowercased(), ps.hasPrefix(expected) {
                return item.id
            }
            if ps.contains(item.id.lowercased()) {
                return item.id
            }
        }
        return NoteFonts.defaultFontId
    }

    private func updateTypingAttributesFromCaret() {
        var attrs = baseAttributes(font: NoteFonts.uiFont(id: NoteFonts.defaultFontId, size: baseFontSize))
        let probe = selectedRange.location - 1
        if selectedRange.length == 0, probe >= 0, probe < attributedText.length {
            attrs[.font] = attributedText.attribute(.font, at: probe, effectiveRange: nil) ?? attrs[.font]!
            typingAttributes = attrs
        } else if selectedRange.length > 0, selectedRange.location < attributedText.length {
            attrs[.font] = attributedText.attribute(.font, at: selectedRange.location, effectiveRange: nil) ?? attrs[.font]!
            typingAttributes = attrs
        } else {
            typingAttributes = attrs
        }
    }

    private func hasAnyScaledFont() -> Bool {
        var found = false
        let full = NSRange(location: 0, length: attributedText.length)
        attributedText.enumerateAttribute(.font, in: full, options: [.longestEffectiveRangeNotRequired]) { value, _, stop in
            if let font = value as? UIFont, font.pointSize > baseFontSize * 1.08 {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    /// Ensures paragraph headings keep base scaled sizes after newline insertions within headings.
    private func normalizeHeadingFontsInStorage(_ storage: NSTextStorage) {
        let serialized = RichTextStyles.serializationOf(attributed: attributedText, baseFontSize: baseFontSize)
        let paragraphs = RichTextEngine.readParagraphLevels(serialized)
        loading = true
        storage.beginEditing()
        for p in paragraphs {
            let nsRange = NSRange(location: p.start, length: p.end - p.start)
            guard nsRange.length > 0, nsRange.location + nsRange.length <= storage.length else { continue }
            let targetSize = baseFontSize * (p.level > 0 ? RichTextEngine.headingScale(for: p.level) : 1.0)
            storage.enumerateAttribute(.font, in: nsRange, options: []) { value, subRange, _ in
                guard let existing = value as? UIFont else { return }
                let existingBold = (storage.attribute(.noceanBold, at: subRange.location, effectiveRange: nil) as? Bool)
                    ?? NoteFonts.isBold(existing)
                let existingItalic = (storage.attribute(.noceanItalic, at: subRange.location, effectiveRange: nil) as? Bool)
                    ?? NoteFonts.isItalic(existing)
                let wantBold = p.level > 0 || existingBold
                let wantItalic = existingItalic
                let familyId = (storage.attribute(.noceanFontId, at: subRange.location, effectiveRange: nil) as? String)
                    ?? Self.matchFontId(font: existing)
                let desired = NoteFonts.uiFont(id: familyId, size: targetSize, bold: wantBold, italic: wantItalic)
                if abs(existing.pointSize - desired.pointSize) > 0.5 || wantBold != existingBold {
                    storage.addAttributes([
                        .font: desired,
                        .noceanBold: wantBold,
                        .noceanItalic: wantItalic,
                        .noceanFontId: familyId
                    ], range: subRange)
                }
            }
        }
        storage.endEditing()
        loading = false
    }

    private func reapplyBaseFontSize() {
        let savedBody = body()
        let savedSel = selectedRange
        loading = true
        let width = max(240, bounds.width - textContainerInset.left - textContainerInset.right)
        attributedText = RichTextStyles.attributedString(
            from: savedBody,
            baseFontSize: baseFontSize,
            textColor: textColorOverride,
            darkMedia: darkMedia,
            accentColor: accentColor,
            mediaWidth: width
        )
        let loc = min(savedSel.location, attributedText.length)
        let len = min(savedSel.length, attributedText.length - loc)
        selectedRange = NSRange(location: loc, length: len)
        loading = false
        loadMediaPreviewsAsync(width: width)
    }

    private func baseAttributes(font: UIFont) -> [NSAttributedString.Key: Any] {
        [
            .font: font,
            .foregroundColor: textColorOverride,
            .paragraphStyle: RichTextStyles.baseParagraphStyle(),
            .noceanBold: false,
            .noceanItalic: false,
            .noceanFontId: NoteFonts.defaultFontId
        ]
    }

    private func publishState() {
        let range = selectedRange
        let collapsed = range.length == 0
        let bodyData = body()
        let state = RichTextEngine.formatState(
            for: bodyData,
            start: range.location,
            end: range.location + range.length,
            pendingBold: pendingBold,
            pendingItalic: pendingItalic,
            pendingFont: pendingFont
        )
        _ = collapsed
        if state != lastState {
            lastState = state
            onFormatStateChanged?(state)
        }
    }

    // MARK: - Async Preview Loading

    private func loadMediaPreviewsAsync(width: CGFloat) {
        let attachments = RichTextStyles.mediaAttachments(in: attributedText)
        guard !attachments.isEmpty, let resolveFile = resolveMediaFile else { return }
        for item in attachments {
            let attachment = item.attachment
            let fileURL = resolveFile(attachment.fileName)
            let kind = attachment.kind
            let label = attachment.label
            let dark = darkMedia
            let accent = accentColor
            let key = attachment.renderKey
            Task { [weak self] in
                let image = await MediaRenderer.shared.render(
                    fileURL: fileURL,
                    kind: kind,
                    label: label,
                    width: width,
                    dark: dark,
                    accent: accent
                )
                await MainActor.run {
                    self?.swapAttachmentImage(key: key, image: image)
                }
            }
        }
    }

    private func swapAttachmentImage(key: String, image: UIImage) {
        guard !loading else { return }
        let storage = textStorage
        let attachments = RichTextStyles.mediaAttachments(in: attributedText)
        for item in attachments where item.attachment.renderKey == key {
            if item.attachment.image?.size == image.size && item.attachment.image != nil {
                // Avoid layout loop if already sized identically.
                continue
            }
            loading = true
            storage.beginEditing()
            item.attachment.image = image
            item.attachment.bounds = CGRect(origin: .zero, size: image.size)
            storage.addAttribute(.attachment, value: item.attachment, range: item.range)
            layoutManager.invalidateLayout(forCharacterRange: item.range, actualCharacterRange: nil)
            layoutManager.invalidateDisplay(forCharacterRange: item.range)
            storage.endEditing()
            loading = false
        }
    }
}

/// SwiftUI wrapper around `RichEditorTextView`.
struct RichEditorView: UIViewRepresentable {
    let controller: RichEditorController
    let baseFontSize: CGFloat
    let textColor: UIColor
    let darkMedia: Bool
    let accentColor: UIColor
    let resolveMediaFile: (String) -> URL
    let onFormatStateChanged: (FormatState) -> Void
    let onUserEdit: () -> Void
    let onMediaClick: (MediaAttachment, Int) -> Void

    func makeUIView(context: Context) -> RichEditorTextView {
        let view = RichEditorTextView(frame: .zero, textContainer: nil)
        view.baseFontSize = baseFontSize
        view.textColorOverride = textColor
        view.darkMedia = darkMedia
        view.accentColor = accentColor
        view.resolveMediaFile = resolveMediaFile
        view.onFormatStateChanged = onFormatStateChanged
        view.onUserEdit = onUserEdit
        view.onMediaClick = onMediaClick
        controller.textView = view
        return view
    }

    func updateUIView(_ uiView: RichEditorTextView, context: Context) {
        uiView.resolveMediaFile = resolveMediaFile
        uiView.onFormatStateChanged = onFormatStateChanged
        uiView.onUserEdit = onUserEdit
        uiView.onMediaClick = onMediaClick
        uiView.textColorOverride = textColor
        uiView.tintColor = accentColor
        if uiView.baseFontSize != baseFontSize {
            uiView.baseFontSize = baseFontSize
        }
        if uiView.darkMedia != darkMedia {
            uiView.darkMedia = darkMedia
        }
        uiView.accentColor = accentColor
    }
}
