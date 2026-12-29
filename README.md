<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Nocean for iOS

**All the notes, none of the cloud.**

Nocean is a fast, fully offline rich-text notes app with a frosted-glass aesthetic and drifting aurora backdrop. This repository is a 100% native iOS port written in **Swift, SwiftUI, and UIKit** (`iOS 16.0+`) of the Android application [AurielSolaris/Nocean](https://github.com/AurielSolaris/Nocean) (commit `fa3c523`).

## Features

- **Offline Rich-Text Editor:** H1 / H2 / H3 headings (1.75x / 1.45x / 1.2x with bold), bold, italic, and per-range custom fonts backed by a native `UITextView` (`UIViewRepresentable`) and pure-Swift `RichTextEngine` using exact UTF-16 offsets compatible with Nocean's on-disk JSON format.
- **Bundled Google Fonts, Offline:** Inter, Lora, Playfair Display, DM Serif Display, Nunito, Oswald, Caveat, and Geist Mono are bundled directly in the app bundle under the SIL Open Font License — zero network access required.
- **Inline Media & Viewer:** Insert images (Photos picker), videos, and audio files. Inline previews decode asynchronously with bounded concurrency (`MediaRenderer`) and LRU caching. Tap any media item to open a full-screen viewer with pinch-to-zoom (1x–5x) for images and glass transport controls for video/audio.
- **Pure-Swift ZIP Backup & Restore:** Real RFC-1951 ZIP archive reader/writer (`ZipArchive.swift`) using Apple's `zlib` with CRC-32 validation, zip-slip rejection, manifest verification, and automatic background backup rotation (`BackupManager`).
- **Pinned Notes, Trash & Orphan Cleanup:** Pinning never changes a note's edited timestamp. Moving to Trash keeps notes and media restorable; permanent deletion refuses active notes and preserves media still shared by other notes. Old unused media (> 1 hour) is automatically cleaned up.
- **Three Search Modes:** Plain case-insensitive substring (`ABC`), Fuzzy subsequence ranking (`~` with title bonus and pin priority), and case-insensitive Regex (`.*`) with inline pattern error reporting.
- **Four Themes & Light/Dark Modes:** Ocean (IBM Carbon blue), Pepper (red primary / amber-coral), Cherry (Solarized Light + pink, light-only), and Tokyo Night (deep navy, dark-only), plus Auto / Light / Dark toggle with theme-following rules.
- **Note Info & Statistics:** Word, character, paragraph, heading, media counts, media-on-disk total, created/edited timestamps, and About details.
- **Fully Offline & Private:** No network requests, no analytics, no accounts.

## Storage Format

Each note is stored as a JSON file at `<AppSupport>/Nocean/notes/<id>.json`, and media files live in `<AppSupport>/Nocean/media/`:

```json
{
  "id": "note-id",
  "title": "Harbor journal",
  "body": {
    "text": "Evening at the pier\n\ufffc",
    "spans": [
      { "type": "heading", "start": 0, "end": 18, "value": "1" },
      { "type": "bold", "start": 19, "end": 25 },
      { "type": "image", "start": 30, "end": 31, "value": "sunset.png", "label": "sunset.png" }
    ]
  },
  "createdAt": 1789600000000,
  "updatedAt": 1789600000000,
  "pinned": true
}
```

Backup archives follow the exact layout:

```text
nocean-backup-YYYY-MM-DD.zip
├── manifest.json
├── notes/<id>.json
└── media/<file>
```

## Building & Testing

Requires macOS with Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
xcodegen generate
xcodebuild test -project Nocean.xcodeproj -scheme Nocean \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```

Continuous integration runs three jobs on every push:
1. `tidy` — SPDX headers, English-only text, zero stubs, and Swift/upstream LOC parity.
2. `ios-test` — Unit tests (`NoceanTests`) and XCUITest UI tests (`NoceanUITests`) on iOS Simulator with coverage reporting.
3. `ios-ipa` — Unsigned arm64 Release IPA build verified via `lipo`, `otool -l` (`LC_BUILD_VERSION`), and `otool -L`.

## Attribution & License

- Native iOS port: **AGPL-3.0-only** (`Copyright (C) 2026 Anton Maurer`).
- Upstream Nocean: [AurielSolaris/Nocean](https://github.com/AurielSolaris/Nocean), commit `fa3c523`, **MIT License**, `Copyright (c) 2026 Auriel`. See [NOTICE](NOTICE) and [LICENSE](LICENSE).
- Bundled fonts are licensed under the SIL Open Font License 1.1; see [Resources/licenses/OFL](Resources/licenses/OFL).
