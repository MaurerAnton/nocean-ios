// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import UIKit

public extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }

    var uiColor: UIColor {
        UIColor(self)
    }
}

// MARK: - Color Tokens from upstream Theme.kt

public enum Pepper {
    public static let red = Color(hex: 0xE90111)
    public static let redLight = Color(hex: 0xFF4D59)
    public static let redDark = Color(hex: 0xA8000B)
    public static let orange = Color(hex: 0xF77F00)
    public static let amber = Color(hex: 0xFFCF67)
    public static let coral = Color(hex: 0xEA5853)
    public static let carbonBlue60 = Color(hex: 0x0F62FE)
    public static let carbonBlue40 = Color(hex: 0x78A9FF)
    public static let success = Color(hex: 0x22C55E)
    public static let amberDark = Color(hex: 0xB45309)

    public static let n50 = Color(hex: 0xFAFAFA)
    public static let n100 = Color(hex: 0xF4F4F5)
    public static let n200 = Color(hex: 0xE4E4E7)
    public static let n400 = Color(hex: 0xA1A1AA)
    public static let n500 = Color(hex: 0x71717A)
    public static let n700 = Color(hex: 0x3F3F46)
    public static let n800 = Color(hex: 0x27272A)
    public static let n900 = Color(hex: 0x18181B)
    public static let n950 = Color(hex: 0x09090B)
}

public enum Carbon {
    public static let blue30 = Color(hex: 0xA6C8FF)
    public static let blue40 = Color(hex: 0x78A9FF)
    public static let blue60 = Color(hex: 0x0F62FE)
    public static let blue70 = Color(hex: 0x0043CE)
    public static let cyan30 = Color(hex: 0x82CFFF)
    public static let cyan40 = Color(hex: 0x33B1FF)
    public static let cyan60 = Color(hex: 0x0072C3)
    public static let cyan70 = Color(hex: 0x00539A)
    public static let purple30 = Color(hex: 0xD4BBFF)
    public static let purple60 = Color(hex: 0x8A3FFC)
    public static let purple70 = Color(hex: 0x6929C4)
    public static let green40 = Color(hex: 0x42BE65)
    public static let green50 = Color(hex: 0x24A148)
    public static let yellow30 = Color(hex: 0xFDDC69)
    public static let yellow50 = Color(hex: 0xB28600)
}

public enum Tokyo {
    public static let bgDark = Color(hex: 0x16161E)
    public static let bg = Color(hex: 0x1A1B26)
    public static let bgHighlight = Color(hex: 0x292E42)
    public static let terminalBlack = Color(hex: 0x414868)
    public static let fg = Color(hex: 0xC0CAF5)
    public static let fgDark = Color(hex: 0xA9B1D6)
    public static let comment = Color(hex: 0x565F89)
    public static let blue = Color(hex: 0x7AA2F7)
    public static let cyan = Color(hex: 0x7DCFFF)
    public static let teal = Color(hex: 0x2AC3DE)
    public static let magenta = Color(hex: 0xBB9AF7)
    public static let purple = Color(hex: 0x9D7CD8)
    public static let orange = Color(hex: 0xFF9E64)
    public static let yellow = Color(hex: 0xE0AF68)
    public static let green = Color(hex: 0x9ECE6A)
    public static let red = Color(hex: 0xF7768E)
}

public enum Solarized {
    public static let base03 = Color(hex: 0x002B36)
    public static let base02 = Color(hex: 0x073642)
    public static let base01 = Color(hex: 0x586E75)
    public static let base00 = Color(hex: 0x657B83)
    public static let base1 = Color(hex: 0x93A1A1)
    public static let base2 = Color(hex: 0xEEE8D5)
    public static let base3 = Color(hex: 0xFDF6E3)
    public static let yellow = Color(hex: 0xB58900)
    public static let pink = Color(hex: 0xE8367E)
    public static let pastelPink = Color(hex: 0xF9A8CB)
    public static let hotPink = Color(hex: 0xFF7EB6)
    public static let blush = Color(hex: 0xFFE4EF)
    public static let orange = Color(hex: 0xCB4B16)
    public static let red = Color(hex: 0xDC322F)
    public static let magenta = Color(hex: 0xD33682)
    public static let violet = Color(hex: 0x6C71C4)
    public static let blue = Color(hex: 0x268BD2)
    public static let cyan = Color(hex: 0x2AA198)
    public static let green = Color(hex: 0x859900)
}

// MARK: - Theme Models

/// Manual light/dark override applied to themes that support both modes.
public enum ThemeMode: String, Codable, CaseIterable, Sendable {
    case system = "SYSTEM"
    case light = "LIGHT"
    case dark = "DARK"

    public var label: String {
        switch self {
        case .system: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public func isDark(systemDark: Bool) -> Bool {
        switch self {
        case .system: return systemDark
        case .light: return false
        case .dark: return true
        }
    }

    public static func byName(_ name: String?) -> ThemeMode {
        guard let name = name else { return .system }
        return ThemeMode(rawValue: name) ?? .system
    }
}

/// Selectable app themes matching upstream `AppTheme`.
public enum AppTheme: String, Codable, CaseIterable, Sendable, Identifiable {
    case ocean = "OCEAN"
    case pepper = "PEPPER"
    case cherry = "CHERRY"
    case tokyo = "TOKYO"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .ocean: return "Ocean"
        case .pepper: return "Pepper"
        case .cherry: return "Cherry"
        case .tokyo: return "Tokyo Night"
        }
    }

    public var forceLight: Bool { self == .cherry }
    public var forceDark: Bool { self == .tokyo }
    public var followsMode: Bool { !forceLight && !forceDark }

    public func resolveDark(systemDark: Bool, mode: ThemeMode) -> Bool {
        if forceDark { return true }
        if forceLight { return false }
        return mode.isDark(systemDark: systemDark)
    }

    public func palette(dark: Bool) -> ThemePalette {
        switch self {
        case .cherry:
            return .cherry
        case .tokyo:
            return .tokyo
        case .ocean:
            return ThemePalette(
                dark: dark,
                primary: Carbon.blue60,
                onPrimary: .white,
                secondary: dark ? Carbon.cyan40 : Carbon.cyan60,
                onSecondary: dark ? Pepper.n950 : .white,
                tertiary: Carbon.purple60,
                background: dark ? Pepper.n950 : Pepper.n50,
                surface: dark ? Pepper.n900 : .white,
                surfaceContainerHigh: dark ? Pepper.n800 : .white,
                onBackground: dark ? Pepper.n50 : Pepper.n900,
                onSurface: dark ? Pepper.n50 : Pepper.n900,
                onSurfaceVariant: dark ? Pepper.n400 : Pepper.n500,
                outline: dark ? Pepper.n700 : Pepper.n200,
                error: dark ? Pepper.redLight : Pepper.redDark
            )
        case .pepper:
            return ThemePalette(
                dark: dark,
                primary: dark ? Pepper.redLight : Pepper.red,
                onPrimary: .white,
                secondary: dark ? Carbon.blue40 : Carbon.blue60,
                onSecondary: dark ? Pepper.n950 : .white,
                tertiary: Pepper.orange,
                background: dark ? Pepper.n950 : Pepper.n50,
                surface: dark ? Pepper.n900 : .white,
                surfaceContainerHigh: dark ? Pepper.n800 : .white,
                onBackground: dark ? Pepper.n50 : Pepper.n900,
                onSurface: dark ? Pepper.n50 : Pepper.n900,
                onSurfaceVariant: dark ? Pepper.n400 : Pepper.n500,
                outline: dark ? Pepper.n700 : Pepper.n200,
                error: dark ? Pepper.redLight : Pepper.redDark
            )
        }
    }

    public func glass(dark: Bool) -> GlassColors {
        switch self {
        case .cherry:
            return .cherry
        case .tokyo:
            return .tokyo
        case .ocean:
            return GlassColors(
                dark: dark,
                base: dark ? Pepper.n950 : Pepper.n50,
                tint: dark ? Pepper.n900.opacity(0.72) : Color.white.opacity(0.65),
                cardTint: dark ? Color.white.opacity(0.045) : Color.white.opacity(0.55),
                pinnedCardTint: dark ? Color.white.opacity(0.11) : Color.white.opacity(0.80),
                borderTop: dark ? Color.white.opacity(0.14) : Color.white.opacity(0.90),
                borderBottom: dark ? Color.white.opacity(0.04) : Color.white.opacity(0.30),
                blobs: dark
                    ? [Carbon.blue70, Carbon.cyan70, Carbon.purple70]
                    : [Carbon.blue30, Carbon.cyan30, Carbon.purple30],
                blobAlpha: dark ? 0.34 : 0.45,
                success: dark ? Carbon.green40 : Carbon.green50,
                hint: dark ? Carbon.yellow30 : Carbon.yellow50
            )
        case .pepper:
            return GlassColors(
                dark: dark,
                base: dark ? Pepper.n950 : Pepper.n50,
                tint: dark ? Pepper.n900.opacity(0.72) : Color.white.opacity(0.65),
                cardTint: dark ? Color.white.opacity(0.045) : Color.white.opacity(0.55),
                pinnedCardTint: dark ? Color.white.opacity(0.11) : Color.white.opacity(0.80),
                borderTop: dark ? Color.white.opacity(0.14) : Color.white.opacity(0.90),
                borderBottom: dark ? Color.white.opacity(0.04) : Color.white.opacity(0.30),
                blobs: dark
                    ? [Pepper.redDark, Pepper.coral, Pepper.orange]
                    : [Pepper.amber, Pepper.coral, Pepper.redLight],
                blobAlpha: dark ? 0.34 : 0.45,
                success: Pepper.success,
                hint: dark ? Pepper.amber : Pepper.amberDark
            )
        }
    }
}

/// Material-like theme color palette for a resolved light/dark state.
public struct ThemePalette: Equatable {
    public let dark: Bool
    public let primary: Color
    public let onPrimary: Color
    public let secondary: Color
    public let onSecondary: Color
    public let tertiary: Color
    public let background: Color
    public let surface: Color
    public let surfaceContainerHigh: Color
    public let onBackground: Color
    public let onSurface: Color
    public let onSurfaceVariant: Color
    public let outline: Color
    public let error: Color

    public static let tokyo = ThemePalette(
        dark: true,
        primary: Tokyo.blue,
        onPrimary: Tokyo.bgDark,
        secondary: Tokyo.magenta,
        onSecondary: Tokyo.bgDark,
        tertiary: Tokyo.teal,
        background: Tokyo.bg,
        surface: Color(hex: 0x1F2335),
        surfaceContainerHigh: Tokyo.bgHighlight,
        onBackground: Tokyo.fg,
        onSurface: Tokyo.fg,
        onSurfaceVariant: Tokyo.comment,
        outline: Tokyo.terminalBlack,
        error: Tokyo.red
    )

    public static let cherry = ThemePalette(
        dark: false,
        primary: Solarized.pink,
        onPrimary: .white,
        secondary: Solarized.blue,
        onSecondary: .white,
        tertiary: Solarized.cyan,
        background: Solarized.base3,
        surface: Solarized.blush,
        surfaceContainerHigh: Color(hex: 0xFFF1F6),
        onBackground: Solarized.base02,
        onSurface: Solarized.base02,
        onSurfaceVariant: Solarized.base00,
        outline: Solarized.base1.opacity(0.5),
        error: Solarized.red
    )
}

/// Glass surface colors matching upstream `GlassColors`.
public struct GlassColors: Equatable {
    public let dark: Bool
    public let base: Color
    public let tint: Color
    public let cardTint: Color
    public let pinnedCardTint: Color
    public let borderTop: Color
    public let borderBottom: Color
    public let blobs: [Color]
    public let blobAlpha: Double
    public let success: Color
    public let hint: Color

    public static let tokyo = GlassColors(
        dark: true,
        base: Tokyo.bg,
        tint: Color(hex: 0x1F2335).opacity(0.74),
        cardTint: Tokyo.fg.opacity(0.05),
        pinnedCardTint: Tokyo.bgHighlight.opacity(0.85),
        borderTop: Tokyo.blue.opacity(0.18),
        borderBottom: Tokyo.fg.opacity(0.04),
        blobs: [Tokyo.purple, Tokyo.blue, Tokyo.teal],
        blobAlpha: 0.17,
        success: Tokyo.green,
        hint: Tokyo.yellow
    )

    public static let cherry = GlassColors(
        dark: false,
        base: Solarized.base3,
        tint: Solarized.blush.opacity(0.62),
        cardTint: Solarized.blush.opacity(0.50),
        pinnedCardTint: Solarized.blush.opacity(0.82),
        borderTop: Color.white.opacity(0.90),
        borderBottom: Solarized.pastelPink.opacity(0.45),
        blobs: [Solarized.hotPink, Solarized.pastelPink, Solarized.magenta],
        blobAlpha: 0.55,
        success: Solarized.green,
        hint: Solarized.yellow
    )
}

/// Environment values exposing the active theme palette and glass colors to SwiftUI views.
private struct ThemePaletteKey: EnvironmentKey {
    static let defaultValue = AppTheme.ocean.palette(dark: false)
}

private struct GlassColorsKey: EnvironmentKey {
    static let defaultValue = AppTheme.ocean.glass(dark: false)
}

private struct ThemeStoreKey: EnvironmentKey {
    static let defaultValue: ThemeStore? = nil
}

public extension EnvironmentValues {
    var noceanPalette: ThemePalette {
        get { self[ThemePaletteKey.self] }
        set { self[ThemePaletteKey.self] = newValue }
    }

    var noceanGlass: GlassColors {
        get { self[GlassColorsKey.self] }
        set { self[GlassColorsKey.self] = newValue }
    }

    var noceanThemeStore: ThemeStore? {
        get { self[ThemeStoreKey.self] }
        set { self[ThemeStoreKey.self] = newValue }
    }
}
