import {
  Album,
  AlbumPage,
  Artist,
  ArtistPage,
  artistsDisplay,
  Browse,
  BrowseLink,
  Playlist,
  Section,
  Show,
  ShowPage,
  Station,
  Track
} from '../model/MusicModels';
import { DetailRoute } from '../store/AppStoreContract';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { BreakpointSystem } from '../common/BreakpointSystem';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { CoverArt } from '../components/CoverArt';
import { TrackRow } from '../components/TrackRow';
import {
  AlbumCard,
  ArtistAvatarCard,
  PlaylistCard,
  ShowCard,
  StationCard
} from '../components/MediaCards';
import { WindowInsets } from '../components/WindowInsets';

/**
 * Unified native detail page container for all DetailRoute kinds:
 * playlist | album | artist | show | browse | section | liked | savedAlbums | stations | shows
 */
@ComponentV2
export struct DetailPages {
  @Param @Require route: DetailRoute;
  @Param isWide: boolean = false;
  @Param bottomInset: number = 140;

  @Local loading: boolean = false;
  @Local loadingMore: boolean = false;
  @Local errorText: string = '';

  @Local playlistData: Playlist | null = null;
  @Local albumData: AlbumPage | null = null;
  @Local artistData: ArtistPage | null = null;
  @Local artistTab: 'songs' | 'albums' = 'songs';
  @Local showData: ShowPage | null = null;
  @Local browseData: Browse | null = null;
  @Local trackList: Track[] = [];
  @Local albumList: Album[] = [];
  @Local stationList: Station[] = [];
  @Local showList: Show[] = [];
  @Local hasMore: boolean = false;

  // Playlist rename/delete modals & overflow popover
  @Local overflowMenuOpen: boolean = false;
  @Local showRenameModal: boolean = false;
  @Local renameDraft: string = '';
  @Local showDeleteConfirm: boolean = false;
  @Local actionBusy: boolean = false;

  private loadSerial: number = 0;
  private store: AppStore = AppStore.instance();
  private insets: WindowInsets = WindowInsets.connect();

  aboutToAppear(): void {
    this.loadRoute(true);
  }

  aboutToDisappear(): void {
    this.overflowMenuOpen = false;
  }

  private animateUI(fn: () => void): void {
    try {
      this.getUIContext().animateTo({
        duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_FAST,
        curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion),
        expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
      }, fn);
    } catch (_e) {
      fn();
    }
  }

  private toggleOverflowMenu(): void {
    this.animateUI(() => {
      this.overflowMenuOpen = !this.overflowMenuOpen;
    });
  }

  private closeOverflowMenu(): void {
    if (!this.overflowMenuOpen) {
      return;
    }
    this.animateUI(() => {
      this.overflowMenuOpen = false;
    });
  }

  @Monitor('route')
  onRouteChanged(): void {
    this.loadRoute(true);
  }

  private resetData(): void {
    this.playlistData = null;
    this.albumData = null;
    this.artistData = null;
    this.showData = null;
    this.browseData = null;
    this.trackList = [];
    this.albumList = [];
    this.stationList = [];
    this.showList = [];
    this.hasMore = false;
    this.errorText = '';
    this.artistTab = 'songs';
    this.overflowMenuOpen = false;
  }

  private checkTracksLiked(tracks: Track[]): void {
    if (tracks.length === 0) {
      return;
    }
    const ids: string[] = [];
    for (let i = 0; i < tracks.length; i++) {
      ids.push(tracks[i].id);
    }
    this.store.checkLiked(ids);
  }

  private loadRoute(reset: boolean): void {
    const r = this.route;
    if (r.kind === 'none') {
      return;
    }
    if (r.kind === 'section') {
      this.resetData();
      this.trackList = r.tracks ?? [];
      this.checkTracksLiked(this.trackList);
      return;
    }

    const src = this.store.getActiveSource();
    if (!src) {
      this.errorText = I18n.t('home.emptyTitle');
      return;
    }

    const mySerial = ++this.loadSerial;
    if (reset) {
      this.resetData();
      this.loading = true;
    } else {
      this.loadingMore = true;
    }

    if (r.kind === 'playlist') {
      src.playlist(r.id).then((pl: Playlist) => {
        if (mySerial !== this.loadSerial) {
          return;
        }
        this.playlistData = pl;
        this.trackList = pl.tracks ?? [];
        this.loading = false;
        this.checkTracksLiked(this.trackList);
      }).catch((e: Error) => {
        if (mySerial === this.loadSerial) {
          this.errorText = e.message;
          this.loading = false;
        }
      });
    } else if (r.kind === 'album') {
      src.album(r.id).then((page: AlbumPage) => {
        if (mySerial !== this.loadSerial) {
          return;
        }
        this.albumData = page;
        this.trackList = page.tracks;
        this.loading = false;
        this.checkTracksLiked(this.trackList);
      }).catch((e: Error) => {
        if (mySerial === this.loadSerial) {
          this.errorText = e.message;
          this.loading = false;
        }
      });
    } else if (r.kind === 'artist') {
      src.artist(r.id).then((page: ArtistPage) => {
        if (mySerial !== this.loadSerial) {
          return;
        }
        this.artistData = page;
        this.trackList = page.tracks;
        this.albumList = page.albums;
        this.loading = false;
        this.checkTracksLiked(this.trackList);
      }).catch((e: Error) => {
        if (mySerial === this.loadSerial) {
          this.errorText = e.message;
          this.loading = false;
        }
      });
    } else if (r.kind === 'show') {
      const offset = reset ? 0 : this.trackList.length;
      src.show(r.id, offset).then((page: ShowPage) => {
        if (mySerial !== this.loadSerial) {
          return;
        }
        this.showData = page;
        this.trackList = reset ? page.episodes : this.trackList.concat(page.episodes);
        this.hasMore = page.more;
        this.loading = false;
        this.loadingMore = false;
        this.checkTracksLiked(page.episodes);
      }).catch((e: Error) => {
        if (mySerial === this.loadSerial) {
          if (reset) {
            this.errorText = e.message;
          } else {
            this.store.showToast(e.message);
          }
          this.loading = false;
          this.loadingMore = false;
        }
      });
    } else if (r.kind === 'browse') {
      src.browse(r.id).then((br: Browse) => {
        if (mySerial !== this.loadSerial) {
          return;
        }
        this.browseData = br;
        this.loading = false;
      }).catch((e: Error) => {
        if (mySerial === this.loadSerial) {
          this.errorText = e.message;
          this.loading = false;
        }
      });
    } else if (r.kind === 'liked') {
      const offset = reset ? 0 : this.trackList.length;
      src.liked(offset).then((page) => {
        if (mySerial !== this.loadSerial) {
          return;
        }
        this.trackList = reset ? page.tracks : this.trackList.concat(page.tracks);
        this.hasMore = page.more;
        this.loading = false;
        this.loadingMore = false;
        this.checkTracksLiked(page.tracks);
      }).catch((e: Error) => {
        if (mySerial === this.loadSerial) {
          if (reset) {
            this.errorText = e.message;
          } else {
            this.store.showToast(e.message);
          }
          this.loading = false;
          this.loadingMore = false;
        }
      });
    } else if (r.kind === 'savedAlbums') {
      const offset = reset ? 0 : this.albumList.length;
      src.savedAlbums(offset).then((page) => {
        if (mySerial !== this.loadSerial) {
          return;
        }
        this.albumList = reset ? page.albums : this.albumList.concat(page.albums);
        this.hasMore = page.more;
        this.loading = false;
        this.loadingMore = false;
      }).catch((e: Error) => {
        if (mySerial === this.loadSerial) {
          if (reset) {
            this.errorText = e.message;
          } else {
            this.store.showToast(e.message);
          }
          this.loading = false;
          this.loadingMore = false;
        }
      });
    } else if (r.kind === 'stations') {
      src.stations().then((list: Station[]) => {
        if (mySerial !== this.loadSerial) {
          return;
        }
        this.stationList = list;
        this.loading = false;
      }).catch((e: Error) => {
        if (mySerial === this.loadSerial) {
          this.errorText = e.message;
          this.loading = false;
        }
      });
    } else if (r.kind === 'shows') {
      src.shows().then((list: Show[]) => {
        if (mySerial !== this.loadSerial) {
          return;
        }
        this.showList = list;
        this.loading = false;
      }).catch((e: Error) => {
        if (mySerial === this.loadSerial) {
          this.errorText = e.message;
          this.loading = false;
        }
      });
    }
  }

  private gridTemplate(): string {
    const cols = BreakpointSystem.gridColumnsForWidth(this.insets.contentWidthVp());
    const parts: string[] = [];
    for (let i = 0; i < cols; i++) {
      parts.push('1fr');
    }
    return parts.join(' ');
  }

  private cardWidthForGrid(): number {
    const contentW = this.insets.contentWidthVp();
    const cols = BreakpointSystem.gridColumnsForWidth(contentW);
    const pad = this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE * 2 : ThemeTokens.PAGE_PADDING_H * 2;
    const avail = contentW - pad;
    return Math.max(118, Math.floor((avail - (cols - 1) * 14) / cols));
  }

  private toggleSavePlaylist(): void {
    const pl = this.playlistData;
    const src = this.store.getActiveSource();
    if (!pl || !src || this.actionBusy) {
      return;
    }
    this.actionBusy = true;
    const next = !(pl.saved === true);
    src.savePlaylist(pl.id, next).then(() => {
      this.actionBusy = false;
      pl.saved = next;
      this.playlistData = {
        id: pl.id,
        name: pl.name,
        imageUrl: pl.imageUrl,
        description: pl.description,
        owner: pl.owner,
        trackCount: pl.trackCount,
        mine: pl.mine,
        saved: next,
        fixed: pl.fixed,
        tracks: pl.tracks
      };
      this.store.refreshPlaylists();
      this.store.showToast(next ? I18n.t('playlist.saved') : I18n.t('common.done'));
    }).catch((e: Error) => {
      this.actionBusy = false;
      this.store.showToast(e.message);
    });
  }

  private toggleSaveAlbum(): void {
    const page = this.albumData;
    const src = this.store.getActiveSource();
    if (!page || !src || this.actionBusy) {
      return;
    }
    this.actionBusy = true;
    const next = !(page.album.saved === true);
    src.saveAlbum(page.album.id, next).then(() => {
      this.actionBusy = false;
      this.albumData = {
        album: {
          id: page.album.id,
          name: page.album.name,
          imageUrl: page.album.imageUrl,
          artists: page.album.artists,
          released: page.album.released,
          saved: next
        },
        tracks: page.tracks
      };
      this.store.showToast(next ? I18n.t('playlist.saved') : I18n.t('common.done'));
    }).catch((e: Error) => {
      this.actionBusy = false;
      this.store.showToast(e.message);
    });
  }

  private toggleFollowArtist(): void {
    const page = this.artistData;
    const src = this.store.getActiveSource();
    if (!page || !src || this.actionBusy) {
      return;
    }
    this.actionBusy = true;
    const next = !(page.artist.following === true);
    src.followArtist(page.artist.id, next).then(() => {
      this.actionBusy = false;
      this.artistData = {
        artist: {
          id: page.artist.id,
          name: page.artist.name,
          imageUrl: page.artist.imageUrl,
          following: next
        },
        tracks: page.tracks,
        albums: page.albums
      };
      this.store.showToast(next ? I18n.t('artist.following') : I18n.t('common.done'));
    }).catch((e: Error) => {
      this.actionBusy = false;
      this.store.showToast(e.message);
    });
  }

  private toggleSubscribeShow(): void {
    const page = this.showData;
    const src = this.store.getActiveSource();
    if (!page || !src || this.actionBusy) {
      return;
    }
    this.actionBusy = true;
    const next = !(page.show.subscribed === true);
    src.subscribeShow(page.show.id, next).then(() => {
      this.actionBusy = false;
      this.showData = {
        show: {
          id: page.show.id,
          name: page.show.name,
          imageUrl: page.show.imageUrl,
          description: page.show.description,
          publisher: page.show.publisher,
          publisherPage: page.show.publisherPage,
          episodeCount: page.show.episodeCount,
          subscribed: next
        },
        episodes: page.episodes,
        more: page.more
      };
      this.store.showToast(next ? I18n.t('show.subscribed') : I18n.t('common.done'));
    }).catch((e: Error) => {
      this.actionBusy = false;
      this.store.showToast(e.message);
    });
  }

  private hasActiveModal(): boolean {
    return this.playlistData !== null && (this.showRenameModal || this.showDeleteConfirm);
  }

  private dismissActiveModal(): void {
    this.showRenameModal = false;
    this.showDeleteConfirm = false;
  }

  private submitRenameDetailPlaylist(): void {
    const pl = this.playlistData;
    const newName = this.renameDraft.trim();
    if (!pl || newName.length === 0 || this.actionBusy) {
      return;
    }
    this.actionBusy = true;
    this.store.renamePlaylist(pl.id, newName).then((ok: boolean) => {
      this.actionBusy = false;
      if (ok) {
        this.showRenameModal = false;
        this.loadRoute(true);
        this.store.showToast(I18n.t('common.done'));
      }
    }).catch((e: Error) => {
      this.actionBusy = false;
      this.store.showToast(e.message);
    });
  }

  private submitDeleteDetailPlaylist(): void {
    const pl = this.playlistData;
    if (!pl || this.actionBusy) {
      return;
    }
    this.actionBusy = true;
    this.store.deletePlaylist(pl.id).then((ok: boolean) => {
      this.actionBusy = false;
      if (ok) {
        this.showDeleteConfirm = false;
        this.store.popDetail();
        this.store.showToast(I18n.t('common.done'));
      }
    }).catch((e: Error) => {
      this.actionBusy = false;
      this.store.showToast(e.message);
    });
  }

  private removeTrackFromPlaylist(track: Track): void {
    const pl = this.playlistData;
    if (!pl) {
      return;
    }
    this.store.removeFromPlaylist(pl.id, [track.id]).then((ok: boolean) => {
      if (!ok) {
        return;
      }
      const filtered: Track[] = [];
      for (let i = 0; i < this.trackList.length; i++) {
        if (this.trackList[i].id !== track.id) {
          filtered.push(this.trackList[i]);
        }
      }
      this.trackList = filtered;
      this.store.showToast(I18n.t('common.done'));
    }).catch((e: Error) => this.store.showToast(e.message));
  }

  @Builder
  OverflowMenuRow(icon: Resource, label: string, onSelect: () => void, isDanger: boolean = false) {
    Row({ space: 10 }) {
      SymbolGlyph(icon)
        .fontSize(15)
        .fontColor([isDanger ? $r('app.color.accent_rose') : $r('app.color.text_primary')])
      Text(label)
        .fontSize(ThemeTokens.FONT_BODY)
        .fontWeight(FontWeight.Medium)
        .fontColor(isDanger ? $r('app.color.accent_rose') : $r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .borderRadius(ThemeTokens.RADIUS_SM)
    .onClick(() => {
      this.overflowMenuOpen = false;
      onSelect();
    })
  }

  @Builder
  PlaylistOverflowPopoverOverlay() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#12000000')
        .onClick(() => this.closeOverflowMenu())

      Column({ space: 2 }) {
        if (this.playlistData !== null && this.playlistData!.mine && !this.playlistData!.fixed && this.store.activeCaps.renamePlaylist) {
          this.OverflowMenuRow(
            $r('sys.symbol.gearshape'),
            I18n.t('playlist.rename'),
            () => {
              this.showDeleteConfirm = false;
              this.renameDraft = this.playlistData!.name;
              this.showRenameModal = true;
            }
          )
          if ((this.store.activeCaps.deletePlaylist) || this.route.kind !== 'section') {
            Divider().color($r('app.color.divider_subtle')).margin({ left: 38, right: 10 })
          }
        }
        if (this.playlistData !== null && this.playlistData!.mine && !this.playlistData!.fixed && this.store.activeCaps.deletePlaylist) {
          this.OverflowMenuRow(
            $r('sys.symbol.trash'),
            I18n.t('playlist.delete'),
            () => {
              this.showRenameModal = false;
              this.showDeleteConfirm = true;
            },
            true
          )
          if (this.route.kind !== 'section') {
            Divider().color($r('app.color.divider_subtle')).margin({ left: 38, right: 10 })
          }
        }
        if (this.route.kind !== 'section') {
          this.OverflowMenuRow(
            $r('sys.symbol.arrow_clockwise'),
            I18n.t('common.refresh'),
            () => {
              this.loadRoute(true);
            }
          )
        }
      }
      .width(196)
      .padding(6)
      .margin({
        top: 56,
        right: (this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H) + (this.route.kind !== 'section' ? 48 : 0)
      })
      .borderRadius(ThemeTokens.RADIUS_LG)
      .backgroundColor(this.store.isDark ? '#22222A' : '#FFFFFF')
      .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
      .shadow({
        radius: 26,
        color: ThemeTokens.glassShadowColor(this.store.isDark),
        offsetX: 0,
        offsetY: 10
      })
      .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
    }
    .width('100%')
    .height('100%')
    .transition(TransitionEffect.OPACITY)
  }

  @Builder
  ActiveModalOverlay() {
    if (this.showRenameModal && this.playlistData !== null) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            if (!this.actionBusy) {
              this.showRenameModal = false;
            }
          })

        Column({ space: 16 }) {
          Text(I18n.t('playlist.rename'))
            .fontSize(ThemeTokens.FONT_SECTION)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .width('100%')

          TextInput({ text: this.renameDraft, placeholder: I18n.t('playlist.namePlaceholder') })
            .width('100%')
            .height(44)
            .fontSize(ThemeTokens.FONT_BODY)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .caretColor($r('app.color.accent_jasmine'))
            .borderRadius(ThemeTokens.RADIUS_MD)
            .backgroundColor($r('app.color.surface_page'))
            .border({ width: 0.7, color: ThemeTokens.rimBorderColor(this.store.isDark) })
            .onChange((val: string) => {
              this.renameDraft = val;
            })
            .onSubmit(() => this.submitRenameDetailPlaylist())

          Row({ space: 10 }) {
            Button({ type: ButtonType.Capsule }) {
              Text(I18n.t('common.cancel'))
                .fontSize(ThemeTokens.FONT_BODY)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
            .border({ width: 0.6, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .enabled(!this.actionBusy)
            .onClick(() => {
              this.showRenameModal = false;
            })

            Button({ type: ButtonType.Capsule }) {
              Row({ space: 6 }) {
                if (this.actionBusy) {
                  LoadingProgress()
                    .width(15)
                    .height(15)
                    .color('#FFFFFF')
                }
                Text(I18n.t('common.confirm'))
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontColor('#FFFFFF')
                  .fontWeight(600)
              }
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor($r('app.color.accent_jasmine'))
            .enabled(this.renameDraft.trim().length > 0 && !this.actionBusy)
            .onClick(() => this.submitRenameDetailPlaylist())
          }
          .width('100%')
        }
        .width('86%')
        .constraintSize({ maxWidth: 360, maxHeight: '78%' })
        .padding(22)
        .borderRadius(ThemeTokens.RADIUS_XL)
        .backgroundColor(Color.Transparent)
        .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
        .border({ width: 1, color: ThemeTokens.glassBorderColor(this.store.isDark) })
        .shadow({
          radius: 32,
          color: ThemeTokens.glassShadowColor(this.store.isDark),
          offsetX: 0,
          offsetY: 12
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY)
    } else if (this.showDeleteConfirm && this.playlistData !== null) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            if (!this.actionBusy) {
              this.showDeleteConfirm = false;
            }
          })

        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.trash'))
                .fontSize(18)
                .fontColor([$r('app.color.accent_rose')])
            }
            .width(36)
            .height(36)
            .borderRadius(ThemeTokens.RADIUS_SM)
            .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))

            Text(`${I18n.t('playlist.delete')} · ${this.playlistData!.name}`)
              .fontSize(ThemeTokens.FONT_SECTION)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(I18n.t('playlist.deleteConfirm'))
            .fontSize(ThemeTokens.FONT_BODY)
            .fontColor($r('app.color.text_secondary'))
            .lineHeight(21)
            .width('100%')

          Row({ space: 10 }) {
            Button({ type: ButtonType.Capsule }) {
              Text(I18n.t('common.cancel'))
                .fontSize(ThemeTokens.FONT_BODY)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
            .border({ width: 0.6, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .enabled(!this.actionBusy)
            .onClick(() => {
              this.showDeleteConfirm = false;
            })

            Button({ type: ButtonType.Capsule }) {
              Row({ space: 6 }) {
                if (this.actionBusy) {
                  LoadingProgress()
                    .width(15)
                    .height(15)
                    .color('#FFFFFF')
                }
                Text(I18n.t('playlist.delete'))
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontColor('#FFFFFF')
                  .fontWeight(600)
              }
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor($r('app.color.accent_rose'))
            .enabled(!this.actionBusy)
            .onClick(() => this.submitDeleteDetailPlaylist())
          }
          .width('100%')
          .margin({ top: 4 })
        }
        .width('86%')
        .constraintSize({ maxWidth: 360, maxHeight: '78%' })
        .padding(22)
        .borderRadius(ThemeTokens.RADIUS_XL)
        .backgroundColor(Color.Transparent)
        .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
        .border({ width: 1, color: ThemeTokens.glassBorderColor(this.store.isDark) })
        .shadow({
          radius: 32,
          color: ThemeTokens.glassShadowColor(this.store.isDark),
          offsetX: 0,
          offsetY: 12
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY)
    }
  }

  @Builder
  EmptyListCard(icon: Resource) {
    Column({ space: 10 }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph(icon)
          .fontSize(22)
          .fontColor([$r('app.color.text_tertiary')])
      }
      .width(48)
      .height(48)
      .borderRadius(ThemeTokens.RADIUS_MD)
      .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
      .border({ width: 0.6, color: ThemeTokens.rimBorderColor(this.store.isDark) })

      Text(I18n.t('common.empty'))
        .fontSize(ThemeTokens.FONT_BODY)
        .fontColor($r('app.color.text_secondary'))
    }
    .width('100%')
    .padding({ left: 24, right: 24, top: 36, bottom: 36 })
    .borderRadius(ThemeTokens.RADIUS_LG)
    .backgroundColor($r('app.color.surface_card'))
    .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  PlayActionButtons(tracks: Track[]) {
    Row({ space: 10 }) {
      Button({ type: ButtonType.Capsule }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.play_fill'))
            .fontSize(14)
            .fontColor(['#FFFFFF'])
          Text(I18n.t('playlist.playAll'))
            .fontSize(ThemeTokens.FONT_BODY)
            .fontWeight(600)
            .fontColor('#FFFFFF')
        }
        .padding({ left: 18, right: 20, top: 10, bottom: 10 })
      }
      .backgroundColor($r('app.color.accent_jasmine'))
      .shadow({
        radius: 14,
        color: ThemeTokens.accentShadowColor(this.store.isDark),
        offsetX: 0,
        offsetY: 5
      })
      .enabled(tracks.length > 0)
      .onClick(() => {
        if (tracks.length > 0) {
          this.store.playTracks(tracks, 0, false);
        }
      })

      Button({ type: ButtonType.Capsule }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.shuffle'))
            .fontSize(14)
            .fontColor([$r('app.color.text_primary')])
          Text(I18n.t('playlist.shuffle'))
            .fontSize(ThemeTokens.FONT_BODY)
            .fontWeight(600)
            .fontColor($r('app.color.text_primary'))
        }
        .padding({ left: 15, right: 17, top: 10, bottom: 10 })
      }
      .backgroundColor(Color.Transparent)
      .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
      .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
      .shadow({
        radius: 12,
        color: ThemeTokens.glassShadowColor(this.store.isDark),
        offsetX: 0,
        offsetY: 4
      })
      .enabled(tracks.length > 0)
      .onClick(() => {
        if (tracks.length > 0) {
          this.store.playTracks(tracks, 0, true);
        }
      })
    }
  }

  @Builder
  BrowseSectionItem(sec: Section, idx: number) {
    Column({ space: 12 }) {
      if (sec.title && sec.title.length > 0) {
        Row() {
          Text(sec.title)
            .fontSize(ThemeTokens.FONT_SECTION)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (sec.morePage && sec.morePage.length > 0 && this.store.activeCaps.browse) {
            Row({ space: 3 }) {
              Text(I18n.t('home.seeAll'))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontWeight(600)
                .fontColor($r('app.color.accent_jasmine'))
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(12)
                .fontColor([$r('app.color.accent_jasmine')])
            }
            .padding({ left: 10, right: 6, top: 5, bottom: 5 })
            .borderRadius(ThemeTokens.RADIUS_PILL)
            .backgroundColor($r('app.color.accent_jasmine_soft'))
            .onClick(() => {
              this.store.pushDetail({
                kind: 'browse',
                id: sec.morePage!,
                title: sec.title!
              });
            })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }

      if (sec.tracks && sec.tracks.length > 0) {
        Column({ space: 2 }) {
          ForEach(sec.tracks, (t: Track, ti: number) => {
            TrackRow({
              track: t,
              onTap: () => this.store.playTracks(sec.tracks!, ti)
            })
          }, (t: Track, ti: number) => `bs_t_${idx}_${ti}_${t.id}`)
        }
        .width('100%')
        .padding(6)
        .borderRadius(ThemeTokens.RADIUS_LG)
        .backgroundColor($r('app.color.surface_card'))
        .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
        .shadow({
          radius: 16,
          color: ThemeTokens.glassShadowColor(this.store.isDark),
          offsetX: 0,
          offsetY: 5
        })
      }

      if (sec.playlists && sec.playlists.length > 0) {
        Grid() {
          ForEach(sec.playlists, (pl: Playlist, pi: number) => {
            GridItem() {
              PlaylistCard({
                playlist: pl,
                cardWidth: this.cardWidthForGrid(),
                onTap: () => this.store.pushDetail({ kind: 'playlist', id: pl.id, title: pl.name })
              })
            }
          }, (pl: Playlist, pi: number) => `bs_pl_${idx}_${pi}_${pl.id}`)
        }
        .columnsTemplate(this.gridTemplate())
        .columnsGap(14)
        .rowsGap(16)
        .width('100%')
      }

      if (sec.albums && sec.albums.length > 0) {
        Grid() {
          ForEach(sec.albums, (al: Album, ai: number) => {
            GridItem() {
              AlbumCard({
                album: al,
                cardWidth: this.cardWidthForGrid(),
                onTap: () => this.store.pushDetail({ kind: 'album', id: al.id, title: al.name })
              })
            }
          }, (al: Album, ai: number) => `bs_al_${idx}_${ai}_${al.id}`)
        }
        .columnsTemplate(this.gridTemplate())
        .columnsGap(14)
        .rowsGap(16)
        .width('100%')
      }

      if (sec.artists && sec.artists.length > 0) {
        Scroll() {
          Row({ space: 14 }) {
            ForEach(sec.artists, (ar: Artist, ari: number) => {
              ArtistAvatarCard({
                artist: ar,
                onTap: () => this.store.pushDetail({ kind: 'artist', id: ar.id, title: ar.name })
              })
            }, (ar: Artist, ari: number) => `bs_ar_${idx}_${ari}_${ar.id}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }

      if (sec.shows && sec.shows.length > 0) {
        Grid() {
          ForEach(sec.shows, (sh: Show, si: number) => {
            GridItem() {
              ShowCard({
                show: sh,
                cardWidth: this.cardWidthForGrid(),
                onTap: () => this.store.pushDetail({ kind: 'show', id: sh.id, title: sh.name })
              })
            }
          }, (sh: Show, si: number) => `bs_sh_${idx}_${si}_${sh.id}`)
        }
        .columnsTemplate(this.gridTemplate())
        .columnsGap(14)
        .rowsGap(16)
        .width('100%')
      }

      if (sec.stations && sec.stations.length > 0) {
        Column({ space: 10 }) {
          ForEach(sec.stations, (st: Station, sti: number) => {
            StationCard({
              station: st,
              cardWidth: 0,
              onTap: () => this.store.startRadio(st)
            })
          }, (st: Station, sti: number) => `bs_st_${idx}_${sti}_${st.id}`)
        }
        .width('100%')
      }

      if (sec.links && sec.links.length > 0) {
        Column({ space: 8 }) {
          ForEach(sec.links, (lnk: BrowseLink, li: number) => {
            Row({ space: 12 }) {
              if (lnk.imageUrl && lnk.imageUrl.length > 0) {
                CoverArt({ url: lnk.imageUrl, artSize: 44, radius: ThemeTokens.RADIUS_SM, fallbackSeed: lnk.title })
              }
              Column({ space: 2 }) {
                Text(lnk.title)
                  .fontSize(ThemeTokens.FONT_SUBTITLE)
                  .fontWeight(600)
                  .fontColor($r('app.color.text_primary'))
                if (lnk.subtitle && lnk.subtitle.length > 0) {
                  Text(lnk.subtitle)
                    .fontSize(ThemeTokens.FONT_CAPTION)
                    .fontColor($r('app.color.text_secondary'))
                }
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(14)
                .fontColor([$r('app.color.text_tertiary')])
            }
            .width('100%')
            .padding(12)
            .borderRadius(ThemeTokens.RADIUS_LG)
            .backgroundColor($r('app.color.surface_card'))
            .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
            .shadow({
              radius: 12,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 4
            })
            .onClick(() => {
              this.store.pushDetail({ kind: 'browse', id: lnk.page, title: lnk.title });
            })
          }, (lnk: BrowseLink, li: number) => `bs_lnk_${idx}_${li}_${lnk.page}`)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        // Top sticky navigation bar with Floating Liquid Glass buttons
        Row({ space: 10 }) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(20)
              .fontColor([$r('app.color.text_primary')])
          }
          .width(38)
          .height(38)
          .backgroundColor(Color.Transparent)
          .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
          .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
          .shadow({
            radius: 14,
            color: ThemeTokens.glassShadowColor(this.store.isDark),
            offsetX: 0,
            offsetY: 4
          })
          .onClick(() => this.store.popDetail())

          Text(this.route.title)
            .fontSize(ThemeTokens.FONT_SECTION)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          if (this.route.kind === 'playlist' && this.playlistData !== null &&
            this.playlistData!.mine && !this.playlistData!.fixed &&
            (this.store.activeCaps.renamePlaylist || this.store.activeCaps.deletePlaylist)) {
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph(this.overflowMenuOpen ? $r('sys.symbol.xmark') : $r('sys.symbol.dot_grid_1x2'))
                .fontSize(this.overflowMenuOpen ? 14 : 17)
                .fontColor([this.overflowMenuOpen
                  ? $r('app.color.accent_jasmine')
                  : $r('app.color.text_primary')])
            }
            .width(38)
            .height(38)
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
            .border({
              width: 0.9,
              color: this.overflowMenuOpen
                ? ThemeTokens.accentBorderColor(this.store.isDark)
                : ThemeTokens.glassBorderColor(this.store.isDark)
            })
            .shadow({
              radius: 14,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 4
            })
            .onClick(() => this.toggleOverflowMenu())
          }

          if (this.route.kind !== 'section') {
            Button({ type: ButtonType.Circle }) {
              if (this.loading) {
                LoadingProgress()
                  .width(18)
                  .height(18)
                  .color($r('app.color.accent_jasmine'))
              } else {
                SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                  .fontSize(16)
                  .fontColor([$r('app.color.text_primary')])
              }
            }
            .width(38)
            .height(38)
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
            .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .shadow({
              radius: 14,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 4
            })
            .enabled(!this.loading)
            .onClick(() => this.loadRoute(true))
          }
        }
        .width('100%')
        .padding({
          left: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
          right: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
          top: 10,
          bottom: 10
        })
        .backgroundColor($r('app.color.surface_page'))

        if (this.loading) {
          Column({ space: 10 }) {
            LoadingProgress()
              .width(38)
              .height(38)
              .color($r('app.color.accent_jasmine'))
            Text(I18n.t('common.loading'))
              .fontSize(ThemeTokens.FONT_CAPTION)
              .fontColor($r('app.color.text_secondary'))
          }
          .layoutWeight(1)
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        } else if (this.errorText.length > 0) {
          Column() {
            Column({ space: 12 }) {
              Stack({ alignContent: Alignment.Center }) {
                SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
                  .fontSize(24)
                  .fontColor([$r('app.color.accent_rose')])
              }
              .width(48)
              .height(48)
              .borderRadius(ThemeTokens.RADIUS_MD)
              .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))
              .border({ width: 0.7, color: ThemeTokens.statusDangerBorder(this.store.isDark) })

              Text(this.errorText)
                .fontSize(ThemeTokens.FONT_BODY)
                .fontColor($r('app.color.text_secondary'))
                .textAlign(TextAlign.Center)
                .lineHeight(21)

              Button({ type: ButtonType.Capsule }) {
                Text(I18n.t('common.retry'))
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontWeight(600)
                  .fontColor('#FFFFFF')
                  .padding({ left: 20, right: 20, top: 8, bottom: 8 })
              }
              .backgroundColor($r('app.color.accent_jasmine'))
              .shadow({
                radius: 12,
                color: ThemeTokens.accentShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 4
              })
              .onClick(() => this.loadRoute(true))
            }
            .width('100%')
            .padding(28)
            .borderRadius(ThemeTokens.RADIUS_LG)
            .backgroundColor($r('app.color.surface_card'))
            .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
            .shadow({
              radius: 16,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 5
            })
            .alignItems(HorizontalAlign.Center)
          }
          .layoutWeight(1)
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({
            left: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
            right: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H
          })
        } else {
          Scroll() {
            Column({ space: 18 }) {
              // 1. PLAYLIST DETAIL
              if (this.route.kind === 'playlist' && this.playlistData !== null) {
                Row({ space: 16 }) {
                  CoverArt({
                    url: this.playlistData!.imageUrl,
                    artSize: this.isWide ? 148 : 112,
                    radius: ThemeTokens.RADIUS_LG,
                    elevated: true,
                    fallbackSeed: this.playlistData!.id,
                    fallbackIcon: $r('sys.symbol.music_note_list')
                  })

                  Column({ space: 6 }) {
                    Text(this.playlistData!.name)
                      .fontSize(ThemeTokens.FONT_TITLE)
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(2)
                    if (this.playlistData!.owner) {
                      Text(this.playlistData!.owner!)
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontColor($r('app.color.accent_jasmine'))
                    }
                    if (this.playlistData!.description) {
                      Text(this.playlistData!.description!)
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontColor($r('app.color.text_secondary'))
                        .maxLines(3)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    Text(`${this.trackList.length} ${I18n.t('common.tracksCount')}`)
                      .fontSize(ThemeTokens.FONT_MICRO)
                      .fontColor($r('app.color.text_tertiary'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')

                Flex({ wrap: FlexWrap.Wrap }) {
                  Row() {
                    this.PlayActionButtons(this.trackList)
                  }
                  .margin({ right: 8, bottom: 8 })

                  if (!this.playlistData!.mine && this.store.activeCaps.savePlaylist) {
                    if (this.playlistData!.saved) {
                      Button({ type: ButtonType.Capsule }) {
                        Text(I18n.t('playlist.saved'))
                          .fontSize(ThemeTokens.FONT_BODY)
                          .fontWeight(600)
                          .fontColor($r('app.color.accent_jasmine'))
                          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                      }
                      .backgroundColor($r('app.color.accent_jasmine_soft'))
                      .border({ width: 0.7, color: $r('app.color.accent_jasmine') })
                      .margin({ right: 8, bottom: 8 })
                      .onClick(() => this.toggleSavePlaylist())
                    } else {
                      Button({ type: ButtonType.Capsule }) {
                        Text(I18n.t('playlist.save'))
                          .fontSize(ThemeTokens.FONT_BODY)
                          .fontWeight(600)
                          .fontColor($r('app.color.text_primary'))
                          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                      }
                      .backgroundColor(Color.Transparent)
                      .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                      .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                      .shadow({
                        radius: 10,
                        color: ThemeTokens.glassShadowColor(this.store.isDark),
                        offsetX: 0,
                        offsetY: 3
                      })
                      .margin({ right: 8, bottom: 8 })
                      .onClick(() => this.toggleSavePlaylist())
                    }
                  }

                  if (this.playlistData!.mine && !this.playlistData!.fixed && this.store.activeCaps.renamePlaylist) {
                    Button({ type: ButtonType.Capsule }) {
                      Text(I18n.t('playlist.rename'))
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontWeight(600)
                        .fontColor($r('app.color.text_primary'))
                        .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                    }
                    .backgroundColor(Color.Transparent)
                    .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                    .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.renameDraft = this.playlistData!.name;
                      this.showRenameModal = true;
                    })
                  }

                  if (this.playlistData!.mine && !this.playlistData!.fixed && this.store.activeCaps.deletePlaylist) {
                    Button({ type: ButtonType.Capsule }) {
                      Text(I18n.t('playlist.delete'))
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontWeight(600)
                        .fontColor($r('app.color.accent_rose'))
                        .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                    }
                    .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))
                    .border({ width: 0.6, color: ThemeTokens.statusDangerBorder(this.store.isDark) })
                    .margin({ bottom: 8 })
                    .onClick(() => {
                      this.showDeleteConfirm = true;
                    })
                  }
                }
                .width('100%')

                if (this.trackList.length === 0) {
                  this.EmptyListCard($r('sys.symbol.music_note_list'))
                } else {
                  Column({ space: 2 }) {
                    ForEach(this.trackList, (t: Track, idx: number) => {
                      TrackRow({
                        track: t,
                        showRemove: this.playlistData!.mine === true && this.store.activeCaps.removeFromPlaylist,
                        onTap: () => this.store.playTracks(this.trackList, idx),
                        onRemove: () => this.removeTrackFromPlaylist(t)
                      })
                    }, (t: Track, idx: number) => `dpl_${idx}_${t.id}`)
                  }
                  .width('100%')
                  .padding(6)
                  .borderRadius(ThemeTokens.RADIUS_LG)
                  .backgroundColor($r('app.color.surface_card'))
                  .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
                  .shadow({
                    radius: 16,
                    color: ThemeTokens.glassShadowColor(this.store.isDark),
                    offsetX: 0,
                    offsetY: 5
                  })
                }
              }

              // 2. ALBUM DETAIL
              if (this.route.kind === 'album' && this.albumData !== null) {
                Row({ space: 16 }) {
                  CoverArt({
                    url: this.albumData!.album.imageUrl,
                    artSize: this.isWide ? 148 : 112,
                    radius: ThemeTokens.RADIUS_LG,
                    elevated: true,
                    fallbackSeed: this.albumData!.album.id,
                    fallbackIcon: $r('sys.symbol.opticaldisc')
                  })
                  Column({ space: 6 }) {
                    Text(this.albumData!.album.name)
                      .fontSize(ThemeTokens.FONT_TITLE)
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(2)
                    if (artistsDisplay(this.albumData!.album.artists).length > 0) {
                      Text(artistsDisplay(this.albumData!.album.artists))
                        .fontSize(ThemeTokens.FONT_BODY)
                        .fontColor($r('app.color.accent_jasmine'))
                        .onClick(() => {
                          const list = this.albumData!.album.artists;
                          if (list && list.length > 0 && list[0].id.length > 0 && this.store.activeCaps.artist) {
                            this.store.pushDetail({ kind: 'artist', id: list[0].id, title: list[0].name });
                          }
                        })
                    }
                    if (this.albumData!.album.released) {
                      Text(this.albumData!.album.released!)
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontColor($r('app.color.text_tertiary'))
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')

                Row({ space: 10 }) {
                  this.PlayActionButtons(this.trackList)
                  if (this.store.activeCaps.saveAlbum) {
                    if (this.albumData!.album.saved) {
                      Button({ type: ButtonType.Capsule }) {
                        Text(I18n.t('playlist.saved'))
                          .fontSize(ThemeTokens.FONT_BODY)
                          .fontWeight(600)
                          .fontColor($r('app.color.accent_jasmine'))
                          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                      }
                      .backgroundColor($r('app.color.accent_jasmine_soft'))
                      .border({ width: 0.7, color: $r('app.color.accent_jasmine') })
                      .onClick(() => this.toggleSaveAlbum())
                    } else {
                      Button({ type: ButtonType.Capsule }) {
                        Text(I18n.t('playlist.save'))
                          .fontSize(ThemeTokens.FONT_BODY)
                          .fontWeight(600)
                          .fontColor($r('app.color.text_primary'))
                          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                      }
                      .backgroundColor(Color.Transparent)
                      .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                      .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                      .shadow({
                        radius: 10,
                        color: ThemeTokens.glassShadowColor(this.store.isDark),
                        offsetX: 0,
                        offsetY: 3
                      })
                      .onClick(() => this.toggleSaveAlbum())
                    }
                  }
                }
                .width('100%')

                if (this.trackList.length === 0) {
                  this.EmptyListCard($r('sys.symbol.opticaldisc'))
                } else {
                  Column({ space: 2 }) {
                    ForEach(this.trackList, (t: Track, idx: number) => {
                      TrackRow({
                        track: t,
                        trackNumber: idx + 1,
                        showCover: false,
                        showAlbum: false,
                        onTap: () => this.store.playTracks(this.trackList, idx)
                      })
                    }, (t: Track, idx: number) => `dal_${idx}_${t.id}`)
                  }
                  .width('100%')
                  .padding(6)
                  .borderRadius(ThemeTokens.RADIUS_LG)
                  .backgroundColor($r('app.color.surface_card'))
                  .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
                  .shadow({
                    radius: 16,
                    color: ThemeTokens.glassShadowColor(this.store.isDark),
                    offsetX: 0,
                    offsetY: 5
                  })
                }
              }

              // 3. ARTIST DETAIL
              if (this.route.kind === 'artist' && this.artistData !== null) {
                Row({ space: 16 }) {
                  CoverArt({
                    url: this.artistData!.artist.imageUrl,
                    artSize: this.isWide ? 124 : 96,
                    circular: true,
                    elevated: true,
                    fallbackSeed: this.artistData!.artist.id,
                    fallbackIcon: $r('sys.symbol.person')
                  })

                  Column({ space: 8 }) {
                    Text(this.artistData!.artist.name)
                      .fontSize(ThemeTokens.FONT_HERO)
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(2)

                    Row({ space: 10 }) {
                      if (this.trackList.length > 0) {
                        Button({ type: ButtonType.Capsule }) {
                          Row({ space: 6 }) {
                            SymbolGlyph($r('sys.symbol.play_fill'))
                              .fontSize(13)
                              .fontColor(['#FFFFFF'])
                            Text(I18n.t('playlist.playAll'))
                              .fontSize(ThemeTokens.FONT_CAPTION)
                              .fontWeight(600)
                              .fontColor('#FFFFFF')
                          }
                          .padding({ left: 15, right: 17, top: 9, bottom: 9 })
                        }
                        .backgroundColor($r('app.color.accent_jasmine'))
                        .shadow({
                          radius: 12,
                          color: ThemeTokens.accentShadowColor(this.store.isDark),
                          offsetX: 0,
                          offsetY: 4
                        })
                        .onClick(() => this.store.playTracks(this.trackList, 0))
                      }

                      if (this.store.activeCaps.followArtist) {
                        if (this.artistData!.artist.following) {
                          Button({ type: ButtonType.Capsule }) {
                            Text(I18n.t('artist.following'))
                              .fontSize(ThemeTokens.FONT_CAPTION)
                              .fontWeight(600)
                              .fontColor($r('app.color.accent_jasmine'))
                              .padding({ left: 15, right: 15, top: 9, bottom: 9 })
                          }
                          .backgroundColor($r('app.color.accent_jasmine_soft'))
                          .border({ width: 0.7, color: $r('app.color.accent_jasmine') })
                          .onClick(() => this.toggleFollowArtist())
                        } else {
                          Button({ type: ButtonType.Capsule }) {
                            Text(I18n.t('artist.follow'))
                              .fontSize(ThemeTokens.FONT_CAPTION)
                              .fontWeight(600)
                              .fontColor($r('app.color.text_primary'))
                              .padding({ left: 15, right: 15, top: 9, bottom: 9 })
                          }
                          .backgroundColor(Color.Transparent)
                          .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                          .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                          .shadow({
                            radius: 10,
                            color: ThemeTokens.glassShadowColor(this.store.isDark),
                            offsetX: 0,
                            offsetY: 3
                          })
                          .onClick(() => this.toggleFollowArtist())
                        }
                      }
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')

                // Songs / Albums tabs
                Row({ space: 8 }) {
                  if (this.artistTab === 'songs') {
                    Text(`${I18n.t('artist.songs')} (${this.trackList.length})`)
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(600)
                      .fontColor('#FFFFFF')
                      .padding({ left: 15, right: 15, top: 7, bottom: 7 })
                      .borderRadius(ThemeTokens.RADIUS_PILL)
                      .backgroundColor($r('app.color.accent_jasmine'))
                      .shadow({
                        radius: 10,
                        color: ThemeTokens.accentShadowColor(this.store.isDark),
                        offsetX: 0,
                        offsetY: 3
                      })
                      .onClick(() => {
                        this.artistTab = 'songs';
                      })
                  } else {
                    Text(`${I18n.t('artist.songs')} (${this.trackList.length})`)
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_secondary'))
                      .padding({ left: 15, right: 15, top: 7, bottom: 7 })
                      .borderRadius(ThemeTokens.RADIUS_PILL)
                      .backgroundColor(Color.Transparent)
                      .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                      .border({ width: 0.85, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                      .onClick(() => {
                        this.artistTab = 'songs';
                      })
                  }

                  if (this.artistTab === 'albums') {
                    Text(`${I18n.t('artist.albums')} (${this.albumList.length})`)
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(600)
                      .fontColor('#FFFFFF')
                      .padding({ left: 15, right: 15, top: 7, bottom: 7 })
                      .borderRadius(ThemeTokens.RADIUS_PILL)
                      .backgroundColor($r('app.color.accent_jasmine'))
                      .shadow({
                        radius: 10,
                        color: ThemeTokens.accentShadowColor(this.store.isDark),
                        offsetX: 0,
                        offsetY: 3
                      })
                      .onClick(() => {
                        this.artistTab = 'albums';
                      })
                  } else {
                    Text(`${I18n.t('artist.albums')} (${this.albumList.length})`)
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_secondary'))
                      .padding({ left: 15, right: 15, top: 7, bottom: 7 })
                      .borderRadius(ThemeTokens.RADIUS_PILL)
                      .backgroundColor(Color.Transparent)
                      .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                      .border({ width: 0.85, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                      .onClick(() => {
                        this.artistTab = 'albums';
                      })
                  }
                }
                .width('100%')

                if (this.artistTab === 'songs') {
                  if (this.trackList.length === 0) {
                    this.EmptyListCard($r('sys.symbol.music_fill'))
                  } else {
                    Column({ space: 2 }) {
                      ForEach(this.trackList, (t: Track, idx: number) => {
                        TrackRow({
                          track: t,
                          onTap: () => this.store.playTracks(this.trackList, idx)
                        })
                      }, (t: Track, idx: number) => `dar_t_${idx}_${t.id}`)
                    }
                    .width('100%')
                    .padding(6)
                    .borderRadius(ThemeTokens.RADIUS_LG)
                    .backgroundColor($r('app.color.surface_card'))
                    .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
                    .shadow({
                      radius: 16,
                      color: ThemeTokens.glassShadowColor(this.store.isDark),
                      offsetX: 0,
                      offsetY: 5
                    })
                  }
                } else {
                  if (this.albumList.length === 0) {
                    this.EmptyListCard($r('sys.symbol.opticaldisc'))
                  } else {
                    Grid() {
                      ForEach(this.albumList, (al: Album, idx: number) => {
                        GridItem() {
                          AlbumCard({
                            album: al,
                            cardWidth: this.cardWidthForGrid(),
                            onTap: () => this.store.pushDetail({ kind: 'album', id: al.id, title: al.name })
                          })
                        }
                      }, (al: Album, idx: number) => `dar_al_${idx}_${al.id}`)
                    }
                    .columnsTemplate(this.gridTemplate())
                    .columnsGap(14)
                    .rowsGap(16)
                    .width('100%')
                  }
                }
              }

              // 4. PODCAST SHOW DETAIL
              if (this.route.kind === 'show' && this.showData !== null) {
                Row({ space: 16 }) {
                  CoverArt({
                    url: this.showData!.show.imageUrl,
                    artSize: this.isWide ? 140 : 108,
                    radius: ThemeTokens.RADIUS_LG,
                    elevated: true,
                    fallbackSeed: this.showData!.show.id,
                    fallbackIcon: $r('sys.symbol.music_mic')
                  })
                  Column({ space: 6 }) {
                    Text(this.showData!.show.name)
                      .fontSize(ThemeTokens.FONT_TITLE)
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(2)
                    if (this.showData!.show.publisher) {
                      Text(this.showData!.show.publisher!)
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontColor($r('app.color.accent_jasmine'))
                    }
                    if (this.showData!.show.description) {
                      Text(this.showData!.show.description!)
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontColor($r('app.color.text_secondary'))
                        .maxLines(3)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')

                Row({ space: 10 }) {
                  this.PlayActionButtons(this.trackList)
                  if (this.store.activeCaps.subscribeShow) {
                    if (this.showData!.show.subscribed) {
                      Button({ type: ButtonType.Capsule }) {
                        Text(I18n.t('show.subscribed'))
                          .fontSize(ThemeTokens.FONT_BODY)
                          .fontWeight(600)
                          .fontColor($r('app.color.accent_jasmine'))
                          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                      }
                      .backgroundColor($r('app.color.accent_jasmine_soft'))
                      .border({ width: 0.7, color: $r('app.color.accent_jasmine') })
                      .onClick(() => this.toggleSubscribeShow())
                    } else {
                      Button({ type: ButtonType.Capsule }) {
                        Text(I18n.t('show.subscribe'))
                          .fontSize(ThemeTokens.FONT_BODY)
                          .fontWeight(600)
                          .fontColor($r('app.color.text_primary'))
                          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                      }
                      .backgroundColor(Color.Transparent)
                      .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                      .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                      .shadow({
                        radius: 10,
                        color: ThemeTokens.glassShadowColor(this.store.isDark),
                        offsetX: 0,
                        offsetY: 3
                      })
                      .onClick(() => this.toggleSubscribeShow())
                    }
                  }
                }
                .width('100%')

                if (this.trackList.length === 0) {
                  this.EmptyListCard($r('sys.symbol.music_mic'))
                } else {
                  Column({ space: 2 }) {
                    ForEach(this.trackList, (ep: Track, idx: number) => {
                      TrackRow({
                        track: ep,
                        showAlbum: false,
                        onTap: () => this.store.playTracks(this.trackList, idx)
                      })
                    }, (ep: Track, idx: number) => `dep_${idx}_${ep.id}`)
                  }
                  .width('100%')
                  .padding(6)
                  .borderRadius(ThemeTokens.RADIUS_LG)
                  .backgroundColor($r('app.color.surface_card'))
                  .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
                  .shadow({
                    radius: 16,
                    color: ThemeTokens.glassShadowColor(this.store.isDark),
                    offsetX: 0,
                    offsetY: 5
                  })
                }
              }

              // 5. CUSTOM PLUGIN BROWSE PAGE
              if (this.route.kind === 'browse' && this.browseData !== null) {
                if (this.browseData!.subtitle || this.browseData!.description) {
                  Column({ space: 4 }) {
                    if (this.browseData!.subtitle) {
                      Text(this.browseData!.subtitle!)
                        .fontSize(ThemeTokens.FONT_SUBTITLE)
                        .fontWeight(600)
                        .fontColor($r('app.color.text_primary'))
                    }
                    if (this.browseData!.description) {
                      Text(this.browseData!.description!)
                        .fontSize(ThemeTokens.FONT_BODY)
                        .fontColor($r('app.color.text_secondary'))
                    }
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                }

                ForEach(this.browseData!.sections, (sec: Section, idx: number) => {
                  this.BrowseSectionItem(sec, idx)
                }, (sec: Section, idx: number) => `br_sec_${idx}_${sec.title ?? 's'}`)
              }

              // 6. EXPANDED SECTION OR LIKED SONGS
              if (this.route.kind === 'section' || this.route.kind === 'liked') {
                if (this.route.kind === 'liked') {
                  Row({ space: 14 }) {
                    Stack({ alignContent: Alignment.Center }) {
                      SymbolGlyph($r('sys.symbol.heart_fill'))
                        .fontSize(30)
                        .fontColor(['#FFFFFF'])
                    }
                    .width(72)
                    .height(72)
                    .borderRadius(ThemeTokens.RADIUS_LG)
                    .linearGradient({
                      angle: 135,
                      colors: [
                        ['#FF5876', 0.0],
                        ['#D81B3E', 1.0]
                      ]
                    })
                    .shadow({
                      radius: 18,
                      color: ThemeTokens.accentShadowColor(this.store.isDark),
                      offsetX: 0,
                      offsetY: 6
                    })

                    Column({ space: 4 }) {
                      Text(this.route.title)
                        .fontSize(ThemeTokens.FONT_TITLE)
                        .fontWeight(FontWeight.Bold)
                        .fontColor($r('app.color.text_primary'))
                      Text(`${this.trackList.length} ${I18n.t('common.tracksCount')}`)
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontColor($r('app.color.text_secondary'))
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)
                  }
                  .width('100%')
                } else if (this.route.subtitle && this.route.subtitle.length > 0) {
                  Text(this.route.subtitle)
                    .fontSize(ThemeTokens.FONT_BODY)
                    .fontColor($r('app.color.text_secondary'))
                    .width('100%')
                }
                this.PlayActionButtons(this.trackList)
                if (this.trackList.length === 0) {
                  this.EmptyListCard($r('sys.symbol.heart'))
                } else {
                  Column({ space: 2 }) {
                    ForEach(this.trackList, (t: Track, idx: number) => {
                      TrackRow({
                        track: t,
                        onTap: () => this.store.playTracks(this.trackList, idx)
                      })
                    }, (t: Track, idx: number) => `dlk_${idx}_${t.id}`)
                  }
                  .width('100%')
                  .padding(6)
                  .borderRadius(ThemeTokens.RADIUS_LG)
                  .backgroundColor($r('app.color.surface_card'))
                  .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
                  .shadow({
                    radius: 16,
                    color: ThemeTokens.glassShadowColor(this.store.isDark),
                    offsetX: 0,
                    offsetY: 5
                  })
                }
              }

              // 7. SAVED ALBUMS
              if (this.route.kind === 'savedAlbums') {
                if (this.albumList.length === 0) {
                  this.EmptyListCard($r('sys.symbol.opticaldisc'))
                } else {
                  Grid() {
                    ForEach(this.albumList, (al: Album, idx: number) => {
                      GridItem() {
                        AlbumCard({
                          album: al,
                          cardWidth: this.cardWidthForGrid(),
                          onTap: () => this.store.pushDetail({ kind: 'album', id: al.id, title: al.name })
                        })
                      }
                    }, (al: Album, idx: number) => `dsa_${idx}_${al.id}`)
                  }
                  .columnsTemplate(this.gridTemplate())
                  .columnsGap(14)
                  .rowsGap(16)
                  .width('100%')
                }
              }

              // 8. RADIO STATIONS (segmented stacked cards for <=4, grid for >4)
              if (this.route.kind === 'stations') {
                if (this.stationList.length === 0) {
                  this.EmptyListCard($r('sys.symbol.dot_radiowaves_left_and_right'))
                } else if (this.stationList.length <= 4) {
                  Column({ space: 12 }) {
                    ForEach(this.stationList, (st: Station, idx: number) => {
                      StationCard({
                        station: st,
                        cardWidth: 0,
                        onTap: () => this.store.startRadio(st)
                      })
                    }, (st: Station, idx: number) => `dst_s_${idx}_${st.id}`)
                  }
                  .width('100%')
                } else {
                  Grid() {
                    ForEach(this.stationList, (st: Station, idx: number) => {
                      GridItem() {
                        StationCard({
                          station: st,
                          cardWidth: 0,
                          compact: true,
                          onTap: () => this.store.startRadio(st)
                        })
                      }
                    }, (st: Station, idx: number) => `dst_g_${idx}_${st.id}`)
                  }
                  .columnsTemplate(this.isWide ? '1fr 1fr 1fr' : '1fr 1fr')
                  .columnsGap(12)
                  .rowsGap(12)
                  .width('100%')
                }
              }

              // 9. PODCAST SHOWS LIST
              if (this.route.kind === 'shows') {
                if (this.showList.length === 0) {
                  this.EmptyListCard($r('sys.symbol.music_mic'))
                } else {
                  Grid() {
                    ForEach(this.showList, (sh: Show, idx: number) => {
                      GridItem() {
                        ShowCard({
                          show: sh,
                          cardWidth: this.cardWidthForGrid(),
                          onTap: () => this.store.pushDetail({ kind: 'show', id: sh.id, title: sh.name })
                        })
                      }
                    }, (sh: Show, idx: number) => `dsh_${idx}_${sh.id}`)
                  }
                  .columnsTemplate(this.gridTemplate())
                  .columnsGap(14)
                  .rowsGap(16)
                  .width('100%')
                }
              }

              // Shared lazy-load footer for paginated details (auto-loads on bottom scroll)
              if (this.hasMore) {
                Row({ space: 8 }) {
                  if (this.loadingMore) {
                    LoadingProgress()
                      .width(24)
                      .height(24)
                      .color($r('app.color.accent_jasmine'))
                    Text(I18n.t('common.loading'))
                      .fontSize(ThemeTokens.FONT_CAPTION)
                      .fontColor($r('app.color.text_secondary'))
                  } else {
                    Button({ type: ButtonType.Capsule }) {
                      Text(I18n.t('search.loadMore'))
                        .fontSize(ThemeTokens.FONT_BODY)
                        .fontWeight(600)
                        .fontColor($r('app.color.text_primary'))
                        .padding({ left: 22, right: 22, top: 10, bottom: 10 })
                    }
                    .backgroundColor(Color.Transparent)
                    .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                    .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                    .shadow({
                      radius: 12,
                      color: ThemeTokens.glassShadowColor(this.store.isDark),
                      offsetX: 0,
                      offsetY: 4
                    })
                    .onClick(() => this.loadRoute(false))
                  }
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .padding({ top: 8, bottom: 8 })
              }
            }
            .width('100%')
            .padding({
              left: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
              right: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
              top: 6,
              bottom: this.bottomInset
            })
          }
          .layoutWeight(1)
          .width('100%')
          .align(Alignment.TopStart)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .onScrollEdge((edge: Edge) => {
            if (edge === Edge.Bottom && this.hasMore && !this.loading && !this.loadingMore) {
              this.loadRoute(false);
            }
          })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.surface_page'))

      if (this.overflowMenuOpen) {
        this.PlaylistOverflowPopoverOverlay()
      }

      if (this.hasActiveModal()) {
        this.ActiveModalOverlay()
      }
    }
    .width('100%')
    .height('100%')
  }
}
