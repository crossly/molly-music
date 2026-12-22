import {
  artistsDisplay,
  formatDurationMs,
  RepeatMode,
  Track
} from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { CoverArt } from './CoverArt';

/**
 * Floating frosted Mini Player pill (phone / Duo wide-phone & foldable)
 * & full-width Player Bar (tablet / 2in1).
 * Pill supports 1:1 finger-tracking horizontal PanGesture swipe left/right to skip tracks.
 */
@ComponentV2
export struct MiniPlayerBar {
  @Param wideMode: boolean = false;
  @Param duoMode: boolean = false;

  @Local dragOffsetX: number = 0;
  @Local isDragging: boolean = false;
  @Local pressed: boolean = false;
  @Local playPressed: boolean = false;
  @Local scrubbing: boolean = false;
  @Local scrubMs: number = 0;

  @Local store: AppStore = AppStore.instance();

  private lastNonZeroVolume: number = 0.85;

  aboutToAppear(): void {
    if (this.store.settings.volume > 0.01) {
      this.lastNonZeroVolume = this.store.settings.volume;
    }
  }

  @Monitor('store.currentTrack')
  onTrackChanged(): void {
    this.scrubbing = false;
    this.scrubMs = 0;
  }

  private clampedSliderPosition(): number {
    const maxVal = Math.max(1000, this.store.durationMs);
    const raw = this.scrubbing ? this.scrubMs : this.store.positionMs;
    return Math.max(0, Math.min(maxVal, raw));
  }

  private handlePlayOrRetry(): void {
    if (!this.store.currentTrack) {
      return;
    }
    if (this.store.playbackError.length > 0 && !this.store.isPlaying) {
      if (this.store.queueAt >= 0 && this.store.queueAt < this.store.queueOrder.length) {
        this.store.jumpToQueue(this.store.queueAt);
      } else {
        this.store.playTrack(this.store.currentTrack);
      }
      return;
    }
    this.store.togglePlayPause();
  }

  private toggleMute(): void {
    if (this.store.settings.volume > 0.01) {
      this.lastNonZeroVolume = this.store.settings.volume;
      this.store.setVolume(0);
    } else {
      this.store.setVolume(this.lastNonZeroVolume > 0.05 ? this.lastNonZeroVolume : 0.85);
    }
  }

  private progressRatio(): number {
    if (this.store.durationMs <= 0) {
      return 0;
    }
    const pos = this.scrubbing ? this.scrubMs : this.store.positionMs;
    return Math.max(0, Math.min(1, pos / this.store.durationMs));
  }

  private canLike(track: Track | null): boolean {
    if (!track) {
      return false;
    }
    const caps = this.store.capsForSource(track.source);
    if (track.showId && track.showId.length > 0) {
      return caps.likeEpisode;
    }
    return caps.like;
  }

  private subtitleFor(track: Track | null): string {
    if (!track) {
      return I18n.t('app.name');
    }
    if (this.store.playbackError.length > 0) {
      return this.store.playbackError;
    }
    if (this.store.isBuffering) {
      return I18n.t('player.buffering');
    }
    const artist = artistsDisplay(track.artists);
    if (artist.length > 0) {
      return artist;
    }
    return track.album?.name ?? '';
  }

  private repeatIcon(): Resource {
    if (this.store.repeat === RepeatMode.One) {
      return $r('sys.symbol.repeat_1');
    }
    return $r('sys.symbol.repeat');
  }

  @Builder
  PhoneMiniPill() {
    Column() {
      Row({ space: 10 }) {
        CoverArt({
          url: this.store.currentTrack?.album?.imageUrl,
          sourceId: this.store.currentTrack?.source ?? '',
          artSize: 44,
          radius: ThemeTokens.RADIUS_SM,
          fallbackSeed: this.store.currentTrack ? this.store.currentTrack.id : 'idle'
        })

        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(this.store.currentTrack ? this.store.currentTrack.name : I18n.t('player.notPlaying'))
              .fontSize(ThemeTokens.FONT_BODY)
              .fontWeight(600)
              .fontColor($r('app.color.text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (this.store.qualityLabel.length > 0 || this.store.isLossless) {
              Text(this.store.isAudioVivid
                ? 'VIVID'
                : (this.store.isSpatial
                  ? (this.store.qualityLabel.length > 0 ? this.store.qualityLabel : 'SPATIAL')
                  : (this.store.isHiRes
                    ? (this.store.qualityLabel === 'MASTER' ? 'MASTER' : 'HR')
                    : (this.store.isLossless ? 'SQ' : this.store.qualityLabel))))
                .fontSize(ThemeTokens.FONT_MICRO)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.store.isSpatial
                  ? (this.store.isDark ? '#7AE7FF' : '#0077AA')
                  : (this.store.isHiRes
                    ? (this.store.isDark ? '#FFD37A' : '#B86E00')
                    : $r('app.color.accent_jasmine')))
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .borderRadius(ThemeTokens.RADIUS_PILL)
                .backgroundColor(this.store.isSpatial
                  ? (this.store.isDark ? '#2838C8FF' : '#180077AA')
                  : (this.store.isHiRes
                    ? (this.store.isDark ? '#28FFB84D' : '#18B86E00')
                    : $r('app.color.accent_jasmine_soft')))
                .border({
                  width: 0.7,
                  color: this.store.isSpatial
                    ? (this.store.isDark ? '#667AE7FF' : '#550077AA')
                    : (this.store.isHiRes
                      ? (this.store.isDark ? '#66FFD37A' : '#55B86E00')
                      : $r('app.color.accent_jasmine'))
                })
                .maxLines(1)
                .flexShrink(0)
            }
          }
          .width('100%')

          Text(this.subtitleFor(this.store.currentTrack))
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor(this.store.playbackError.length > 0
              ? $r('app.color.accent_rose')
              : $r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.canLike(this.store.currentTrack)) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph(this.store.currentTrack && this.store.isTrackLiked(this.store.currentTrack)
              ? $r('sys.symbol.heart_fill')
              : $r('sys.symbol.heart'))
              .fontSize(18)
              .fontColor([this.store.currentTrack && this.store.isTrackLiked(this.store.currentTrack)
                ? $r('app.color.accent_jasmine')
                : $r('app.color.text_secondary')])
          }
          .width(36)
          .height(36)
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            if (this.store.currentTrack) {
              this.store.toggleLike(this.store.currentTrack);
            }
          })
        }

        if (this.duoMode) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.backward_end_fill'))
              .fontSize(17)
              .fontColor([$r('app.color.text_primary')])
          }
          .width(36)
          .height(36)
          .backgroundColor(Color.Transparent)
          .opacity(this.store.currentTrack ? 1 : 0.45)
          .enabled(this.store.currentTrack !== null)
          .onClick(() => {
            this.store.prevTrack();
          })
        }

        Button({ type: ButtonType.Circle }) {
          if (this.store.isBuffering) {
            LoadingProgress()
              .width(20)
              .height(20)
              .color($r('app.color.accent_jasmine'))
          } else if (this.store.playbackError.length > 0 && !this.store.isPlaying) {
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(18)
              .fontColor([$r('app.color.accent_jasmine')])
          } else {
            SymbolGlyph(this.store.isPlaying ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
              .fontSize(19)
              .fontColor([this.store.isPlaying
                ? $r('app.color.accent_jasmine')
                : $r('app.color.text_primary')])
          }
        }
        .width(40)
        .height(40)
        .backgroundColor(this.store.isPlaying
          ? $r('app.color.glass_tint_active')
          : (this.store.isDark ? '#24FFFFFF' : '#12141416'))
        .border({
          width: 0.7,
          color: this.store.isPlaying
            ? $r('app.color.accent_jasmine_soft')
            : ThemeTokens.glassBorderColor(this.store.isDark)
        })
        .opacity(this.store.currentTrack ? 1 : 0.45)
        .enabled(this.store.currentTrack !== null)
        .onClick(() => {
          this.handlePlayOrRetry();
        })

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.forward_end_fill'))
            .fontSize(18)
            .fontColor([$r('app.color.text_primary')])
        }
        .width(36)
        .height(36)
        .backgroundColor(Color.Transparent)
        .opacity(this.store.currentTrack ? 1 : 0.45)
        .enabled(this.store.currentTrack !== null)
        .onClick(() => {
          this.store.nextTrack();
        })
      }
      .width('100%')
      .height(ThemeTokens.MINI_PLAYER_HEIGHT - 5.5)
      .padding({ left: 10, right: 8 })
      .alignItems(VerticalAlign.Center)

      // Bottom inner-edge progress hairline so the top glass specular rim stays razor-clean
      Row() {
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(2.5)
            .borderRadius(ThemeTokens.RADIUS_PILL)
            .backgroundColor($r('app.color.divider_subtle'))
          Row()
            .width('100%')
            .height(2.5)
            .borderRadius(ThemeTokens.RADIUS_PILL)
            .backgroundColor($r('app.color.accent_jasmine'))
            .scale({ x: this.progressRatio(), y: 1, centerX: '0%', centerY: '50%' })
            .animation({
              duration: this.store.settings.reduceMotion ? 0 : 180,
              curve: Curve.Linear
            })
        }
        .width('100%')
        .height(2.5)
        .borderRadius(ThemeTokens.RADIUS_PILL)
        .clip(true)
      }
      .width('100%')
      .padding({ left: 24, right: 24, bottom: 3 })
    }
    .width('100%')
    .borderRadius(ThemeTokens.RADIUS_XL)
    .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
    .border({
      width: 1,
      color: ThemeTokens.glassBorderColor(this.store.isDark)
    })
    .shadow({
      radius: 26,
      color: ThemeTokens.glassShadowColor(this.store.isDark),
      offsetX: 0,
      offsetY: 8
    })
    .scale({ x: this.pressed && !this.isDragging ? 0.985 : 1, y: this.pressed && !this.isDragging ? 0.985 : 1 })
    .animation({
      duration: (this.store.settings.reduceMotion || this.isDragging) ? 0 : MotionTokens.DURATION_MICRO,
      curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
    })
    // Keep translate after .animation() so PanGesture tracks 1:1 and animateTo never conflicts
    .translate({ x: this.dragOffsetX })
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 12 })
        .onActionUpdate((event: GestureEvent) => {
          if (!this.store.currentTrack) {
            return;
          }
          this.isDragging = true;
          this.dragOffsetX = Math.max(-72, Math.min(72, event.offsetX * 0.55));
        })
        .onActionEnd((event: GestureEvent) => {
          this.isDragging = false;
          if (!this.store.currentTrack) {
            this.dragOffsetX = 0;
            return;
          }
          const dx = event.offsetX;
          try {
            this.getUIContext().animateTo({
              duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_FAST,
              curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion),
              expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
            }, () => {
              this.dragOffsetX = 0;
            });
          } catch (_e) {
            this.dragOffsetX = 0;
          }
          if (dx <= -48) {
            this.store.nextTrack();
          } else if (dx >= 48) {
            this.store.prevTrack();
          }
        })
        .onActionCancel(() => {
          this.isDragging = false;
          try {
            this.getUIContext().animateTo({
              duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_FAST,
              curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion),
              expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
            }, () => {
              this.dragOffsetX = 0;
            });
          } catch (_e) {
            this.dragOffsetX = 0;
          }
        })
    )
    .onClick(() => {
      if (this.store.currentTrack) {
        try {
          this.getUIContext().animateTo({
            duration: this.store.settings.reduceMotion ? 80 : 320,
            curve: Curve.FastOutSlowIn,
            expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
          }, () => {
            this.store.openNowPlaying();
          });
        } catch (_e) {
          this.store.openNowPlaying();
        }
      }
    })
  }

  @Builder
  TabletPlayerBar() {
    Row({ space: 18 }) {
      // Left: Track info + heart
      Row({ space: 12 }) {
        CoverArt({
          url: this.store.currentTrack?.album?.imageUrl,
          sourceId: this.store.currentTrack?.source ?? '',
          artSize: 52,
          radius: ThemeTokens.RADIUS_SM,
          elevated: true,
          fallbackSeed: this.store.currentTrack ? this.store.currentTrack.id : 'idle'
        })

        Column({ space: 3 }) {
          Text(this.store.currentTrack ? this.store.currentTrack.name : I18n.t('player.notPlaying'))
            .fontSize(ThemeTokens.FONT_BODY)
            .fontWeight(600)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          Text(this.subtitleFor(this.store.currentTrack))
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor(this.store.playbackError.length > 0
              ? $r('app.color.accent_rose')
              : $r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.canLike(this.store.currentTrack)) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph(this.store.currentTrack && this.store.isTrackLiked(this.store.currentTrack)
              ? $r('sys.symbol.heart_fill')
              : $r('sys.symbol.heart'))
              .fontSize(18)
              .fontColor([this.store.currentTrack && this.store.isTrackLiked(this.store.currentTrack)
                ? $r('app.color.accent_jasmine')
                : $r('app.color.text_tertiary')])
          }
          .width(36)
          .height(36)
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            if (this.store.currentTrack) {
              this.store.toggleLike(this.store.currentTrack);
            }
          })
        }
      }
      .width('30%')
      .onClick(() => {
        if (this.store.currentTrack) {
          this.store.openNowPlaying();
        }
      })

      // Center: Transport + scrubber
      Column({ space: 4 }) {
        Row({ space: 18 }) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.shuffle'))
              .fontSize(16)
              .fontColor([this.store.shuffle ? $r('app.color.accent_jasmine') : $r('app.color.text_tertiary')])
          }
          .width(32)
          .height(32)
          .backgroundColor(this.store.shuffle ? $r('app.color.glass_tint_active') : Color.Transparent)
          .onClick(() => this.store.toggleShuffle())

          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.backward_end_fill'))
              .fontSize(18)
              .fontColor([$r('app.color.text_primary')])
          }
          .width(34)
          .height(34)
          .backgroundColor(Color.Transparent)
          .onClick(() => this.store.prevTrack())

          Button({ type: ButtonType.Circle }) {
            if (this.store.isBuffering) {
              LoadingProgress()
                .width(18)
                .height(18)
                .color('#FFFFFF')
            } else if (this.store.playbackError.length > 0 && !this.store.isPlaying) {
              SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                .fontSize(18)
                .fontColor(['#FFFFFF'])
            } else {
              SymbolGlyph(this.store.isPlaying ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
                .fontSize(19)
                .fontColor(['#FFFFFF'])
            }
          }
          .width(40)
          .height(40)
          .backgroundColor($r('app.color.accent_jasmine'))
          .shadow({
            radius: 14,
            color: this.store.isDark ? '#4DFF4D6A' : '#40E62442',
            offsetX: 0,
            offsetY: 4
          })
          .scale({ x: this.playPressed ? 0.92 : 1, y: this.playPressed ? 0.92 : 1 })
          .animation({
            duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_MICRO,
            curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
          })
          .onTouch((e: TouchEvent) => {
            if (e.type === TouchType.Down) {
              this.playPressed = true;
            } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
              this.playPressed = false;
            }
          })
          .onClick(() => this.handlePlayOrRetry())

          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.forward_end_fill'))
              .fontSize(18)
              .fontColor([$r('app.color.text_primary')])
          }
          .width(34)
          .height(34)
          .backgroundColor(Color.Transparent)
          .onClick(() => this.store.nextTrack())

          Button({ type: ButtonType.Circle }) {
            SymbolGlyph(this.repeatIcon())
              .fontSize(16)
              .fontColor([this.store.repeat !== RepeatMode.Off
                ? $r('app.color.accent_jasmine')
                : $r('app.color.text_tertiary')])
          }
          .width(32)
          .height(32)
          .backgroundColor(this.store.repeat !== RepeatMode.Off
            ? $r('app.color.glass_tint_active')
            : Color.Transparent)
          .onClick(() => this.store.cycleRepeat())
        }
        .justifyContent(FlexAlign.Center)

        Row({ space: 8 }) {
          Text(formatDurationMs(this.clampedSliderPosition()))
            .fontSize(ThemeTokens.FONT_MICRO)
            .fontColor($r('app.color.text_tertiary'))
            .width(38)
            .textAlign(TextAlign.End)

          Slider({
            value: this.clampedSliderPosition(),
            min: 0,
            max: Math.max(1000, this.store.durationMs),
            style: SliderStyle.OutSet
          })
            .layoutWeight(1)
            .blockColor($r('app.color.accent_jasmine'))
            .trackColor($r('app.color.divider_subtle'))
            .selectedColor($r('app.color.accent_jasmine'))
            .trackThickness(3.5)
            .onChange((value: number, mode: SliderChangeMode) => {
              if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
                this.scrubbing = true;
                this.scrubMs = value;
              } else if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                this.scrubbing = false;
                this.store.seekTo(value);
              }
            })

          Text(formatDurationMs(this.store.durationMs))
            .fontSize(ThemeTokens.FONT_MICRO)
            .fontColor($r('app.color.text_tertiary'))
            .width(38)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .layoutWeight(1)

      // Right: Quality badge, volume, expand Now Playing
      Row({ space: 10 }) {
        if (this.store.qualityLabel.length > 0 || this.store.isLossless || this.store.currentQuality.length > 0) {
          Text(this.store.qualityLabel.length > 0
            ? this.store.qualityLabel
            : (this.store.isLossless ? 'LOSSLESS' : this.store.currentQuality.toUpperCase()))
            .fontSize(ThemeTokens.FONT_MICRO)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.store.isSpatial
              ? (this.store.isDark ? '#7AE7FF' : '#0077AA')
              : (this.store.isHiRes
                ? (this.store.isDark ? '#FFD37A' : '#B86E00')
                : $r('app.color.accent_jasmine')))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(ThemeTokens.RADIUS_PILL)
            .backgroundColor(this.store.isSpatial
              ? (this.store.isDark ? '#2838C8FF' : '#180077AA')
              : (this.store.isHiRes
                ? (this.store.isDark ? '#28FFB84D' : '#18B86E00')
                : $r('app.color.accent_jasmine_soft')))
            .border({
              width: 0.7,
              color: this.store.isSpatial
                ? (this.store.isDark ? '#667AE7FF' : '#550077AA')
                : (this.store.isHiRes
                  ? (this.store.isDark ? '#66FFD37A' : '#55B86E00')
                  : $r('app.color.accent_jasmine'))
            })
        }

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph(this.store.settings.volume <= 0.01
            ? $r('sys.symbol.speaker_slash_fill')
            : $r('sys.symbol.speaker_wave_2_fill'))
            .fontSize(16)
            .fontColor([this.store.settings.volume <= 0.01
              ? $r('app.color.accent_jasmine')
              : $r('app.color.text_secondary')])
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
          .width(86)
          .blockColor($r('app.color.text_primary'))
          .trackColor($r('app.color.divider_subtle'))
          .selectedColor($r('app.color.accent_jasmine'))
          .trackThickness(3)
          .onChange((val: number, mode: SliderChangeMode) => {
            if (val > 1) {
              this.lastNonZeroVolume = val / 100;
            }
            const persist = mode === SliderChangeMode.End || mode === SliderChangeMode.Click;
            this.store.setVolume(val / 100, persist);
          })

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.chevron_up'))
            .fontSize(18)
            .fontColor([$r('app.color.text_primary')])
        }
        .width(34)
        .height(34)
        .backgroundColor(this.store.isDark ? '#20FFFFFF' : '#12141416')
        .border({ width: 0.6, color: ThemeTokens.glassBorderColor(this.store.isDark) })
        .onClick(() => {
          if (this.store.currentTrack) {
            this.store.openNowPlaying();
          }
        })
      }
      .width('28%')
      .justifyContent(FlexAlign.End)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(78)
    .padding({ left: 18, right: 18 })
    .borderRadius(ThemeTokens.RADIUS_XL)
    .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
    .border({
      width: 1,
      color: ThemeTokens.glassBorderColor(this.store.isDark)
    })
    .shadow({
      radius: 28,
      color: ThemeTokens.glassShadowColor(this.store.isDark),
      offsetX: 0,
      offsetY: 10
    })
  }

  build() {
    if (this.wideMode) {
      this.TabletPlayerBar();
    } else {
      this.PhoneMiniPill();
    }
  }
}
