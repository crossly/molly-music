import { NavItem, Playlist } from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { BreakpointSystem } from '../common/BreakpointSystem';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { CoverArt } from '../components/CoverArt';
import { PlaylistCard } from '../components/MediaCards';
import { WindowInsets } from '../components/WindowInsets';

interface ShortcutTile {
  key: string;
  title: string;
  icon: Resource;
  isBrandTint: boolean;
  kind: 'liked' | 'savedAlbums' | 'stations' | 'shows' | 'browse';
  pageId: string;
}

@ComponentV2
export struct LibraryTab {
  @Param isWide: boolean = false;
  @Param bottomInset: number = 140;

  @Local showCreateModal: boolean = false;
  @Local newPlaylistName: string = '';
  @Local renameTarget: Playlist | null = null;
  @Local renameDraft: string = '';
  @Local deleteTarget: Playlist | null = null;
  @Local menuPlaylist: Playlist | null = null;
  @Local busy: boolean = false;
  @Local importingLocal: boolean = false;

  private store: AppStore = AppStore.instance();
  private insets: WindowInsets = WindowInsets.connect();

  aboutToDisappear(): void {
    this.menuPlaylist = null;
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

  private openPlaylistMenu(pl: Playlist): void {
    this.animateUI(() => {
      this.menuPlaylist = pl;
    });
  }

  private closePlaylistMenu(): void {
    if (this.menuPlaylist === null) {
      return;
    }
    this.animateUI(() => {
      this.menuPlaylist = null;
    });
  }

  private isLocalSourceActive(): boolean {
    const src = this.store.getActiveSource();
    return src !== null && src.info().isLocal;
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

  private shortcutTiles(): ShortcutTile[] {
    const tiles: ShortcutTile[] = [];
    if (this.store.activeCaps.liked) {
      tiles.push({
        key: 'liked',
        title: I18n.t('nav.liked'),
        icon: $r('sys.symbol.heart_fill'),
        isBrandTint: true,
        kind: 'liked',
        pageId: 'liked'
      });
    }
    if (this.store.activeCaps.savedAlbums) {
      tiles.push({
        key: 'savedAlbums',
        title: I18n.t('nav.savedAlbums'),
        icon: $r('sys.symbol.opticaldisc'),
        isBrandTint: false,
        kind: 'savedAlbums',
        pageId: 'savedAlbums'
      });
    }
    if (this.store.activeCaps.stations) {
      tiles.push({
        key: 'stations',
        title: I18n.t('nav.stations'),
        icon: $r('sys.symbol.dot_radiowaves_left_and_right'),
        isBrandTint: false,
        kind: 'stations',
        pageId: 'stations'
      });
    }
    if (this.store.activeCaps.shows) {
      tiles.push({
        key: 'shows',
        title: I18n.t('nav.shows'),
        icon: $r('sys.symbol.music_mic'),
        isBrandTint: false,
        kind: 'shows',
        pageId: 'shows'
      });
    }

    // Custom plugin Browse navigation items
    const src = this.store.getActiveSource();
    if (src && this.store.activeCaps.browse) {
      const nav: NavItem[] = src.info().navigation;
      for (let i = 0; i < nav.length; i++) {
        const item = nav[i];
        if (item.page && item.page.length > 0 && !item.builtin) {
          tiles.push({
            key: `nav_${i}_${item.page}`,
            title: item.title ?? item.page,
            icon: $r('sys.symbol.square_grid_2x2'),
            isBrandTint: false,
            kind: 'browse',
            pageId: item.page
          });
        }
      }
    }
    return tiles;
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

  private hasActiveModal(): boolean {
    return this.showCreateModal || this.renameTarget !== null || this.deleteTarget !== null;
  }

  private dismissActiveModal(): void {
    this.showCreateModal = false;
    this.renameTarget = null;
    this.deleteTarget = null;
  }

  private submitCreatePlaylist(): void {
    const name = this.newPlaylistName.trim();
    if (name.length === 0 || this.busy) {
      return;
    }
    this.busy = true;
    this.store.createPlaylist(name).then((created: Playlist | null) => {
      this.busy = false;
      if (created !== null) {
        this.newPlaylistName = '';
        this.showCreateModal = false;
        this.store.showToast(I18n.t('common.done'));
      }
    }).catch((err: Error) => {
      this.busy = false;
      this.store.showToast(err.message);
    });
  }

  private submitRenamePlaylist(): void {
    const target = this.renameTarget;
    const name = this.renameDraft.trim();
    if (!target || name.length === 0 || this.busy) {
      return;
    }
    this.busy = true;
    this.store.renamePlaylist(target.id, name).then((ok: boolean) => {
      this.busy = false;
      if (ok) {
        this.renameTarget = null;
        this.renameDraft = '';
        this.store.showToast(I18n.t('common.done'));
      }
    }).catch((err: Error) => {
      this.busy = false;
      this.store.showToast(err.message);
    });
  }

  private confirmDeletePlaylist(): void {
    const target = this.deleteTarget;
    if (!target || this.busy) {
      return;
    }
    this.busy = true;
    this.store.deletePlaylist(target.id).then((ok: boolean) => {
      this.busy = false;
      if (ok) {
        this.deleteTarget = null;
        this.store.showToast(I18n.t('common.done'));
      }
    }).catch((err: Error) => {
      this.busy = false;
      this.store.showToast(err.message);
    });
  }

  @Builder
  PlaylistActionRow(icon: Resource, label: string, onSelect: () => void, isDanger: boolean = false) {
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
    .padding({ left: 14, right: 14, top: 13, bottom: 13 })
    .borderRadius(ThemeTokens.RADIUS_SM)
    .onClick(() => {
      onSelect();
    })
  }

  @Builder
  PlaylistActionPopoverOverlay() {
    if (this.menuPlaylist !== null) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => this.closePlaylistMenu())

        Column({ space: 2 }) {
          Text(this.menuPlaylist!.name)
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontWeight(600)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          Divider().color($r('app.color.divider_subtle')).margin({ left: 10, right: 10 })

          if (this.store.activeCaps.renamePlaylist && !this.menuPlaylist!.fixed) {
            this.PlaylistActionRow(
              $r('sys.symbol.gearshape'),
              I18n.t('playlist.rename'),
              () => {
                const target = this.menuPlaylist;
                this.menuPlaylist = null;
                if (target !== null) {
                  this.showCreateModal = false;
                  this.deleteTarget = null;
                  this.renameTarget = target;
                  this.renameDraft = target.name;
                }
              }
            )
            if (this.store.activeCaps.deletePlaylist) {
              Divider().color($r('app.color.divider_subtle')).margin({ left: 38, right: 10 })
            }
          }

          if (this.store.activeCaps.deletePlaylist && !this.menuPlaylist!.fixed) {
            this.PlaylistActionRow(
              $r('sys.symbol.trash'),
              I18n.t('playlist.delete'),
              () => {
                const target = this.menuPlaylist;
                this.menuPlaylist = null;
                if (target !== null) {
                  this.showCreateModal = false;
                  this.renameTarget = null;
                  this.deleteTarget = target;
                }
              },
              true
            )
          }

          Divider().color($r('app.color.divider_subtle')).margin({ left: 10, right: 10 })
          Row() {
            Text(I18n.t('common.cancel'))
              .fontSize(ThemeTokens.FONT_BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 12, bottom: 12 })
          .borderRadius(ThemeTokens.RADIUS_SM)
          .onClick(() => this.closePlaylistMenu())
        }
        .width('82%')
        .constraintSize({ maxWidth: 320 })
        .padding(6)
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
  }

  @Builder
  ActiveModalOverlay() {
    if (this.showCreateModal) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            if (!this.busy) {
              this.showCreateModal = false;
            }
          })

        Column({ space: 16 }) {
          Text(I18n.t('playlist.new'))
            .fontSize(ThemeTokens.FONT_SECTION)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .width('100%')

          TextInput({ text: this.newPlaylistName, placeholder: I18n.t('playlist.namePlaceholder') })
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
              this.newPlaylistName = val;
            })
            .onSubmit(() => this.submitCreatePlaylist())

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
            .enabled(!this.busy)
            .onClick(() => {
              this.showCreateModal = false;
            })

            Button({ type: ButtonType.Capsule }) {
              Row({ space: 6 }) {
                if (this.busy) {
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
            .enabled(this.newPlaylistName.trim().length > 0 && !this.busy)
            .onClick(() => this.submitCreatePlaylist())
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
    } else if (this.renameTarget !== null) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            if (!this.busy) {
              this.renameTarget = null;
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
            .onSubmit(() => this.submitRenamePlaylist())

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
            .enabled(!this.busy)
            .onClick(() => {
              this.renameTarget = null;
            })

            Button({ type: ButtonType.Capsule }) {
              Row({ space: 6 }) {
                if (this.busy) {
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
            .enabled(this.renameDraft.trim().length > 0 && !this.busy)
            .onClick(() => this.submitRenamePlaylist())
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
    } else if (this.deleteTarget !== null) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            if (!this.busy) {
              this.deleteTarget = null;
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

            Text(`${I18n.t('playlist.delete')} · ${this.deleteTarget!.name}`)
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
            .enabled(!this.busy)
            .onClick(() => {
              this.deleteTarget = null;
            })

            Button({ type: ButtonType.Capsule }) {
              Row({ space: 6 }) {
                if (this.busy) {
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
            .enabled(!this.busy)
            .onClick(() => this.confirmDeletePlaylist())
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

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Scroll() {
        Column({ space: 22 }) {
          // Header
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(I18n.t('tab.library'))
                .fontSize(ThemeTokens.FONT_HERO)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
              Text(I18n.t('library.subtitle'))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_tertiary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (this.isLocalSourceActive()) {
              Button({ type: ButtonType.Capsule }) {
                Row({ space: 6 }) {
                  if (this.importingLocal) {
                    LoadingProgress()
                      .width(14)
                      .height(14)
                      .color('#FFFFFF')
                  } else {
                    SymbolGlyph($r('sys.symbol.plus'))
                      .fontSize(14)
                      .fontColor(['#FFFFFF'])
                  }
                  Text(I18n.t('home.importLocal'))
                    .fontSize(ThemeTokens.FONT_CAPTION)
                    .fontWeight(600)
                    .fontColor('#FFFFFF')
                }
                .padding({ left: 12, right: 14, top: 8, bottom: 8 })
              }
              .backgroundColor($r('app.color.accent_jasmine'))
              .shadow({
                radius: 12,
                color: ThemeTokens.accentShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 4
              })
              .enabled(!this.importingLocal)
              .onClick(() => this.handleImportLocal())
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          // Sign-in or Setup Banner when active source requires auth/config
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

          // Shortcuts Grid (Unified Monochrome Frosted Icon Chips matching SettingsPage)
          if (this.shortcutTiles().length > 0) {
            Grid() {
              ForEach(this.shortcutTiles(), (tile: ShortcutTile) => {
                GridItem() {
                  Row({ space: 10 }) {
                    Stack({ alignContent: Alignment.Center }) {
                      SymbolGlyph(tile.icon)
                        .fontSize(16)
                        .fontColor([tile.isBrandTint ? $r('app.color.accent_jasmine') : $r('app.color.text_primary')])
                        .opacity(tile.isBrandTint ? 1 : 0.86)
                    }
                    .width(32)
                    .height(32)
                    .borderRadius(ThemeTokens.RADIUS_SM)
                    .backgroundColor(tile.isBrandTint
                      ? $r('app.color.accent_jasmine_soft')
                      : ThemeTokens.surfaceControlBg(this.store.isDark))
                    .border({
                      width: 0.6,
                      color: tile.isBrandTint
                        ? ThemeTokens.accentBorderColor(this.store.isDark)
                        : ThemeTokens.rimBorderColor(this.store.isDark)
                    })

                    Text(tile.title)
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(600)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)

                    SymbolGlyph($r('sys.symbol.chevron_right'))
                      .fontSize(13)
                      .fontColor([$r('app.color.text_tertiary')])
                  }
                  .width('100%')
                  .padding(12)
                  .borderRadius(ThemeTokens.RADIUS_LG)
                  .backgroundColor(ThemeTokens.surfacePillBg(this.store.isDark))
                  .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
                  .shadow({
                    radius: 14,
                    color: ThemeTokens.glassShadowColor(this.store.isDark),
                    offsetX: 0,
                    offsetY: 4
                  })
                  .onClick(() => {
                    this.store.pushDetail({
                      kind: tile.kind,
                      id: tile.pageId,
                      title: tile.title
                    });
                  })
                }
              }, (tile: ShortcutTile) => tile.key)
            }
            .columnsTemplate(this.insets.contentWidthVp() >= 760 ? '1fr 1fr 1fr 1fr' : (this.insets.contentWidthVp() >= 560 ? '1fr 1fr 1fr' : '1fr 1fr'))
            .columnsGap(10)
            .rowsGap(10)
            .width('100%')
          }

          // My Playlists
          Column({ space: 12 }) {
            Row() {
              Text(I18n.t('nav.myPlaylists'))
                .fontSize(ThemeTokens.FONT_SECTION)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)

              if (this.store.activeCaps.createPlaylist) {
                Button({ type: ButtonType.Capsule }) {
                  Row({ space: 5 }) {
                    SymbolGlyph($r('sys.symbol.plus'))
                      .fontSize(13)
                      .fontColor([$r('app.color.accent_jasmine')])
                    Text(I18n.t('playlist.new'))
                      .fontSize(ThemeTokens.FONT_CAPTION)
                      .fontWeight(600)
                      .fontColor($r('app.color.accent_jasmine'))
                  }
                  .padding({ left: 10, right: 12, top: 6, bottom: 6 })
                }
                .backgroundColor($r('app.color.accent_jasmine_soft'))
                .onClick(() => {
                  this.renameTarget = null;
                  this.deleteTarget = null;
                  this.newPlaylistName = '';
                  this.showCreateModal = true;
                })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.store.libraryLoading && this.store.myPlaylists.length === 0) {
              Column({ space: 10 }) {
                LoadingProgress()
                  .width(28)
                  .height(28)
                  .color($r('app.color.accent_jasmine'))
                Text(I18n.t('common.loading'))
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontColor($r('app.color.text_secondary'))
              }
              .width('100%')
              .padding({ left: 20, right: 20, top: 28, bottom: 28 })
              .borderRadius(ThemeTokens.RADIUS_LG)
              .backgroundColor($r('app.color.surface_card'))
              .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
              .alignItems(HorizontalAlign.Center)
            } else if (this.store.myPlaylists.length === 0) {
              Column({ space: 8 }) {
                Stack({ alignContent: Alignment.Center }) {
                  SymbolGlyph($r('sys.symbol.music_note_list'))
                    .fontSize(22)
                    .fontColor([$r('app.color.text_tertiary')])
                }
                .width(46)
                .height(46)
                .borderRadius(ThemeTokens.RADIUS_MD)
                .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
                .border({ width: 0.6, color: ThemeTokens.rimBorderColor(this.store.isDark) })

                Text(I18n.t('library.emptyPlaylists'))
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontWeight(600)
                  .fontColor($r('app.color.text_primary'))

                if (this.store.activeCaps.createPlaylist) {
                  Text(I18n.t('library.emptyPlaylistsHint'))
                    .fontSize(ThemeTokens.FONT_CAPTION)
                    .fontColor($r('app.color.text_tertiary'))
                    .textAlign(TextAlign.Center)
                }
              }
              .width('100%')
              .padding({ left: 20, right: 20, top: 26, bottom: 26 })
              .borderRadius(ThemeTokens.RADIUS_LG)
              .backgroundColor($r('app.color.surface_card'))
              .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
              .alignItems(HorizontalAlign.Center)
            } else {
              Column({ space: 4 }) {
                ForEach(this.store.myPlaylists, (pl: Playlist) => {
                  Row({ space: 12 }) {
                    CoverArt({
                      url: pl.imageUrl,
                      artSize: 52,
                      radius: ThemeTokens.RADIUS_SM,
                      fallbackSeed: pl.id + pl.name,
                      fallbackIcon: $r('sys.symbol.music_note_list')
                    })

                    Column({ space: 3 }) {
                      Text(pl.name)
                        .fontSize(ThemeTokens.FONT_SUBTITLE)
                        .fontWeight(600)
                        .fontColor($r('app.color.text_primary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })

                      if (pl.trackCount !== undefined) {
                        Text(`${pl.trackCount} ${I18n.t('common.tracksCount')}`)
                          .fontSize(ThemeTokens.FONT_CAPTION)
                          .fontColor($r('app.color.text_secondary'))
                      }
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    if (!pl.fixed && (this.store.activeCaps.renamePlaylist || this.store.activeCaps.deletePlaylist)) {
                      Button({ type: ButtonType.Circle }) {
                        SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
                          .fontSize(17)
                          .fontColor([$r('app.color.text_tertiary')])
                      }
                      .width(34)
                      .height(34)
                      .backgroundColor(Color.Transparent)
                      .onClick(() => {
                        this.openPlaylistMenu(pl);
                      })
                    } else {
                      SymbolGlyph($r('sys.symbol.chevron_right'))
                        .fontSize(15)
                        .fontColor([$r('app.color.text_tertiary')])
                    }
                  }
                  .width('100%')
                  .padding({ left: 10, right: 8, top: 8, bottom: 8 })
                  .borderRadius(ThemeTokens.RADIUS_MD)
                  .onClick(() => {
                    this.store.pushDetail({
                      kind: 'playlist',
                      id: pl.id,
                      title: pl.name
                    });
                  })
                }, (pl: Playlist) => `mypl_${pl.id}`)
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
          .width('100%')

          // Saved Playlists
          if (this.store.savedPlaylists.length > 0) {
            Column({ space: 12 }) {
              Text(I18n.t('nav.savedPlaylists'))
                .fontSize(ThemeTokens.FONT_SECTION)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
                .width('100%')

              Grid() {
                ForEach(this.store.savedPlaylists, (pl: Playlist, idx: number) => {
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
                }, (pl: Playlist, idx: number) => `svpl_${idx}_${pl.id}`)
              }
              .columnsTemplate(this.gridTemplate())
              .columnsGap(14)
              .rowsGap(18)
              .width('100%')
            }
            .width('100%')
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

      if (this.menuPlaylist !== null) {
        this.PlaylistActionPopoverOverlay()
      }

      if (this.hasActiveModal()) {
        this.ActiveModalOverlay()
      }
    }
    .width('100%')
    .height('100%')
  }
}
