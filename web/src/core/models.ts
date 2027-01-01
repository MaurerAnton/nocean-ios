// SPDX-License-Identifier: AGPL-3.0-only
// models.ts - Exact data types ported from NoceanCore/Models.swift & NoteFonts.swift

export const MEDIA_CHAR = '\uFFFC';
export const MEDIA_CHAR_STRING = '\uFFFC';

export enum MediaKind {
  Image = 'image',
  Video = 'video',
  Audio = 'audio',
}

export const MEDIA_KIND_SET = new Set<string>(Object.values(MediaKind));
const MEDIA_EXTENSIONS: Record<string, MediaKind> = {
  png: MediaKind.Image,
  jpg: MediaKind.Image,
  jpeg: MediaKind.Image,
  webp: MediaKind.Image,
  gif: MediaKind.Image,
  bmp: MediaKind.Image,
  svg: MediaKind.Image,
  mp4: MediaKind.Video,
  webm: MediaKind.Video,
  mov: MediaKind.Video,
  mkv: MediaKind.Video,
  mp3: MediaKind.Audio,
  wav: MediaKind.Audio,
  m4a: MediaKind.Audio,
  ogg: MediaKind.Audio,
  flac: MediaKind.Audio,
  aac: MediaKind.Audio,
};

export function mediaKindFromMime(mime: string | undefined): MediaKind | null {
  if (!mime) return null;
  const m = mime.toLowerCase();
  if (m.startsWith('image/')) return MediaKind.Image;
  if (m.startsWith('video/')) return MediaKind.Video;
  if (m.startsWith('audio/')) return MediaKind.Audio;
  return null;
}

export function mediaKindFromExtension(ext: string | undefined): MediaKind | null {
  if (!ext) return null;
  return MEDIA_EXTENSIONS[ext.toLowerCase().replace(/^\./, '')] ?? null;
}

export function extensionForMime(mime: string | undefined): string | null {
  if (!mime) return null;
  const m = mime.toLowerCase();
  if (m === 'image/png') return 'png';
  if (m === 'image/jpeg') return 'jpg';
  if (m === 'image/webp') return 'webp';
  if (m === 'image/gif') return 'gif';
  if (m === 'video/mp4') return 'mp4';
  if (m === 'video/webm') return 'webm';
  if (m === 'audio/mpeg') return 'mp3';
  if (m === 'audio/wav' || m === 'audio/x-wav') return 'wav';
  if (m === 'audio/mp4') return 'm4a';
  if (m === 'audio/ogg') return 'ogg';
  return null;
}

export interface SpanData {
  type: string;
  start: number;
  end: number;
  value?: string;
  label?: string;
}

export interface RichBody {
  text: string;
  spans: SpanData[];
}

export interface Note {
  id: string;
  title: string;
  body: RichBody;
  createdAt: number;
  updatedAt: number;
  pinned: boolean;
  deletedAt?: number;
}

export function utf16Length(text: string): number {
  return text.length;
}

export function isMediaSpan(span: SpanData): boolean {
  return MEDIA_KIND_SET.has(span.type);
}

export function mediaKindOfSpan(span: SpanData): MediaKind | null {
  return MEDIA_KIND_SET.has(span.type) ? (span.type as MediaKind) : null;
}

export function isSpanValid(span: SpanData, length: number): boolean {
  return span.start >= 0 && span.end >= span.start && span.end <= length;
}

export function sanitizeBody(body: RichBody): RichBody {
  const len = body.text.length;
  return {
    text: body.text,
    spans: body.spans.filter((s) => isSpanValid(s, len)),
  };
}

export function plainTextWithoutMedia(text: string): string {
  return text.split(MEDIA_CHAR_STRING).join('');
}

export function isBlankNote(note: Note): boolean {
  return note.title.trim() === '' && note.body.text.trim() === '';
}

export function notePreview(note: Note): string {
  return plainTextWithoutMedia(note.body.text.slice(0, 600));
}

export function noteMediaFiles(note: Note): string[] {
  const files: string[] = [];
  for (const s of note.body.spans) {
    if (isMediaSpan(s) && s.value) files.push(s.value);
  }
  return files;
}

export function noteWordCount(note: Note): number {
  const plain = plainTextWithoutMedia(note.body.text).trim();
  if (!plain) return 0;
  return plain.split(/\s+/).filter(Boolean).length;
}

export function noteParagraphCount(note: Note): number {
  const plain = plainTextWithoutMedia(note.body.text);
  if (!plain) return 0;
  return plain.split(/\n+/).filter(Boolean).length;
}

export function noteHeadingCount(note: Note): number {
  return note.body.spans.filter((s) => s.type === 'heading').length;
}

export function noteMediaCount(note: Note): number {
  return note.body.spans.filter((s) => isMediaSpan(s)).length;
}

export interface NoteInfoStats {
  words: number;
  characters: number;
  charactersNoSpaces: number;
  paragraphs: number;
  headings: number;
  mediaItems: number;
  lines: number;
  readingMinutes: number;
}

export function computeNoteStats(note: Note): NoteInfoStats {
  const plain = plainTextWithoutMedia(note.body.text);
  const words = noteWordCount(note);
  return {
    words,
    characters: plain.length,
    charactersNoSpaces: plain.replace(/\s+/g, '').length,
    paragraphs: noteParagraphCount(note),
    headings: noteHeadingCount(note),
    mediaItems: noteMediaCount(note),
    lines: plain ? plain.split('\n').length : 0,
    readingMinutes: Math.max(1, Math.ceil(words / 200)),
  };
}

export interface NoteFontDef {
  id: string;
  label: string;
  file?: string;
  cssFamily?: string;
  boldPostScriptName?: string;
}

export const DEFAULT_FONT_ID = 'default';

export const NOTE_FONTS: NoteFontDef[] = [
  { id: DEFAULT_FONT_ID, label: 'System' },
  { id: 'inter', label: 'Inter', file: 'inter.ttf', cssFamily: 'Inter', boldPostScriptName: 'Inter_700wght' },
  { id: 'lora', label: 'Lora', file: 'lora.ttf', cssFamily: 'Lora', boldPostScriptName: 'Lora_700wght' },
  {
    id: 'playfair',
    label: 'Playfair Display',
    file: 'playfair_display.ttf',
    cssFamily: 'Playfair Display',
    boldPostScriptName: 'PlayfairDisplayRoman_700wght',
  },
  {
    id: 'dm_serif',
    label: 'DM Serif Display',
    file: 'dm_serif_display.ttf',
    cssFamily: 'DM Serif Display',
    boldPostScriptName: undefined,
  },
  { id: 'nunito', label: 'Nunito', file: 'nunito.ttf', cssFamily: 'Nunito', boldPostScriptName: 'Nunito_700wght' },
  { id: 'oswald', label: 'Oswald', file: 'oswald.ttf', cssFamily: 'Oswald', boldPostScriptName: 'Oswald_700wght' },
  { id: 'caveat', label: 'Caveat', file: 'caveat.ttf', cssFamily: 'Caveat', boldPostScriptName: 'CaveatRoman_700wght' },
  {
    id: 'geist_mono',
    label: 'Geist Mono',
    file: 'geist_mono.ttf',
    cssFamily: 'Geist Mono',
    boldPostScriptName: 'GeistMono_700wght',
  },
];

export function noteFontById(id: string | undefined): NoteFontDef | undefined {
  if (!id) return undefined;
  return NOTE_FONTS.find((f) => f.id === id);
}

export function isValidEditorFont(id: string | undefined): boolean {
  const f = noteFontById(id);
  return !!f && f.id !== DEFAULT_FONT_ID;
}

export function noteFontDisplayLabel(id: string | undefined): string {
  return noteFontById(id)?.label ?? 'System';
}

export function noteFontCSSFamily(id: string | undefined): string {
  const f = noteFontById(id);
  if (!f || !f.cssFamily) {
    return '-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif';
  }
  return `"${f.cssFamily}", -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif`;
}
