// SPDX-License-Identifier: AGPL-3.0-only
// noteSearch.ts - Plain, fuzzy subsequence, and regex search ported from NoceanCore/NoteSearch.swift

import { Note } from './models';

export enum NoteSearchMode {
  Plain = 'PLAIN',
  Fuzzy = 'FUZZY',
  Regex = 'REGEX',
}

export function searchModeLabel(mode: NoteSearchMode): string {
  if (mode === NoteSearchMode.Plain) return 'Plain';
  if (mode === NoteSearchMode.Fuzzy) return 'Fuzzy';
  return 'Regex';
}

export function searchModeBadge(mode: NoteSearchMode): string {
  if (mode === NoteSearchMode.Plain) return 'ABC';
  if (mode === NoteSearchMode.Fuzzy) return '~';
  return '.*';
}

export function searchModeHint(mode: NoteSearchMode): string {
  if (mode === NoteSearchMode.Plain) return 'Search notes';
  if (mode === NoteSearchMode.Fuzzy) return 'Fuzzy search';
  return 'Regular expression';
}

export function nextSearchMode(mode: NoteSearchMode): NoteSearchMode {
  const order = [NoteSearchMode.Plain, NoteSearchMode.Fuzzy, NoteSearchMode.Regex];
  const idx = order.indexOf(mode);
  return order[(idx + 1) % order.length];
}

export function searchModeByName(name: string | null | undefined): NoteSearchMode {
  if (name === 'FUZZY') return NoteSearchMode.Fuzzy;
  if (name === 'REGEX') return NoteSearchMode.Regex;
  return NoteSearchMode.Plain;
}

export interface NoteSearchResult {
  notes: Note[];
  error?: string;
}

const TITLE_BONUS = 40;
const FUZZY_LIMIT = 4000;

function isLetterOrDigit(ch: string): boolean {
  return /[A-Za-z0-9]/.test(ch);
}

/** Scores a subsequence match of `query` in `haystack` (higher is better), or null if no match. */
export function fuzzyScore(haystack: string, query: string): number | null {
  if (query.length === 0) return 0;
  const text = haystack.length > FUZZY_LIMIT ? haystack.slice(0, FUZZY_LIMIT) : haystack;
  if (text.length === 0) return null;

  const chars = Array.from(text);
  const folded = Array.from(text.toLowerCase());
  const count = Math.min(chars.length, folded.length);

  let score = 0;
  let run = 0;
  let at = -1;
  let first = -1;

  for (const needleChar of Array.from(query)) {
    if (/\s/.test(needleChar)) continue;
    const needleLower = needleChar.toLowerCase();
    let found = -1;
    let cursor = at + 1;
    while (cursor < count) {
      const ch = folded[cursor];
      if (ch === needleLower || ch === needleChar) {
        found = cursor;
        break;
      }
      cursor++;
    }
    if (found < 0) return null;
    const gap = found - at - 1;
    if (at >= 0 && gap === 0) {
      run++;
      score += 8 + run * 4;
    } else {
      run = 0;
      const boundary = found === 0 || !isLetterOrDigit(chars[found - 1]);
      score += boundary ? 10 : 3;
      score -= Math.min(gap, 12);
    }
    if (first < 0) first = found;
    at = found;
  }
  if (first < 0) return 0;
  return score + Math.max(0, 12 - Math.floor(first / 8));
}

export function searchNotes(notes: Note[], query: string, mode: NoteSearchMode): NoteSearchResult {
  if (query.trim() === '') return { notes };
  if (mode === NoteSearchMode.Plain) {
    const needle = query.toLowerCase();
    return {
      notes: notes.filter(
        (n) =>
          n.title.toLowerCase().includes(needle) || n.body.text.toLowerCase().includes(needle),
      ),
    };
  }
  if (mode === NoteSearchMode.Regex) {
    let regex: RegExp;
    try {
      regex = new RegExp(query, 'i');
    } catch {
      return { notes: [], error: 'Invalid pattern' };
    }
    return {
      notes: notes.filter((n) => regex.test(n.title) || regex.test(n.body.text)),
    };
  }
  // FUZZY
  const scored: { note: Note; score: number }[] = [];
  for (const note of notes) {
    const titleScore = fuzzyScore(note.title, query);
    const bodyScore = fuzzyScore(note.body.text, query);
    const candidates: number[] = [];
    if (titleScore !== null) candidates.push(titleScore + TITLE_BONUS);
    if (bodyScore !== null) candidates.push(bodyScore);
    if (candidates.length === 0) continue;
    scored.push({ note, score: Math.max(...candidates) });
  }
  scored.sort((a, b) => {
    if (a.note.pinned !== b.note.pinned) return a.note.pinned ? -1 : 1;
    if (a.score !== b.score) return b.score - a.score;
    if (a.note.updatedAt !== b.note.updatedAt) return b.note.updatedAt - a.note.updatedAt;
    return a.note.id < b.note.id ? -1 : a.note.id > b.note.id ? 1 : 0;
  });
  return { notes: scored.map((x) => x.note) };
}
