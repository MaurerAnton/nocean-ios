// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import NoceanCore

private enum EditorTray: Equatable {
    case none
    case fonts
    case media
}

private struct ViewingMediaItem: Identifiable, Equatable {
    let id = UUID()
    let kind: MediaKind
    let fileName: String
    let label: String?
    let startUTF16: Int
}

/// Full rich-text note editor matching upstream `EditorScreen.kt`:
/// title field, rich text body, formatting toolbar (H1–H3, Bold, Italic, Font picker, Media picker),
/// autosave or prompt-before-saving mode, share sheet, per-note Info screen, Trash confirmation, and Media viewer.
struct EditorScreen: View {
    let noteId: String
    let focusOnOpen: Bool
    let onClose: () -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    @State private var edits: Int = 0
    @State private var formatState = FormatState()
    @State private var tray: EditorTray = .none
    @State private var viewingMedia: ViewingMediaItem?
    @State private var showInfo = false
    @State private var confirmSave = false
    @State private var confirmDelete = false
    @State private var deleted = false
    @State private var initialized = false

    // Media pickers
    @State private var showPhotoPicker = false
    @State private var photoPickerFilter: PHPickerFilter = .images
    @State private var photoPickerIsVideo = false
    @State private var showAudioPicker = false
    @State private var showVideoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?

    @FocusState private var titleFocused: Bool
    @State private var editorController = RichEditorController()
    @State private var autosaveTask: Task<Void, Never>?

    private var effectiveFontSize: CGFloat {
        CGFloat(appState.settings.textSize)
    }

    private var resolvedDark: Bool {
        glass.dark
    }

    private var swatchColor: Color {
        switch appState.themeStore.theme {
        case .ocean: return palette.primary
        case .pepper: return palette.primary
        case .cherry: return palette.primary
        case .tokyo: return palette.primary
        }
    }

    private var uiPrimary: UIColor {
        switch appState.themeStore.theme {
        case .ocean: return resolvedDark ? Carbon.cyan40.uiColor : Carbon.cyan60.uiColor
        case .pepper: return resolvedDark ? Carbon.blue40.uiColor : Carbon.blue60.uiColor
        case .cherry: return Solarized.pink.uiColor
        case .tokyo: return Tokyo.blue.uiColor
        }
    }

    private var uiError: UIColor {
        switch appState.themeStore.theme {
        case .ocean, .pepper: return resolvedDark ? Pepper.redLight.uiColor : Pepper.redDark.uiColor
        case .cherry: return Solarized.red.uiColor
        case .tokyo: return Tokyo.red.uiColor
        }
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // Reserve top bar height
                Spacer().frame(height: 58)

                // Title input
                ZStack(alignment: .leading) {
                    if title.isEmpty {
                        Text("Title")
                            .font(.custom("Inter-Regular", size: effectiveFontSize + 11).weight(.semibold))
                            .foregroundStyle(palette.onSurfaceVariant.opacity(0.6))
                            .padding(.horizontal, 20)
                    }
                    TextField("", text: $title)
                        .font(.custom("Inter-Regular", size: effectiveFontSize + 11).weight(.semibold))
                        .foregroundStyle(palette.onSurface)
                        .tint(palette.primary)
                        .textInputAutocapitalization(.sentences)
                        .focused($titleFocused)
                        .padding(.horizontal, 20)
                        .accessibilityIdentifier("editor.title")
                        .onChange(of: title) { _ in
                            edits += 1
                            scheduleAutosaveIfNeeded()
                        }
                }

                // EDITED timestamp
                let activeNote = appState.repo.get(noteId)
                MonoSmallLabel(
                    "EDITED \(formatNoceanTime(timeMillis: activeNote?.updatedAt ?? createdAt))",
                    color: palette.onSurfaceVariant
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 20)
                .padding(.top, 6)
                .padding(.bottom, 4)

                // Rich text body
                RichEditorView(
                    controller: editorController,
                    baseFontSize: effectiveFontSize,
                    textColor: palette.onSurface.uiColor,
                    darkMedia: resolvedDark,
                    accentColor: uiPrimary,
                    resolveMediaFile: { fileName in
                        appState.repo.mediaFile(fileName)
                    },
                    onFormatStateChanged: { state in
                        if formatState != state {
                            formatState = state
                        }
                    },
                    onUserEdit: {
                        edits += 1
                        scheduleAutosaveIfNeeded()
                    },
                    onMediaClick: { attachment, startUTF16 in
                        viewingMedia = ViewingMediaItem(
                            kind: attachment.kind,
                            fileName: attachment.fileName,
                            label: attachment.label,
                            startUTF16: startUTF16
                        )
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Top bar
            VStack {
                HStack(spacing: 8) {
                    GlassIconButton(systemName: "chevron.left", label: "Back") {
                        closeEditor()
                    }
                    Spacer()
                    GlassIconButton(
                        systemName: "square.and.arrow.up",
                        label: "Share note",
                        tint: glass.success
                    ) {
                        shareNote()
                    }
                    GlassIconButton(systemName: "info.circle", label: "Note info") {
                        if !appState.settings.prompt {
                            persistDraft()
                        }
                        editorController.dismissKeyboard()
                        showInfo = true
                    }
                    GlassIconButton(
                        systemName: "trash",
                        label: "Move to Trash",
                        tint: palette.error
                    ) {
                        confirmDelete = true
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)

                Spacer()
            }

            // Bottom formatting toolbar riding above keyboard
            VStack(spacing: 0) {
                Spacer()
                VStack(spacing: 10) {
                    GlassToastView(message: appState.toast)

                    if tray == .fonts {
                        FontTrayView(selectedFontId: formatState.fontId) { fontId in
                            editorController.setFont(fontId)
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if tray == .media {
                        MediaTrayView(
                            onImage: {
                                photoPickerIsVideo = false
                                photoPickerFilter = .images
                                showPhotoPicker = true
                            },
                            onVideo: {
                                photoPickerIsVideo = true
                                showVideoPicker = true
                            },
                            onAudio: {
                                showAudioPicker = true
                            }
                        )
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    formattingBar
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
        }
        .task {
            loadInitialStateIfNeeded()
            if focusOnOpen {
                try? await Task.sleep(nanoseconds: 250_000_000)
                editorController.focusAndShowKeyboard()
            }
        }
        .onDisappear {
            autosaveTask?.cancel()
            if !appState.settings.prompt && !deleted {
                persistDraft()
            }
        }
        .fullScreenCover(item: $viewingMedia) { item in
            MediaViewer(
                kind: item.kind,
                fileURL: appState.repo.mediaFile(item.fileName),
                label: item.label,
                onDismiss: {
                    viewingMedia = nil
                },
                onRemove: {
                    editorController.removeMedia(fileName: item.fileName, startUTF16: item.startUTF16)
                    viewingMedia = nil
                }
            )
        }
        .overlay {
            if showInfo {
                let snapshotBody = editorController.body()
                let activeNote = appState.repo.get(noteId)
                InfoScreen(
                    title: title,
                    richBody: snapshotBody,
                    createdAt: createdAt,
                    updatedAt: activeNote?.updatedAt ?? createdAt,
                    mediaByteProvider: { files in
                        files.reduce(Int64(0)) { partial, name in
                            let url = appState.repo.mediaFile(name)
                            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                            let size = (attrs?[.size] as? Int64) ?? 0
                            return partial + size
                        }
                    },
                    onBack: {
                        showInfo = false
                    }
                )
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $selectedPhotoItem,
            matching: photoPickerFilter
        )
        .onChange(of: selectedPhotoItem) { newItem in
            guard let newItem = newItem else { return }
            selectedPhotoItem = nil
            handlePhotoPickerItem(newItem)
        }
        .fileImporter(
            isPresented: $showAudioPicker,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            handleFileImportResult(result)
        }
        .fileImporter(
            isPresented: $showVideoPicker,
            allowedContentTypes: [.movie],
            allowsMultipleSelection: false
        ) { result in
            handleFileImportResult(result)
        }
        .alert("Save changes?", isPresented: $confirmSave) {
            Button("Save") {
                confirmSave = false
                persistDraft()
                leaveEditor()
            }
            Button("Discard", role: .destructive) {
                confirmSave = false
                leaveEditor()
            }
        } message: {
            let draftBody = editorController.body()
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && draftBody.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Saving an empty note moves the previous version to Trash.")
            } else {
                Text("Discarding will lose your changes to this note.")
            }
        }
        .alert("Move to Trash?", isPresented: $confirmDelete) {
            Button("Move to Trash", role: .destructive) {
                confirmDelete = false
                persistDraft()
                deleted = true
                appState.moveToTrash(id: noteId)
                leaveEditor()
            }
            Button("Cancel", role: .cancel) {
                confirmDelete = false
            }
        } message: {
            Text("You can restore this note and its media from Trash.")
        }
    }

    private var formattingBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(1...3, id: \.self) { level in
                    ToolToggle(
                        selected: formatState.heading == level,
                        accessibilityLabel: "H\(level)"
                    ) {
                        toggleTray(.none)
                        editorController.toggleHeading(level)
                    } content: {
                        Text("H\(level)")
                            .font(.custom("Inter-Regular", size: 15).weight(.bold))
                    }
                }

                ToolbarDivider()

                ToolToggle(
                    selected: formatState.bold,
                    accessibilityLabel: "Bold"
                ) {
                    toggleTray(.none)
                    editorController.toggleBold()
                } content: {
                    Image(systemName: "bold")
                        .font(.system(size: 16, weight: .semibold))
                }

                ToolToggle(
                    selected: formatState.italic,
                    accessibilityLabel: "Italic"
                ) {
                    toggleTray(.none)
                    editorController.toggleItalic()
                } content: {
                    Image(systemName: "italic")
                        .font(.system(size: 16, weight: .semibold))
                }

                ToolbarDivider()

                FontButtonView(
                    fontId: formatState.fontId,
                    open: tray == .fonts
                ) {
                    toggleTray(tray == .fonts ? .none : .fonts)
                }

                ToolToggle(
                    selected: tray == .media,
                    accessibilityLabel: "Insert media"
                ) {
                    toggleTray(tray == .media ? .none : .media)
                } content: {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 16, weight: .semibold))
                }
            }
            .padding(5)
        }
        .background(
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(glass.tint)
            }
        )
        .overlay(
            Capsule().strokeBorder(
                LinearGradient(colors: [glass.borderTop, glass.borderBottom], startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            )
        )
    }

    // MARK: - Lifecycle & Persistence

    private func loadInitialStateIfNeeded() {
        guard !initialized else { return }
        initialized = true
        let initial = appState.draft.consumeNote(id: noteId) ?? appState.repo.get(noteId)
        createdAt = initial?.createdAt ?? Int64(Date().timeIntervalSince1970 * 1000.0)
        title = initial?.title ?? ""
        editorController.setBody(initial?.body ?? RichBody())
    }

    private func toggleTray(_ next: EditorTray) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            tray = next
        }
    }

    private func scheduleAutosaveIfNeeded() {
        guard !appState.settings.prompt, edits > 0 else { return }
        autosaveTask?.cancel()
        autosaveTask = Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                persistDraft()
            }
        }
    }

    private func persistDraft() {
        guard !deleted else { return }
        let body = editorController.body()
        let activeNote = appState.repo.get(noteId)
        if appState.settings.prompt, let activeNote = activeNote {
            appState.draft.note = activeNote
        }
        _ = appState.persistEditorDraft(noteId: noteId, title: title, body: body, createdAt: createdAt)
    }

    private func closeEditor() {
        editorController.dismissKeyboard()
        if appState.settings.prompt {
            if hasChanges(saved: appState.repo.get(noteId), title: title, body: editorController.body()) {
                confirmSave = true
                return
            }
        } else {
            persistDraft()
        }
        leaveEditor()
    }

    private func leaveEditor() {
        appState.draft.note = nil
        onClose()
    }

    private func shareNote() {
        let raw = editorController.body().text.replacingOccurrences(of: MEDIA_CHAR_STRING, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTitle.isEmpty && raw.isEmpty {
            appState.showToast("Nothing to share yet")
            return
        }
        let parts = [trimmedTitle, raw].filter { !$0.isEmpty }
        let combined = parts.joined(separator: "\n\n")
        let activity = UIActivityViewController(activityItems: [combined], applicationActivities: nil)
        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let root = windowScene.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? windowScene.windows.first?.rootViewController {
            var top = root
            while let presented = top.presentedViewController {
                top = presented
            }
            activity.popoverPresentationController?.sourceView = top.view
            activity.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: 60, width: 1, height: 1)
            top.present(activity, animated: true)
        }
    }

    // MARK: - Media Handling

    private func handlePhotoPickerItem(_ item: PhotosPickerItem) {
        toggleTray(.none)
        Task {
            defer { selectedPhotoItem = nil }
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                await MainActor.run { appState.showToast("That file type isn't supported") }
                return
            }
            let ext = photoPickerIsVideo ? "mov" : "jpg"
            let displayName = photoPickerIsVideo ? "Video.mov" : "Photo.jpg"
            let tempName = "picked-\(UUID().uuidString).\(ext)"
            let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(tempName)
            do {
                try data.write(to: tempURL, options: .atomic)
                defer { try? FileManager.default.removeItem(at: tempURL) }
                if let media = appState.repo.importMedia(from: tempURL, preferredName: displayName) {
                    await MainActor.run {
                        editorController.insertMedia(kind: media.kind, fileName: media.fileName, label: media.displayName)
                    }
                } else {
                    await MainActor.run { appState.showToast("That file type isn't supported") }
                }
            } catch {
                await MainActor.run { appState.showToast("That file type isn't supported") }
            }
        }
    }

    private func handleFileImportResult(_ result: Result<[URL], Error>) {
        toggleTray(.none)
        guard case .success(let urls) = result, let url = urls.first else { return }
        if let media = appState.repo.importMedia(from: url) {
            editorController.insertMedia(kind: media.kind, fileName: media.fileName, label: media.displayName)
        } else {
            appState.showToast("That file type isn't supported")
        }
    }
}

// MARK: - Editor Toolbar Subviews

private struct FontButtonView: View {
    let fontId: String
    let open: Bool
    let action: () -> Void

    @Environment(\.noceanPalette) private var palette

    var body: some View {
        let font = NoteFonts.byId(fontId) ?? NoteFonts.all[0]
        Button(action: action) {
            HStack(spacing: 6) {
                Text("Aa")
                    .font(NoceanTypography.custom(fontId: font.id, size: 17))
                    .foregroundStyle(palette.onSurface)
                Text(font.label)
                    .font(.custom("GeistMono-Regular", size: 11))
                    .foregroundStyle(palette.onSurfaceVariant)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(
                open ? palette.primary.opacity(0.16) : Color.clear,
                in: Capsule()
            )
        }
        .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
        .accessibilityLabel("Font \(font.label)")
        .accessibilityIdentifier("btn.fontPicker")
    }
}

private struct FontTrayView: View {
    let selectedFontId: String
    let onSelect: (String) -> Void

    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(NoteFonts.all, id: \.id) { font in
                    let active = font.id == selectedFontId
                    Button {
                        onSelect(font.id)
                    } label: {
                        VStack(spacing: 2) {
                            Text("Aa")
                                .font(NoceanTypography.custom(fontId: font.id, size: 22))
                                .foregroundStyle(active ? palette.primary : palette.onSurface)
                            Text(font.label)
                                .font(.custom("GeistMono-Regular", size: 10))
                                .foregroundStyle(palette.onSurfaceVariant)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            active ? palette.primary.opacity(0.18) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                    }
                    .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
                    .accessibilityIdentifier("font.option.\(font.id)")
                }
            }
            .padding(6)
        }
        .modifier(GlassCardModifier(tint: glass.tint, glass: glass, cornerRadius: 24))
    }
}

private struct MediaTrayView: View {
    let onImage: () -> Void
    let onVideo: () -> Void
    let onAudio: () -> Void

    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass

    var body: some View {
        HStack(spacing: 4) {
            MediaChoiceButton(systemName: "photo", label: "Image", action: onImage)
            MediaChoiceButton(systemName: "film", label: "Video", action: onVideo)
            MediaChoiceButton(systemName: "waveform", label: "Audio", action: onAudio)
        }
        .padding(6)
        .modifier(GlassCardModifier(tint: glass.tint, glass: glass, cornerRadius: 24))
    }
}

private struct MediaChoiceButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    @Environment(\.noceanPalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemName)
                    .font(.system(size: 16))
                    .foregroundStyle(palette.primary)
                Text(label)
                    .font(.custom("Inter-Regular", size: 14).weight(.semibold))
                    .foregroundStyle(palette.onSurface)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
        .accessibilityLabel(label)
        .accessibilityIdentifier("media.option.\(label)")
    }
}
