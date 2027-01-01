// SPDX-License-Identifier: AGPL-3.0-only
// noteViewModel.ts - Full AppState coordinator ported from NoceanCore/NoteViewModel.swift & BackupManager.swift

import {
  Note,
  RichBody,
  SpanData,
  computeNoteStats,
  isBlankNote,
  notePreview,
  noteMediaFiles,
  plainTextWithoutMedia,
  sanitizeBody,
} from './models';
import {
  NoteRepository,
  generateNoteId,
} from './noteRepository';
import {
  NoteSearchMode,
  NoteSearchResult,
  nextSearchMode,
  searchModeByName,
  searchNotes,
} from './noteSearch';
import {
  NoteOrder,
  NoteSettings,
  SettingsStore,
  defaultNoteSettings,
  formatCardDate,
  sortNotes,
} from './noteSettings';
import { AppTheme, ThemeMode, ThemeStore } from './theme';
import {
  applyFontSpan,
  applyHeadingLevel,
  formatStateAt,
  insertMediaSpan,
  removeMediaSpanAt,
  toggleBold,
  toggleItalic,
} from './richTextEngine';

export interface EditorDraft {
  note: Note | null;
}

export class BackupManager {
  private readonly repo: NoteRepository;
  private readonly storage: Storage;
  private readonly clock: () => number;

  constructor(repo: NoteRepository, storage: Storage, clock: () => number = () => Date.now()) {
    this.repo = repo;
    this.storage = storage;
    this.clock = clock;
  }

  exportBackup(nowMillis = this.clock()): { count: number; data: Uint8Array; fileName: string } {
    const res = this.repo.exportBackup(nowMillis);
    const date = new Date(nowMillis);
    const yyyy = date.getFullYear();
    const mm = String(date.getMonth() + 1).padStart(2, '0');
    const dd = String(date.getDate()).padStart(2, '0');
    this.storage.setItem('nocean.lastBackupAt', String(nowMillis));
    return {
      ...res,
      fileName: `nocean-backup-${yyyy}-${mm}-${dd}.zip`,
    };
  }

  recordAutoBackup(): number {
    const now = this.clock();
    this.storage.setItem('nocean.lastBackupAt', String(now));
    return now;
  }

  lastBackupAt(): number | null {
    const raw = this.storage.getItem('nocean.lastBackupAt');
    if (!raw) return null;
    const n = Number(raw);
    return Number.isFinite(n) ? n : null;
  }
}

export class NoteAppState {
  readonly repo: NoteRepository;
  readonly settingsStore: SettingsStore;
  readonly themeStore: ThemeStore;
  readonly backupManager: BackupManager;
  readonly searchModeStore: { mode: NoteSearchMode; cycle(): NoteSearchMode };
  readonly draft: EditorDraft;

  notes: Note[] = [];
  settings: NoteSettings;
  inTrash = false;
  query = '';
  searching = false;
  toast: string | null = null;
  activeNoteId: string | null = null;
  private readonly clock: () => number;

  constructor(
    storage: Storage,
    clock: () => number = () => Date.now(),
    existingRepo?: NoteRepository,
  ) {
    this.clock = clock;
    this.repo = existingRepo ?? new NoteRepository(storage, clock);
    this.settingsStore = new SettingsStore(storage);
    this.themeStore = new ThemeStore(storage);
    this.backupManager = new BackupManager(this.repo, storage, clock);
    this.draft = { note: null };
    this.settings = this.settingsStore.loadSettings();
    const savedMode = searchModeByName(storage.getItem('nocean.searchMode'));
    const modeRef = {
      mode: savedMode,
      cycle: (): NoteSearchMode => {
        modeRef.mode = nextSearchMode(modeRef.mode);
        storage.setItem('nocean.searchMode', modeRef.mode);
        return modeRef.mode;
      },
    };
    this.searchModeStore = modeRef;
    this.refreshFromRepo();
  }

  refreshFromRepo(): void {
    this.notes = this.repo.notes;
  }

  get orderedNotes(): Note[] {
    if (this.inTrash) {
      return this.notes
        .filter((n) => n.deletedAt !== undefined)
        .sort((a, b) => (b.deletedAt ?? 0) - (a.deletedAt ?? 0));
    }
    return sortNotes(
      this.settings.order,
      this.notes.filter((n) => n.deletedAt === undefined),
    );
  }

  searchResult(): NoteSearchResult {
    return searchNotes(this.orderedNotes, this.query, this.searchModeStore.mode);
  }

  setQuery(q: string): void {
    this.query = q;
  }

  cycleSearchMode(): NoteSearchMode {
    return this.searchModeStore.cycle();
  }

  setInTrash(flag: boolean): void {
    this.inTrash = flag;
  }

  saveSettings(next: NoteSettings): void {
    this.settings = this.settingsStore.saveSettings(next);
  }

  updateSettings(mutate: (s: NoteSettings) => void): void {
    const copy = { ...this.settings };
    mutate(copy);
    this.saveSettings(copy);
  }

  setTheme(theme: AppTheme): void {
    this.themeStore.setTheme(theme);
  }

  setThemeMode(mode: ThemeMode): void {
    this.themeStore.setMode(mode);
  }

  createNote(nowMillis = this.clock()): Note {
    const note: Note = {
      id: generateNoteId(),
      title: '',
      body: { text: '', spans: [] },
      createdAt: nowMillis,
      updatedAt: nowMillis,
      pinned: false,
    };
    this.repo.save(note);
    this.refreshFromRepo();
    return note;
  }

  saveNote(note: Note): void {
    if (isBlankNote(note) && !this.repo.get(note.id)) return;
    this.repo.save(note);
    this.refreshFromRepo();
  }

  updateNoteContent(id: string, title: string, body: RichBody): Note | null {
    const existing = this.repo.get(id);
    if (!existing) return null;
    const updated: Note = {
      ...existing,
      title,
      body: sanitizeBody(body),
      updatedAt: this.clock(),
    };
    this.repo.save(updated);
    this.refreshFromRepo();
    return updated;
  }

  toggleBoldAt(id: string, start: number, end: number): Note | null {
    const note = this.repo.get(id);
    if (!note) return null;
    const body = toggleBold(note.body, start, end);
    return this.updateNoteBody(id, body);
  }

  toggleItalicAt(id: string, start: number, end: number): Note | null {
    const note = this.repo.get(id);
    if (!note) return null;
    const body = toggleItalic(note.body, start, end);
    return this.updateNoteBody(id, body);
  }

  setFontAt(id: string, start: number, end: number, fontId: string): Note | null {
    const note = this.repo.get(id);
    if (!note) return null;
    const body = applyFontSpan(note.body, start, end, fontId);
    return this.updateNoteBody(id, body);
  }

  setHeadingAt(id: string, start: number, end: number, level: number): Note | null {
    const note = this.repo.get(id);
    if (!note) return null;
    const body = applyHeadingLevel(note.body, start, end, level);
    return this.updateNoteBody(id, body);
  }

  insertMediaAt(
    id: string,
    pos: number,
    kind: string,
    fileName: string,
    label: string,
  ): Note | null {
    const note = this.repo.get(id);
    if (!note) return null;
    const body = insertMediaSpan(note.body, pos, kind, fileName, label);
    return this.updateNoteBody(id, body);
  }

  removeMediaAt(id: string, index: number): Note | null {
    const note = this.repo.get(id);
    if (!note) return null;
    const body = removeMediaSpanAt(note.body, index);
    return this.updateNoteBody(id, body);
  }

  private updateNoteBody(id: string, body: RichBody): Note | null {
    const existing = this.repo.get(id);
    if (!existing) return null;
    const updated: Note = { ...existing, body, updatedAt: this.clock() };
    this.repo.save(updated);
    this.refreshFromRepo();
    return updated;
  }

  setPinned(id: string, pinned: boolean): void {
    this.repo.setPinned(id, pinned);
    this.refreshFromRepo();
  }

  moveToTrash(id: string): void {
    this.repo.moveToTrash(id);
    if (this.activeNoteId === id) this.activeNoteId = null;
    this.refreshFromRepo();
  }

  restore(id: string): void {
    this.repo.restore(id);
    this.refreshFromRepo();
  }

  deleteForever(id: string): void {
    this.repo.deleteForever(id);
    this.refreshFromRepo();
  }

  formatCardDateFor(note: Note, nowMillis = this.clock()): string {
    return formatCardDate(this.settings.date, note.updatedAt, nowMillis);
  }

  currentFormatState(id: string, start: number, end: number): ReturnType<typeof formatStateAt> {
    const note = this.repo.get(id);
    if (!note) {
      return { bold: false, italic: false, heading: 0, fontId: 'default' };
    }
    return formatStateAt(note.body, start, end);
  }

  getStats(id: string): ReturnType<typeof computeNoteStats> | null {
    const note = this.repo.get(id);
    if (!note) return null;
    return computeNoteStats(note);
  }

  previewOf(note: Note): string {
    return notePreview(note);
  }

  plainText(note: Note): string {
    return plainTextWithoutMedia(note.body.text);
  }

  mediaFilesOf(note: Note): string[] {
    return noteMediaFiles(note);
  }

  spansOf(note: Note): SpanData[] {
    return note.body.spans;
  }

  defaultSettings(): NoteSettings {
    return defaultNoteSettings();
  }

  sortActiveBy(order: NoteOrder): Note[] {
    return sortNotes(order, this.notes.filter((n) => n.deletedAt === undefined));
  }
}
