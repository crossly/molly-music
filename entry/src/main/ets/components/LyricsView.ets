import { displaySync } from '@kit.ArkGraphics2D';
import {
  Comment,
  ParsedLyricLine,
  ParsedLyricWord,
  QuietSpan
} from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { I18n } from '../common/I18n';
import { findActiveLineIndex } from '../player/LyricsParser';
import { AppLifecycleState } from '../common/AppLifecycleState';
import { AppStore } from '../store/AppStore';

/**
 * Apple Music grade luminous floating timed word-by-word scrolling lyrics pane
 * with translation, auto-center smooth scroll, click-to-seek, Japanese typography support,
 * and floating Liquid-Glass Hot Comment card during >=8s quiet spans.
 */
@ComponentV2
export struct LyricsView {
  @Local userScrolling: boolean = false;
  @Local lastScrolledIdx: number = -1;
  @Local smoothPosMs: number = 0;
  @Local displayActiveIdx: number = -1;

  private listScroller: Scroller = new Scroller();
  private initScrollTimer: number = -1;
  private resumeScrollTimer: number = -1;
  private frameSync: displaySync.DisplaySync | null = null;
  private lastVisualMs: number = 0;
  private lastTrackKey: string = '';
  @Local store: AppStore = AppStore.instance();
  @Local lifecycle: AppLifecycleState = AppLifecycleState.connect();

  private frameCallback: (info: displaySync.IntervalInfo) => void = (info: displaySync.IntervalInfo) => {
    this.onVsyncFrame(info);
  };

  aboutToAppear(): void {
    this.lastTrackKey = this.currentTrackKey();
    const initialPos = this.computeDeadReckonedTarget();
    this.smoothPosMs = initialPos;
    const lines = this.store.parsedLyrics ? this.store.parsedLyrics.lines : [];
    const idx = findActiveLineIndex(lines, initialPos + 60);
    this.displayActiveIdx = idx;
    if (idx >= 0) {
      this.lastScrolledIdx = idx;
      this.initScrollTimer = setTimeout(() => {
        this.initScrollTimer = -1;
        try {
          this.listScroller.scrollToIndex(idx + 1, false, ScrollAlign.CENTER);
        } catch (_e) {
          // Ignore if list not yet laid out
        }
      }, 60);
    }
    this.updateVsyncState();
  }

  aboutToDisappear(): void {
    this.stopVsyncLoop();
    if (this.initScrollTimer !== -1) {
      clearTimeout(this.initScrollTimer);
      this.initScrollTimer = -1;
    }
    this.clearResumeScrollTimer();
  }

  private clearResumeScrollTimer(): void {
    if (this.resumeScrollTimer !== -1) {
      clearTimeout(this.resumeScrollTimer);
      this.resumeScrollTimer = -1;
    }
  }

  private currentTrackKey(): string {
    const t = this.store.currentTrack;
    return t ? `${t.source}:${t.id}` : '';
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

  private updateVsyncState(): void {
    if (this.store.isPlaying && !this.store.settings.reduceMotion && !this.lifecycle.inBackground) {
      this.startVsyncLoop();
    } else {
      this.stopVsyncLoop();
    }
  }

  private startVsyncLoop(): void {
    if (this.frameSync !== null) {
      return;
    }
    try {
      const ds = displaySync.create();
      ds.setExpectedFrameRateRange({ min: 30, max: 60, expected: 60 });
      ds.on('frame', this.frameCallback);
      ds.start();
      this.frameSync = ds;
      this.lastVisualMs = Date.now();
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
      this.lastVisualMs = 0;
    }
  }

  private onVsyncFrame(_info: displaySync.IntervalInfo): void {
    if (!this.store.isPlaying || this.store.settings.reduceMotion || this.lifecycle.inBackground) {
      this.stopVsyncLoop();
      return;
    }
    if (this.store.isBuffering) {
      return;
    }
    const now = Date.now();
    const anchor = this.store.positionMs;
    const wall = this.store.positionAnchorWallMs;
    const elapsed = wall > 0 ? Math.max(0, now - wall) : 0;
    const dur = this.store.durationMs;
    const rawTarget = dur > 0 ? Math.min(dur, anchor + elapsed) : anchor + elapsed;

    const diff = rawTarget - this.smoothPosMs;
    if (Math.abs(diff) > 450) {
      this.smoothPosMs = rawTarget;
    } else if (diff >= 0) {
      this.smoothPosMs = this.smoothPosMs + diff * 0.35;
    }
    // Minor backward AVPlayer timeUpdate jitter (< 450ms): hold steady so lyrics never jerk backward
    this.lastVisualMs = now;

    const lines = this.store.parsedLyrics ? this.store.parsedLyrics.lines : [];
    const nextIdx = findActiveLineIndex(lines, this.smoothPosMs + 60);
    if (nextIdx !== this.displayActiveIdx) {
      this.displayActiveIdx = nextIdx;
      if (!this.userScrolling && nextIdx >= 0) {
        this.lastScrolledIdx = nextIdx;
        try {
          this.listScroller.scrollToIndex(nextIdx + 1, !this.store.settings.reduceMotion, ScrollAlign.CENTER);
        } catch (_e) {
          // Ignore if list not yet laid out
        }
      }
    }
  }

  @Monitor('store.isPlaying', 'store.settings', 'lifecycle.inBackground')
  onPlaybackOrSettingsChanged(): void {
    this.updateVsyncState();
    if (!this.store.isPlaying || this.store.settings.reduceMotion || !this.lifecycle.inBackground) {
      this.syncImmediate(false);
    }
  }

  @Monitor('store.positionMs', 'store.currentTrack', 'store.parsedLyrics')
  onPositionOrTrackChanged(): void {
    const key = this.currentTrackKey();
    const trackChanged = key !== this.lastTrackKey;
    if (trackChanged) {
      this.lastTrackKey = key;
      this.lastScrolledIdx = -1;
      this.userScrolling = false;
    }
    this.syncImmediate(trackChanged);
  }

  private syncImmediate(trackChanged: boolean): void {
    const anchor = this.store.positionMs;
    if (trackChanged || this.frameSync === null || Math.abs(anchor - this.smoothPosMs) > 450) {
      this.smoothPosMs = anchor;
    }
    const lines = this.store.parsedLyrics ? this.store.parsedLyrics.lines : [];
    const nextIdx = findActiveLineIndex(lines, this.smoothPosMs + 60);
    if (nextIdx !== this.displayActiveIdx) {
      this.displayActiveIdx = nextIdx;
    }
    if (!this.userScrolling && nextIdx >= 0 && nextIdx !== this.lastScrolledIdx) {
      this.lastScrolledIdx = nextIdx;
      try {
        this.listScroller.scrollToIndex(
          nextIdx + 1,
          !this.store.settings.reduceMotion && !trackChanged,
          ScrollAlign.CENTER
        );
      } catch (_e) {
        // Ignore if list not yet laid out
      }
    }
  }

  private pauseAutoScrollBriefly(): void {
    this.userScrolling = true;
    this.clearResumeScrollTimer();
    this.resumeScrollTimer = setTimeout(() => {
      this.resumeScrollTimer = -1;
      this.userScrolling = false;
      const idx = this.displayActiveIdx;
      if (idx >= 0) {
        this.lastScrolledIdx = idx;
        try {
          this.listScroller.scrollToIndex(idx + 1, !this.store.settings.reduceMotion, ScrollAlign.CENTER);
        } catch (_e) {
          // Ignore if list not yet laid out
        }
      }
    }, 3600);
  }

  private lyricFontFamily(): string {
    const lang = this.store.parsedLyrics?.lang ?? '';
    return lang === 'ja' ? 'HarmonyOS Sans JP, HarmonyOS Sans' : 'HarmonyOS Sans';
  }

  private activeQuietSpan(): QuietSpan | null {
    const lyrics = this.store.parsedLyrics;
    if (!lyrics || lyrics.quiets.length === 0) {
      return null;
    }
    const pos = this.smoothPosMs;
    for (let i = 0; i < lyrics.quiets.length; i++) {
      const span = lyrics.quiets[i];
      if (span.toMs - span.fromMs >= 8000 && pos >= span.fromMs + 1000 && pos <= span.toMs - 1000) {
        return span;
      }
    }
    return null;
  }

  private hotCommentForQuiet(): Comment | null {
    if (!this.store.settings.hotComments) {
      return null;
    }
    const span = this.activeQuietSpan();
    if (!span || this.store.trackComments.length === 0) {
      return null;
    }
    const lyrics = this.store.parsedLyrics;
    let spanIndex = 0;
    if (lyrics) {
      for (let i = 0; i < lyrics.quiets.length; i++) {
        if (lyrics.quiets[i].fromMs === span.fromMs) {
          spanIndex = i;
          break;
        }
      }
    }
    return this.store.trackComments[spanIndex % this.store.trackComments.length];
  }

  private inactiveLineColor(idx: number): string {
    const active = this.displayActiveIdx;
    if (active < 0) {
      return '#52FFFFFF';
    }
    return Math.abs(idx - active) >= 3 ? '#32FFFFFF' : '#58FFFFFF';
  }

  private inactiveTranslationColor(idx: number): string {
    const active = this.displayActiveIdx;
    if (active < 0) {
      return '#40FFFFFF';
    }
    return Math.abs(idx - active) >= 3 ? '#24FFFFFF' : '#46FFFFFF';
  }

  private wordColor(word: ParsedLyricWord, idx: number, isActiveLine: boolean): string {
    if (!isActiveLine) {
      return this.inactiveLineColor(idx);
    }
    const pos = this.smoothPosMs;
    if (pos <= word.startMs) {
      return '#5CFFFFFF';
    }
    const span = Math.max(90, word.endMs - word.startMs);
    if (pos >= word.startMs + span) {
      return '#FFFFFF';
    }
    const t = Math.max(0, Math.min(1, (pos - word.startMs) / span));
    const eased = t * t * (3 - 2 * t);
    const alpha = Math.round(92 + (255 - 92) * eased);
    const hex = alpha.toString(16).toUpperCase().padStart(2, '0');
    return `#${hex}FFFFFF`;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.store.lyricsLoading && (!this.store.parsedLyrics || this.store.parsedLyrics.lines.length === 0)) {
        Column({ space: 12 }) {
          LoadingProgress()
            .width(34)
            .height(34)
            .color(ThemeTokens.ACCENT_DARK)
          Text(I18n.t('common.loading'))
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor('#99FFFFFF')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else if (!this.store.parsedLyrics || this.store.parsedLyrics.lines.length === 0) {
        Column({ space: 12 }) {
          SymbolGlyph($r('sys.symbol.quote'))
            .fontSize(36)
            .fontColor(['#55FFFFFF'])
          Text(I18n.t('player.noLyrics'))
            .fontSize(ThemeTokens.FONT_SUBTITLE)
            .fontColor('#99FFFFFF')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else {
        List({ scroller: this.listScroller, space: 22 }) {
          // Top breathing space so first line can center
          ListItem() {
            Row().height(96)
          }

          ForEach(this.store.parsedLyrics.lines, (line: ParsedLyricLine, idx: number) => {
            ListItem() {
              Column({ space: 6 }) {
                if (line.words && line.words.length > 0) {
                  Text() {
                    ForEach(line.words, (w: ParsedLyricWord, wi: number) => {
                      Span(w.text)
                        .fontColor(this.wordColor(w, idx, idx === this.displayActiveIdx))
                        .fontSize(idx === this.displayActiveIdx ? 25 : 19)
                        .fontWeight(idx === this.displayActiveIdx ? FontWeight.Bold : FontWeight.Medium)
                        .fontFamily(this.lyricFontFamily())
                    }, (w: ParsedLyricWord, wi: number) => `w_${idx}_${wi}_${w.startMs}`)
                  }
                  .lineHeight(idx === this.displayActiveIdx ? 36 : 28)
                  .width('100%')
                  .textShadow(idx === this.displayActiveIdx ? {
                    radius: 12,
                    color: '#48FFFFFF',
                    offsetX: 0,
                    offsetY: 1
                  } : {
                    radius: 0,
                    color: '#00000000',
                    offsetX: 0,
                    offsetY: 0
                  })
                } else {
                  Text(line.text)
                    .fontSize(idx === this.displayActiveIdx ? 25 : 19)
                    .fontWeight(idx === this.displayActiveIdx ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(idx === this.displayActiveIdx ? '#FFFFFF' : this.inactiveLineColor(idx))
                    .fontFamily(this.lyricFontFamily())
                    .lineHeight(idx === this.displayActiveIdx ? 36 : 28)
                    .width('100%')
                    .textShadow(idx === this.displayActiveIdx ? {
                      radius: 12,
                      color: '#48FFFFFF',
                      offsetX: 0,
                      offsetY: 1
                    } : {
                      radius: 0,
                      color: '#00000000',
                      offsetX: 0,
                      offsetY: 0
                    })
                    .animation({
                      duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_STANDARD,
                      curve: MotionTokens.smoothCurve(this.store.settings.reduceMotion)
                    })
                }

                if (line.translation && line.translation.length > 0) {
                  Text(line.translation)
                    .fontSize(idx === this.displayActiveIdx ? 15 : 13)
                    .fontColor(idx === this.displayActiveIdx ? '#CCFFFFFF' : this.inactiveTranslationColor(idx))
                    .lineHeight(22)
                    .width('100%')
                    .animation({
                      duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_STANDARD,
                      curve: MotionTokens.smoothCurve(this.store.settings.reduceMotion)
                    })
                }
              }
              .width('100%')
              .padding({ left: 10, right: 14, top: 6, bottom: 6 })
              .alignItems(HorizontalAlign.Start)
              .scale(idx === this.displayActiveIdx ? {
                x: 1.02,
                y: 1.02,
                centerX: '0%',
                centerY: '50%'
              } : {
                x: 1.0,
                y: 1.0,
                centerX: '0%',
                centerY: '50%'
              })
              .animation({
                duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_STANDARD,
                curve: MotionTokens.smoothCurve(this.store.settings.reduceMotion)
              })
              .onClick(() => {
                this.clearResumeScrollTimer();
                this.userScrolling = false;
                this.smoothPosMs = line.atMs;
                this.displayActiveIdx = idx;
                this.lastScrolledIdx = idx;
                this.store.seekTo(line.atMs);
              })
            }
          }, (line: ParsedLyricLine, idx: number) => `lrc_${idx}_${line.atMs}`)

          // Bottom breathing space
          ListItem() {
            Row().height(128)
          }
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .onScrollStart(() => {
          this.pauseAutoScrollBriefly();
        })
      }

      // Floating Liquid-Glass Hot Comment card during quiet >= 8s stretches
      if (this.hotCommentForQuiet() !== null) {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.quote'))
              .fontSize(13)
              .fontColor([ThemeTokens.ACCENT_DARK])
            Text(I18n.t('player.hotComment'))
              .fontSize(ThemeTokens.FONT_MICRO)
              .fontWeight(600)
              .fontColor(ThemeTokens.ACCENT_DARK)
            Blank()
            Text(`— ${this.hotCommentForQuiet()!.author}`)
              .fontSize(ThemeTokens.FONT_MICRO)
              .fontColor('#B8FFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')

          Text(this.hotCommentForQuiet()!.text)
            .fontSize(ThemeTokens.FONT_BODY)
            .fontColor('#F5FFFFFF')
            .lineHeight(21)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .width('92%')
        .padding({ left: 16, right: 16, top: 13, bottom: 13 })
        .margin({ bottom: 14 })
        .borderRadius(ThemeTokens.RADIUS_LG)
        .backgroundColor('#CC1A1820')
        .border({ width: 0.8, color: '#38FFFFFF' })
        .shadow({
          radius: 22,
          color: '#45000000',
          offsetX: 0,
          offsetY: 10
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 16 })))
      }
    }
    .width('100%')
    .height('100%')
  }
}
