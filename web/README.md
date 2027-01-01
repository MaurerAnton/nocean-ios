<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Nocean Web PWA

**All the notes, none of the cloud.** Installable offline Progressive Web App (PWA) port of **Nocean** (`AurielSolaris/Nocean`, `AGPL-3.0-only`).

## Features

- Offline rich-text notes with UTF-16 span model compatible with Nocean JSON (`heading`, `bold`, `italic`, `font`, inline `image`/`video`/`audio`)
- All 8 bundled Google Fonts offline (Inter, Lora, Playfair Display, DM Serif Display, Nunito, Oswald, Caveat, Geist Mono)
- Plain (`ABC`), Fuzzy subsequence (`~`), and Regex (`.*`) search with pin priority and title bonus
- Pinning (without reordering updated timestamp), Trash/Restore/Delete Forever, orphan media cleanup
- Real RFC-1951 ZIP backup export & import with CRC-32 validation and zip-slip rejection
- Ocean, Pepper, Cherry, Tokyo Night themes with frosted-glass UI and aurora backdrop
- Installable standalone PWA with offline Service Worker cache

## Development & Verification

```bash
cd web
npm ci
npm run typecheck
npm run test -- --run --coverage
npm run build
npm run test:e2e
```

```bash
python3 tools/web_tidy.py --spdx AGPL-3.0-only --max-swift-loc 7415 --min-ratio 0.55
```
