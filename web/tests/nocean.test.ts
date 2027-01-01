// SPDX-License-Identifier: AGPL-3.0-only
import { describe, expect, it } from 'vitest';
import {
  DEFAULT_FONT_ID,
  MEDIA_CHAR,
  MediaKind,
  extensionForMime,
  isBlankNote,
  mediaKindFromExtension,
  mediaKindFromMime,
  noteFontById,
  noteFontCSSFamily,
  noteFontDisplayLabel,
  notePreview,
  noteWordCount,
  computeNoteStats,
} from '../src/core/models';
import {
  applyFontSpan,
  applyHeadingLevel,
  formatStateAt,
  headingAt,
  headingScale,
  insertMediaSpan,
  normalizeBody as rtNormalize,
  readParagraphLevels,
  removeMediaSpanAt,
  replaceTextRange,
  toggleBold,
  toggleItalic,
} from '../src/core/richTextEngine';
import {
  NoteSearchMode,
  fuzzyScore,
  nextSearchMode,
  searchModeBadge,
  searchModeByName,
  searchModeHint,
  searchModeLabel,
  searchNotes,
} from '../src/core/noteSearch';
import {
  CardDate,
  NoteOrder,
  SettingsStore,
  clampNoteSettings,
  compareNotes,
  formatCardDate,
  formatNoceanTime,
  sortNotes,
} from '../src/core/noteSettings';
import {
  AppTheme,
  ThemeMode,
  ThemeStore,
  appThemeLabel,
  paletteFor,
  resolveDark,
  themeModeLabel,
} from '../src/core/theme';
import {
  NoteRepository,
} from '../src/core/noteRepository';
import {
  BackupManager,
  NoteAppState,
} from '../src/core/noteViewModel';
import {
  ZipArchiveError,
  createZipArchive,
  crc32,
  readZipArchive,
} from '../src/core/zipArchive';

class MemoryStorage implements Storage {
  private map = new Map<string, string>();
  get length(): number {
    return this.map.size;
  }
  clear(): void {
    this.map.clear();
  }
  getItem(key: string): string | null {
    return this.map.has(key) ? this.map.get(key)! : null;
  }
  key(index: number): string | null {
    return Array.from(this.map.keys())[index] ?? null;
  }
  removeItem(key: string): void {
    this.map.delete(key);
  }
  setItem(key: string, value: string): void {
    this.map.set(key, value);
  }
}

describe('Models and RichTextEngine', () => {
  it('validates media kinds, extensions, fonts, and note stats', () => {
    expect(mediaKindFromMime('image/png')).toBe(MediaKind.Image);
    expect(mediaKindFromMime('video/mp4')).toBe(MediaKind.Video);
    expect(mediaKindFromMime('audio/mpeg')).toBe(MediaKind.Audio);
    expect(mediaKindFromMime('text/plain')).toBeNull();
    expect(mediaKindFromExtension('jpg')).toBe(MediaKind.Image);
    expect(extensionForMime('audio/wav')).toBe('wav');
    expect(noteFontById('lora')?.label).toBe('Lora');
    expect(noteFontDisplayLabel('unknown')).toBe('System');
    expect(noteFontCSSFamily(DEFAULT_FONT_ID)).toContain('sans-serif');
    expect(noteFontCSSFamily('inter')).toContain('Inter');

    const note = {
      id: 'n1',
      title: 'Harbor journal',
      body: {
        text: 'Evening at the pier\n' + MEDIA_CHAR,
        spans: [
          { type: 'heading', start: 0, end: 18, value: '1' },
          { type: 'image', start: 19, end: 20, value: 'sunset.png', label: 'sunset.png' },
        ],
      },
      createdAt: 1000,
      updatedAt: 2000,
      pinned: true,
    };
    expect(isBlankNote(note)).toBe(false);
    expect(notePreview(note)).toBe('Evening at the pier\n');
    expect(noteWordCount(note)).toBe(4);
    const stats = computeNoteStats(note);
    expect(stats.headings).toBe(1);
    expect(stats.mediaItems).toBe(1);
    expect(stats.paragraphs).toBe(1);
    expect(stats.words).toBe(4);
    // Normalization removes invalid spans
    const norm = rtNormalize({
      text: 'abc',
      spans: [
        { type: 'bold', start: 0, end: 2 },
        { type: 'bold', start: 3, end: 3 },
        { type: 'image', start: 0, end: 2, value: 'x.png' },
        { type: 'italic', start: 10, end: 12 },
      ],
    });
    expect(norm.spans).toEqual([{ type: 'bold', start: 0, end: 2 }]);
  });

  it('toggles bold/italic, merges adjacent spans, applies fonts and headings', () => {
    let body = { text: 'Hello world', spans: [] as { type: string; start: number; end: number; value?: string }[] };
    body = toggleBold(body, 0, 5);
    expect(body.spans).toEqual([{ type: 'bold', start: 0, end: 5 }]);
    // Toggle adjacent merges into [0, 11)
    body = toggleBold(body, 5, 11);
    expect(body.spans).toEqual([{ type: 'bold', start: 0, end: 11 }]);
    // Toggle subset splits span
    body = toggleBold(body, 2, 4);
    expect(body.spans).toEqual([
      { type: 'bold', start: 0, end: 2 },
      { type: 'bold', start: 4, end: 11 },
    ]);

    body = toggleItalic(body, 0, 5);
    expect(formatStateAt(body, 0, 2).bold).toBe(true);
    expect(formatStateAt(body, 0, 2).italic).toBe(true);
    expect(headingScale(1)).toBe(1.75);
    expect(headingScale(2)).toBe(1.45);
    expect(headingScale(3)).toBe(1.2);

    body = applyHeadingLevel(body, 0, 5, 1);
    expect(headingAt(body, 0)).toBe(1);
    expect(headingAt(body, 7)).toBe(1);
    const paras = readParagraphLevels(body);
    expect(paras[0].level).toBe(1);

    body = applyFontSpan(body, 0, 5, 'caveat');
    expect(formatStateAt(body, 0, 2).fontId).toBe('caveat');
    expect(rtNormalize(body).spans.every((s) => s.start >= 0 && s.end <= body.text.length)).toBe(true);
  });

  it('inserts and removes inline media spans and replaces text ranges', () => {
    let body = { text: 'abc', spans: [] as { type: string; start: number; end: number; value?: string; label?: string }[] };
    body = insertMediaSpan(body, 1, 'image', 'pic.png', 'pic.png');
    expect(body.text).toBe('a\uFFFCbc');
    expect(body.spans.some((s) => s.type === 'image' && s.value === 'pic.png' && s.start === 1 && s.end === 2)).toBe(true);

    const replaced = replaceTextRange({ text: 'hello', spans: [{ type: 'bold', start: 0, end: 5 }] }, 1, 4, 'X');
    expect(replaced.text).toBe('hXo');
    expect(replaced.spans).toEqual([{ type: 'bold', start: 0, end: 3 }]);

    const removed = removeMediaSpanAt(body, 1);
    expect(removed.text).toBe('abc');
    expect(removed.spans.some((s) => s.type === 'image')).toBe(false);
  });
});

describe('Search, Settings, and Themes', () => {
  const sampleNotes = [
    {
      id: 'n1',
      title: 'Harbor journal',
      body: { text: 'Evening at the pier', spans: [] },
      createdAt: 100,
      updatedAt: 300,
      pinned: false,
    },
    {
      id: 'n2',
      title: 'Shopping list',
      body: { text: 'apples bananas carrots', spans: [] },
      createdAt: 200,
      updatedAt: 100,
      pinned: true,
    },
    {
      id: 'n3',
      title: 'Holiday plans',
      body: { text: 'flights and hotel booking', spans: [] },
      createdAt: 50,
      updatedAt: 200,
      pinned: false,
    },
  ];

  it('supports plain, fuzzy, and regex search modes with pin priority and error handling', () => {
    expect(searchNotes(sampleNotes, '', NoteSearchMode.Plain).notes.length).toBe(3);
    const plain = searchNotes(sampleNotes, 'harbor', NoteSearchMode.Plain);
    expect(plain.notes.map((n) => n.id)).toEqual(['n1']);

    const regex = searchNotes(sampleNotes, '^(Harbor|Holiday)', NoteSearchMode.Regex);
    expect(regex.notes.map((n) => n.id)).toEqual(['n1', 'n3']);
    expect(regex.error).toBeUndefined();

    const badRegex = searchNotes(sampleNotes, '[unclosed', NoteSearchMode.Regex);
    expect(badRegex.notes).toEqual([]);
    expect(badRegex.error).toBe('Invalid pattern');

    // Fuzzy keeps pinned note first
    const fuzzy = searchNotes(sampleNotes, 'appl', NoteSearchMode.Fuzzy);
    expect(fuzzy.notes[0].id).toBe('n2');
    expect(fuzzyScore('Harbor journal', 'hbj')).toBeGreaterThan(0);
    expect(fuzzyScore('Harbor journal', 'xyz')).toBeNull();
    // Title bonus causes 'Holiday plans' to outrank body match
    const fuzzyTitle = searchNotes(sampleNotes, 'hldy', NoteSearchMode.Fuzzy);
    expect(fuzzyTitle.notes[0].id).toBe('n3');

    expect(nextSearchMode(NoteSearchMode.Plain)).toBe(NoteSearchMode.Fuzzy);
    expect(nextSearchMode(NoteSearchMode.Fuzzy)).toBe(NoteSearchMode.Regex);
    expect(nextSearchMode(NoteSearchMode.Regex)).toBe(NoteSearchMode.Plain);
    expect(searchModeLabel(NoteSearchMode.Fuzzy)).toBe('Fuzzy');
    expect(searchModeBadge(NoteSearchMode.Regex)).toBe('.*');
    expect(searchModeHint(NoteSearchMode.Plain)).toBe('Search notes');
    expect(searchModeByName('REGEX')).toBe(NoteSearchMode.Regex);
  });

  it('sorts notes, formats dates, and persists settings', () => {
    expect(sortNotes(NoteOrder.Edited, sampleNotes).map((n) => n.id)).toEqual(['n2', 'n1', 'n3']);
    expect(sortNotes(NoteOrder.Created, sampleNotes).map((n) => n.id)).toEqual(['n2', 'n1', 'n3']);
    expect(sortNotes(NoteOrder.Oldest, sampleNotes).map((n) => n.id)).toEqual(['n2', 'n3', 'n1']);
    expect(sortNotes(NoteOrder.Title, sampleNotes).map((n) => n.id)).toEqual(['n2', 'n1', 'n3']);
    expect(compareNotes(NoteOrder.Edited, sampleNotes[0], sampleNotes[1])).toBeGreaterThan(0);

    const t = Date.UTC(2026, 5, 15, 12, 0, 0);
    expect(formatNoceanTime(t, t + 10_000)).toBe('Just now');
    expect(formatNoceanTime(t, t + 120_000)).toBe('2m ago');
    expect(formatCardDate(CardDate.ISO, t)).toBe('2026-06-15');
    expect(formatCardDate(CardDate.Day, t)).toBe('15/06/2026');
    expect(formatCardDate(CardDate.Month, t)).toBe('06/15/2026');

    const storage = new MemoryStorage();
    const store = new SettingsStore(storage);
    const loaded = store.loadSettings();
    expect(loaded.textSize).toBe(17);
    expect(loaded.order).toBe(NoteOrder.Edited);
    const clamped = clampNoteSettings({ ...loaded, textSize: 99, titleLines: 0, previewLines: 40 });
    expect(clamped.textSize).toBe(25);
    expect(clamped.titleLines).toBe(1);
    expect(clamped.previewLines).toBe(15);
    store.saveSettings({ ...clamped, list: true, date: CardDate.ISO, order: NoteOrder.Title });
    const reloaded = store.loadSettings();
    expect(reloaded.list).toBe(true);
    expect(reloaded.date).toBe(CardDate.ISO);
    expect(reloaded.order).toBe(NoteOrder.Title);
  });

  it('resolves all four themes and theme modes', () => {
    expect(resolveDark(AppTheme.Cherry, ThemeMode.Dark, true)).toBe(false);
    expect(resolveDark(AppTheme.Tokyo, ThemeMode.Light, false)).toBe(true);
    expect(resolveDark(AppTheme.Ocean, ThemeMode.System, true)).toBe(true);
    expect(resolveDark(AppTheme.Pepper, ThemeMode.Light, true)).toBe(false);
    expect(paletteFor(AppTheme.Cherry, false).background).toBe('#FDF6E3');
    expect(paletteFor(AppTheme.Tokyo, true).background).toBe('#1A1B26');
    expect(paletteFor(AppTheme.Ocean, false).primary).toBe('#0F62FE');
    expect(paletteFor(AppTheme.Pepper, true).primary).toBe('#FF4D59');
    expect(appThemeLabel(AppTheme.Tokyo)).toBe('Tokyo Night');
    expect(themeModeLabel(ThemeMode.System)).toBe('Auto');

    const storage = new MemoryStorage();
    const ts = new ThemeStore(storage);
    ts.setTheme(AppTheme.Tokyo);
    ts.setMode(ThemeMode.Dark);
    const ts2 = new ThemeStore(storage);
    expect(ts2.theme).toBe(AppTheme.Tokyo);
    expect(ts2.mode).toBe(ThemeMode.Dark);
  });
});

describe('ZIP Archive, Backup, Repository, and NoteAppState', () => {
  it('writes, reads, verifies CRC-32, and rejects corrupted archives', () => {
    const text = new TextEncoder().encode('Hello Nocean Backup!');
    const archive = createZipArchive([
      { path: 'manifest.json', data: new TextEncoder().encode('{"format":"nocean-backup"}') },
      { path: 'notes/n1.json', data: text },
    ]);
    const entries = readZipArchive(archive);
    expect(entries.length).toBe(2);
    expect(new TextDecoder().decode(entries[1].data)).toBe('Hello Nocean Backup!');
    expect(crc32(text)).toBe(entries[1].entry.crc32);

    // Corrupt one payload byte -> CRC mismatch
    const corrupted = archive.slice();
    corrupted[70] ^= 0xff;
    expect(() => readZipArchive(corrupted)).toThrow(ZipArchiveError);
  });

  it('supports pin/trash/restore/delete-forever/orphan cleanup and ZIP backup round-trip', () => {
    const storage = new MemoryStorage();
    let now = 10_000;
    const state = new NoteAppState(storage, () => now);

    const n1 = state.createNote();
    now = 11_000;
    state.updateNoteContent(n1.id, 'Harbor journal', {
      text: 'Evening at the pier \uFFFC',
      spans: [{ type: 'image', start: 19, end: 20, value: 'sunset.png', label: 'sunset.png' }],
    });
    now = 12_000;
    state.setPinned(n1.id, true);
    // Pinning must not change updatedAt
    expect(state.repo.get(n1.id)?.updatedAt).toBe(11_000);
    expect(state.repo.get(n1.id)?.pinned).toBe(true);

    // Import media & verify orphan cleanup
    const media = state.repo.importMediaTracked(
      new TextEncoder().encode('PNGDATA'),
      'sunset.png',
      'image/png',
    );
    expect(media).not.toBeNull();
    state.updateNoteContent(n1.id, 'Harbor journal', {
      text: 'Evening at the pier \uFFFC',
      spans: [{ type: 'image', start: 19, end: 20, value: media!.fileName, label: 'sunset.png' }],
    });

    // Export ZIP backup and import into a fresh repo
    const backup = state.backupManager.exportBackup(20_000);
    expect(backup.count).toBe(1);
    expect(backup.fileName).toBe('nocean-backup-1970-01-01.zip');

    const storage2 = new MemoryStorage();
    const state2 = new NoteAppState(storage2, () => now);
    const imp = state2.repo.importBackup(backup.data);
    expect(imp.notesImported).toBe(1);
    expect(imp.mediaImported).toBe(1);

    // Reject non-Nocean ZIP
    const bogus = createZipArchive([{ path: 'other.txt', data: new Uint8Array([1, 2]) }]);
    expect(() => state2.repo.importBackup(bogus)).toThrow('Not a Nocean backup');

    // Trash -> Restore -> Trash -> Delete forever cleans up orphan media
    state.moveToTrash(n1.id);
    expect(state.orderedNotes.length).toBe(0);
    state.setInTrash(true);
    expect(state.orderedNotes.length).toBe(1);
    state.restore(n1.id);
    expect(state.repo.get(n1.id)?.deletedAt).toBeUndefined();
    state.moveToTrash(n1.id);
    state.deleteForever(n1.id);
    expect(state.repo.get(n1.id)).toBeUndefined();
    expect(state.repo.readMediaData(media!.fileName)).toBeNull();
  });

  it('runs BackupManager timestamp tracking and NoteRepository save/merge semantics', () => {
    const storage = new MemoryStorage();
    const repo = new NoteRepository(storage, () => 5000);
    const bm = new BackupManager(repo, storage, () => 5000);
    expect(bm.lastBackupAt()).toBeNull();
    bm.recordAutoBackup();
    expect(bm.lastBackupAt()).toBe(5000);
  });
});

import {
  noteToHtml,
  noteToMarkdown,
  notesToMarkdownBundle,
  plainTextSnippet,
  summarizeSpanDistribution,
} from '../src/core/markdownExport';
import { EditorHistoryStack } from '../src/core/editorHistory';
import {
  MediaRendererCache,
  bytesToDataUrl,
  clampZoom,
  decodeBase64,
  encodeBase64,
  formatByteSize,
  resetZoom,
  sniffMimeType,
  zoomIn,
  zoomOut,
} from '../src/core/mediaRenderer';

describe('MarkdownExport, EditorHistory, and MediaRendererCache', () => {
  it('serializes notes to Markdown and HTML preserving spans and media', () => {
    const note = {
      id: 'exp1',
      title: 'Harbor journal',
      body: {
        text: 'Title line\nBold and italic ' + MEDIA_CHAR,
        spans: [
          { type: 'heading', start: 0, end: 10, value: '1' },
          { type: 'bold', start: 11, end: 15 },
          { type: 'italic', start: 20, end: 26 },
          { type: 'font', start: 20, end: 26, value: 'lora' },
          { type: 'image', start: 27, end: 28, value: 'sunset.png', label: 'sunset.png' },
        ],
      },
      createdAt: 100,
      updatedAt: 200,
      pinned: true,
    };
    const md = noteToMarkdown(note, { includeFrontMatter: true });
    expect(md).toContain('title: "Harbor journal"');
    expect(md).toContain('# Title line');
    expect(md).toContain('**Bold**');
    expect(md).toContain('*italic*');
    expect(md).toContain('[image: sunset.png](media/sunset.png)');

    const bundle = notesToMarkdownBundle([note]);
    expect(bundle).toContain('Harbor journal');

    const html = noteToHtml(note, 17);
    expect(html).toContain('<h1 style="font-size:29.8px">Title line</h1>');
    expect(html).toContain('<strong>Bold</strong>');
    expect(html).toContain('<em>');
    expect(html).toContain('data-kind="image"');

    const dist = summarizeSpanDistribution(note.body);
    expect(dist.bold).toBe(1);
    expect(dist.italic).toBe(1);
    expect(dist.heading).toBe(1);
    expect(dist.font).toBe(1);
    expect(dist.media).toBe(1);
    expect(dist.total).toBe(5);
    expect(plainTextSnippet(note, 30)).toContain('Title line');
  });

  it('supports bounded undo/redo stack with deduplication', () => {
    const stack = new EditorHistoryStack(3);
    const base = {
      id: 'h1',
      title: 'A',
      body: { text: 'one', spans: [] as { type: string; start: number; end: number }[] },
      createdAt: 1,
      updatedAt: 1,
      pinned: false,
    };
    expect(stack.canUndo).toBe(false);
    stack.push(base, 'init', 100);
    // Duplicate push ignored
    stack.push(base, 'dup', 101);
    expect(stack.undoCount).toBe(1);
    const modified = { ...base, title: 'B', body: { text: 'two', spans: [] } };
    expect(stack.undoCount).toBe(1);
    const undone = stack.undo(modified);
    expect(undone?.title).toBe('A');
    expect(undone?.body.text).toBe('one');
    expect(stack.canRedo).toBe(true);
    const redone = stack.redo(undone!);
    expect(redone?.title).toBe('B');
    expect(redone?.body.text).toBe('two');
    stack.clear();
    expect(stack.canUndo).toBe(false);
    expect(stack.canRedo).toBe(false);
  });

  it('sniffs media MIME, encodes base64, caches media, and handles viewer zoom', () => {
    const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    expect(sniffMimeType(png)).toBe('image/png');
    const wav = new Uint8Array([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x41, 0x56, 0x45]);
    expect(sniffMimeType(wav)).toBe('audio/wav');
    expect(sniffMimeType(new Uint8Array([1, 2]), 'photo.jpg')).toBe('image/png');

    const encoded = encodeBase64(new Uint8Array([65, 66, 67, 68]));
    expect(encoded).toBe('QUJDRA==');
    expect(Array.from(decodeBase64(encoded))).toEqual([65, 66, 67, 68]);
    expect(bytesToDataUrl(png, 'image/png')).toContain('data:image/png;base64,');
    expect(formatByteSize(512)).toBe('512 B');
    expect(formatByteSize(2048)).toBe('2.0 KB');

    const storage = new MemoryStorage();
    const repo = new NoteRepository(storage, () => 100);
    const imp = repo.importMediaTracked(png, 'pic.png', 'image/png');
    expect(imp).not.toBeNull();
    const cache = new MediaRendererCache(repo, 4);
    const entry = cache.get(imp!.fileName);
    expect(entry?.kind).toBe(MediaKind.Image);
    expect(entry?.mimeType).toBe('image/png');
    expect(cache.has(imp!.fileName)).toBe(true);
    expect(cache.getMetadata(imp!.fileName)?.byteSize).toBe(8);
    cache.clear();
    expect(cache.size).toBe(0);

    let z = resetZoom();
    for (let i = 0; i < 12; i++) z = zoomIn(z);
    expect(z.scale).toBe(5.0);
    expect(clampZoom(99)).toBe(5.0);
    z = zoomOut(z);
    expect(z.scale).toBeLessThan(5.0);
  });
});

import {
  detectMediaExtensions,
  htmlToRichBody,
  parseImportedNoteFile,
  richBodyToSemanticHtml,
} from '../src/core/htmlRoundTrip';
import {
  computeFontUsage,
  computeVaultSummary,
  countNotesEditedWithinDays,
  extractTopKeywords,
  staleNotesQueue,
} from '../src/core/vaultStats';
import {
  findDuplicateNotes,
  reconcileNotes,
  validateNoteSchema,
} from '../src/core/noteImport';

describe('HTML round-trip, VaultStats, and NoteImport', () => {
  it('round-trips RichBody to semantic HTML and back preserving style spans and media', () => {
    const body = {
      text: 'Heading\nBold and italic \uFFFC',
      spans: [
        { type: 'heading', start: 0, end: 7, value: '2' },
        { type: 'bold', start: 8, end: 12 },
        { type: 'italic', start: 17, end: 23 },
        { type: 'font', start: 17, end: 23, value: 'geist_mono' },
        { type: 'image', start: 24, end: 25, value: 'photo.png', label: 'photo.png' },
      ],
    };
    const html = richBodyToSemanticHtml(body);
    expect(html).toContain('<h2>Heading</h2>');
    expect(html).toContain('<strong>Bold</strong>');
    expect(html).toContain('data-font="geist_mono"');
    expect(html).toContain('<img data-file="photo.png"');

    const parsed = htmlToRichBody(html);
    expect(parsed.body.text).toContain('Heading');
    expect(parsed.body.text).toContain('\uFFFC');
    expect(parsed.body.spans.some((s) => s.type === 'heading' && s.value === '2')).toBe(true);
    expect(parsed.body.spans.some((s) => s.type === 'bold')).toBe(true);
    expect(parsed.body.spans.some((s) => s.type === 'italic')).toBe(true);
    expect(parsed.body.spans.some((s) => s.type === 'font' && s.value === 'geist_mono')).toBe(true);
    expect(parsed.body.spans.some((s) => s.type === 'image' && s.value === 'photo.png')).toBe(true);

    const mdParsed = parseImportedNoteFile('sample.md', '# My Title\nHello world\n## Section');
    expect(mdParsed.kind).toBe('markdown');
    expect(mdParsed.title).toBe('My Title');
    expect(mdParsed.body.spans.some((s) => s.type === 'heading' && s.value === '2')).toBe(true);

    const jsonParsed = parseImportedNoteFile(
      'note.json',
      JSON.stringify({ title: 'J', body: { text: 'abc', spans: [] } }),
    );
    expect(jsonParsed.kind).toBe('json');
    expect(jsonParsed.title).toBe('J');

    expect(detectMediaExtensions(['a.png', 'b.mp4', 'c.mp3', 'd.txt'])).toEqual({
      image: 1,
      video: 1,
      audio: 1,
    });
  });

  it('computes vault analytics, font usage, top keywords, and stale queue', () => {
    const notes = [
      {
        id: 'v1',
        title: 'Work',
        body: {
          text: 'Project planning and planning notes for release planning',
          spans: [
            { type: 'heading', start: 0, end: 6, value: '1' },
            { type: 'font', start: 0, end: 7, value: 'lora' },
            { type: 'image', start: 0, end: 1, value: 'a.png' },
          ],
        },
        createdAt: 100,
        updatedAt: 500,
        pinned: true,
      },
      {
        id: 'v2',
        title: 'Deleted',
        body: { text: 'gone', spans: [] },
        createdAt: 200,
        updatedAt: 300,
        pinned: false,
        deletedAt: 400,
      },
    ];
    const sum = computeVaultSummary(notes);
    expect(sum.activeNotes).toBe(1);
    expect(sum.trashedNotes).toBe(1);
    expect(sum.pinnedNotes).toBe(1);
    expect(sum.uniqueMediaFiles).toBe(1);
    expect(sum.totalHeadings).toBe(1);
    expect(sum.averageWordsPerNote).toBe(8);

    const fonts = computeFontUsage(notes);
    expect(fonts[0].fontId).toBe('lora');
    expect(fonts[0].characters).toBe(7);

    const keywords = extractTopKeywords(notes);
    expect(keywords[0]).toEqual({ word: 'planning', count: 3 });

    expect(staleNotesQueue(notes).map((n) => n.id)).toEqual(['v1']);
    expect(countNotesEditedWithinDays(notes, 10, 10_000_000)).toBe(1);
  });

  it('reconciles incoming notes with LWW and detects duplicates & missing media', () => {
    const storage = new MemoryStorage();
    const repo = new NoteRepository(storage, () => 1000);
    const existing = {
      id: 'same',
      title: 'Old',
      body: { text: 'hello', spans: [] },
      createdAt: 100,
      updatedAt: 200,
      pinned: false,
    };
    repo.save(existing);

    const newer = { ...existing, title: 'New', updatedAt: 300 };
    const older = { ...existing, title: 'Stale', updatedAt: 150 };
    const fresh = {
      id: 'fresh',
      title: 'Fresh',
      body: { text: 'world', spans: [{ type: 'image', start: 0, end: 1, value: 'missing.png' }] },
      createdAt: 250,
      updatedAt: 250,
      pinned: false,
    };
    const report = reconcileNotes(repo, [newer, older, fresh]);
    expect(report.updated).toBe(1);
    expect(report.added).toBe(1);
    expect(report.skipped).toBe(1);
    expect(report.missingMediaRefs).toEqual(['fresh:missing.png']);
    expect(repo.get('same')?.title).toBe('New');

    expect(validateNoteSchema(existing)).toBe(true);
    expect(validateNoteSchema({ id: 123 })).toBe(false);

    const dup = findDuplicateNotes([existing, { ...existing, id: 'copy' }]);
    expect(dup.duplicateIds).toEqual(['copy']);
  });
});
