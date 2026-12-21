import {
  Album,
  Artist,
  Playlist,
  SearchKind,
  Show,
  Track
} from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { BreakpointSystem } from '../common/BreakpointSystem';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { TrackRow } from '../components/TrackRow';
import {
  AlbumCard,
  ArtistAvatarCard,
  PlaylistCard,
  ShowCard
} from '../components/MediaCards';
import { WindowInsets } from '../components/WindowInsets';

@ComponentV2
export struct SearchTab {
  @Param isWide: boolean = false;
  @Param bottomInset: number = 140;

  @Local query: string = '';
  @Local activeKind: SearchKind = 'tracks';
  @Local suggestions: string[] = [];
  @Local showSuggestions: boolean = false;
  @Local suggestLoading: boolean = false;
  @Local searching: boolean = false;
  @Local loadingMore: boolean = false;
  @Local hasSearched: boolean = false;
  @Local searchError: string = '';
  @Local searchFocused: boolean = false;

  @Local tracks: Track[] = [];
  @Local artists: Artist[] = [];
  @Local albums: Album[] = [];
  @Local playlists: Playlist[] = [];
  @Local shows: Show[] = [];
  @Local hasMore: boolean = false;

  private suggestTimer: number = -1;
  private searchSerial: number = 0;
  @Local store: AppStore = AppStore.instance();
  private insets: WindowInsets = WindowInsets.connect();

  aboutToDisappear(): void {
    if (this.suggestTimer !== -1) {
      clearTimeout(this.suggestTimer);
      this.suggestTimer = -1;
    }
  }

  @Monitor('store.activeSourceId')
  onSourceSwitched(): void {
    const kinds = this.availableKinds();
    if (kinds.indexOf(this.activeKind) < 0) {
      this.activeKind = 'tracks';
    }
    if (this.query.trim().length > 0 && this.hasSearched) {
      this.runSearch(true);
    } else {
      this.clearResults();
    }
  }

  private activeSourceSubtitle(): string {
    const src = this.store.getActiveSource();
    if (src && src.info().name.length > 0) {
      return `${I18n.t('search.subtitle')} · ${src.info().name}`;
    }
    return I18n.t('search.subtitle');
  }

  private cancelSuggestTimer(): void {
    if (this.suggestTimer !== -1) {
      clearTimeout(this.suggestTimer);
      this.suggestTimer = -1;
    }
    this.suggestLoading = false;
  }

  private clearResults(): void {
    this.tracks = [];
    this.artists = [];
    this.albums = [];
    this.playlists = [];
    this.shows = [];
    this.hasMore = false;
    this.hasSearched = false;
    this.searchError = '';
  }

  private availableKinds(): SearchKind[] {
    const out: SearchKind[] = ['tracks'];
    if (this.store.activeCaps.artist || this.store.activeCaps.search) {
      out.push('artists');
    }
    if (this.store.activeCaps.album || this.store.activeCaps.search) {
      out.push('albums');
    }
    if (this.store.activeCaps.playlist || this.store.activeCaps.playlists || this.store.activeCaps.search) {
      out.push('playlists');
    }
    if (this.store.activeCaps.show || this.store.activeCaps.shows) {
      out.push('shows');
    }
    return out;
  }

  private labelForKind(kind: SearchKind): string {
    if (kind === 'tracks') {
      return I18n.t('search.tracks');
    }
    if (kind === 'artists') {
      return I18n.t('search.artists');
    }
    if (kind === 'albums') {
      return I18n.t('search.albums');
    }
    if (kind === 'playlists') {
      return I18n.t('search.playlists');
    }
    return I18n.t('search.shows');
  }

  private scheduleSuggest(input: string): void {
    if (this.suggestTimer !== -1) {
      clearTimeout(this.suggestTimer);
      this.suggestTimer = -1;
    }
    const q = input.trim();
    if (q.length === 0 || !this.store.activeCaps.suggest) {
      this.suggestions = [];
      this.showSuggestions = false;
      return;
    }
    this.suggestTimer = setTimeout(() => {
      const src = this.store.getActiveSource();
      if (!src) {
        this.suggestLoading = false;
        return;
      }
      this.suggestLoading = true;
      src.suggest(q).then((list: string[]) => {
        if (this.query.trim() === q) {
          this.suggestLoading = false;
        }
        if (this.query.trim() === q && list.length > 0) {
          this.suggestions = list.slice(0, 8);
          this.showSuggestions = true;
        } else {
          this.suggestions = [];
          this.showSuggestions = false;
        }
      }).catch(() => {
        if (this.query.trim() === q) {
          this.suggestLoading = false;
        }
        this.suggestions = [];
        this.showSuggestions = false;
      });
    }, 220);
  }

  private currentOffset(): number {
    if (this.activeKind === 'tracks') {
      return this.tracks.length;
    }
    if (this.activeKind === 'artists') {
      return this.artists.length;
    }
    if (this.activeKind === 'albums') {
      return this.albums.length;
    }
    if (this.activeKind === 'playlists') {
      return this.playlists.length;
    }
    return this.shows.length;
  }

  private runSearch(reset: boolean): void {
    this.cancelSuggestTimer();
    const q = this.query.trim();
    if (q.length === 0) {
      this.clearResults();
      return;
    }
    const src = this.store.getActiveSource();
    if (!src || !this.store.activeCaps.search) {
      this.searchError = I18n.t('search.empty');
      this.hasSearched = true;
      return;
    }

    this.showSuggestions = false;
    const mySerial = ++this.searchSerial;
    const offset = reset ? 0 : this.currentOffset();

    if (reset) {
      this.searching = true;
      this.searchError = '';
      this.store.addSearchHistory(q);
    } else {
      this.loadingMore = true;
    }

    src.search(q, this.activeKind, offset).then((res) => {
      if (mySerial !== this.searchSerial) {
        return;
      }
      if (reset) {
        this.tracks = res.tracks;
        this.artists = res.artists;
        this.albums = res.albums;
        this.playlists = res.playlists;
        this.shows = res.shows;
      } else {
        this.tracks = this.tracks.concat(res.tracks);
        this.artists = this.artists.concat(res.artists);
        this.albums = this.albums.concat(res.albums);
        this.playlists = this.playlists.concat(res.playlists);
        this.shows = this.shows.concat(res.shows);
      }
      this.hasMore = res.more;
      this.hasSearched = true;
      this.searching = false;
      this.loadingMore = false;

      if (this.activeKind === 'tracks' && res.tracks.length > 0) {
        const ids: string[] = [];
        for (let i = 0; i < res.tracks.length; i++) {
          ids.push(res.tracks[i].id);
        }
        this.store.checkLiked(ids);
      }
    }).catch((err: Error) => {
      if (mySerial !== this.searchSerial) {
        return;
      }
      if (reset) {
        this.searchError = err.message;
        this.hasSearched = true;
      } else {
        this.store.showToast(err.message);
      }
      this.searching = false;
      this.loadingMore = false;
    });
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

  private activeResultCount(): number {
    if (this.activeKind === 'tracks') {
      return this.tracks.length;
    }
    if (this.activeKind === 'artists') {
      return this.artists.length;
    }
    if (this.activeKind === 'albums') {
      return this.albums.length;
    }
    if (this.activeKind === 'playlists') {
      return this.playlists.length;
    }
    return this.shows.length;
  }

  build() {
    Column({ space: 12 }) {
      // Title & Search Bar
      Column({ space: 12 }) {
        Column({ space: 2 }) {
          Text(I18n.t('tab.search'))
            .fontSize(ThemeTokens.FONT_HERO)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
          Text(this.activeSourceSubtitle())
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')

        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(18)
            .fontColor([this.searchFocused || this.query.length > 0
              ? $r('app.color.accent_jasmine')
              : $r('app.color.text_tertiary')])
            .margin({ left: 14 })

          TextInput({ text: this.query, placeholder: I18n.t('search.placeholder') })
            .layoutWeight(1)
            .height(46)
            .fontSize(ThemeTokens.FONT_SUBTITLE)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .caretColor($r('app.color.accent_jasmine'))
            .backgroundColor(Color.Transparent)
            .enterKeyType(EnterKeyType.Search)
            .onEditChange((isEditing: boolean) => {
              this.searchFocused = isEditing;
            })
            .onChange((val: string) => {
              this.query = val;
              if (val.trim().length === 0) {
                this.cancelSuggestTimer();
                this.clearResults();
                this.suggestions = [];
                this.showSuggestions = false;
              } else {
                this.scheduleSuggest(val);
              }
            })
            .onSubmit(() => {
              this.runSearch(true);
            })

          if (this.searching || this.suggestLoading) {
            LoadingProgress()
              .width(18)
              .height(18)
              .color($r('app.color.accent_jasmine'))
              .margin({ right: this.query.length > 0 ? 4 : 12 })
          }

          if (this.query.length > 0) {
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(12)
                .fontColor([$r('app.color.text_secondary')])
            }
            .width(28)
            .height(28)
            .backgroundColor($r('app.color.surface_elevated'))
            .margin({ right: 10 })
            .onClick(() => {
              this.cancelSuggestTimer();
              this.query = '';
              this.suggestions = [];
              this.showSuggestions = false;
              this.clearResults();
            })
          }
        }
        .width('100%')
        .height(48)
        .borderRadius(ThemeTokens.RADIUS_PILL)
        .backgroundColor(Color.Transparent)
        .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
        .border({
          width: this.searchFocused ? 1.2 : 0.9,
          color: this.searchFocused
            ? $r('app.color.accent_jasmine')
            : ThemeTokens.glassBorderColor(this.store.isDark)
        })
        .shadow({
          radius: this.searchFocused ? 18 : 14,
          color: ThemeTokens.glassShadowColor(this.store.isDark),
          offsetX: 0,
          offsetY: 5
        })
      }
      .width('100%')
      .padding({
        left: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
        right: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
        top: ThemeTokens.PAGE_PADDING_TOP
      })

      // Debounced suggest dropdown (Floating Liquid Glass card)
      if (this.showSuggestions && this.suggestions.length > 0) {
        Column() {
          Column({ space: 2 }) {
            ForEach(this.suggestions, (s: string, idx: number) => {
              Row({ space: 10 }) {
                SymbolGlyph($r('sys.symbol.magnifyingglass'))
                  .fontSize(14)
                  .fontColor([$r('app.color.accent_jasmine')])
                Text(s)
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontColor($r('app.color.text_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(ThemeTokens.RADIUS_SM)
              .onClick(() => {
                this.query = s;
                this.showSuggestions = false;
                this.runSearch(true);
              })
            }, (s: string, idx: number) => `sug_${idx}_${s}`)
          }
          .width('100%')
          .padding(6)
          .borderRadius(ThemeTokens.RADIUS_LG)
          .backgroundColor(Color.Transparent)
          .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
          .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
          .shadow({
            radius: 24,
            color: ThemeTokens.glassShadowColor(this.store.isDark),
            offsetX: 0,
            offsetY: 8
          })
        }
        .width('100%')
        .padding({
          left: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
          right: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H
        })
      }

      // Capability-aware segmented kind tabs
      if (this.hasSearched || this.query.trim().length > 0) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.availableKinds(), (kind: SearchKind) => {
              if (this.activeKind === kind) {
                Text(this.labelForKind(kind))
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
                    if (this.activeKind !== kind) {
                      this.activeKind = kind;
                      if (this.query.trim().length > 0) {
                        this.runSearch(true);
                      }
                    }
                  })
              } else {
                Text(this.labelForKind(kind))
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_secondary'))
                  .padding({ left: 15, right: 15, top: 7, bottom: 7 })
                  .borderRadius(ThemeTokens.RADIUS_PILL)
                  .backgroundColor(Color.Transparent)
                  .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                  .border({ width: 0.85, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                  .onClick(() => {
                    if (this.activeKind !== kind) {
                      this.activeKind = kind;
                      if (this.query.trim().length > 0) {
                        this.runSearch(true);
                      }
                    }
                  })
              }
            }, (kind: SearchKind) => `sk_${kind}`)
          }
          .padding({
            left: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
            right: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
            top: 2,
            bottom: 4
          })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }

      // Main scrollable body
      Scroll() {
        Column({ space: 16 }) {
          // Recent searches when idle
          if (!this.hasSearched && !this.searching) {
            if (this.store.settings.searchHistory.length > 0) {
              Column({ space: 10 }) {
                Row() {
                  Text(I18n.t('search.recent'))
                    .fontSize(ThemeTokens.FONT_SECTION)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_primary'))
                  Blank()
                  Text(I18n.t('search.clear'))
                    .fontSize(ThemeTokens.FONT_CAPTION)
                    .fontWeight(600)
                    .fontColor($r('app.color.accent_jasmine'))
                    .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                    .borderRadius(ThemeTokens.RADIUS_PILL)
                    .backgroundColor($r('app.color.accent_jasmine_soft'))
                    .onClick(() => {
                      this.store.clearSearchHistory();
                    })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(this.store.settings.searchHistory, (term: string, idx: number) => {
                    Text(term)
                      .fontSize(ThemeTokens.FONT_CAPTION)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                      .margin({ right: 8, bottom: 8 })
                      .borderRadius(ThemeTokens.RADIUS_PILL)
                      .backgroundColor(Color.Transparent)
                      .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                      .border({ width: 0.85, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                      .shadow({
                        radius: 10,
                        color: ThemeTokens.glassShadowColor(this.store.isDark),
                        offsetX: 0,
                        offsetY: 3
                      })
                      .onClick(() => {
                        this.query = term;
                        this.runSearch(true);
                      })
                  }, (term: string, idx: number) => `hist_${idx}_${term}`)
                }
                .width('100%')
              }
              .width('100%')
            } else {
              Column({ space: 12 }) {
                Stack({ alignContent: Alignment.Center }) {
                  SymbolGlyph($r('sys.symbol.magnifyingglass'))
                    .fontSize(24)
                    .fontColor([$r('app.color.text_secondary')])
                }
                .width(52)
                .height(52)
                .borderRadius(ThemeTokens.RADIUS_MD)
                .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
                .border({ width: 0.6, color: ThemeTokens.rimBorderColor(this.store.isDark) })

                Text(I18n.t('search.idleHint'))
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontColor($r('app.color.text_secondary'))
                  .textAlign(TextAlign.Center)
                  .lineHeight(21)
              }
              .width('100%')
              .padding({ left: 24, right: 24, top: 36, bottom: 36 })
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
          } else if (this.searching) {
            Column({ space: 10 }) {
              LoadingProgress()
                .width(38)
                .height(38)
                .color($r('app.color.accent_jasmine'))
              Text(I18n.t('common.loading'))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .padding({ top: 56, bottom: 56 })
            .alignItems(HorizontalAlign.Center)
          } else if (this.searchError.length > 0) {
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

              Text(this.searchError)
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
              .onClick(() => this.runSearch(true))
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
          } else if (this.activeResultCount() === 0) {
            Column({ space: 12 }) {
              Stack({ alignContent: Alignment.Center }) {
                SymbolGlyph($r('sys.symbol.magnifyingglass'))
                  .fontSize(24)
                  .fontColor([$r('app.color.text_tertiary')])
              }
              .width(52)
              .height(52)
              .borderRadius(ThemeTokens.RADIUS_MD)
              .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
              .border({ width: 0.6, color: ThemeTokens.rimBorderColor(this.store.isDark) })

              Text(I18n.t('search.empty'))
                .fontSize(ThemeTokens.FONT_BODY)
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .padding({ left: 24, right: 24, top: 40, bottom: 40 })
            .borderRadius(ThemeTokens.RADIUS_LG)
            .backgroundColor($r('app.color.surface_card'))
            .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
            .alignItems(HorizontalAlign.Center)
          } else {
            // Active kind results
            if (this.activeKind === 'tracks') {
              Column({ space: 2 }) {
                ForEach(this.tracks, (t: Track, idx: number) => {
                  TrackRow({
                    track: t,
                    onTap: () => {
                      this.store.playTracks(this.tracks, idx);
                    }
                  })
                }, (t: Track, idx: number) => `st_${idx}_${t.id}`)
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
            } else if (this.activeKind === 'artists') {
              Grid() {
                ForEach(this.artists, (ar: Artist, idx: number) => {
                  GridItem() {
                    ArtistAvatarCard({
                      artist: ar,
                      avatarSize: Math.min(126, this.cardWidthForGrid() - 8),
                      onTap: () => {
                        this.store.pushDetail({
                          kind: 'artist',
                          id: ar.id,
                          title: ar.name
                        });
                      }
                    })
                  }
                }, (ar: Artist, idx: number) => `sar_${idx}_${ar.id}`)
              }
              .columnsTemplate(this.gridTemplate())
              .columnsGap(14)
              .rowsGap(18)
              .width('100%')
            } else if (this.activeKind === 'albums') {
              Grid() {
                ForEach(this.albums, (al: Album, idx: number) => {
                  GridItem() {
                    AlbumCard({
                      album: al,
                      cardWidth: this.cardWidthForGrid(),
                      onTap: () => {
                        this.store.pushDetail({
                          kind: 'album',
                          id: al.id,
                          title: al.name
                        });
                      }
                    })
                  }
                }, (al: Album, idx: number) => `sal_${idx}_${al.id}`)
              }
              .columnsTemplate(this.gridTemplate())
              .columnsGap(14)
              .rowsGap(18)
              .width('100%')
            } else if (this.activeKind === 'playlists') {
              Grid() {
                ForEach(this.playlists, (pl: Playlist, idx: number) => {
                  GridItem() {
                    PlaylistCard({
                      playlist: pl,
                      cardWidth: this.cardWidthForGrid(),
                      onTap: () => {
                        this.store.pushDetail({
                          kind: 'playlist',
                          id: pl.id,
                          title: pl.name
                        });
                      }
                    })
                  }
                }, (pl: Playlist, idx: number) => `spl_${idx}_${pl.id}`)
              }
              .columnsTemplate(this.gridTemplate())
              .columnsGap(14)
              .rowsGap(18)
              .width('100%')
            } else {
              Grid() {
                ForEach(this.shows, (sh: Show, idx: number) => {
                  GridItem() {
                    ShowCard({
                      show: sh,
                      cardWidth: this.cardWidthForGrid(),
                      onTap: () => {
                        this.store.pushDetail({
                          kind: 'show',
                          id: sh.id,
                          title: sh.name
                        });
                      }
                    })
                  }
                }, (sh: Show, idx: number) => `ssh_${idx}_${sh.id}`)
              }
              .columnsTemplate(this.gridTemplate())
              .columnsGap(14)
              .rowsGap(18)
              .width('100%')
            }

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
                  .onClick(() => this.runSearch(false))
                }
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .padding({ top: 10, bottom: 8 })
            }
          }
        }
        .width('100%')
        .padding({
          left: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
          right: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
          bottom: this.bottomInset
        })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .onScrollEdge((edge: Edge) => {
        if (edge === Edge.Bottom && this.hasSearched && this.hasMore && !this.searching && !this.loadingMore) {
          this.runSearch(false);
        }
      })
    }
    .width('100%')
    .height('100%')
  }
}
