// SPDX-License-Identifier: AGPL-3.0-only
// app.ts - Complete frosted-glass Nocean PWA UI

import '../styles.css';
import {
  Note,
  NOTE_FONTS,
  computeNoteStats,
  mediaKindOfSpan,
  noteFontCSSFamily,
  noteFontDisplayLabel,
  plainTextWithoutMedia,
} from '../core/models';
import { NoteAppState } from '../core/noteViewModel';
import {
  searchModeBadge,
  searchModeHint,
  searchModeLabel,
} from '../core/noteSearch';
import {
  CardDate,
  NoteOrder,
  TEXT_SIZE_MAX,
  TEXT_SIZE_MIN,
  TITLE_LINES_MAX,
  TITLE_LINES_MIN,
  PREVIEW_LINES_MAX,
  PREVIEW_LINES_MIN,
  cardDateLabel,
  noteOrderLabel,
} from '../core/noteSettings';
import {
  AppTheme,
  ThemeMode,
  appThemeLabel,
  paletteFor,
  themeModeLabel,
} from '../core/theme';
import { noteToHtml, noteToMarkdown } from '../core/markdownExport';
import { EditorHistoryStack } from '../core/editorHistory';
import { MediaRendererCache } from '../core/mediaRenderer';

function el<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  attrs: Record<string, string> = {},
  text?: string,
): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (k === 'class') node.className = v;
    else node.setAttribute(k, v);
  }
  if (text !== undefined) node.textContent = text;
  return node;
}

function applyTheme(state: NoteAppState): void {
  const systemDark =
    typeof window !== 'undefined' &&
    window.matchMedia &&
    window.matchMedia('(prefers-color-scheme: dark)').matches;
  const dark = state.themeStore.resolveDark(systemDark);
  const p = paletteFor(state.themeStore.theme, dark);
  const root = document.documentElement;
  root.setAttribute('data-theme', p.dark ? 'dark' : 'light');
  root.style.setProperty('--bg', p.background);
  root.style.setProperty('--surface', p.surface);
  root.style.setProperty('--surface-high', p.surfaceContainerHigh);
  root.style.setProperty('--primary', p.primary);
  root.style.setProperty('--on-primary', p.onPrimary);
  root.style.setProperty('--secondary', p.secondary);
  root.style.setProperty('--tertiary', p.tertiary);
  root.style.setProperty('--text', p.onSurface);
  root.style.setProperty('--muted', p.onSurfaceVariant);
  root.style.setProperty('--outline', p.outline);
  root.style.setProperty('--error', p.error);
}

let toastTimeout: number | undefined;
function showToast(msg: string): void {
  document.querySelector('.toast')?.remove();
  const t = el('div', { class: 'toast', role: 'status' }, msg);
  document.body.appendChild(t);
  if (toastTimeout !== undefined) window.clearTimeout(toastTimeout);
  toastTimeout = window.setTimeout(() => t.remove(), 2200);
}

function openModal(
  title: string,
  closeLabel: string,
  buildBody: (body: HTMLElement, close: () => void) => void,
): void {
  const backdrop = el('div', { class: 'modal-backdrop', role: 'dialog', 'aria-modal': 'true' });
  const card = el('div', { class: 'modal-card' });
  const header = el('div', { class: 'modal-header' });
  header.appendChild(el('h2', {}, title));
  const closeBtn = el('button', { class: 'btn', 'data-testid': 'modal-close' }, closeLabel);
  const close = (): void => backdrop.remove();
  closeBtn.addEventListener('click', close);
  header.appendChild(closeBtn);
  const body = el('div', { class: 'modal-body' });
  buildBody(body, close);
  card.append(header, body);
  backdrop.appendChild(card);
  backdrop.addEventListener('click', (e) => {
    if (e.target === backdrop) close();
  });
  document.body.appendChild(backdrop);
}

function createApp(root: HTMLElement): void {
  // Aurora glass backdrop
  const aurora = el('div', { class: 'aurora', 'aria-hidden': 'true' });
  aurora.append(el('span'), el('span'), el('span'));
  document.body.prepend(aurora);

  const state = new NoteAppState(window.localStorage);
  let mediaPreviewUrls = new Map<string, string>();

  const revokePreviews = (): void => {
    for (const url of mediaPreviewUrls.values()) URL.revokeObjectURL(url);
    mediaPreviewUrls = new Map();
  };

  const getMediaUrl = (fileName: string): string | null => {
    const cached = mediaPreviewUrls.get(fileName);
    if (cached) return cached;
    const bytes = state.repo.readMediaData(fileName);
    if (!bytes) return null;
    const buf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    const url = URL.createObjectURL(new Blob([buf]));
    mediaPreviewUrls.set(fileName, url);
    return url;
  };

  const goBackToList = (): void => {
    revokePreviews();
    state.activeNoteId = null;
    render();
  };

  const render = (): void => {
    applyTheme(state);
    root.innerHTML = '';

    if (state.activeNoteId) {
      const note = state.repo.get(state.activeNoteId);
      if (note && note.deletedAt === undefined) {
        renderEditor(root, state, note, goBackToList, render, getMediaUrl);
        return;
      }
      state.activeNoteId = null;
    }

    // Top bar
    const topBar = el('header', { class: 'top-bar' });
    topBar.appendChild(el('div', { class: 'brand' }, 'Nocean'));
    const actions = el('div', { class: 'top-actions' });

    const newBtn = el('button', { class: 'btn primary', 'data-testid': 'btn-new-note' }, '+ New');
    newBtn.addEventListener('click', () => {
      const created = state.createNote();
      state.activeNoteId = created.id;
      render();
    });
    actions.appendChild(newBtn);

    const trashBtn = el(
      'button',
      { class: `btn${state.inTrash ? ' active' : ''}`, 'data-testid': 'btn-trash-toggle' },
      state.inTrash ? 'Notes' : 'Trash',
    );
    trashBtn.addEventListener('click', () => {
      state.setInTrash(!state.inTrash);
      render();
    });
    actions.appendChild(trashBtn);

    const settingsBtn = el('button', { class: 'btn', 'data-testid': 'btn-settings' }, 'Settings');
    settingsBtn.addEventListener('click', () => openSettingsModal(state, render));
    actions.appendChild(settingsBtn);

    topBar.appendChild(actions);
    root.appendChild(topBar);

    // Search bar (hidden in trash)
    if (!state.inTrash) {
      const searchBar = el('div', { class: 'glass search-bar' });
      const modeBtn = el(
        'button',
        {
          class: 'btn',
          'data-testid': 'btn-search-mode',
          title: `Search mode: ${searchModeLabel(state.searchModeStore.mode)}`,
        },
        searchModeBadge(state.searchModeStore.mode),
      );
      modeBtn.addEventListener('click', () => {
        state.cycleSearchMode();
        render();
      });
      const input = el('input', {
        type: 'search',
        placeholder: searchModeHint(state.searchModeStore.mode),
        value: state.query,
        'data-testid': 'search-input',
        'aria-label': 'Search notes',
      }) as HTMLInputElement;
      input.value = state.query;
      input.addEventListener('input', () => {
        state.setQuery(input.value);
        renderList();
      });
      searchBar.append(modeBtn, input);
      root.appendChild(searchBar);
    }

    const listHost = el('main', { 'data-testid': 'notes-host' });
    root.appendChild(listHost);

    const renderList = (): void => {
      listHost.innerHTML = '';
      const result = state.searchResult();
      if (result.error) {
        listHost.appendChild(
          el('div', { class: 'glass', style: 'padding:10px;color:var(--error);', 'data-testid': 'search-error' }, result.error),
        );
      }
      if (result.notes.length === 0) {
        listHost.appendChild(
          el(
            'div',
            { class: 'glass', style: 'padding:28px;text-align:center;color:var(--muted);', 'data-testid': 'empty-state' },
            state.inTrash
              ? 'Trash is empty'
              : state.query.trim()
                ? 'No matching notes'
                : 'No notes yet. Tap + New to write your first offline note.',
          ),
        );
        return;
      }

      const container = el('div', {
        class: state.settings.list ? 'notes-list' : 'notes-grid',
        'data-testid': 'notes-container',
      });
      for (const note of result.notes) {
        const card = el('article', { class: 'glass note-card', 'data-testid': `note-card-${note.id}` });
        const head = el('div', { class: 'note-card-head' });
        const titleText = note.title.trim() || 'Untitled';
        const titleEl = el(
          'div',
          {
            class: 'note-title',
            style: `-webkit-line-clamp:${state.settings.titleLines};`,
          },
          (note.pinned ? '📌 ' : '') + titleText,
        );
        head.append(titleEl, el('span', { class: 'note-date' }, state.formatCardDateFor(note)));
        const previewText = state.previewOf(note);
        const previewEl = el(
          'div',
          {
            class: 'note-preview',
            style: `-webkit-line-clamp:${state.settings.previewLines};font-size:${Math.max(12, state.settings.textSize - 2)}px;`,
          },
          previewText || '(Empty note)',
        );
        card.append(head, previewEl);

        const cardActions = el('div', { class: 'note-card-actions' });
        if (state.inTrash) {
          const restoreBtn = el(
            'button',
            { class: 'btn', 'data-testid': `restore-${note.id}` },
            'Restore',
          );
          restoreBtn.addEventListener('click', (e) => {
            e.stopPropagation();
            state.restore(note.id);
            showToast('Note restored');
            render();
          });
          const delBtn = el(
            'button',
            { class: 'btn danger', 'data-testid': `delete-forever-${note.id}` },
            'Delete forever',
          );
          delBtn.addEventListener('click', (e) => {
            e.stopPropagation();
            state.deleteForever(note.id);
            showToast('Note permanently deleted');
            render();
          });
          cardActions.append(restoreBtn, delBtn);
        } else {
          const pinBtn = el(
            'button',
            { class: 'btn', 'data-testid': `pin-${note.id}` },
            note.pinned ? 'Unpin' : 'Pin',
          );
          pinBtn.addEventListener('click', (e) => {
            e.stopPropagation();
            state.setPinned(note.id, !note.pinned);
            render();
          });
          const trashBtn2 = el(
            'button',
            { class: 'btn danger', 'data-testid': `trash-${note.id}` },
            'Move to Trash',
          );
          trashBtn2.addEventListener('click', (e) => {
            e.stopPropagation();
            state.moveToTrash(note.id);
            showToast('Moved to Trash');
            render();
          });
          const infoBtn = el(
            'button',
            { class: 'btn', 'data-testid': `info-${note.id}` },
            'Info',
          );
          infoBtn.addEventListener('click', (e) => {
            e.stopPropagation();
            openInfoModal(note);
          });
          cardActions.append(pinBtn, infoBtn, trashBtn2);
        }
        card.appendChild(cardActions);

        card.addEventListener('click', () => {
          if (!state.inTrash) {
            state.activeNoteId = note.id;
            render();
          }
        });
        container.appendChild(card);
      }
      listHost.appendChild(container);
    };

    renderList();
  };

  const openInfoModal = (note: Note): void => {
    const stats = computeNoteStats(note);
    openModal('Note Info', 'Close', (body) => {
      body.appendChild(el('strong', {}, note.title.trim() || 'Untitled'));
      const rows: [string, string][] = [
        ['Words', String(stats.words)],
        ['Characters', String(stats.characters)],
        ['Characters (no spaces)', String(stats.charactersNoSpaces)],
        ['Paragraphs', String(stats.paragraphs)],
        ['Lines', String(stats.lines)],
        ['Headings', String(stats.headings)],
        ['Media items', String(stats.mediaItems)],
        ['Reading time', `${stats.readingMinutes} min`],
        ['Created', new Date(note.createdAt).toISOString()],
        ['Edited', new Date(note.updatedAt).toISOString()],
        ['Pinned', note.pinned ? 'Yes' : 'No'],
      ];
      for (const [k, v] of rows) {
        const row = el('div', { class: 'setting-row' });
        row.append(el('span', { style: 'color:var(--muted)' }, k), el('span', {}, v));
        body.appendChild(row);
      }
    });
  };

  render();
}

function renderEditor(
  root: HTMLElement,
  state: NoteAppState,
  initialNote: Note,
  goBack: () => void,
  renderParent: () => void,
  getMediaUrl: (name: string) => string | null,
): void {
  const topBar = el('header', { class: 'top-bar' });
  const backBtn = el('button', { class: 'btn', 'data-testid': 'btn-back-list' }, '← Notes');
  backBtn.addEventListener('click', goBack);

  const infoBtn = el('button', { class: 'btn', 'data-testid': 'btn-editor-info' }, 'Info');
  infoBtn.addEventListener('click', () => {
    const curr = state.repo.get(initialNote.id);
    if (!curr) return;
    const stats = computeNoteStats(curr);
    openModal('Note Info', 'Close', (body) => {
      body.appendChild(el('strong', {}, curr.title.trim() || 'Untitled'));
      for (const [k, v] of [
        ['Words', String(stats.words)],
        ['Characters', String(stats.characters)],
        ['Paragraphs', String(stats.paragraphs)],
        ['Headings', String(stats.headings)],
        ['Media items', String(stats.mediaItems)],
      ] as [string, string][]) {
        const row = el('div', { class: 'setting-row' });
        row.append(el('span', { style: 'color:var(--muted)' }, k), el('span', {}, v));
        body.appendChild(row);
      }
    });
  });
  const pinBtn = el('button', { class: 'btn', 'data-testid': 'btn-editor-pin' }, initialNote.pinned ? '📌 Pinned' : 'Pin');
  pinBtn.addEventListener('click', () => {
    const curr = state.repo.get(initialNote.id);
    if (!curr) return;
    state.setPinned(initialNote.id, !curr.pinned);
    pinBtn.textContent = !curr.pinned ? '📌 Pinned' : 'Pin';
    showToast(!curr.pinned ? 'Pinned' : 'Unpinned');
  });
  const saveBtn = el('button', { class: 'btn primary', 'data-testid': 'btn-save-note' }, 'Done');
  const history = new EditorHistoryStack();
  const mediaCache = new MediaRendererCache(state.repo);
  saveBtn.addEventListener('click', () => {
    state.updateNoteContent(initialNote.id, titleInput.value, initialNote.body);
    goBack();
  });

  const exportMdBtn = el('button', { class: 'btn', 'data-testid': 'btn-export-md' }, 'MD');
  exportMdBtn.addEventListener('click', () => {
    const curr = state.repo.get(initialNote.id) ?? initialNote;
    const md = noteToMarkdown(curr, { includeFrontMatter: true });
    const blob = new Blob([md], { type: 'text/markdown' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `${(curr.title.trim() || 'note').replace(/[^a-z0-9_-]/gi, '_')}.md`;
    document.body.appendChild(a);
    a.click();
    a.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
    showToast('Exported Markdown');
  });

  const previewHtmlBtn = el('button', { class: 'btn', 'data-testid': 'btn-preview-html' }, 'Preview');
  previewHtmlBtn.addEventListener('click', () => {
    const curr = state.repo.get(initialNote.id) ?? initialNote;
    const html = noteToHtml(curr, state.settings.textSize);
    openModal('Markdown / HTML Preview', 'Close', (body) => {
      const frame = el('div', { 'data-testid': 'html-preview-host' });
      frame.innerHTML = html;
      body.appendChild(frame);
    });
  });

  topBar.append(backBtn, infoBtn, pinBtn, exportMdBtn, previewHtmlBtn, saveBtn);
  root.appendChild(topBar);

  const editorCard = el('section', { class: 'glass editor-card' });

  // Formatting toolbar
  const toolbar = el('div', { class: 'toolbar' });
  let selectionStart = 0;
  let selectionEnd = 0;

  const refreshSelection = (): void => {
    selectionStart = textArea.selectionStart ?? 0;
    selectionEnd = textArea.selectionEnd ?? selectionStart;
  };

  const pushUndo = (label: string): void => {
    const curr = state.repo.get(initialNote.id);
    if (curr) history.push(curr, label);
  };
  const undoBtn = el('button', { class: 'btn', 'data-testid': 'btn-undo' }, '↶ Undo');
  undoBtn.addEventListener('click', () => {
    const curr = state.repo.get(initialNote.id);
    if (!curr) return;
    const prev = history.undo(curr);
    if (!prev) {
      showToast('Nothing to undo');
      return;
    }
    state.repo.save(prev);
    state.refreshFromRepo();
    initialNote = prev;
    titleInput.value = prev.title;
    textArea.value = prev.body.text;
    refreshMediaPreview();
    updateStatus();
  });
  const redoBtn = el('button', { class: 'btn', 'data-testid': 'btn-redo' }, '↷ Redo');
  redoBtn.addEventListener('click', () => {
    const curr = state.repo.get(initialNote.id);
    if (!curr) return;
    const next = history.redo(curr);
    if (!next) {
      showToast('Nothing to redo');
      return;
    }
    state.repo.save(next);
    state.refreshFromRepo();
    initialNote = next;
    titleInput.value = next.title;
    textArea.value = next.body.text;
    refreshMediaPreview();
    updateStatus();
  });
  toolbar.appendChild(undoBtn);
  toolbar.appendChild(redoBtn);

  const mkFmtBtn = (label: string, id: string, fn: () => void): void => {
    const b = el('button', { class: 'btn', 'data-testid': id }, label);
    b.addEventListener('mousedown', (e) => e.preventDefault());
    b.addEventListener('click', () => {
      refreshSelection();
      pushUndo(id);
      const note = state.repo.get(initialNote.id);
      if (!note) return;
      // Ensure textarea text is synced first
      if (textArea.value !== note.body.text) {
        state.updateNoteContent(initialNote.id, titleInput.value, {
          text: textArea.value,
          spans: note.body.spans,
        });
      }
      fn();
      const updated = state.repo.get(initialNote.id);
      if (updated) {
        initialNote = updated;
        textArea.value = updated.body.text;
        refreshMediaPreview();
        updateStatus();
      }
    });
    toolbar.appendChild(b);
  };

  mkFmtBtn('B', 'fmt-bold', () => {
    const end = selectionEnd > selectionStart ? selectionEnd : selectionStart + 1;
    state.toggleBoldAt(initialNote.id, selectionStart, Math.min(textArea.value.length, end));
  });
  mkFmtBtn('I', 'fmt-italic', () => {
    const end = selectionEnd > selectionStart ? selectionEnd : selectionStart + 1;
    state.toggleItalicAt(initialNote.id, selectionStart, Math.min(textArea.value.length, end));
  });

  const headingSel = el('select', { 'data-testid': 'fmt-heading', 'aria-label': 'Heading level' }) as HTMLSelectElement;
  for (const [v, l] of [
    ['0', 'Body'],
    ['1', 'H1'],
    ['2', 'H2'],
    ['3', 'H3'],
  ]) {
    headingSel.appendChild(el('option', { value: v }, l) as HTMLOptionElement);
  }
  headingSel.addEventListener('change', () => {
    refreshSelection();
    const end = selectionEnd > selectionStart ? selectionEnd : selectionStart + 1;
    state.setHeadingAt(initialNote.id, selectionStart, Math.min(textArea.value.length, end), Number(headingSel.value));
    const updated = state.repo.get(initialNote.id);
    if (updated) initialNote = updated;
  });
  toolbar.appendChild(headingSel);

  const fontSel = el('select', { 'data-testid': 'fmt-font', 'aria-label': 'Font' }) as HTMLSelectElement;
  for (const f of NOTE_FONTS) {
    fontSel.appendChild(el('option', { value: f.id }, f.label) as HTMLOptionElement);
  }
  fontSel.addEventListener('change', () => {
    refreshSelection();
    const end = selectionEnd > selectionStart ? selectionEnd : selectionStart + 1;
    state.setFontAt(initialNote.id, selectionStart, Math.min(textArea.value.length, end), fontSel.value);
    const updated = state.repo.get(initialNote.id);
    if (updated) initialNote = updated;
    updateStatus();
  });
  toolbar.appendChild(fontSel);

  // Media picker
  const mediaInput = el('input', {
    type: 'file',
    accept: 'image/*,video/*,audio/*',
    style: 'display:none;',
    'data-testid': 'media-file-input',
  }) as HTMLInputElement;
  mediaInput.addEventListener('change', () => {
    const file = mediaInput.files?.[0];
    if (!file) return;
    void file.arrayBuffer().then((buf) => {
      const imported = state.repo.importMediaTracked(new Uint8Array(buf), file.name, file.type);
      if (!imported) {
        showToast('Unsupported media type');
        return;
      }
      refreshSelection();
      state.insertMediaAt(initialNote.id, selectionStart, imported.kind, imported.fileName, imported.displayName);
      mediaCache.clear();
      const updated = state.repo.get(initialNote.id);
      if (updated) {
        initialNote = updated;
        textArea.value = updated.body.text;
        refreshMediaPreview();
        updateStatus();
      }
      showToast(`Inserted ${imported.displayName}`);
    });
    mediaInput.value = '';
  });
  const mediaBtn = el('button', { class: 'btn', 'data-testid': 'btn-insert-media' }, '+ Media');
  mediaBtn.addEventListener('click', () => mediaInput.click());
  toolbar.appendChild(mediaBtn);
  toolbar.appendChild(mediaInput);

  const titleInput = el('input', {
    type: 'text',
    class: 'editor-title',
    placeholder: 'Title',
    value: initialNote.title,
    'data-testid': 'editor-title',
  }) as HTMLInputElement;
  titleInput.value = initialNote.title;
  titleInput.addEventListener('input', () => {
    state.updateNoteContent(initialNote.id, titleInput.value, initialNote.body);
    const updated = state.repo.get(initialNote.id);
    if (updated) initialNote = updated;
  });

  const textArea = el('textarea', {
    class: 'editor-body',
    placeholder: 'Start writing...',
    'data-testid': 'editor-body',
  }) as HTMLTextAreaElement;
  textArea.value = initialNote.body.text;
  textArea.style.fontFamily = noteFontCSSFamily(state.currentFormatState(initialNote.id, 0, 0).fontId);

  const mediaHost = el('div', { 'data-testid': 'editor-media-preview' });
  const statusBar = el('div', { class: 'editor-status', 'data-testid': 'editor-status' });

  const updateStatus = (): void => {
    const curr = state.repo.get(initialNote.id);
    if (!curr) return;
    const stats = computeNoteStats(curr);
    const fmt = state.currentFormatState(initialNote.id, textArea.selectionStart ?? 0, textArea.selectionEnd ?? 0);
    statusBar.textContent = `${stats.words} words · ${stats.characters} chars · HTML/Media: ${stats.mediaItems} · Font: ${noteFontDisplayLabel(fmt.fontId)}`;
    textArea.style.fontFamily = noteFontCSSFamily(fmt.fontId);
  };

  const refreshMediaPreview = (): void => {
    mediaHost.innerHTML = '';
    const curr = state.repo.get(initialNote.id);
    if (!curr) return;
    for (const span of curr.body.spans) {
      const kind = mediaKindOfSpan(span);
      if (!kind || !span.value) continue;
      const url = getMediaUrl(span.value);
      if (!url) continue;
      const wrap = el('div', { class: 'glass', style: 'padding:6px;' });
      if (kind === 'image') {
        const img = el('img', { src: url, alt: span.label ?? span.value, style: 'max-width:100%;border-radius:10px;' });
        wrap.appendChild(img);
      } else if (kind === 'video') {
        const vid = el('video', { src: url, controls: 'true', style: 'max-width:100%;border-radius:10px;' });
        wrap.appendChild(vid);
      } else {
        const aud = el('audio', { src: url, controls: 'true', style: 'width:100%;' });
        wrap.appendChild(aud);
      }
      mediaHost.appendChild(wrap);
    }
  };

  textArea.addEventListener('input', () => {
    refreshSelection();
    state.updateNoteContent(initialNote.id, titleInput.value, {
      text: textArea.value,
      spans: initialNote.body.spans,
    });
    const updated = state.repo.get(initialNote.id);
    if (updated) initialNote = updated;
    updateStatus();
  });
  textArea.addEventListener('keyup', updateStatus);
  textArea.addEventListener('click', updateStatus);

  // Delete inline media markers via dedicated button
  const delMediaBtn = el('button', { class: 'btn', 'data-testid': 'btn-remove-media' }, 'Remove Media at Cursor');
  delMediaBtn.addEventListener('click', () => {
    refreshSelection();
    const curr = state.repo.get(initialNote.id);
    if (!curr) return;
    for (const s of curr.body.spans) {
      if (mediaKindOfSpan(s) && s.start <= selectionStart && s.end > selectionStart) {
        state.removeMediaAt(initialNote.id, selectionStart);
        const updated = state.repo.get(initialNote.id);
        if (updated) {
          initialNote = updated;
          textArea.value = updated.body.text;
          refreshMediaPreview();
          updateStatus();
        }
        return;
      }
    }
  });
  toolbar.appendChild(delMediaBtn);

  editorCard.append(toolbar, titleInput, textArea, mediaHost, statusBar);
  root.appendChild(editorCard);
  refreshMediaPreview();
  updateStatus();

  // Save on unmount/back
  void renderParent;
  void plainTextWithoutMedia(initialNote.body.text);
}

function openSettingsModal(state: NoteAppState, render: () => void): void {
  const backupBytesRes = { lastFile: '' };
  openModal('Settings', 'Done', (body) => {
    const addRow = (label: string, control: HTMLElement): void => {
      const row = el('label', { class: 'setting-row' });
      row.append(el('span', {}, label), control);
      body.appendChild(row);
    };

    // Theme
    const themeSel = el('select', { 'data-testid': 'setting-theme' }) as HTMLSelectElement;
    for (const t of Object.values(AppTheme)) {
      const o = el('option', { value: t }, appThemeLabel(t)) as HTMLOptionElement;
      if (t === state.themeStore.theme) o.selected = true;
      themeSel.appendChild(o);
    }
    themeSel.addEventListener('change', () => {
      state.setTheme(themeSel.value as AppTheme);
      render();
    });
    addRow('Theme', themeSel);

    // Mode
    const modeSel = el('select', { 'data-testid': 'setting-theme-mode' }) as HTMLSelectElement;
    for (const m of Object.values(ThemeMode)) {
      const o = el('option', { value: m }, themeModeLabel(m)) as HTMLOptionElement;
      if (m === state.themeStore.mode) o.selected = true;
      modeSel.appendChild(o);
    }
    modeSel.addEventListener('change', () => {
      state.setThemeMode(modeSel.value as ThemeMode);
      render();
    });
    addRow('Mode', modeSel);

    // Layout grid/list
    const listSel = el('select', { 'data-testid': 'setting-layout' }) as HTMLSelectElement;
    for (const [v, l] of [
      ['false', 'Grid'],
      ['true', 'List'],
    ]) {
      const o = el('option', { value: v }, l) as HTMLOptionElement;
      if (String(state.settings.list) === v) o.selected = true;
      listSel.appendChild(o);
    }
    listSel.addEventListener('change', () => {
      state.updateSettings((s) => {
        s.list = listSel.value === 'true';
      });
      render();
    });
    addRow('Layout', listSel);

    // Sort order
    const orderSel = el('select', { 'data-testid': 'setting-order' }) as HTMLSelectElement;
    for (const ord of Object.values(NoteOrder)) {
      const o = el('option', { value: ord }, noteOrderLabel(ord)) as HTMLOptionElement;
      if (ord === state.settings.order) o.selected = true;
      orderSel.appendChild(o);
    }
    orderSel.addEventListener('change', () => {
      state.updateSettings((s) => {
        s.order = orderSel.value as NoteOrder;
      });
      render();
    });
    addRow('Sort order', orderSel);

    // Date format
    const dateSel = el('select', { 'data-testid': 'setting-date' }) as HTMLSelectElement;
    for (const d of Object.values(CardDate)) {
      const o = el('option', { value: d }, cardDateLabel(d)) as HTMLOptionElement;
      if (d === state.settings.date) o.selected = true;
      dateSel.appendChild(o);
    }
    dateSel.addEventListener('change', () => {
      state.updateSettings((s) => {
        s.date = dateSel.value as CardDate;
      });
      render();
    });
    addRow('Card date', dateSel);

    // Text size
    const tsInput = el('input', {
      type: 'number',
      min: String(TEXT_SIZE_MIN),
      max: String(TEXT_SIZE_MAX),
      value: String(state.settings.textSize),
      'data-testid': 'setting-text-size',
    }) as HTMLInputElement;
    tsInput.addEventListener('change', () => {
      state.updateSettings((s) => {
        s.textSize = Number(tsInput.value);
      });
      render();
    });
    addRow('Text size', tsInput);

    // Title lines
    const tlInput = el('input', {
      type: 'number',
      min: String(TITLE_LINES_MIN),
      max: String(TITLE_LINES_MAX),
      value: String(state.settings.titleLines),
    }) as HTMLInputElement;
    tlInput.addEventListener('change', () => {
      state.updateSettings((s) => {
        s.titleLines = Number(tlInput.value);
      });
      render();
    });
    addRow('Title lines', tlInput);

    // Preview lines
    const plInput = el('input', {
      type: 'number',
      min: String(PREVIEW_LINES_MIN),
      max: String(PREVIEW_LINES_MAX),
      value: String(state.settings.previewLines),
    }) as HTMLInputElement;
    plInput.addEventListener('change', () => {
      state.updateSettings((s) => {
        s.previewLines = Number(plInput.value);
      });
      render();
    });
    addRow('Preview lines', plInput);

    // Export ZIP backup
    const exportRow = el('div', { class: 'setting-row' });
    exportRow.appendChild(el('span', {}, 'Backup & Restore (ZIP)'));
    const exportBtn = el('button', { class: 'btn', 'data-testid': 'btn-export-backup' }, 'Export ZIP');
    exportBtn.addEventListener('click', () => {
      const res = state.backupManager.exportBackup();
      const buf = res.data.buffer.slice(res.data.byteOffset, res.data.byteOffset + res.data.byteLength) as ArrayBuffer;
      const blob = new Blob([buf], { type: 'application/zip' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = res.fileName;
      void backupBytesRes;
      document.body.appendChild(a);
      a.click();
      a.remove();
      window.setTimeout(() => URL.revokeObjectURL(url), 1000);
      showToast(`Exported ${res.count} notes`);
    });
    exportRow.appendChild(exportBtn);
    body.appendChild(exportRow);

    const importInput = el('input', {
      type: 'file',
      accept: '.zip,application/zip',
      'data-testid': 'btn-import-backup',
    }) as HTMLInputElement;
    importInput.addEventListener('change', () => {
      const file = importInput.files?.[0];
      if (!file) return;
      void file.arrayBuffer().then((buf) => {
        try {
          const res = state.repo.importBackup(new Uint8Array(buf));
          showToast(`Imported ${res.notesImported} notes, ${res.mediaImported} media`);
          render();
        } catch (err) {
          showToast(err instanceof Error ? err.message : 'Import failed');
        }
      });
    });
    body.appendChild(importInput);
  });
}

const mount = document.getElementById('app');
if (mount) createApp(mount);

if ('serviceWorker' in navigator) {
  window.addEventListener('load', () => {
    void navigator.serviceWorker.register('./sw.js').catch(() => {});
  });
}
