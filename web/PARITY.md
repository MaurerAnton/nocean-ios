<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Nocean Web PWA Parity Matrix

- Upstream Android repo: `AurielSolaris/Nocean` (`AGPL-3.0-only`)
- iOS Swift reference port: `Sources/NoceanCore/` + `Sources/NoceanApp/` (7,415 source LOC)
- Web PWA implementation: `web/src/core/` + `web/src/ui/`

| Swift / Android Module | Web TypeScript Module | Status |
|---|---|---|
| `Models.swift` | `web/src/core/models.ts` | Complete: `SpanData` UTF-16 offsets, `RichBody`, `Note`, `MediaKind`, 9-font catalog, stats & preview helpers |
| `RichTextEngine.swift` + `RichTextStyles.swift` | `web/src/core/richTextEngine.ts` | Complete: bold/italic/heading/font span toggles/merging/splitting, paragraph levels, UTF-16 text replacement, inline media insert/remove |
| `NoteSearch.swift` | `web/src/core/noteSearch.ts` | Complete: Plain (`ABC`), Fuzzy subsequence ranking (`~` with word-boundary + title bonus + pin priority), Regex (`.*` with invalid-pattern error) |
| `NoteSettings.swift` | `web/src/core/noteSettings.ts` | Complete: 7 settings fields, clamping ranges, `CardDate` (Smart/DD/MM/YYYY/MM/DD/YYYY/YYYY-MM-DD), 4 `NoteOrder` sorts with pinned-first, `localStorage` persistence |
| `Theme.swift` | `web/src/core/theme.ts` | Complete: Ocean, Pepper, Cherry (light-only), Tokyo Night (dark-only) exact hex palettes + Auto/Light/Dark |
| `ZipArchive.swift` | `web/src/core/zipArchive.ts` | Complete: RFC-1951 ZIP writer/reader, IEEE 802.3 CRC-32 validation, zip-slip protection |
| `ZipBackup.swift` + `BackupManager.swift` | `web/src/core/noteRepository.ts` | Complete: `nocean-backup` manifest v1, `notes/<id>.json`, `media/<file>`, safe-name filtering, backup export/import |
| `NoteRepository.swift` + `NoteViewModel.swift` | `web/src/core/noteViewModel.ts` | Complete: offline notes/media storage, pin (preserving `updatedAt`), Trash/Restore/Delete Forever with orphan media cleanup, mergeImported newest-wins |
| `NoteFonts.swift` + `Resources/Fonts/*.ttf` (8 files) | `web/public/fonts/*.ttf` + CSS `@font-face` | Complete: all 8 bundled Google Fonts offline (Inter, Lora, Playfair Display, DM Serif Display, Nunito, Oswald, Caveat, Geist Mono) |
| `NoteListScreen` / `EditorScreen` / `RichEditorView` / `SettingsScreen` / `InfoScreen` / `MediaViewer` | `web/src/ui/app.ts` + `web/src/styles.css` | Complete: frosted-glass UI with drifting aurora backdrop, grid/list toggle, search bar, note editor with formatting toolbar, media previews, settings modal, backup export/import |
| PWA App Shell | `web/manifest.webmanifest` + `web/public/sw.js` + icons | Complete: installable offline PWA caching app shell, icons, and all 8 fonts |
