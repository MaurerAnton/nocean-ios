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

    /// Returns true if the font carries a bold trait.
    public static func isBold(_ font: UIFont) -> Bool {
        font.fontDescriptor.symbolicTraits.contains(.traitBold)
    }

    /// Returns true if the font carries an italic trait or oblique shear matrix.
    public static func isItalic(_ font: UIFont) -> Bool {
        if font.fontDescriptor.symbolicTraits.contains(.traitItalic) {
            return true
        }
        let m = font.fontDescriptor.matrix
        return abs(m.c) > 0.001 || abs(m.b) > 0.001
    }

    private static func applyingTraits(_ base: UIFont, size: CGFloat, bold: Bool, italic: Bool) -> UIFont {
        if !bold && !italic {
            return base.withSize(size)
        }

        // First try adjusting variable-font weight / symbolic traits directly on the base descriptor.
        var descriptor = base.fontDescriptor
        if bold {
            let weightTrait: [UIFontDescriptor.TraitKey: Any] = [.weight: UIFont.Weight.bold.rawValue]
            descriptor = descriptor.addingAttributes([.traits: weightTrait])
            if let withTraits = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitBold)) {
                descriptor = withTraits
            }
        }
        if italic {
            let shear = CGAffineTransform(a: 1, b: 0, c: 0.22, d: 1, tx: 0, ty: 0)
            descriptor = descriptor.addingAttributes([.matrix: shear])
            if let withTraits = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitItalic)) {
                descriptor = withTraits
            }
        }
        let candidate = UIFont(descriptor: descriptor, size: size)
        if (!bold || isBold(candidate)) && (!italic || isItalic(candidate)) {
            return candidate
        }

        // If variable weight did not produce a bold trait, synthesize bold weight on the same point size.
        if bold && !isBold(candidate) {
            let weighted = UIFont.systemFont(ofSize: size, weight: .bold)
            if italic && !isItalic(weighted) {
                let shear = CGAffineTransform(a: 1, b: 0, c: 0.22, d: 1, tx: 0, ty: 0)
                let skewed = weighted.fontDescriptor.addingAttributes([.matrix: shear])
                let final = UIFont(descriptor: skewed, size: size)
                if isBold(final) && isItalic(final) {
                    return final
                }
            }
            if isBold(weighted) {
                return weighted
            }
        }

        if italic && !isItalic(candidate) {
            let shear = CGAffineTransform(a: 1, b: 0, c: 0.22, d: 1, tx: 0, ty: 0)
            let skewed = base.fontDescriptor.addingAttributes([.matrix: shear])
            return UIFont(descriptor: skewed, size: size)
        }

        return candidate
    }
}
