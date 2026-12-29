// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import UniformTypeIdentifiers
import NoceanCore

/// Full settings screen matching upstream `SettingsScreen.kt`:
/// Appearance (View, Text size, Card dates, Theme, ModePicker), Behaviour (Ask before saving, Sort notes),
/// Content density (Title lines, Preview lines), Backup (Export/Import ZIP + Automatic backups), and About.
struct SettingsScreen: View {
    let onBack: () -> Void

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeStore: ThemeStore
    @EnvironmentObject private var backupManager: BackupManager
    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass
    @Environment(\.openURL) private var openURL

    @State private var showExportPicker = false
    @State private var exportFileURL: URL?
    @State private var showImportPicker = false
    @State private var showFolderPicker = false
    @State private var backupToast: String?
    @State private var showGitHubURL = false

    private var settings: NoteSettings { appState.settings }

    var body: some View {
        ZStack {
            AuroraBackdrop(glass: glass)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    GlassIconButton(systemName: "chevron.left", label: "Back to notes") {
                        onBack()
                    }
                    Text("Settings")
                        .font(.custom("Inter-Regular", size: 32).weight(.bold))
                        .foregroundStyle(palette.onSurface)
                        .accessibilityIdentifier("settings.title")
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        appearanceSection
                        behaviourSection
                        densitySection
                        backupSection
                        aboutSection
                        Spacer().frame(height: 16)
                    }
                    .padding(.horizontal, 16)
                }
                .accessibilityIdentifier("settings.scroll")
            }
        }
        .sheet(isPresented: $showExportPicker) {
            if let url = exportFileURL {
                DocumentExportPicker(fileURL: url) { completed in
                    showExportPicker = false
                    if completed {
                        backupToast = "Backup ZIP saved"
                    }
                }
                .ignoresSafeArea()
            }
        }
        .fileImporter(
            isPresented: $showImportPicker,
            allowedContentTypes: [.zip, .data],
            allowsMultipleSelection: false
        ) { result in
            handleImportResult(result)
        }
        .fileImporter(
            isPresented: $showFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            handleFolderPickResult(result)
        }
    }

    // MARK: - Sections

    private var appearanceSection: some View {
        SettingsSectionCard(title: "Appearance") {
            SettingsChoiceRow(
                label: "View",
                currentText: settings.list ? "List" : "Grid",
                identifier: "settings.choice.view",
                options: ["Grid", "List"]
            ) { selected in
                var next = settings
                next.list = (selected == "List")
                appState.updateSettings(next)
            }

            SettingsRangeRow(
                label: "Text size",
                value: settings.textSize,
                range: NoteSettings.textSizeRange,
                suffix: " sp",
                identifier: "settings.range.textSize"
            ) { newValue in
                if newValue != settings.textSize {
                    var next = settings
                    next.textSize = newValue
                    appState.updateSettings(next)
                }
            }

            SettingsChoiceRow(
                label: "Card dates",
                currentText: settings.date.label,
                identifier: "settings.choice.date",
                options: CardDate.allCases.map(\.label)
            ) { selectedLabel in
                if let match = CardDate.allCases.first(where: { $0.label == selectedLabel }) {
                    var next = settings
                    next.date = match
                    appState.updateSettings(next)
                }
            }

            SettingsChoiceRow(
                label: "Theme",
                currentText: themeStore.theme.label,
                identifier: "settings.choice.theme",
                options: AppTheme.allCases.map(\.label)
            ) { selectedLabel in
                if let match = AppTheme.allCases.first(where: { $0.label == selectedLabel }) {
                    themeStore.theme = match
                }
            }

            ModePickerView()
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
    }

    private var behaviourSection: some View {
        SettingsSectionCard(title: "Behaviour") {
            HStack {
                Text("Ask before saving")
                    .foregroundStyle(palette.onSurface)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { settings.prompt },
                    set: { value in
                        var next = settings
                        next.prompt = value
                        appState.updateSettings(next)
                    }
                ))
                .labelsHidden()
                .tint(palette.primary)
                .accessibilityIdentifier("settings.toggle.prompt")
            }

            SettingsHint(
                settings.prompt
                    ? "Choose Save or Discard when you leave a note. Unsaved edits can be lost if iOS closes the app."
                    : "Changes save automatically as you type."
            )

            SettingsChoiceRow(
                label: "Sort notes",
                currentText: settings.order.label,
                identifier: "settings.choice.order",
                options: NoteOrder.allCases.map(\.label)
            ) { selectedLabel in
                if let match = NoteOrder.allCases.first(where: { $0.label == selectedLabel }) {
                    var next = settings
                    next.order = match
                    appState.updateSettings(next)
                }
            }

            SettingsHint("Pinned notes always appear first.")
        }
    }

    private var densitySection: some View {
        SettingsSectionCard(title: "Content density") {
            SettingsRangeRow(
                label: "Title lines",
                value: settings.titleLines,
                range: NoteSettings.titleLinesRange,
                suffix: "",
                identifier: "settings.range.titleLines"
            ) { newValue in
                if newValue != settings.titleLines {
                    var next = settings
                    next.titleLines = newValue
                    appState.updateSettings(next)
                }
            }

            SettingsRangeRow(
                label: "Preview lines",
                value: settings.previewLines,
                range: NoteSettings.previewLinesRange,
                suffix: "",
                identifier: "settings.range.previewLines"
            ) { newValue in
                if newValue != settings.previewLines {
                    var next = settings
                    next.previewLines = newValue
                    appState.updateSettings(next)
                }
            }
        }
    }

    private var backupSection: some View {
        SettingsSectionCard(title: "Backup") {
            HStack(spacing: 12) {
                Button("Export ZIP") {
                    performManualExport()
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.primary)
                .accessibilityIdentifier("backup.export")

                Button("Import ZIP") {
                    showImportPicker = true
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("backup.import")
            }

            if let backupToast = backupToast {
                SettingsHint(backupToast)
                    .accessibilityIdentifier("backup.toast")
            }

            SettingsHint("Backups include notes and media. Trash is excluded.")

            Rectangle()
                .fill(palette.outline.opacity(0.4))
                .frame(height: 1)
                .padding(.vertical, 4)

            HStack {
                Text("Automatic backups")
                    .foregroundStyle(palette.onSurface)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { backupManager.enabled },
                    set: { on in
                        if on && backupManager.folderPath == nil {
                            showFolderPicker = true
                        } else {
                            backupManager.schedule(enabled: on, hours: backupManager.hours)
                        }
                    }
                ))
                .labelsHidden()
                .tint(palette.primary)
                .accessibilityIdentifier("backup.auto.toggle")
            }

            if backupManager.enabled {
                if let folder = backupManager.folderPath {
                    SettingsHint(URL(fileURLWithPath: folder).lastPathComponent)
                    Button("Change folder") {
                        showFolderPicker = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.primary)
                }

                SettingsChoiceRow(
                    label: "Frequency",
                    currentText: backupManager.frequencyLabel(backupManager.hours),
                    identifier: "backup.choice.frequency",
                    options: BackupManager.allowedFrequencies.map { backupManager.frequencyLabel($0) }
                ) { selected in
                    if let hours = BackupManager.allowedFrequencies.first(where: { backupManager.frequencyLabel($0) == selected }) {
                        backupManager.schedule(enabled: true, hours: hours)
                    }
                }

                SettingsRangeRow(
                    label: "Backups to keep",
                    value: backupManager.keep,
                    range: 1...30,
                    suffix: "",
                    identifier: "backup.range.keep"
                ) { newValue in
                    if newValue != backupManager.keep {
                        backupManager.setKeep(newValue)
                    }
                }

                SettingsHint("iOS schedules background refresh within system limits. Older automatic backups in this folder are removed after a successful backup.")

                if backupManager.lastBackup > 0 {
                    SettingsHint("Last backup · \(formatNoceanTime(timeMillis: backupManager.lastBackup))")
                }
                if let err = backupManager.lastError {
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.error)
                }
            }
        }
    }

    private var aboutSection: some View {
        SettingsSectionCard(title: "About") {
            Text("Nocean \(appVersion)")
                .font(.custom("Inter-Regular", size: 17).weight(.semibold))
                .foregroundStyle(palette.onSurface)
            SettingsHint("© 2026 Auriel · Original MIT License · iOS Port AGPL-3.0-only")

            Button("View on GitHub") {
                if let url = URL(string: "https://github.com/AurielSolaris/Nocean") {
                    openURL(url)
                    showGitHubURL = true
                }
            }
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(palette.primary)
            .accessibilityIdentifier("about.github")

            if showGitHubURL {
                SettingsHint("https://github.com/AurielSolaris/Nocean")
            }
        }
    }

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.2.3"
    }

    // MARK: - Backup Actions

    private func performManualExport() {
        do {
            let exported = try ZipBackup.export(repo: appState.repo)
            let count = exported.count
            let filename = ZipBackup.defaultExportFilename()
            let tempDir = FileManager.default.temporaryDirectory
            let fileURL = tempDir.appendingPathComponent(filename)
            try exported.data.write(to: fileURL, options: .atomic)
            backupToast = "Exported \(count) \(count == 1 ? "note" : "notes")"
            self.exportFileURL = fileURL
            self.showExportPicker = true
        } catch {
            backupToast = "Export failed: \(error.localizedDescription)"
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let imported = try ZipBackup.importBackup(repo: appState.repo, archiveData: data)
            appState.refreshFromRepo()
            var message = "Imported \(imported.notesImported) \(imported.notesImported == 1 ? "note" : "notes")"
            if imported.notesSkipped > 0 {
                message += " · \(imported.notesSkipped) already up to date"
            }
            backupToast = message
        } catch {
            backupToast = "Import failed: \(error.localizedDescription)"
        }
    }

    private func handleFolderPickResult(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let folderURL = urls.first else { return }
        let access = folderURL.startAccessingSecurityScopedResource()
        let path = folderURL.path
        if !FileManager.default.fileExists(atPath: path) {
            if access { folderURL.stopAccessingSecurityScopedResource() }
            backupToast = "Folder access denied. Choose another folder."
            return
        }
        backupManager.setFolder(path)
    }
}

// MARK: - Subcomponents

private struct SettingsSectionCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.custom("Inter-Regular", size: 20).weight(.semibold))
                .foregroundStyle(palette.primary)
                .accessibilityIdentifier("settings.section.\(title)")
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .modifier(GlassCardModifier(tint: glass.cardTint, glass: glass, cornerRadius: 22))
    }
}

private struct SettingsHint: View {
    let text: String
    @Environment(\.noceanPalette) private var palette

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(palette.onSurfaceVariant)
    }
}

private struct SettingsChoiceRow: View {
    let label: String
    let currentText: String
    let identifier: String
    let options: [String]
    let onChange: (String) -> Void

    @Environment(\.noceanPalette) private var palette

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(palette.onSurface)
            Spacer(minLength: 8)
            Menu {
                ForEach(options, id: \.self) { option in
                    Button {
                        onChange(option)
                    } label: {
                        if option == currentText {
                            Label(option, systemImage: "checkmark")
                        } else {
                            Text(option)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(currentText)
                        .foregroundStyle(palette.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.primary)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
            }
            .accessibilityLabel("\(label): \(currentText)")
            .accessibilityIdentifier(identifier)
        }
        .frame(minHeight: 40)
    }
}

private struct SettingsRangeRow: View {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    let suffix: String
    let identifier: String
    let onChange: (Int) -> Void

    @Environment(\.noceanPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .foregroundStyle(palette.onSurface)
                Spacer()
                Text("\(value)\(suffix)")
                    .foregroundStyle(palette.primary)
                    .accessibilityIdentifier("\(identifier).value")
            }
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { onChange(Int($0.rounded())) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound),
                step: 1
            )
            .tint(palette.primary)
        }
        .padding(.top, 4)
    }
}

private struct DocumentExportPicker: UIViewControllerRepresentable {
    let fileURL: URL
    let onCompletion: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCompletion: onCompletion)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [fileURL], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onCompletion: (Bool) -> Void

        init(onCompletion: @escaping (Bool) -> Void) {
            self.onCompletion = onCompletion
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onCompletion(true)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCompletion(false)
        }
    }
}
