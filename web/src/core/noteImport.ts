// SPDX-License-Identifier: AGPL-3.0-only
// noteImport.ts - Multi-note JSON array / backup reconciliation, conflict detection, and media reference validation

import {
  Note,
  RichBody,
  noteMediaFiles,
  sanitizeBody,
} from './models';
import { NoteRepository, generateNoteId } from './noteRepository';

export interface ConflictEntry {
  noteId: string;
  existingUpdatedAt: number;
  incomingUpdatedAt: number;
  resolution: 'keep_existing' | 'replace_with_incoming';
}

export interface ReconciliationReport {
  added: number;
  updated: number;
  skipped: number;
  conflicts: ConflictEntry[];
  missingMediaRefs: string[];
}

/** Reconciles an array of incoming notes against repository using Last-Write-Wins per note ID. */
export function reconcileNotes(
  repo: NoteRepository,
  incoming: Note[],
): ReconciliationReport {
  const report: ReconciliationReport = {
    added: 0,
    updated: 0,
    skipped: 0,
    conflicts: [],
    missingMediaRefs: [],
  };

  for (const raw of incoming) {
    if (!raw || typeof raw.id !== 'string' || !raw.id) {
      report.skipped++;
      continue;
    }
    const clean: Note = {
      ...raw,
      title: raw.title ?? '',
      body: sanitizeBody(raw.body ?? { text: '', spans: [] }),
      createdAt: Number.isFinite(raw.createdAt) ? raw.createdAt : Date.now(),
      updatedAt: Number.isFinite(raw.updatedAt) ? raw.updatedAt : Date.now(),
      pinned: Boolean(raw.pinned),
    };

    // Check media references
    for (const mf of noteMediaFiles(clean)) {
      if (!repo.readMediaData(mf)) {
        report.missingMediaRefs.push(`${clean.id}:${mf}`);
      }
    }

    const existing = repo.get(clean.id);
    if (!existing) {
      repo.save(clean);
      report.added++;
      continue;
    }
    if (existing.deletedAt !== undefined || existing.updatedAt >= clean.updatedAt) {
      report.skipped++;
      report.conflicts.push({
        noteId: clean.id,
        existingUpdatedAt: existing.updatedAt,
        incomingUpdatedAt: clean.updatedAt,
        resolution: 'keep_existing',
      });
      continue;
    }
    repo.save(clean);
    report.updated++;
    report.conflicts.push({
      noteId: clean.id,
      existingUpdatedAt: existing.updatedAt,
      incomingUpdatedAt: clean.updatedAt,
      resolution: 'replace_with_incoming',
    });
  }

  return report;
}

export interface ImportedDraft {
  title: string;
  body: RichBody;
}

export function createNoteFromDraft(repo: NoteRepository, draft: ImportedDraft, nowMillis = Date.now()): Note {
  const note: Note = {
    id: generateNoteId(),
    title: draft.title.trim(),
    body: sanitizeBody(draft.body),
    createdAt: nowMillis,
    updatedAt: nowMillis,
    pinned: false,
  };
  repo.save(note);
  return note;
}

export interface DuplicateCheckResult {
  duplicateCount: number;
  duplicateIds: string[];
}

/** Identifies notes with identical normalized title + plain body text. */
export function findDuplicateNotes(notes: Note[]): DuplicateCheckResult {
  const seen = new Map<string, string>();
  const duplicateIds: string[] = [];
  for (const n of notes) {
    if (n.deletedAt !== undefined) continue;
    const key = `${n.title.trim().toLowerCase()}\u0000${n.body.text.trim().toLowerCase()}`;
    if (key === '\u0000') continue;
    if (seen.has(key)) {
      duplicateIds.push(n.id);
    } else {
      seen.set(key, n.id);
    }
  }
  return { duplicateCount: duplicateIds.length, duplicateIds };
}

export function validateNoteSchema(raw: unknown): raw is Note {
  if (!raw || typeof raw !== 'object') return false;
  const obj = raw as Record<string, unknown>;
  if (typeof obj.id !== 'string' || !obj.id) return false;
  if (obj.title !== undefined && typeof obj.title !== 'string') return false;
  if (typeof obj.createdAt !== 'number' || typeof obj.updatedAt !== 'number') return false;
  if (obj.pinned !== undefined && typeof obj.pinned !== 'boolean') return false;
  const body = obj.body as Record<string, unknown> | undefined;
  if (body && typeof body === 'object') {
    if (body.text !== undefined && typeof body.text !== 'string') return false;
    if (body.spans !== undefined && !Array.isArray(body.spans)) return false;
  }
  return true;
}
