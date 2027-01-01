// SPDX-License-Identifier: AGPL-3.0-only
// editorHistory.ts - Undo/Redo snapshot history stack for rich-text note editing

import { Note, RichBody, sanitizeBody } from './models';

export interface NoteSnapshot {
  title: string;
  body: RichBody;
  label: string;
  timestamp: number;
}

const MAX_HISTORY_DEPTH = 100;

export class EditorHistoryStack {
  private undoStack: NoteSnapshot[] = [];
  private redoStack: NoteSnapshot[] = [];
  private readonly maxDepth: number;

  constructor(maxDepth = MAX_HISTORY_DEPTH) {
    this.maxDepth = Math.max(1, maxDepth);
  }

  get canUndo(): boolean {
    return this.undoStack.length > 0;
  }

  get canRedo(): boolean {
    return this.redoStack.length > 0;
  }

  get undoCount(): number {
    return this.undoStack.length;
  }

  get redoCount(): number {
    return this.redoStack.length;
  }

  clear(): void {
    this.undoStack = [];
    this.redoStack = [];
  }

  push(note: Note, label = 'edit', timestamp = Date.now()): void {
    const snap: NoteSnapshot = {
      title: note.title,
      body: sanitizeBody(note.body),
      label,
      timestamp,
    };
    const top = this.undoStack[this.undoStack.length - 1];
    if (
      top &&
      top.title === snap.title &&
      top.body.text === snap.body.text &&
      JSON.stringify(top.body.spans) === JSON.stringify(snap.body.spans)
    ) {
      return;
    }
    this.undoStack.push(snap);
    if (this.undoStack.length > this.maxDepth) {
      this.undoStack.shift();
    }
    this.redoStack = [];
  }

  undo(current: Note): Note | null {
    const prev = this.undoStack.pop();
    if (!prev) return null;
    this.redoStack.push({
      title: current.title,
      body: sanitizeBody(current.body),
      label: 'redo',
      timestamp: Date.now(),
    });
    return {
      ...current,
      title: prev.title,
      body: prev.body,
      updatedAt: Date.now(),
    };
  }

  redo(current: Note): Note | null {
    const next = this.redoStack.pop();
    if (!next) return null;
    this.undoStack.push({
      title: current.title,
      body: sanitizeBody(current.body),
      label: 'undo',
      timestamp: Date.now(),
    });
    return {
      ...current,
      title: next.title,
      body: next.body,
      updatedAt: Date.now(),
    };
  }

  peekUndoLabel(): string | null {
    return this.undoStack[this.undoStack.length - 1]?.label ?? null;
  }

  peekRedoLabel(): string | null {
    return this.redoStack[this.redoStack.length - 1]?.label ?? null;
  }
}
