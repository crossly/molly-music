import { common } from '@kit.AbilityKit';
import { displaySync } from '@kit.ArkGraphics2D';
import { window } from '@kit.ArkUI';
import { fileUri } from '@kit.CoreFileKit';
import {
  artistsDisplay,
  createEmptyCapabilities,
  formatDurationMs,
  PlayerStyle,
  RepeatMode,
  sizedImageUrl,
  SourceCapabilities,
  StageStyle,
  Track
} from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { BreakpointSystem } from '../common/BreakpointSystem';
import { I18n } from '../common/I18n';
import { AppLifecycleState } from '../common/AppLifecycleState';
import { AppStore } from '../store/AppStore';
import { CoverArt } from './CoverArt';
import { LyricsView } from './LyricsView';
import { StageVisualizer } from './StageVisualizer';
import { QueueSheet } from './QueueSheet';
import { CommentsView } from './CommentsView';
import { WindowInsets } from './WindowInsets';

type NowPlayingPane = 'artwork' | 'lyrics' | 'stage' | 'queue' | 'comments' | 'about';
type HoverTopMode = 'vinyl' | 'lyrics' | 'stage';

/**
 * Isolated 120Hz VSync-driven Picture-Disc Vinyl Turntable.
 * Uses a deterministic displaySync angular-velocity integrator (exact 22.5 deg/s = 16.0s/rev)
 * so rotation speed is 100% identical across initial open, style switches, and pane transitions,
 * with smooth motor spin-up and physical inertial coast-to-stop on pause.
 */
@ComponentV2
struct VinylTurntableCard {
  @Param dim: number = 260;
  @Param coverUrl: string | undefined = '';
  @Param sourceId: string = '';
  @Param fallbackSeed: string = 'vinyl';
  @Param isPlaying: boolean = false;
  @Param active: boolean = true;
  @Param reduceMotion: boolean = false;

  @Local discAngle: number = 0;
  @Local lifecycle: AppLifecycleState = AppLifecycleState.connect();

  private readonly targetSpeedDegPerSec: number = 22.5;
  private mounted: boolean = false;
  private currentSpeed: number = 0;
  private lastFrameNs: number = 0;
  private frameSync: displaySync.DisplaySync | null = null;

  private frameCallback: (info: displaySync.IntervalInfo) => void = (info: displaySync.IntervalInfo) => {
    this.onVsyncFrame(info);
  };

  aboutToDisappear(): void {
    this.mounted = false;
    this.stopVsync(true);
  }

  @Monitor('isPlaying', 'active', 'reduceMotion', 'lifecycle.inBackground')
  onPlaybackDepsChanged(): void {
    if (this.mounted) {
      this.syncSpinState();
    }
  }

  private shouldSpin(): boolean {
    return this.active && this.isPlaying && !this.reduceMotion && !this.lifecycle.inBackground;
  }

  private syncSpinState(): void {
    if (this.shouldSpin()) {
      this.startVsync();
    } else if (!this.active || this.reduceMotion || this.lifecycle.inBackground) {
      this.stopVsync(true);
    } else if (this.currentSpeed > 0.25) {
      // Paused while visible: keep VSync running briefly for natural turntable brake coast-down
      this.startVsync();
    } else {
      this.stopVsync(true);
    }
  }

  private startVsync(): void {
    if (this.frameSync !== null) {
      return;
    }
    try {
      const ds = displaySync.create();
      ds.setExpectedFrameRateRange({ min: 60, max: 120, expected: 120 });
      ds.on('frame', this.frameCallback);
      ds.start();
      this.frameSync = ds;
      this.lastFrameNs = 0;
    } catch (_e) {
      this.frameSync = null;
      this.lastFrameNs = 0;
    }
  }

  private stopVsync(resetSpeed: boolean): void {
    if (this.frameSync !== null) {
      try {
        this.frameSync.off('frame', this.frameCallback);
        this.frameSync.stop();
      } catch (_e) {
        // Safe cleanup
      }
      this.frameSync = null;
    }
    this.lastFrameNs = 0;
    if (resetSpeed) {
      this.currentSpeed = 0;
    }
  }

  private onVsyncFrame(info: displaySync.IntervalInfo): void {
    if (!this.mounted || !this.active || this.reduceMotion || this.lifecycle.inBackground) {
      this.stopVsync(true);
      return;
    }
    if (this.lastFrameNs <= 0 || info.timestamp <= this.lastFrameNs) {
      this.lastFrameNs = info.timestamp;
      return;
    }
    const dt = Math.min(0.05, (info.timestamp - this.lastFrameNs) / 1e9);
    this.lastFrameNs = info.timestamp;

    if (this.shouldSpin()) {
      const alpha = 1 - Math.exp(-dt / 0.32);
      this.currentSpeed = this.currentSpeed + (this.targetSpeedDegPerSec - this.currentSpeed) * alpha;
      if (Math.abs(this.targetSpeedDegPerSec - this.currentSpeed) < 0.05) {
        this.currentSpeed = this.targetSpeedDegPerSec;
      }
      this.discAngle = (this.discAngle + this.currentSpeed * dt) % 360;
    } else {
      const decay = Math.exp(-dt / 0.18);
      this.currentSpeed = this.currentSpeed * decay;
      if (this.currentSpeed < 0.25) {
        this.stopVsync(true);
        return;
      }
      this.discAngle = (this.discAngle + this.currentSpeed * dt) % 360;
    }
  }

  @Builder
  VinylGrooveRing(diameter: number, borderColor: string, strokeW: number) {
    Column()
      .width(diameter)
      .height(diameter)
      .borderRadius(diameter / 2)
      .backgroundColor(Color.Transparent)
      .border({ width: strokeW, color: borderColor })
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      // Centered Picture-Disc LP platter: album cover pressed across the full vinyl face
      Stack({ alignContent: Alignment.Center }) {
        // 1. Outer stationary Liquid-Glass circular platter halo with stationary circular shadow
        Stack({ alignContent: Alignment.Center }) {
          // 2. Glossy obsidian outer LP bezel + full-bleed rotating Picture-Disc artwork
          Stack({ alignContent: Alignment.Center }) {
            // Subtle outer rim grooves on the obsidian LP lip
            this.VinylGrooveRing(this.dim * 0.97, '#18FFFFFF', 0.5)
            this.VinylGrooveRing(this.dim * 0.93, '#22FFFFFF', 0.6)

            // 3. Full-bleed spinning album artwork cached as a single GPU texture (renderGroup = true, 0 shadow inside rotate)
            Stack({ alignContent: Alignment.Center }) {
              CoverArt({
                url: this.coverUrl,
                sourceId: this.sourceId,
                artSize: Math.round(this.dim * 0.86),
                circular: true,
                fallbackSeed: this.fallbackSeed
              })
            }
            .width(Math.round(this.dim * 0.86))
            .height(Math.round(this.dim * 0.86))
            .borderRadius(Math.round(this.dim * 0.86) / 2)
            .clip(true)
            .renderGroup(true)
            .rotate({ angle: this.discAngle })

            // 4. Stationary translucent LP micro-groove texture & studio light sheen overlaid ON TOP of the cover
            Stack({ alignContent: Alignment.Center }) {
              this.VinylGrooveRing(Math.round(this.dim * 0.86), '#34FFFFFF', 0.8)

              // Delicate translucent concentric LP grooves across the cover art
              this.VinylGrooveRing(this.dim * 0.81, '#1EFFFFFF', 0.55)
              this.VinylGrooveRing(this.dim * 0.75, '#1A000000', 0.6)
              this.VinylGrooveRing(this.dim * 0.69, '#1BFFFFFF', 0.55)
              this.VinylGrooveRing(this.dim * 0.63, '#18000000', 0.6)
              this.VinylGrooveRing(this.dim * 0.56, '#1BFFFFFF', 0.55)
              this.VinylGrooveRing(this.dim * 0.49, '#18000000', 0.55)
              this.VinylGrooveRing(this.dim * 0.42, '#1EFFFFFF', 0.55)
              this.VinylGrooveRing(this.dim * 0.34, '#22FFFFFF', 0.6)

              // Soft curved-surface radial depth vignette at the disc perimeter
              Column()
                .width(this.dim)
                .height(this.dim)
                .borderRadius(this.dim / 2)
                .radialGradient({
                  center: ['50%', '50%'],
                  radius: '50%',
                  colors: [
                    ['#00000000', 0.0],
                    ['#00000000', 0.70],
                    ['#38000000', 0.88],
                    ['#66000000', 1.0]
                  ]
                })

              // Stationary diagonal glossy vinyl specular sheen (135 deg dual light reflection)
              Column()
                .width(this.dim)
                .height(this.dim)
                .borderRadius(this.dim / 2)
                .linearGradient({
                  angle: 135,
                  colors: [
                    ['#00FFFFFF', 0.0],
                    ['#00FFFFFF', 0.20],
                    ['#E6FFFFFF', 0.33],
                    ['#00FFFFFF', 0.43],
                    ['#00FFFFFF', 0.57],
                    ['#B8FFFFFF', 0.67],
                    ['#00FFFFFF', 0.79],
                    ['#00FFFFFF', 1.0]
                  ]
                })
                .opacity(0.22)

              // 5. Refined minimal center spindle collar & machined silver pin
              Stack({ alignContent: Alignment.Center }) {
                Column()
                  .width(34)
                  .height(34)
                  .borderRadius(17)
                  .backgroundColor('#2E0A0A0E')
                  .border({ width: 0.8, color: '#58FFFFFF' })

                Column()
                  .width(12)
                  .height(12)
                  .borderRadius(6)
                  .backgroundColor('#101014')
                  .border({ width: 1.0, color: '#88FFFFFF' })

                Column()
                  .width(4.5)
                  .height(4.5)
                  .borderRadius(2.25)
                  .linearGradient({
                    angle: 135,
                    colors: [
                      ['#FFFFFF', 0.0],
                      ['#AEB4BE', 1.0]
                    ]
                  })
              }
            }
            .width(this.dim)
            .height(this.dim)
            .borderRadius(this.dim / 2)
            .renderGroup(true)
            .hitTestBehavior(HitTestMode.None)
          }
          .width(this.dim)
          .height(this.dim)
          .borderRadius(this.dim / 2)
          .clip(true)
          .radialGradient({
            center: ['50%', '50%'],
            radius: '50%',
            colors: [
              ['#1C1C22', 0.0],
              ['#0F0F13', 0.76],
              ['#19191F', 0.90],
              ['#09090C', 1.0]
            ]
          })
          .border({ width: 0.9, color: '#2CFFFFFF' })
        }
        .width(this.dim + 12)
        .height(this.dim + 12)
        .borderRadius((this.dim + 12) / 2)
        .backgroundColor('#1EFFFFFF')
        .border({ width: 0.9, color: '#32FFFFFF' })
        .shadow({
          radius: 36,
          color: '#60000000',
          offsetX: 0,
          offsetY: 16
        })
      }
      .width('100%')
      .height('100%')

      // 6. Minimalist slim brushed-silver tonearm positioned lightly at upper-right
      Stack({ alignContent: Alignment.Top }) {
        Stack({ alignContent: Alignment.Top }) {
          Column()
            .width(2.5)
            .height(Math.round(this.dim * 0.34))
            .borderRadius(1.25)
            .linearGradient({
              angle: 90,
              colors: [
                ['#F6F8FC', 0.0],
                ['#A6ACB8', 0.65],
                ['#E2E6EE', 1.0]
              ]
            })
            .margin({ top: 9 })

          Column() {
            Blank()
            Row()
              .width(6)
              .height(1.8)
              .borderRadius(0.9)
              .backgroundColor(ThemeTokens.ACCENT_DARK)
          }
          .width(9)
          .height(16)
          .padding({ bottom: 3 })
          .alignItems(HorizontalAlign.Center)
          .borderRadius(3)
          .backgroundColor('#22242B')
          .border({ width: 0.7, color: '#6EFFFFFF' })
          .rotate({ angle: 12 })
          .margin({ top: 9 + Math.round(this.dim * 0.34) - 2 })
        }
        .width(22)
        .height(9 + Math.round(this.dim * 0.34) + 16)
        .renderGroup(true)
        .rotate({
          centerX: '50%',
          centerY: '9vp',
          angle: this.isPlaying ? 20 : -8
        })
        .animation({
          duration: this.reduceMotion ? 100 : 480,
          curve: MotionTokens.smoothCurve(this.reduceMotion),
          expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
        })

        // Understated compact 18vp brushed-titanium pivot stud
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(18)
            .height(18)
            .borderRadius(9)
            .linearGradient({
              angle: 135,
              colors: [
                ['#E8ECF4', 0.0],
                ['#8E95A2', 0.60],
                ['#C5CBD6', 1.0]
              ]
            })
            .border({ width: 0.8, color: '#88FFFFFF' })
            .shadow({
              radius: 8,
              color: '#55000000',
              offsetX: 0,
              offsetY: 3
            })

          Column()
            .width(6)
            .height(6)
            .borderRadius(3)
            .backgroundColor('#282A32')
            .border({ width: 0.5, color: '#55FFFFFF' })
        }
        .width(18)
        .height(18)
      }
      .width(22)
      .margin({ top: 10, right: 8 })
    }
    .width(this.dim + 24)
    .height(this.dim + 24)
    .onAppear(() => {
      this.mounted = true;
      this.syncSpinState();
    })
  }
}

/**
 * Isolated 120Hz VSync-driven Cassette Spoked Hub Reel.
 * Uses a deterministic displaySync angular-velocity integrator (exact 78.0 deg/s = ~4.6s/rev)
 * cached in GPU texture via renderGroup(true), with smooth spin-up and coast-down inertia.
 */
@ComponentV2
struct SmoothCassetteReel {
  @Param reelSize: number = 42;
  @Param shouldSpin: boolean = false;
  @Param active: boolean = true;
  @Param reduceMotion: boolean = false;

  @Local reelAngle: number = 0;
  @Local lifecycle: AppLifecycleState = AppLifecycleState.connect();

  private readonly targetSpeedDegPerSec: number = 78.0;
  private mounted: boolean = false;
  private currentSpeed: number = 0;
  private lastFrameNs: number = 0;
  private frameSync: displaySync.DisplaySync | null = null;

  private frameCallback: (info: displaySync.IntervalInfo) => void = (info: displaySync.IntervalInfo) => {
    this.onVsyncFrame(info);
  };

  aboutToDisappear(): void {
    this.mounted = false;
    this.stopVsync(true);
  }

  @Monitor('shouldSpin', 'active', 'reduceMotion', 'lifecycle.inBackground')
  onSpinChanged(): void {
    if (this.mounted) {
      this.syncSpinState();
    }
  }

  private canSpin(): boolean {
    return this.active && this.shouldSpin && !this.reduceMotion && !this.lifecycle.inBackground;
  }

  private syncSpinState(): void {
    if (this.canSpin()) {
      this.startVsync();
    } else if (!this.active || this.reduceMotion || this.lifecycle.inBackground) {
      this.stopVsync(true);
    } else if (this.currentSpeed > 0.25) {
      this.startVsync();
    } else {
      this.stopVsync(true);
    }
  }

  private startVsync(): void {
    if (this.frameSync !== null) {
      return;
    }
    try {
      const ds = displaySync.create();
      ds.setExpectedFrameRateRange({ min: 60, max: 120, expected: 120 });
      ds.on('frame', this.frameCallback);
      ds.start();
      this.frameSync = ds;
      this.lastFrameNs = 0;
    } catch (_e) {
      this.frameSync = null;
      this.lastFrameNs = 0;
    }
  }

  private stopVsync(resetSpeed: boolean): void {
    if (this.frameSync !== null) {
      try {
        this.frameSync.off('frame', this.frameCallback);
        this.frameSync.stop();
      } catch (_e) {
        // Safe cleanup
      }
      this.frameSync = null;
    }
    this.lastFrameNs = 0;
    if (resetSpeed) {
      this.currentSpeed = 0;
    }
  }

  private onVsyncFrame(info: displaySync.IntervalInfo): void {
    if (!this.mounted || !this.active || this.reduceMotion || this.lifecycle.inBackground) {
      this.stopVsync(true);
      return;
    }
    if (this.lastFrameNs <= 0 || info.timestamp <= this.lastFrameNs) {
      this.lastFrameNs = info.timestamp;
      return;
    }
    const dt = Math.min(0.05, (info.timestamp - this.lastFrameNs) / 1e9);
    this.lastFrameNs = info.timestamp;

    if (this.canSpin()) {
      const alpha = 1 - Math.exp(-dt / 0.25);
      this.currentSpeed = this.currentSpeed + (this.targetSpeedDegPerSec - this.currentSpeed) * alpha;
      if (Math.abs(this.targetSpeedDegPerSec - this.currentSpeed) < 0.05) {
        this.currentSpeed = this.targetSpeedDegPerSec;
      }
      this.reelAngle = (this.reelAngle + this.currentSpeed * dt) % 360;
    } else {
      const decay = Math.exp(-dt / 0.14);
      this.currentSpeed = this.currentSpeed * decay;
      if (this.currentSpeed < 0.25) {
        this.stopVsync(true);
        return;
      }
      this.reelAngle = (this.reelAngle + this.currentSpeed * dt) % 360;
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // Dark toothed hub ring
      Column()
        .width(this.reelSize)
        .height(this.reelSize)
        .borderRadius(this.reelSize / 2)
        .backgroundColor('#141419')
        .border({ width: 1.4, color: '#77FFFFFF' })

      // Subtle inner groove ring
      Column()
        .width(this.reelSize * 0.78)
        .height(this.reelSize * 0.78)
        .borderRadius((this.reelSize * 0.78) / 2)
        .backgroundColor(Color.Transparent)
        .border({ width: 0.7, color: '#2EFFFFFF' })

      // Detailed metallic spokes (cross + diagonal)
      Row()
        .width(this.reelSize * 0.64)
        .height(2.0)
        .borderRadius(1.0)
        .backgroundColor('#DDE0E6')
      Column()
        .width(2.0)
        .height(this.reelSize * 0.64)
        .borderRadius(1.0)
        .backgroundColor('#DDE0E6')
      Row()
        .width(this.reelSize * 0.52)
        .height(1.3)
        .borderRadius(0.65)
        .backgroundColor('#88FFFFFF')
        .rotate({ angle: 45 })
      Row()
        .width(this.reelSize * 0.52)
        .height(1.3)
        .borderRadius(0.65)
        .backgroundColor('#88FFFFFF')
        .rotate({ angle: -45 })

      // Inner metallic spindle hub
      Column()
        .width(this.reelSize * 0.34)
        .height(this.reelSize * 0.34)
        .borderRadius((this.reelSize * 0.34) / 2)
        .backgroundColor('#0D0D11')
        .border({ width: 1.1, color: '#AAFFFFFF' })

      Column()
        .width(this.reelSize * 0.12)
        .height(this.reelSize * 0.12)
        .borderRadius((this.reelSize * 0.12) / 2)
        .backgroundColor(ThemeTokens.ACCENT_DARK)
    }
    .width(this.reelSize)
    .height(this.reelSize)
    .renderGroup(true)
    .rotate({ angle: this.reelAngle })
    .onAppear(() => {
      this.mounted = true;
      this.syncSpinState();
    })
  }
}

/**
 * Smoked Liquid-Glass Cassette Deck with dual GPU-spinning reels,
 * dynamic left/right magnetic tape spool radii, and smooth live tape progress bar.
 */
@ComponentV2
struct CassetteDeckCard {
  @Param deckWidth: number = 312;
  @Param coverUrl: string | undefined = '';
  @Param sourceId: string = '';
  @Param fallbackSeed: string = 'tape';
  @Param trackName: string = '';
  @Param artistName: string = '';
  @Param isLossless: boolean = false;
  @Param qualityLabel: string = '';
  @Param isSpatial: boolean = false;
  @Param isHiRes: boolean = false;
  @Param progressRatio: number = 0.18;
  @Param shouldSpin: boolean = false;
  @Param active: boolean = true;
  @Param reduceMotion: boolean = false;

  private scaleFactor(): number {
    return Math.max(0.62, Math.min(1.26, this.deckWidth / 312));
  }

  private spoolBoxDim(): number {
    return Math.round(62 * this.scaleFactor());
  }

  private reelHubDim(): number {
    return Math.round(41 * this.scaleFactor());
  }

  private coverArtDim(): number {
    return Math.round(46 * this.scaleFactor());
  }

  private clampedRatio(): number {
    return Math.max(0.04, Math.min(1, this.progressRatio));
  }

  private leftCoilDiameter(): number {
    // Supply spool shrinks smoothly as the song plays, scaled proportionally with deckWidth
    return Math.round((62 - this.clampedRatio() * 16) * this.scaleFactor());
  }

  private rightCoilDiameter(): number {
    // Take-up spool grows smoothly as the song plays, scaled proportionally with deckWidth
    return Math.round((46 + this.clampedRatio() * 16) * this.scaleFactor());
  }

  private progressPercent(): string {
    return `${Math.round(Math.max(0.06, this.clampedRatio()) * 100)}%`;
  }

  @Builder
  CassetteScrew() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width(6)
        .height(6)
        .borderRadius(3)
        .linearGradient({
          angle: 135,
          colors: [
            ['#66FFFFFF', 0.0],
            ['#26FFFFFF', 1.0]
          ]
        })
        .border({ width: 0.6, color: '#55FFFFFF' })

      Row()
        .width(3.6)
        .height(0.8)
        .backgroundColor('#55000000')
        .rotate({ angle: 45 })
    }
    .width(6)
    .height(6)
  }

  @Builder
  SpoolWithReel(coilDim: number) {
    Stack({ alignContent: Alignment.Center }) {
      // Dynamic magnetic tape coil around the hub
      Column()
        .width(coilDim)
        .height(coilDim)
        .borderRadius(coilDim / 2)
        .backgroundColor('#2B1D19')
        .border({ width: 0.8, color: '#45FFFFFF' })
        .animation({
          duration: this.reduceMotion ? 0 : 280,
          curve: Curve.Linear
        })

      SmoothCassetteReel({
        reelSize: this.reelHubDim(),
        shouldSpin: this.shouldSpin,
        active: this.active,
        reduceMotion: this.reduceMotion
      })
    }
    .width(this.spoolBoxDim())
    .height(this.spoolBoxDim())
  }

  build() {
    Column({ space: Math.round(7 * this.scaleFactor()) }) {
      // Top corner metallic screws
      Row() {
        this.CassetteScrew()
        Blank()
        this.CassetteScrew()
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: Math.round(7 * this.scaleFactor()) })

      Column({ space: Math.round(9 * this.scaleFactor()) }) {
        // Top label strip with crimson-rose accent stripe, cover art & track name
        Column() {
          Row()
            .width('100%')
            .height(3)
            .linearGradient({
              angle: 90,
              colors: [
                [ThemeTokens.ACCENT_LIGHT, 0.0],
                [ThemeTokens.ACCENT_DARK, 0.5],
                [ThemeTokens.ACCENT_LIGHT, 1.0]
              ]
            })

          Row({ space: Math.round(10 * this.scaleFactor()) }) {
            CoverArt({
              url: this.coverUrl,
              sourceId: this.sourceId,
              artSize: this.coverArtDim(),
              radius: Math.round(7 * this.scaleFactor()),
              fallbackSeed: this.fallbackSeed
            })
            Column({ space: 2 }) {
              Row({ space: 6 }) {
                Text('MOLLY TYPE II · CrO2')
                  .fontSize(Math.max(8.5, Math.round(9.5 * this.scaleFactor())))
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#B8FFFFFF')
                  .letterSpacing(1.1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text('SIDE A')
                  .fontSize(Math.max(8, Math.round(8.5 * this.scaleFactor())))
                  .fontWeight(FontWeight.Bold)
                  .fontColor(ThemeTokens.ACCENT_DARK)
                  .letterSpacing(0.8)
                  .maxLines(1)
              }
              .width('100%')

              Text(this.trackName)
                .fontSize(Math.max(12, Math.round(13.5 * this.scaleFactor())))
                .fontWeight(600)
                .fontColor('#FFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')

              Text(this.artistName)
                .fontSize(Math.max(10, Math.round(10.5 * this.scaleFactor())))
                .fontColor('#8CFFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding({
            left: Math.round(9 * this.scaleFactor()),
            right: Math.round(10 * this.scaleFactor()),
            top: Math.round(7 * this.scaleFactor()),
            bottom: Math.round(7 * this.scaleFactor())
          })
        }
        .width('100%')
        .borderRadius(ThemeTokens.RADIUS_SM)
        .clip(true)
        .backgroundColor('#22FFFFFF')
        .border({ width: 0.8, color: '#33FFFFFF' })

        // Smoked translucent center tape window with dual 120Hz GPU reels & live tape progress bar
        Row() {
          this.SpoolWithReel(this.leftCoilDiameter())

          Column({ space: 6 }) {
            Stack({ alignContent: Alignment.Start }) {
              Row()
                .width('100%')
                .height(3.5)
                .borderRadius(2)
                .backgroundColor('#33FFFFFF')
              Row()
                .width(this.progressPercent())
                .height(3.5)
                .borderRadius(2)
                .linearGradient({
                  angle: 90,
                  colors: [
                    [ThemeTokens.ACCENT_LIGHT, 0.0],
                    [ThemeTokens.ACCENT_DARK, 1.0]
                  ]
                })
                .animation({
                  duration: this.reduceMotion ? 0 : 260,
                  curve: Curve.Linear
                })
            }
            .width('100%')

            Text(this.qualityLabel.length > 0
              ? (this.qualityLabel === 'HQ' || this.qualityLabel === 'STANDARD' ? 'STEREO' : this.qualityLabel)
              : (this.isLossless ? 'LOSSLESS' : 'STEREO'))
              .fontSize(Math.max(8, Math.round(9.5 * this.scaleFactor())))
              .fontWeight(FontWeight.Bold)
              .fontColor(this.isSpatial
                ? '#7AE7FF'
                : (this.isHiRes ? '#FFD37A' : ThemeTokens.ACCENT_DARK))
              .letterSpacing(this.scaleFactor() < 0.78 ? 0.8 : 1.4)
              .maxLines(1)
          }
          .layoutWeight(1)
          .padding({ left: this.scaleFactor() < 0.78 ? 4 : 10, right: this.scaleFactor() < 0.78 ? 4 : 10 })
          .alignItems(HorizontalAlign.Center)

          this.SpoolWithReel(this.rightCoilDiameter())
        }
        .width('100%')
        .padding({
          left: Math.round(14 * this.scaleFactor()),
          right: Math.round(14 * this.scaleFactor()),
          top: Math.round(9 * this.scaleFactor()),
          bottom: Math.round(9 * this.scaleFactor())
        })
        .borderRadius(ThemeTokens.RADIUS_MD)
        .backgroundColor('#660A0A0E')
        .border({ width: 1, color: '#38FFFFFF' })
      }
      .width('100%')
      .padding({
        left: Math.round(15 * this.scaleFactor()),
        right: Math.round(15 * this.scaleFactor())
      })

      // Realistic bottom head-guard trapezoid bay flanked by bottom corner screws
      Stack({ alignContent: Alignment.Bottom }) {
        Row() {
          this.CassetteScrew()
          Blank()
          this.CassetteScrew()
        }
        .width('100%')
        .padding({ left: 8, right: 8, bottom: 7 })

        Row({ space: Math.round(22 * this.scaleFactor()) }) {
          Column()
            .width(9)
            .height(9)
            .borderRadius(4.5)
            .backgroundColor('#24000000')
            .border({ width: 1, color: '#45FFFFFF' })

          Stack({ alignContent: Alignment.Center }) {
            Row()
              .width(Math.round(58 * this.scaleFactor()))
              .height(7)
              .borderRadius(3.5)
              .backgroundColor('#33FFFFFF')
              .border({ width: 0.6, color: '#45FFFFFF' })
            Row()
              .width(10)
              .height(3)
              .borderRadius(1.5)
              .backgroundColor(ThemeTokens.ACCENT_DARK)
          }

          Column()
            .width(9)
            .height(9)
            .borderRadius(4.5)
            .backgroundColor('#24000000')
            .border({ width: 1, color: '#45FFFFFF' })
        }
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .width('72%')
        .height(Math.round(23 * this.scaleFactor()))
        .borderRadius({ topLeft: 9, topRight: 9, bottomLeft: 3, bottomRight: 3 })
        .backgroundColor('#3809090D')
        .border({ width: 0.8, color: '#30FFFFFF' })
      }
      .width('100%')
      .padding({ bottom: Math.round(6 * this.scaleFactor()) })
    }
    .width(this.deckWidth)
    .height(Math.round(this.deckWidth / 1.46))
    .justifyContent(FlexAlign.SpaceBetween)
    .borderRadius(ThemeTokens.RADIUS_LG)
    .backgroundColor('#33FFFFFF')
    .linearGradient({
      angle: 155,
      colors: [
        ['#40FFFFFF', 0.0],
        ['#1F1C1C24', 0.55],
        ['#2E14141A', 1.0]
      ]
    })
    .border({ width: 1.2, color: '#45FFFFFF' })
    .shadow({
      radius: 28,
      color: '#55000000',
      offsetX: 0,
      offsetY: 14
    })
  }
}

/**
 * Full-screen immersive flagship Liquid-Glass Now Playing overlay with:
 * - Dynamic ambient gradient + blurred cover backdrop & automatic white status bar text
 * - Pull-down drag-to-dismiss gesture & horizontal cover swipe to skip tracks
 * - Cover / Hi-Fi Turntable Vinyl (stationary platter + micro-grooves + specular sheen + CNC tonearm)
 *   / Smoked Liquid-Glass Cassette Deck (dual spinning spoked reels + live tape progress)
 * - Scrubber, Crimson-Rose Lossless badge, luminous transport controls, volume slider
 * - Responsive single-pane (phone) and split dual-pane (tablet/2in1) for Lyrics/Stage/Queue/Comments/About
 */
@ComponentV2
export struct NowPlayingSheet {
  @Local activePane: NowPlayingPane = 'artwork';
  @Local wideRightPane: NowPlayingPane = 'lyrics';
  @Local hoverTopMode: HoverTopMode = 'vinyl';
  @Local hoverBottomQueue: boolean = false;
  @Local sheetOffsetY: number = 0;
  @Local coverSwipeX: number = 0;
  @Local scrubbing: boolean = false;
  @Local scrubMs: number = 0;
  @Local pressedControl: string = '';
  @Local volumePopoverOpen: boolean = false;

  @Local store: AppStore = AppStore.instance();
  @Local insets: WindowInsets = WindowInsets.connect();

  private lastNonZeroVolume: number = 0.85;
  private mounted: boolean = false;

  aboutToAppear(): void {
    this.mounted = true;
    if (this.store.settings.volume > 0.01) {
      this.lastNonZeroVolume = this.store.settings.volume;
    }
    this.syncStatusBarForNowPlaying();
  }

  aboutToDisappear(): void {
    this.mounted = false;
  }

  @Monitor('store.nowPlayingOpen', 'store.isDark', 'insets.isHoverTabletop', 'insets.isLandscape')
  onStatusBarDepsChanged(): void {
    if (this.store.nowPlayingOpen) {
      this.sheetOffsetY = 0;
      this.coverSwipeX = 0;
      this.scrubbing = false;
      this.scrubMs = 0;
      this.pressedControl = '';
      this.volumePopoverOpen = false;
    } else {
      this.volumePopoverOpen = false;
    }
    this.syncStatusBarForNowPlaying();
  }

  @Monitor('store.currentTrack')
  onTrackChanged(): void {
    this.scrubbing = false;
    this.scrubMs = 0;
    this.volumePopoverOpen = false;
    const t = this.store.currentTrack;
    const podcast = this.isPodcast(t);
    if (podcast) {
      if (this.activePane === 'lyrics' || this.activePane === 'stage') {
        this.activePane = 'about';
      }
      if (this.wideRightPane === 'lyrics' || this.wideRightPane === 'stage') {
        this.wideRightPane = 'about';
      }
    } else {
      if (this.activePane === 'about') {
        this.activePane = 'lyrics';
      }
      if (this.wideRightPane === 'about') {
        this.wideRightPane = 'lyrics';
      }
    }
    if (!this.trackCaps().comments) {
      if (this.activePane === 'comments') {
        this.activePane = podcast ? 'about' : 'lyrics';
      }
      if (this.wideRightPane === 'comments') {
        this.wideRightPane = podcast ? 'about' : 'lyrics';
      }
    }
  }

  private retryCurrentTrack(): void {
    if (this.store.queueAt >= 0 && this.store.queueAt < this.store.queueOrder.length) {
      this.store.jumpToQueue(this.store.queueAt);
    } else if (this.store.currentTrack) {
      this.store.playTrack(this.store.currentTrack);
    }
  }

  private toggleMute(): void {
    if (this.store.settings.volume > 0.01) {
      this.lastNonZeroVolume = this.store.settings.volume;
      this.store.setVolume(0);
    } else {
      this.store.setVolume(this.lastNonZeroVolume > 0.05 ? this.lastNonZeroVolume : 0.85);
    }
  }

  private clampedSliderPosition(): number {
    const maxVal = Math.max(1000, this.store.durationMs);
    const raw = this.scrubbing ? this.scrubMs : this.store.positionMs;
    return Math.max(0, Math.min(maxVal, raw));
  }

  private bindPressState(controlId: string, e: TouchEvent): void {
    if (e.type === TouchType.Down) {
      this.pressedControl = controlId;
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      if (this.pressedControl === controlId) {
        this.pressedControl = '';
      }
    }
  }

  private syncStatusBarForNowPlaying(): void {
    if (!this.mounted) {
      return;
    }
    try {
      const hostCtx = this.getUIContext().getHostContext() as common.BaseContext;
      if (!hostCtx) {
        return;
      }
      const contentColor = this.store.nowPlayingOpen
        ? '#FFFFFF'
        : (this.store.isDark ? '#F5F7F5' : '#141615');
      window.getLastWindow(hostCtx).then((win: window.Window) => {
        if (!this.mounted) {
          return;
        }
        const props: window.SystemBarProperties = {
          statusBarContentColor: contentColor,
          navigationBarContentColor: contentColor
        };
        win.setWindowSystemBarProperties(props).catch((_e: Error) => {
          // Ignore unsupported system bar updates on non-mobile form factors
        });
      }).catch((_e: Error) => {
        // Ignore if window is not ready yet
      });
    } catch (_e) {
      // Safe guard if UIContext is unavailable
    }
  }

  private isWide(): boolean {
    return BreakpointSystem.isDualPaneNowPlaying(this.insets.widthVp, this.insets.heightVp);
  }

  private isShortLandscape(): boolean {
    // Only compact phone & wide-straight phone landscapes (e.g. Mate 90 Pro ~365vp, Pura X View ~440vp).
    // Unfolded foldables (Mate X8 ~749-776vp) and tablets (>= 800vp) always use the spacious layout.
    return this.isWide() && this.insets.heightVp < 520;
  }

  private isUltraShortLandscape(): boolean {
    return this.isWide() && this.insets.heightVp < 420;
  }

  private usesCompactVolumePopover(): boolean {
    return this.isShortLandscape();
  }

  private toggleVolumePopover(): void {
    MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
      this.volumePopoverOpen = !this.volumePopoverOpen;
    });
  }

  private closeVolumePopover(): void {
    if (!this.volumePopoverOpen) {
      return;
    }
    MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
      this.volumePopoverOpen = false;
    });
  }

  private leftPaneWidthVp(): number {
    const padL = Math.max(24, this.insets.leftInsetVp + 20);
    const padR = Math.max(24, this.insets.rightInsetVp + 20);
    const innerW = Math.max(300, this.insets.widthVp - padL - padR);
    const ratio = this.insets.widthVp >= 840 ? 0.44 : 0.46;
    return innerW * ratio;
  }

  private volumePopoverX(): number {
    const padL = Math.max(24, this.insets.leftInsetVp + 20);
    // Align 52vp popover center directly over the trailing circular volume button (34-38vp wide)
    return Math.max(12, Math.round(padL + this.leftPaneWidthVp() - 45));
  }

  private volumePopoverBottomMargin(): number {
    const padB = this.isUltraShortLandscape()
      ? Math.max(12, this.insets.navBarVp + 4)
      : Math.max(18, this.insets.navBarVp + 10);
    return padB + (this.isUltraShortLandscape() ? 58 : 66);
  }

  private isPodcast(track: Track | null): boolean {
    return track !== null && track.showId !== undefined && track.showId.length > 0;
  }

  private trackCaps(): SourceCapabilities {
    const t = this.store.currentTrack;
    return t ? this.store.capsForSource(t.source) : createEmptyCapabilities();
  }

  private trackSourceName(): string {
    const t = this.store.currentTrack;
    const src = (t && t.source.length > 0)
      ? (this.store.getSource(t.source) ?? this.store.getActiveSource())
      : this.store.getActiveSource();
    return src ? src.info().name : '';
  }

  private backdropCoverUrl(): string {
    const raw = this.store.currentTrack?.album?.imageUrl ?? '';
    if (raw.length === 0) {
      return '';
    }
    if (raw.startsWith('/')) {
      try {
        return fileUri.getUriFromPath(raw);
      } catch (_e) {
        return `file://${raw}`;
      }
    }
    return sizedImageUrl(raw, 200);
  }

  private canLike(track: Track | null): boolean {
    if (!track) {
      return false;
    }
    const caps = this.store.capsForSource(track.source);
    return this.isPodcast(track) ? caps.likeEpisode : caps.like;
  }

  private ambientPalette(): [string, string] {
    const t = this.store.currentTrack;
    return ThemeTokens.ambientGradientFor(t ? t.id + t.name : 'molly');
  }

  private repeatIcon(): Resource {
    if (this.store.repeat === RepeatMode.One) {
      return $r('sys.symbol.repeat_1');
    }
    return $r('sys.symbol.repeat');
  }

  private artworkDimension(): number {
    if (this.isWide()) {
      // Short landscape uses a two-column ArtworkShowcase (vertical style tabs on left, visual on right),
      // freeing ~42vp of vertical height so cover/vinyl/cassette render noticeably larger.
      if (this.isShortLandscape()) {
        const rightStageW = Math.max(112, Math.round(this.leftPaneWidthVp() - 74));
        if (this.insets.heightVp < 420) {
          const byH = Math.round(this.insets.heightVp * 0.37);
          return Math.max(106, Math.min(148, Math.min(byH, rightStageW)));
        }
        const byH = Math.round(this.insets.heightVp * 0.39);
        return Math.max(132, Math.min(188, Math.min(byH, rightStageW)));
      }
      const leftColW = this.insets.widthVp * 0.44 - 44;
      const byH = Math.round(this.insets.heightVp * 0.34);
      return Math.max(196, Math.min(300, Math.round(Math.min(leftColW, byH))));
    }
    const maxW = Math.min(this.insets.widthVp - 76, 360);
    const maxH = this.insets.heightVp * 0.33;
    return Math.max(188, Math.min(288, Math.round(Math.min(maxW, maxH))));
  }

  private tapeProgressRatio(): number {
    const dur = this.store.durationMs;
    if (dur <= 0) {
      return 0.18;
    }
    const pos = this.scrubbing ? this.scrubMs : this.store.positionMs;
    return Math.max(0.04, Math.min(1, pos / dur));
  }

  private isArtworkVisible(): boolean {
    return this.store.nowPlayingOpen && (this.isWide() || this.activePane === 'artwork');
  }

  private selectStyle(style: PlayerStyle): void {
    if (this.store.settings.playerStyle === style) {
      return;
    }
    try {
      this.getUIContext().animateTo({
        duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_STANDARD,
        curve: MotionTokens.smoothCurve(this.store.settings.reduceMotion),
        expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
      }, () => {
        this.store.updatePlayerStyle(style);
      });
    } catch (_e) {
      this.store.updatePlayerStyle(style);
    }
  }

  private openLyricsFromArtwork(): void {
    const target: NowPlayingPane = this.isPodcast(this.store.currentTrack) ? 'about' : 'lyrics';
    if (this.isHoverTabletop()) {
      this.selectHoverTopMode('lyrics');
    } else if (this.isWide()) {
      this.selectPane(target, true);
    } else {
      try {
        this.getUIContext().animateTo({
          duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_STANDARD,
          curve: MotionTokens.smoothCurve(this.store.settings.reduceMotion),
          expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
        }, () => {
          this.selectPane(target, false);
        });
      } catch (_e) {
        this.selectPane(target, false);
      }
    }
  }

  private dismiss(): void {
    try {
      this.getUIContext().animateTo({
        duration: this.store.settings.reduceMotion ? 80 : 300,
        curve: Curve.FastOutSlowIn,
        expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
      }, () => {
        this.sheetOffsetY = 0;
        this.store.closeNowPlaying();
      });
    } catch (_e) {
      this.sheetOffsetY = 0;
      this.store.closeNowPlaying();
    }
  }

  @Builder
  StyleOptionPill(style: PlayerStyle, label: string, vertical: boolean = false) {
    Text(label)
      .fontSize(ThemeTokens.FONT_MICRO)
      .fontWeight(this.store.settings.playerStyle === style ? 600 : FontWeight.Normal)
      .fontColor(this.store.settings.playerStyle === style ? '#141416' : '#D8FFFFFF')
      .textAlign(TextAlign.Center)
      .maxLines(1)
      .width(vertical ? '100%' : undefined)
      .padding(vertical
        ? { left: 10, right: 10, top: this.isUltraShortLandscape() ? 7 : 9, bottom: this.isUltraShortLandscape() ? 7 : 9 }
        : { left: 12, right: 12, top: 5, bottom: 5 })
      .borderRadius(vertical ? ThemeTokens.RADIUS_MD : ThemeTokens.RADIUS_PILL)
      .backgroundColor(this.store.settings.playerStyle === style ? '#F5FFFFFF' : Color.Transparent)
      .animation({
        duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_FAST,
        curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
      })
      .onClick(() => this.selectStyle(style))
  }

  @Builder
  ArtworkStageVisual() {
    // Fixed-height showcase stage prevents any vertical layout jump when switching Cover / Vinyl / Cassette
    Stack({ alignContent: Alignment.Center }) {
      if (this.store.settings.playerStyle === 'vinyl') {
        VinylTurntableCard({
          dim: this.artworkDimension(),
          coverUrl: this.store.currentTrack?.album?.imageUrl,
          sourceId: this.store.currentTrack?.source ?? '',
          fallbackSeed: this.store.currentTrack ? this.store.currentTrack.id : 'vinyl',
          isPlaying: this.store.isPlaying,
          active: this.isArtworkVisible(),
          reduceMotion: this.store.settings.reduceMotion
        })
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
      } else if (this.store.settings.playerStyle === 'cassette') {
        CassetteDeckCard({
          deckWidth: this.cassetteDeckWidth(false),
          coverUrl: this.store.currentTrack?.album?.imageUrl,
          sourceId: this.store.currentTrack?.source ?? '',
          fallbackSeed: this.store.currentTrack ? this.store.currentTrack.id : 'tape',
          trackName: this.store.currentTrack ? this.store.currentTrack.name : I18n.t('app.name'),
          artistName: this.store.currentTrack
            ? (artistsDisplay(this.store.currentTrack.artists) || this.store.currentTrack.album?.name || '')
            : '',
          isLossless: this.store.isLossless,
          qualityLabel: this.store.qualityLabel,
          isSpatial: this.store.isSpatial,
          isHiRes: this.store.isHiRes,
          progressRatio: this.tapeProgressRatio(),
          shouldSpin: this.isArtworkVisible() && this.store.isPlaying,
          active: this.isArtworkVisible(),
          reduceMotion: this.store.settings.reduceMotion
        })
          .scale({
            x: this.cassetteVisualScale(),
            y: this.cassetteVisualScale()
          })
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
      } else {
        Stack({ alignContent: Alignment.Center }) {
          CoverArt({
            url: this.store.currentTrack?.album?.imageUrl,
            sourceId: this.store.currentTrack?.source ?? '',
            artSize: this.artworkDimension(),
            radius: ThemeTokens.RADIUS_XL,
            elevated: true,
            fallbackSeed: this.store.currentTrack ? this.store.currentTrack.id : 'cover'
          })
            .scale({
              x: this.store.isPlaying ? 1.0 : 0.92,
              y: this.store.isPlaying ? 1.0 : 0.92
            })
            .animation({
              duration: this.store.settings.reduceMotion ? 100 : MotionTokens.DURATION_SHEET,
              curve: MotionTokens.smoothCurve(this.store.settings.reduceMotion)
            })
        }
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
      }
    }
    .width('100%')
    .height(this.isShortLandscape()
      ? this.artworkDimension() + 14
      : this.artworkDimension() + 24)
    .translate({ x: this.coverSwipeX })
    .onClick(() => this.openLyricsFromArtwork())
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 10 })
        .onActionUpdate((e: GestureEvent) => {
          // 1:1 immediate finger tracking — no implicit animation lag while dragging
          this.coverSwipeX = Math.max(-96, Math.min(96, e.offsetX * 0.58));
        })
        .onActionEnd((e: GestureEvent) => {
          const dx = e.offsetX;
          try {
            this.getUIContext().animateTo({
              duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_FAST,
              curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion),
              expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
            }, () => {
              this.coverSwipeX = 0;
            });
          } catch (_err) {
            this.coverSwipeX = 0;
          }
          if (dx <= -56) {
            this.store.nextTrack();
          } else if (dx >= 56) {
            this.store.prevTrack();
          }
        })
    )
  }

  @Builder
  ArtworkShowcase() {
    if (this.isShortLandscape()) {
      // Compact landscape two-column layout (regular phone & wide-straight phone ONLY):
      // Vertical Cover/Vinyl/Cassette switcher on the left, spacious artwork/vinyl/cassette on the right.
      Row({ space: 10 }) {
        Column({ space: this.isUltraShortLandscape() ? 3 : 4 }) {
          this.StyleOptionPill('cover', I18n.t('player.styleCover'), true)
          this.StyleOptionPill('vinyl', I18n.t('player.styleVinyl'), true)
          this.StyleOptionPill('cassette', I18n.t('player.styleCassette'), true)
        }
        .width(56)
        .padding(3)
        .borderRadius(ThemeTokens.RADIUS_LG)
        .backgroundEffect(ThemeTokens.glassDarkOverlay())
        .border({ width: 0.8, color: '#38FFFFFF' })
        .zIndex(2)

        Column() {
          this.ArtworkStageVisual()
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    } else {
      Column({ space: 14 }) {
        this.ArtworkStageVisual()

        // Liquid Glass artwork style segmented capsule
        Row({ space: 4 }) {
          this.StyleOptionPill('cover', I18n.t('player.styleCover'))
          this.StyleOptionPill('vinyl', I18n.t('player.styleVinyl'))
          this.StyleOptionPill('cassette', I18n.t('player.styleCassette'))
        }
        .padding(3)
        .borderRadius(ThemeTokens.RADIUS_PILL)
        .backgroundEffect(ThemeTokens.glassDarkOverlay())
        .border({ width: 0.8, color: '#38FFFFFF' })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .justifyContent(FlexAlign.Center)
    }
  }

  @Builder
  TrackMetaAndControls(compact: boolean = false) {
    Column({ space: this.isUltraShortLandscape() ? 3 : (compact ? 6 : 12) }) {
      // Title, artist, Liquid-Glass Crimson-Rose quality badge, Liquid-Glass heart
      Row({ space: 12 }) {
        Column({ space: this.isUltraShortLandscape() ? 1 : 4 }) {
          Row({ space: 8 }) {
            Text(this.store.currentTrack ? this.store.currentTrack.name : I18n.t('player.notPlaying'))
              .fontSize(this.isUltraShortLandscape() ? ThemeTokens.FONT_SUBTITLE : (compact ? ThemeTokens.FONT_SECTION : ThemeTokens.FONT_TITLE))
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (this.store.qualityLabel.length > 0 || this.store.isLossless || this.store.currentQuality.length > 0) {
              Stack({ alignContent: Alignment.Center }) {
                Text(this.store.qualityLabel.length > 0
                  ? this.store.qualityLabel
                  : (this.store.isLossless ? 'LOSSLESS' : this.store.currentQuality.toUpperCase()))
                  .fontSize(ThemeTokens.FONT_MICRO)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.store.isSpatial
                    ? '#7AE7FF'
                    : (this.store.isHiRes ? '#FFD37A' : ThemeTokens.ACCENT_DARK))
                  .letterSpacing(0.6)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .backgroundColor(this.store.isSpatial
                    ? '#2838C8FF'
                    : (this.store.isHiRes ? '#28FFB84D' : '#28FF4D6A'))
              }
              .borderRadius(ThemeTokens.RADIUS_PILL)
              .clip(true)
              .backgroundColor('#1EFFFFFF')
              .border({
                width: 0.8,
                color: this.store.isSpatial
                  ? '#667AE7FF'
                  : (this.store.isHiRes ? '#66FFD37A' : '#38FFFFFF')
              })
            }
          }
          .width('100%')

          Text(this.store.currentTrack
            ? (artistsDisplay(this.store.currentTrack.artists) || this.store.currentTrack.album?.name || '')
            : '')
            .fontSize(ThemeTokens.FONT_SUBTITLE)
            .fontColor('#B8FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .onClick(() => {
              const t = this.store.currentTrack;
              if (t && this.store.capsForSource(t.source).artist && t.artists.length > 0 && t.artists[0].id.length > 0) {
                this.store.closeNowPlaying();
                this.store.pushDetail({
                  kind: 'artist',
                  id: t.artists[0].id,
                  title: t.artists[0].name
                });
              }
            })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.canLike(this.store.currentTrack)) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph(this.store.currentTrack && this.store.isTrackLiked(this.store.currentTrack)
              ? $r('sys.symbol.heart_fill')
              : $r('sys.symbol.heart'))
              .fontSize(21)
              .fontColor([this.store.currentTrack && this.store.isTrackLiked(this.store.currentTrack)
                ? ThemeTokens.ACCENT_DARK
                : '#E6FFFFFF'])
          }
          .width(42)
          .height(42)
          .backgroundColor(this.store.currentTrack && this.store.isTrackLiked(this.store.currentTrack)
            ? '#28FF4D6A'
            : '#24FFFFFF')
          .border({
            width: 0.8,
            color: this.store.currentTrack && this.store.isTrackLiked(this.store.currentTrack)
              ? '#66FF4D6A'
              : '#38FFFFFF'
          })
          .scale({
            x: this.pressedControl === 'like' ? 0.88 : 1,
            y: this.pressedControl === 'like' ? 0.88 : 1
          })
          .animation({
            duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_MICRO,
            curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
          })
          .onTouch((e: TouchEvent) => this.bindPressState('like', e))
          .onClick(() => {
            if (this.store.currentTrack) {
              this.store.toggleLike(this.store.currentTrack);
            }
          })
        }
      }
      .width('100%')

      if (this.store.playbackError.length > 0) {
        Row({ space: 10 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_circle_fill'))
            .fontSize(16)
            .fontColor([ThemeTokens.ACCENT_DARK])

          Text(this.store.playbackError)
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor('#FFE2E6')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          Button({ type: ButtonType.Capsule }) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                .fontSize(12)
                .fontColor(['#FFFFFF'])
              Text(I18n.t('common.retry'))
                .fontSize(ThemeTokens.FONT_MICRO)
                .fontWeight(600)
                .fontColor('#FFFFFF')
            }
            .padding({ left: 10, right: 11, top: 5, bottom: 5 })
          }
          .backgroundColor(ThemeTokens.ACCENT_DARK)
          .border({ width: 0.8, color: '#66FFFFFF' })
          .onClick(() => this.retryCurrentTrack())
        }
        .width('100%')
        .padding({ left: 12, right: 8, top: 7, bottom: 7 })
        .alignItems(VerticalAlign.Center)
        .borderRadius(ThemeTokens.RADIUS_MD)
        .backgroundColor('#3D261218')
        .border({ width: 0.8, color: '#66FF4D6A' })
      }

      // Interactive progress scrubber
      Column({ space: 2 }) {
        Slider({
          value: this.clampedSliderPosition(),
          min: 0,
          max: Math.max(1000, this.store.durationMs),
          style: SliderStyle.OutSet
        })
          .width('100%')
          .height(compact ? 22 : 28)
          .blockColor('#FFFFFF')
          .trackColor('#33FFFFFF')
          .selectedColor('#FFFFFF')
          .trackThickness(4)
          .onChange((value: number, mode: SliderChangeMode) => {
            if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
              this.scrubbing = true;
              this.scrubMs = value;
            } else if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
              this.scrubbing = false;
              this.store.seekTo(value);
            }
          })

        Row() {
          Text(formatDurationMs(this.clampedSliderPosition()))
            .fontSize(ThemeTokens.FONT_MICRO)
            .fontColor('#99FFFFFF')
          Blank()
          Text(formatDurationMs(this.store.durationMs))
            .fontSize(ThemeTokens.FONT_MICRO)
            .fontColor('#99FFFFFF')
        }
        .width('100%')
      }
      .width('100%')

      // Transport controls
      Row() {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.shuffle'))
            .fontSize(this.isUltraShortLandscape() ? 17 : 20)
            .fontColor([this.store.shuffle ? ThemeTokens.ACCENT_DARK : '#99FFFFFF'])
        }
        .width(this.isUltraShortLandscape() ? 36 : 44)
        .height(this.isUltraShortLandscape() ? 36 : 44)
        .backgroundColor(this.store.shuffle ? '#24FF4D6A' : Color.Transparent)
        .border({ width: this.store.shuffle ? 0.8 : 0, color: '#48FF4D6A' })
        .scale({
          x: this.pressedControl === 'shuffle' ? 0.88 : 1,
          y: this.pressedControl === 'shuffle' ? 0.88 : 1
        })
        .animation({
          duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_MICRO,
          curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
        })
        .onTouch((e: TouchEvent) => this.bindPressState('shuffle', e))
        .onClick(() => this.store.toggleShuffle())

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.backward_end_fill'))
            .fontSize(this.isUltraShortLandscape() ? 20 : (compact ? 22 : 28))
            .fontColor(['#FFFFFF'])
        }
        .width(this.isUltraShortLandscape() ? 38 : (compact ? 42 : 52))
        .height(this.isUltraShortLandscape() ? 38 : (compact ? 42 : 52))
        .backgroundColor(Color.Transparent)
        .scale({
          x: this.pressedControl === 'prev' ? 0.88 : 1,
          y: this.pressedControl === 'prev' ? 0.88 : 1
        })
        .animation({
          duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_MICRO,
          curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
        })
        .onTouch((e: TouchEvent) => this.bindPressState('prev', e))
        .onClick(() => this.store.prevTrack())

        // Luminous pure-white main Play/Pause button with soft glow shadow
        Button({ type: ButtonType.Circle }) {
          if (this.store.isBuffering) {
            LoadingProgress()
              .width(26)
              .height(26)
              .color('#141416')
          } else {
            SymbolGlyph(this.store.isPlaying ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
              .fontSize(30)
              .fontColor(['#141416'])
          }
        }
        .width(this.isUltraShortLandscape() ? 46 : (compact ? 52 : 66))
        .height(this.isUltraShortLandscape() ? 46 : (compact ? 52 : 66))
        .backgroundColor('#FFFFFF')
        .shadow({
          radius: 26,
          color: '#44FFFFFF',
          offsetX: 0,
          offsetY: 6
        })
        .scale({
          x: this.pressedControl === 'play' ? 0.92 : 1,
          y: this.pressedControl === 'play' ? 0.92 : 1
        })
        .animation({
          duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_MICRO,
          curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
        })
        .onTouch((e: TouchEvent) => this.bindPressState('play', e))
        .onClick(() => {
          if (this.store.playbackError.length > 0 && !this.store.isPlaying) {
            this.retryCurrentTrack();
          } else {
            this.store.togglePlayPause();
          }
        })

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.forward_end_fill'))
            .fontSize(this.isUltraShortLandscape() ? 20 : (compact ? 22 : 28))
            .fontColor(['#FFFFFF'])
        }
        .width(this.isUltraShortLandscape() ? 38 : (compact ? 42 : 52))
        .height(this.isUltraShortLandscape() ? 38 : (compact ? 42 : 52))
        .backgroundColor(Color.Transparent)
        .scale({
          x: this.pressedControl === 'next' ? 0.88 : 1,
          y: this.pressedControl === 'next' ? 0.88 : 1
        })
        .animation({
          duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_MICRO,
          curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
        })
        .onTouch((e: TouchEvent) => this.bindPressState('next', e))
        .onClick(() => this.store.nextTrack())

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph(this.repeatIcon())
            .fontSize(this.isUltraShortLandscape() ? 17 : 20)
            .fontColor([this.store.repeat !== RepeatMode.Off ? ThemeTokens.ACCENT_DARK : '#99FFFFFF'])
        }
        .width(this.isUltraShortLandscape() ? 36 : (compact ? 38 : 44))
        .height(this.isUltraShortLandscape() ? 36 : (compact ? 38 : 44))
        .backgroundColor(this.store.repeat !== RepeatMode.Off ? '#24FF4D6A' : Color.Transparent)
        .border({ width: this.store.repeat !== RepeatMode.Off ? 0.8 : 0, color: '#48FF4D6A' })
        .scale({
          x: this.pressedControl === 'repeat' ? 0.88 : 1,
          y: this.pressedControl === 'repeat' ? 0.88 : 1
        })
        .animation({
          duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_MICRO,
          curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
        })
        .onTouch((e: TouchEvent) => this.bindPressState('repeat', e))
        .onClick(() => this.store.cycleRepeat())

        if (compact && this.usesCompactVolumePopover()) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph(this.store.settings.volume <= 0.01
              ? $r('sys.symbol.speaker_slash_fill')
              : $r('sys.symbol.speaker_wave_2_fill'))
              .fontSize(this.isUltraShortLandscape() ? 16 : 18)
              .fontColor([this.store.settings.volume <= 0.01
                ? ThemeTokens.ACCENT_DARK
                : (this.volumePopoverOpen ? '#FFFFFF' : '#CCFFFFFF')])
          }
          .width(this.isUltraShortLandscape() ? 34 : 38)
          .height(this.isUltraShortLandscape() ? 34 : 38)
          .backgroundColor(this.volumePopoverOpen
            ? '#38FFFFFF'
            : (this.store.settings.volume <= 0.01 ? '#24FF4D6A' : '#1EFFFFFF'))
          .border({
            width: 0.8,
            color: this.volumePopoverOpen
              ? '#66FFFFFF'
              : (this.store.settings.volume <= 0.01 ? '#48FF4D6A' : '#2EFFFFFF')
          })
          .scale({
            x: this.pressedControl === 'volume' ? 0.88 : 1,
            y: this.pressedControl === 'volume' ? 0.88 : 1
          })
          .animation({
            duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_MICRO,
            curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
          })
          .onTouch((e: TouchEvent) => this.bindPressState('volume', e))
          .onClick(() => this.toggleVolumePopover())
        }
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)
      .alignItems(VerticalAlign.Center)

      // Full inline volume slider on portrait, unfolded foldable, hover tabletop & tablet;
      // on compact phone / wide-straight phone landscapes it collapses into the transport volume icon popover.
      if (!compact || !this.usesCompactVolumePopover()) {
        Row({ space: 10 }) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph(this.store.settings.volume <= 0.01
              ? $r('sys.symbol.speaker_slash_fill')
              : $r('sys.symbol.speaker_wave_2_fill'))
              .fontSize(15)
              .fontColor([this.store.settings.volume <= 0.01 ? ThemeTokens.ACCENT_DARK : '#99FFFFFF'])
          }
          .width(30)
          .height(30)
          .backgroundColor(Color.Transparent)
          .onClick(() => this.toggleMute())

          Slider({
            value: Math.round(this.store.settings.volume * 100),
            min: 0,
            max: 100,
            style: SliderStyle.OutSet
          })
            .layoutWeight(1)
            .blockColor('#E6FFFFFF')
            .trackColor('#26FFFFFF')
            .selectedColor('#CCFFFFFF')
            .trackThickness(3)
            .onChange((val: number, mode: SliderChangeMode) => {
              if (val > 1) {
                this.lastNonZeroVolume = val / 100;
              }
              const persist = mode === SliderChangeMode.End || mode === SliderChangeMode.Click;
              this.store.setVolume(val / 100, persist);
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
    }
    .width('100%')
  }

  @Builder
  PodcastAboutPane() {
    Scroll() {
      Column({ space: 12 }) {
        Text(this.store.currentTrack ? this.store.currentTrack.name : I18n.t('player.about'))
          .fontSize(ThemeTokens.FONT_SECTION)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row({ space: 10 }) {
          if (this.store.currentTrack?.published && this.store.currentTrack.published.length > 0) {
            Text(this.store.currentTrack.published)
              .fontSize(ThemeTokens.FONT_CAPTION)
              .fontColor('#AAFFFFFF')
          }
          if (this.store.currentTrack && this.store.currentTrack.duration > 0) {
            Text(formatDurationMs(this.store.currentTrack.duration))
              .fontSize(ThemeTokens.FONT_MICRO)
              .fontWeight(600)
              .fontColor(ThemeTokens.ACCENT_DARK)
              .padding({ left: 8, right: 8, top: 2.5, bottom: 2.5 })
              .borderRadius(ThemeTokens.RADIUS_PILL)
              .backgroundColor('#24FF4D6A')
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row()
          .width('100%')
          .height(0.7)
          .backgroundColor('#24FFFFFF')

        Text(this.store.currentTrack?.description && this.store.currentTrack.description.length > 0
          ? this.store.currentTrack.description
          : (this.store.language === 'zh-CN' ? '暂无节目简介' : 'No episode description'))
          .fontSize(ThemeTokens.FONT_BODY)
          .fontColor(this.store.currentTrack?.description && this.store.currentTrack.description.length > 0
            ? '#E6FFFFFF'
            : '#88FFFFFF')
          .lineHeight(23)
          .width('100%')
      }
      .width('100%')
      .padding(16)
      .borderRadius(ThemeTokens.RADIUS_LG)
      .backgroundColor('#18FFFFFF')
      .border({ width: 0.8, color: '#30FFFFFF' })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  private isHoverTabletop(): boolean {
    return this.insets.isHoverTabletop;
  }

  private hoverArtworkDimension(): number {
    const topH = this.insets.hoverTopPaneHeightVp() - this.insets.statusBarVp - 38;
    const maxW = this.insets.widthVp - 96;
    return Math.max(138, Math.min(240, Math.round(Math.min(topH * 0.86, maxW))));
  }

  /**
   * Computes authentic 1.58:1 Compact Cassette deck width dynamically from available width & height
   * across Phone, Pura X, Foldable Dual-Pane, Tablet, and 90-degree Hover Tabletop top-screen.
   */
  private cassetteVisualScale(): number {
    if (!this.isShortLandscape()) {
      return 1.0;
    }
    const rightStageW = Math.max(150, this.leftPaneWidthVp() - 78);
    const maxBoxH = Math.max(98, this.artworkDimension() - 12);
    // Natural size of a 286vp cassette deck is ~286x196vp; leave generous vertical gap above the heart button
    const byW = (rightStageW - 4) / 286;
    const byH = maxBoxH / 196;
    return Math.max(0.46, Math.min(0.92, Math.min(byW, byH)));
  }

  private cassetteDeckWidth(forHover: boolean): number {
    if (forHover) {
      const availH = Math.max(150, this.insets.hoverTopPaneHeightVp() - this.insets.statusBarVp - 40);
      const availW = Math.max(280, this.insets.widthVp - this.insets.leftInsetVp - this.insets.rightInsetVp - 64);
      const byH = Math.round(availH * 1.58);
      const byW = Math.round(availW * 0.62);
      return Math.max(280, Math.min(388, Math.min(byH, byW)));
    }
    if (this.isWide()) {
      if (this.isShortLandscape()) {
        // Keep full authentic internal proportions; cassetteVisualScale() fits height cleanly
        return 286;
      }
      const colRatio = this.insets.widthVp >= 840 ? 0.44 : 0.46;
      const leftColW = Math.round(this.insets.widthVp * colRatio - 36);
      const byH = Math.round((this.artworkDimension() + 18) * 1.58);
      return Math.max(264, Math.min(368, Math.min(leftColW, byH)));
    }
    const availW = Math.round(Math.min(this.insets.widthVp - 44, 384));
    return Math.max(276, Math.min(364, availW));
  }

  private selectPane(pane: NowPlayingPane, forWide: boolean): void {
    if (forWide) {
      this.wideRightPane = pane;
    } else {
      this.activePane = pane;
    }
  }

  private selectHoverTopMode(mode: HoverTopMode): void {
    if (this.hoverTopMode === mode) {
      return;
    }
    try {
      this.getUIContext().animateTo({
        duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_STANDARD,
        curve: MotionTokens.smoothCurve(this.store.settings.reduceMotion),
        expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
      }, () => {
        this.hoverTopMode = mode;
      });
    } catch (_e) {
      this.hoverTopMode = mode;
    }
  }

  @Builder
  HoverTopModePill(mode: HoverTopMode, label: string) {
    Text(label)
      .fontSize(ThemeTokens.FONT_CAPTION)
      .fontWeight(this.hoverTopMode === mode ? 600 : FontWeight.Normal)
      .fontColor(this.hoverTopMode === mode ? '#141416' : '#E0FFFFFF')
      .padding({ left: 13, right: 13, top: 6, bottom: 6 })
      .borderRadius(ThemeTokens.RADIUS_PILL)
      .backgroundColor(this.hoverTopMode === mode ? '#F5FFFFFF' : Color.Transparent)
      .animation({
        duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_FAST,
        curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
      })
      .onClick(() => this.selectHoverTopMode(mode))
  }

  @Builder
  HoverStageSubPill(style: StageStyle, label: string) {
    Text(label)
      .fontSize(ThemeTokens.FONT_MICRO)
      .fontWeight(this.store.settings.stageStyle === style ? 600 : FontWeight.Normal)
      .fontColor(this.store.settings.stageStyle === style ? '#141416' : '#D8FFFFFF')
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .borderRadius(ThemeTokens.RADIUS_PILL)
      .backgroundColor(this.store.settings.stageStyle === style ? '#F5FFFFFF' : Color.Transparent)
      .animation({
        duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_FAST,
        curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
      })
      .onClick(() => this.store.updateStageStyle(style))
  }

  /**
   * Deep HarmonyOS 90-degree Half-Folded Tabletop Split Layout:
   * - Top half (standing upright above physical crease): Clean immersive showcase
   *   dynamically switchable between Vinyl/Cassette/Cover, Full Lyrics, and 120Hz Concert Stage.
   * - Physical hinge crease gap: Zero UI overlap.
   * - Bottom half (resting flat on desk): Tactile Liquid-Glass Hi-Fi Control Deck + Quick Queue.
   */
  @Builder
  HoverTabletopLayout() {
    Column() {
      // 1. TOP HALF (Standing upright showcase — exact height above physical fold crease)
      Stack({ alignContent: Alignment.Center }) {
        // Dynamic top-half content: Full-bleed 120Hz Stage | Full Lyrics | Spinning Vinyl/Cassette
        if (this.hoverTopMode === 'stage') {
          Stack({ alignContent: Alignment.Center }) {
            StageVisualizer({ showStyleSwitcher: false, compactMode: true, fullBleed: true })
          }
          .width('100%')
          .height('100%')
          .clip(true)
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.98, y: 0.98 })))
        } else {
          Stack({ alignContent: Alignment.Center }) {
            if (this.hoverTopMode === 'lyrics') {
              if (this.isPodcast(this.store.currentTrack)) {
                this.PodcastAboutPane()
              } else {
                LyricsView()
                  .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.96, y: 0.96 })))
              }
            } else {
              Stack({ alignContent: Alignment.Center }) {
                if (this.store.settings.playerStyle === 'cassette') {
                  CassetteDeckCard({
                    deckWidth: this.cassetteDeckWidth(true),
                    coverUrl: this.store.currentTrack?.album?.imageUrl,
                    sourceId: this.store.currentTrack?.source ?? '',
                    fallbackSeed: this.store.currentTrack ? this.store.currentTrack.id : 'tape',
                    trackName: this.store.currentTrack ? this.store.currentTrack.name : I18n.t('app.name'),
                    artistName: this.store.currentTrack
                      ? (artistsDisplay(this.store.currentTrack.artists) || this.store.currentTrack.album?.name || '')
                      : '',
                    isLossless: this.store.isLossless,
          qualityLabel: this.store.qualityLabel,
          isSpatial: this.store.isSpatial,
          isHiRes: this.store.isHiRes,
                    progressRatio: this.tapeProgressRatio(),
                    shouldSpin: this.store.nowPlayingOpen && this.hoverTopMode === 'vinyl' && this.store.isPlaying,
                    active: this.store.nowPlayingOpen && this.hoverTopMode === 'vinyl',
                    reduceMotion: this.store.settings.reduceMotion
                  })
                    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
                } else if (this.store.settings.playerStyle === 'cover') {
                  CoverArt({
                    url: this.store.currentTrack?.album?.imageUrl,
                    sourceId: this.store.currentTrack?.source ?? '',
                    artSize: this.hoverArtworkDimension(),
                    radius: ThemeTokens.RADIUS_XL,
                    elevated: true,
                    fallbackSeed: this.store.currentTrack ? this.store.currentTrack.id : 'cover'
                  })
                    .scale({
                      x: this.store.isPlaying ? 1.0 : 0.92,
                      y: this.store.isPlaying ? 1.0 : 0.92
                    })
                    .animation({
                      duration: this.store.settings.reduceMotion ? 100 : MotionTokens.DURATION_SHEET,
                      curve: MotionTokens.smoothCurve(this.store.settings.reduceMotion)
                    })
                } else {
                  VinylTurntableCard({
                    dim: this.hoverArtworkDimension(),
                    coverUrl: this.store.currentTrack?.album?.imageUrl,
                    sourceId: this.store.currentTrack?.source ?? '',
                    fallbackSeed: this.store.currentTrack ? this.store.currentTrack.id : 'vinyl',
                    isPlaying: this.store.isPlaying,
                    active: this.store.nowPlayingOpen && this.hoverTopMode === 'vinyl',
                    reduceMotion: this.store.settings.reduceMotion
                  })
                    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
                }
              }
              .width('100%')
              .height('100%')
              .onClick(() => {
                if (this.hoverTopMode === 'vinyl') {
                  this.selectHoverTopMode('lyrics');
                }
              })
            }
          }
          .width('100%')
          .height('100%')
          .padding({
            top: this.insets.statusBarVp + 28,
            bottom: 6,
            left: Math.max(20, this.insets.leftInsetVp + 16),
            right: Math.max(20, this.insets.rightInsetVp + 16)
          })
          .clip(true)
        }

        // Subtle floating top album/source caption (renders cleanly above full-bleed stage too)
        Column() {
          Row({ space: 8 }) {
            Text(this.store.radioName.length > 0
              ? this.store.radioName
              : (this.store.currentTrack?.album?.name ?? I18n.t('app.name')))
              .fontSize(ThemeTokens.FONT_CAPTION)
              .fontWeight(600)
              .fontColor('#CCFFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.trackSourceName().length > 0) {
              Text(`· ${this.trackSourceName()}`)
                .fontSize(ThemeTokens.FONT_MICRO)
                .fontColor('#80FFFFFF')
                .maxLines(1)
            }
          }
          .padding({ left: 12, right: 12, top: 4, bottom: 4 })
          .borderRadius(ThemeTokens.RADIUS_PILL)
          .backgroundColor('#28000000')
          .border({ width: 0.6, color: '#2EFFFFFF' })
          Blank()
        }
        .width('100%')
        .height('100%')
        .padding({ top: this.insets.statusBarVp + 4 })
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.None)
      }
      .width('100%')
      .height(this.insets.hoverTopPaneHeightVp())
      .clip(true)

      // 2. PHYSICAL HINGE CREASE AVOIDANCE GAP (strictly matches display.getCurrentFoldCreaseRegion)
      Row()
        .width('100%')
        .height(this.insets.hoverCreaseGapVp())

      // 3. BOTTOM HALF (Flat tabletop Liquid-Glass Hi-Fi Control Console — strictly below physical crease!)
      Column({ space: 6 }) {
        // Console top bar: Dismiss + Top-screen mode pills (黑胶 / 歌词 / 舞台) + Contextual sub-pills + Queue toggle
        Row({ space: 8 }) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(18)
              .fontColor(['#FFFFFF'])
          }
          .width(34)
          .height(34)
          .backgroundColor('#24FFFFFF')
          .border({ width: 0.8, color: '#38FFFFFF' })
          .onClick(() => this.dismiss())

          Scroll() {
            Row({ space: 8 }) {
              // Primary Top-Screen Display Mode Switcher
              Row({ space: 3 }) {
                this.HoverTopModePill('vinyl', I18n.t('player.styleVinyl'))
                this.HoverTopModePill('lyrics', I18n.t('player.lyrics'))
                this.HoverTopModePill('stage', I18n.t('player.stage'))
              }
              .padding(3)
              .borderRadius(ThemeTokens.RADIUS_PILL)
              .backgroundColor('#24FFFFFF')
              .border({ width: 0.8, color: '#38FFFFFF' })

              // Contextual Sub-Switcher for active top-screen mode
              if (this.hoverTopMode === 'vinyl') {
                Row({ space: 3 }) {
                  this.StyleOptionPill('cover', I18n.t('player.styleCover'))
                  this.StyleOptionPill('vinyl', I18n.t('player.styleVinyl'))
                  this.StyleOptionPill('cassette', I18n.t('player.styleCassette'))
                }
                .padding(3)
                .borderRadius(ThemeTokens.RADIUS_PILL)
                .backgroundColor('#20FFFFFF')
                .border({ width: 0.8, color: '#30FFFFFF' })
              } else if (this.hoverTopMode === 'stage') {
                Row({ space: 3 }) {
                  this.HoverStageSubPill('flow', 'Flow')
                  this.HoverStageSubPill('steps', 'Steps')
                  this.HoverStageSubPill('tilt', 'Tilt')
                }
                .padding(3)
                .borderRadius(ThemeTokens.RADIUS_PILL)
                .backgroundColor('#20FFFFFF')
                .border({ width: 0.8, color: '#30FFFFFF' })
              }
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .align(Alignment.Start)
          .scrollBar(BarState.Off)
          .layoutWeight(1)

          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.music_note_list'))
              .fontSize(16)
              .fontColor([this.hoverBottomQueue ? '#141416' : '#FFFFFF'])
          }
          .width(34)
          .height(34)
          .backgroundColor(this.hoverBottomQueue ? '#F5FFFFFF' : Color.Transparent)
          .backgroundEffect(this.hoverBottomQueue
            ? { radius: 0, saturation: 1, brightness: 1, color: Color.Transparent }
            : ThemeTokens.glassDarkOverlay())
          .border({ width: 0.8, color: this.hoverBottomQueue ? '#88FFFFFF' : '#38FFFFFF' })
          .onClick(() => {
            this.hoverBottomQueue = !this.hoverBottomQueue;
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.hoverBottomQueue) {
          Column() {
            QueueSheet()
          }
          .layoutWeight(1)
          .width('100%')
          .clip(true)
        } else {
          Column() {
            this.TrackMetaAndControls(true)
          }
          .layoutWeight(1)
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .constraintSize({ maxWidth: 560 })
        }
      }
      .layoutWeight(1)
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .padding({
        left: 18,
        right: 18,
        top: 10,
        bottom: 8
      })
      .margin({
        left: Math.max(14, this.insets.leftInsetVp + 12),
        right: Math.max(14, this.insets.rightInsetVp + 12),
        bottom: Math.max(8, this.insets.navBarVp + 2)
      })
      .borderRadius(ThemeTokens.RADIUS_XL)
      .backgroundEffect(ThemeTokens.glassDarkSubtle())
      .border({ width: 0.8, color: '#30FFFFFF' })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  PaneTabChip(pane: NowPlayingPane, label: string, forWide: boolean) {
    Text(label)
      .fontSize(ThemeTokens.FONT_CAPTION)
      .fontWeight((forWide ? this.wideRightPane : this.activePane) === pane ? 600 : FontWeight.Normal)
      .fontColor((forWide ? this.wideRightPane : this.activePane) === pane ? '#141416' : '#E0FFFFFF')
      .padding({ left: 13, right: 13, top: 6, bottom: 6 })
      .borderRadius(ThemeTokens.RADIUS_PILL)
      .backgroundColor((forWide ? this.wideRightPane : this.activePane) === pane ? '#F5FFFFFF' : '#24FFFFFF')
      .border({
        width: 0.8,
        color: (forWide ? this.wideRightPane : this.activePane) === pane ? '#88FFFFFF' : '#38FFFFFF'
      })
      .shadow({
        radius: (forWide ? this.wideRightPane : this.activePane) === pane ? 10 : 0,
        color: '#2AFFFFFF',
        offsetX: 0,
        offsetY: 2
      })
      .animation({
        duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_FAST,
        curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
      })
      .onClick(() => {
        this.selectPane(pane, forWide);
      })
  }

  /**
   * Reads this.wideRightPane / this.activePane directly (never via a primitive by-value param)
   * so ArkUI @ComponentV2 re-renders reliably when switching between any two secondary tabs!
   */
  @Builder
  SecondaryPaneContent(forWide: boolean) {
    if ((forWide ? this.wideRightPane : this.activePane) === 'lyrics') {
      LyricsView()
    } else if ((forWide ? this.wideRightPane : this.activePane) === 'stage') {
      StageVisualizer()
    } else if ((forWide ? this.wideRightPane : this.activePane) === 'queue') {
      QueueSheet()
    } else if ((forWide ? this.wideRightPane : this.activePane) === 'comments') {
      CommentsView()
    } else {
      this.PodcastAboutPane()
    }
  }

  build() {
    if (this.store.nowPlayingOpen) {
      Stack({ alignContent: Alignment.Top }) {
        // 1. Dynamic ambient gradient backdrop
        Column()
          .width('100%')
          .height('100%')
          .linearGradient({
            angle: 165,
            colors: [
              [this.ambientPalette()[0], 0.0],
              [this.ambientPalette()[1], 0.65],
              ['#0A090C', 1.0]
            ]
          })
          .animation({
            duration: this.store.settings.reduceMotion ? 100 : MotionTokens.DURATION_AMBIENT,
            curve: Curve.EaseInOut
          })

        // 2. Soft blurred cover color wash
        if (this.backdropCoverUrl().length > 0) {
          Image(this.backdropCoverUrl())
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .blur(85)
            .opacity(0.28)
            .hitTestBehavior(HitTestMode.None)
        }

        // 3. Foreground content: 90-degree Half-Folded Tabletop Split OR Standard/Duo Layout
        if (this.isHoverTabletop()) {
          this.HoverTabletopLayout()
        } else {
        Column() {
          // Pull-down drag handle & header bar
          Column({ space: 6 }) {
            Row()
              .width(40)
              .height(4.5)
              .borderRadius(3)
              .backgroundColor('#55FFFFFF')

            Row() {
              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(20)
                  .fontColor(['#FFFFFF'])
              }
              .width(36)
              .height(36)
              .backgroundColor(Color.Transparent)
              .backgroundEffect(ThemeTokens.glassDarkOverlay())
              .border({ width: 0.8, color: '#38FFFFFF' })
              .onClick(() => this.dismiss())

              Column({ space: 1 }) {
                Text(this.store.radioName.length > 0 ? this.store.radioName : (this.store.currentTrack?.album?.name ?? I18n.t('app.name')))
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontWeight(600)
                  .fontColor('#E6FFFFFF')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.trackSourceName().length > 0) {
                  Text(this.trackSourceName())
                    .fontSize(ThemeTokens.FONT_MICRO)
                    .fontColor('#88FFFFFF')
                }
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Center)
              .padding({ left: 8, right: 8 })

              Row().width(36).height(36)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .padding({
            left: Math.max(18, this.insets.leftInsetVp + 12),
            right: Math.max(18, this.insets.rightInsetVp + 12),
            top: this.isUltraShortLandscape()
              ? Math.max(4, this.insets.statusBarVp + 1)
              : (this.isShortLandscape() ? Math.max(6, this.insets.statusBarVp + 2) : this.insets.statusBarVp + 8),
            bottom: this.isUltraShortLandscape() ? 2 : (this.isShortLandscape() ? 4 : 8)
          })
          .gesture(
            PanGesture({ direction: PanDirection.Vertical, distance: 8 })
              .onActionUpdate((e: GestureEvent) => {
                if (e.offsetY > 0) {
                  this.sheetOffsetY = e.offsetY;
                }
              })
              .onActionEnd((e: GestureEvent) => {
                if (e.offsetY > 110) {
                  this.dismiss();
                } else {
                  MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
                    this.sheetOffsetY = 0;
                  });
                }
              })
          )

          if (this.isWide()) {
            // Duo Split-Pane Layout for Unfolded Foldables (Mate X8), Pura X Landscape, & Tablets
            Row({ space: this.insets.widthVp >= 840 ? 28 : 20 }) {
              Column({ space: this.isUltraShortLandscape() ? 4 : (this.isShortLandscape() ? 8 : 16) }) {
                this.ArtworkShowcase()
                this.TrackMetaAndControls(this.isShortLandscape())
              }
              .width(this.insets.widthVp >= 840 ? '44%' : '46%')
              .height('100%')
              .justifyContent(FlexAlign.Center)

              // Right Frosted Liquid-Glass Secondary Stage (Lyrics / Stage / Up Next / Comments)
              Column({ space: 12 }) {
                Scroll() {
                  Row({ space: 8 }) {
                    if (this.isPodcast(this.store.currentTrack)) {
                      this.PaneTabChip('about', I18n.t('player.about'), true)
                    } else {
                      this.PaneTabChip('lyrics', I18n.t('player.lyrics'), true)
                      this.PaneTabChip('stage', I18n.t('player.stage'), true)
                    }
                    this.PaneTabChip('queue', I18n.t('player.upNext'), true)
                    if (this.trackCaps().comments) {
                      this.PaneTabChip('comments', I18n.t('player.comments'), true)
                    }
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width('100%')

                Column() {
                  this.SecondaryPaneContent(true)
                }
                .layoutWeight(1)
                .width('100%')
                .clip(true)
              }
              .layoutWeight(1)
              .height('100%')
              .padding({ left: 16, right: 16, top: 14, bottom: 14 })
              .borderRadius(ThemeTokens.RADIUS_XL)
              .backgroundEffect(ThemeTokens.glassDarkSubtle())
              .border({ width: 0.8, color: '#28FFFFFF' })
            }
            .layoutWeight(1)
            .width('100%')
            .padding({
              left: Math.max(24, this.insets.leftInsetVp + 20),
              right: Math.max(24, this.insets.rightInsetVp + 20),
              top: this.isShortLandscape() ? 2 : 8,
              bottom: this.isUltraShortLandscape()
                ? Math.max(12, this.insets.navBarVp + 4)
                : (this.isShortLandscape() ? Math.max(18, this.insets.navBarVp + 10) : Math.max(16, this.insets.navBarVp + 10))
            })
          } else {
            // Phone / Pura X Portrait Single-Column Layout (centered maxWidth for balanced 16:10 proportions)
            Column({ space: 12 }) {
              // Segmented Liquid Glass pane bar
              Scroll() {
                Row({ space: 8 }) {
                  this.PaneTabChip('artwork', I18n.t('player.styleCover'), false)
                  if (this.isPodcast(this.store.currentTrack)) {
                    this.PaneTabChip('about', I18n.t('player.about'), false)
                  } else {
                    this.PaneTabChip('lyrics', I18n.t('player.lyrics'), false)
                    this.PaneTabChip('stage', I18n.t('player.stage'), false)
                  }
                  this.PaneTabChip('queue', I18n.t('player.upNext'), false)
                  if (this.trackCaps().comments) {
                    this.PaneTabChip('comments', I18n.t('player.comments'), false)
                  }
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')

              if (this.activePane === 'artwork') {
                Column() {
                  Blank()
                  this.ArtworkShowcase()
                  Blank()
                  this.TrackMetaAndControls()
                }
                .layoutWeight(1)
                .width('100%')
                .constraintSize({ maxWidth: 460 })
              } else {
                // Full secondary pane + compact Liquid-Glass mini transport strip
                Column({ space: 10 }) {
                  Column() {
                    this.SecondaryPaneContent(false)
                  }
                  .layoutWeight(1)
                  .width('100%')
                  .clip(true)

                  // Compact play/pause & seek bar while viewing lyrics/queue/comments
                  Row({ space: 12 }) {
                    Stack() {
                      CoverArt({
                        url: this.store.currentTrack?.album?.imageUrl,
                        sourceId: this.store.currentTrack?.source ?? '',
                        artSize: 38,
                        radius: ThemeTokens.RADIUS_XS,
                        fallbackSeed: this.store.currentTrack ? this.store.currentTrack.id : 'np'
                      })
                    }
                    .onClick(() => {
                      try {
                        this.getUIContext().animateTo({
                          duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_STANDARD,
                          curve: MotionTokens.smoothCurve(this.store.settings.reduceMotion),
                          expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
                        }, () => {
                          this.selectPane('artwork', false);
                        });
                      } catch (_e) {
                        this.selectPane('artwork', false);
                      }
                    })
                    Column({ space: 1 }) {
                      Text(this.store.currentTrack ? this.store.currentTrack.name : '')
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontWeight(600)
                        .fontColor('#FFFFFF')
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.store.playbackError.length > 0
                        ? this.store.playbackError
                        : `${formatDurationMs(this.store.positionMs)} / ${formatDurationMs(this.store.durationMs)}`)
                        .fontSize(ThemeTokens.FONT_MICRO)
                        .fontColor(this.store.playbackError.length > 0 ? ThemeTokens.ACCENT_DARK : '#99FFFFFF')
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    Button({ type: ButtonType.Circle }) {
                      if (this.store.isBuffering) {
                        LoadingProgress()
                          .width(18)
                          .height(18)
                          .color('#141416')
                      } else if (this.store.playbackError.length > 0 && !this.store.isPlaying) {
                        SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                          .fontSize(17)
                          .fontColor(['#141416'])
                      } else {
                        SymbolGlyph(this.store.isPlaying ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
                          .fontSize(18)
                          .fontColor(['#141416'])
                      }
                    }
                    .width(38)
                    .height(38)
                    .backgroundColor('#FFFFFF')
                    .shadow({
                      radius: 12,
                      color: '#30FFFFFF',
                      offsetX: 0,
                      offsetY: 3
                    })
                    .onClick(() => {
                      if (this.store.playbackError.length > 0 && !this.store.isPlaying) {
                        this.retryCurrentTrack();
                      } else {
                        this.store.togglePlayPause();
                      }
                    })

                    Button({ type: ButtonType.Circle }) {
                      SymbolGlyph($r('sys.symbol.forward_end_fill'))
                        .fontSize(17)
                        .fontColor(['#FFFFFF'])
                    }
                    .width(34)
                    .height(34)
                    .backgroundColor('#22FFFFFF')
                    .border({ width: 0.8, color: '#38FFFFFF' })
                    .onClick(() => this.store.nextTrack())
                  }
                  .width('100%')
                  .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                  .borderRadius(ThemeTokens.RADIUS_LG)
                  .backgroundEffect(ThemeTokens.glassDarkOverlay())
                  .border({ width: 0.8, color: '#38FFFFFF' })
                }
                .layoutWeight(1)
                .width('100%')
              }
            }
            .layoutWeight(1)
            .width('100%')
            .padding({
              left: Math.max(20, this.insets.leftInsetVp + 12),
              right: Math.max(20, this.insets.rightInsetVp + 12),
              top: 4,
              bottom: Math.max(18, this.insets.navBarVp + 10)
            })
          }
        }
        .width('100%')
        .height('100%')
        }

        // 4. Compact landscape vertical volume popover (click outside or tap speaker icon again to close)
        if (this.volumePopoverOpen && this.usesCompactVolumePopover()) {
          Stack({ alignContent: Alignment.BottomStart }) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor('#01000000')
              .onClick(() => this.closeVolumePopover())

            Column({ space: 8 }) {
              Text(`${Math.round(this.store.settings.volume * 100)}%`)
                .fontSize(ThemeTokens.FONT_MICRO)
                .fontWeight(600)
                .fontColor('#E6FFFFFF')
                .maxLines(1)

              Slider({
                value: Math.round(this.store.settings.volume * 100),
                min: 0,
                max: 100,
                style: SliderStyle.OutSet,
                direction: Axis.Vertical,
                reverse: true
              })
                .height(this.isUltraShortLandscape() ? 120 : 138)
                .blockColor('#FFFFFF')
                .trackColor('#30FFFFFF')
                .selectedColor('#FFFFFF')
                .trackThickness(4)
                .onChange((val: number, mode: SliderChangeMode) => {
                  if (val > 1) {
                    this.lastNonZeroVolume = val / 100;
                  }
                  const persist = mode === SliderChangeMode.End || mode === SliderChangeMode.Click;
                  this.store.setVolume(val / 100, persist);
                })

              Button({ type: ButtonType.Circle }) {
                SymbolGlyph(this.store.settings.volume <= 0.01
                  ? $r('sys.symbol.speaker_slash_fill')
                  : $r('sys.symbol.speaker_wave_2_fill'))
                  .fontSize(15)
                  .fontColor([this.store.settings.volume <= 0.01 ? ThemeTokens.ACCENT_DARK : '#E6FFFFFF'])
              }
              .width(32)
              .height(32)
              .backgroundColor(this.store.settings.volume <= 0.01 ? '#28FF4D6A' : '#24FFFFFF')
              .border({
                width: 0.8,
                color: this.store.settings.volume <= 0.01 ? '#55FF4D6A' : '#38FFFFFF'
              })
              .onClick(() => this.toggleMute())
            }
            .width(52)
            .alignItems(HorizontalAlign.Center)
            .padding({ left: 6, right: 6, top: 10, bottom: 8 })
            .margin({
              left: this.volumePopoverX(),
              bottom: this.volumePopoverBottomMargin()
            })
            .borderRadius(26)
            .backgroundColor('#E61E1E26')
            .border({ width: 0.9, color: '#45FFFFFF' })
            .shadow({
              radius: 26,
              color: '#66000000',
              offsetX: 0,
              offsetY: 10
            })
            .transition(TransitionEffect.OPACITY
              .combine(TransitionEffect.scale({ x: 0.9, y: 0.9 }))
              .combine(TransitionEffect.translate({ y: 12 })))
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.OPACITY)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#0A090C')
      .clip(true)
      .translate({ y: this.sheetOffsetY })
      .transition(TransitionEffect.translate({ y: Math.max(960, this.insets.heightVp + 80) }))
    }
  }
}
