// SPDX-License-Identifier: AGPL-3.0-only
// theme.ts - Exact Ocean, Pepper, Cherry, Tokyo Night palettes ported from NoceanCore/Theme.swift

export enum ThemeMode {
  System = 'SYSTEM',
  Light = 'LIGHT',
  Dark = 'DARK',
}

export function themeModeLabel(mode: ThemeMode): string {
  if (mode === ThemeMode.System) return 'Auto';
  if (mode === ThemeMode.Light) return 'Light';
  return 'Dark';
}

export enum AppTheme {
  Ocean = 'OCEAN',
  Pepper = 'PEPPER',
  Cherry = 'CHERRY',
  Tokyo = 'TOKYO',
}

export function appThemeLabel(theme: AppTheme): string {
  switch (theme) {
    case AppTheme.Ocean:
      return 'Ocean';
    case AppTheme.Pepper:
      return 'Pepper';
    case AppTheme.Cherry:
      return 'Cherry';
    case AppTheme.Tokyo:
      return 'Tokyo Night';
  }
}

export interface ThemePalette {
  dark: boolean;
  primary: string;
  onPrimary: string;
  secondary: string;
  onSecondary: string;
  tertiary: string;
  background: string;
  surface: string;
  surfaceContainerHigh: string;
  onBackground: string;
  onSurface: string;
  onSurfaceVariant: string;
  outline: string;
  error: string;
}

export const PALETTE_OCEAN_LIGHT: ThemePalette = {
  dark: false,
  primary: '#0F62FE',
  onPrimary: '#FFFFFF',
  secondary: '#0072C3',
  onSecondary: '#FFFFFF',
  tertiary: '#8A3FFC',
  background: '#FAFAFA',
  surface: '#FFFFFF',
  surfaceContainerHigh: '#FFFFFF',
  onBackground: '#18181B',
  onSurface: '#18181B',
  onSurfaceVariant: '#71717A',
  outline: '#E4E4E7',
  error: '#A8000B',
};

export const PALETTE_OCEAN_DARK: ThemePalette = {
  dark: true,
  primary: '#0F62FE',
  onPrimary: '#FFFFFF',
  secondary: '#33B1FF',
  onSecondary: '#09090B',
  tertiary: '#8A3FFC',
  background: '#09090B',
  surface: '#18181B',
  surfaceContainerHigh: '#27272A',
  onBackground: '#FAFAFA',
  onSurface: '#FAFAFA',
  onSurfaceVariant: '#A1A1AA',
  outline: '#3F3F46',
  error: '#FF4D59',
};

export const PALETTE_PEPPER_LIGHT: ThemePalette = {
  dark: false,
  primary: '#E90111',
  onPrimary: '#FFFFFF',
  secondary: '#0F62FE',
  onSecondary: '#FFFFFF',
  tertiary: '#F77F00',
  background: '#FAFAFA',
  surface: '#FFFFFF',
  surfaceContainerHigh: '#FFFFFF',
  onBackground: '#18181B',
  onSurface: '#18181B',
  onSurfaceVariant: '#71717A',
  outline: '#E4E4E7',
  error: '#A8000B',
};

export const PALETTE_PEPPER_DARK: ThemePalette = {
  dark: true,
  primary: '#FF4D59',
  onPrimary: '#FFFFFF',
  secondary: '#78A9FF',
  onSecondary: '#09090B',
  tertiary: '#F77F00',
  background: '#09090B',
  surface: '#18181B',
  surfaceContainerHigh: '#27272A',
  onBackground: '#FAFAFA',
  onSurface: '#FAFAFA',
  onSurfaceVariant: '#A1A1AA',
  outline: '#3F3F46',
  error: '#FF4D59',
};

export const PALETTE_CHERRY: ThemePalette = {
  dark: false,
  primary: '#E8367E',
  onPrimary: '#FFFFFF',
  secondary: '#268BD2',
  onSecondary: '#FFFFFF',
  tertiary: '#CB4B16',
  background: '#FDF6E3',
  surface: '#EEE8D5',
  surfaceContainerHigh: '#EEE8D5',
  onBackground: '#657B83',
  onSurface: '#657B83',
  onSurfaceVariant: '#586E75',
  outline: '#93A1A1',
  error: '#DC322F',
};

export const PALETTE_TOKYO: ThemePalette = {
  dark: true,
  primary: '#7AA2F7',
  onPrimary: '#1A1B26',
  secondary: '#7DCFFF',
  onSecondary: '#1A1B26',
  tertiary: '#BB9AF7',
  background: '#1A1B26',
  surface: '#16161E',
  surfaceContainerHigh: '#292E42',
  onBackground: '#C0CAF5',
  onSurface: '#C0CAF5',
  onSurfaceVariant: '#A9B1D6',
  outline: '#414868',
  error: '#F7768E',
};

export function resolveDark(theme: AppTheme, mode: ThemeMode, systemDark: boolean): boolean {
  if (theme === AppTheme.Tokyo) return true;
  if (theme === AppTheme.Cherry) return false;
  if (mode === ThemeMode.Dark) return true;
  if (mode === ThemeMode.Light) return false;
  return systemDark;
}

export function paletteFor(theme: AppTheme, dark: boolean): ThemePalette {
  switch (theme) {
    case AppTheme.Cherry:
      return PALETTE_CHERRY;
    case AppTheme.Tokyo:
      return PALETTE_TOKYO;
    case AppTheme.Pepper:
      return dark ? PALETTE_PEPPER_DARK : PALETTE_PEPPER_LIGHT;
    case AppTheme.Ocean:
      return dark ? PALETTE_OCEAN_DARK : PALETTE_OCEAN_LIGHT;
  }
}

export class ThemeStore {
  theme: AppTheme;
  mode: ThemeMode;
  private readonly storage: Storage;

  constructor(storage: Storage, prefix = 'nocean.') {
    this.storage = storage;
    const savedTheme = storage.getItem(prefix + 'theme') as AppTheme | null;
    this.theme =
      savedTheme && Object.values(AppTheme).includes(savedTheme) ? savedTheme : AppTheme.Ocean;
    const savedMode = storage.getItem(prefix + 'themeMode') as ThemeMode | null;
    this.mode =
      savedMode && Object.values(ThemeMode).includes(savedMode) ? savedMode : ThemeMode.System;
  }

  setTheme(theme: AppTheme): void {
    this.theme = theme;
    this.storage.setItem('nocean.theme', theme);
  }

  setMode(mode: ThemeMode): void {
    this.mode = mode;
    this.storage.setItem('nocean.themeMode', mode);
  }

  resolveDark(systemDark: boolean): boolean {
    return resolveDark(this.theme, this.mode, systemDark);
  }
}
