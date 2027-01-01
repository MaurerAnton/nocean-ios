// SPDX-License-Identifier: AGPL-3.0-only
// richTextEngine.ts - UTF-16 rich-text span engine ported from NoceanCore/RichTextEngine.swift

import {
  DEFAULT_FONT_ID,
  Note,
  RichBody,
  SpanData,
  mediaKindOfSpan,
  noteFontById,
  plainTextWithoutMedia,
  sanitizeBody,
} from './models';

export interface FormatState {
  bold: boolean;
  italic: boolean;
  heading: number;
  fontId: string;
}

export function defaultFormatState(): FormatState {
  return { bold: false, italic: false, heading: 0, fontId: DEFAULT_FONT_ID };
}

export interface ParagraphRange {
  start: number;
  end: number;
  level: number;
}

export function headingScale(level: number): number {
  if (level === 1) return 1.75;
  if (level === 2) return 1.45;
  return 1.2;
}

export function sortSpans(spans: SpanData[]): SpanData[] {
  return spans.slice().sort((a, b) => {
    if (a.start !== b.start) return a.start - b.start;
    return a.type < b.type ? -1 : a.type > b.type ? 1 : 0;
  });
}

export function normalizeBody(body: RichBody): RichBody {
  const len = body.text.length;
  const valid = body.spans.filter((span) => {
    if (span.start < 0 || span.end < span.start || span.end > len) return false;
    if (span.type === 'bold' || span.type === 'italic' || span.type === 'font') {
      return span.end > span.start;
    }
    if (span.type === 'heading') return true;
    const kind = mediaKindOfSpan(span);
    if (kind !== null) {
      return span.value !== undefined && span.end === span.start + 1;
    }
    return false;
  });
  return { text: body.text, spans: sortSpans(valid) };
}

export function hasSpanAt(
  body: RichBody,
  type: string,
  index: number,
  value?: string,
): boolean {
  if (index < 0 || index >= body.text.length) return false;
  return body.spans.some((span) => {
    if (span.type !== type) return false;
    if (value !== undefined && span.value !== value) return false;
    return span.start <= index && span.end > index;
  });
}

export function fontAt(body: RichBody, index: number): string {
  if (index < 0 || index >= body.text.length) return DEFAULT_FONT_ID;
  const span = body.spans.find((s) => s.type === 'font' && s.start <= index && s.end > index);
  return span?.value ?? DEFAULT_FONT_ID;
}

export function headingAt(body: RichBody, index: number): number {
  if (index < 0 || index >= body.text.length) return 0;
  for (const span of body.spans) {
    if (span.type === 'heading' && span.start <= index && span.end > index) {
      const lvl = Number.parseInt(span.value ?? '3', 10);
      if (lvl >= 1 && lvl <= 3) return lvl;
    }
  }
  return 0;
}

export function rangeFullyHas(
  body: RichBody,
  type: string,
  start: number,
  end: number,
): boolean {
  if (start >= end) return false;
  const ranges = body.spans
    .filter((s) => s.type === type)
    .map((s) => [s.start, s.end] as const)
    .sort((a, b) => a[0] - b[0]);
  let covered = start;
  for (const [a, b] of ranges) {
    if (a > covered) break;
    covered = Math.max(covered, b);
  }
  return covered >= end;
}

export function removeRange(
  body: RichBody,
  type: string,
  start: number,
  end: number,
  keepValue?: (span: SpanData) => SpanData,
): RichBody {
  if (start >= end) return body;
  const result: SpanData[] = [];
  for (const span of body.spans) {
    if (span.type !== type || span.end <= start || span.start >= end) {
      result.push(span);
      continue;
    }
    const mapped = keepValue ? keepValue(span) : span;
    if (span.start < start) {
      result.push({
        type: span.type,
        start: span.start,
        end: start,
        value: mapped.value,
        label: mapped.label,
      });
    }
    if (span.end > end) {
      result.push({
        type: span.type,
        start: end,
        end: span.end,
        value: mapped.value,
        label: mapped.label,
      });
    }
  }
  return { text: body.text, spans: result };
}

export function mergeAdjacent(
  body: RichBody,
  type: string,
  from: number,
  to: number,
  same: (a: SpanData, b: SpanData) => boolean,
): RichBody {
  const len = body.text.length;
  const windowStart = Math.max(0, from - 1);
  const windowEnd = Math.min(len, to + 1);
  const sorted = body.spans
    .filter((s) => s.type === type && s.end >= windowStart && s.start <= windowEnd)
    .sort((a, b) => a.start - b.start);

  const merged: SpanData[] = [];
  for (const span of sorted) {
    const last = merged[merged.length - 1];
    if (last && span.start <= last.end && same(last, span)) {
      merged[merged.length - 1] = {
        type: last.type,
        start: last.start,
        end: Math.max(last.end, span.end),
        value: last.value,
        label: last.label,
      };
    } else {
      merged.push(span);
    }
  }
  const untouched = body.spans.filter(
    (s) => !(s.type === type && s.end >= windowStart && s.start <= windowEnd),
  );
  return { text: body.text, spans: untouched.concat(merged) };
}

export function setInlineSpan(
  body: RichBody,
  type: string,
  start: number,
  end: number,
  on: boolean,
): RichBody {
  if (end <= start) return body;
  let updated = removeRange(body, type, start, end);
  if (on) updated.spans.push({ type, start, end });
  return mergeAdjacent(updated, type, start, end, () => true);
}

export function applyFontSpan(
  body: RichBody,
  start: number,
  end: number,
  fontId: string,
): RichBody {
  if (end <= start) return body;
  let updated = removeRange(body, 'font', start, end);
  if (fontId !== DEFAULT_FONT_ID) {
    updated.spans.push({ type: 'font', start, end, value: fontId });
  }
  return mergeAdjacent(updated, 'font', start, end, (a, b) => a.value === b.value);
}

export function toggleBold(body: RichBody, start: number, end: number): RichBody {
  if (end <= start) return body;
  const on = !rangeFullyHas(body, 'bold', start, end);
  return setInlineSpan(body, 'bold', start, end, on);
}

export function toggleItalic(body: RichBody, start: number, end: number): RichBody {
  if (end <= start) return body;
  const on = !rangeFullyHas(body, 'italic', start, end);
  return setInlineSpan(body, 'italic', start, end, on);
}

/** Reads heading levels for every paragraph in the body, matching upstream `readParagraphLevels`. */
export function readParagraphLevels(body: RichBody): ParagraphRange[] {
  const text = body.text;
  const len = text.length;
  const headingRanges = body.spans
    .filter((s) => s.type === 'heading')
    .map((s) => ({
      start: Math.max(0, Math.min(len, s.start)),
      end: Math.max(0, Math.min(len, s.end)),
      level: Math.max(1, Math.min(3, Number.parseInt(s.value ?? '3', 10) || 3)),
    }))
    .sort((a, b) => a.start - b.start);

  const paragraphs: ParagraphRange[] = [];
  let paraStart = 0;
  for (let i = 0; i <= len; i++) {
    if (i === len || text[i] === '\n') {
      const paraEnd = i;
      let level = 0;
      let bestSpan = 0;
      for (const hr of headingRanges) {
        const overlapStart = Math.max(paraStart, hr.start);
        const overlapEnd = Math.min(paraEnd, hr.end);
        const overlap = overlapEnd - overlapStart;
        if (overlap > bestSpan) {
          bestSpan = overlap;
          level = hr.level;
        }
      }
      paragraphs.push({ start: paraStart, end: paraEnd, level });
      paraStart = i + 1;
    }
  }
  return paragraphs;
}

/** Replaces `[start, end)` with new text, updating/nullifying intersecting spans. */
export function replaceTextRange(
  body: RichBody,
  start: number,
  end: number,
  replacement: string,
): RichBody {
  const s = Math.max(0, Math.min(body.text.length, start));
  const e = Math.max(s, Math.min(body.text.length, end));
  const delta = replacement.length - (e - s);
  const newText = body.text.slice(0, s) + replacement + body.text.slice(e);
  const newSpans: SpanData[] = [];
  for (const span of body.spans) {
    if (span.end <= s) {
      newSpans.push(span);
    } else if (span.start >= e) {
      newSpans.push({
        ...span,
        start: span.start + delta,
        end: span.end + delta,
      });
    } else if (span.start < s && span.end > e) {
      // Span completely straddles [s, e): keep as one continuous span with updated end
      newSpans.push({
        ...span,
        end: span.end + delta,
      });
    } else {
      // Span overlaps only one boundary
      const rightLen = Math.max(0, span.end - e);
      if (span.start < s && span.type !== 'heading') {
        newSpans.push({ ...span, end: s });
      }
      if (rightLen > 0 && delta >= 0) {
        newSpans.push({
          ...span,
          start: s + replacement.length,
          end: span.end + delta,
        });
      }
      if (span.type === 'heading' && rightLen > 0 && delta >= 0) {
        newSpans.push({
          ...span,
          start: span.start <= s ? span.start : s,
          end: Math.max(s + replacement.length, span.end + delta),
        });
      }
    }
  }
  return sanitizeBody({ text: newText, spans: newSpans });
}

/** Inserts an inline media span at `[pos, pos)`. */
export function insertMediaSpan(
  body: RichBody,
  pos: number,
  kind: string,
  fileName: string,
  label?: string,
): RichBody {
  const p = Math.max(0, Math.min(body.text.length, pos));
  const updated = replaceTextRange(body, p, p, '\uFFFC');
  const mediaSpan: SpanData = {
    type: kind,
    start: p,
    end: p + 1,
    value: fileName,
    label: label ?? fileName,
  };
  return normalizeBody({
    text: updated.text,
    spans: [...updated.spans, mediaSpan],
  });
}

/** Removes an inline media span covering `index`. */
export function removeMediaSpanAt(body: RichBody, index: number): RichBody {
  const span = body.spans.find(
    (s) => mediaKindOfSpan(s) !== null && s.start <= index && s.end > index,
  );
  if (!span) return body;
  return replaceTextRange(body, index, index + 1, '');
}

/** Applies heading level (0..3) to the paragraph(s) overlapping `[start, end)`. */
export function applyHeadingLevel(
  body: RichBody,
  start: number,
  end: number,
  level: number,
): RichBody {
  const clamped = Math.max(0, Math.min(3, level));
  let updated = removeRange(body, 'heading', start, Math.max(start, end));
  // Clear any overlapping heading spans touching range edges
  const paras = readParagraphLevels(updated).filter(
    (p) => p.end >= start && p.start <= Math.max(start, end),
  );
  const spans = updated.spans.filter((s) => {
    if (s.type !== 'heading') return true;
    return !paras.some((p) => s.start < p.end && s.end > p.start);
  });
  updated = { text: updated.text, spans };
  if (clamped > 0) {
    for (const p of paras) {
      if (p.end > p.start) {
        updated.spans.push({
          type: 'heading',
          start: p.start,
          end: p.end,
          value: String(clamped),
        });
      }
    }
  }
  return normalizeBody(updated);
}

export function formatStateAt(body: RichBody, start: number, end: number): FormatState {
  const pos = Math.max(0, Math.min(body.text.length, start));
  const clampedEnd = Math.max(pos, Math.min(body.text.length, end));
  const hasRange = clampedEnd > pos;
  const bold = hasRange
    ? rangeFullyHas(body, 'bold', pos, clampedEnd)
    : hasSpanAt(body, 'bold', pos);
  const italic = hasRange
    ? rangeFullyHas(body, 'italic', pos, clampedEnd)
    : hasSpanAt(body, 'italic', pos);
  const heading = headingAt(body, pos);
  const fontId = fontAt(body, pos);
  return { bold, italic, heading, fontId };
}

export function bodyPlainPreview(body: RichBody): string {
  return plainTextWithoutMedia(body.text);
}

export function appendParagraph(body: RichBody): RichBody {
  const sep = body.text.length === 0 || body.text.endsWith('\n') ? '' : '\n';
  return replaceTextRange(body, body.text.length, body.text.length, sep + '\n');
}

export function noteMediaFileSet(note: Note): Set<string> {
  const out = new Set<string>();
  for (const span of note.body.spans) {
    if (mediaKindOfSpan(span) !== null && span.value) out.add(span.value);
  }
  return out;
}

export function fontExists(id: string): boolean {
  return Boolean(noteFontById(id));
}
