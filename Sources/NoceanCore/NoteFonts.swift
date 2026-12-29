// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import UIKit

/// A bundled Google Font face available offline in Nocean, matching `NoteFonts.kt`.
public struct NoteFont: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let resourceName: String?
    public let postScriptName: String?
    public let familyName: String?

    public init(
        id: String,
        label: String,
        resourceName: String? = nil,
        postScriptName: String? = nil,
        familyName: String? = nil
    ) {
        self.id = id
        self.label = label
        self.resourceName = resourceName
        self.postScriptName = postScriptName
        self.familyName = familyName
    }

    public var isSystem: Bool { resourceName == nil }
}

/// Catalog of bundled offline Google Fonts plus helper methods to resolve `UIFont` and SwiftUI fonts.
public enum NoteFonts {
    public static let defaultFontId = "default"

    public static let all: [NoteFont] = [
        NoteFont(id: defaultFontId, label: "System"),
        NoteFont(id: "inter", label: "Inter", resourceName: "inter.ttf", postScriptName: "Inter-Regular", familyName: "Inter"),
        NoteFont(id: "lora", label: "Lora", resourceName: "lora.ttf", postScriptName: "Lora-Regular", familyName: "Lora"),
        NoteFont(id: "playfair", label: "Playfair Display", resourceName: "playfair_display.ttf", postScriptName: "PlayfairDisplay-Regular", familyName: "Playfair Display"),
        NoteFont(id: "dm_serif", label: "DM Serif Display", resourceName: "dm_serif_display.ttf", postScriptName: "DMSerifDisplay-Regular", familyName: "DM Serif Display"),
        NoteFont(id: "nunito", label: "Nunito", resourceName: "nunito.ttf", postScriptName: "Nunito-Regular", familyName: "Nunito"),
        NoteFont(id: "oswald", label: "Oswald", resourceName: "oswald.ttf", postScriptName: "Oswald-Regular", familyName: "Oswald"),
        NoteFont(id: "caveat", label: "Caveat", resourceName: "caveat.ttf", postScriptName: "Caveat-Regular", familyName: "Caveat"),
        NoteFont(id: "geist_mono", label: "Geist Mono", resourceName: "geist_mono.ttf", postScriptName: "GeistMono-Regular", familyName: "Geist Mono"),
    ]

    private static let lock = NSLock()
    private static var fontCache: [String: UIFont] = [:]

    public static func byId(_ id: String?) -> NoteFont? {
        guard let id = id else { return nil }
        return all.first { $0.id == id }
    }

    public static func isValidEditorFont(_ id: String?) -> Bool {
        guard let font = byId(id) else { return false }
        return !font.isSystem
    }

    /// Returns the UIKit font for a given font id, size, and style traits.
    public static func uiFont(id: String, size: CGFloat, bold: Bool = false, italic: Bool = false) -> UIFont {
        let baseWeight: UIFont.Weight = bold ? .bold : .regular
        let traits: UIFontDescriptor.SymbolicTraits = italic ? .traitItalic : []
        if let font = byId(id), !font.isSystem {
            if let resolved = loadUIFont(for: font, size: size, weight: baseWeight, traits: traits) {
                return resolved
            }
        }
        return metricsAdjustedFont(UIFont.systemFont(ofSize: size, weight: baseWeight), bold: bold, italic: italic)
    }

    /// Returns a cached base font (regular weight, un-scaled) for a font id.
    public static func typeface(id: String, size: CGFloat = 17) -> UIFont {
        if id == defaultFontId {
            return UIFont.systemFont(ofSize: size)
        }
        lock.lock()
        if let cached = fontCache[id] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let resolved: UIFont
        if let font = byId(id), !font.isSystem {
            resolved = loadUIFont(for: font, size: size, weight: .regular, traits: []) ?? UIFont.systemFont(ofSize: size)
        } else {
            resolved = UIFont.systemFont(ofSize: size)
        }
        lock.lock()
        fontCache[id] = resolved
        lock.unlock()
        return resolved
    }

    /// Display name for editor font picker.
    public static func displayLabel(for id: String) -> String {
        byId(id)?.label ?? "System"
    }

    /// Checks whether all bundled font resources are registered with CoreText once app launch executes.
    public static func registeredFontNames() -> [String] {
        all.compactMap { font -> String? in
            guard !font.isSystem else { return nil }
            let resolved = loadUIFont(for: font, size: 17, weight: .regular, traits: [])
            return resolved?.fontName
        }
    }

    private static func loadUIFont(
        for font: NoteFont,
        size: CGFloat,
        weight: UIFont.Weight,
        traits: UIFontDescriptor.SymbolicTraits
    ) -> UIFont? {
        var base: UIFont?
        if let psName = font.postScriptName {
            base = UIFont(name: psName, size: size)
        }
        if base == nil, let family = font.familyName {
            let descriptor = UIFontDescriptor(fontAttributes: [.family: family])
            base = UIFont(descriptor: descriptor, size: size)
        }
        if base == nil, let psName = font.postScriptName,
           let bundleURL = Bundle.main.url(forResource: (psName as NSString).deletingPathExtension, withExtension: nil) {
            _ = bundleURL
        }
        guard let resolvedBase = base else { return nil }
        return metricsAdjustedFont(resolvedBase, weight: weight, traits: traits)
    }

    private static func metricsAdjustedFont(
        _ font: UIFont,
        bold: Bool,
        italic: Bool
    ) -> UIFont {
        let weight: UIFont.Weight? = bold ? .bold : nil
        return metricsAdjustedFont(font, weight: weight, traits: italic ? .traitItalic : [])
    }

    private static func metricsAdjustedFont(
        _ font: UIFont,
        weight: UIFont.Weight?,
        traits: UIFontDescriptor.SymbolicTraits
    ) -> UIFont {
        var descriptor = font.fontDescriptor
        if let weight = weight, let weighted = descriptor.withSymbolicTraits([]) {
            descriptor = weighted
            let updated = UIFontDescriptor(
                fontAttributes: [
                    .name: descriptor.postscriptName,
                    .traits: [UIFontDescriptor.TraitKey.weight: weight.rawValue]
                ]
            )
            let sized = updated.withSize(font.pointSize)
            let weightedFont = UIFont(descriptor: sized, size: font.pointSize)
            return applyItalic(weightedFont, italic: !traits.isEmpty && traits.contains(.traitItalic))
        }
        return applyItalic(font, italic: traits.contains(.traitItalic))
    }

    private static func applyItalic(_ font: UIFont, italic: Bool) -> UIFont {
        guard italic else { return font }
        let combined = font.fontDescriptor.symbolicTraits.union(.traitItalic)
        if let descriptor = font.fontDescriptor.withSymbolicTraits(combined) {
            return UIFont(descriptor: descriptor, size: font.pointSize)
        }
        return font
    }
}
