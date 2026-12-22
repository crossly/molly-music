import { AVVolumePanel } from '@kit.AudioKit';
import { NavItem, Playlist, SourceInfo } from '../model/MusicModels';
import { DetailRoute, MainTab } from '../store/AppStoreContract';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { BreakpointSystem } from '../common/BreakpointSystem';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { SideNavEdge, WindowInsets } from '../components/WindowInsets';
import { CoverArt } from '../components/CoverArt';
import { MiniPlayerBar } from '../components/MiniPlayerBar';
import { NowPlayingSheet } from '../components/NowPlayingSheet';
import { AppConfirmDialog, InstallConfirmDialog, SignInDialog } from '../components/SignInDialog';
import { WebSignInSheet } from '../components/WebSignInSheet';
import { HomeTab } from './HomeTab';
import { SearchTab } from './SearchTab';
import { LibraryTab } from './LibraryTab';
import { PluginsTab } from './PluginsTab';
import { SettingsPage } from './SettingsPage';
import { DetailPages } from './DetailPages';

interface TabNavSpec {
  tab: MainTab;
  labelKey: string;
  icon: Resource;
  activeIcon: Resource;
}

const MAIN_TABS: TabNavSpec[] = [
  { tab: 'home', labelKey: 'tab.home', icon: $r('sys.symbol.house'), activeIcon: $r('sys.symbol.house_fill') },
  { tab: 'search', labelKey: 'tab.search', icon: $r('sys.symbol.magnifyingglass'), activeIcon: $r('sys.symbol.magnifyingglass') },
  { tab: 'library', labelKey: 'tab.library', icon: $r('sys.symbol.music_note_list'), activeIcon: $r('sys.symbol.music_note_list') },
  { tab: 'plugins', labelKey: 'tab.plugins', icon: $r('sys.symbol.square_grid_2x2'), activeIcon: $r('sys.symbol.square_grid_2x2') },
  { tab: 'settings', labelKey: 'tab.settings', icon: $r('sys.symbol.gearshape'), activeIcon: $r('sys.symbol.gearshape_fill') }
];

@Entry
@ComponentV2
struct Index {
  @Local myPlaylistsExpanded: boolean = true;
  @Local savedPlaylistsExpanded: boolean = true;
  @Local pressedTab: string = '';
  @Local sidebarExpanded: boolean = false;
  @Local drawerOverlayOpen: boolean = false;
  @Local activeNavEdge: SideNavEdge = 'left';

  private lastFormFactor: string = '';
  private store: AppStore = AppStore.instance();
  @Local insets: WindowInsets = WindowInsets.connect();

  aboutToAppear(): void {
    this.activeNavEdge = this.insets.sideNavEdge;
    this.syncLayoutDefaults(true);
  }

  @Monitor('insets.sideNavEdge')
  onHoldingEdgeChanged(): void {
    const nextEdge = this.insets.sideNavEdge;
    if (nextEdge === this.activeNavEdge) {
      return;
    }
    try {
      this.getUIContext().animateTo({
        duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_STANDARD,
        curve: MotionTokens.smoothCurve(this.store.settings.reduceMotion),
        expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
      }, () => {
        this.activeNavEdge = nextEdge;
        this.updateReservedSideNav();
      });
    } catch (_e) {
      this.activeNavEdge = nextEdge;
      this.updateReservedSideNav();
    }
  }

  private isSideNavRight(): boolean {
    return this.activeNavEdge === 'right';
  }

  private swapSideNavEdgeManually(): void {
    const next = this.insets.toggleSideNavEdge();
    const isZh = this.store.language === 'zh-CN';
    this.store.showToast(next === 'right'
      ? (isZh ? '侧边栏已切至右侧' : 'Sidebar moved to right')
      : (isZh ? '侧边栏已切至左侧' : 'Sidebar moved to left'));
  }

  @Monitor('insets.formFactor', 'insets.widthVp', 'insets.heightVp')
  onViewportChanged(): void {
    const ffChanged = this.insets.formFactor !== this.lastFormFactor;
    this.syncLayoutDefaults(ffChanged);
  }

  private syncLayoutDefaults(resetExpand: boolean): void {
    const ff = this.insets.formFactor;
    if (resetExpand) {
      this.lastFormFactor = ff;
      this.drawerOverlayOpen = false;
      this.sidebarExpanded = BreakpointSystem.defaultSidebarExpanded(ff, this.insets.widthVp, this.insets.heightVp);
    }
    this.updateReservedSideNav();
  }

  private usesSideNav(): boolean {
    return BreakpointSystem.usesSideNav(this.insets.formFactor);
  }

  /**
   * True when the expanded Duo Sidebar sits docked beside the content (Foldable unfolded / Tablet).
   * On Pura X portrait ('widePhone'), expanding opens a floating Liquid-Glass overlay drawer so
   * the main content stage never gets squeezed.
   */
  private isDockedExpandedSidebar(): boolean {
    return (this.insets.formFactor === 'foldable' || this.insets.formFactor === 'tablet') && this.sidebarExpanded;
  }

  private sideRailWidth(): number {
    return this.insets.formFactor === 'widePhone'
      ? BreakpointSystem.RAIL_WIDTH_COMPACT
      : BreakpointSystem.RAIL_WIDTH_FOLDABLE;
  }

  private expandedSidebarWidth(): number {
    return this.insets.formFactor === 'tablet'
      ? BreakpointSystem.SIDEBAR_WIDTH_TABLET
      : BreakpointSystem.SIDEBAR_WIDTH_FOLDABLE;
  }

  private sideNavOuterMargin(): number {
    const cutout = this.isSideNavRight() ? this.insets.rightInsetVp : this.insets.leftInsetVp;
    return Math.max(10, cutout + 8);
  }

  private updateReservedSideNav(): void {
    if (!this.usesSideNav()) {
      this.insets.sideNavReservedVp = 0;
      return;
    }
    const navW = this.isDockedExpandedSidebar() ? this.expandedSidebarWidth() : this.sideRailWidth();
    this.insets.sideNavReservedVp = this.sideNavOuterMargin() + navW + 6;
  }

  private isWideContent(): boolean {
    return this.insets.contentWidthVp() >= 520;
  }

  private useFullPlayerBar(): boolean {
    return BreakpointSystem.isFullPlayerBar(this.insets.contentWidthVp());
  }

  private toggleDuoSidebar(): void {
    if (this.insets.formFactor === 'widePhone') {
      MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
        this.drawerOverlayOpen = !this.drawerOverlayOpen;
      });
      return;
    }
    MotionTokens.animateSmooth(this.store.settings.reduceMotion, () => {
      this.sidebarExpanded = !this.sidebarExpanded;
      this.updateReservedSideNav();
    });
  }

  onBackPress(): boolean {
    if (this.store.webSignInModal.visible) {
      this.store.cancelWebSignIn('Cancelled');
      return true;
    }
    if (this.store.signInModal.visible) {
      this.store.cancelSignIn();
      return true;
    }
    if (this.store.installModal.visible) {
      if (!this.store.installModal.installing) {
        this.store.cancelPendingInstall();
      }
      return true;
    }
    if (this.store.confirmModal.visible) {
      if (!this.store.confirmModal.busy) {
        this.store.dismissConfirmModal();
      }
      return true;
    }
    if (this.store.nowPlayingOpen) {
      try {
        this.getUIContext().animateTo({
          duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_STANDARD,
          curve: Curve.FastOutSlowIn,
          expectedFrameRateRange: { min: 60, max: 120, expected: 120 }
        }, () => {
          this.store.closeNowPlaying();
        });
      } catch (_e) {
        this.store.closeNowPlaying();
      }
      return true;
    }
    if (this.drawerOverlayOpen) {
      MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
        this.drawerOverlayOpen = false;
      });
      return true;
    }
    if (this.store.detailStack.length > 0) {
      this.store.popDetail();
      return true;
    }
    return false;
  }

  private topDetail(): DetailRoute | null {
    const stack = this.store.detailStack;
    if (stack.length === 0) {
      return null;
    }
    return stack[stack.length - 1];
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

  private activeSourceName(): string {
    const src = this.store.getActiveSource();
    return src ? src.info().name : I18n.t('app.name');
  }

  private customNavItems(): NavItem[] {
    const src = this.store.getActiveSource();
    if (!src || !this.store.activeCaps.browse) {
      return [];
    }
    const out: NavItem[] = [];
    const nav = src.info().navigation;
    for (let i = 0; i < nav.length; i++) {
      if (nav[i].page && nav[i].page!.length > 0 && !nav[i].builtin) {
        out.push(nav[i]);
      }
    }
    return out;
  }

  private contentBottomInset(): number {
    if (this.usesSideNav()) {
      if (this.useFullPlayerBar()) {
        return 108 + this.insets.navBarVp;
      }
      if (this.store.currentTrack !== null) {
        return ThemeTokens.MINI_PLAYER_HEIGHT + Math.max(24, this.insets.navBarVp + 24);
      }
      return Math.max(24, this.insets.navBarVp + 16);
    }
    const dockBottom = Math.max(10, this.insets.navBarVp + 4);
    const playerGap = this.store.currentTrack !== null ? ThemeTokens.MINI_PLAYER_HEIGHT + 20 : 12;
    return ThemeTokens.TAB_BAR_HEIGHT + dockBottom + playerGap + 14;
  }

  private navigateTab(tab: MainTab): void {
    this.store.clearDetails();
    this.store.setTab(tab);
    if (this.drawerOverlayOpen) {
      MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
        this.drawerOverlayOpen = false;
      });
    }
  }

  private navigateDetail(route: DetailRoute): void {
    this.store.clearDetails();
    this.store.pushDetail(route);
    if (this.drawerOverlayOpen) {
      MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
        this.drawerOverlayOpen = false;
      });
    }
  }

  private handleAccountTap(): void {
    if (this.drawerOverlayOpen) {
      this.drawerOverlayOpen = false;
    }
    if (this.store.account === null && this.store.activeCaps.signIn) {
      this.store.startSignIn();
    } else if (this.store.account && this.store.account.page && this.store.activeCaps.browse) {
      this.store.pushDetail({ kind: 'browse', id: this.store.account.page, title: this.store.account.name });
    } else {
      this.store.clearDetails();
      this.store.setTab('plugins');
    }
  }

  @Builder
  SidebarSourceMenu() {
    Menu() {
      ForEach(this.enabledSources(), (src: SourceInfo) => {
        MenuItem({ content: src.name })
          .selected(src.id === this.store.activeSourceId)
          .onClick(() => {
            this.store.clearDetails();
            this.store.switchSource(src.id);
          })
      }, (src: SourceInfo) => `sb_src_${src.id}`)
      MenuItem({ content: I18n.t('home.openPlugins') })
        .onClick(() => {
          this.navigateTab('plugins');
        })
    }
  }

  private isSidebarKeyActive(activeKey: string): boolean {
    if (activeKey.startsWith('tab:')) {
      const tab = activeKey.substring(4);
      return this.store.activeTab === tab && this.store.detailStack.length === 0;
    }
    const top = this.topDetail();
    if (!top) {
      return false;
    }
    if (activeKey.startsWith('detail:')) {
      return top.kind === activeKey.substring(7);
    }
    if (activeKey.startsWith('browse:')) {
      return top.kind === 'browse' && top.id === activeKey.substring(7);
    }
    return false;
  }

  @Builder
  SidebarItem(label: string, icon: Resource, activeKey: string, onTap: () => void) {
    Row({ space: 10 }) {
      SymbolGlyph(icon)
        .fontSize(17)
        .fontColor([this.isSidebarKeyActive(activeKey) ? $r('app.color.accent_jasmine') : $r('app.color.text_secondary')])
      Text(label)
        .fontSize(ThemeTokens.FONT_BODY)
        .fontWeight(this.isSidebarKeyActive(activeKey) ? 600 : FontWeight.Medium)
        .fontColor(this.isSidebarKeyActive(activeKey) ? $r('app.color.accent_jasmine') : $r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 11, right: 11, top: 9, bottom: 9 })
    .borderRadius(ThemeTokens.RADIUS_MD)
    .backgroundColor(this.isSidebarKeyActive(activeKey) ? $r('app.color.glass_tint_active') : Color.Transparent)
    .border({
      width: this.isSidebarKeyActive(activeKey) ? 0.6 : 0,
      color: this.isSidebarKeyActive(activeKey) ? $r('app.color.accent_jasmine_soft') : Color.Transparent
    })
    .onClick(() => onTap())
  }

  /**
   * iPhone Duo / iPadOS-style Floating Liquid-Glass Compact Side Rail
   * (Used on Pura X / Pura X View 16:10 wide-straight screens & collapsed foldable/tablet mode)
   */
  @Builder
  DuoCompactSideRail() {
    Column() {
      // Top: Molly v2 Glass Icon (tap to expand Duo Sidebar) + quick source dot switcher
      Column({ space: this.insets.heightVp < 480 ? 5 : 10 }) {
        Image($r('app.media.ic_molly_logo'))
          .width(this.insets.heightVp < 480 ? 30 : 38)
          .height(this.insets.heightVp < 480 ? 30 : 38)
          .borderRadius(this.insets.heightVp < 480 ? 9 : 11)
          .objectFit(ImageFit.Cover)
          .shadow({
            radius: 12,
            color: ThemeTokens.accentShadowColor(this.store.isDark),
            offsetX: 0,
            offsetY: 4
          })
          .onClick(() => this.toggleDuoSidebar())
          .gesture(
            LongPressGesture({ repeat: false, duration: 420 })
              .onAction(() => {
                this.swapSideNavEdgeManually();
              })
          )

        // Compact Source Switcher Capsule
        Row({ space: 3 }) {
          Column()
            .width(6)
            .height(6)
            .borderRadius(3)
            .backgroundColor(ThemeTokens.ONLINE_GREEN)
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(9)
            .fontColor([$r('app.color.text_secondary')])
        }
        .width(this.insets.heightVp < 480 ? 36 : 42)
        .height(this.insets.heightVp < 480 ? 22 : 26)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .borderRadius(ThemeTokens.RADIUS_PILL)
        .backgroundColor(ThemeTokens.surfacePillBg(this.store.isDark))
        .border({ width: 0.7, color: ThemeTokens.glassBorderColor(this.store.isDark) })
        .bindMenu(this.SidebarSourceMenu)
      }
      .alignItems(HorizontalAlign.Center)

      // Middle: Centered vertical Liquid-Glass navigation pills (clipped so Scroll never overlaps siblings)
      Scroll() {
        Column({ space: this.insets.heightVp < 480 ? 3 : 6 }) {
          ForEach(MAIN_TABS, (spec: TabNavSpec) => {
            Column({ space: this.insets.heightVp < 480 ? 0 : 3 }) {
              SymbolGlyph(this.store.activeTab === spec.tab && this.store.detailStack.length === 0
                ? spec.activeIcon
                : spec.icon)
                .fontSize(this.insets.heightVp < 480 ? 18 : 19)
                .fontColor([this.store.activeTab === spec.tab && this.store.detailStack.length === 0
                  ? $r('app.color.accent_jasmine')
                  : $r('app.color.text_secondary')])
              if (this.insets.heightVp >= 480) {
                Text(I18n.t(spec.labelKey))
                  .fontSize(ThemeTokens.FONT_NANO)
                  .fontWeight(this.store.activeTab === spec.tab && this.store.detailStack.length === 0
                    ? 600
                    : FontWeight.Medium)
                  .fontColor(this.store.activeTab === spec.tab && this.store.detailStack.length === 0
                    ? $r('app.color.accent_jasmine')
                    : $r('app.color.text_secondary'))
                  .maxLines(1)
              }
            }
            .width(this.insets.heightVp < 480 ? 44 : 54)
            .height(this.insets.heightVp < 480 ? 34 : 50)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
            .borderRadius(this.insets.heightVp < 480 ? 12 : 16)
            .backgroundColor(this.store.activeTab === spec.tab && this.store.detailStack.length === 0
              ? $r('app.color.glass_tint_active')
              : Color.Transparent)
            .border({
              width: this.store.activeTab === spec.tab && this.store.detailStack.length === 0 ? 0.6 : 0,
              color: this.store.activeTab === spec.tab && this.store.detailStack.length === 0
                ? $r('app.color.accent_jasmine_soft')
                : Color.Transparent
            })
            .scale({
              x: this.pressedTab === spec.tab ? 0.92 : 1,
              y: this.pressedTab === spec.tab ? 0.92 : 1
            })
            .animation({
              duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_MICRO,
              curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
            })
            .onTouch((e: TouchEvent) => {
              if (e.type === TouchType.Down) {
                this.pressedTab = spec.tab;
              } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
                if (this.pressedTab === spec.tab) {
                  this.pressedTab = '';
                }
              }
            })
            .onClick(() => this.navigateTab(spec.tab))
          }, (spec: TabNavSpec) => `rail_${spec.tab}`)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding({ top: this.insets.heightVp < 480 ? 4 : 10, bottom: this.insets.heightVp < 480 ? 4 : 10 })
      }
      .layoutWeight(1)
      .width('100%')
      .clip(true)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      // Bottom: Account Avatar + Expand Duo Sidebar Chevron (hide redundant controls on ultra-short phone landscape)
      Column({ space: this.insets.heightVp < 480 ? 5 : 10 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (this.store.account && this.store.account.imageUrl) {
            CoverArt({
              url: this.store.account.imageUrl,
              artSize: this.insets.heightVp < 480 ? 28 : 34,
              circular: true,
              fallbackSeed: this.store.account.name,
              fallbackIcon: $r('sys.symbol.person')
            })
          } else {
            SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
              .fontSize(this.insets.heightVp < 480 ? 20 : 24)
              .fontColor([this.store.account ? $r('app.color.accent_jasmine') : $r('app.color.text_secondary')])
          }
        }
        .width(this.insets.heightVp < 480 ? 30 : 36)
        .height(this.insets.heightVp < 480 ? 30 : 36)
        .borderRadius(this.insets.heightVp < 480 ? 15 : 18)
        .clip(true)
        .backgroundColor(ThemeTokens.surfacePillBg(this.store.isDark))
        .border({ width: 0.7, color: ThemeTokens.glassBorderColor(this.store.isDark) })
        .onClick(() => this.handleAccountTap())

        if (this.insets.heightVp >= 480 || this.insets.formFactor !== 'phone') {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph(this.isSideNavRight() ? $r('sys.symbol.chevron_left') : $r('sys.symbol.chevron_right'))
              .fontSize(13)
              .fontColor([$r('app.color.text_secondary')])
          }
          .width(32)
          .height(32)
          .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
          .border({ width: 0.6, color: ThemeTokens.glassBorderColor(this.store.isDark) })
          .onClick(() => this.toggleDuoSidebar())
        }
      }
      .alignItems(HorizontalAlign.Center)
    }
    .width(this.sideRailWidth())
    .height('100%')
    .padding({
      top: this.insets.heightVp < 480 ? 8 : 12,
      bottom: this.insets.heightVp < 480 ? 8 : 12,
      left: 6,
      right: 6
    })
    .borderRadius(26)
    .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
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
  }

  /**
   * iPhone Duo / iPadOS-style Floating Liquid-Glass Expanded Sidebar
   * (Docked on unfolded Foldables & Tablets; Overlay Drawer on Pura X when expanded)
   */
  @Builder
  DuoExpandedSidebar(panelWidth: number, isOverlay: boolean) {
    Column({ space: 12 }) {
      // Brand title + collapse-to-rail button & source switcher
      Column({ space: 10 }) {
        Row({ space: 9 }) {
          Image($r('app.media.ic_molly_logo'))
            .width(34)
            .height(34)
            .borderRadius(10)
            .objectFit(ImageFit.Cover)
            .shadow({
              radius: 12,
              color: ThemeTokens.accentShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 4
            })

          Column({ space: 1 }) {
            Text(I18n.t('app.name'))
              .fontSize(ThemeTokens.FONT_SUBTITLE)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .maxLines(1)
            Text(I18n.t('app.subtitle'))
              .fontSize(ThemeTokens.FONT_NANO)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(1)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Button({ type: ButtonType.Circle }) {
            SymbolGlyph(isOverlay
              ? $r('sys.symbol.xmark')
              : (this.isSideNavRight() ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_left')))
              .fontSize(12)
              .fontColor([$r('app.color.text_secondary')])
          }
          .width(28)
          .height(28)
          .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
          .border({ width: 0.6, color: ThemeTokens.glassBorderColor(this.store.isDark) })
          .onClick(() => this.toggleDuoSidebar())
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // Source switcher dropdown pill
        Row({ space: 8 }) {
          Column()
            .width(7)
            .height(7)
            .borderRadius(999)
            .backgroundColor(ThemeTokens.ONLINE_GREEN)
          Text(this.activeSourceName())
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontWeight(600)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(12)
            .fontColor([$r('app.color.text_tertiary')])
        }
        .width('100%')
        .padding({ left: 11, right: 9, top: 8, bottom: 8 })
        .borderRadius(ThemeTokens.RADIUS_MD)
        .backgroundColor(ThemeTokens.surfacePillBg(this.store.isDark))
        .border({ width: 0.8, color: ThemeTokens.glassBorderColor(this.store.isDark) })
        .bindMenu(this.SidebarSourceMenu)
      }
      .width('100%')

      // Scrollable navigation sections
      Scroll() {
        Column({ space: 3 }) {
          this.SidebarItem(
            I18n.t('tab.home'),
            $r('sys.symbol.house_fill'),
            'tab:home',
            () => this.navigateTab('home')
          )
          this.SidebarItem(
            I18n.t('tab.search'),
            $r('sys.symbol.magnifyingglass'),
            'tab:search',
            () => this.navigateTab('search')
          )
          this.SidebarItem(
            I18n.t('tab.library'),
            $r('sys.symbol.music_note_list'),
            'tab:library',
            () => this.navigateTab('library')
          )

          // Source capabilities shortcuts
          if (this.store.activeCaps.liked) {
            this.SidebarItem(
              I18n.t('nav.liked'),
              $r('sys.symbol.heart_fill'),
              'detail:liked',
              () => this.navigateDetail({ kind: 'liked', id: 'liked', title: I18n.t('nav.liked') })
            )
          }
          if (this.store.activeCaps.savedAlbums) {
            this.SidebarItem(
              I18n.t('nav.savedAlbums'),
              $r('sys.symbol.opticaldisc'),
              'detail:savedAlbums',
              () => this.navigateDetail({ kind: 'savedAlbums', id: 'savedAlbums', title: I18n.t('nav.savedAlbums') })
            )
          }
          if (this.store.activeCaps.stations) {
            this.SidebarItem(
              I18n.t('nav.stations'),
              $r('sys.symbol.dot_radiowaves_left_and_right'),
              'detail:stations',
              () => this.navigateDetail({ kind: 'stations', id: 'stations', title: I18n.t('nav.stations') })
            )
          }
          if (this.store.activeCaps.shows) {
            this.SidebarItem(
              I18n.t('nav.shows'),
              $r('sys.symbol.music_mic'),
              'detail:shows',
              () => this.navigateDetail({ kind: 'shows', id: 'shows', title: I18n.t('nav.shows') })
            )
          }

          // Custom plugin navigation items
          ForEach(this.customNavItems(), (nav: NavItem, idx: number) => {
            this.SidebarItem(
              nav.title ?? nav.page ?? '',
              $r('sys.symbol.square_grid_2x2'),
              `browse:${nav.page ?? ''}`,
              () => this.navigateDetail({ kind: 'browse', id: nav.page!, title: nav.title ?? nav.page! })
            )
          }, (nav: NavItem, idx: number) => `cnav_${idx}_${nav.page}`)

          // Collapsible My Playlists
          if (this.store.myPlaylists.length > 0) {
            Row() {
              Text(I18n.t('nav.myPlaylists'))
                .fontSize(ThemeTokens.FONT_MICRO)
                .fontWeight(600)
                .fontColor($r('app.color.text_tertiary'))
                .layoutWeight(1)
              SymbolGlyph(this.myPlaylistsExpanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
                .fontSize(11)
                .fontColor([$r('app.color.text_tertiary')])
            }
            .width('100%')
            .padding({ left: 10, right: 8, top: 12, bottom: 4 })
            .onClick(() => {
              this.myPlaylistsExpanded = !this.myPlaylistsExpanded;
            })

            if (this.myPlaylistsExpanded) {
              ForEach(this.store.myPlaylists, (pl: Playlist) => {
                Text(pl.name)
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontWeight(this.topDetail()?.kind === 'playlist' && this.topDetail()?.id === pl.id
                    ? 600
                    : FontWeight.Normal)
                  .fontColor(this.topDetail()?.kind === 'playlist' && this.topDetail()?.id === pl.id
                    ? $r('app.color.accent_jasmine')
                    : $r('app.color.text_secondary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .padding({ left: 12, right: 10, top: 7, bottom: 7 })
                  .borderRadius(ThemeTokens.RADIUS_SM)
                  .backgroundColor(this.topDetail()?.kind === 'playlist' && this.topDetail()?.id === pl.id
                    ? $r('app.color.glass_tint_active')
                    : Color.Transparent)
                  .onClick(() => this.navigateDetail({ kind: 'playlist', id: pl.id, title: pl.name }))
              }, (pl: Playlist) => `sb_mypl_${pl.id}`)
            }
          }

          // Collapsible Saved Playlists
          if (this.store.savedPlaylists.length > 0) {
            Row() {
              Text(I18n.t('nav.savedPlaylists'))
                .fontSize(ThemeTokens.FONT_MICRO)
                .fontWeight(600)
                .fontColor($r('app.color.text_tertiary'))
                .layoutWeight(1)
              SymbolGlyph(this.savedPlaylistsExpanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
                .fontSize(11)
                .fontColor([$r('app.color.text_tertiary')])
            }
            .width('100%')
            .padding({ left: 10, right: 8, top: 12, bottom: 4 })
            .onClick(() => {
              this.savedPlaylistsExpanded = !this.savedPlaylistsExpanded;
            })

            if (this.savedPlaylistsExpanded) {
              ForEach(this.store.savedPlaylists, (pl: Playlist) => {
                Text(pl.name)
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontWeight(this.topDetail()?.kind === 'playlist' && this.topDetail()?.id === pl.id
                    ? 600
                    : FontWeight.Normal)
                  .fontColor(this.topDetail()?.kind === 'playlist' && this.topDetail()?.id === pl.id
                    ? $r('app.color.accent_jasmine')
                    : $r('app.color.text_secondary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .padding({ left: 12, right: 10, top: 7, bottom: 7 })
                  .borderRadius(ThemeTokens.RADIUS_SM)
                  .backgroundColor(this.topDetail()?.kind === 'playlist' && this.topDetail()?.id === pl.id
                    ? $r('app.color.glass_tint_active')
                    : Color.Transparent)
                  .onClick(() => this.navigateDetail({ kind: 'playlist', id: pl.id, title: pl.name }))
              }, (pl: Playlist) => `sb_svpl_${pl.id}`)
            }
          }

          Divider().color($r('app.color.divider_subtle')).margin({ top: 10, bottom: 6 })

          this.SidebarItem(
            I18n.t('tab.plugins'),
            $r('sys.symbol.square_grid_2x2'),
            'tab:plugins',
            () => this.navigateTab('plugins')
          )
          this.SidebarItem(
            I18n.t('tab.settings'),
            $r('sys.symbol.gearshape_fill'),
            'tab:settings',
            () => this.navigateTab('settings')
          )
        }
        .width('100%')
        .padding({ bottom: 12 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      // Bottom Account Card (fully unobstructed — MiniPlayer floats cleanly inside the right content stage!)
      Row({ space: 9 }) {
        if (this.store.account && this.store.account.imageUrl) {
          CoverArt({
            url: this.store.account.imageUrl,
            artSize: 32,
            circular: true,
            fallbackSeed: this.store.account.name,
            fallbackIcon: $r('sys.symbol.person')
          })
        } else {
          SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
            .fontSize(24)
            .fontColor([this.store.account ? $r('app.color.accent_jasmine') : $r('app.color.text_tertiary')])
        }

        Column({ space: 1 }) {
          Text(this.store.account ? this.store.account.name : I18n.t('account.signIn'))
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontWeight(600)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.activeSourceName())
            .fontSize(ThemeTokens.FONT_NANO)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding(9)
      .borderRadius(ThemeTokens.RADIUS_MD)
      .backgroundColor(ThemeTokens.surfacePillBg(this.store.isDark))
      .border({ width: 0.8, color: ThemeTokens.glassBorderColor(this.store.isDark) })
      .onClick(() => this.handleAccountTap())
    }
    .width(panelWidth)
    .height('100%')
    .padding({ left: 12, right: 12, top: 14, bottom: 12 })
    .borderRadius(26)
    .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
    .border({
      width: 1,
      color: ThemeTokens.glassBorderColor(this.store.isDark)
    })
    .shadow({
      radius: isOverlay ? 36 : 26,
      color: ThemeTokens.glassShadowColor(this.store.isDark),
      offsetX: isOverlay ? (this.isSideNavRight() ? -6 : 6) : 0,
      offsetY: 10
    })
  }

  @Builder
  MainContentStage() {
    Stack({ alignContent: Alignment.Top }) {
      // Base Tab Content
      Column() {
        if (this.store.activeTab === 'home') {
          HomeTab({
            isWide: this.isWideContent(),
            hasExpandedSidebar: this.isDockedExpandedSidebar(),
            bottomInset: this.contentBottomInset()
          })
        } else if (this.store.activeTab === 'search') {
          SearchTab({ isWide: this.isWideContent(), bottomInset: this.contentBottomInset() })
        } else if (this.store.activeTab === 'library') {
          LibraryTab({ isWide: this.isWideContent(), bottomInset: this.contentBottomInset() })
        } else if (this.store.activeTab === 'plugins') {
          PluginsTab({ isWide: this.isWideContent(), bottomInset: this.contentBottomInset() })
        } else {
          SettingsPage({ isWide: this.isWideContent(), bottomInset: this.contentBottomInset() })
        }
      }
      .width('100%')
      .height('100%')
      .padding({
        top: this.insets.statusBarVp,
        left: this.usesSideNav() && this.isSideNavRight() ? this.insets.leftInsetVp : 0,
        right: this.usesSideNav() && !this.isSideNavRight() ? this.insets.rightInsetVp : 0
      })
      .clip(true)

      // Detail Stack Overlay with smooth slide-in transition
      if (this.topDetail() !== null) {
        Column() {
          DetailPages({
            route: this.topDetail()!,
            isWide: this.isWideContent(),
            bottomInset: this.contentBottomInset()
          })
        }
        .width('100%')
        .height('100%')
        .padding({
          top: this.insets.statusBarVp,
          left: this.usesSideNav() && this.isSideNavRight() ? this.insets.leftInsetVp : 0,
          right: this.usesSideNav() && !this.isSideNavRight() ? this.insets.rightInsetVp : 0
        })
        .clip(true)
        .backgroundColor($r('app.color.surface_page'))
        .transition(TransitionEffect.translate({ x: 36 }).combine(TransitionEffect.OPACITY))
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  PhoneBottomTabBar() {
    Row() {
      Row({ space: 2 }) {
        ForEach(MAIN_TABS, (spec: TabNavSpec) => {
          Column({ space: 2 }) {
            SymbolGlyph(this.store.activeTab === spec.tab ? spec.activeIcon : spec.icon)
              .fontSize(20)
              .fontColor([this.store.activeTab === spec.tab
                ? $r('app.color.accent_jasmine')
                : $r('app.color.text_secondary')])
            Text(I18n.t(spec.labelKey))
              .fontSize(ThemeTokens.FONT_NANO)
              .fontWeight(this.store.activeTab === spec.tab ? 600 : FontWeight.Medium)
              .fontColor(this.store.activeTab === spec.tab
                ? $r('app.color.accent_jasmine')
                : $r('app.color.text_secondary'))
              .maxLines(1)
          }
          .layoutWeight(1)
          .height(48)
          .padding(4)
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .borderRadius(ThemeTokens.RADIUS_PILL)
          .backgroundColor(this.store.activeTab === spec.tab
            ? $r('app.color.glass_tint_active')
            : Color.Transparent)
          .scale({
            x: this.pressedTab === spec.tab ? 0.93 : 1,
            y: this.pressedTab === spec.tab ? 0.93 : 1
          })
          .animation({
            duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_MICRO,
            curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
          })
          .onTouch((e: TouchEvent) => {
            if (e.type === TouchType.Down) {
              this.pressedTab = spec.tab;
            } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
              if (this.pressedTab === spec.tab) {
                this.pressedTab = '';
              }
            }
          })
          .onClick(() => this.navigateTab(spec.tab))
        }, (spec: TabNavSpec) => `ptab_${spec.tab}`)
      }
      .layoutWeight(1)
      .padding(5)
      .margin({
        left: ThemeTokens.PAGE_PADDING_H,
        right: ThemeTokens.PAGE_PADDING_H,
        bottom: Math.max(10, this.insets.navBarVp + 4)
      })
      .borderRadius(ThemeTokens.RADIUS_PILL)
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
    .width('100%')
  }

  @Builder
  SideNavDockColumn() {
    Column() {
      if (this.isDockedExpandedSidebar()) {
        this.DuoExpandedSidebar(this.expandedSidebarWidth(), false)
      } else {
        this.DuoCompactSideRail()
      }
    }
    .height('100%')
    .padding({
      left: this.isSideNavRight() ? 4 : this.sideNavOuterMargin(),
      right: this.isSideNavRight() ? this.sideNavOuterMargin() : 4,
      top: this.insets.statusBarVp + 8,
      bottom: Math.max(12, this.insets.navBarVp + 8)
    })
  }

  @Builder
  SideNavContentColumn() {
    Stack({ alignContent: Alignment.Bottom }) {
      this.MainContentStage()

      if (this.useFullPlayerBar()) {
        Row() {
          MiniPlayerBar({ wideMode: true, duoMode: true })
        }
        .width('100%')
        .padding({
          left: this.isSideNavRight() ? Math.max(16, this.insets.leftInsetVp + 14) : 14,
          right: this.isSideNavRight() ? 14 : Math.max(16, this.insets.rightInsetVp + 14),
          bottom: Math.max(12, this.insets.navBarVp + 8)
        })
      } else if (this.store.currentTrack !== null) {
        Row() {
          MiniPlayerBar({
            wideMode: false,
            duoMode: this.insets.contentWidthVp() >= 400
          })
        }
        .width('100%')
        .padding({
          left: this.isSideNavRight() ? Math.max(14, this.insets.leftInsetVp + 12) : 12,
          right: this.isSideNavRight() ? 12 : Math.max(14, this.insets.rightInsetVp + 12),
          bottom: Math.max(12, this.insets.navBarVp + 8)
        })
      }
    }
    .layoutWeight(1)
    .height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      // 1. Primary Responsive Layout Shell
      if (this.usesSideNav()) {
        // Pura X (阔直板), Foldable Unfolded (Mate X8), & Tablet/2-in-1:
        // Smart Hand-Holding Adaptive iPhone Duo Floating Liquid-Glass Side Rail (Left <-> Right)
        Row() {
          if (this.isSideNavRight()) {
            this.SideNavContentColumn()
            this.SideNavDockColumn()
          } else {
            this.SideNavDockColumn()
            this.SideNavContentColumn()
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.surface_page'))
      } else {
        // Standard Narrow Phone / Folded Outer Screen: Full-bleed stage + Floating MiniPlayer + Bottom Capsule Dock
        Column() {
          this.MainContentStage()
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.surface_page'))

        Column({ space: 8 }) {
          if (this.store.currentTrack !== null) {
            Row() {
              MiniPlayerBar({ wideMode: false, duoMode: false })
            }
            .width('100%')
            .padding({ left: ThemeTokens.PAGE_PADDING_H, right: ThemeTokens.PAGE_PADDING_H })
          }

          this.PhoneBottomTabBar()
        }
        .width('100%')
      }

      // 2. Pura X Floating Liquid-Glass Overlay Sidebar Drawer (mirrors Left / Right grip edge)
      if (this.drawerOverlayOpen && this.insets.formFactor === 'widePhone') {
        Stack({ alignContent: this.isSideNavRight() ? Alignment.End : Alignment.Start }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
            .onClick(() => {
              MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
                this.drawerOverlayOpen = false;
              });
            })

          Column() {
            this.DuoExpandedSidebar(240, true)
          }
          .height('100%')
          .padding({
            left: this.isSideNavRight() ? 0 : this.sideNavOuterMargin(),
            right: this.isSideNavRight() ? this.sideNavOuterMargin() : 0,
            top: this.insets.statusBarVp + 8,
            bottom: Math.max(12, this.insets.navBarVp + 8)
          })
          .transition(TransitionEffect.translate({ x: this.isSideNavRight() ? 256 : -256 }).combine(TransitionEffect.OPACITY))
        }
        .width('100%')
        .height('100%')
        .transition(TransitionEffect.OPACITY)
      }

      // 3. Full-Screen Immersive Now Playing Overlay (with separate pure-color dimming scrim so blur never turns gray on dismiss)
      if (this.store.nowPlayingOpen) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#5C000000')
          .hitTestBehavior(HitTestMode.None)
          .transition(TransitionEffect.OPACITY)
      }
      NowPlayingSheet()

      // 4. Native Sign-In QR Modal, Plugin Install Confirmation & Unified Confirm Modal (lazy-mounted on demand)
      if (this.store.signInModal.visible) {
        SignInDialog()
      }
      if (this.store.installModal.visible && this.store.installModal.pending !== null) {
        InstallConfirmDialog()
      }
      if (this.store.confirmModal.visible) {
        AppConfirmDialog()
      }

      // 5. Ephemeral Incognito ArkWeb Modal strictly for host.webSignIn (lazy-mounted to avoid cold-start Chromium init)
      if (this.store.webSignInModal.visible) {
        WebSignInSheet()
      }

      // 6. Floating Dark Liquid-Glass Toast Pill
      if (this.store.toastText.length > 0) {
        Row() {
          Row() {
            Text(this.store.toastText)
              .fontSize(ThemeTokens.FONT_CAPTION)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .padding({ left: 18, right: 18, top: 10, bottom: 10 })
              .borderRadius(ThemeTokens.RADIUS_PILL)
              .backgroundColor('#B0121218')
          }
          .borderRadius(ThemeTokens.RADIUS_PILL)
          .backgroundEffect(ThemeTokens.glassDarkOverlay())
          .border({ width: 0.8, color: '#38FFFFFF' })
          .shadow({
            radius: 22,
            color: '#40000000',
            offsetX: 0,
            offsetY: 8
          })
        }
        .position({
          x: 0,
          y: this.insets.statusBarVp + 14
        })
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .hitTestBehavior(HitTestMode.None)
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -12 })))
      }
      // 7. System hardware volume bridge (hidden, drives device media volume on slider/mute interaction)
      AVVolumePanel({
        volumeLevel: this.store.systemVolumePanelLevel,
        volumeParameter: { position: { x: -1000, y: -1000 } }
      })
        .width(0)
        .height(0)
        .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.surface_page'))
  }
}
