// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Combine

/// App-wide persistent theme & color mode preferences, matching `Theme.kt` / `MainActivity.kt`.
public final class ThemeStore: ObservableObject {
    private let defaults: UserDefaults
    private let prefix: String

    @Published public var theme: AppTheme {
        didSet { defaults.set(theme.rawValue, forKey: prefix + "theme") }
    }

    @Published public var mode: ThemeMode {
        didSet { defaults.set(mode.rawValue, forKey: prefix + "themeMode") }
    }

    public init(defaults: UserDefaults = .standard, prefix: String = "nocean.") {
        self.defaults = defaults
        self.prefix = prefix
        let savedTheme = defaults.string(forKey: prefix + "theme")
        self.theme = AppTheme(rawValue: savedTheme ?? "") ?? .ocean
        let savedMode = defaults.string(forKey: prefix + "themeMode")
        self.mode = ThemeMode(rawValue: savedMode ?? "") ?? .system
    }

    public func resolveDark(systemDark: Bool) -> Bool {
        theme.resolveDark(systemDark: systemDark, mode: mode)
    }
}

/// Stores the latest search mode across launches, matching upstream `prefs.getString("searchMode", null)`.
public final class SearchModeStore: ObservableObject {
    private let defaults: UserDefaults
    private let prefix: String

    @Published public var mode: NoteSearchMode {
        didSet { defaults.set(mode.rawValue, forKey: prefix + "searchMode") }
    }

    public init(defaults: UserDefaults = .standard, prefix: String = "nocean.") {
        self.defaults = defaults
        self.prefix = prefix
        let saved = defaults.string(forKey: prefix + "searchMode")
        self.mode = NoteSearchMode.byName(saved)
    }

    public func cycle() {
        mode = mode.next()
    }
}

/// Lightweight draft holder surviving modal/prompt-mode presentation, matching `EditorDraft`.
public final class EditorDraft {
    public var note: Note?

    public init() {}

    public func consumeNote(id: String) -> Note? {
        guard let note = note, note.id == id else { return nil }
        return note
    }
}

/// Incoming text payload shared into Nocean from another app, matching `SharedText`.
public struct SharedText: Equatable, Sendable {
    public let subject: String?
    public let text: String

    public init(subject: String?, text: String) {
        self.subject = subject
        self.text = text
    }
}

/// Main-actor state coordinator for the app (notes list, trash toggle, search, settings, editor persistence).
@MainActor
public final class AppState: ObservableObject {
    public let repo: NoteRepository
    public let settingsStore: SettingsStore
    public let themeStore: ThemeStore
    public let searchModeStore: SearchModeStore
    public let backupManager: BackupManager
    public let draft: EditorDraft

    @Published public var notes: [Note] = []
    @Published public var loaded: Bool = false
    @Published public var settings: NoteSettings
    @Published public var inTrash: Bool = false
    @Published public var query: String = ""
    @Published public var searching: Bool = false
    @Published public var toast: String?
    @Published public var incomingShare: SharedText?

    private var toastTask: Task<Void, Never>?

    public init(
        repo: NoteRepository,
        settingsStore: SettingsStore = SettingsStore(),
        themeStore: ThemeStore = ThemeStore(),
        searchModeStore: SearchModeStore = SearchModeStore(),
        backupManager: BackupManager = BackupManager(),
        draft: EditorDraft = EditorDraft()
    ) {
        self.repo = repo
        self.settingsStore = settingsStore
        self.themeStore = themeStore
        self.searchModeStore = searchModeStore
        self.backupManager = backupManager
        self.draft = draft
        self.settings = settingsStore.loadSettings()
        refreshFromRepo()
    }

    public func refreshFromRepo() {
        self.notes = repo.notes
        self.loaded = repo.loaded
    }

    /// Active notes (not in trash) sorted per `settings.order`; or trashed notes sorted by newest deletion.
    public var orderedNotes: [Note] {
        if inTrash {
            return notes.filter { $0.deletedAt != nil }
                .sorted { ($0.deletedAt ?? 0) > ($1.deletedAt ?? 0) }
        }
        return notes.filter { $0.deletedAt == nil }
            .sorted { settings.order.compare($0, $1) }
    }

    public func searchResult() -> NoteSearchResult {
        searchNotes(notes: orderedNotes, query: query, mode: searchModeStore.mode)
    }

    public func showToast(_ message: String) {
        toastTask?.cancel()
        toast = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    public func saveNote(_ note: Note) {
        repo.save(note)
        refreshFromRepo()
    }

    public func setPinned(id: String, pinned: Bool) {
        repo.setPinned(id: id, pinned: pinned)
        refreshFromRepo()
    }

    public func moveToTrash(id: String) {
        repo.moveToTrash(id: id)
        refreshFromRepo()
    }

    public func restore(id: String) {
        repo.restore(id: id)
        refreshFromRepo()
        showToast("Note restored")
    }

    public func deleteForever(id: String) {
        repo.deleteForever(id: id)
        refreshFromRepo()
    }

    public func switchList() {
        inTrash.toggle()
        query = ""
        searching = false
    }

    public func updateSettings(_ newSettings: NoteSettings) {
        let clamped = newSettings.clamped()
        settings = clamped
        settingsStore.saveSettings(clamped)
    }

    /// Consumes a shared plain-text payload if loaded and no note is currently open.
    public func handleIncomingShareIfReady(openNoteId: String?) -> String? {
        guard let shared = incomingShare, loaded, openNoteId == nil else { return nil }
        let now = Int64(Date().timeIntervalSince1970 * 1000.0)
        let note = Note(
            id: UUID().uuidString.lowercased(),
            title: shared.subject ?? "",
            body: RichBody(text: shared.text),
            createdAt: now,
            updatedAt: now
        )
        saveNote(note)
        incomingShare = nil
        return note.id
    }

    /// Persists an editor draft following upstream `EditorScreen.persist()` semantics.
    /// Returns `true` if the note was updated or trashed.
    @discardableResult
    public func persistEditorDraft(noteId: String, title: String, body: RichBody, createdAt: Int64) -> Bool {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = body.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = repo.get(noteId)
        if trimmedTitle.isEmpty && trimmedBody.isEmpty {
            if existing != nil {
                repo.moveToTrash(id: noteId)
                refreshFromRepo()
            }
            return false
        }
        if let existing = existing,
           existing.deletedAt == nil,
           existing.title == title,
           existing.body == body {
            return true
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000.0)
        let note = Note(
            id: noteId,
            title: title,
            body: body,
            createdAt: createdAt,
            updatedAt: now,
            pinned: existing?.pinned ?? false
        )
        saveNote(note)
        return true
    }
}
