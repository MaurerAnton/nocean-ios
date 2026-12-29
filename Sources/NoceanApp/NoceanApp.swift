// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import UIKit
import BackgroundTasks
import NoceanCore

@main
struct NoceanAppMain: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState: AppState
    @StateObject private var themeStore: ThemeStore

    init() {
        let launchArgs = ProcessInfo.processInfo.arguments
        let isUITesting = launchArgs.contains("--ui-testing") || launchArgs.contains("--ui-testing-reset")
        let defaults: UserDefaults = isUITesting ? Self.makeIsolatedUITestDefaults() : .standard
        let settingsStore = SettingsStore(defaults: defaults)
        let themeStore = ThemeStore(defaults: defaults)
        let searchStore = SearchModeStore(defaults: defaults)
        let backupManager = BackupManager(defaults: defaults)
        let repoURL: URL
        if isUITesting {
            repoURL = FileManager.default.temporaryDirectory.appendingPathComponent("nocean-uitest", isDirectory: true)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            repoURL = appSupport.appendingPathComponent("Nocean", isDirectory: true)
        }
        let repo = NoteRepository(rootDirectory: repoURL)
        let state = AppState(
            repo: repo,
            settingsStore: settingsStore,
            themeStore: themeStore,
            searchModeStore: searchStore,
            backupManager: backupManager
        )
        self._themeStore = StateObject(wrappedValue: themeStore)
        self._appState = StateObject(wrappedValue: state)
        appDelegate.backupManager = backupManager
        appDelegate.repo = repo
    }

    var body: some Scene {
        WindowGroup {
            RootContainerView()
                .environmentObject(appState)
                .environmentObject(themeStore)
                .environmentObject(appState.searchModeStore)
                .environmentObject(appState.backupManager)
                .preferredColorScheme(preferredColorScheme)
        }
    }

    private var preferredColorScheme: ColorScheme? {
        if themeStore.theme.forceDark { return .dark }
        if themeStore.theme.forceLight { return .light }
        switch themeStore.mode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    private static func makeIsolatedUITestDefaults() -> UserDefaults {
        let suiteName = "com.maureranton.nocean.uitest"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-reset") {
            defaults.removePersistentDomain(forName: suiteName)
            let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("nocean-uitest", isDirectory: true)
            try? FileManager.default.removeItem(at: tmpDir)
        }
        return defaults
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    var backupManager: BackupManager?
    var repo: NoteRepository?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        NoteFonts.ensureFontsRegistered()
        if let manager = backupManager, let repo = repo {
            manager.registerBackgroundTask(repo: repo)
        }
        return true
    }
}

/// Root SwiftUI container holding the active theme environment, drifting aurora backdrop, and note list/editor transitions.
struct RootContainerView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.colorScheme) private var systemColorScheme

    @State private var openNoteId: String?
    @State private var focusOnOpen: Bool = false

    private var resolvedDark: Bool {
        themeStore.theme.resolveDark(systemDark: systemColorScheme == .dark, mode: themeStore.mode)
    }

    private var palette: ThemePalette {
        themeStore.theme.palette(dark: resolvedDark)
    }

    private var glass: GlassColors {
        themeStore.theme.glass(dark: resolvedDark)
    }

    var body: some View {
        ZStack {
            AuroraBackdrop(glass: glass)
                .ignoresSafeArea()

            if appState.loaded {
                if let id = openNoteId {
                    EditorScreen(
                        noteId: id,
                        focusOnOpen: focusOnOpen,
                        onClose: {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                                openNoteId = nil
                            }
                            appState.refreshFromRepo()
                        }
                    )
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.94).combined(with: .opacity),
                        removal: .scale(scale: 1.04).combined(with: .opacity)
                    ))
                    .id("editor-\(id)")
                } else {
                    NoteListScreen(
                        onOpen: { id in
                            focusOnOpen = false
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                                openNoteId = id
                            }
                        },
                        onCreate: {
                            focusOnOpen = true
                            let newId = UUID().uuidString.lowercased()
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                                openNoteId = newId
                            }
                        }
                    )
                    .transition(.asymmetric(
                        insertion: .scale(scale: 1.06).combined(with: .opacity),
                        removal: .scale(scale: 0.92).combined(with: .opacity)
                    ))
                    .id("list-\(appState.inTrash)")
                }
            }
        }
        .environment(\.noceanPalette, palette)
        .environment(\.noceanGlass, glass)
        .environment(\.colorScheme, resolvedDark ? .dark : .light)
        .onAppear {
            appState.refreshFromRepo()
            if let opened = appState.handleIncomingShareIfReady(openNoteId: openNoteId) {
                focusOnOpen = true
                openNoteId = opened
            }
        }
        .onReceive(appState.$incomingShare) { _ in
            if let opened = appState.handleIncomingShareIfReady(openNoteId: openNoteId) {
                focusOnOpen = true
                openNoteId = opened
            }
        }
    }
}
