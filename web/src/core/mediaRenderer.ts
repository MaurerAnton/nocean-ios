// SPDX-License-Identifier: AGPL-3.0-only
// mediaRenderer.ts - Media storage cache, MIME sniffing, metadata & viewer helpers ported from NoceanCore/MediaRenderer.swift

import {
  MediaKind,
  mediaKindFromExtension,
  mediaKindFromMime,
} from './models';
import { NoteRepository } from './noteRepository';

export interface MediaMetadata {
  fileName: string;
  displayName: string;
  kind: MediaKind;
  mimeType: string;
  byteSize: number;
  dataUrl: string;
}

export interface MediaCacheEntry {
  fileName: string;
  kind: MediaKind;
  mimeType: string;
  byteSize: number;
  objectUrl: string;
  createdAt: number;
}

/** Sniffs magic bytes for common image/audio/video formats so imported files keep an accurate MIME. */
export function sniffMimeType(data: Uint8Array, fallbackName?: string): string {
  if (data.length >= 8 && data[0] === 0x89 && data[1] === 0x50 && data[2] === 0x4e && data[3] === 0x47) {
    return 'image/png';
  }
  if (data.length >= 3 && data[0] === 0xff && data[1] === 0xd8 && data[2] === 0xff) {
    return 'image/jpeg';
  }
  if (
    data.length >= 6 &&
    data[0] === 0x47 &&
    data[1] === 0x49 &&
    data[2] === 0x46 &&
    data[3] === 0x38
  ) {
    return 'image/gif';
  }
  if (
    data.length >= 12 &&
    data[0] === 0x52 &&
    data[1] === 0x49 &&
    data[2] === 0x46 &&
    data[3] === 0x46 &&
    data[8] === 0x57 &&
    data[9] === 0x41 &&
    data[10] === 0x56 &&
    data[11] === 0x45
  ) {
    return 'audio/wav';
  }
  if (data.length >= 4 && data[0] === 0x4f && data[1] === 0x67 && data[2] === 0x67 && data[3] === 0x53) {
    return 'audio/ogg';
  }
  if (data.length >= 3 && data[0] === 0x49 && data[1] === 0x44 && data[2] === 0x33) {
    return 'audio/mpeg';
  }
  if (data.length >= 4 && data[0] === 0x66 && data[1] === 0x74 && data[2] === 0x79 && data[3] === 0x70) {
    return 'video/mp4';
  }
  if (data.length >= 4 && data[0] === 0x1a && data[1] === 0x45 && data[2] === 0xdf && data[3] === 0xa3) {
    return 'video/webm';
  }
  if (fallbackName) {
    const ext = fallbackName.split('.').pop()?.toLowerCase() ?? '';
    const kind = mediaKindFromExtension(ext);
    if (kind === MediaKind.Image && ext === 'webp') return 'image/webp';
    if (kind === MediaKind.Image) return 'image/png';
    if (kind === MediaKind.Video) return 'video/mp4';
    if (kind === MediaKind.Audio && ext === 'mp3') return 'audio/mpeg';
    if (kind === MediaKind.Audio) return 'audio/wav';
  }
  return 'application/octet-stream';
}

export function encodeBase64(bytes: Uint8Array): string {
  let binary = '';
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    const slice = bytes.subarray(i, Math.min(i + chunk, bytes.length));
    binary += String.fromCharCode(...slice);
  }
  return btoa(binary);
}

export function decodeBase64(b64: string): Uint8Array {
  const binary = atob(b64);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

export function bytesToDataUrl(data: Uint8Array, mime: string): string {
  return `data:${mime};base64,${encodeBase64(data)}`;
}

export function formatByteSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}

/** Bounded LRU media cache for editor thumbnails & full-screen media viewer. */
export class MediaRendererCache {
  private readonly repo: NoteRepository;
  private readonly maxEntries: number;
  private entries = new Map<string, MediaCacheEntry>();
  private listeners = new Set<() => void>();

  constructor(repo: NoteRepository, maxEntries = 64) {
    this.repo = repo;
    this.maxEntries = Math.max(4, maxEntries);
  }

  subscribe(fn: () => void): () => void {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  private notify(): void {
    for (const fn of this.listeners) fn();
  }

  get size(): number {
    return this.entries.size;
  }

  has(fileName: string): boolean {
    return this.entries.has(fileName);
  }

  get(fileName: string): MediaCacheEntry | null {
    const existing = this.entries.get(fileName);
    if (existing) {
      // Touch for LRU
      this.entries.delete(fileName);
      this.entries.set(fileName, existing);
      return existing;
    }
    const bytes = this.repo.readMediaData(fileName);
    if (!bytes) return null;
    const mime = sniffMimeType(bytes, fileName);
    const kind = mediaKindFromMime(mime) ?? mediaKindFromExtension(fileName.split('.').pop()) ?? MediaKind.Image;
    const dataUrl = bytesToDataUrl(bytes, mime);
    const entry: MediaCacheEntry = {
      fileName,
      kind,
      mimeType: mime,
      byteSize: bytes.length,
      objectUrl: dataUrl,
      createdAt: Date.now(),
    };
    this.entries.set(fileName, entry);
    this.evictIfNeeded();
    this.notify();
    return entry;
  }

  private evictIfNeeded(): void {
    while (this.entries.size > this.maxEntries) {
      const oldestKey = this.entries.keys().next().value;
      if (oldestKey === undefined) break;
      this.entries.delete(oldestKey);
    }
  }

  clear(): void {
    this.entries.clear();
    this.notify();
  }

  getMetadata(fileName: string): MediaMetadata | null {
    const bytes = this.repo.readMediaData(fileName);
    if (!bytes) return null;
    const mime = sniffMimeType(bytes, fileName);
    const kind = mediaKindFromMime(mime) ?? MediaKind.Image;
    return {
      fileName,
      displayName: fileName,
      kind,
      mimeType: mime,
      byteSize: bytes.length,
      dataUrl: `data:${mime};base64,${encodeBase64(bytes)}`,
    };
  }

  /** Generates placeholder SVG data URL for missing or unreadable media items. */
  placeholderDataUrl(kind: MediaKind, label: string): string {
    const icon = kind === MediaKind.Image ? '🖼' : kind === MediaKind.Video ? '🎬' : '🎵';
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="320" height="140"><rect width="100%" height="100%" rx="14" fill="#27272A"/><text x="50%" y="54%" text-anchor="middle" fill="#A1A1AA" font-size="16" font-family="sans-serif">${icon} ${label.replace(/[<>&]/g, '')}</text></svg>`;
    return `data:image/svg+xml;utf8,${encodeURIComponent(svg)}`;
  }
}

export interface MediaZoomState {
  scale: number;
  translateX: number;
  translateY: number;
}

export const MIN_ZOOM = 1.0;
export const MAX_ZOOM = 5.0;

export function clampZoom(scale: number): number {
  return Math.max(MIN_ZOOM, Math.min(MAX_ZOOM, scale));
}

export function zoomIn(state: MediaZoomState): MediaZoomState {
  const next = clampZoom(state.scale * 1.25);
  return { ...state, scale: next };
}

export function zoomOut(state: MediaZoomState): MediaZoomState {
  const next = clampZoom(state.scale / 1.25);
  if (next === MIN_ZOOM) return { scale: MIN_ZOOM, translateX: 0, translateY: 0 };
  return { ...state, scale: next };
}

export function resetZoom(): MediaZoomState {
  return { scale: MIN_ZOOM, translateX: 0, translateY: 0 };
}
