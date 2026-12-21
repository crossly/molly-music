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
import { PlayingBarsIndicator } from './TrackRow';

interface QueueRowEntry {
  orderIdx: number;
  qIdx: number;
  track: Track;
}

@ComponentV2
struct QueueTrackRow {
  @Param @Require track: Track;
  @Param orderIdx: number = 0;
  @Param isCurrent: boolean = false;
  @Param isPast: boolean = false;
  @Param isPlaying: boolean = false;
  @Param reduceMotion: boolean = false;
  @Event onSelect: () => void = () => {};
  @Event onRemove: () => void = () => {};

  build() {
    Row({ space: 10 }) {
      // Left track-selection zone (strictly isolated from remove button)
      Row({ space: 10 }) {
        Stack({ alignContent: Alignment.Center }) {
          CoverArt({
            url: this.track.album?.imageUrl,
            artSize: 44,
            radius: ThemeTokens.RADIUS_XS,
            fallbackSeed: this.track.id
          })
          if (this.isCurrent) {
            Stack({ alignContent: Alignment.Center }) {
              PlayingBarsIndicator({ active: this.isPlaying, tint: ThemeTokens.ACCENT_DARK })
            }
            .width(44)
            .height(44)
            .borderRadius(ThemeTokens.RADIUS_XS)
            .backgroundColor('#800A090C')
          }
        }

        Column({ space: 2 }) {
          Text(this.track.name)
            .fontSize(ThemeTokens.FONT_BODY)
            .fontWeight(this.isCurrent ? 600 : FontWeight.Medium)
            .fontColor(this.isCurrent ? ThemeTokens.ACCENT_DARK : '#FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          Text(artistsDisplay(this.track.artists) || this.track.album?.name || '')
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor('#99FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.track.duration > 0) {
          Text(formatDurationMs(this.track.duration))
            .fontSize(ThemeTokens.FONT_MICRO)
            .fontColor('#80FFFFFF')
        }
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.onSelect();
      })

      // Visually distinct, isolated remove-from-queue pill
      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(12)
          .fontColor(['#CCFFFFFF'])
      }
      .width(32)
      .height(32)
      .backgroundColor('#1EFFFFFF')
      .border({ width: 0.7, color: '#2EFFFFFF' })
      .onClick(() => {
        this.onRemove();
      })
    }
    .width('100%')
    .padding({ left: 9, right: 8, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
    .borderRadius(ThemeTokens.RADIUS_MD)
    .backgroundColor(this.isCurrent ? '#28FF4D6A' : '#12FFFFFF')
    .border({
      width: 0.8,
      color: this.isCurrent ? '#66FF4D6A' : '#1CFFFFFF'
    })
    .opacity(this.isPast ? 0.55 : 1)
    .animation({
      duration: this.reduceMotion ? 0 : MotionTokens.DURATION_FAST,
      curve: MotionTokens.snappyCurve(this.reduceMotion)
    })
  }
}

/**
 * Interactive Up Next queue list inside Now Playing with Liquid-Glass controls,
 * isolated jump/remove tap targets, two-tap clear confirmation, and Molly Crimson-Rose accents.
 */
@ComponentV2
export struct QueueSheet {
  @Local store: AppStore = AppStore.instance();
  @Local confirmClear: boolean = false;

  private listScroller: Scroller = new Scroller();
  private confirmClearTimer: number = -1;
  private initScrollTimer: number = -1;

  aboutToAppear(): void {
    const activeIdx = this.store.queueAt;
    if (activeIdx > 1 && activeIdx < this.store.queueOrder.length) {
      this.initScrollTimer = setTimeout(() => {
        this.initScrollTimer = -1;
        try {
          this.listScroller.scrollToIndex(Math.max(0, activeIdx - 1), false, ScrollAlign.START);
        } catch (_e) {
          // Ignore if list not yet laid out
        }
      }, 48);
    }
  }

  aboutToDisappear(): void {
    if (this.initScrollTimer !== -1) {
      clearTimeout(this.initScrollTimer);
      this.initScrollTimer = -1;
    }
    this.resetClearConfirm();
  }

  private resetClearConfirm(): void {
    if (this.confirmClearTimer !== -1) {
      clearTimeout(this.confirmClearTimer);
      this.confirmClearTimer = -1;
    }
    this.confirmClear = false;
  }

  private handleClearUpcomingClick(): void {
    if (!this.confirmClear) {
      this.confirmClear = true;
      if (this.confirmClearTimer !== -1) {
        clearTimeout(this.confirmClearTimer);
      }
      this.confirmClearTimer = setTimeout(() => {
        this.confirmClear = false;
        this.confirmClearTimer = -1;
      }, 3500);
      return;
    }
    this.resetClearConfirm();
    this.store.clearUpcoming();
  }

  private queueEntries(): QueueRowEntry[] {
    const entries: QueueRowEntry[] = [];
    const order = this.store.queueOrder;
    const queue = this.store.queue;
    for (let i = 0; i < order.length; i++) {
      const qIdx = order[i];
      if (qIdx >= 0 && qIdx < queue.length) {
        entries.push({
          orderIdx: i,
          qIdx: qIdx,
          track: queue[qIdx]
        });
      }
    }
    return entries;
  }

  private repeatIcon(): Resource {
    if (this.store.repeat === RepeatMode.One) {
      return $r('sys.symbol.repeat_1');
    }
    return $r('sys.symbol.repeat');
  }

  build() {
    Column({ space: 12 }) {
      // Queue controls header
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(`${I18n.t('player.upNext')} · ${this.store.queueOrder.length}`)
            .fontSize(ThemeTokens.FONT_SUBTITLE)
            .fontWeight(600)
            .fontColor('#FFFFFF')

          if (this.store.radioName.length > 0) {
            Row({ space: 5 }) {
              SymbolGlyph($r('sys.symbol.dot_radiowaves_left_and_right'))
                .fontSize(12)
                .fontColor([ThemeTokens.ACCENT_DARK])
              Text(this.store.radioName)
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontColor(ThemeTokens.ACCENT_DARK)
            }
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        // Shuffle pill
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.shuffle'))
            .fontSize(15)
            .fontColor([this.store.shuffle ? '#FFFFFF' : '#E0FFFFFF'])
        }
        .width(34)
        .height(34)
        .backgroundColor(this.store.shuffle ? ThemeTokens.ACCENT_DARK : '#24FFFFFF')
        .border({ width: 0.8, color: this.store.shuffle ? '#66FFFFFF' : '#38FFFFFF' })
        .shadow({
          radius: this.store.shuffle ? 12 : 0,
          color: '#48FF4D6A',
          offsetX: 0,
          offsetY: 3
        })
        .animation({
          duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_FAST,
          curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
        })
        .onClick(() => this.store.toggleShuffle())

        // Repeat pill
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph(this.repeatIcon())
            .fontSize(15)
            .fontColor([this.store.repeat !== RepeatMode.Off ? '#FFFFFF' : '#E0FFFFFF'])
        }
        .width(34)
        .height(34)
        .backgroundColor(this.store.repeat !== RepeatMode.Off ? ThemeTokens.ACCENT_DARK : '#24FFFFFF')
        .border({ width: 0.8, color: this.store.repeat !== RepeatMode.Off ? '#66FFFFFF' : '#38FFFFFF' })
        .shadow({
          radius: this.store.repeat !== RepeatMode.Off ? 12 : 0,
          color: '#48FF4D6A',
          offsetX: 0,
          offsetY: 3
        })
        .animation({
          duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_FAST,
          curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
        })
        .onClick(() => this.store.cycleRepeat())

        // Clear upcoming (two-tap safe confirmation to prevent accidental queue loss)
        if (this.store.queueOrder.length > this.store.queueAt + 1) {
          Button({ type: ButtonType.Capsule }) {
            Text(this.confirmClear
              ? `${I18n.t('common.confirm')}${this.store.language === 'zh-CN' ? '清空' : ' Clear'}`
              : I18n.t('player.clearUpcoming'))
              .fontSize(ThemeTokens.FONT_MICRO)
              .fontWeight(this.confirmClear ? 600 : FontWeight.Medium)
              .fontColor('#FFFFFF')
              .padding({ left: 11, right: 11, top: 6, bottom: 6 })
          }
          .backgroundColor(this.confirmClear ? ThemeTokens.ACCENT_DARK : '#24FFFFFF')
          .border({ width: 0.8, color: this.confirmClear ? '#88FFFFFF' : '#38FFFFFF' })
          .animation({
            duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_FAST,
            curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
          })
          .onClick(() => this.handleClearUpcomingClick())
        }
      }
      .width('100%')

      if (this.store.queueOrder.length === 0) {
        Column({ space: 10 }) {
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.music_note_list'))
              .fontSize(26)
              .fontColor(['#99FFFFFF'])
          }
          .width(56)
          .height(56)
          .borderRadius(28)
          .backgroundEffect(ThemeTokens.glassDarkSubtle())
          .border({ width: 0.8, color: '#2EFFFFFF' })

          Text(I18n.t('player.notPlaying'))
            .fontSize(ThemeTokens.FONT_SUBTITLE)
            .fontWeight(600)
            .fontColor('#D8FFFFFF')

          Text(this.store.language === 'zh-CN'
            ? '点选任意歌曲即可加入待播清单'
            : 'Play any song to build your Up Next queue')
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor('#7AFFFFFF')
        }
        .layoutWeight(1)
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else {
        List({ space: ThemeTokens.SPACE_SM, scroller: this.listScroller }) {
          ForEach(this.queueEntries(), (entry: QueueRowEntry) => {
            ListItem() {
              QueueTrackRow({
                track: entry.track,
                orderIdx: entry.orderIdx,
                isCurrent: entry.orderIdx === this.store.queueAt,
                isPast: entry.orderIdx < this.store.queueAt,
                isPlaying: this.store.isPlaying,
                reduceMotion: this.store.settings.reduceMotion,
                onSelect: () => {
                  this.resetClearConfirm();
                  this.store.jumpToQueue(entry.orderIdx);
                },
                onRemove: () => {
                  this.resetClearConfirm();
                  this.store.removeFromQueue(entry.orderIdx);
                }
              })
            }
          }, (entry: QueueRowEntry) => `q_${entry.orderIdx}_${entry.qIdx}_${entry.track.id}`)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
  }
}
