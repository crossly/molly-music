/**
 * Molly Music (茉莉音乐) Modern Native Liquid-Glass Design Tokens.
 * Harmonized with the v3 Oriental Begonia-Crimson palette across Light & Dark themes.
 */

export class ThemeTokens {
  // Radii
  static readonly RADIUS_XS: number = 8;
  static readonly RADIUS_SM: number = 12;
  static readonly RADIUS_MD: number = 16;
  static readonly RADIUS_LG: number = 22;
  static readonly RADIUS_XL: number = 28;
  static readonly RADIUS_PILL: number = 999;

  // Spacing & Page Shell Rhythm
  static readonly SPACE_XS: number = 4;
  static readonly SPACE_SM: number = 8;
  static readonly SPACE_MD: number = 14;
  static readonly SPACE_LG: number = 20;
  static readonly SPACE_XL: number = 28;
  static readonly PAGE_PADDING_H: number = 18;
  static readonly PAGE_PADDING_H_WIDE: number = 28;
  static readonly PAGE_PADDING_TOP: number = 14;

  // Unified Type Ramp
  static readonly FONT_HERO: number = 30;
  static readonly FONT_TITLE: number = 22;
  static readonly FONT_SECTION: number = 19;
  static readonly FONT_SUBTITLE: number = 16;
  static readonly FONT_BODY: number = 14.5;
  static readonly FONT_CAPTION: number = 12.5;
  static readonly FONT_MICRO: number = 11;
  static readonly FONT_NANO: number = 10;

  // Layout
  static readonly SIDEBAR_WIDTH: number = 248;
  static readonly MINI_PLAYER_HEIGHT: number = 62;
  static readonly TAB_BAR_HEIGHT: number = 60;

  // Brand Oriental Begonia-Crimson palette
  static readonly ACCENT_LIGHT: string = '#E62442';
  static readonly ACCENT_DARK: string = '#FF4D6A';
  static readonly GOLD_SOFT: string = '#F0C36D';
  static readonly ROSE_LIGHT: string = '#E62442';
  static readonly ROSE_DARK: string = '#FF4D6A';
  static readonly ONLINE_GREEN: string = '#2EC27E';

  // Unified Brand & Semantic Status Helpers (Light / Dark contrast-verified)
  static accentColor(isDark: boolean): string {
    return isDark ? ThemeTokens.ACCENT_DARK : ThemeTokens.ACCENT_LIGHT;
  }

  static accentShadowColor(isDark: boolean): string {
    return isDark ? '#42FF4D6A' : '#32E62442';
  }

  static accentBorderColor(isDark: boolean): string {
    return isDark ? '#48FF4D6A' : '#33E62442';
  }

  static statusSuccessText(isDark: boolean): string {
    return isDark ? '#4CE09B' : '#157F4F';
  }

  static statusSuccessBg(isDark: boolean): string {
    return isDark ? '#1F2EC27E' : '#162EC27E';
  }

  static statusSuccessBorder(isDark: boolean): string {
    return isDark ? '#472EC27E' : '#362EC27E';
  }

  static statusWarningText(isDark: boolean): string {
    return isDark ? '#F5C96B' : '#A66A0C';
  }

  static statusWarningBg(isDark: boolean): string {
    return isDark ? '#22F0C36D' : '#1CF0C36D';
  }

  static statusWarningBorder(isDark: boolean): string {
    return isDark ? '#45F0C36D' : '#38D99B26';
  }

  static statusDangerBg(isDark: boolean): string {
    return isDark ? '#26FF4D6A' : '#16E62442';
  }

  static statusDangerBorder(isDark: boolean): string {
    return isDark ? '#4DFF4D6A' : '#33E62442';
  }

  static surfaceControlBg(isDark: boolean): string {
    return isDark ? '#18FFFFFF' : '#0B141416';
  }

  static surfacePillBg(isDark: boolean): string {
    return isDark ? '#1EFFFFFF' : '#85FFFFFF';
  }

  static modalBackdropColor(isDark: boolean): string {
    return isDark ? '#80000000' : '#58141016';
  }

  static rimBorderColor(isDark: boolean): string {
    return isDark ? '#1CFFFFFF' : '#14141416';
  }

  // Liquid Glass native BackgroundEffectOptions factories
  static glassSurface(isDark: boolean): BackgroundEffectOptions {
    return {
      radius: 36,
      saturation: isDark ? 1.65 : 1.85,
      brightness: isDark ? 0.88 : 1.06,
      color: isDark ? '#9918181E' : '#B8FFFFFF'
    };
  }

  static glassPill(isDark: boolean): BackgroundEffectOptions {
    return {
      radius: 28,
      saturation: isDark ? 1.55 : 1.75,
      brightness: isDark ? 0.92 : 1.08,
      color: isDark ? '#88202028' : '#C4FFFFFF'
    };
  }

  static glassDarkOverlay(): BackgroundEffectOptions {
    return {
      radius: 30,
      saturation: 1.6,
      brightness: 1.08,
      color: '#26FFFFFF'
    };
  }

  static glassDarkSubtle(): BackgroundEffectOptions {
    return {
      radius: 22,
      saturation: 1.45,
      brightness: 1.04,
      color: '#1AFFFFFF'
    };
  }

  static glassBorderColor(isDark: boolean): string {
    return isDark ? '#30FFFFFF' : '#E6FFFFFF';
  }

  static glassShadowColor(isDark: boolean): string {
    return isDark ? '#59000000' : '#1E141016';
  }

  // Ambient palette shades for cover fallback & dynamic backdrops
  static readonly AMBIENT_PALETTES: Array<[string, string]> = [
    ['#421622', '#12080B'],
    ['#2E1E3F', '#0F0A16'],
    ['#3D201B', '#140A09'],
    ['#1A2B44', '#090F1A'],
    ['#3A2C19', '#141009'],
    ['#23332C', '#0A110E']
  ];

  static ambientGradientFor(seed: string): [string, string] {
    if (!seed || seed.length === 0) {
      return ThemeTokens.AMBIENT_PALETTES[0];
    }
    let hash = 0;
    for (let i = 0; i < seed.length; i++) {
      hash = ((hash << 5) - hash + seed.charCodeAt(i)) | 0;
    }
    const idx = Math.abs(hash) % ThemeTokens.AMBIENT_PALETTES.length;
    return ThemeTokens.AMBIENT_PALETTES[idx];
  }
}
