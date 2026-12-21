import {
  artistsDisplay,
  formatDurationMs,
  Playlist,
  SourceCapabilities,
  Track
} from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { I18n } from '../common/I18n';
import { AppLifecycleState } from '../common/AppLifecycleState';
import { AppStore } from '../store/AppStore';
import { CoverArt } from './CoverArt';

/**
 * Animated 3-bar Crimson-Rose audio level indicator shown on the currently playing track row.
 */
@ComponentV2
export struct PlayingBarsIndicator {
  @Param active: boolean = false;
  @Param tint: ResourceColor = $r('app.color.accent_jasmine');
  @Local phase: number = 0;
  @Local store: AppStore = AppStore.instance();
  @Local lifecycle: AppLifecycleState = AppLifecycleState.connect();

  private timerId: number = -1;
  private mounted: boolean = false;

  aboutToAppear(): void {
    this.mounted = true;
    this.syncTimer();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.stopTimer();
  }

  @Monitor('active', 'store.settings', 'lifecycle.inBackground')
  onActiveChange(): void {
    this.syncTimer();
  }

  private syncTimer(): void {
    this.stopTimer();
    if (this.mounted && this.active && !this.store.settings.reduceMotion && !this.lifecycle.inBackground) {
      this.timerId = setInterval(() => {
        if (!this.mounted || !this.active || this.lifecycle.inBackground) {
          this.stopTimer();
          return;
        }
        this.phase = (this.phase + 1) % 4;
      }, 260);
    }
  }

  private stopTimer(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private barHeight(barIdx: number): number {
    if (!this.active) {
      return 4;
    }
    if (this.store.settings.reduceMotion) {
      return barIdx === 1 ? 12 : 8;
    }
    const table: number[][] = [
      [13, 7, 10],
      [6, 14, 8],
      [11, 9, 14],
      [8, 12, 6]
    ];
    return table[this.phase][barIdx];
  }

  build() {
    Row({ space: 2 }) {
      Column()
        .width(2.5)
        .height(this.barHeight(0))
        .borderRadius(2)
        .backgroundColor(this.tint)
        .animation({ duration: 220, curve: Curve.EaseInOut })
      Column()
        .width(2.5)
        .height(this.barHeight(1))
        .borderRadius(2)
        .backgroundColor(this.tint)
        .animation({ duration: 220, curve: Curve.EaseInOut })
      Column()
        .width(2.5)
        .height(this.barHeight(2))
        .borderRadius(2)
        .backgroundColor(this.tint)
        .animation({ duration: 220, curve: Curve.EaseInOut })
    }
    .height(16)
    .alignItems(VerticalAlign.Bottom)
    .justifyContent(FlexAlign.Center)
  }
}

/**
 * Polished native Track Row with playing highlight, heart button (song vs episode capability aware),
 * tactile spring press, and contextual action menu.
 */
@ComponentV2
export struct TrackRow {
  @Param @Require track: Track;
  @Param trackNumber: number = 0; // >0 hides cover and displays album track index
  @Param showCover: boolean = true;
  @Param showAlbum: boolean = true;
  @Param showRemove: boolean = false;
  @Event onTap: () => void = () => {};
  @Event onRemove: () => void = () => {};

  @Local pressed: boolean = false;
  @Local showPlaylistMenu: boolean = false;

  private store: AppStore = AppStore.instance();

  private isCurrent(): boolean {
    const cur = this.store.currentTrack;
    return cur !== null && cur.id === this.track.id && cur.source === this.track.source;
  }

  private trackCaps(): SourceCapabilities {
    return this.store.capsForSource(this.track.source);
  }

  private canLike(): boolean {
    const caps = this.trackCaps();
    if (this.track.showId && this.track.showId.length > 0) {
      return caps.likeEpisode;
    }
    return caps.like;
  }

  private confirmRemoveLocalTrack(): void {
    const isZh = this.store.language === 'zh-CN';
    const title = isZh ? '从本地库移除' : 'Remove from Local Library';
    const message = isZh
      ? `确认从本地音乐库移除「${this.track.name}」？此操作不会删除设备上的原始音频文件。`
      : `Remove "${this.track.name}" from your local library? The original file on your device will not be deleted.`;
    try {
      this.getUIContext().showAlertDialog({
        title: title,
        message: message,
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: I18n.t('common.cancel'),
          action: () => {}
        },
        secondaryButton: {
          value: I18n.t('common.confirm'),
          fontColor: ThemeTokens.accentColor(this.store.isDark),
          action: () => {
            this.store.removeLocalTrack(this.track.id);
          }
        }
      });
    } catch (_e) {
      this.store.removeLocalTrack(this.track.id);
    }
  }

  private subtitleText(): string {
    const parts: string[] = [];
    const artistStr = artistsDisplay(this.track.artists);
    if (artistStr.length > 0) {
      parts.push(artistStr);
    }
    if (this.showAlbum && this.track.album && this.track.album.name.length > 0) {
      parts.push(this.track.album.name);
    }
    if (parts.length === 0 && this.track.published && this.track.published.length > 0) {
      parts.push(this.track.published);
    }
    return parts.join(' · ');
  }

  private addTrackToPlaylist(pl: Playlist): void {
    const src = this.store.getActiveSource();
    if (!src) {
      return;
    }
    src.addToPlaylist(pl.id, [this.track.id]).then(() => {
      this.store.showToast(`${I18n.t('player.addToPlaylist')}: ${pl.name}`);
      this.store.refreshPlaylists();
    }).catch((err: Error) => {
      this.store.showToast(err.message);
    });
  }

  @Builder
  PlaylistSubMenuBuilder() {
    Menu() {
      ForEach(this.store.myPlaylists, (pl: Playlist) => {
        MenuItem({ content: pl.name })
          .onClick(() => {
            this.addTrackToPlaylist(pl);
          })
      }, (pl: Playlist) => `add_pl_${pl.id}`)
    }
  }

  @Builder
  TrackMenuBuilder() {
    Menu() {
      MenuItem({ content: I18n.t('player.playNext') })
        .onClick(() => {
          this.store.playNextInQueue(this.track);
        })
      MenuItem({ content: I18n.t('player.addToQueue') })
        .onClick(() => {
          this.store.enqueueTrack(this.track);
        })
      if (this.trackCaps().addToPlaylist && this.track.source === this.store.activeSourceId && this.store.myPlaylists.length > 0) {
        MenuItem({
          content: I18n.t('player.addToPlaylist'),
          builder: (): void => {
            this.PlaylistSubMenuBuilder();
          }
        })
      }
      if (this.trackCaps().artist && this.track.artists.length > 0 && this.track.artists[0].id.length > 0) {
        MenuItem({ content: I18n.t('player.goToArtist') })
          .onClick(() => {
            const firstArtist = this.track.artists[0];
            this.store.pushDetail({
              kind: 'artist',
              id: firstArtist.id,
              title: firstArtist.name
            });
          })
      }
      if (this.trackCaps().album && this.track.album && this.track.album.id.length > 0) {
        MenuItem({ content: I18n.t('player.goToAlbum') })
          .onClick(() => {
            this.store.pushDetail({
              kind: 'album',
              id: this.track.album.id,
              title: this.track.album.name
            });
          })
      }
      if (this.showRemove) {
        MenuItem({ content: I18n.t('player.remove') })
          .contentFontColor($r('app.color.accent_rose'))
          .onClick(() => {
            this.onRemove();
          })
      }
      if (this.track.source === 'local') {
        MenuItem({ content: this.store.language === 'zh-CN' ? '从本地库移除' : 'Remove from Local Library' })
          .contentFontColor($r('app.color.accent_rose'))
          .onClick(() => {
            this.confirmRemoveLocalTrack();
          })
      }
    }
  }

  build() {
    Row({ space: 12 }) {
      if (this.trackNumber > 0) {
        Stack({ alignContent: Alignment.Center }) {
          if (this.isCurrent()) {
            PlayingBarsIndicator({ active: this.store.isPlaying })
          } else {
            Text(`${this.trackNumber}`)
              .fontSize(ThemeTokens.FONT_BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_tertiary'))
          }
        }
        .width(28)
        .height(28)
      } else if (this.showCover) {
        Stack({ alignContent: Alignment.Center }) {
          CoverArt({
            url: this.track.album?.imageUrl,
            sourceId: this.track.source,
            artSize: 48,
            radius: ThemeTokens.RADIUS_SM,
            fallbackSeed: this.track.id + this.track.name
          })
          if (this.isCurrent()) {
            Stack({ alignContent: Alignment.Center }) {
              PlayingBarsIndicator({ active: this.store.isPlaying, tint: $r('app.color.accent_jasmine') })
            }
            .width(48)
            .height(48)
            .borderRadius(ThemeTokens.RADIUS_SM)
            .backgroundColor('#8C12080C')
            .border({ width: 0.8, color: '#38FFFFFF' })
          }
        }
      }

      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(this.track.name)
            .fontSize(ThemeTokens.FONT_SUBTITLE)
            .fontWeight(this.isCurrent() ? 600 : FontWeight.Medium)
            .fontColor(this.isCurrent() ? $r('app.color.accent_jasmine') : $r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')

        if (this.subtitleText().length > 0) {
          Text(this.subtitleText())
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (this.track.duration > 0) {
        Text(formatDurationMs(this.track.duration))
          .fontSize(ThemeTokens.FONT_CAPTION)
          .fontColor($r('app.color.text_tertiary'))
      }

      if (this.canLike()) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph(this.store.isTrackLiked(this.track)
            ? $r('sys.symbol.heart_fill')
            : $r('sys.symbol.heart'))
            .fontSize(17)
            .fontColor([this.store.isTrackLiked(this.track)
              ? $r('app.color.accent_rose')
              : $r('app.color.text_tertiary')])
        }
        .width(34)
        .height(34)
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.store.toggleLike(this.track);
        })
      }

      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
          .fontSize(17)
          .fontColor([$r('app.color.text_tertiary')])
      }
      .width(32)
      .height(32)
      .backgroundColor(Color.Transparent)
      .bindMenu(this.TrackMenuBuilder)
    }
    .width('100%')
    .padding({ left: 10, right: 6, top: 9, bottom: 9 })
    .borderRadius(ThemeTokens.RADIUS_MD)
    .backgroundColor(this.isCurrent() ? $r('app.color.accent_jasmine_soft') : Color.Transparent)
    .border({
      width: this.isCurrent() ? 0.8 : 0,
      color: this.isCurrent() ? $r('app.color.glass_tint_active') : Color.Transparent
    })
    .opacity(this.track.unavailable ? 0.45 : 1)
    .scale({ x: this.pressed ? 0.98 : 1, y: this.pressed ? 0.98 : 1 })
    .animation({
      duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_MICRO,
      curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
    })
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.pressed = true;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => {
      if (!this.track.unavailable) {
        this.onTap();
      }
    })
  }
}
