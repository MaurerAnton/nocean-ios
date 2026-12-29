// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import NoceanCore

/// Font helpers wrapping bundled offline Google Fonts for SwiftUI text.
public enum NoceanTypography {
    public static func inter(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom("Inter-Regular", size: size).weight(weight)
    }

    public static func mono(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom("GeistMono-Regular", size: size).weight(weight)
    }

    public static func custom(fontId: String, size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch fontId {
        case "inter": return .custom("Inter-Regular", size: size).weight(weight)
        case "lora": return .custom("Lora-Regular", size: size).weight(weight)
        case "playfair": return .custom("PlayfairDisplay-Regular", size: size).weight(weight)
        case "dm_serif": return .custom("DMSerifDisplay-Regular", size: size)
        case "nunito": return .custom("Nunito-Regular", size: size).weight(weight)
        case "oswald": return .custom("Oswald-Regular", size: size).weight(weight)
        case "caveat": return .custom("Caveat-Regular", size: size).weight(weight)
        case "geist_mono": return .custom("GeistMono-Regular", size: size).weight(weight)
        default: return .system(size: size, weight: weight)
        }
    }
}

/// Small monospace metadata text matching upstream `MonoSmall` (Geist Mono 11pt, tracking 0.2).
public struct MonoSmallLabel: View {
    public let text: String
    public let color: Color?
    public let size: CGFloat

    public init(_ text: String, color: Color? = nil, size: CGFloat = 11) {
        self.text = text
        self.color = color
        self.size = size
    }

    public var body: some View {
        Text(text)
            .font(.custom("GeistMono-Regular", size: size))
            .tracking(0.2)
            .foregroundStyle(color ?? .secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

/// Soft drifting color fields giving frosted glass surfaces something to refract, matching `Aurora`.
struct AuroraBackdrop: View {
    let glass: GlassColors

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.066)) { timeline in
            let phase = computePhase(date: timeline.date)
            Canvas { context, size in
                var ctx = context
                let w = size.width
                let h = size.height
                let blobs = glass.blobs
                guard blobs.count >= 3 else { return }

                fillRadial(context: &ctx, center: CGPoint(x: w * (0.10 + 0.25 * phase), y: h * (0.10 + 0.10 * phase)), radius: w * 0.95, color: blobs[0], alpha: glass.blobAlpha)
                fillRadial(context: &ctx, center: CGPoint(x: w * (0.95 - 0.30 * phase), y: h * (0.50 - 0.12 * phase)), radius: w * 0.85, color: blobs[1], alpha: glass.blobAlpha)
                fillRadial(context: &ctx, center: CGPoint(x: w * (0.25 + 0.35 * phase), y: h * (0.95 - 0.08 * phase)), radius: w * 0.90, color: blobs[2], alpha: glass.blobAlpha)
            }
            .background(glass.base)
        }
    }

    private func computePhase(date: Date) -> CGFloat {
        let millis = Int64(date.timeIntervalSince1970 * 1000.0)
        let t = Double(millis % 44_000) / 22_000.0
        return CGFloat(t <= 1.0 ? t : 2.0 - t)
    }

    private func fillRadial(context: inout GraphicsContext, center: CGPoint, radius: CGFloat, color: Color, alpha: Double) {
        let gradient = Gradient(colors: [color.opacity(alpha), color.opacity(0.0)])
        context.fill(
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
            with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius)
        )
    }
}

/// Press-to-scale button style matching upstream `pressScale`.
struct PressScaleButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.95

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Frosted glass surface modifier replicating upstream `Modifier.glass`.
struct GlassCardModifier: ViewModifier {
    let tint: Color
    let borderTop: Color
    let borderBottom: Color
    let cornerRadius: CGFloat

    init(tint: Color, glass: GlassColors, cornerRadius: CGFloat) {
        self.tint = tint
        self.borderTop = glass.borderTop
        self.borderBottom = glass.borderBottom
        self.cornerRadius = cornerRadius
    }

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(tint)
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [borderTop, borderBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Round frosted-glass icon button matching upstream `GlassIconButton`.
struct GlassIconButton: View {
    let systemName: String
    let label: String
    let size: CGFloat
    let tint: Color?
    let identifier: String?
    let action: () -> Void

    init(
        systemName: String,
        label: String,
        size: CGFloat = 44,
        tint: Color? = nil,
        identifier: String? = nil,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.label = label
        self.size = size
        self.tint = tint
        self.identifier = identifier
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint ?? .primary)
                .frame(width: size, height: size)
                .background(
                    ZStack {
                        Circle().fill(.ultraThinMaterial)
                        Circle().fill(tint == .white ? Color.white.opacity(0.12) : Color.clear)
                    }
                )
                .overlay(
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.18), Color.white.opacity(0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                )
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle(pressedScale: 0.88))
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier ?? "btn.\(label)")
    }
}

/// Round toolbar toggle whose fill animates when active, matching upstream `ToolToggle`.
struct ToolToggle<Content: View>: View {
    let selected: Bool
    let accessibilityLabel: String
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.noceanPalette) private var palette

    init(selected: Bool, accessibilityLabel: String, action: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.selected = selected
        self.accessibilityLabel = accessibilityLabel
        self.action = action
        self.content = content
    }

    var body: some View {
        Button(action: action) {
            content()
                .foregroundStyle(selected ? palette.onPrimary : palette.onSurface)
                .frame(width: 42, height: 42)
                .background(
                    Circle()
                        .fill(selected ? palette.primary : Color.clear)
                        .animation(.spring(response: 0.22, dampingFraction: 0.8), value: selected)
                )
        }
        .buttonStyle(PressScaleButtonStyle(pressedScale: 0.85))
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Transient glass toast sliding up from bottom, matching upstream `GlassToast`.
struct GlassToastView: View {
    let message: String?
    @Environment(\.noceanGlass) private var glass

    var body: some View {
        if let message = message {
            Text(message)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(.primary)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .modifier(GlassCardModifier(tint: glass.tint, glass: glass, cornerRadius: 20))
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityIdentifier("toast.label")
        }
    }
}

/// Thin 1x22pt vertical divider inside toolbars, matching upstream `EditorScreen.Divider`.
struct ToolbarDivider: View {
    @Environment(\.noceanPalette) private var palette

    var body: some View {
        Rectangle()
            .fill(palette.onSurface.opacity(0.15))
            .frame(width: 1, height: 22)
            .padding(.horizontal, 4)
    }
}

/// Auto / Light / Dark segmented mode picker matching upstream `ModePicker`.
struct ModePickerView: View {
    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass

    @State private var showInfo = false

    private var enabled: Bool { themeStore.theme.followsMode }

    private var shownMode: ThemeMode {
        if themeStore.theme.forceDark { return .dark }
        if themeStore.theme.forceLight { return .light }
        return themeStore.mode
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                MonoSmallLabel("COLOUR MODE", color: palette.onSurfaceVariant)
                Button {
                    showInfo.toggle()
                } label: {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(glass.hint)
                        .padding(2)
                        .background(glass.hint.opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("About appearance")
                .popover(isPresented: $showInfo) {
                    AppearanceInfoPopover(theme: themeStore.theme, palette: palette, glass: glass)
                }
            }

            HStack(spacing: 3) {
                ForEach(ThemeMode.allCases, id: \.self) { option in
                    let selected = shownMode == option
                    let fill: Color = {
                        if !selected { return .clear }
                        return enabled ? palette.primary : palette.onSurface.opacity(0.22)
                    }()
                    Button {
                        if enabled { themeStore.mode = option }
                    } label: {
                        Text(option.label)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(selected && enabled ? palette.onPrimary : palette.onSurfaceVariant)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(PressScaleButtonStyle(pressedScale: 0.94))
                    .disabled(!enabled)
                    .accessibilityIdentifier("mode.\(option.rawValue)")
                }
            }
            .padding(3)
            .background(palette.onSurface.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(enabled ? 1.0 : 0.45)
        }
    }
}

private struct AppearanceInfoPopover: View {
    let theme: AppTheme
    let palette: ThemePalette
    let glass: GlassColors

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Light and dark")
                .font(.system(size: 15, weight: .semibold))
            Text("Ocean and Pepper are drawn in both modes, so they follow this setting. Cherry is a light-only palette and Tokyo Night is dark-only, so they ignore it.")
                .font(.system(size: 13))
                .foregroundStyle(palette.onSurfaceVariant)
            if !theme.followsMode {
                Text("\(theme.label.uppercased()) IS ALWAYS \(theme.forceDark ? "DARK" : "LIGHT")")
                    .font(.custom("GeistMono-Regular", size: 11))
                    .foregroundStyle(glass.hint)
                    .padding(.top, 4)
            }
        }
        .padding(14)
        .frame(width: 250)
    }
}
