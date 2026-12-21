import { Comment, createEmptyCapabilities, SourceCapabilities } from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { CoverArt } from './CoverArt';

/**
 * Reactive comment row reading latest liked/likes state from AppStore so stable
 * ForEach keys never tear down the row or avatar when toggling like.
 */
@ComponentV2
struct CommentRow {
  @Param @Require comment: Comment;
  @Param fallbackIdx: number = 0;
  @Param sourceId: string = '';
  @Param canLike: boolean = false;
  @Param timeText: string = '';
  @Local store: AppStore = AppStore.instance();

  private liveComment(): Comment {
    const list = this.store.trackComments;
    if (this.comment.id.length > 0) {
      for (let i = 0; i < list.length; i++) {
        if (list[i].id === this.comment.id) {
          return list[i];
        }
      }
    } else if (this.fallbackIdx >= 0 && this.fallbackIdx < list.length) {
      return list[this.fallbackIdx];
    }
    return this.comment;
  }

  build() {
    Row({ space: 12 }) {
      CoverArt({
        url: this.liveComment().avatarUrl,
        sourceId: this.sourceId,
        artSize: 36,
        circular: true,
        fallbackSeed: this.liveComment().author,
        fallbackIcon: $r('sys.symbol.person')
      })

      Column({ space: 4 }) {
        Row({ space: 8 }) {
          Text(this.liveComment().author)
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontWeight(600)
            .fontColor('#E6FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          if (this.timeText.length > 0) {
            Text(this.timeText)
              .fontSize(ThemeTokens.FONT_MICRO)
              .fontColor('#77FFFFFF')
          }
        }
        .width('100%')

        Text(this.liveComment().text)
          .fontSize(ThemeTokens.FONT_BODY)
          .fontColor('#F2FFFFFF')
          .lineHeight(20)
          .width('100%')

        Row({ space: 6 }) {
          Blank()
          if (this.canLike) {
            Row({ space: 4 }) {
              SymbolGlyph(this.liveComment().liked ? $r('sys.symbol.heart_fill') : $r('sys.symbol.heart'))
                .fontSize(13)
                .fontColor([this.liveComment().liked ? ThemeTokens.ACCENT_DARK : '#AAFFFFFF'])
              Text(`${this.liveComment().likes}`)
                .fontSize(ThemeTokens.FONT_MICRO)
                .fontWeight(this.liveComment().liked ? 600 : FontWeight.Normal)
                .fontColor(this.liveComment().liked ? ThemeTokens.ACCENT_DARK : '#AAFFFFFF')
            }
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(ThemeTokens.RADIUS_PILL)
            .backgroundColor(this.liveComment().liked ? '#28FF4D6A' : '#18FFFFFF')
            .border({ width: 0.7, color: this.liveComment().liked ? '#58FF4D6A' : '#26FFFFFF' })
            .animation({
              duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_FAST,
              curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
            })
            .onClick(() => {
              this.store.likeComment(this.liveComment());
            })
          } else if (this.liveComment().likes > 0) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.heart_fill'))
                .fontSize(12)
                .fontColor(['#88FFFFFF'])
              Text(`${this.liveComment().likes}`)
                .fontSize(ThemeTokens.FONT_MICRO)
                .fontColor('#88FFFFFF')
            }
          }
        }
        .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding(13)
    .borderRadius(ThemeTokens.RADIUS_MD)
    .backgroundColor('#18FFFFFF')
    .border({ width: 0.7, color: '#26FFFFFF' })
  }
}

/**
 * Paginated track comments view with Liquid-Glass dark-overlay styling,
 * Molly Crimson-Rose accents, loading/empty/retry states, like toggle, load more,
 * and native composer bar.
 */
@ComponentV2
export struct CommentsView {
  @Local draftText: string = '';
  @Local posting: boolean = false;
  @Local loadingMore: boolean = false;
  @Local refreshing: boolean = false;
  @Local loadAttempted: boolean = false;
  @Local loadError: string = '';

  @Local store: AppStore = AppStore.instance();

  private lastTrackKey: string = '';

  private trackCaps(): SourceCapabilities {
    const t = this.store.currentTrack;
    return t ? this.store.capsForSource(t.source) : createEmptyCapabilities();
  }

  aboutToAppear(): void {
    this.lastTrackKey = this.currentTrackKey();
    if (this.store.trackComments.length === 0 && this.trackCaps().comments) {
      this.refreshComments();
    } else if (this.store.trackComments.length > 0) {
      this.loadAttempted = true;
    }
  }

  @Monitor('store.currentTrack')
  onTrackChanged(): void {
    const key = this.currentTrackKey();
    if (key === this.lastTrackKey) {
      return;
    }
    this.lastTrackKey = key;
    this.loadError = '';
    this.loadAttempted = false;
    if (this.trackCaps().comments && this.store.currentTrack) {
      this.refreshComments();
    }
  }

  private currentTrackKey(): string {
    const t = this.store.currentTrack;
    return t ? `${t.source}:${t.id}` : '';
  }

  private refreshComments(): void {
    if (this.refreshing || !this.trackCaps().comments || !this.store.currentTrack) {
      return;
    }
    this.refreshing = true;
    this.loadError = '';
    this.store.loadComments(true).then(() => {
      this.loadAttempted = true;
      this.refreshing = false;
    }).catch((err: Error) => {
      this.loadAttempted = true;
      this.loadError = err && err.message ? err.message : I18n.t('common.retry');
      this.refreshing = false;
    });
  }

  private formatRelativeTime(epochMs: number): string {
    if (!epochMs || epochMs <= 0) {
      return '';
    }
    const diffSec = Math.max(0, Math.floor((Date.now() - epochMs) / 1000));
    if (diffSec < 60) {
      return this.store.language === 'zh-CN' ? '刚刚' : 'Just now';
    }
    const min = Math.floor(diffSec / 60);
    if (min < 60) {
      return this.store.language === 'zh-CN' ? `${min}分钟前` : `${min}m ago`;
    }
    const hr = Math.floor(min / 60);
    if (hr < 24) {
      return this.store.language === 'zh-CN' ? `${hr}小时前` : `${hr}h ago`;
    }
    const d = new Date(epochMs);
    return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}`;
  }

  private submitComment(): void {
    const text = this.draftText.trim();
    if (text.length === 0 || this.posting) {
      return;
    }
    const prevCount = this.store.trackComments.length;
    const prevTotal = this.store.trackCommentsTotal;
    this.posting = true;
    this.store.postComment(text).then(() => {
      if (this.store.trackComments.length > prevCount || this.store.trackCommentsTotal > prevTotal) {
        this.draftText = '';
      }
      this.posting = false;
    }).catch(() => {
      this.posting = false;
    });
  }

  private triggerLoadMore(): void {
    if (this.loadingMore || this.refreshing || !this.store.trackCommentsMore) {
      return;
    }
    this.loadingMore = true;
    this.store.loadComments(false).catch((err: Error) => {
      this.store.showToast(err && err.message ? err.message : I18n.t('common.retry'));
    }).finally(() => {
      this.loadingMore = false;
    });
  }

  build() {
    Column({ space: 10 }) {
      // Header count & refresh pill
      Row() {
        Text(`${I18n.t('player.comments')} (${this.store.trackCommentsTotal})`)
          .fontSize(ThemeTokens.FONT_SUBTITLE)
          .fontWeight(600)
          .fontColor('#FFFFFF')
        Blank()
        Button({ type: ButtonType.Circle }) {
          if (this.refreshing) {
            LoadingProgress()
              .width(15)
              .height(15)
              .color('#FFFFFF')
          } else {
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(15)
              .fontColor(['#E0FFFFFF'])
          }
        }
        .width(34)
        .height(34)
        .backgroundColor(Color.Transparent)
        .backgroundEffect(ThemeTokens.glassDarkOverlay())
        .border({ width: 0.8, color: '#38FFFFFF' })
        .enabled(!this.refreshing)
        .onClick(() => {
          this.refreshComments();
        })
      }
      .width('100%')
      .padding({ left: 4, right: 4 })

      if (this.store.trackComments.length === 0 && this.refreshing) {
        // Initial loading state
        Column({ space: 12 }) {
          LoadingProgress()
            .width(30)
            .height(30)
            .color(ThemeTokens.ACCENT_DARK)
          Text(I18n.t('common.loading'))
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor('#99FFFFFF')
        }
        .layoutWeight(1)
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else if (this.store.trackComments.length === 0) {
        // Empty or error retry state
        Column({ space: 12 }) {
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph(this.loadError.length > 0
              ? $r('sys.symbol.exclamationmark_circle')
              : $r('sys.symbol.ellipsis_message'))
              .fontSize(26)
              .fontColor([this.loadError.length > 0 ? ThemeTokens.ACCENT_DARK : '#99FFFFFF'])
          }
          .width(56)
          .height(56)
          .borderRadius(28)
          .backgroundEffect(ThemeTokens.glassDarkSubtle())
          .border({ width: 0.8, color: '#2EFFFFFF' })

          Text(this.loadError.length > 0
            ? this.loadError
            : (this.store.language === 'zh-CN' ? '暂无评论，快来写下第一条' : 'No comments yet'))
            .fontSize(ThemeTokens.FONT_BODY)
            .fontColor('#AAFFFFFF')
            .textAlign(TextAlign.Center)

          if (this.loadAttempted && this.trackCaps().comments) {
            Button({ type: ButtonType.Capsule }) {
              Row({ space: 5 }) {
                SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                  .fontSize(13)
                  .fontColor(['#FFFFFF'])
                Text(I18n.t('common.retry'))
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#FFFFFF')
              }
              .padding({ left: 14, right: 15, top: 7, bottom: 7 })
            }
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassDarkOverlay())
            .border({ width: 0.8, color: '#38FFFFFF' })
            .onClick(() => {
              this.refreshComments();
            })
          }
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 20, right: 20 })
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else {
        List({ space: 10 }) {
          ForEach(this.store.trackComments, (c: Comment, idx: number) => {
            ListItem() {
              CommentRow({
                comment: c,
                fallbackIdx: idx,
                sourceId: this.store.currentTrack?.source ?? '',
                canLike: this.trackCaps().likeComment,
                timeText: c.time > 0 ? this.formatRelativeTime(c.time) : ''
              })
            }
          }, (c: Comment, idx: number) => (c.id && c.id.length > 0 ? `cmt_${c.id}` : `cmt_idx_${idx}`))

          if (this.store.trackCommentsMore) {
            ListItem() {
              Row({ space: 8 }) {
                if (this.loadingMore) {
                  LoadingProgress()
                    .width(22)
                    .height(22)
                    .color(ThemeTokens.ACCENT_DARK)
                  Text(I18n.t('common.loading'))
                    .fontSize(ThemeTokens.FONT_CAPTION)
                    .fontColor('#AAFFFFFF')
                } else {
                  Button({ type: ButtonType.Capsule }) {
                    Text(I18n.t('search.loadMore'))
                      .fontSize(ThemeTokens.FONT_CAPTION)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#FFFFFF')
                      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
                  }
                  .backgroundColor(Color.Transparent)
                  .backgroundEffect(ThemeTokens.glassDarkOverlay())
                  .border({ width: 0.8, color: '#38FFFFFF' })
                  .onClick(() => {
                    this.triggerLoadMore();
                  })
                }
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .padding({ top: 8, bottom: 16 })
            }
          } else {
            ListItem() {
              Text(this.store.language === 'zh-CN' ? '已展示全部评论' : 'All comments loaded')
                .fontSize(ThemeTokens.FONT_MICRO)
                .fontColor('#58FFFFFF')
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 4, bottom: 12 })
            }
          }
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .onReachEnd(() => {
          this.triggerLoadMore();
        })
      }

      // Liquid-Glass comment composer bar
      if (this.trackCaps().postComment) {
        Row({ space: 8 }) {
          Row() {
            TextInput({ text: this.draftText, placeholder: I18n.t('player.postComment') })
              .width('100%')
              .height(40)
              .fontSize(ThemeTokens.FONT_BODY)
              .fontColor('#FFFFFF')
              .placeholderColor('#88FFFFFF')
              .caretColor(ThemeTokens.ACCENT_DARK)
              .backgroundColor(Color.Transparent)
              .enterKeyType(EnterKeyType.Send)
              .enabled(!this.posting)
              .padding({ left: 14, right: 14 })
              .onChange((val: string) => {
                this.draftText = val;
              })
              .onSubmit(() => {
                this.submitComment();
              })
          }
          .layoutWeight(1)
          .height(42)
          .borderRadius(ThemeTokens.RADIUS_PILL)
          .backgroundEffect(ThemeTokens.glassDarkOverlay())
          .border({ width: 0.8, color: '#38FFFFFF' })

          Button({ type: ButtonType.Capsule }) {
            Row({ space: 5 }) {
              if (this.posting) {
                LoadingProgress()
                  .width(15)
                  .height(15)
                  .color('#FFFFFF')
              }
              Text(I18n.t('player.send'))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontWeight(600)
                .fontColor(this.draftText.trim().length > 0 || this.posting ? '#FFFFFF' : '#80FFFFFF')
            }
            .padding({ left: 16, right: 16, top: 9, bottom: 9 })
          }
          .backgroundColor(this.draftText.trim().length > 0 || this.posting ? ThemeTokens.ACCENT_DARK : '#1EFFFFFF')
          .border({
            width: 0.8,
            color: this.draftText.trim().length > 0 || this.posting ? '#66FFFFFF' : '#2EFFFFFF'
          })
          .shadow({
            radius: this.draftText.trim().length > 0 ? 14 : 0,
            color: '#48FF4D6A',
            offsetX: 0,
            offsetY: 4
          })
          .animation({
            duration: this.store.settings.reduceMotion ? 0 : MotionTokens.DURATION_FAST,
            curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
          })
          .enabled(this.draftText.trim().length > 0 && !this.posting)
          .onClick(() => {
            this.submitComment();
          })
        }
        .width('100%')
        .padding({ top: 6, bottom: 4 })
      }
    }
    .width('100%')
    .height('100%')
  }
}
