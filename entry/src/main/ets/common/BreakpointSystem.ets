/**
 * Responsive breakpoint & HarmonyOS form-factor system supporting:
 * - 'phone'     : Standard narrow bar phones (e.g. Mate 90 Pro 365x809) & folded outer screens (Mate X8 362x782)
 * - 'widePhone' : 16:10 wide-straight / Pura X & Pura X View inner portrait screens (~430-599vp, aspect >= 0.54)
 * - 'foldable'  : Unfolded large foldables (e.g. Mate X8 749x776) & Pura X landscape (~600-839vp)
 * - 'tablet'    : Wide tablets & 2-in-1 desktops (>= 840vp)
 */

export type BreakpointName = 'sm' | 'md' | 'lg';

export type LayoutFormFactor = 'phone' | 'widePhone' | 'foldable' | 'tablet';

export type FoldStatusName = 'unknown' | 'folded' | 'expanded' | 'halfFolded';

export class BreakpointSystem {
  static readonly RAIL_WIDTH_COMPACT: number = 68;
  static readonly RAIL_WIDTH_FOLDABLE: number = 74;
  static readonly SIDEBAR_WIDTH_FOLDABLE: number = 212;
  static readonly SIDEBAR_WIDTH_TABLET: number = 244;

  static classify(widthVp: number): BreakpointName {
    if (widthVp >= 840) {
      return 'lg';
    }
    if (widthVp >= 600) {
      return 'md';
    }
    return 'sm';
  }

  static classifyFormFactor(widthVp: number, heightVp: number, foldStatus: FoldStatusName): LayoutFormFactor {
    const isVeryShort = heightVp > 0 && heightVp < 360;
    if (widthVp >= 840 && !isVeryShort) {
      return 'tablet';
    }
    if (widthVp >= 600) {
      return 'foldable';
    }
    const aspect = heightVp > 0 ? widthVp / heightVp : 0.46;
    const isExpandedFold = foldStatus === 'expanded' || foldStatus === 'halfFolded';
    // Pura X / Pura X View 16:10 wide-straight portrait (~440-560vp, aspect ~0.625)
    // Standard 20:9 phones are ~360-415vp with aspect ~0.45-0.49
    if ((widthVp >= 430 && aspect >= 0.54) || (isExpandedFold && widthVp >= 420)) {
      return 'widePhone';
    }
    return 'phone';
  }

  /**
   * True whenever the device should present the iPhone Duo / iPadOS Floating Liquid-Glass
   * Side Rail / Sidebar instead of the narrow phone bottom TabBar.
   */
  static usesSideNav(ff: LayoutFormFactor): boolean {
    return ff !== 'phone';
  }

  /**
   * Default expanded vs compact-rail state when entering a form factor.
   * - Tablet (>= 840vp): Expanded Duo Sidebar
   * - Foldable unfolded square/wide (e.g. Mate X8 749x776, width >= 700 & height >= 540): Expanded Duo Sidebar
   * - Pura X portrait / Pura X short landscape / 600-699vp split: Compact Floating Glass Side Rail (1-tap expandable)
   */
  static defaultSidebarExpanded(ff: LayoutFormFactor, widthVp: number, heightVp: number): boolean {
    if (ff === 'tablet') {
      return heightVp <= 0 || heightVp >= 400;
    }
    if (ff === 'foldable') {
      return widthVp >= 700 && heightVp >= 540;
    }
    return false;
  }

  /**
   * True when NowPlayingSheet should render the side-by-side Duo Dual-Pane layout
   * (Left: Artwork + Controls, Right: Lyrics / Stage / Queue / Comments).
   */
  static isDualPaneNowPlaying(widthVp: number, heightVp: number): boolean {
    if (widthVp >= 680) {
      return true;
    }
    // Landscape wide-phone / compact foldable (e.g. Pura X landscape ~707x440)
    return widthVp >= 600 && widthVp > heightVp;
  }

  /**
   * True when the main content stage is wide enough for the full desktop-grade player bar
   * with inline scrubber and volume slider.
   */
  static isFullPlayerBar(contentWidthVp: number): boolean {
    return contentWidthVp >= 720;
  }

  /**
   * Adaptive grid column count computed from actual main content stage width (after side nav).
   */
  static gridColumnsForWidth(contentWidthVp: number): number {
    if (contentWidthVp >= 860) {
      return 5;
    }
    if (contentWidthVp >= 620) {
      return 4;
    }
    if (contentWidthVp >= 450) {
      return 3;
    }
    return 2;
  }

  static gridColumns(bp: BreakpointName): number {
    if (bp === 'lg') {
      return 5;
    }
    if (bp === 'md') {
      return 4;
    }
    return 2;
  }

  static isWide(bp: BreakpointName): boolean {
    return bp === 'lg' || bp === 'md';
  }
}
