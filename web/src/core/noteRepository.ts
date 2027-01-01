// SPDX-License-Identifier: AGPL-3.0-only
// noteRepository.ts - Offline note & media repository, pin/trash/orphan cleanup, and ZIP backups ported from NoteRepository.swift & ZipBackup.swift

import {
  MEDIA_CHAR,
  MediaKind,
  Note,
  extensionForMime,
  isMediaSpan,
  mediaKindFromExtension,
  mediaKindFromMime,
  noteMediaFiles,
  sanitizeBody,
} from './models';
import { NoteOrder, sortNotes } from './noteSettings';
import { createZipArchive, readZipArchive } from './zipArchive';

export interface KeyValueStorage {
  getItem(key: string): string | null;
  setItem(key: string, value: string): void;
  removeItem(key: string): void;
}

export interface ImportedMedia {
  fileName: string;
  displayName: string;
  kind: MediaKind;
  data: Uint8Array;
}

export interface ZipBackupManifest {
  format: string;
  version: number;
  exportedAt: number;
  noteCount: number;
}

export interface ZipBackupImportResult {
  notesImported: number;
  notesSkipped: number;
  mediaImported: number;
}

const SAFE_NAME = /^[A-Za-z0-9._-]{1,128}$/;

function safeBasename(name: string): string {
  const parts = name.replace(/\\/g, '/').split('/');
  return parts[parts.length - 1] ?? '';
}

export class NoteRepository {
  private readonly notesKey = 'nocean.notes.v1';
  private readonly mediaPrefix = 'nocean.media.';
  private readonly storage: KeyValueStorage;
  private readonly clock: () => number;
  private notesMap = new Map<string, Note>();
  loaded = false;

  constructor(storage: KeyValueStorage, clock: () => number = () => Date.now()) {
    this.storage = storage;
    this.clock = clock;
    this.loadFromStorage();
  }

  private loadFromStorage(): void {
    const raw = this.storage.getItem(this.notesKey);
    if (raw) {
      try {
        const list = JSON.parse(raw) as Note[];
        if (Array.isArray(list)) {
          for (const item of list) {
            if (item && typeof item.id === 'string') {
              this.notesMap.set(item.id, {
                ...item,
                body: sanitizeBody(item.body ?? { text: '', spans: [] }),
              });
            }
          }
        }
      } catch {
        // Corrupted storage resets cleanly
      }
    }
    this.loaded = true;
    this.cleanupOrphanMedia();
  }

  private persistNotes(): void {
    const all = Array.from(this.notesMap.values());
    this.storage.setItem(this.notesKey, JSON.stringify(all));
  }

  get notes(): Note[] {
    return Array.from(this.notesMap.values());
  }

  get(id: string): Note | undefined {
    return this.notesMap.get(id);
  }

  save(note: Note): boolean {
    const cleaned: Note = { ...note, body: sanitizeBody(note.body) };
    this.notesMap.set(cleaned.id, cleaned);
    this.persistNotes();
    return true;
  }

  setPinned(id: string, pinned: boolean): void {
    const existing = this.notesMap.get(id);
    if (!existing || existing.pinned === pinned) return;
    // Pinning never modifies updatedAt
    this.notesMap.set(id, { ...existing, pinned });
    this.persistNotes();
  }

  moveToTrash(id: string): boolean {
    const existing = this.notesMap.get(id);
    if (!existing || existing.deletedAt !== undefined) return false;
    this.notesMap.set(id, { ...existing, deletedAt: this.clock() });
    this.persistNotes();
    return true;
  }

  restore(id: string): void {
    const existing = this.notesMap.get(id);
    if (!existing || existing.deletedAt === undefined) return;
    const { deletedAt: _removed, ...restored } = existing;
    void _removed;
    this.notesMap.set(id, restored);
    this.persistNotes();
  }

  deleteForever(id: string): void {
    const existing = this.notesMap.get(id);
    if (!existing || existing.deletedAt === undefined) return;
    this.notesMap.delete(id);
    this.persistNotes();
    this.cleanupOrphanMedia();
  }

  writeMediaData(data: Uint8Array, fileName: string): boolean {
    const safe = safeBasename(fileName);
    if (!safe) return false;
    let binary = '';
    for (let i = 0; i < data.length; i++) binary += String.fromCharCode(data[i]);
    // Chunked base64 encoding for binary storage
    const chunkSize = 0x8000;
    let b64 = '';
    for (let i = 0; i < binary.length; i += chunkSize) {
      b64 += btoa(binary.slice(i, i + chunkSize));
    }
    this.storage.setItem(this.mediaPrefix + safe, b64);
    return true;
  }

  readMediaData(fileName: string): Uint8Array | null {
    const safe = safeBasename(fileName);
    const b64 = this.storage.getItem(this.mediaPrefix + safe);
    if (!b64) return null;
    try {
      const binary = atob(b64);
      const bytes = new Uint8Array(binary.length);
      for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
      return bytes;
    } catch {
      return null;
    }
  }

  importMedia(data: Uint8Array, displayName: string, mimeType?: string): ImportedMedia | null {
    const kind = mediaKindFromMime(mimeType) ?? mediaKindFromExtension(displayName.split('.').pop());
    if (!kind) return null;
    const ext = extensionForMime(mimeType) ?? (displayName.includes('.') ? displayName.split('.').pop()!.toLowerCase() : 'bin');
    const fileName = `${generateNoteId()}.${ext}`;
    if (!this.writeMediaData(data, fileName)) return null;
    return { fileName, displayName, kind, data };
  }

  /** Removes media entries no longer referenced by any note (orphan media cleanup). */
  cleanupOrphanMedia(): string[] {
    const stillUsed = new Set<string>();
    for (const note of this.notesMap.values()) {
      for (const f of noteMediaFiles(note)) stillUsed.add(safeBasename(f));
    }
    const indexRaw = this.storage.getItem('nocean.media.index');
    const tracked: string[] = indexRaw ? (JSON.parse(indexRaw) as string[]) : [];
    const remaining: string[] = [];
    const removed: string[] = [];
    for (const name of tracked) {
      if (stillUsed.has(name)) {
        remaining.push(name);
      } else {
        this.storage.removeItem(this.mediaPrefix + name);
        removed.push(name);
      }
    }
    this.storage.setItem('nocean.media.index', JSON.stringify(remaining));
    return removed;
  }

  private trackMedia(fileName: string): void {
    const raw = this.storage.getItem('nocean.media.index');
    const list: string[] = raw ? (JSON.parse(raw) as string[]) : [];
    if (!list.includes(fileName)) {
      list.push(fileName);
      this.storage.setItem('nocean.media.index', JSON.stringify(list));
    }
  }

  importMediaTracked(data: Uint8Array, displayName: string, mimeType?: string): ImportedMedia | null {
    const imported = this.importMedia(data, displayName, mimeType);
    if (imported) this.trackMedia(imported.fileName);
    return imported;
  }

  mergeImported(imported: Note[]): number {
    let count = 0;
    for (const note of imported) {
      const existing = this.notesMap.get(note.id);
      if (existing && (existing.deletedAt !== undefined || existing.updatedAt >= note.updatedAt)) {
        continue;
      }
      this.notesMap.set(note.id, { ...note, body: sanitizeBody(note.body) });
      count++;
    }
    if (count > 0) this.persistNotes();
    return count;
  }

  exportBackup(nowMillis = this.clock()): { count: number; data: Uint8Array } {
    const active = this.notes
      .filter((n) => n.deletedAt === undefined)
      .sort((a, b) => sortNotes(NoteOrder.Edited, [a, b])[0] === a ? -1 : 1);
    const manifest: ZipBackupManifest = {
      format: 'nocean-backup',
      version: 1,
      exportedAt: nowMillis,
      noteCount: active.length,
    };
    const encoder = new TextEncoder();
    const entries: { path: string; data: Uint8Array }[] = [
      { path: 'manifest.json', data: encoder.encode(JSON.stringify(manifest)) },
    ];
    for (const note of active) {
      entries.push({
        path: `notes/${note.id}.json`,
        data: encoder.encode(JSON.stringify(note)),
      });
    }
    const mediaNames = new Set<string>();
    for (const note of active) {
      for (const f of noteMediaFiles(note)) mediaNames.add(safeBasename(f));
    }
    for (const name of Array.from(mediaNames).sort()) {
      const bytes = this.readMediaData(name);
      if (!bytes) continue;
      if (!SAFE_NAME.test(name)) continue;
      entries.push({ path: `media/${name}`, data: bytes });
    }
    return { count: active.length, data: createZipArchive(entries) };
  }

  importBackup(archiveData: Uint8Array): ZipBackupImportResult {
    const entries = readZipArchive(archiveData);
    const decoder = new TextDecoder('utf-8');
    const notes: Note[] = [];
    const mediaEntries: { name: string; data: Uint8Array }[] = [];
    let sawManifest = false;

    for (const { entry, data } of entries) {
      if (entry.isDirectory) continue;
      const path = entry.path.replace(/\\/g, '/');
      const slashIdx = path.lastIndexOf('/');
      const dir = slashIdx >= 0 ? path.slice(0, slashIdx) : '';
      const name = slashIdx >= 0 ? path.slice(slashIdx + 1) : path;
      if (!SAFE_NAME.test(name)) continue; // blocks zip-slip path traversal

      if (path === 'manifest.json') {
        try {
          const manifest = JSON.parse(decoder.decode(data)) as ZipBackupManifest;
          sawManifest = manifest.format === 'nocean-backup';
        } catch {
          sawManifest = false;
        }
      } else if (dir === 'notes' && name.endsWith('.json')) {
        try {
          const parsed = JSON.parse(decoder.decode(data)) as Note;
          if (parsed && typeof parsed.id === 'string') {
            notes.push({ ...parsed, body: sanitizeBody(parsed.body ?? { text: '', spans: [] }) });
          }
        } catch {
          // Skip malformed note
        }
      } else if (dir === 'media') {
        mediaEntries.push({ name, data });
      }
    }

    if (!sawManifest) {
      throw new Error('Not a Nocean backup');
    }

    let mediaImported = 0;
    for (const m of mediaEntries) {
      if (this.writeMediaData(m.data, m.name)) {
        this.trackMedia(m.name);
        mediaImported++;
      }
    }
    const notesImported = this.mergeImported(notes);
    const notesSkipped = Math.max(0, notes.length - notesImported);
    return { notesImported, notesSkipped, mediaImported };
  }
}

export function generateNoteId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  return `note-${Date.now()}-${Math.random().toString(36).slice(2, 10)}`;
}

export function insertMediaMarkerAtCursor(
  text: string,
  pos: number,
  _kind: MediaKind,
): string {
  const p = Math.max(0, Math.min(text.length, pos));
  return text.slice(0, p) + MEDIA_CHAR + text.slice(p);
}

export function countMediaMarkers(text: string): number {
  let c = 0;
  for (let i = 0; i < text.length; i++) {
    if (text[i] === MEDIA_CHAR) c++;
  }
  return c;
}

export function hasAnyMediaSpans(note: Note): boolean {
  return note.body.spans.some((s) => isMediaSpan(s));
}
