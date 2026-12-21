import { displaySync } from '@kit.ArkGraphics2D';
import { artistsDisplay, ParsedLyricLine, ParsedLyricWord, StageStyle } from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { I18n } from '../common/I18n';
import { findActiveLineIndex } from '../player/LyricsParser';
import { AppLifecycleState } from '../common/AppLifecycleState';
import { AppStore } from '../store/AppStore';

interface StagePalette {
  name: string;
  primaryRgb: string;
  secondaryRgb: string;
  accentRgb: string;
  highlightRgb: string;
  primaryHex: string;
  secondaryHex: string;
  accentHex: string;
  highlightHex: string;
  glowHex: string;
  badgeTextHex: string;
}

interface BokehParticle {
  x: number;
  y: number;
  radius: number;
  speedY: number;
  driftX: number;
  phase: number;
  colorSlot: number; // 0: primary, 1: secondary, 2: accent, 3: highlight
  depthLayer: number; // 0: far micro-star, 1: mid ember, 2: near bokeh orb
}

interface DustMote {
  x: number;
  y: number;
  vx: number;
  vy: number;
  radius: number;
  phase: number;
}

interface TapRipple {
  nx: number;
  ny: number;
  age: number; // 0..1
  duration: number;
  strength: number;
  colorSlot: number; // 0: primary, 1: accent, 2: highlight
  maxRadiusRatio: number;
}

interface SpotlightConeState {
  ox: number;
  oy: number;
  dirX: number;
  dirY: number;
  halfSpreadTan: number;
  length: number;
  colorRgb: string;
  intensity: number;
}

const CONCERT_PALETTES: StagePalette[] = [
  // 0: Molly Crimson-Rose (Flagship signature)
  {
    name: 'Molly Crimson-Rose',
    primaryRgb: '255, 72, 108',
    secondaryRgb: '180, 56, 224',
    accentRgb: '255, 168, 134',
    highlightRgb: '255, 228, 236',
    primaryHex: '#FF486C',
    secondaryHex: '#B438E0',
    accentHex: '#FFA886',
    highlightHex: '#FFE4EC',
    glowHex: '#8CFF486C',
    badgeTextHex: '#D8FFD6E2'
  },
  // 1: Aurora Violet-Magenta
  {
    name: 'Aurora Violet-Magenta',
    primaryRgb: '168, 86, 255',
    secondaryRgb: '255, 74, 158',
    accentRgb: '104, 212, 255',
    highlightRgb: '240, 226, 255',
    primaryHex: '#A856FF',
    secondaryHex: '#FF4A9E',
    accentHex: '#68D4FF',
    highlightHex: '#F0E2FF',
    glowHex: '#8CA856FF',
    badgeTextHex: '#D8EBD8FF'
  },
  // 2: Midnight Sapphire-Cyan
  {
    name: 'Midnight Sapphire-Cyan',
    primaryRgb: '64, 148, 255',
    secondaryRgb: '40, 224, 216',
    accentRgb: '148, 118, 255',
    highlightRgb: '218, 245, 255',
    primaryHex: '#4094FF',
    secondaryHex: '#28E0D8',
    accentHex: '#9476FF',
    highlightHex: '#DAF5FF',
    glowHex: '#8C4094FF',
    badgeTextHex: '#D8D4F4FF'
  },
  // 3: Sunset Amber-Coral
  {
    name: 'Sunset Amber-Coral',
    primaryRgb: '255, 126, 72',
    secondaryRgb: '244, 56, 104',
    accentRgb: '255, 210, 118',
    highlightRgb: '255, 240, 220',
    primaryHex: '#FF7E48',
    secondaryHex: '#F43868',
    accentHex: '#FFD276',
    highlightHex: '#FFF0DC',
    glowHex: '#8CFF7E48',
    badgeTextHex: '#D8FFE4CC'
  },
  // 4: Emerald Jade-Gold
  {
    name: 'Emerald Jade-Gold',
    primaryRgb: '46, 216, 152',
    secondaryRgb: '38, 168, 220',
    accentRgb: '246, 204, 112',
    highlightRgb: '222, 255, 242',
    primaryHex: '#2ED898',
    secondaryHex: '#26A8DC',
    accentHex: '#F6CC70',
    highlightHex: '#DEFFF2',
    glowHex: '#8C2ED898',
    badgeTextHex: '#D8D4FFEC'
  },
  // 5: Velvet Plum-Rose
  {
    name: 'Velvet Plum-Rose',
    primaryRgb: '226, 72, 148',
    secondaryRgb: '126, 66, 216',
    accentRgb: '255, 146, 174',
    highlightRgb: '255, 226, 244',
    primaryHex: '#E24894',
    secondaryHex: '#7E42D8',
    accentHex: '#FF92AE',
    highlightHex: '#FFE2F4',
    glowHex: '#8CE24894',
    badgeTextHex: '#D8FFD6EE'
  }
];

const SPECTRUM_BAND_COUNT: number = 48;
const BOKEH_COUNT: number = 36;
const DUST_MOTE_COUNT: number = 30;
const MAX_RIPPLES: number = 8;
const SILK_SAMPLE_COUNT: number = 34;
const IDLE_SILENCE_THRESHOLD: number = 0.004;
const IDLE_SETTLE_MIN_SEC: number = 0.8;
const CANVAS_FRAME_MIN_MS: number = 15;

// Hoisted readonly config tables (zero per-frame allocations)
// [baseX, baseY, ampX, ampY, freqX, freqY, phase, radiusRatio, colorSlot, alphaScale]
const FLOW_ORB_CONFIGS: ReadonlyArray<ReadonlyArray<number>> = [
  [0.34, 0.36, 0.16, 0.11, 0.43, 0.31, 0.0, 0.56, 0, 0.38],
  [0.68, 0.54, 0.15, 0.12, 0.37, 0.49, 1.8, 0.52, 1, 0.34],
  [0.52, 0.28, 0.18, 0.09, 0.51, 0.39, 3.4, 0.44, 2, 0.26],
  [0.44, 0.68, 0.14, 0.10, 0.29, 0.45, 5.1, 0.48, 0, 0.28]
];

// [baseX, baseY, driftAmp, speed, rxRatio, ryRatio, colorSlot, alpha]
const TILT_MIST_CONFIGS: ReadonlyArray<ReadonlyArray<number>> = [
  [0.26, 0.94, 0.14, 0.34, 0.52, 0.20, 1, 0.26],
  [0.74, 0.96, 0.16, -0.28, 0.56, 0.22, 0, 0.24],
  [0.50, 1.02, 0.10, 0.22, 0.68, 0.24, 2, 0.18]
];

// [originXRatio, baseAngleDeg, sweepDeg, speed, spreadRatio, colorSlot]
const TILT_BEAM_CONFIGS: ReadonlyArray<ReadonlyArray<number>> = [
  [0.08, 22, 13, 0.52, 0.22, 0],
  [0.28, 10, 15, 0.64, 0.19, 2],
  [0.50, -1, 16, 0.44, 0.20, 3],
  [0.72, -11, 14, 0.58, 0.19, 1],
  [0.92, -23, 12, 0.48, 0.22, 0]
];

/**
 * Reactive @ComponentV2 active lyric renderer for Flow / Steps / Tilt stages.
 * Avoids ArkUI V2 parameterized @Builder by-value snapshot freezing so both
 * line-by-line LRC and word-by-word lyrics advance reliably every frame.
 */
@ComponentV2
struct StageActiveLyric {
  @Param @Require line: ParsedLyricLine;
  @Param lineIdx: number = -1;
  @Param smoothPosMs: number = 0;
  @Param fontSize: number = 28;
  @Param textAlign: TextAlign = TextAlign.Center;
  @Param glowColor: string = '#8CFF486C';
  @Param maxLinesCount: number = 2;
  @Param fontFamilyName: string = 'HarmonyOS Sans';

  private wordColor(word: ParsedLyricWord): string {
    const pos = this.smoothPosMs;
    if (pos <= word.startMs) {
      return '#66FFFFFF';
    }
    const span = Math.max(90, word.endMs - word.startMs);
    if (pos >= word.startMs + span) {
      return '#FFFFFF';
    }
    const t = Math.max(0, Math.min(1, (pos - word.startMs) / span));
    const eased = t * t * (3 - 2 * t);
    const alpha = Math.round(102 + (255 - 102) * eased);
    const hex = alpha.toString(16).toUpperCase().padStart(2, '0');
    return `#${hex}FFFFFF`;
  }

  build() {
    if (this.line.words && this.line.words.length > 0) {
      Text() {
        ForEach(this.line.words, (w: ParsedLyricWord, wi: number) => {
          Span(w.text)
            .fontColor(this.wordColor(w))
            .fontSize(this.fontSize)
            .fontWeight(FontWeight.Bold)
            .fontFamily(this.fontFamilyName)
        }, (w: ParsedLyricWord, wi: number) => `sw_${this.lineIdx}_${wi}_${w.startMs}`)
      }
      .lineHeight(Math.round(this.fontSize * 1.34))
      .textAlign(this.textAlign)
      .width('100%')
      .maxLines(this.maxLinesCount)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .textShadow({
        radius: 24,
        color: this.glowColor,
        offsetX: 0,
        offsetY: 2
      })
    } else {
      Text(this.line.text)
        .fontSize(this.fontSize)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .fontFamily(this.fontFamilyName)
        .lineHeight(Math.round(this.fontSize * 1.34))
        .textAlign(this.textAlign)
        .width('100%')
        .maxLines(this.maxLinesCount)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textShadow({
          radius: 24,
          color: this.glowColor,
          offsetX: 0,
          offsetY: 2
        })
    }
  }
}

/**
 * 120Hz VSync-driven (ArkGraphics2D displaySync + hardware Canvas) Concert Lyric Stage
 * featuring three rebuilt flagship visual worlds with Track-Adaptive Cinematic Palettes,
 * Multi-Band Harmonic Envelopes, and Interactive Tap Ripples:
 * - 'flow'  : Liquid Nebula & Silk Lightfield (4 Lissajous Mesh Orbs + 3D Volumetric Silk Ribbons + Harmonic Ripples + 3-Depth Bokeh)
 * - 'steps' : Kinetic Prism Matrix & Stereo Spectrum (Audio-Displaced 3D Grid + 48-Band Dual-Mirror Crystalline Prism + Horizon Laser Scan)
 * - 'tilt'  : Anamorphic Concert Stage & Volumetric God-Rays (Dry-Ice Mist + 5 Multi-Pass Spotlights + Anamorphic Flares + Cone-Lit Dust)
 */
@ComponentV2
export struct StageVisualizer {
  @Param showStyleSwitcher: boolean = true;
  @Param compactMode: boolean = false;
  @Param fullBleed: boolean = false;

  @Local store: AppStore = AppStore.instance();
  @Local lifecycle: AppLifecycleState = AppLifecycleState.connect();
  @Local smoothPosMs: number = 0;
  @Local displayActiveIdx: number = -1;
  @Local paletteIndex: number = 0;
  @Local vuEnergy: number = 0.22;

  private readonly canvasSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.canvasSettings);
  private frameSync: displaySync.DisplaySync | null = null;
  private canvasReady: boolean = false;
  private stageWidth: number = 0;
  private stageHeight: number = 0;

  // VSync clock & smooth dead-reckoning state
  private animPhase: number = 0;
  private lastFrameNs: number = 0;
  private internalSmoothPosMs: number = 0;
  private lastDrawMs: number = 0;
  private lastLyricUiPushMs: number = 0;
  private lastLyricIdx: number = -1;
  private lastWordIdx: number = -1;
  private lastTrackKey: string = '';

  // Multi-band harmonic envelope engine
  private subBass: number = 0.14;
  private midEnergy: number = 0.12;
  private highSparkle: number = 0.10;
  private beatBoost: number = 0;
  private wordPulse: number = 0;
  private internalVuEnergy: number = 0.22;
  private laserScanProgress: number = 1.0;
  private laserScanDirection: number = 1;
  private pausedSettleSec: number = 0;
  private lastStageStyle: StageStyle = 'flow';

  // Preallocated visual buffers (zero GC churn inside 120Hz loop)
  private bokehParticles: BokehParticle[] = [];
  private dustMotes: DustMote[] = [];
  private tapRipples: TapRipple[] = [];
  private spectrumBars: number[] = [];
  private spectrumPeaks: number[] = [];
  private spectrumPeakVel: number[] = [];
  private spotlightCones: SpotlightConeState[] = [];
  private readonly silkSpineX: Float64Array = new Float64Array(SILK_SAMPLE_COUNT + 1);
  private readonly silkSpineY: Float64Array = new Float64Array(SILK_SAMPLE_COUNT + 1);
  private readonly silkUpperY: Float64Array = new Float64Array(SILK_SAMPLE_COUNT + 1);
  private readonly silkLowerY: Float64Array = new Float64Array(SILK_SAMPLE_COUNT + 1);
  private readonly silkHalfThick: Float64Array = new Float64Array(SILK_SAMPLE_COUNT + 1);

  // Cached static gradients keyed by (width, height, primaryHex, secondaryHex, style, playing, compact)
  private cachedGradKey: string = '';
  private cachedStepsBarGrad: CanvasGradient | null = null;
  private cachedStepsReflectGrad: CanvasGradient | null = null;
  private cachedStepsLaserGrad: CanvasGradient | null = null;
  private cachedStepsFloorLineGrads: Array<CanvasGradient> = [];
  private cachedStepsTrussGrads: Array<CanvasGradient> = [];
  private cachedTiltMistGrads: Array<CanvasGradient> = [];

  private frameCallback: (info: displaySync.IntervalInfo) => void = (info: displaySync.IntervalInfo) => {
    this.onVsyncFrame(info);
  };

  aboutToAppear(): void {
    this.lastTrackKey = this.currentTrackKey();
    this.lastStageStyle = this.stageStyle();
    this.pausedSettleSec = 0;
    this.paletteIndex = this.computePaletteIndex();
    const initialPos = this.computeDeadReckonedTarget();
    this.internalSmoothPosMs = initialPos;
    this.smoothPosMs = initialPos;
    const lines = this.store.parsedLyrics ? this.store.parsedLyrics.lines : [];
    const idx = findActiveLineIndex(lines, initialPos + 60);
    this.displayActiveIdx = idx;
    this.lastLyricIdx = idx;
    this.lastWordIdx = this.findActiveWordIndex(lines, idx, initialPos);
    this.initVisualBuffers();
    this.startVsyncLoop();
  }

  aboutToDisappear(): void {
    this.stopVsyncLoop();
    this.clearGradientCache();
  }

  private clearGradientCache(): void {
    this.cachedGradKey = '';
    this.cachedStepsBarGrad = null;
    this.cachedStepsReflectGrad = null;
    this.cachedStepsLaserGrad = null;
    this.cachedStepsFloorLineGrads = [];
    this.cachedStepsTrussGrads = [];
    this.cachedTiltMistGrads = [];
  }

  private ensureGradientCache(
    ctx: CanvasRenderingContext2D,
    w: number,
    h: number,
    pal: StagePalette,
    style: StageStyle,
    playingAlpha: number
  ): void {
    const key = `${Math.round(w)}|${Math.round(h)}|${pal.primaryHex}|${pal.secondaryHex}|${style}|${this.store.isPlaying ? 1 : 0}|${this.compactMode ? 1 : 0}`;
    if (key === this.cachedGradKey) {
      return;
    }
    this.cachedGradKey = key;
    this.cachedStepsFloorLineGrads = [];
    this.cachedStepsTrussGrads = [];
    this.cachedTiltMistGrads = [];

    if (style === 'steps') {
      const horizonY = h * (this.compactMode ? 0.74 : 0.73);
      const vanishX = w * 0.5;
      const ceilingBottomY = h * 0.20;
      const maxBarH = this.compactMode ? Math.min(72, h * 0.23) : Math.min(114, h * 0.24);
      const baseY = horizonY;

      for (let i = -5; i <= 5; i++) {
        const topX = vanishX + i * (w * 0.16);
        const botX = vanishX + i * (w * 0.065);
        const trussGrad = ctx.createLinearGradient(topX, 0, botX, ceilingBottomY);
        trussGrad.addColorStop(0.0, `rgba(${pal.secondaryRgb}, ${(0.16 * playingAlpha).toFixed(3)})`);
        trussGrad.addColorStop(1.0, `rgba(${pal.secondaryRgb}, 0)`);
        this.cachedStepsTrussGrads.push(trussGrad);
      }

      for (let i = -7; i <= 7; i++) {
        const topX = vanishX + i * (w * 0.048);
        const botX = vanishX + i * (w * 0.175);
        const fade = 1.0 - Math.min(1.0, Math.abs(i) / 8.5);
        const lineGrad = ctx.createLinearGradient(topX, horizonY, botX, h);
        lineGrad.addColorStop(0.0, `rgba(${pal.primaryRgb}, ${(0.24 * fade * playingAlpha).toFixed(3)})`);
        lineGrad.addColorStop(0.65, `rgba(${pal.secondaryRgb}, ${(0.15 * fade * playingAlpha).toFixed(3)})`);
        lineGrad.addColorStop(1.0, `rgba(${pal.secondaryRgb}, 0.02)`);
        this.cachedStepsFloorLineGrads.push(lineGrad);
      }

      const barGrad = ctx.createLinearGradient(0, baseY - maxBarH, 0, baseY);
      barGrad.addColorStop(0.0, pal.highlightHex);
      barGrad.addColorStop(0.28, pal.accentHex);
      barGrad.addColorStop(0.66, pal.primaryHex);
      barGrad.addColorStop(1.0, pal.secondaryHex);
      this.cachedStepsBarGrad = barGrad;

      const reflectGrad = ctx.createLinearGradient(0, baseY, 0, baseY + maxBarH * 0.44);
      reflectGrad.addColorStop(0.0, `rgba(${pal.primaryRgb}, ${(0.30 * playingAlpha).toFixed(3)})`);
      reflectGrad.addColorStop(0.6, `rgba(${pal.secondaryRgb}, ${(0.11 * playingAlpha).toFixed(3)})`);
      reflectGrad.addColorStop(1.0, `rgba(${pal.secondaryRgb}, 0)`);
      this.cachedStepsReflectGrad = reflectGrad;

      const laserGrad = ctx.createLinearGradient(0, baseY, w, baseY);
      laserGrad.addColorStop(0.0, `rgba(${pal.secondaryRgb}, 0)`);
      laserGrad.addColorStop(0.18, `rgba(${pal.primaryRgb}, ${(0.62 * playingAlpha).toFixed(3)})`);
      laserGrad.addColorStop(0.50, `rgba(${pal.highlightRgb}, ${(0.92 * playingAlpha).toFixed(3)})`);
      laserGrad.addColorStop(0.82, `rgba(${pal.primaryRgb}, ${(0.62 * playingAlpha).toFixed(3)})`);
      laserGrad.addColorStop(1.0, `rgba(${pal.secondaryRgb}, 0)`);
      this.cachedStepsLaserGrad = laserGrad;
    } else if (style === 'tilt') {
      for (let i = 0; i < TILT_MIST_CONFIGS.length; i++) {
        const mc = TILT_MIST_CONFIGS[i];
        const rgb = this.paletteRgbBySlot(pal, mc[6]);
        const ma = mc[7] * playingAlpha;
        const mg = ctx.createRadialGradient(0, 0, 2, 0, 0, 100);
        mg.addColorStop(0.0, `rgba(${rgb}, ${ma.toFixed(3)})`);
        mg.addColorStop(0.55, `rgba(${rgb}, ${(ma * 0.42).toFixed(3)})`);
        mg.addColorStop(1.0, `rgba(${rgb}, 0)`);
        this.cachedTiltMistGrads.push(mg);
      }
    }
  }

  private currentTrackKey(): string {
    const t = this.store.currentTrack;
    return t ? `${t.source}:${t.id}:${t.name}` : '';
  }

  private computePaletteIndex(): number {
    const t = this.store.currentTrack;
    if (!t) {
      return 0;
    }
    const seed = `${t.id}:${t.name}`;
    let hash = 2166136261;
    for (let i = 0; i < seed.length; i++) {
      hash ^= seed.charCodeAt(i);
      hash = Math.imul(hash, 16777619);
    }
    return Math.abs(hash) % CONCERT_PALETTES.length;
  }

  private activePalette(): StagePalette {
    const idx = this.paletteIndex >= 0 && this.paletteIndex < CONCERT_PALETTES.length ? this.paletteIndex : 0;
    return CONCERT_PALETTES[idx];
  }

  private paletteRgbBySlot(pal: StagePalette, slot: number): string {
    if (slot === 0) {
      return pal.primaryRgb;
    }
    if (slot === 1) {
      return pal.secondaryRgb;
    }
    if (slot === 2) {
      return pal.accentRgb;
    }
    return pal.highlightRgb;
  }

  private computeDeadReckonedTarget(): number {
    const anchor = this.store.positionMs;
    if (!this.store.isPlaying || this.store.isBuffering) {
      return anchor;
    }
    const wall = this.store.positionAnchorWallMs;
    const elapsed = wall > 0 ? Math.max(0, Date.now() - wall) : 0;
    const dur = this.store.durationMs;
    return dur > 0 ? Math.min(dur, anchor + elapsed) : anchor + elapsed;
  }

  private findActiveWordIndex(lines: ParsedLyricLine[], lineIdx: number, posMs: number): number {
    if (lineIdx < 0 || lineIdx >= lines.length) {
      return -1;
    }
    const words = lines[lineIdx].words;
    if (!words || words.length === 0) {
      return -1;
    }
    for (let i = words.length - 1; i >= 0; i--) {
      if (posMs >= words[i].startMs) {
        return i;
      }
    }
    return -1;
  }

  private spawnRipple(nx: number, ny: number, strength: number, colorSlot: number, maxRadiusRatio: number): void {
    const clampedX = Math.max(0.02, Math.min(0.98, nx));
    const clampedY = Math.max(0.02, Math.min(0.98, ny));
    if (this.tapRipples.length >= MAX_RIPPLES) {
      this.tapRipples.shift();
    }
    this.tapRipples.push({
      nx: clampedX,
      ny: clampedY,
      age: 0,
      duration: 1.05 + (1 - Math.min(1, strength)) * 0.25,
      strength: strength,
      colorSlot: colorSlot,
      maxRadiusRatio: maxRadiusRatio
    });
  }

  private wakeVsyncLoop(): void {
    this.pausedSettleSec = 0;
    if (!this.store.settings.reduceMotion && !this.lifecycle.inBackground && this.frameSync === null) {
      this.startVsyncLoop();
    }
  }

  private onStageTap(x: number, y: number): void {
    const nx = this.stageWidth > 0 ? x / this.stageWidth : 0.5;
    const ny = this.stageHeight > 0 ? y / this.stageHeight : 0.5;
    this.beatBoost = Math.min(1.0, this.beatBoost + 0.48);
    this.wordPulse = Math.min(1.0, this.wordPulse + 0.6);
    if (!this.store.settings.reduceMotion) {
      this.spawnRipple(nx, ny, 1.0, 2, 0.46);
      this.spawnRipple(nx, ny, 0.65, 0, 0.34);
      this.wakeVsyncLoop();
    } else {
      this.tapRipples = [{
        nx: Math.max(0.04, Math.min(0.96, nx)),
        ny: Math.max(0.04, Math.min(0.96, ny)),
        age: 0.22,
        duration: 1.0,
        strength: 0.55,
        colorSlot: 2,
        maxRadiusRatio: 0.28
      }];
      this.renderFrame();
    }
  }

  @Monitor('store.positionMs', 'store.currentTrack', 'store.parsedLyrics')
  onPlaybackAnchorChanged(): void {
    const key = this.currentTrackKey();
    const trackChanged = key !== this.lastTrackKey;
    if (trackChanged) {
      this.lastTrackKey = key;
      this.paletteIndex = this.computePaletteIndex();
      this.lastWordIdx = -1;
    }
    const anchor = this.store.positionMs;
    if (trackChanged || this.frameSync === null || !this.store.isPlaying || Math.abs(anchor - this.internalSmoothPosMs) > 450) {
      this.internalSmoothPosMs = anchor;
      this.smoothPosMs = anchor;
    }
    const lines = this.store.parsedLyrics ? this.store.parsedLyrics.lines : [];
    const nextIdx = findActiveLineIndex(lines, this.internalSmoothPosMs + 60);
    const lyricChanged = nextIdx !== this.displayActiveIdx;
    if (lyricChanged) {
      this.displayActiveIdx = nextIdx;
      if (nextIdx !== this.lastLyricIdx) {
        this.lastLyricIdx = nextIdx;
        this.triggerLineAdvancePulse();
      }
    }
    if (this.store.settings.reduceMotion) {
      this.renderFrame();
    } else if (trackChanged || lyricChanged) {
      this.wakeVsyncLoop();
    } else if (this.frameSync === null) {
      this.renderFrame();
    }
  }

  @Monitor('store.settings', 'store.isPlaying', 'lifecycle.inBackground')
  onStageSettingsChanged(): void {
    const curStyle = this.stageStyle();
    const styleChanged = curStyle !== this.lastStageStyle;
    this.lastStageStyle = curStyle;
    if (this.lifecycle.inBackground) {
      this.stopVsyncLoop();
      return;
    }
    if (this.store.settings.reduceMotion) {
      this.stopVsyncLoop();
      this.internalSmoothPosMs = this.store.positionMs;
      this.smoothPosMs = this.store.positionMs;
      const lines = this.store.parsedLyrics ? this.store.parsedLyrics.lines : [];
      this.displayActiveIdx = findActiveLineIndex(lines, this.smoothPosMs + 60);
      this.internalVuEnergy = 0.28;
      this.vuEnergy = 0.28;
      this.renderFrame();
    } else if (this.store.isPlaying || styleChanged) {
      this.wakeVsyncLoop();
    }
  }

  private triggerLineAdvancePulse(): void {
    this.beatBoost = 1.0;
    this.wordPulse = 0.85;
    this.laserScanProgress = 0.0;
    this.laserScanDirection = this.laserScanDirection > 0 ? -1 : 1;
    if (!this.store.settings.reduceMotion) {
      this.spawnRipple(0.5, 0.47, 0.72, 0, 0.54);
    }
  }

  private initVisualBuffers(): void {
    // 36 3-Depth Parallax Bokeh Stardust particles (16 far, 12 mid, 8 near)
    if (this.bokehParticles.length === 0) {
      for (let i = 0; i < BOKEH_COUNT; i++) {
        const s1 = ((i + 1) * 9301 + 49297) % 233280;
        const r1 = s1 / 233280;
        const s2 = (s1 * 9301 + 49297) % 233280;
        const r2 = s2 / 233280;
        const s3 = (s2 * 9301 + 49297) % 233280;
        const r3 = s3 / 233280;

        let depthLayer = 0;
        let radius = 0.9 + r3 * 0.9;
        let speedY = 0.008 + r1 * 0.012;
        let driftX = (r2 - 0.5) * 0.012;
        if (i >= 16 && i < 28) {
          depthLayer = 1;
          radius = 2.0 + r3 * 1.8;
          speedY = 0.018 + r1 * 0.022;
          driftX = (r2 - 0.5) * 0.024;
        } else if (i >= 28) {
          depthLayer = 2;
          radius = 6.5 + r3 * 6.5;
          speedY = 0.026 + r1 * 0.026;
          driftX = (r2 - 0.5) * 0.032;
        }
        this.bokehParticles.push({
          x: r1,
          y: r2,
          radius: radius,
          speedY: speedY,
          driftX: driftX,
          phase: r3 * Math.PI * 2,
          colorSlot: i % 4,
          depthLayer: depthLayer
        });
      }
    }

    // 30 Cone-Illuminated Stage Dust Motes
    if (this.dustMotes.length === 0) {
      for (let i = 0; i < DUST_MOTE_COUNT; i++) {
        const s1 = ((i + 7) * 7919 + 104729) % 233280;
        const r1 = s1 / 233280;
        const s2 = (s1 * 7919 + 104729) % 233280;
        const r2 = s2 / 233280;
        const s3 = (s2 * 7919 + 104729) % 233280;
        const r3 = s3 / 233280;
        this.dustMotes.push({
          x: r1,
          y: r2,
          vx: (r3 - 0.5) * 0.022,
          vy: -(0.008 + r1 * 0.018),
          radius: 1.0 + r2 * 2.1,
          phase: r3 * Math.PI * 2
        });
      }
    }

    // 48-Band Dual-Mirror Crystalline Prism Spectrum buffers
    if (this.spectrumBars.length === 0) {
      for (let i = 0; i < SPECTRUM_BAND_COUNT; i++) {
        this.spectrumBars.push(0.06);
        this.spectrumPeaks.push(0.08);
        this.spectrumPeakVel.push(0);
      }
    }

    // 5 preallocated SpotlightConeState entries for Tilt world
    if (this.spotlightCones.length === 0) {
      for (let i = 0; i < 5; i++) {
        this.spotlightCones.push({
          ox: 0,
          oy: 0,
          dirX: 0,
          dirY: 1,
          halfSpreadTan: 0.2,
          length: 100,
          colorRgb: '255, 255, 255',
          intensity: 0
        });
      }
    }
  }

  private startVsyncLoop(): void {
    if (this.store.settings.reduceMotion || this.lifecycle.inBackground) {
      return;
    }
    this.stopVsyncLoop();
    try {
      const ds = displaySync.create();
      ds.setExpectedFrameRateRange({ min: 30, max: 60, expected: 60 });
      ds.on('frame', this.frameCallback);
      ds.start();
      this.frameSync = ds;
    } catch (_e) {
      this.frameSync = null;
    }
  }

  private stopVsyncLoop(): void {
    if (this.frameSync !== null) {
      try {
        this.frameSync.off('frame', this.frameCallback);
        this.frameSync.stop();
      } catch (_e) {
        // Safe cleanup
      }
      this.frameSync = null;
      this.lastFrameNs = 0;
    }
  }

  private onVsyncFrame(info: displaySync.IntervalInfo): void {
    if (this.lifecycle.inBackground) {
      this.stopVsyncLoop();
      return;
    }
    let dt = 0.016;
    if (this.lastFrameNs > 0 && info.timestamp > this.lastFrameNs) {
      dt = Math.min(0.05, (info.timestamp - this.lastFrameNs) / 1e9);
    }
    this.lastFrameNs = info.timestamp;

    const playing = this.store.isPlaying;
    const now = Date.now();
    if (playing && !this.store.isBuffering) {
      const anchor = this.store.positionMs;
      const wall = this.store.positionAnchorWallMs;
      const elapsed = wall > 0 ? Math.max(0, now - wall) : 0;
      const dur = this.store.durationMs;
      const rawTarget = dur > 0 ? Math.min(dur, anchor + elapsed) : anchor + elapsed;
      const diff = rawTarget - this.internalSmoothPosMs;
      if (Math.abs(diff) > 450) {
        this.internalSmoothPosMs = rawTarget;
      } else if (diff >= 0) {
        this.internalSmoothPosMs = this.internalSmoothPosMs + diff * 0.25;
      }
    } else if (!playing) {
      this.internalSmoothPosMs = this.store.positionMs;
    }

    // Track lyric line & per-word onset pulses (never gated on canvasReady)
    const lines = this.store.parsedLyrics ? this.store.parsedLyrics.lines : [];
    const nextIdx = findActiveLineIndex(lines, this.internalSmoothPosMs + 60);
    const curWordIdx = this.findActiveWordIndex(lines, nextIdx, this.internalSmoothPosMs);
    if (curWordIdx !== this.lastWordIdx && curWordIdx >= 0 && playing) {
      this.lastWordIdx = curWordIdx;
      this.wordPulse = Math.min(1.0, this.wordPulse + 0.68);
    }

    const activeStyle = this.stageStyle();

    if (nextIdx !== this.displayActiveIdx) {
      this.displayActiveIdx = nextIdx;
      this.lastLyricIdx = nextIdx;
      this.triggerLineAdvancePulse();
      this.smoothPosMs = this.internalSmoothPosMs;
      this.lastLyricUiPushMs = now;
    } else if (now - this.lastLyricUiPushMs >= 16) {
      this.lastLyricUiPushMs = now;
      if (Math.abs(this.internalSmoothPosMs - this.smoothPosMs) >= 1) {
        this.smoothPosMs = this.internalSmoothPosMs;
      }
      if (playing) {
        if (activeStyle === 'steps') {
          const targetVu = Math.min(1.0, Math.max(0.12, this.subBass * 0.62 + this.beatBoost * 0.48 + this.wordPulse * 0.16));
          this.internalVuEnergy = targetVu;
          if (Math.abs(targetVu - this.vuEnergy) > 0.015) {
            this.vuEnergy = targetVu;
          }
        }
      } else {
        if (Math.abs(this.internalVuEnergy - this.vuEnergy) > 0.012 || (this.vuEnergy > 0 && this.internalVuEnergy < IDLE_SILENCE_THRESHOLD)) {
          this.vuEnergy = this.internalVuEnergy < IDLE_SILENCE_THRESHOLD ? 0 : this.internalVuEnergy;
        }
      }
    }

    if (!this.canvasReady || this.stageWidth <= 0 || this.stageHeight <= 0) {
      return;
    }

    // Advance harmonic clock & decay pulses
    if (playing) {
      this.pausedSettleSec = 0;
    } else {
      this.pausedSettleSec += dt;
    }
    const speed = playing ? 1.0 : 0.18;
    this.animPhase += dt * speed;
    this.beatBoost = Math.max(0, this.beatBoost - dt * (playing ? 1.85 : 2.4));
    this.wordPulse = Math.max(0, this.wordPulse - dt * 3.6);
    if (this.laserScanProgress < 1.0) {
      this.laserScanProgress = Math.min(1.0, this.laserScanProgress + dt * (playing ? 1.25 : 1.5));
    }

    // Multi-band musical energy envelopes derived smoothly from internalSmoothPosMs
    const posSec = this.internalSmoothPosMs / 1000;
    const t = this.animPhase;
    let targetBass = 0;
    let targetMid = 0;
    let targetHigh = 0;
    if (playing) {
      // Rhythmic sub-bass (~116 BPM harmonic cadence modulated by musical phrase)
      const kickRaw = Math.sin(posSec * 6.08) * 0.5 + 0.5;
      const kickSharp = kickRaw * kickRaw * kickRaw;
      const phraseBreath = 0.68 + 0.32 * Math.sin(posSec * 1.35 + 0.4);
      targetBass = Math.min(1.0, (0.24 + kickSharp * 0.56) * phraseBreath + this.beatBoost * 0.38);

      // Mid vocal/harmonic body
      const vocalWave = (Math.sin(posSec * 4.35 + t * 0.6) * 0.5 + 0.5) * 0.55
        + (Math.cos(posSec * 7.8 - t * 0.4) * 0.5 + 0.5) * 0.45;
      targetMid = Math.min(1.0, 0.22 + vocalWave * 0.52 + this.wordPulse * 0.30 + this.beatBoost * 0.18);

      // High-frequency sparkle/air shimmer
      const shimmerWave = (Math.sin(posSec * 11.4 + t * 2.1) * 0.5 + 0.5) * 0.5
        + (Math.cos(posSec * 16.2 - t * 1.7) * 0.5 + 0.5) * 0.5;
      targetHigh = Math.min(1.0, 0.16 + shimmerWave * 0.56 + this.wordPulse * 0.26);
    } else {
      this.internalVuEnergy = this.internalVuEnergy * Math.exp(-dt * 6.4);
    }

    const envAttack = Math.min(1, dt * 11.0);
    const envRelease = playing ? Math.min(1, dt * 4.8) : Math.min(1, 1 - Math.exp(-dt * 6.4));
    this.subBass += (targetBass - this.subBass) * (targetBass > this.subBass ? envAttack : envRelease);
    this.midEnergy += (targetMid - this.midEnergy) * (targetMid > this.midEnergy ? envAttack : envRelease);
    this.highSparkle += (targetHigh - this.highSparkle) * (targetHigh > this.highSparkle ? envAttack : envRelease);

    // Advance interactive tap & vocal ripples
    for (let i = this.tapRipples.length - 1; i >= 0; i--) {
      const r = this.tapRipples[i];
      r.age += dt / r.duration;
      if (r.age >= 1.0) {
        this.tapRipples.splice(i, 1);
      }
    }

    // Advance world-specific particle & spectrum simulations
    if (activeStyle === 'flow') {
      this.stepBokehParticles(dt, playing);
    } else if (activeStyle === 'steps') {
      this.stepPrismSpectrum(dt, playing, posSec, t);
    } else {
      this.stepDustMotes(dt, playing);
    }

    // Auto-sleep VSync loop once paused envelopes and ripples have cleanly settled
    if (!playing) {
      const isSettled =
        this.pausedSettleSec >= IDLE_SETTLE_MIN_SEC &&
        this.subBass < IDLE_SILENCE_THRESHOLD &&
        this.midEnergy < IDLE_SILENCE_THRESHOLD &&
        this.highSparkle < IDLE_SILENCE_THRESHOLD &&
        this.beatBoost < IDLE_SILENCE_THRESHOLD &&
        this.wordPulse < IDLE_SILENCE_THRESHOLD &&
        this.internalVuEnergy < IDLE_SILENCE_THRESHOLD &&
        this.laserScanProgress >= 1.0 - IDLE_SILENCE_THRESHOLD &&
        this.tapRipples.length === 0;
      if (isSettled) {
        this.subBass = 0;
        this.midEnergy = 0;
        this.highSparkle = 0;
        this.beatBoost = 0;
        this.wordPulse = 0;
        this.internalVuEnergy = 0;
        this.vuEnergy = 0;
        this.laserScanProgress = 1.0;
        this.lastDrawMs = now;
        this.renderFrame();
        this.stopVsyncLoop();
        return;
      }
    }

    if (now - this.lastDrawMs >= CANVAS_FRAME_MIN_MS) {
      this.lastDrawMs = now;
      this.renderFrame();
    }
  }

  private stepBokehParticles(dt: number, playing: boolean): void {
    const t = this.animPhase;
    const speedScale = playing ? (1.15 + this.subBass * 0.55) : 0.22;
    for (let i = 0; i < this.bokehParticles.length; i++) {
      const p = this.bokehParticles[i];
      p.y -= p.speedY * dt * speedScale;
      p.x += Math.sin(t * (0.65 + p.depthLayer * 0.25) + p.phase) * p.driftX * dt * (playing ? 1.2 : 0.3);
      if (p.y < -0.08) {
        p.y = 1.08;
        p.x = ((i * 0.137 + t * 0.09) % 1.0 + 1.0) % 1.0;
      }
      if (p.x < -0.06) {
        p.x = 1.06;
      } else if (p.x > 1.06) {
        p.x = -0.06;
      }
    }
  }

  private stepPrismSpectrum(dt: number, playing: boolean, posSec: number, t: number): void {
    const count = this.spectrumBars.length;
    const half = (count - 1) * 0.5;
    for (let i = 0; i < count; i++) {
      const centerDist = Math.abs(i - half) / half; // 0 at center, 1 at wings
      const symIdx = Math.abs(i - half);
      let target = 0.04;
      if (playing) {
        const bassMask = Math.max(0, 1.0 - centerDist * 1.55);
        const midMask = Math.max(0, 1.0 - Math.abs(centerDist - 0.48) * 2.1);
        const highMask = Math.max(0, (centerDist - 0.42) * 1.72);

        const wBass = Math.sin(t * 4.8 + symIdx * 0.42) * 0.5 + 0.5;
        const wMid = Math.cos(posSec * 6.4 - symIdx * 0.68) * 0.5 + 0.5;
        const wHigh = Math.sin(posSec * 12.2 + symIdx * 1.25 + t * 2.4) * 0.5 + 0.5;
        // Subtle stereo asymmetry so left & right feel authentically stereo yet balanced
        const stereoTilt = 1.0 + 0.09 * Math.sin(posSec * 3.1 + (i < half ? 0 : 1.7));

        const combined =
          bassMask * (0.34 + this.subBass * 0.72) * (0.62 + wBass * 0.46) +
          midMask * (0.24 + this.midEnergy * 0.62) * (0.55 + wMid * 0.52) +
          highMask * (0.14 + this.highSparkle * 0.54) * (0.48 + wHigh * 0.58) +
          this.beatBoost * (0.26 * bassMask + 0.14 * midMask) +
          this.wordPulse * (0.15 * midMask + 0.12 * highMask);

        target = Math.min(1.0, Math.max(0.05, combined * stereoTilt));
      } else {
        target = 0.03;
      }

      const cur = this.spectrumBars[i];
      const rate = target > cur ? 16.5 : 7.2;
      const next = cur + (target - cur) * Math.min(1, dt * rate);
      this.spectrumBars[i] = next;

      // Gravity-accelerated peak-hold diamonds
      if (next >= this.spectrumPeaks[i]) {
        this.spectrumPeaks[i] = next;
        this.spectrumPeakVel[i] = 0;
      } else {
        this.spectrumPeakVel[i] = Math.min(1.4, this.spectrumPeakVel[i] + dt * 1.35);
        this.spectrumPeaks[i] = Math.max(next, this.spectrumPeaks[i] - this.spectrumPeakVel[i] * dt);
      }
    }
  }

  private stepDustMotes(dt: number, playing: boolean): void {
    const t = this.animPhase;
    const speedScale = playing ? (1.0 + this.midEnergy * 0.45) : 0.25;
    for (let i = 0; i < this.dustMotes.length; i++) {
      const m = this.dustMotes[i];
      m.x += (m.vx + Math.sin(t * 0.7 + m.phase) * 0.012) * dt * speedScale;
      m.y += m.vy * dt * speedScale;
      if (m.y < -0.04) {
        m.y = 1.04;
        m.x = ((i * 0.193 + t * 0.07) % 1.0 + 1.0) % 1.0;
      }
      if (m.x < -0.04) {
        m.x = 1.04;
      } else if (m.x > 1.04) {
        m.x = -0.04;
      }
    }
  }

  private renderFrame(): void {
    if (this.lifecycle.inBackground || !this.canvasReady || this.stageWidth <= 0 || this.stageHeight <= 0) {
      return;
    }
    const ctx = this.canvasCtx;
    const w = this.stageWidth;
    const h = this.stageHeight;
    ctx.clearRect(0, 0, w, h);

    const pal = this.activePalette();
    const style = this.stageStyle();
    const playingAlpha = style === 'tilt'
      ? (this.store.isPlaying ? 1.0 : 0.52)
      : (this.store.isPlaying ? 1.0 : 0.56);
    this.ensureGradientCache(ctx, w, h, pal, style, playingAlpha);
    if (style === 'flow') {
      this.drawFlowLiquidNebula(ctx, w, h, pal);
    } else if (style === 'steps') {
      this.drawStepsPrismMatrix(ctx, w, h, pal);
    } else {
      this.drawTiltAnamorphicStage(ctx, w, h, pal);
    }
  }

  // ============================================================================
  // WORLD 1: FLOW — 「液态极光星云 · Liquid Nebula & Silk Lightfield」
  // ============================================================================
  private drawFlowLiquidNebula(ctx: CanvasRenderingContext2D, w: number, h: number, pal: StagePalette): void {
    const t = this.animPhase;
    const playingAlpha = this.store.isPlaying ? 1.0 : 0.56;
    const minDim = Math.min(w, h);
    const bassBreath = 1.0 + this.subBass * 0.24 + this.beatBoost * 0.14;

    // Layer 1: 4 Fluid Organic Mesh Orbs moving along smooth Lissajous orbits
    for (let i = 0; i < FLOW_ORB_CONFIGS.length; i++) {
      const cfg = FLOW_ORB_CONFIGS[i];
      const ox = w * (cfg[0] + Math.sin(t * cfg[4] + cfg[6]) * cfg[2]);
      const oy = h * (cfg[1] + Math.cos(t * cfg[5] + cfg[6] * 1.3) * cfg[3]);
      const r = minDim * cfg[7] * bassBreath * (0.94 + 0.08 * Math.sin(t * 0.9 + i * 1.7));
      const rgb = this.paletteRgbBySlot(pal, cfg[8]);
      const peakAlpha = (cfg[9] + this.wordPulse * 0.06) * playingAlpha;

      const grad = ctx.createRadialGradient(ox, oy, 2, ox, oy, r);
      grad.addColorStop(0.0, `rgba(${rgb}, ${peakAlpha.toFixed(3)})`);
      grad.addColorStop(0.38, `rgba(${rgb}, ${(peakAlpha * 0.52).toFixed(3)})`);
      grad.addColorStop(0.72, `rgba(${rgb}, ${(peakAlpha * 0.14).toFixed(3)})`);
      grad.addColorStop(1.0, `rgba(${rgb}, 0)`);
      ctx.fillStyle = grad;
      ctx.beginPath();
      ctx.arc(ox, oy, r, 0, Math.PI * 2);
      ctx.fill();
    }

    // Layer 2: 3D Volumetric Silk Ribbons (wide aura band + silk core thread + perpendicular shimmer filaments)
    const ribbonCount = 3;
    const sampleCount = SILK_SAMPLE_COUNT;
    const dx = w / sampleCount;

    for (let rIdx = 0; rIdx < ribbonCount; rIdx++) {
      const depthFactor = 0.72 + rIdx * 0.16; // back to front depth
      const baseY = h * (0.37 + rIdx * 0.13);
      const ampY = Math.min(48, h * (0.075 + rIdx * 0.022)) * (0.9 + this.midEnergy * 0.35 + this.beatBoost * 0.22);
      const maxThickness = (14 + rIdx * 7) * (0.85 + this.subBass * 0.38);
      const phase = t * (0.68 + rIdx * 0.22) + rIdx * 2.15;
      const freq1 = (0.0095 + rIdx * 0.0024) * (380 / Math.max(260, w));
      const freq2 = freq1 * 1.85;
      const twistFreq = freq1 * 1.32;

      const rgbA = this.paletteRgbBySlot(pal, rIdx % 3);
      const rgbB = this.paletteRgbBySlot(pal, (rIdx + 1) % 3);

      // Compute spine & twisted upper/lower edges into pre-allocated Float64Arrays (zero per-frame alloc)
      const spineX = this.silkSpineX;
      const spineY = this.silkSpineY;
      const upperY = this.silkUpperY;
      const lowerY = this.silkLowerY;
      const halfThick = this.silkHalfThick;

      for (let s = 0; s <= sampleCount; s++) {
        const px = s * dx;
        const normX = s / sampleCount;
        const edgeFade = Math.sin(normX * Math.PI); // taper gracefully at screen edges
        const cy = baseY
          + Math.sin(px * freq1 + phase) * ampY
          + Math.cos(px * freq2 - phase * 0.65) * (ampY * 0.42);
        // 3D silk twist width varies smoothly along the ribbon
        const twist = 0.28 + 0.72 * Math.abs(Math.sin(px * twistFreq + phase * 0.85 + rIdx));
        const ht = maxThickness * twist * (0.35 + 0.65 * edgeFade);
        spineX[s] = px;
        spineY[s] = cy;
        upperY[s] = cy - ht;
        lowerY[s] = cy + ht;
        halfThick[s] = ht;
      }

      // 2a. Wide translucent sculptural silk band (floating in 3D, NOT bottom-filled!)
      const bandGrad = ctx.createLinearGradient(0, baseY - ampY, w, baseY + ampY);
      bandGrad.addColorStop(0.0, `rgba(${rgbA}, 0)`);
      bandGrad.addColorStop(0.22, `rgba(${rgbA}, ${(0.20 * depthFactor * playingAlpha).toFixed(3)})`);
      bandGrad.addColorStop(0.55, `rgba(${rgbB}, ${(0.26 * depthFactor * playingAlpha).toFixed(3)})`);
      bandGrad.addColorStop(0.82, `rgba(${pal.highlightRgb}, ${(0.16 * depthFactor * playingAlpha).toFixed(3)})`);
      bandGrad.addColorStop(1.0, `rgba(${rgbB}, 0)`);

      ctx.fillStyle = bandGrad;
      ctx.beginPath();
      ctx.moveTo(spineX[0], upperY[0]);
      for (let s = 1; s <= sampleCount; s++) {
        ctx.lineTo(spineX[s], upperY[s]);
      }
      for (let s = sampleCount; s >= 0; s--) {
        ctx.lineTo(spineX[s], lowerY[s]);
      }
      ctx.closePath();
      ctx.fill();

      // 2b. Perpendicular silk shimmer filaments across the twisted ribbon surface
      ctx.lineWidth = 0.85;
      for (let s = 2; s < sampleCount - 1; s += 2) {
        const slope = (spineY[s + 1] - spineY[s - 1]) / (2 * dx);
        const invLen = 1.0 / Math.hypot(1, slope);
        const nx = -slope * invLen;
        const ny = invLen;
        const ht = halfThick[s] * 0.92;
        const shimmer = 0.25 + 0.75 * (Math.sin(t * 2.8 + s * 0.55 + rIdx * 2.0) * 0.5 + 0.5);
        const filAlpha = (0.12 + this.highSparkle * 0.20 + this.wordPulse * 0.14) * shimmer * depthFactor * playingAlpha;
        ctx.strokeStyle = `rgba(${pal.highlightRgb}, ${filAlpha.toFixed(3)})`;
        ctx.beginPath();
        ctx.moveTo(spineX[s] - nx * ht, spineY[s] - ny * ht);
        ctx.lineTo(spineX[s] + nx * ht, spineY[s] + ny * ht);
        ctx.stroke();
      }

      // 2c. Soft wide aura stroke along the ribbon spine
      const auraGrad = ctx.createLinearGradient(0, 0, w, 0);
      auraGrad.addColorStop(0.0, `rgba(${rgbA}, 0)`);
      auraGrad.addColorStop(0.25, `rgba(${rgbA}, ${(0.24 * playingAlpha).toFixed(3)})`);
      auraGrad.addColorStop(0.55, `rgba(${pal.highlightRgb}, ${(0.34 * playingAlpha).toFixed(3)})`);
      auraGrad.addColorStop(0.85, `rgba(${rgbB}, ${(0.20 * playingAlpha).toFixed(3)})`);
      auraGrad.addColorStop(1.0, `rgba(${rgbB}, 0)`);
      ctx.strokeStyle = auraGrad;
      ctx.lineWidth = (5.0 + rIdx * 1.4) * (1.0 + this.wordPulse * 0.25);
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(spineX[0], spineY[0]);
      for (let s = 1; s <= sampleCount; s++) {
        ctx.lineTo(spineX[s], spineY[s]);
      }
      ctx.stroke();

      // 2d. Crisp luminous silk core thread
      const coreGrad = ctx.createLinearGradient(0, 0, w, 0);
      coreGrad.addColorStop(0.0, `rgba(${pal.highlightRgb}, 0)`);
      coreGrad.addColorStop(0.20, `rgba(${pal.accentRgb}, ${(0.52 * playingAlpha).toFixed(3)})`);
      coreGrad.addColorStop(0.50, `rgba(${pal.highlightRgb}, ${(0.78 * playingAlpha).toFixed(3)})`);
      coreGrad.addColorStop(0.80, `rgba(${pal.primaryRgb}, ${(0.48 * playingAlpha).toFixed(3)})`);
      coreGrad.addColorStop(1.0, `rgba(${pal.highlightRgb}, 0)`);
      ctx.strokeStyle = coreGrad;
      ctx.lineWidth = rIdx === 2 ? 1.7 : 1.25;
      ctx.beginPath();
      ctx.moveTo(spineX[0], spineY[0]);
      for (let s = 1; s <= sampleCount; s++) {
        ctx.lineTo(spineX[s], spineY[s]);
      }
      ctx.stroke();
    }

    // Layer 3: Concentric Harmonic Ripples (vocal line pulses + interactive taps)
    this.drawHarmonicRipples(ctx, w, h, pal, playingAlpha, false);

    // Layer 4: 3-Depth Parallax Bokeh Stardust (36 particles)
    for (let i = 0; i < this.bokehParticles.length; i++) {
      const p = this.bokehParticles[i];
      const px = p.x * w;
      const py = p.y * h;
      const rgb = this.paletteRgbBySlot(pal, p.colorSlot);

      if (p.depthLayer === 0) {
        // Far micro-star pinpoint
        const twinkle = 0.25 + 0.75 * (Math.sin(t * 3.8 + p.phase) * 0.5 + 0.5);
        const alpha = (0.35 + this.highSparkle * 0.45) * twinkle * playingAlpha;
        ctx.fillStyle = `rgba(${pal.highlightRgb}, ${alpha.toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(px, py, p.radius, 0, Math.PI * 2);
        ctx.fill();
      } else if (p.depthLayer === 1) {
        // Mid drifting luminous ember
        const twinkle = 0.40 + 0.60 * (Math.sin(t * 2.5 + p.phase) * 0.5 + 0.5);
        const r = p.radius * (1.0 + this.wordPulse * 0.28 + this.beatBoost * 0.22);
        const alpha = 0.68 * twinkle * playingAlpha;
        const g = ctx.createRadialGradient(px, py, 0, px, py, r * 2.4);
        g.addColorStop(0.0, `rgba(${pal.highlightRgb}, ${alpha.toFixed(3)})`);
        g.addColorStop(0.40, `rgba(${rgb}, ${(alpha * 0.55).toFixed(3)})`);
        g.addColorStop(1.0, `rgba(${rgb}, 0)`);
        ctx.fillStyle = g;
        ctx.beginPath();
        ctx.arc(px, py, r * 2.4, 0, Math.PI * 2);
        ctx.fill();
      } else {
        // Near soft out-of-focus photographic bokeh orb with delicate rim
        const breathe = 0.88 + 0.24 * Math.sin(t * 1.4 + p.phase);
        const r = p.radius * breathe * (1.0 + this.subBass * 0.20);
        const alpha = (0.20 + this.midEnergy * 0.14) * playingAlpha;
        const g = ctx.createRadialGradient(px, py, r * 0.1, px, py, r);
        g.addColorStop(0.0, `rgba(${rgb}, ${(alpha * 0.35).toFixed(3)})`);
        g.addColorStop(0.68, `rgba(${rgb}, ${(alpha * 0.55).toFixed(3)})`);
        g.addColorStop(0.86, `rgba(${pal.highlightRgb}, ${(alpha * 0.72).toFixed(3)})`);
        g.addColorStop(1.0, `rgba(${rgb}, 0)`);
        ctx.fillStyle = g;
        ctx.beginPath();
        ctx.arc(px, py, r, 0, Math.PI * 2);
        ctx.fill();
      }
    }
  }

  // ============================================================================
  // WORLD 2: STEPS — 「立体声学棱镜 · Kinetic Prism Matrix & Stereo Spectrum」
  // ============================================================================
  private drawStepsPrismMatrix(ctx: CanvasRenderingContext2D, w: number, h: number, pal: StagePalette): void {
    const t = this.animPhase;
    const playingAlpha = this.store.isPlaying ? 1.0 : 0.56;
    const horizonY = h * (this.compactMode ? 0.74 : 0.73);
    const vanishX = w * 0.5;

    // 0. Subtle atmospheric concert wash behind upper stepped typography
    const upperGlow = ctx.createRadialGradient(w * 0.18, h * 0.34, 8, w * 0.18, h * 0.34, Math.min(w, h) * 0.58);
    upperGlow.addColorStop(0.0, `rgba(${pal.primaryRgb}, ${((0.24 + this.beatBoost * 0.14) * playingAlpha).toFixed(3)})`);
    upperGlow.addColorStop(0.55, `rgba(${pal.secondaryRgb}, ${(0.10 * playingAlpha).toFixed(3)})`);
    upperGlow.addColorStop(1.0, 'rgba(0, 0, 0, 0)');
    ctx.fillStyle = upperGlow;
    ctx.fillRect(0, 0, w, h);

    // Layer 1a: Subtle Overhead Ceiling Light-Truss Perspective Lines
    const ceilingBottomY = h * 0.20;
    ctx.save();
    ctx.lineWidth = 0.7;
    for (let i = -5; i <= 5; i++) {
      const topX = vanishX + i * (w * 0.16);
      const botX = vanishX + i * (w * 0.065);
      ctx.strokeStyle = this.cachedStepsTrussGrads[i + 5];
      ctx.beginPath();
      ctx.moveTo(topX, 0);
      ctx.lineTo(botX, ceilingBottomY);
      ctx.stroke();
    }
    // Two delicate ceiling cross-truss ribs with highSparkle node glints
    for (let row = 0; row < 2; row++) {
      const ry = h * (0.055 + row * 0.068);
      const ribAlpha = (0.10 - row * 0.03 + this.highSparkle * 0.05) * playingAlpha;
      ctx.strokeStyle = `rgba(${pal.highlightRgb}, ${ribAlpha.toFixed(3)})`;
      ctx.beginPath();
      ctx.moveTo(w * 0.06, ry);
      ctx.lineTo(w * 0.94, ry);
      ctx.stroke();
    }
    ctx.restore();

    // Layer 1b: Audio-Displaced 3D Perspective Stage Floor Grid
    ctx.save();
    const floorH = Math.max(20, h - horizonY);
    for (let i = -7; i <= 7; i++) {
      const topX = vanishX + i * (w * 0.048);
      const botX = vanishX + i * (w * 0.175);
      ctx.strokeStyle = this.cachedStepsFloorLineGrads[i + 7];
      ctx.lineWidth = i === 0 ? 1.0 : 0.75;
      ctx.beginPath();
      ctx.moveTo(topX, horizonY);
      ctx.lineTo(botX, h);
      ctx.stroke();
    }

    // Scrolling wave-displaced horizontal depth ribs rippling outward on beats
    const ribCount = 7;
    const ribSteps = 22;
    const ribDx = w / ribSteps;
    for (let row = 0; row < ribCount; row++) {
      const p = ((row / ribCount) + (t * 0.26) % (1 / ribCount));
      const ease = p * p;
      const baseY = horizonY + ease * floorH;
      const dispAmp = (3.5 + this.subBass * 6.5 + this.beatBoost * 8.0) * ease;
      const ribAlpha = (0.08 + 0.24 * ease + this.beatBoost * 0.10 * ease) * playingAlpha;
      ctx.strokeStyle = `rgba(${row % 2 === 0 ? pal.accentRgb : pal.primaryRgb}, ${ribAlpha.toFixed(3)})`;
      ctx.lineWidth = 0.75 + ease * 0.65;
      ctx.beginPath();
      for (let s = 0; s <= ribSteps; s++) {
        const px = s * ribDx;
        const distNorm = Math.abs(px - vanishX) / (w * 0.5);
        const rippleWave = Math.sin(distNorm * 5.2 - t * 4.4 - row * 0.7) * dispAmp;
        const py = Math.min(h - 1, Math.max(horizonY + 1, baseY + rippleWave));
        if (s === 0) {
          ctx.moveTo(px, py);
        } else {
          ctx.lineTo(px, py);
        }
      }
      ctx.stroke();
    }
    ctx.restore();

    // Horizon core bloom behind spectrum center
    const coreBloomR = Math.min(w * 0.52, h * 0.32) * (0.9 + this.subBass * 0.35 + this.beatBoost * 0.2);
    const coreBloom = ctx.createRadialGradient(vanishX, horizonY, 4, vanishX, horizonY, coreBloomR);
    coreBloom.addColorStop(0.0, `rgba(${pal.primaryRgb}, ${((0.36 + this.subBass * 0.18) * playingAlpha).toFixed(3)})`);
    coreBloom.addColorStop(0.45, `rgba(${pal.accentRgb}, ${(0.14 * playingAlpha).toFixed(3)})`);
    coreBloom.addColorStop(1.0, 'rgba(0, 0, 0, 0)');
    ctx.fillStyle = coreBloom;
    ctx.beginPath();
    ctx.arc(vanishX, horizonY, coreBloomR, 0, Math.PI * 2);
    ctx.fill();

    // Layer 2: 48-Band Dual-Mirror Crystalline Prism Spectrum
    const count = this.spectrumBars.length;
    const sidePad = this.compactMode ? 18 : 16;
    const usableW = Math.max(60, w - sidePad * 2);
    const slotW = usableW / count;
    const barW = Math.max(1.8, slotW * 0.58);
    const maxBarH = this.compactMode ? Math.min(72, h * 0.23) : Math.min(114, h * 0.24);
    const baseY = horizonY;

    const barGrad = this.cachedStepsBarGrad!;
    const reflectGrad = this.cachedStepsReflectGrad!;

    ctx.globalAlpha = playingAlpha;
    for (let i = 0; i < count; i++) {
      const val = this.spectrumBars[i];
      const peak = this.spectrumPeaks[i];
      const bh = Math.max(2.5, val * maxBarH);
      const bx = sidePad + i * slotW + (slotW - barW) * 0.5;
      const by = baseY - bh;

      // Upper crystalline prism bar
      ctx.fillStyle = barGrad;
      this.fillRoundedBar(ctx, bx, by, barW, bh, Math.min(barW * 0.45, 2.2));

      // Crisp 1px crystalline specular inner highlight edge
      if (bh > 8) {
        ctx.fillStyle = `rgba(${pal.highlightRgb}, ${(0.38 + val * 0.32).toFixed(3)})`;
        ctx.fillRect(bx + 0.3, by + 1.0, Math.max(0.8, barW * 0.28), Math.max(2, bh * 0.55));
      }

      // Floating gravity peak-hold crystalline diamond cap
      const peakH = Math.max(5, peak * maxBarH);
      const peakCenterY = baseY - peakH - 5.0;
      const peakCenterX = bx + barW * 0.5;
      const dHalfW = Math.max(1.5, barW * 0.55);
      const dHalfH = Math.max(1.6, Math.min(2.6, barW * 0.62));
      ctx.fillStyle = `rgba(${pal.highlightRgb}, ${(0.58 + peak * 0.40).toFixed(3)})`;
      ctx.beginPath();
      ctx.moveTo(peakCenterX, peakCenterY - dHalfH);
      ctx.lineTo(peakCenterX + dHalfW, peakCenterY);
      ctx.lineTo(peakCenterX, peakCenterY + dHalfH);
      ctx.lineTo(peakCenterX - dHalfW, peakCenterY);
      ctx.closePath();
      ctx.fill();

      // Attenuated floor mirror reflection
      ctx.fillStyle = reflectGrad;
      this.fillRoundedBar(ctx, bx, baseY + 2, barW, bh * 0.38, Math.min(barW * 0.35, 1.6));
    }
    ctx.globalAlpha = 1.0;

    // Layer 3: Beat-Synced Horizon Laser Scan + Photonic Spark Pulse
    // Soft horizon glow strip
    const glowStrip = ctx.createLinearGradient(0, baseY - 5, 0, baseY + 5);
    glowStrip.addColorStop(0.0, `rgba(${pal.primaryRgb}, 0)`);
    glowStrip.addColorStop(0.5, `rgba(${pal.accentRgb}, ${((0.26 + this.beatBoost * 0.28) * playingAlpha).toFixed(3)})`);
    glowStrip.addColorStop(1.0, `rgba(${pal.primaryRgb}, 0)`);
    ctx.fillStyle = glowStrip;
    ctx.fillRect(0, baseY - 5, w, 10);

    // Razor-thin horizon laser hairline
    ctx.fillStyle = this.cachedStepsLaserGrad!;
    ctx.fillRect(0, baseY - 0.6, w, 1.3);

    // Traveling photonic spark pulse triggered on every lyric line advance
    if (this.laserScanProgress < 1.0) {
      const sp = this.laserScanProgress;
      const eased = 1 - Math.pow(1 - sp, 2.2);
      const sparkX = this.laserScanDirection > 0 ? eased * w : (1 - eased) * w;
      const sparkAlpha = Math.sin(sp * Math.PI) * playingAlpha;
      const tailLen = Math.min(130, w * 0.28);

      const sparkGrad = ctx.createLinearGradient(sparkX - tailLen, baseY, sparkX + tailLen, baseY);
      sparkGrad.addColorStop(0.0, `rgba(${pal.highlightRgb}, 0)`);
      sparkGrad.addColorStop(0.42, `rgba(${pal.accentRgb}, ${(0.68 * sparkAlpha).toFixed(3)})`);
      sparkGrad.addColorStop(0.50, `rgba(${pal.highlightRgb}, ${(0.98 * sparkAlpha).toFixed(3)})`);
      sparkGrad.addColorStop(0.58, `rgba(${pal.accentRgb}, ${(0.68 * sparkAlpha).toFixed(3)})`);
      sparkGrad.addColorStop(1.0, `rgba(${pal.highlightRgb}, 0)`);
      ctx.fillStyle = sparkGrad;
      ctx.fillRect(sparkX - tailLen, baseY - 1.5, tailLen * 2, 3.0);

      // Pinpoint star halo at spark core
      const starGrad = ctx.createRadialGradient(sparkX, baseY, 0, sparkX, baseY, 16);
      starGrad.addColorStop(0.0, `rgba(${pal.highlightRgb}, ${(0.95 * sparkAlpha).toFixed(3)})`);
      starGrad.addColorStop(0.4, `rgba(${pal.primaryRgb}, ${(0.45 * sparkAlpha).toFixed(3)})`);
      starGrad.addColorStop(1.0, `rgba(${pal.primaryRgb}, 0)`);
      ctx.fillStyle = starGrad;
      ctx.beginPath();
      ctx.arc(sparkX, baseY, 16, 0, Math.PI * 2);
      ctx.fill();
    }

    // Interactive tap ripples
    this.drawHarmonicRipples(ctx, w, h, pal, playingAlpha, false);
  }

  // ============================================================================
  // WORLD 3: TILT — 「变形宽银幕演唱会 · Anamorphic Concert Stage & Volumetric God-Rays」
  // ============================================================================
  private drawTiltAnamorphicStage(ctx: CanvasRenderingContext2D, w: number, h: number, pal: StagePalette): void {
    const t = this.animPhase;
    const playingAlpha = this.store.isPlaying ? 1.0 : 0.52;
    const minDim = Math.min(w, h);
    const boost = 1.0 + this.beatBoost * 0.28 + this.subBass * 0.16;

    // Layer 1a: Warm Rim-Lit Stage Halo Backlight behind the lyric focus point
    const haloX = w * (0.48 + 0.04 * Math.sin(t * 0.42));
    const haloY = h * (0.45 + 0.03 * Math.cos(t * 0.36));
    const haloR = minDim * (0.50 + this.subBass * 0.12 + this.beatBoost * 0.08);
    const haloGrad = ctx.createRadialGradient(haloX, haloY, 6, haloX, haloY, haloR);
    haloGrad.addColorStop(0.0, `rgba(${pal.accentRgb}, ${((0.24 + this.beatBoost * 0.10) * playingAlpha).toFixed(3)})`);
    haloGrad.addColorStop(0.42, `rgba(${pal.primaryRgb}, ${(0.16 * playingAlpha).toFixed(3)})`);
    haloGrad.addColorStop(1.0, 'rgba(0, 0, 0, 0)');
    ctx.fillStyle = haloGrad;
    ctx.beginPath();
    ctx.arc(haloX, haloY, haloR, 0, Math.PI * 2);
    ctx.fill();

    // Layer 1b: Swirling Stage-Floor Dry-Ice Mist (3 overlapping elliptical fog banks)
    for (let i = 0; i < TILT_MIST_CONFIGS.length; i++) {
      const mc = TILT_MIST_CONFIGS[i];
      const mx = w * (mc[0] + Math.sin(t * mc[3] + i * 2.1) * mc[2]);
      const my = h * (mc[1] + Math.cos(t * 0.4 + i) * 0.02);
      const rx = w * mc[4] * (0.95 + this.subBass * 0.10);
      const ry = h * mc[5] * (0.92 + this.subBass * 0.15);

      ctx.save();
      ctx.translate(mx, my);
      ctx.scale(Math.max(0.05, rx / 100), Math.max(0.05, ry / 100));
      ctx.fillStyle = this.cachedTiltMistGrads[i];
      ctx.beginPath();
      ctx.arc(0, 0, 100, 0, Math.PI * 2);
      ctx.fill();
      ctx.restore();
    }

    // Layer 2: 5 Multi-Pass Volumetric Concert God-Rays from overhead truss fixtures
    const beamLen = Math.hypot(w, h) * 1.12;

    for (let i = 0; i < TILT_BEAM_CONFIGS.length; i++) {
      const cfg = TILT_BEAM_CONFIGS[i];
      const ox = w * cfg[0];
      const oy = -14;
      const angleDeg = cfg[1] + Math.sin(t * cfg[3] + i * 1.45) * cfg[2];
      const angleRad = angleDeg * Math.PI / 180;
      const dirX = Math.sin(angleRad);
      const dirY = Math.cos(angleRad);
      const tx = ox + dirX * beamLen;
      const ty = oy + dirY * beamLen;
      const spread = w * cfg[4] * boost;
      const rgb = this.paletteRgbBySlot(pal, cfg[5]);
      const beamEnergy = (0.76 + 0.24 * Math.sin(t * 1.8 + i * 1.2) + this.beatBoost * 0.35) * playingAlpha;

      // Save cone geometry for real-time dust-mote illumination
      const cone = this.spotlightCones[i];
      cone.ox = ox;
      cone.oy = oy;
      cone.dirX = dirX;
      cone.dirY = dirY;
      cone.halfSpreadTan = (spread * 1.12) / beamLen;
      cone.length = beamLen;
      cone.colorRgb = rgb;
      cone.intensity = Math.min(1.2, beamEnergy);

      // Perpendicular axis at tip for clean symmetric cone
      const perpX = dirY;
      const perpY = -dirX;

      // Pass 1: Wide outer atmospheric haze
      const outerGrad = ctx.createLinearGradient(ox, oy, tx, ty);
      outerGrad.addColorStop(0.0, `rgba(${rgb}, ${(0.18 * beamEnergy).toFixed(3)})`);
      outerGrad.addColorStop(0.45, `rgba(${rgb}, ${(0.075 * beamEnergy).toFixed(3)})`);
      outerGrad.addColorStop(1.0, `rgba(${rgb}, 0)`);
      ctx.fillStyle = outerGrad;
      ctx.beginPath();
      ctx.moveTo(ox - perpX * 14, oy - perpY * 14);
      ctx.lineTo(ox + perpX * 14, oy + perpY * 14);
      ctx.lineTo(tx + perpX * spread * 1.48, ty + perpY * spread * 1.48);
      ctx.lineTo(tx - perpX * spread * 1.48, ty - perpY * spread * 1.48);
      ctx.closePath();
      ctx.fill();

      // Pass 2: Medium volumetric beam
      const midGrad = ctx.createLinearGradient(ox, oy, tx, ty);
      midGrad.addColorStop(0.0, `rgba(${rgb}, ${(0.24 * beamEnergy).toFixed(3)})`);
      midGrad.addColorStop(0.50, `rgba(${rgb}, ${(0.095 * beamEnergy).toFixed(3)})`);
      midGrad.addColorStop(1.0, `rgba(${rgb}, 0)`);
      ctx.fillStyle = midGrad;
      ctx.beginPath();
      ctx.moveTo(ox - perpX * 8, oy - perpY * 8);
      ctx.lineTo(ox + perpX * 8, oy + perpY * 8);
      ctx.lineTo(tx + perpX * spread * 0.85, ty + perpY * spread * 0.85);
      ctx.lineTo(tx - perpX * spread * 0.85, ty - perpY * spread * 0.85);
      ctx.closePath();
      ctx.fill();

      // Pass 3: Crisp inner specular core
      const coreGrad = ctx.createLinearGradient(ox, oy, tx, ty);
      coreGrad.addColorStop(0.0, `rgba(${pal.highlightRgb}, ${(0.34 * beamEnergy).toFixed(3)})`);
      coreGrad.addColorStop(0.32, `rgba(${rgb}, ${(0.12 * beamEnergy).toFixed(3)})`);
      coreGrad.addColorStop(0.75, `rgba(${rgb}, 0)`);
      coreGrad.addColorStop(1.0, `rgba(${rgb}, 0)`);
      ctx.fillStyle = coreGrad;
      ctx.beginPath();
      ctx.moveTo(ox - perpX * 3.5, oy - perpY * 3.5);
      ctx.lineTo(ox + perpX * 3.5, oy + perpY * 3.5);
      ctx.lineTo(tx + perpX * spread * 0.34, ty + perpY * spread * 0.34);
      ctx.lineTo(tx - perpX * spread * 0.34, ty - perpY * spread * 0.34);
      ctx.closePath();
      ctx.fill();

      // Pass 4: Overhead truss fixture flare at the top edge
      const fxY = 4;
      const flareR = 16 + this.beatBoost * 8;
      const fixGrad = ctx.createRadialGradient(ox, fxY, 0, ox, fxY, flareR);
      fixGrad.addColorStop(0.0, `rgba(${pal.highlightRgb}, ${(0.82 * playingAlpha).toFixed(3)})`);
      fixGrad.addColorStop(0.38, `rgba(${rgb}, ${(0.38 * playingAlpha).toFixed(3)})`);
      fixGrad.addColorStop(1.0, `rgba(${rgb}, 0)`);
      ctx.fillStyle = fixGrad;
      ctx.beginPath();
      ctx.arc(ox, fxY, flareR, 0, Math.PI * 2);
      ctx.fill();

      // Tiny anamorphic horizontal glint on fixture lamp
      const glintW = 28 + this.highSparkle * 22;
      const glintGrad = ctx.createLinearGradient(ox - glintW, fxY, ox + glintW, fxY);
      glintGrad.addColorStop(0.0, `rgba(${pal.highlightRgb}, 0)`);
      glintGrad.addColorStop(0.5, `rgba(${pal.highlightRgb}, ${(0.55 * playingAlpha).toFixed(3)})`);
      glintGrad.addColorStop(1.0, `rgba(${pal.highlightRgb}, 0)`);
      ctx.fillStyle = glintGrad;
      ctx.fillRect(ox - glintW, fxY - 0.8, glintW * 2, 1.6);
    }

    // Layer 3: Anamorphic Horizontal Cinema Lens Flares & Soft Chromatic Rings along -6 deg axis
    ctx.save();
    ctx.translate(w * 0.5, h * 0.48);
    ctx.rotate(-6.0 * Math.PI / 180);

    // Wide gossamer anamorphic optical streaks
    for (let k = -1; k <= 1; k++) {
      const yOff = k * (this.compactMode ? 48 : 74) + Math.sin(t * 0.95 + k * 1.4) * 7;
      const streakW = w * (k === 0 ? 0.92 : 0.62);
      const driftX = Math.sin(t * (0.55 + Math.abs(k) * 0.25) + k * 2.3) * (w * 0.16);
      const streakAlpha = (k === 0 ? 0.24 : 0.13) * (0.75 + this.highSparkle * 0.35 + this.wordPulse * 0.25) * playingAlpha;
      const streakRgb = k === 0 ? pal.highlightRgb : (k < 0 ? pal.accentRgb : pal.secondaryRgb);

      const sGrad = ctx.createLinearGradient(driftX - streakW * 0.5, yOff, driftX + streakW * 0.5, yOff);
      sGrad.addColorStop(0.0, `rgba(${streakRgb}, 0)`);
      sGrad.addColorStop(0.32, `rgba(${streakRgb}, ${(streakAlpha * 0.48).toFixed(3)})`);
      sGrad.addColorStop(0.50, `rgba(${pal.highlightRgb}, ${streakAlpha.toFixed(3)})`);
      sGrad.addColorStop(0.68, `rgba(${streakRgb}, ${(streakAlpha * 0.48).toFixed(3)})`);
      sGrad.addColorStop(1.0, `rgba(${streakRgb}, 0)`);
      ctx.fillStyle = sGrad;
      ctx.fillRect(driftX - streakW * 0.5, yOff - (k === 0 ? 1.2 : 0.65), streakW, k === 0 ? 2.4 : 1.3);
    }

    // Two subtle chromatic optical ghost rings drifting along the anamorphic lens axis
    for (let g = 0; g < 2; g++) {
      const gx = (g === 0 ? -1 : 1) * w * (0.20 + 0.08 * Math.sin(t * 0.5 + g * 2.2));
      const gy = (g === 0 ? -12 : 16) + Math.cos(t * 0.42 + g) * 6;
      const gr = (g === 0 ? 24 : 36) * (0.95 + this.midEnergy * 0.14);
      const ringAlpha = (0.14 + this.highSparkle * 0.10) * playingAlpha;
      const ringRgb = g === 0 ? pal.accentRgb : pal.secondaryRgb;

      ctx.strokeStyle = `rgba(${ringRgb}, ${ringAlpha.toFixed(3)})`;
      ctx.lineWidth = 1.4;
      ctx.beginPath();
      ctx.arc(gx, gy, gr, 0, Math.PI * 2);
      ctx.stroke();

      ctx.strokeStyle = `rgba(${pal.highlightRgb}, ${(ringAlpha * 0.55).toFixed(3)})`;
      ctx.lineWidth = 0.7;
      ctx.beginPath();
      ctx.arc(gx, gy, gr * 0.72, 0, Math.PI * 2);
      ctx.stroke();
    }
    ctx.restore();

    // Interactive tap ripples with anamorphic flare accent
    this.drawHarmonicRipples(ctx, w, h, pal, playingAlpha, true);

    // Layer 4: 30 Cone-Illuminated Floating Stage Dust Motes
    for (let i = 0; i < this.dustMotes.length; i++) {
      const m = this.dustMotes[i];
      const mx = m.x * w;
      const my = m.y * h;

      // Compute optical illumination from the 5 active spotlight beams
      let lit = 0;
      let litRgb = pal.highlightRgb;
      for (let b = 0; b < this.spotlightCones.length; b++) {
        const cone = this.spotlightCones[b];
        const vx = mx - cone.ox;
        const vy = my - cone.oy;
        const along = vx * cone.dirX + vy * cone.dirY;
        if (along > 10 && along < cone.length) {
          const perpDist = Math.abs(vx * cone.dirY - vy * cone.dirX);
          const halfW = 10 + along * cone.halfSpreadTan;
          if (perpDist < halfW) {
            const radialFactor = 1.0 - perpDist / halfW;
            const depthFactor = 1.0 - (along / cone.length) * 0.55;
            const contrib = radialFactor * radialFactor * depthFactor * cone.intensity;
            if (contrib > lit) {
              lit = contrib;
              litRgb = cone.colorRgb;
            }
          }
        }
      }

      const shimmer = 0.65 + 0.35 * Math.sin(t * 3.0 + m.phase);
      const clampedLit = Math.min(1.0, lit);
      const alpha = (0.09 + clampedLit * 0.82) * shimmer * playingAlpha;
      const r = m.radius * (0.85 + clampedLit * 0.75);

      if (clampedLit > 0.22) {
        // Illuminated mote inside a god-ray gets a warm luminous halo
        const mg = ctx.createRadialGradient(mx, my, 0, mx, my, r * 3.2);
        mg.addColorStop(0.0, `rgba(${pal.highlightRgb}, ${alpha.toFixed(3)})`);
        mg.addColorStop(0.45, `rgba(${litRgb}, ${(alpha * 0.52).toFixed(3)})`);
        mg.addColorStop(1.0, `rgba(${litRgb}, 0)`);
        ctx.fillStyle = mg;
        ctx.beginPath();
        ctx.arc(mx, my, r * 3.2, 0, Math.PI * 2);
        ctx.fill();
      } else {
        // Dim shadow mote outside beams
        ctx.fillStyle = `rgba(${pal.highlightRgb}, ${alpha.toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(mx, my, r, 0, Math.PI * 2);
        ctx.fill();
      }
    }
  }

  /**
   * Shared interactive tap & vocal harmonic ripple renderer
   */
  private drawHarmonicRipples(
    ctx: CanvasRenderingContext2D,
    w: number,
    h: number,
    pal: StagePalette,
    playingAlpha: number,
    anamorphicFlare: boolean
  ): void {
    const minDim = Math.min(w, h);
    for (let i = 0; i < this.tapRipples.length; i++) {
      const rp = this.tapRipples[i];
      const rx = rp.nx * w;
      const ry = rp.ny * h;
      const easeOut = 1 - Math.pow(1 - rp.age, 2.4);
      const fade = (1 - rp.age) * (1 - rp.age) * rp.strength * playingAlpha;
      if (fade <= 0.005) {
        continue;
      }
      const radius = 10 + easeOut * minDim * rp.maxRadiusRatio;
      const rgb = this.paletteRgbBySlot(pal, rp.colorSlot);

      // Soft localized glow bloom at origin during early birth
      if (rp.age < 0.45) {
        const birthFade = (1 - rp.age / 0.45) * 0.34 * rp.strength * playingAlpha;
        const bloomR = 18 + easeOut * 56;
        const bg = ctx.createRadialGradient(rx, ry, 0, rx, ry, bloomR);
        bg.addColorStop(0.0, `rgba(${pal.highlightRgb}, ${birthFade.toFixed(3)})`);
        bg.addColorStop(0.45, `rgba(${rgb}, ${(birthFade * 0.48).toFixed(3)})`);
        bg.addColorStop(1.0, `rgba(${rgb}, 0)`);
        ctx.fillStyle = bg;
        ctx.beginPath();
        ctx.arc(rx, ry, bloomR, 0, Math.PI * 2);
        ctx.fill();
      }

      // Primary expanding harmonic ring
      ctx.strokeStyle = `rgba(${pal.highlightRgb}, ${(fade * 0.56).toFixed(3)})`;
      ctx.lineWidth = Math.max(0.8, 2.2 * (1 - rp.age * 0.6));
      ctx.beginPath();
      ctx.arc(rx, ry, radius, 0, Math.PI * 2);
      ctx.stroke();

      // Secondary trailing chromatic echo ring
      if (radius > 22) {
        ctx.strokeStyle = `rgba(${rgb}, ${(fade * 0.34).toFixed(3)})`;
        ctx.lineWidth = 1.0;
        ctx.beginPath();
        ctx.arc(rx, ry, radius * 0.72, 0, Math.PI * 2);
        ctx.stroke();
      }

      // Optional subtle horizontal anamorphic streak for Tilt world
      if (anamorphicFlare && rp.age < 0.55) {
        const fw = radius * 1.9;
        const fa = (1 - rp.age / 0.55) * 0.42 * rp.strength * playingAlpha;
        const fg = ctx.createLinearGradient(rx - fw, ry, rx + fw, ry);
        fg.addColorStop(0.0, `rgba(${pal.highlightRgb}, 0)`);
        fg.addColorStop(0.5, `rgba(${pal.highlightRgb}, ${fa.toFixed(3)})`);
        fg.addColorStop(1.0, `rgba(${pal.highlightRgb}, 0)`);
        ctx.fillStyle = fg;
        ctx.fillRect(rx - fw, ry - 0.9, fw * 2, 1.8);
      }
    }
  }

  private fillRoundedBar(
    ctx: CanvasRenderingContext2D,
    x: number,
    y: number,
    w: number,
    h: number,
    r: number
  ): void {
    const rr = Math.min(r, w * 0.5, h * 0.5);
    ctx.beginPath();
    ctx.moveTo(x + rr, y);
    ctx.lineTo(x + w - rr, y);
    ctx.arcTo(x + w, y, x + w, y + rr, rr);
    ctx.lineTo(x + w, y + h - rr);
    ctx.arcTo(x + w, y + h, x + w - rr, y + h, rr);
    ctx.lineTo(x + rr, y + h);
    ctx.arcTo(x, y + h, x, y + h - rr, rr);
    ctx.lineTo(x, y + rr);
    ctx.arcTo(x, y, x + rr, y, rr);
    ctx.closePath();
    ctx.fill();
  }

  // ============================================================================
  // LYRICS HELPERS & SMOOTHSTEP PER-WORD ILLUMINATION
  // ============================================================================
  private stageStyle(): StageStyle {
    return this.store.settings.stageStyle;
  }

  private lineAt(offset: number): ParsedLyricLine | null {
    const lyrics = this.store.parsedLyrics;
    if (!lyrics || lyrics.lines.length === 0) {
      return null;
    }
    const base = this.displayActiveIdx >= 0 ? this.displayActiveIdx : 0;
    const target = base + offset;
    if (target < 0 || target >= lyrics.lines.length) {
      return null;
    }
    return lyrics.lines[target];
  }

  private activeLineProgressRatio(): number {
    const current = this.lineAt(0);
    if (!current) {
      return 0;
    }
    const next = this.lineAt(1);
    const startMs: number = current.atMs;
    let endMs: number = current.endMs > startMs ? current.endMs : startMs + 4200;
    if (current.words && current.words.length > 0) {
      const lastWord = current.words[current.words.length - 1];
      endMs = Math.max(startMs + 600, lastWord.endMs);
    } else if (next && next.atMs > startMs) {
      endMs = next.atMs;
    } else if (this.store.durationMs > startMs) {
      endMs = Math.min(this.store.durationMs, startMs + 6000);
    }
    const span: number = Math.max(400, endMs - startMs);
    const ratio: number = (this.smoothPosMs - startMs) / span;
    return Math.max(0.06, Math.min(1.0, ratio));
  }

  private fontFamily(): string {
    return this.store.parsedLyrics?.lang === 'ja' ? 'HarmonyOS Sans JP, HarmonyOS Sans' : 'HarmonyOS Sans';
  }

  private trackArtistDisplay(): string {
    const t = this.store.currentTrack;
    if (!t) {
      return '';
    }
    return artistsDisplay(t.artists) || t.album?.name || '';
  }

  private stepsBottomClearance(): number {
    if (this.compactMode) {
      return this.showStyleSwitcher ? 112 : 78;
    }
    return this.showStyleSwitcher ? 156 : 114;
  }

  // ============================================================================
  // TYPOGRAPHY LAYER 1: FLOW (Ethereal Centered Editorial + Aurora Progress Bar)
  // ============================================================================
  @Builder
  FlowLyricLayer() {
    Column({ space: this.compactMode ? 10 : 18 }) {
      if (this.lineAt(-1) !== null) {
        Text(this.lineAt(-1)!.text)
          .fontSize(this.compactMode ? 14 : 16.5)
          .fontWeight(FontWeight.Medium)
          .fontColor('#4DFFFFFF')
          .fontFamily(this.fontFamily())
          .textAlign(TextAlign.Center)
          .width('100%')
          .maxLines(this.compactMode ? 1 : 2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      if (this.lineAt(0) !== null) {
        Column({ space: this.compactMode ? 6 : 9 }) {
          StageActiveLyric({
            line: this.lineAt(0)!,
            lineIdx: this.displayActiveIdx,
            smoothPosMs: this.smoothPosMs,
            fontSize: this.compactMode ? 23 : 29,
            textAlign: TextAlign.Center,
            glowColor: this.activePalette().glowHex,
            maxLinesCount: this.compactMode ? 2 : 3,
            fontFamilyName: this.fontFamily()
          })

          if (this.lineAt(0)!.translation.length > 0) {
            Text(this.lineAt(0)!.translation)
              .fontSize(this.compactMode ? 13 : 15.5)
              .fontColor('#D6FFFFFF')
              .textAlign(TextAlign.Center)
              .width('100%')
              .maxLines(this.compactMode ? 1 : 2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }

          // Luminous aurora progress bar tracking real-time active line progress
          Stack({ alignContent: Alignment.Start }) {
            Row()
              .width(this.compactMode ? 76 : 96)
              .height(3)
              .borderRadius(2)
              .backgroundColor('#28FFFFFF')

            Row()
              .width(this.compactMode ? 76 : 96)
              .height(3)
              .borderRadius(2)
              .linearGradient({
                angle: 90,
                colors: [
                  [this.activePalette().secondaryHex, 0.0],
                  [this.activePalette().primaryHex, 0.55],
                  [this.activePalette().highlightHex, 1.0]
                ]
              })
              .shadow({
                radius: 10,
                color: this.activePalette().glowHex,
                offsetX: 0,
                offsetY: 0
              })
              .scale({ x: this.activeLineProgressRatio(), y: 1, centerX: '0%', centerY: '50%' })
          }
          .margin({ top: 4 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }

      if (this.lineAt(1) !== null) {
        Text(this.lineAt(1)!.text)
          .fontSize(this.compactMode ? 15 : 18)
          .fontWeight(FontWeight.Medium)
          .fontColor('#6EFFFFFF')
          .fontFamily(this.fontFamily())
          .textAlign(TextAlign.Center)
          .width('100%')
          .maxLines(this.compactMode ? 1 : 2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .height('100%')
    .padding({
      left: 24,
      right: 24,
      top: this.compactMode ? 10 : 18,
      bottom: this.showStyleSwitcher ? 56 : 16
    })
    .justifyContent(FlexAlign.Center)
    .hitTestBehavior(HitTestMode.None)
  }

  // ============================================================================
  // TYPOGRAPHY LAYER 2: STEPS (Magazine Stepped Kinetic + Live Pulsing VU Rail)
  // ============================================================================
  @Builder
  StepsLyricLayer() {
    Column({ space: this.compactMode ? 8 : 14 }) {
      // Previous line tucked top-left
      if (this.lineAt(-1) !== null) {
        Text(this.lineAt(-1)!.text)
          .fontSize(this.compactMode ? 13 : 15.5)
          .fontWeight(FontWeight.Medium)
          .fontColor('#48FFFFFF')
          .fontFamily(this.fontFamily())
          .textAlign(TextAlign.Start)
          .width('100%')
          .padding({ left: 4 })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      // Active hero line anchored by a live pulsing vertical VU neon energy rail
      if (this.lineAt(0) !== null) {
        Row({ space: 12 }) {
          // Live pulsing VU neon energy rail (GPU scale/translate react to beatBoost + subBass without relayout)
          Column({ space: 3 }) {
            // Top peak cap dot
            Row()
              .width(4)
              .height(3)
              .borderRadius(1.5)
              .backgroundColor(this.activePalette().highlightHex)
              .opacity(0.65 + this.vuEnergy * 0.35)
              .translate({ y: (1 - this.vuEnergy) * (this.compactMode ? 22 : 30) })

            // Pulsing main VU energy rail
            Column()
              .width(4)
              .height(this.compactMode ? 48 : 66)
              .borderRadius(2)
              .linearGradient({
                angle: 180,
                colors: [
                  [this.activePalette().highlightHex, 0.0],
                  [this.activePalette().accentHex, 0.32],
                  [this.activePalette().primaryHex, 0.72],
                  [this.activePalette().secondaryHex, 1.0]
                ]
              })
              .shadow({
                radius: 16,
                color: this.activePalette().glowHex,
                offsetX: 0,
                offsetY: 0
              })
              .scale({
                x: 1,
                y: ((this.compactMode ? 26 : 36) + this.vuEnergy * (this.compactMode ? 22 : 30)) / (this.compactMode ? 48 : 66),
                centerX: '50%',
                centerY: '100%'
              })
          }
          .alignItems(HorizontalAlign.Center)

          Column({ space: this.compactMode ? 4 : 6 }) {
            StageActiveLyric({
              line: this.lineAt(0)!,
              lineIdx: this.displayActiveIdx,
              smoothPosMs: this.smoothPosMs,
              fontSize: this.compactMode ? 22 : 28,
              textAlign: TextAlign.Start,
              glowColor: this.activePalette().glowHex,
              maxLinesCount: 2,
              fontFamilyName: this.fontFamily()
            })

            if (this.lineAt(0)!.translation.length > 0) {
              Text(this.lineAt(0)!.translation)
                .fontSize(this.compactMode ? 12.5 : 14.5)
                .fontColor('#D2FFFFFF')
                .textAlign(TextAlign.Start)
                .width('100%')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding({ left: 14 })
        .alignItems(VerticalAlign.Center)
      }

      // Stepped preview +1 cascading rightward
      if (this.lineAt(1) !== null) {
        Text(this.lineAt(1)!.text)
          .fontSize(this.compactMode ? 14 : 17)
          .fontWeight(FontWeight.Medium)
          .fontColor('#72FFFFFF')
          .fontFamily(this.fontFamily())
          .textAlign(TextAlign.Start)
          .width('100%')
          .padding({ left: 30 })
          .maxLines(this.compactMode ? 1 : 2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      // Stepped preview +2 cascading further rightward (hidden in compact tabletop mode)
      if (!this.compactMode && this.lineAt(2) !== null) {
        Text(this.lineAt(2)!.text)
          .fontSize(14)
          .fontWeight(FontWeight.Normal)
          .fontColor('#3EFFFFFF')
          .fontFamily(this.fontFamily())
          .textAlign(TextAlign.Start)
          .width('100%')
          .padding({ left: 46 })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .height('100%')
    .padding({
      left: 18,
      right: 22,
      top: this.compactMode ? 8 : 16,
      bottom: this.stepsBottomClearance()
    })
    .justifyContent(FlexAlign.Center)
    .hitTestBehavior(HitTestMode.None)
  }

  // ============================================================================
  // TYPOGRAPHY LAYER 3: TILT (3D Anamorphic Cinema-Poster -6° Slant)
  // ============================================================================
  @Builder
  TiltLyricLayer() {
    Stack({ alignContent: Alignment.Center }) {
      // Giant subtle depth-echo watermark behind active line
      if (this.lineAt(0) !== null) {
        Text(this.lineAt(0)!.text)
          .fontSize(this.compactMode ? 32 : 44)
          .fontWeight(800)
          .fontColor('#13FFFFFF')
          .fontFamily(this.fontFamily())
          .textAlign(TextAlign.Start)
          .maxLines(this.compactMode ? 1 : 2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .padding({ left: this.compactMode ? 28 : 24, right: this.compactMode ? 28 : 24 })
          .translate({ x: 8, y: this.compactMode ? -12 : -18 })
          .rotate({ angle: -6 })
          .hitTestBehavior(HitTestMode.None)
      }

      Column({ space: this.compactMode ? 9 : 16 }) {
        if (this.lineAt(-1) !== null) {
          Text(this.lineAt(-1)!.text)
            .fontSize(this.compactMode ? 13.5 : 16.5)
            .fontWeight(FontWeight.Medium)
            .fontColor('#4DFFFFFF')
            .fontFamily(this.fontFamily())
            .textAlign(TextAlign.Start)
            .width('100%')
            .maxLines(this.compactMode ? 1 : 2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }

        if (this.lineAt(0) !== null) {
          Column({ space: this.compactMode ? 6 : 8 }) {
            StageActiveLyric({
              line: this.lineAt(0)!,
              lineIdx: this.displayActiveIdx,
              smoothPosMs: this.smoothPosMs,
              fontSize: this.compactMode ? 23 : 30,
              textAlign: TextAlign.Start,
              glowColor: this.activePalette().glowHex,
              maxLinesCount: 2,
              fontFamilyName: this.fontFamily()
            })

            // Metallic gradient cinema accent bar + translation
            Row({ space: 10 }) {
              Row()
                .width(this.compactMode ? 28 : 36)
                .height(3)
                .borderRadius(1.5)
                .linearGradient({
                  angle: 90,
                  colors: [
                    [this.activePalette().primaryHex, 0.0],
                    [this.activePalette().highlightHex, 0.52],
                    [this.activePalette().accentHex, 1.0]
                  ]
                })
                .shadow({
                  radius: 8,
                  color: this.activePalette().glowHex,
                  offsetX: 0,
                  offsetY: 0
                })

              if (this.lineAt(0)!.translation.length > 0) {
                Text(this.lineAt(0)!.translation)
                  .fontSize(this.compactMode ? 12.5 : 15)
                  .fontColor('#D6FFFFFF')
                  .layoutWeight(1)
                  .maxLines(this.compactMode ? 1 : 2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        if (this.lineAt(1) !== null) {
          Text(this.lineAt(1)!.text)
            .fontSize(this.compactMode ? 14.5 : 18)
            .fontWeight(FontWeight.Medium)
            .fontColor('#6CFFFFFF')
            .fontFamily(this.fontFamily())
            .textAlign(TextAlign.Start)
            .width('100%')
            .maxLines(this.compactMode ? 1 : 2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width('100%')
      .padding({
        left: this.compactMode ? 32 : 28,
        right: this.compactMode ? 32 : 28
      })
      .rotate({ angle: -6 })
    }
    .width('100%')
    .height('100%')
    .padding({
      top: this.compactMode ? 12 : 18,
      bottom: this.showStyleSwitcher ? 56 : 16
    })
    .hitTestBehavior(HitTestMode.None)
  }

  // ============================================================================
  // INSTRUMENTAL / NO-LYRICS HERO & LIQUID-GLASS STYLE SWITCHER
  // ============================================================================
  @Builder
  InstrumentalStageHero() {
    Column({ space: this.compactMode ? 8 : 10 }) {
      Text(this.store.currentTrack ? this.store.currentTrack.name : I18n.t('app.name'))
        .fontSize(this.compactMode ? 23 : 29)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .textAlign(TextAlign.Center)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textShadow({
          radius: 22,
          color: this.activePalette().glowHex,
          offsetX: 0,
          offsetY: 2
        })

      if (this.trackArtistDisplay().length > 0) {
        Text(this.trackArtistDisplay())
          .fontSize(ThemeTokens.FONT_BODY)
          .fontColor('#BCFFFFFF')
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      Text(this.stageStyle() === 'flow'
        ? 'LIQUID NEBULA'
        : (this.stageStyle() === 'steps' ? 'PRISM MATRIX' : 'ANAMORPHIC STAGE'))
        .fontSize(10)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.activePalette().badgeTextHex)
        .letterSpacing(2.2)
        .padding({ left: 12, right: 12, top: 4, bottom: 4 })
        .borderRadius(ThemeTokens.RADIUS_PILL)
        .backgroundColor('#24FFFFFF')
        .border({ width: 0.6, color: '#3CFFFFFF' })
        .margin({ top: 4 })
    }
    .width('100%')
    .height('100%')
    .padding({
      left: 24,
      right: 24,
      bottom: this.stageStyle() === 'steps'
        ? this.stepsBottomClearance()
        : (this.showStyleSwitcher ? 60 : 20)
    })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  StylePill(style: StageStyle, label: string) {
    Text(label)
      .fontSize(ThemeTokens.FONT_CAPTION)
      .fontWeight(this.stageStyle() === style ? 600 : FontWeight.Normal)
      .fontColor(this.stageStyle() === style ? '#141416' : '#DCFFFFFF')
      .padding({ left: 14, right: 14, top: 6, bottom: 6 })
      .borderRadius(ThemeTokens.RADIUS_PILL)
      .backgroundColor(this.stageStyle() === style ? '#F5FFFFFF' : Color.Transparent)
      .animation({
        duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_FAST,
        curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
      })
      .onClick(() => {
        if (this.stageStyle() !== style) {
          this.store.updateStageStyle(style);
        }
        this.beatBoost = 0.90;
        this.laserScanProgress = 0.0;
        if (!this.store.settings.reduceMotion) {
          this.spawnRipple(0.5, 0.5, 0.78, 2, 0.50);
          this.wakeVsyncLoop();
        }
        this.renderFrame();
      })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 1. Hardware-accelerated 120Hz VSync Canvas Stage Backdrop + Interactive Tap Ripple
      Canvas(this.canvasCtx)
        .width('100%')
        .height('100%')
        .onReady(() => {
          this.canvasReady = true;
          this.stageWidth = this.canvasCtx.width;
          this.stageHeight = this.canvasCtx.height;
          this.renderFrame();
        })
        .onAreaChange((_oldArea: Area, newArea: Area) => {
          const nw = Number(newArea.width);
          const nh = Number(newArea.height);
          if (nw > 0 && nh > 0) {
            this.stageWidth = nw;
            this.stageHeight = nh;
            if (this.canvasReady) {
              this.renderFrame();
            }
            this.wakeVsyncLoop();
          }
        })
        .onTouch((event: TouchEvent) => {
          if (event.type === TouchType.Down && event.touches.length > 0) {
            const touch = event.touches[0];
            this.onStageTap(touch.x, touch.y);
          }
        })

      // 2. Expressive Kinetic Typography Layer
      if (!this.store.parsedLyrics || this.store.parsedLyrics.lines.length === 0) {
        this.InstrumentalStageHero()
      } else if (this.stageStyle() === 'flow') {
        this.FlowLyricLayer()
      } else if (this.stageStyle() === 'steps') {
        this.StepsLyricLayer()
      } else {
        this.TiltLyricLayer()
      }

      // 3. Bottom Floating Liquid-Glass Stage Style Switcher
      if (this.showStyleSwitcher) {
        Column() {
          Blank()
          Row({ space: 4 }) {
            this.StylePill('flow', 'Flow')
            this.StylePill('steps', 'Steps')
            this.StylePill('tilt', 'Tilt')
          }
          .padding(4)
          .borderRadius(ThemeTokens.RADIUS_PILL)
          .backgroundColor('#C814141A')
          .border({ width: 0.8, color: '#38FFFFFF' })
          .shadow({
            radius: 18,
            color: '#40000000',
            offsetX: 0,
            offsetY: 8
          })
          .margin({ bottom: 10 })
        }
        .width('100%')
        .height('100%')
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }
    .width('100%')
    .height('100%')
    .borderRadius(this.fullBleed ? 0 : ThemeTokens.RADIUS_LG)
    .clip(true)
  }
}
