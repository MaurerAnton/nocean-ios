// SPDX-License-Identifier: AGPL-3.0-only
// markdownExport.ts - RichBody to Markdown / HTML / Plain Text serializer & importer for Nocean notes

import {
  MEDIA_CHAR_STRING,
  Note,
  RichBody,
  SpanData,
  isMediaSpan,
  mediaKindOfSpan,
  noteFontDisplayLabel,
  plainTextWithoutMedia,
  sanitizeBody,
} from './models';
import { headingAt } from './richTextEngine';

export interface MarkdownExportOptions {
  includeFrontMatter?: boolean;
  includeMediaLinks?: boolean;
}

export function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

/** Checks whether UTF-16 offset `idx` is inside any span of `type` with optional matching value. */
export function spanCovers(body: RichBody, type: string, idx: number, value?: string): boolean {
  return body.spans.some((s) => {
    if (s.type !== type) return false;
    if (value !== undefined && s.value !== value) return false;
    return s.start <= idx && idx < s.end;
  });
}

/** Converts a single note's RichBody to clean GitHub-flavored Markdown preserving headings, bold, italic, fonts, and media. */
export function noteToMarkdown(note: Note, options: MarkdownExportOptions = {}): string {
  const { includeFrontMatter = false, includeMediaLinks = true } = options;
  const body = sanitizeBody(note.body);
  const text = body.text;
  const lines = text.split('\n');
  const renderedLines: string[] = [];

  let offset = 0;
  for (const line of lines) {
    const lineStart = offset;
    const lineEnd = offset + line.length;
    const level = headingAt(body, lineStart < text.length ? lineStart : Math.max(0, lineStart - 1));
    let renderedLine = '';

    for (let i = lineStart; i < lineEnd; i++) {
      const ch = text[i];
      if (ch === MEDIA_CHAR_STRING) {
        const mediaSpan = body.spans.find(
          (s) => isMediaSpan(s) && s.start <= i && s.end > i,
        );
        const kind = mediaSpan ? mediaKindOfSpan(mediaSpan) : null;
        if (mediaSpan && kind) {
          if (includeMediaLinks) {
            const label = mediaSpan.label ?? mediaSpan.value ?? kind;
            renderedLine += `[${kind}: ${label}](media/${mediaSpan.value ?? label})`;
          } else {
            renderedLine += `[${kind}]`;
          }
        }
        continue;
      }

      const bold = spanCovers(body, 'bold', i);
      const italic = spanCovers(body, 'italic', i);
      let chunk = ch;
      if (bold && !spanCovers(body, 'bold', i + 1)) chunk += '**';
      if (italic && !spanCovers(body, 'italic', i + 1)) chunk += '*';
      if (bold && (i === lineStart || !spanCovers(body, 'bold', i - 1))) chunk = '**' + chunk;
      if (italic && (i === lineStart || !spanCovers(body, 'italic', i - 1))) chunk = '*' + chunk;
      renderedLine += chunk;
    }

    if (level > 0 && renderedLine.trim().length > 0) {
      renderedLines.push('#'.repeat(level) + ' ' + renderedLine);
    } else {
      renderedLines.push(renderedLine);
    }
    offset = lineEnd + 1;
  }

  const content = renderedLines.join('\n');
  const heading = note.title.trim() || 'Untitled';
  if (!includeFrontMatter) {
    return `# ${heading}\n\n${content}\n`;
  }
  return [
    '---',
    `title: "${heading.replace(/"/g, '\\"')}"`,
    `id: "${note.id}"`,
    `created: ${note.createdAt}`,
    `updated: ${note.updatedAt}`,
    `pinned: ${note.pinned}`,
    '---',
    '',
    `# ${heading}`,
    '',
    content,
    '',
  ].join('\n');
}

/** Exports an array of notes into a single combined Markdown document. */
export function notesToMarkdownBundle(notes: Note[]): string {
  return notes
    .map((n) => noteToMarkdown(n, { includeFrontMatter: true, includeMediaLinks: true }))
    .join('\n---\n\n');
}

/** Converts a RichBody into safe, styled HTML for preview/print/export. */
export function noteToHtml(note: Note, baseFontSize = 17): string {
  const body = sanitizeBody(note.body);
  const paragraphs = body.text.split('\n');
  const htmlParts: string[] = [];

  let offset = 0;
  for (const para of paragraphs) {
    const start = offset;
    const end = offset + para.length;
    const level = headingAt(body, start < body.text.length ? start : Math.max(0, start - 1));
    const scale = level === 1 ? 1.75 : level === 2 ? 1.45 : level === 3 ? 1.2 : 1.0;
    const chunks: string[] = [];
    let i = start;
    while (i < end) {
      const ch = body.text[i];
      if (ch === MEDIA_CHAR_STRING) {
        const span = body.spans.find((s) => isMediaSpan(s) && s.start <= i && s.end > i);
        if (span) {
          const kind = mediaKindOfSpan(span) ?? 'image';
          chunks.push(
            `<span class="nocean-media" data-kind="${escapeHtml(kind)}" data-file="${escapeHtml(span.value ?? '')}">[${escapeHtml(kind)}: ${escapeHtml(span.label ?? span.value ?? '')}]</span>`,
          );
        }
        i++;
        continue;
      }
      const bold = spanCovers(body, 'bold', i);
      const italic = spanCovers(body, 'italic', i);
      const fontId = body.spans.find((s) => s.type === 'font' && s.start <= i && s.end > i)?.value;
      let j = i + 1;
      while (
        j < end &&
        body.text[j] !== MEDIA_CHAR_STRING &&
        spanCovers(body, 'bold', j) === bold &&
        spanCovers(body, 'italic', j) === italic &&
        body.spans.find((s) => s.type === 'font' && s.start <= j && s.end > j)?.value === fontId
      ) {
        j++;
      }
      let piece = escapeHtml(body.text.slice(i, j));
      if (fontId) {
        const fontFamily = noteFontDisplayLabel(fontId);
        piece = `<span style="font-family:'${escapeHtml(fontFamily)}'">${piece}</span>`;
      }
      if (bold) piece = `<strong>${piece}</strong>`;
      if (italic) piece = `<em>${piece}</em>`;
      chunks.push(piece);
      i = j;
    }
    const inner = chunks.join('');
    const fontSize = Math.round(baseFontSize * scale * 10) / 10;
    if (level > 0) {
      htmlParts.push(`<h${level} style="font-size:${fontSize}px">${inner}</h${level}>`);
    } else {
      htmlParts.push(`<p style="font-size:${fontSize}px">${inner || '&nbsp;'}</p>`);
    }
    offset = end + 1;
  }

  return `<article class="nocean-note"><h1>${escapeHtml(note.title.trim() || 'Untitled')}</h1>${htmlParts.join('\n')}</article>`;
}

/** Computes a stable summary of spans for diffs, analytics, or debugging. */
export interface SpanDistribution {
  bold: number;
  italic: number;
  heading: number;
  font: number;
  media: number;
  total: number;
}

export function summarizeSpanDistribution(body: RichBody): SpanDistribution {
  const dist: SpanDistribution = {
    bold: 0,
    italic: 0,
    heading: 0,
    font: 0,
    media: 0,
    total: body.spans.length,
  };
  for (const s of body.spans) {
    if (s.type === 'bold') dist.bold++;
    else if (s.type === 'italic') dist.italic++;
    else if (s.type === 'heading') dist.heading++;
    else if (s.type === 'font') dist.font++;
    else if (isMediaSpan(s)) dist.media++;
  }
  return dist;
}

export function plainTextSnippet(note: Note, maxLength = 120): string {
  const plain = plainTextWithoutMedia(note.body.text).replace(/\s+/g, ' ').trim();
  if (plain.length <= maxLength) return plain;
  return plain.slice(0, maxLength - 1) + '…';
}

export function noteMatchesTextFormat(note: Note): boolean {
  return !note.body.spans.some((s: SpanData) => isMediaSpan(s));
}
