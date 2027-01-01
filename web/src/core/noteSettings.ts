// SPDX-License-Identifier: AGPL-3.0-only
// noteSettings.ts - CardDate, NoteOrder, NoteSettings, and storage persistence ported from NoceanCore/NoteSettings.swift

import { Note } from './models';

export enum CardDate {
  Smart = 'SMART',
  Day = 'DAY',
  Month = 'MONTH',
  ISO = 'ISO',
}

export function cardDateLabel(d: CardDate): string {
  if (d === CardDate.Smart) return 'Smart';
  if (d === CardDate.Day) return 'DD/MM/YYYY';
  if (d === CardDate.Month) return 'MM/DD/YYYY';
  return 'YYYY-MM-DD';
}

export function formatNoceanTime(millis: number, nowMillis = Date.now()): string {
  const diff = nowMillis - millis;
  const dayMs = 86_400_000;
  const date = new Date(millis);
  const now = new Date(nowMillis);
  const sameDay =
    date.getFullYear() === now.getFullYear() &&
    date.getMonth() === now.getMonth() &&
    date.getDate() === now.getDate();
  if (diff >= 0 && diff < 60_000) return 'Just now';
  if (diff >= 0 && diff < 3_600_000) return `${Math.floor(diff / 60_000)}m ago`;
  if (sameDay) {
    return date.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' });
  }
  if (diff >= 0 && diff < 2 * dayMs) return 'Yesterday';
  if (diff >= 0 && diff < 7 * dayMs) return `${Math.floor(diff / dayMs)}d ago`;
  const yyyy = date.getFullYear();
  const mm = String(date.getMonth() + 1).padStart(2, '0');
  const dd = String(date.getDate()).padStart(2, '0');
  return `${yyyy}-${mm}-${dd}`;
}

export function formatCardDate(
  date: CardDate,
  timeMillis: number,
  nowMillis = Date.now(),
): string {
  if (date === CardDate.Smart) return formatNoceanTime(timeMillis, nowMillis);
  const d = new Date(timeMillis);
  const dd = String(d.getDate()).padStart(2, '0');
  const mm = String(d.getMonth() + 1).padStart(2, '0');
  const yyyy = d.getFullYear();
  if (date === CardDate.Day) return `${dd}/${mm}/${yyyy}`;
  if (date === CardDate.Month) return `${mm}/${dd}/${yyyy}`;
  return `${yyyy}-${mm}-${dd}`;
}

export enum NoteOrder {
  Edited = 'EDITED',
  Created = 'CREATED',
  Oldest = 'OLDEST',
  Title = 'TITLE',
}

export function noteOrderLabel(order: NoteOrder): string {
  switch (order) {
    case NoteOrder.Edited:
      return 'Recently edited';
    case NoteOrder.Created:
      return 'Newest created';
    case NoteOrder.Oldest:
      return 'Oldest created';
    case NoteOrder.Title:
      return 'Title A-Z';
  }
}

export function compareNotes(order: NoteOrder, lhs: Note, rhs: Note): number {
  if (lhs.pinned !== rhs.pinned) return lhs.pinned ? -1 : 1;
  switch (order) {
    case NoteOrder.Edited:
      if (lhs.updatedAt !== rhs.updatedAt) return rhs.updatedAt - lhs.updatedAt;
      return lhs.id < rhs.id ? -1 : lhs.id > rhs.id ? 1 : 0;
    case NoteOrder.Created:
      if (lhs.createdAt !== rhs.createdAt) return rhs.createdAt - lhs.createdAt;
      return lhs.id < rhs.id ? -1 : lhs.id > rhs.id ? 1 : 0;
    case NoteOrder.Oldest:
      if (lhs.createdAt !== rhs.createdAt) return lhs.createdAt - rhs.createdAt;
      return lhs.id < rhs.id ? -1 : lhs.id > rhs.id ? 1 : 0;
    case NoteOrder.Title: {
      const a = lhs.title.trim().toLowerCase();
      const b = rhs.title.trim().toLowerCase();
      if (a !== b) return a < b ? -1 : 1;
      if (lhs.updatedAt !== rhs.updatedAt) return rhs.updatedAt - lhs.updatedAt;
      return lhs.id < rhs.id ? -1 : lhs.id > rhs.id ? 1 : 0;
    }
  }
}

export function sortNotes(order: NoteOrder, notes: Note[]): Note[] {
  return notes.slice().sort((a, b) => compareNotes(order, a, b));
}

export interface NoteSettings {
  list: boolean;
  textSize: number;
  date: CardDate;
  prompt: boolean;
  order: NoteOrder;
  titleLines: number;
  previewLines: number;
}

export const TEXT_SIZE_MIN = 13;
export const TEXT_SIZE_MAX = 25;
export const TITLE_LINES_MIN = 1;
export const TITLE_LINES_MAX = 5;
export const PREVIEW_LINES_MIN = 1;
export const PREVIEW_LINES_MAX = 15;

export function defaultNoteSettings(): NoteSettings {
  return {
    list: false,
    textSize: 17,
    date: CardDate.Smart,
    prompt: false,
    order: NoteOrder.Edited,
    titleLines: 2,
    previewLines: 7,
  };
}

export function clampNoteSettings(s: NoteSettings): NoteSettings {
  return {
    ...s,
    textSize: Math.max(TEXT_SIZE_MIN, Math.min(TEXT_SIZE_MAX, s.textSize)),
    titleLines: Math.max(TITLE_LINES_MIN, Math.min(TITLE_LINES_MAX, s.titleLines)),
    previewLines: Math.max(PREVIEW_LINES_MIN, Math.min(PREVIEW_LINES_MAX, s.previewLines)),
  };
}

export interface StorageLike {
  getItem(key: string): string | null;
  setItem(key: string, value: string): void;
  removeItem(key: string): void;
}

export class SettingsStore {
  private readonly storage: StorageLike;
  private readonly prefix: string;

  constructor(storage: StorageLike, prefix = 'nocean.settings.') {
    this.storage = storage;
    this.prefix = prefix;
  }

  loadSettings(): NoteSettings {
    const getBool = (k: string, def: boolean): boolean => {
      const v = this.storage.getItem(this.prefix + k);
      return v === null ? def : v === 'true';
    };
    const getInt = (k: string, def: number): number => {
      const v = this.storage.getItem(this.prefix + k);
      if (v === null) return def;
      const n = Number.parseInt(v, 10);
      return Number.isFinite(n) ? n : def;
    };
    const dateRaw = this.storage.getItem(this.prefix + 'date') as CardDate | null;
    const orderRaw = this.storage.getItem(this.prefix + 'order') as NoteOrder | null;
    const validDates = Object.values(CardDate);
    const validOrders = Object.values(NoteOrder);
    return clampNoteSettings({
      list: getBool('list', false),
      textSize: getInt('textSize', 17),
      date: dateRaw && validDates.includes(dateRaw) ? dateRaw : CardDate.Smart,
      prompt: getBool('prompt', false),
      order: orderRaw && validOrders.includes(orderRaw) ? orderRaw : NoteOrder.Edited,
      titleLines: getInt('titleLines', 2),
      previewLines: getInt('previewLines', 7),
    });
  }

  saveSettings(settings: NoteSettings): NoteSettings {
    const s = clampNoteSettings(settings);
    this.storage.setItem(this.prefix + 'list', String(s.list));
    this.storage.setItem(this.prefix + 'textSize', String(s.textSize));
    this.storage.setItem(this.prefix + 'date', s.date);
    this.storage.setItem(this.prefix + 'prompt', String(s.prompt));
    this.storage.setItem(this.prefix + 'order', s.order);
    this.storage.setItem(this.prefix + 'titleLines', String(s.titleLines));
    this.storage.setItem(this.prefix + 'previewLines', String(s.previewLines));
    return s;
  }
}
