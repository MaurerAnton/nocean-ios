// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import NoceanCore

/// Search field with inline mode chip cycling Plain → Fuzzy → Regex, matching upstream `SearchField`.
struct NoteSearchField: View {
    @Binding var query: String
    let mode: NoteSearchMode
    let error: String?
    let onCycleMode: () -> Void

    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass
    @FocusState private var isFocused: Bool

    private var isInvalid: Bool { error != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(isInvalid ? palette.error : palette.onSurfaceVariant)

                TextField(
                    "",
                    text: $query,
                    prompt: Text(mode.hint)
                        .foregroundColor(palette.onSurfaceVariant)
                )
                .font(mode == .regex ? .custom("GeistMono-Regular", size: 17) : .custom("Inter-Regular", size: 17))
                .foregroundStyle(palette.onSurface)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .focused($isFocused)
                .accessibilityIdentifier("search.field")
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        isFocused = true
                    }
                }

                Button(action: onCycleMode) {
                    HStack(spacing: 6) {
                        Text(mode.badge)
                            .font(.custom("GeistMono-Regular", size: 12))
                            .foregroundStyle(mode != .plain ? palette.primary : palette.onSurfaceVariant)
                        Text(mode.label.uppercased())
                            .font(.custom("GeistMono-Regular", size: 11))
                            .tracking(0.2)
                            .foregroundStyle(mode != .plain ? palette.primary : palette.onSurfaceVariant)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        mode != .plain ? palette.primary.opacity(0.16) : palette.onSurface.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(PressScaleButtonStyle(pressedScale: 0.9))
                .accessibilityLabel("Search mode \(mode.label)")
                .accessibilityIdentifier("search.modeChip")
            }

            if let error = error {
                Text(error.uppercased())
                    .font(.custom("GeistMono-Regular", size: 11))
                    .tracking(0.2)
                    .foregroundStyle(palette.error)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .padding(.leading, 28)
                    .padding(.top, 8)
                    .padding(.trailing, 8)
                    .accessibilityIdentifier("search.error")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .modifier(GlassCardModifier(tint: glass.cardTint, glass: glass, cornerRadius: 16))
    }
}
