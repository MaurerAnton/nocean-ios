// SPDX-License-Identifier: AGPL-3.0-only
// vaultStats.ts - Library-wide analytics, per-font usage, media footprint, and daily review queue

import {
  Note,
  isMediaSpan,
  noteWordCount,
  noteMediaFiles,
  plainTextWithoutMedia,
} from './models';

export interface VaultSummary {
  totalNotes: number;
  activeNotes: number;
  trashedNotes: number;
  pinnedNotes: number;
  totalWords: number;
  totalCharacters: number;
  totalHeadings: number;
  totalMediaItems: number;
  uniqueMediaFiles: number;
  oldestTimestamp: number | null;
  newestTimestamp: number | null;
  averageWordsPerNote: number;
}

export function computeVaultSummary(notes: Note[]): VaultSummary {
  let activeNotes = 0;
  let trashedNotes = 0;
  let pinnedNotes = 0;
  let totalWords = 0;
  let totalCharacters = 0;
  let totalHeadings = 0;
  let totalMediaItems = 0;
  let oldest: number | null = null;
  let newest: number | null = null;
  const mediaSet = new Set<string>();

  for (const note of notes) {
    if (note.deletedAt !== undefined) {
      trashedNotes++;
      continue;
    }
    activeNotes++;
    if (note.pinned) pinnedNotes++;
    totalWords += noteWordCount(note);
    totalCharacters += plainTextWithoutMedia(note.body.text).length;
    totalHeadings += note.body.spans.filter((s) => s.type === 'heading').length;
    totalMediaItems += note.body.spans.filter((s) => isMediaSpan(s)).length;
    for (const f of noteMediaFiles(note)) mediaSet.add(f);
    if (oldest === null || note.createdAt < oldest) oldest = note.createdAt;
    if (newest === null || note.updatedAt > newest) newest = note.updatedAt;
  }

  return {
    totalNotes: notes.length,
    activeNotes,
    trashedNotes,
    pinnedNotes,
    totalWords,
    totalCharacters,
    totalHeadings,
    totalMediaItems,
    uniqueMediaFiles: mediaSet.size,
    oldestTimestamp: oldest,
    newestTimestamp: newest,
    averageWordsPerNote: activeNotes > 0 ? Math.round(totalWords / activeNotes) : 0,
  };
}

export interface FontUsageBucket {
  fontId: string;
  characters: number;
  notes: number;
}

export function computeFontUsage(notes: Note[]): FontUsageBucket[] {
  const buckets = new Map<string, { characters: number; noteIds: Set<string> }>();
  for (const note of notes) {
    if (note.deletedAt !== undefined) continue;
    for (const span of note.body.spans) {
      if (span.type !== 'font' || !span.value) continue;
      const existing = buckets.get(span.value) ?? { characters: 0, noteIds: new Set() };
      existing.characters += Math.max(0, span.end - span.start);
      existing.noteIds.add(note.id);
      buckets.set(span.value, existing);
    }
  }
  return Array.from(buckets.entries())
    .map(([fontId, data]) => ({
      fontId,
      characters: data.characters,
      notes: data.noteIds.size,
    }))
    .sort((a, b) => b.characters - a.characters || a.fontId.localeCompare(b.fontId));
}

export interface KeywordCount {
  word: string;
  count: number;
}

const STOP_WORDS = new Set([
  'the', 'and', 'for', 'with', 'that', 'this', 'from', 'have', 'into', 'your',
  'about', 'will', 'been', 'were', 'they', 'their', 'there', 'what', 'when',
  'which', 'would', 'could', 'should', 'not', 'are', 'was', 'but', 'you',
]);

export function extractTopKeywords(notes: Note[], limit = 15): KeywordCount[] {
  const counts = new Map<string, number>();
  for (const note of notes) {
    if (note.deletedAt !== undefined) continue;
    const plain = plainTextWithoutMedia(note.body.text).toLowerCase();
    const tokens = plain.match(/[a-z0-9']{3,}/g) ?? [];
    for (const t of tokens) {
      if (STOP_WORDS.has(t)) continue;
      counts.set(t, (counts.get(t) ?? 0) + 1);
    }
  }
  return Array.from(counts.entries())
    .map(([word, count]) => ({ word, count }))
    .sort((a, b) => b.count - a.count || a.word.localeCompare(b.word))
    .slice(0, Math.max(1, limit));
}

/** Returns notes sorted by oldest edit timestamp (useful for daily review / sorting assist). */
export function staleNotesQueue(notes: Note[], limit = 10): Note[] {
  return notes
    .filter((n) => n.deletedAt === undefined)
    .slice()
    .sort((a, b) => a.updatedAt - b.updatedAt)
    .slice(0, Math.max(1, limit));
}

export function countNotesEditedWithinDays(notes: Note[], days: number, nowMillis = Date.now()): number {
  const cutoff = nowMillis - days * 86_400_000;
  return notes.filter((n) => n.deletedAt === undefined && n.updatedAt >= cutoff).length;
}
