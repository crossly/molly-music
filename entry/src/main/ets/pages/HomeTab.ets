import {
  Album,
  Artist,
  BrowseLink,
  Playlist,
  Section,
  Show,
  SourceInfo,
  Station,
  Track
} from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { CoverArt } from '../components/CoverArt';
import { TrackRow } from '../components/TrackRow';
import {
  AlbumCard,
  ArtistAvatarCard,
  DailyFeatureCard,
  PlaylistCard,
  ShowCard,
  StationCard
} from '../components/MediaCards';

@ComponentV2
export struct HomeTab {
  @Param isWide: boolean = false;
  @Param hasExpandedSidebar: boolean = false;
  @Param bottomInset: number = 140;

  @Local importingLocal: boolean = false;
  @Local openMenu: 'none' | 'source' | 'account' = 'none';

  private store: AppStore = AppStore.instance();

  aboutToDisappear(): void {
    this.openMenu = 'none';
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

  private toggleMenu(target: 'source' | 'account'): void {
    this.animateUI(() => {
      this.openMenu = this.openMenu === target ? 'none' : target;
    });
  }

  private closeMenu(): void {
    if (this.openMenu === 'none') {
      return;
    }
    this.animateUI(() => {
      this.openMenu = 'none';
    });
  }

  private handleImportLocal(): void {
    if (this.importingLocal) {
      return;
    }
    this.importingLocal = true;
    this.store.importLocalAudio().then(() => {
      this.importingLocal = false;
    }).catch(() => {
      this.importingLocal = false;
    });
  }

  private greetingText(): string {
    const hr = new Date().getHours();
    if (hr < 12) {
      return I18n.t('home.greeting.morning');
    }
    if (hr < 18) {
      return I18n.t('home.greeting.afternoon');
    }
    return I18n.t('home.greeting.evening');
  }

  private activeSourceName(): string {
    const src = this.store.getActiveSource();
    if (src) {
      return src.info().name;
    }
    if (this.store.snapshotSourceName.length > 0) {
      return this.store.snapshotSourceName;
    }
    return I18n.t('app.name');
  }

  private enabledSources(): SourceInfo[] {
    const out: SourceInfo[] = [];
    for (let i = 0; i < this.store.sources.length; i++) {
      if (this.store.sources[i].enabled) {
        out.push(this.store.sources[i]);
      }
    }
    return out;
  }

  private hasHomeSections(): boolean {
    return this.store.homeBrowse !== null && this.store.homeBrowse.sections.length > 0;
  }

  private fallbackPlaylists(): Playlist[] {
    const out: Playlist[] = [];
    for (let i = 0; i < this.store.myPlaylists.length; i++) {
      out.push(this.store.myPlaylists[i]);
    }
    for (let i = 0; i < this.store.savedPlaylists.length; i++) {
      out.push(this.store.savedPlaylists[i]);
    }
    return out;
  }

  @Builder
  PopoverMenuRow(label: string, onSelect: () => void, icon?: Resource, isDanger: boolean = false, isSelected: boolean = false) {
    Row({ space: 10 }) {
      if (icon !== undefined) {
        SymbolGlyph(icon)
          .fontSize(15)
          .fontColor([isDanger
            ? $r('app.color.accent_rose')
            : (isSelected ? $r('app.color.accent_jasmine') : $r('app.color.text_primary'))])
      } else {
        Column()
          .width(15)
          .height(15)
      }
      Text(label)
        .fontSize(ThemeTokens.FONT_BODY)
        .fontWeight(isSelected ? 600 : FontWeight.Medium)
        .fontColor(isDanger
          ? $r('app.color.accent_rose')
          : (isSelected ? $r('app.color.accent_jasmine') : $r('app.color.text_primary')))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .borderRadius(ThemeTokens.RADIUS_SM)
    .onClick(() => {
      this.openMenu = 'none';
      onSelect();
    })
  }

  @Builder
  SourcePopoverOverlay() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#12000000')
        .onClick(() => this.closeMenu())

      Column({ space: 2 }) {
        ForEach(this.enabledSources(), (src: SourceInfo, idx: number) => {
          Column() {
            if (idx > 0) {
              Divider().color($r('app.color.divider_subtle')).margin({ left: 38, right: 10 })
            }
            this.PopoverMenuRow(
              src.name,
              () => {
                this.store.switchSource(src.id);
              },
              src.id === this.store.activeSourceId ? $r('sys.symbol.checkmark_circle_fill') : undefined,
              false,
              src.id === this.store.activeSourceId
            )
          }
          .width('100%')
        }, (src: SourceInfo) => `src_menu_${src.id}`)

        Divider().color($r('app.color.divider_subtle')).margin({ left: 38, right: 10 })
        this.PopoverMenuRow(
          I18n.t('home.openPlugins'),
          () => {
            this.store.setTab('plugins');
          },
          $r('sys.symbol.square_grid_2x2')
        )
      }
      .width(216)
      .padding(6)
      .margin({
        top: ThemeTokens.PAGE_PADDING_TOP + 50,
        right: (this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H) + 88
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
  AccountPopoverOverlay() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#12000000')
        .onClick(() => this.closeMenu())

      Column({ space: 2 }) {
        if (this.store.account !== null) {
          Text(this.store.account.name)
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontWeight(600)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          Divider().color($r('app.color.divider_subtle')).margin({ left: 10, right: 10 })
          if (this.store.account.page && this.store.account.page.length > 0 && this.store.activeCaps.browse) {
            this.PopoverMenuRow(
              I18n.t('account.myPage'),
              () => {
                this.store.pushDetail({
                  kind: 'browse',
                  id: this.store.account!.page!,
                  title: this.store.account!.name
                });
              },
              $r('sys.symbol.person')
            )
            if (this.store.activeCaps.signOut) {
              Divider().color($r('app.color.divider_subtle')).margin({ left: 38, right: 10 })
            }
          }
          if (this.store.activeCaps.signOut) {
            this.PopoverMenuRow(
              I18n.t('account.signOut'),
              () => {
                this.store.openConfirmModal(
                  I18n.t('account.signOut'),
                  I18n.t('account.signOutConfirm'),
                  I18n.t('account.signOut'),
                  async () => {
                    await this.store.signOutActive();
                  },
                  'signOut',
                  true
                );
              },
              $r('sys.symbol.xmark'),
              true
            )
          }
        } else if (this.store.activeCaps.signIn) {
          this.PopoverMenuRow(
            I18n.t('account.signIn'),
            () => {
              this.store.startSignIn();
            },
            $r('sys.symbol.person')
          )
        } else {
          this.PopoverMenuRow(
            I18n.t('tab.plugins'),
            () => {
              this.store.setTab('plugins');
            },
            $r('sys.symbol.square_grid_2x2')
          )
        }
      }
      .width(204)
      .padding(6)
      .margin({
        top: ThemeTokens.PAGE_PADDING_TOP + 50,
        right: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H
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
  SectionHeader(title: string, morePage?: string, sectionForTracks?: Section) {
    Row() {
      Text(title)
        .fontSize(ThemeTokens.FONT_SECTION)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      if (morePage && morePage.length > 0 && this.store.activeCaps.browse) {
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
            id: morePage,
            title: title
          });
        })
      } else if (sectionForTracks && sectionForTracks.tracks && sectionForTracks.tracks.length > 6) {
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
            kind: 'section',
            id: title,
            title: sectionForTracks.pageTitle ?? title,
            subtitle: sectionForTracks.subtitle,
            tracks: sectionForTracks.tracks
          });
        })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  BrowseSectionView(sec: Section, idx: number) {
    if (idx === 0 && sec.tracks && sec.tracks.length > 0) {
      DailyFeatureCard({
        section: sec,
        onPlayAll: () => {
          this.store.playTracks(sec.tracks!, 0);
        },
        onOpenAll: () => {
          this.store.pushDetail({
            kind: 'section',
            id: `daily_${idx}`,
            title: sec.pageTitle ?? sec.title ?? I18n.t('nav.home'),
            subtitle: sec.subtitle,
            tracks: sec.tracks
          });
        }
      })
    } else {
      Column({ space: 12 }) {
        if (sec.title && sec.title.length > 0) {
          this.SectionHeader(sec.title, sec.morePage, sec)
        }

        if (sec.tracks && sec.tracks.length > 0) {
          Column({ space: 2 }) {
            ForEach(sec.tracks.slice(0, 6), (t: Track, ti: number) => {
              TrackRow({
                track: t,
                onTap: () => {
                  this.store.playTracks(sec.tracks!, ti);
                }
              })
            }, (t: Track, ti: number) => `hs_t_${idx}_${ti}_${t.id}`)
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
          Scroll() {
            Row({ space: 14 }) {
              ForEach(sec.playlists, (pl: Playlist, pi: number) => {
                PlaylistCard({
                  playlist: pl,
                  onTap: () => {
                    this.store.pushDetail({
                      kind: 'playlist',
                      id: pl.id,
                      title: pl.name
                    });
                  }
                })
              }, (pl: Playlist, pi: number) => `hs_pl_${idx}_${pi}_${pl.id}`)
            }
            .padding({ right: 12 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        if (sec.albums && sec.albums.length > 0) {
          Scroll() {
            Row({ space: 14 }) {
              ForEach(sec.albums, (al: Album, ai: number) => {
                AlbumCard({
                  album: al,
                  onTap: () => {
                    this.store.pushDetail({
                      kind: 'album',
                      id: al.id,
                      title: al.name
                    });
                  }
                })
              }, (al: Album, ai: number) => `hs_al_${idx}_${ai}_${al.id}`)
            }
            .padding({ right: 12 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        if (sec.artists && sec.artists.length > 0) {
          Scroll() {
            Row({ space: 16 }) {
              ForEach(sec.artists, (ar: Artist, ari: number) => {
                ArtistAvatarCard({
                  artist: ar,
                  onTap: () => {
                    this.store.pushDetail({
                      kind: 'artist',
                      id: ar.id,
                      title: ar.name
                    });
                  }
                })
              }, (ar: Artist, ari: number) => `hs_ar_${idx}_${ari}_${ar.id}`)
            }
            .padding({ right: 12 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        if (sec.shows && sec.shows.length > 0) {
          Scroll() {
            Row({ space: 14 }) {
              ForEach(sec.shows, (sh: Show, si: number) => {
                ShowCard({
                  show: sh,
                  onTap: () => {
                    this.store.pushDetail({
                      kind: 'show',
                      id: sh.id,
                      title: sh.name
                    });
                  }
                })
              }, (sh: Show, si: number) => `hs_sh_${idx}_${si}_${sh.id}`)
            }
            .padding({ right: 12 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        if (sec.stations && sec.stations.length > 0) {
          Scroll() {
            Row({ space: 12 }) {
              ForEach(sec.stations, (st: Station, sti: number) => {
                StationCard({
                  station: st,
                  cardWidth: 236,
                  compact: true,
                  onTap: () => {
                    this.store.startRadio(st);
                  }
                })
              }, (st: Station, sti: number) => `hs_st_${idx}_${sti}_${st.id}`)
            }
            .padding({ right: 12 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        if (sec.links && sec.links.length > 0) {
          Scroll() {
            Row({ space: 12 }) {
              ForEach(sec.links, (lnk: BrowseLink, li: number) => {
                Row({ space: 10 }) {
                  if (lnk.imageUrl && lnk.imageUrl.length > 0) {
                    CoverArt({
                      url: lnk.imageUrl,
                      artSize: 44,
                      radius: ThemeTokens.RADIUS_SM,
                      fallbackSeed: lnk.title
                    })
                  }
                  Column({ space: 2 }) {
                    Text(lnk.title)
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(600)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (lnk.subtitle && lnk.subtitle.length > 0) {
                      Text(lnk.subtitle)
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontColor($r('app.color.text_secondary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .alignItems(HorizontalAlign.Start)

                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(14)
                    .fontColor([$r('app.color.text_tertiary')])
                }
                .padding({ left: 12, right: 14, top: 10, bottom: 10 })
                .borderRadius(ThemeTokens.RADIUS_LG)
                .backgroundColor($r('app.color.surface_card'))
                .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
                .shadow({
                  radius: 14,
                  color: ThemeTokens.glassShadowColor(this.store.isDark),
                  offsetX: 0,
                  offsetY: 4
                })
                .onClick(() => {
                  this.store.pushDetail({
                    kind: 'browse',
                    id: lnk.page,
                    title: lnk.title
                  });
                })
              }, (lnk: BrowseLink, li: number) => `hs_lnk_${idx}_${li}_${lnk.page}`)
            }
            .padding({ right: 12 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .align(Alignment.Start)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        if (sec.empty && sec.empty.length > 0 &&
          (!sec.tracks || sec.tracks.length === 0) &&
          (!sec.playlists || sec.playlists.length === 0) &&
          (!sec.albums || sec.albums.length === 0)) {
          Text(sec.empty)
            .fontSize(ThemeTokens.FONT_BODY)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .padding(14)
            .borderRadius(ThemeTokens.RADIUS_MD)
            .backgroundColor($r('app.color.surface_card'))
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Scroll() {
        Column({ space: 20 }) {
          // Greeting & Source/Account Header
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(this.greetingText())
                .fontSize(ThemeTokens.FONT_HERO)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
              Text(I18n.t('app.subtitle'))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_tertiary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (!this.hasExpandedSidebar) {
              // Liquid Glass Source Switcher Pill on phone & compact side-rail mode
              Row({ space: 6 }) {
                Column()
                  .width(7)
                  .height(7)
                  .borderRadius(4)
                  .backgroundColor(ThemeTokens.ONLINE_GREEN)
                Text(this.activeSourceName())
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontWeight(600)
                  .fontColor($r('app.color.text_primary'))
                  .maxLines(1)
                  .constraintSize({ maxWidth: 112 })
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(12)
                  .fontColor([$r('app.color.text_secondary')])
              }
              .height(38)
              .padding({ left: 12, right: 10 })
              .borderRadius(ThemeTokens.RADIUS_PILL)
              .backgroundColor(Color.Transparent)
              .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
              .border({
                width: 0.9,
                color: this.openMenu === 'source'
                  ? ThemeTokens.accentBorderColor(this.store.isDark)
                  : ThemeTokens.glassBorderColor(this.store.isDark)
              })
              .shadow({
                radius: 14,
                color: ThemeTokens.glassShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 4
              })
              .onClick(() => this.toggleMenu('source'))
            }

            Button({ type: ButtonType.Circle }) {
              if (this.store.homeLoading) {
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
            .enabled(!this.store.homeLoading)
            .onClick(() => {
              this.store.refreshHome(true);
            })

            if (!this.hasExpandedSidebar) {
              Stack({ alignContent: Alignment.Center }) {
                if (this.store.account && this.store.account.imageUrl) {
                  CoverArt({
                    url: this.store.account.imageUrl,
                    artSize: 36,
                    circular: true,
                    fallbackSeed: this.store.account.name,
                    fallbackIcon: $r('sys.symbol.person')
                  })
                } else {
                  SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
                    .fontSize(24)
                    .fontColor([this.store.account
                      ? $r('app.color.accent_jasmine')
                      : $r('app.color.text_secondary')])
                }
              }
              .width(38)
              .height(38)
              .borderRadius(19)
              .clip(true)
              .backgroundColor(Color.Transparent)
              .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
              .border({
                width: 0.9,
                color: this.openMenu === 'account'
                  ? ThemeTokens.accentBorderColor(this.store.isDark)
                  : ThemeTokens.glassBorderColor(this.store.isDark)
              })
              .shadow({
                radius: 14,
                color: ThemeTokens.glassShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 4
              })
              .onClick(() => this.toggleMenu('account'))
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          // Sign-in or Setup Frosted Glass Banner
          if (this.store.needsSignIn || this.store.needsSetup) {
            Row({ space: 12 }) {
              Stack({ alignContent: Alignment.Center }) {
                SymbolGlyph(this.store.needsSignIn
                  ? $r('sys.symbol.person')
                  : $r('sys.symbol.gearshape'))
                  .fontSize(18)
                  .fontColor([$r('app.color.accent_jasmine')])
              }
              .width(38)
              .height(38)
              .borderRadius(ThemeTokens.RADIUS_SM)
              .backgroundColor($r('app.color.accent_jasmine_soft'))
              .border({ width: 0.6, color: ThemeTokens.accentBorderColor(this.store.isDark) })

              Column({ space: 3 }) {
                Text(this.store.needsSignIn ? I18n.t('account.needsSignIn') : I18n.t('account.needsSetup'))
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontWeight(600)
                  .fontColor($r('app.color.text_primary'))
                if (this.store.setupReason.length > 0) {
                  Text(this.store.setupReason)
                    .fontSize(ThemeTokens.FONT_CAPTION)
                    .fontColor($r('app.color.text_secondary'))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Button({ type: ButtonType.Capsule }) {
                Text(this.store.needsSignIn ? I18n.t('account.signIn') : I18n.t('plugins.settings'))
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontWeight(600)
                  .fontColor('#FFFFFF')
                  .padding({ left: 15, right: 15, top: 8, bottom: 8 })
              }
              .backgroundColor($r('app.color.accent_jasmine'))
              .shadow({
                radius: 12,
                color: ThemeTokens.accentShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 4
              })
              .onClick(() => {
                if (this.store.needsSignIn) {
                  this.store.startSignIn();
                } else {
                  this.store.setTab('plugins');
                }
              })
            }
            .width('100%')
            .padding(14)
            .borderRadius(ThemeTokens.RADIUS_LG)
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
            .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .shadow({
              radius: 20,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 6
            })
          }

          // Inline Error Banner when cached sections exist but refresh failed
          if (this.store.homeError.length > 0 && this.hasHomeSections()) {
            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
                .fontSize(16)
                .fontColor([$r('app.color.accent_rose')])
              Text(this.store.homeError)
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontColor($r('app.color.text_secondary'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Button({ type: ButtonType.Capsule }) {
                Text(I18n.t('common.retry'))
                  .fontSize(ThemeTokens.FONT_MICRO)
                  .fontWeight(600)
                  .fontColor($r('app.color.accent_jasmine'))
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              }
              .backgroundColor($r('app.color.accent_jasmine_soft'))
              .onClick(() => this.store.refreshHome(true))
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .borderRadius(ThemeTokens.RADIUS_MD)
            .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))
            .border({ width: 0.7, color: ThemeTokens.statusDangerBorder(this.store.isDark) })
          }

          // Background refresh native loading indicator when cached sections are already visible
          if (this.store.homeLoading && this.hasHomeSections()) {
            Row({ space: 8 }) {
              LoadingProgress()
                .width(18)
                .height(18)
                .color($r('app.color.accent_jasmine'))
              Text(I18n.t('common.loading'))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontColor($r('app.color.text_secondary'))
            }
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(ThemeTokens.RADIUS_PILL)
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
            .border({ width: 0.8, color: ThemeTokens.glassBorderColor(this.store.isDark) })
          }

          // Loading / Error states
          if ((!this.store.ready || this.store.homeLoading) && !this.hasHomeSections()) {
            Column({ space: 12 }) {
              LoadingProgress()
                .width(38)
                .height(38)
                .color($r('app.color.accent_jasmine'))
              Text(I18n.t('common.loading'))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .padding({ top: 64, bottom: 64 })
            .alignItems(HorizontalAlign.Center)
          } else if (this.store.homeError.length > 0 && !this.hasHomeSections()) {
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

              Text(this.store.homeError)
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
              .onClick(() => this.store.refreshHome(true))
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

          // Dynamic plugin Home Browse sections
          if (this.hasHomeSections()) {
            ForEach(this.store.homeBrowse!.sections, (sec: Section, idx: number) => {
              this.BrowseSectionView(sec, idx)
            }, (sec: Section, idx: number) => `home_sec_${idx}_${sec.title ?? 'untitled'}`)
          }

          // Fallback Recent & Playlists when homeBrowse is absent or supplementing
          if (!this.hasHomeSections() && this.store.recentTracks.length > 0) {
            Column({ space: 10 }) {
              this.SectionHeader(I18n.t('home.recent'))
              Column({ space: 2 }) {
                ForEach(this.store.recentTracks.slice(0, 8), (t: Track, idx: number) => {
                  TrackRow({
                    track: t,
                    onTap: () => {
                      this.store.playTracks(this.store.recentTracks, idx);
                    }
                  })
                }, (t: Track, idx: number) => `recent_${idx}_${t.id}`)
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
            .width('100%')
          }

          if (!this.hasHomeSections() && this.fallbackPlaylists().length > 0) {
            Column({ space: 12 }) {
              this.SectionHeader(I18n.t('home.playlists'))
              Scroll() {
                Row({ space: 14 }) {
                  ForEach(this.fallbackPlaylists(), (pl: Playlist, pi: number) => {
                    PlaylistCard({
                      playlist: pl,
                      onTap: () => {
                        this.store.pushDetail({
                          kind: 'playlist',
                          id: pl.id,
                          title: pl.name
                        });
                      }
                    })
                  }, (pl: Playlist, pi: number) => `fb_pl_${pi}_${pl.id}`)
                }
                .padding({ right: 12 })
              }
              .scrollable(ScrollDirection.Horizontal)
              .align(Alignment.Start)
              .scrollBar(BarState.Off)
              .width('100%')
            }
            .width('100%')
          }

          // Welcoming onboarding empty state
          if (this.store.ready && !this.store.homeLoading && !this.hasHomeSections() &&
            this.store.recentTracks.length === 0 && this.fallbackPlaylists().length === 0 &&
            this.store.homeError.length === 0) {
            Column({ space: 14 }) {
              Stack({ alignContent: Alignment.Center }) {
                SymbolGlyph($r('sys.symbol.music_fill'))
                  .fontSize(32)
                  .fontColor([$r('app.color.accent_jasmine')])
              }
              .width(68)
              .height(68)
              .borderRadius(34)
              .backgroundColor($r('app.color.accent_jasmine_soft'))
              .border({ width: 0.8, color: ThemeTokens.accentBorderColor(this.store.isDark) })

              Text(I18n.t('home.emptyTitle'))
                .fontSize(ThemeTokens.FONT_TITLE)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))

              Text(I18n.t('home.emptyDesc'))
                .fontSize(ThemeTokens.FONT_BODY)
                .fontColor($r('app.color.text_secondary'))
                .textAlign(TextAlign.Center)
                .lineHeight(22)

              Row({ space: 12 }) {
                Button({ type: ButtonType.Capsule }) {
                  Text(I18n.t('home.openPlugins'))
                    .fontSize(ThemeTokens.FONT_BODY)
                    .fontWeight(600)
                    .fontColor('#FFFFFF')
                    .padding({ left: 18, right: 18, top: 10, bottom: 10 })
                }
                .backgroundColor($r('app.color.accent_jasmine'))
                .shadow({
                  radius: 12,
                  color: ThemeTokens.accentShadowColor(this.store.isDark),
                  offsetX: 0,
                  offsetY: 4
                })
                .onClick(() => this.store.setTab('plugins'))

                Button({ type: ButtonType.Capsule }) {
                  Row({ space: 6 }) {
                    if (this.importingLocal) {
                      LoadingProgress()
                        .width(14)
                        .height(14)
                        .color($r('app.color.accent_jasmine'))
                    }
                    Text(I18n.t('home.importLocal'))
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                  }
                  .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                }
                .backgroundColor(Color.Transparent)
                .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                .enabled(!this.importingLocal)
                .onClick(() => this.handleImportLocal())
              }
              .margin({ top: 6 })
            }
            .width('100%')
            .padding(30)
            .borderRadius(ThemeTokens.RADIUS_XL)
            .backgroundColor($r('app.color.surface_card'))
            .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
            .shadow({
              radius: 18,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 6
            })
            .alignItems(HorizontalAlign.Center)
          }
        }
        .width('100%')
        .padding({
          left: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
          right: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
          top: ThemeTokens.PAGE_PADDING_TOP,
          bottom: this.bottomInset
        })
      }
      .width('100%')
      .height('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      if (this.openMenu === 'source') {
        this.SourcePopoverOverlay()
      } else if (this.openMenu === 'account') {
        this.AccountPopoverOverlay()
      }
    }
    .width('100%')
    .height('100%')
  }
}
