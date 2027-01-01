// SPDX-License-Identifier: AGPL-3.0-only
// htmlRoundTrip.ts - Bidirectional HTML <-> RichBody parser/serializer preserving UTF-16 span offsets and styles

import {
  MEDIA_CHAR,
  MediaKind,
  RichBody,
  SpanData,
  mediaKindFromExtension,
  noteFontById,
  sanitizeBody,
} from './models';

export interface HtmlParseResult {
  body: RichBody;
  error?: string;
}

export interface ActiveStyle {
  bold: boolean;
  italic: boolean;
  heading: number;
  fontId: string;
}

const BLOCK_TAGS = new Set(['P', 'DIV', 'LI', 'BLOCKQUOTE']);
const HEADING_TAGS: Record<string, number> = { H1: 1, H2: 2, H3: 3 };

/** Escapes HTML special characters for safe rendering inside preview and exported documents. */
export function escapeMarkup(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

/** Parses a simplified HTML/Markdown fragment into a Nocean `RichBody` with UTF-16 offsets. */
export function htmlToRichBody(html: string): HtmlParseResult {
  const body: RichBody = { text: '', spans: [] };
  if (!html) return { body };

  // Tokenize tags and text chunks
  const tokenRe = /<\/?([a-zA-Z0-9]+)([^>]*)>|([^<]+)/g;
  type Frame = { tag: string; bold: boolean; italic: boolean; heading: number; fontId: string };
  const stack: Frame[] = [{ tag: 'ROOT', bold: false, italic: false, heading: 0, fontId: 'default' }];
  let firstBlock = true;

  let match: RegExpExecArray | null;
  while ((match = tokenRe.exec(html)) !== null) {
    const full = match[0];
    const tagName = (match[1] ?? '').toUpperCase();
    const attrs = match[2] ?? '';
    const textChunk = match[3] ?? '';

    if (textChunk) {
      const decoded = textChunk
        .replace(/&nbsp;/g, ' ')
        .replace(/&lt;/g, '<')
        .replace(/&gt;/g, '>')
        .replace(/&quot;/g, '"')
        .replace(/&amp;/g, '&');
      const top = stack[stack.length - 1];
      const start = body.text.length;
      body.text += decoded;
      const end = body.text.length;
      if (end > start) {
        if (top.heading > 0) {
          body.spans.push({ type: 'heading', start, end, value: String(top.heading) });
        }
        if (top.bold) {
          body.spans.push({ type: 'bold', start, end });
        }
        if (top.italic) {
          body.spans.push({ type: 'italic', start, end });
        }
        if (top.fontId && top.fontId !== 'default') {
          body.spans.push({ type: 'font', start, end, value: top.fontId });
        }
      }
      continue;
    }

    if (full.startsWith('</')) {
      if (stack.length > 1 && stack[stack.length - 1].tag === tagName) {
        const popped = stack.pop()!;
        if (BLOCK_TAGS.has(popped.tag)) {
          // Paragraph separator between sibling blocks
          body.text += '\n';
        }
      }
      continue;
    }

    // Self-closing or void media tags
    if (tagName === 'BR') {
      body.text += '\n';
      continue;
    }
    if (tagName === 'IMG' || tagName === 'VIDEO' || tagName === 'AUDIO') {
      const srcMatch = /(?:data-file|src)="([^"]*)"/.exec(attrs);
      const labelMatch = /alt="([^"]*)"/.exec(attrs);
      const file = srcMatch ? srcMatch[1] : '';
      const kind = tagName === 'IMG' ? 'image' : tagName === 'VIDEO' ? 'video' : 'audio';
      if (file) {
        const pos = body.text.length;
        body.text += MEDIA_CHAR;
        body.spans.push({
          type: kind,
          start: pos,
          end: pos + 1,
          value: file,
          label: labelMatch ? labelMatch[1] : file,
        });
      }
      continue;
    }

    const parent = stack[stack.length - 1];
    if ((BLOCK_TAGS.has(tagName) || HEADING_TAGS[tagName]) && !firstBlock && body.text.length > 0 && !body.text.endsWith('\n')) {
      body.text += '\n';
    }
    if (BLOCK_TAGS.has(tagName) || HEADING_TAGS[tagName]) firstBlock = false;

    let fontId = parent.fontId;
    const fontMatch = /font-family:\s*['"]?([^;'"]+)['"]?/.exec(attrs);
    if (fontMatch) {
      const fam = fontMatch[1].trim().toLowerCase();
      const matched = Object.values(noteFontById('default') ? [noteFontById('inter'), noteFontById('lora'), noteFontById('playfair'), noteFontById('dm_serif'), noteFontById('nunito'), noteFontById('oswald'), noteFontById('caveat'), noteFontById('geist_mono')] : [])
        .find((f) => f && f.cssFamily?.toLowerCase() === fam);
      if (matched) fontId = matched.id;
    }
    const dataFont = /data-font="([^"]*)"/.exec(attrs);
    if (dataFont && noteFontById(dataFont[1])) fontId = dataFont[1];

    stack.push({
      tag: tagName,
      bold: parent.bold || tagName === 'B' || tagName === 'STRONG',
      italic: parent.italic || tagName === 'I' || tagName === 'EM',
      heading: HEADING_TAGS[tagName] ?? parent.heading,
      fontId,
    });
  }

  // Collapse duplicate trailing newlines cleanly
  const cleaned = body.text.replace(/\n{3,}/g, '\n\n');
  return { body: sanitizeBody({ text: cleaned, spans: body.spans }) };
}

/** Serializes `RichBody` into semantic HTML preserving headings, bold, italic, custom font spans, and inline media. */
export function richBodyToSemanticHtml(body: RichBody): string {
  const safe = sanitizeBody(body);
  const out: string[] = [];
  let i = 0;

  const isCovered = (type: string, pos: number): boolean =>
    safe.spans.some((s) => s.type === type && s.start <= pos && s.end > pos);

  const fontAtPos = (pos: number): string => {
    const s = safe.spans.find((sp) => sp.type === 'font' && sp.start <= pos && sp.end > pos);
    return s?.value ?? 'default';
  };

  const headingAtPos = (pos: number): number => {
    const s = safe.spans.find((sp) => sp.type === 'heading' && sp.start <= pos && sp.end > pos);
    const lvl = s?.value ? Number.parseInt(s.value, 10) : 0;
    return lvl >= 1 && lvl <= 3 ? lvl : 0;
  };

  while (i < safe.text.length) {
    const ch = safe.text[i];
    if (ch === '\n') {
      out.push('<br>');
      i++;
      continue;
    }
    const media = safe.spans.find(
      (s) => (s.type === 'image' || s.type === 'video' || s.type === 'audio') && s.start <= i && s.end > i,
    );
    if (media && ch === MEDIA_CHAR) {
      const tag = media.type === 'image' ? 'img' : media.type;
      out.push(
        `<${tag} data-file="${escapeMarkup(media.value ?? '')}" alt="${escapeMarkup(media.label ?? media.value ?? '')}"></${tag}>`,
      );
      i++;
      continue;
    }

    const bold = isCovered('bold', i);
    const italic = isCovered('italic', i);
    const font = fontAtPos(i);
    const heading = headingAtPos(i);
    let j = i + 1;
    while (
      j < safe.text.length &&
      safe.text[j] !== '\n' &&
      safe.text[j] !== MEDIA_CHAR &&
      isCovered('bold', j) === bold &&
      isCovered('italic', j) === italic &&
      fontAtPos(j) === font &&
      headingAtPos(j) === heading
    ) {
      j++;
    }
    let frag = escapeMarkup(safe.text.slice(i, j));
    if (font !== 'default') {
      const def = noteFontById(font);
      if (def?.cssFamily) {
        frag = `<span data-font="${escapeMarkup(font)}" style="font-family:'${escapeMarkup(def.cssFamily)}'">${frag}</span>`;
      }
    }
    if (italic) frag = `<em>${frag}</em>`;
    if (bold) frag = `<strong>${frag}</strong>`;
    if (heading > 0) frag = `<h${heading}>${frag}</h${heading}>`;
    out.push(frag);
    i = j;
  }

  return out.join('');
}

export interface ParsedImportPayload {
  kind: 'json' | 'markdown' | 'html' | 'unknown';
  title: string;
  body: RichBody;
}

/** Parses imported `.md`, `.html`, or `.json` single-note content into a sanitized Note draft. */
export function parseImportedNoteFile(fileName: string, content: string): ParsedImportPayload {
  const lower = fileName.toLowerCase();
  if (lower.endsWith('.json')) {
    try {
      const obj = JSON.parse(content) as { title?: string; body?: { text?: string; spans?: SpanData[] } };
      return {
        kind: 'json',
        title: obj.title ?? '',
        body: sanitizeBody({
          text: obj.body?.text ?? '',
          spans: Array.isArray(obj.body?.spans) ? obj.body!.spans : [],
        }),
      };
    } catch {
      return { kind: 'json', title: '', body: { text: '', spans: [] } };
    }
  }
  if (lower.endsWith('.html') || lower.endsWith('.htm')) {
    const parsed = htmlToRichBody(content);
    return { kind: 'html', title: 'Imported HTML note', body: parsed.body };
  }
  if (lower.endsWith('.md') || lower.endsWith('.markdown') || lower.endsWith('.txt')) {
    const lines = content.split(/\r?\n/);
    let title = '';
    const textLines: string[] = [];
    const spans: SpanData[] = [];
    let cursor = 0;
    for (const rawLine of lines) {
      const hMatch = /^(#{1,3})\s+(.+)$/.exec(rawLine);
      if (hMatch) {
        const level = hMatch[1].length;
        const headingText = hMatch[2];
        if (!title && level === 1) title = headingText;
        if (cursor > 0) {
          textLines.push('\n');
          cursor += 1;
        }
        spans.push({ type: 'heading', start: cursor, end: cursor + headingText.length, value: String(level) });
        textLines.push(headingText);
        cursor += headingText.length;
      } else {
        if (cursor > 0) {
          textLines.push('\n');
          cursor += 1;
        }
        textLines.push(rawLine);
        cursor += rawLine.length;
      }
    }
    return {
      kind: 'markdown',
      title,
      body: sanitizeBody({ text: textLines.join(''), spans }),
    };
  }
  return { kind: 'unknown', title: fileName, body: { text: content, spans: [] } };
}

export function detectMediaExtensions(fileNames: string[]): Record<MediaKind, number> {
  const counts: Record<MediaKind, number> = { image: 0, video: 0, audio: 0 };
  for (const name of fileNames) {
    const ext = name.split('.').pop();
    const kind = mediaKindFromExtension(ext);
    if (kind) counts[kind]++;
  }
  return counts;
}
