// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import NoceanCore

/// Main notes list / grid screen with floating header, Trash toggle, Plain/Fuzzy/Regex search, and card actions.
struct NoteListScreen: View {
    let onOpen: (String) -> Void
    let onCreate: () -> Void

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var searchModeStore: SearchModeStore
    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass

    @State private var showSettings = false
    @State private var pendingDelete: Note?
    @State private var showDeleteConfirm = false

    private var columns: [GridItem] {
        if appState.settings.list {
            return [GridItem(.flexible(), spacing: 12)]
        }
        return [GridItem(.adaptive(minimum: 160), spacing: 12)]
    }

    private var searchResult: NoteSearchResult {
        appState.searchResult()
    }

    var body: some View {
        if showSettings {
            SettingsScreen(onBack: {
                appState.updateSettings(appState.settings)
                appState.refreshFromRepo()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showSettings = false
                }
            })
        } else {
            mainContent
        }
    }

    private var mainContent: some View {
        ZStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(searchResult.notes) { note in
                        NoteCardView(
                            note: note,
                            inTrash: appState.inTrash,
                            settings: appState.settings,
                            onOpen: { onOpen(note.id) },
                            onRestore: {
                                appState.restore(id: note.id)
                            },
                            onPinToggle: {
                                appState.setPinned(id: note.id, pinned: !note.pinned)
                            },
                            onDelete: {
                                pendingDelete = note
                                showDeleteConfirm = true
                            }
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 168)
                .padding(.bottom, 128)
                .animation(.spring(response: 0.3, dampingFraction: 0.82), value: searchResult.notes)
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("notes.scroll")

            if searchResult.notes.isEmpty {
                EmptyStateView(
                    inTrash: appState.inTrash,
                    filtered: !appState.query.isEmpty,
                    error: searchResult.error
                )
                .padding(.top, 80)
            }

            VStack(spacing: 0) {
                floatingHeader
                Spacer()
                VStack(spacing: 12) {
                    GlassToastView(message: appState.toast)
                    if !appState.inTrash {
                        NewNoteButton {
                            onCreate()
                        }
                    }
                }
                .padding(.bottom, 20)
            }
        }
        .alert(
            appState.inTrash ? "Delete forever?" : "Move to Trash?",
            isPresented: $showDeleteConfirm,
            presenting: pendingDelete
        ) { note in
            Button(appState.inTrash ? "Delete forever" : "Move to Trash", role: .destructive) {
                if appState.inTrash {
                    appState.deleteForever(id: note.id)
                } else {
                    appState.moveToTrash(id: note.id)
                }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDelete = nil
            }
        } message: { note in
            let name = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : note.title
            if appState.inTrash {
                Text("“\(name)” will be permanently deleted. This cannot be undone.")
            } else {
                Text("You can restore “\(name)” and its media from Trash.")
            }
        }
    }

    private var floatingHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                if appState.inTrash {
                    GlassIconButton(systemName: "chevron.left", label: "Back to notes") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            appState.switchList()
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(appState.inTrash ? "Trash" : "Nocean")
                        .font(.custom("Inter-Regular", size: 34).weight(.bold))
                        .foregroundStyle(palette.onSurface)
                        .accessibilityIdentifier("header.title")
                    MonoSmallLabel(
                        "\(appState.orderedNotes.count) \(appState.orderedNotes.count == 1 ? "NOTE" : "NOTES") · OFFLINE",
                        color: palette.onSurfaceVariant
                    )
                }

                Spacer(minLength: 4)

                GlassIconButton(
                    systemName: appState.searching ? "xmark" : "magnifyingglass",
                    label: "Search"
                ) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        appState.searching.toggle()
                        if !appState.searching {
                            appState.query = ""
                        }
                    }
                }

                if !appState.inTrash {
                    Menu {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                appState.switchList()
                            }
                        } label: {
                            Label("Trash", systemImage: "trash")
                        }

                        Button {
                            showSettings = true
                        } label: {
                            Label("Settings", systemImage: "gearshape")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(palette.onSurface)
                            .frame(width: 44, height: 44)
                            .modifier(GlassCardModifier(tint: glass.tint, glass: glass, cornerRadius: 22))
                    }
                    .accessibilityLabel("More")
                    .accessibilityIdentifier("btn.More")
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .padding(.top, 8)
            .padding(.bottom, 14)

            if appState.searching {
                NoteSearchField(
                    query: $appState.query,
                    mode: searchModeStore.mode,
                    error: searchResult.error,
                    onCycleMode: {
                        searchModeStore.cycle()
                    }
                )
                .padding(.leading, 16)
                .padding(.trailing, 16)
                .padding(.bottom, 14)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            ZStack {
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 28,
                    bottomTrailingRadius: 28,
                    topTrailingRadius: 0,
                    style: .continuous
                )
                .fill(.ultraThinMaterial)
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 28,
                    bottomTrailingRadius: 28,
                    topTrailingRadius: 0,
                    style: .continuous
                )
                .fill(glass.tint)
            }
            .ignoresSafeArea(edges: .top)
        )
        .overlay(
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 28,
                bottomTrailingRadius: 28,
                topTrailingRadius: 0,
                style: .continuous
            )
            .strokeBorder(
                LinearGradient(colors: [glass.borderTop, glass.borderBottom], startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            )
            .ignoresSafeArea(edges: .top)
        )
    }
}
