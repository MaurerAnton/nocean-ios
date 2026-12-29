// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import NoceanCore

/// A single glassmorphic note card used in the staggered grid or compact list, matching upstream `NoteCard`.
struct NoteCardView: View {
    let note: Note
    let inTrash: Bool
    let settings: NoteSettings
    let onOpen: () -> Void
    let onRestore: () -> Void
    let onPinToggle: () -> Void
    let onDelete: () -> Void

    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !note.title.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Text(note.title)
                        .font(.custom("Inter-Regular", size: CGFloat(max(1, settings.textSize - 1))).weight(.semibold))
                        .foregroundStyle(palette.onSurface)
                        .lineLimit(settings.titleLines)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                    if note.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.primary)
                            .padding(.top, 3)
                            .accessibilityLabel("Pinned")
                    }
                }
                .padding(.bottom, 6)
            }

            if !note.preview.isEmpty {
                Text(note.preview)
                    .font(.custom("Inter-Regular", size: CGFloat(max(1, settings.textSize - 3))))
                    .foregroundStyle(palette.onSurfaceVariant)
                    .lineLimit(settings.previewLines)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                    .padding(.bottom, 10)
            }

            HStack(spacing: 4) {
                if note.pinned && note.title.isEmpty {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.primary)
                        .accessibilityLabel("Pinned")
                    Spacer().frame(width: 2)
                }
                Text(settings.date.format(timeMillis: note.updatedAt))
                    .font(.custom("GeistMono-Regular", size: 11))
                    .tracking(0.2)
                    .foregroundStyle(palette.onSurfaceVariant)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if note.mediaCount > 0 {
                    Image(systemName: "photo")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.onSurfaceVariant)
                    Text("\(note.mediaCount)")
                        .font(.custom("GeistMono-Regular", size: 11))
                        .foregroundStyle(palette.onSurfaceVariant)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .modifier(
            GlassCardModifier(
                tint: note.pinned ? glass.pinnedCardTint : glass.cardTint,
                glass: glass,
                cornerRadius: 22
            )
        )
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture {
            if inTrash {
                onRestore()
            } else {
                onOpen()
            }
        }
        .contextMenu {
            if inTrash {
                Button {
                    onRestore()
                } label: {
                    Label("Restore", systemImage: "arrow.uturn.backward")
                }
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("Delete forever", systemImage: "trash")
                }
            } else {
                Button {
                    onPinToggle()
                } label: {
                    Label(note.pinned ? "Unpin" : "Pin to top", systemImage: note.pinned ? "pin.slash" : "pin")
                }
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("Move to Trash", systemImage: "trash")
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Menu {
                if inTrash {
                    Button {
                        onRestore()
                    } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward")
                    }
                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Label("Delete forever", systemImage: "trash")
                    }
                } else {
                    Button {
                        onPinToggle()
                    } label: {
                        Label(note.pinned ? "Unpin" : "Pin to top", systemImage: note.pinned ? "pin.slash" : "pin")
                    }
                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Label("Move to Trash", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.onSurfaceVariant)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Note actions")
            .padding(6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("note.card.\(note.id)")
    }
}

/// Empty state placeholder matching upstream `EmptyState`.
struct EmptyStateView: View {
    let inTrash: Bool
    let filtered: Bool
    let error: String?

    @Environment(\.noceanPalette) private var palette

    private var title: String {
        if error != nil { return "Incomplete pattern" }
        if filtered { return "No matches" }
        if inTrash { return "Trash is empty" }
        return "A calm place for your thoughts"
    }

    private var caption: String {
        if error != nil { return "KEEP TYPING, OR SWITCH SEARCH MODE" }
        if filtered { return "TRY A DIFFERENT SEARCH MODE" }
        if inTrash { return "DELETED NOTES WILL APPEAR HERE" }
        return "TAP NEW NOTE TO BEGIN"
    }

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 48, weight: .regular))
                .foregroundStyle(palette.onSurfaceVariant.opacity(0.7))
                .padding(.bottom, 6)
            Text(title)
                .font(.custom("Inter-Regular", size: 17).weight(.semibold))
                .foregroundStyle(palette.onSurface)
            Text(caption)
                .font(.custom("GeistMono-Regular", size: 11))
                .tracking(0.2)
                .foregroundStyle(palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("emptyState")
    }
}

/// Primary floating "New note" pill button matching upstream `NewNoteButton`.
struct NewNoteButton: View {
    let action: () -> Void
    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold))
                Text("New note")
                    .font(.custom("Inter-Regular", size: 16).weight(.semibold))
            }
            .foregroundStyle(palette.onPrimary)
            .padding(.horizontal, 24)
            .padding(.vertical, 15)
            .modifier(
                GlassCardModifier(
                    tint: palette.primary.opacity(0.82),
                    glass: glass,
                    cornerRadius: 28
                )
            )
            .background(palette.primary.opacity(0.85), in: Capsule())
        }
        .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
        .accessibilityLabel("New note")
        .accessibilityIdentifier("btn.newNote")
    }
}
