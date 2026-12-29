// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import UIKit
import CoreText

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
    private static var fontsRegistered = false

    private final class BundleToken {}

    /// Registers all bundled .ttf font files with CoreText for the current process so they resolve
    /// both in the app bundle and in standalone unit test bundles.
    public static func ensureFontsRegistered() {
        lock.lock()
        if fontsRegistered {
            lock.unlock()
            return
        }
        fontsRegistered = true
        lock.unlock()

        let bundles = [Bundle.main, Bundle(for: BundleToken.self)]
        var urls: [URL] = []
        for bundle in bundles {
            if let found = bundle.urls(forResourcesWithExtension: "ttf", subdirectory: nil) {
                urls.append(contentsOf: found)
            }
            if let foundSub = bundle.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") {
                urls.append(contentsOf: foundSub)
            }
            if let resURL = bundle.resourceURL {
                let fm = FileManager.default
                let direct = resURL.appendingPathComponent("Fonts")
                if let items = try? fm.contentsOfDirectory(at: direct, includingPropertiesForKeys: nil) {
                    urls.append(contentsOf: items.filter { $0.pathExtension.lowercased() == "ttf" })
                }
                if let items = try? fm.contentsOfDirectory(at: resURL, includingPropertiesForKeys: nil) {
                    urls.append(contentsOf: items.filter { $0.pathExtension.lowercased() == "ttf" })
                }
            }
        }
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        fontCache.removeAll()
    }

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
        ensureFontsRegistered()
        if let font = byId(id), !font.isSystem {
            if let base = loadBaseUIFont(for: font, size: size) {
                return applyingTraits(base, size: size, bold: bold, italic: italic)
            }
        }
        let weight: UIFont.Weight = bold ? .bold : .regular
        let system = UIFont.systemFont(ofSize: size, weight: weight)
        return applyingTraits(system, size: size, bold: bold, italic: italic)
    }

    /// Returns a cached base font (regular weight, un-scaled) for a font id.
    public static func typeface(id: String, size: CGFloat = 17) -> UIFont {
        ensureFontsRegistered()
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
            resolved = loadBaseUIFont(for: font, size: size) ?? UIFont.systemFont(ofSize: size)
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
            return loadBaseUIFont(for: font, size: 17)?.fontName
        }
    }

    private static func loadBaseUIFont(for font: NoteFont, size: CGFloat) -> UIFont? {
        if let psName = font.postScriptName, let resolved = UIFont(name: psName, size: size) {
            return resolved
        }
        if let psName = font.postScriptName {
            let ctFont = CTFontCreateWithName(psName as CFString, size, nil)
            let actualName = CTFontCopyPostScriptName(ctFont) as String
            if actualName.caseInsensitiveCompare(psName) == .orderedSame {
                return ctFont as UIFont
            }
        }
        if let family = font.familyName {
            let descriptor = UIFontDescriptor(fontAttributes: [.family: family])
            let candidate = UIFont(descriptor: descriptor, size: size)
            if candidate.familyName.caseInsensitiveCompare(family) == .orderedSame {
                return candidate
            }
        }
        return nil
    }

    private static func applyingTraits(_ base: UIFont, size: CGFloat, bold: Bool, italic: Bool) -> UIFont {
        var traits = base.fontDescriptor.symbolicTraits
        if bold {
            traits.insert(.traitBold)
        } else {
            traits.remove(.traitBold)
        }
        if italic {
            traits.insert(.traitItalic)
        } else {
            traits.remove(.traitItalic)
        }
        if let descriptor = base.fontDescriptor.withSymbolicTraits(traits) {
            return UIFont(descriptor: descriptor, size: size)
        }
        // Fallback using family + weight trait when symbolic traits cannot be applied directly.
        let weight: UIFont.Weight = bold ? .bold : .regular
        var attrs: [UIFontDescriptor.AttributeName: Any] = [
            .family: base.familyName,
            .traits: [UIFontDescriptor.TraitKey.weight: weight.rawValue],
            .size: size
        ]
        if italic {
            attrs[.traits] = [
                UIFontDescriptor.TraitKey.weight: weight.rawValue,
                UIFontDescriptor.TraitKey.slant: 0.2
            ]
        }
        let descriptor = UIFontDescriptor(fontAttributes: attrs)
        let resolved = UIFont(descriptor: descriptor, size: size)
        if let finalDescriptor = resolved.fontDescriptor.withSymbolicTraits(traits) {
            return UIFont(descriptor: finalDescriptor, size: size)
        }
        return resolved
    }
}
