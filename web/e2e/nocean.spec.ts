// SPDX-License-Identifier: AGPL-3.0-only
import { expect, test } from '@playwright/test';

test('creates, formats, searches, pins, trashes, restores, switches themes, and persists notes', async ({ page }) => {
  await page.goto('/');
  await expect(page.getByTestId('btn-new-note')).toBeVisible();

  // Create note 1
  await page.getByTestId('btn-new-note').click();
  await page.getByTestId('editor-title').fill('Harbor journal');
  await page.getByTestId('editor-body').fill('Evening at the pier');
  // Bold first word
  await page.getByTestId('editor-body').evaluate((el: HTMLTextAreaElement) => {
    el.focus();
    el.setSelectionRange(0, 7);
  });
  await page.getByTestId('fmt-bold').click();
  await page.getByTestId('btn-save-note').click();

  // Create note 2
  await page.getByTestId('btn-new-note').click();
  await page.getByTestId('editor-title').fill('Shopping list');
  await page.getByTestId('editor-body').fill('apples bananas');
  await page.getByTestId('btn-save-note').click();

  // Both notes visible
  await expect(page.getByTestId('notes-container')).toContainText('Harbor journal');
  await expect(page.getByTestId('notes-container')).toContainText('Shopping list');

  // Pin first card
  const firstNote = page.locator('[data-testid^="note-card-"]').filter({ hasText: 'Harbor journal' });
  await firstNote.locator('[data-testid^="pin-"]').click();
  await expect(firstNote).toContainText('📌');

  // Search plain -> matches Harbor journal
  await page.getByTestId('search-input').fill('pier');
  await expect(page.getByTestId('notes-container')).toContainText('Harbor journal');
  await expect(page.getByTestId('notes-container')).not.toContainText('Shopping list');

  // Cycle to Fuzzy mode and Regex mode
  await page.getByTestId('btn-search-mode').click(); // ~
  await expect(page.getByTestId('btn-search-mode')).toHaveText('~');
  await page.getByTestId('search-input').fill('hbj');
  await expect(page.getByTestId('notes-container')).toContainText('Harbor journal');

  await page.getByTestId('btn-search-mode').click(); // .*
  await expect(page.getByTestId('btn-search-mode')).toHaveText('.*');
  await page.getByTestId('search-input').fill('(Shopping|Harbor)');
  await expect(page.getByTestId('notes-container')).toContainText('Shopping list');
  await page.getByTestId('search-input').fill('');

  // Move Shopping list to Trash, verify Trash view & restore
  const shopCard = page.locator('[data-testid^="note-card-"]').filter({ hasText: 'Shopping list' });
  await shopCard.locator('[data-testid^="trash-"]').click();
  await expect(page.getByTestId('notes-container')).not.toContainText('Shopping list');
  await page.getByTestId('btn-trash-toggle').click();
  await expect(page.getByTestId('notes-container')).toContainText('Shopping list');
  await page.locator('[data-testid^="restore-"]').first().click();
  await expect(page.getByTestId('empty-state')).toBeVisible();
  await page.getByTestId('btn-trash-toggle').click();

  // Switch theme to Tokyo Night and dark mode in Settings
  await page.getByTestId('btn-settings').click();
  await page.getByTestId('setting-theme').selectOption('TOKYO');
  await page.getByTestId('modal-close').click();
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');

  // Reload and verify notes and theme persisted
  await page.reload();
  await expect(page.getByTestId('notes-container')).toContainText('Harbor journal');
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');

  // PWA manifest present
  const manifestHref = await page.locator('link[rel="manifest"]').getAttribute('href');
  expect(manifestHref).toContain('manifest');
});
