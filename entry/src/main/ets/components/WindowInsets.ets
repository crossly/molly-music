import { AppStorageV2 } from '@kit.ArkUI';
import {
  BreakpointName,
  BreakpointSystem,
  FoldStatusName,
  LayoutFormFactor
} from '../common/BreakpointSystem';

export type SideNavEdge = 'left' | 'right';
export type HoldingHandState = 'unknown' | 'none' | 'left' | 'right' | 'both';

/**
 * Reactive safe-area insets, HarmonyOS foldable state, physical hinge crease geometry,
 * holding-hand ergonomics, and form-factor metrics shared between EntryAbility and all ArkUI pages.
 */
@ObservedV2
export class WindowInsets {
  @Trace statusBarVp: number = 38;
  @Trace navBarVp: number = 24;
  @Trace leftInsetVp: number = 0;
  @Trace rightInsetVp: number = 0;
  @Trace widthVp: number = 390;
  @Trace heightVp: number = 844;
  @Trace breakpoint: BreakpointName = 'sm';
  @Trace foldStatus: FoldStatusName = 'unknown';
  @Trace formFactor: LayoutFormFactor = 'phone';
  @Trace isLandscape: boolean = false;
  @Trace sideNavReservedVp: number = 0;

  // Physical fold hinge crease metrics (for 90-degree half-folded tabletop split)
  @Trace creaseTopVp: number = 0;
  @Trace creaseHeightVp: number = 0;
  @Trace isHorizontalCrease: boolean = false;
  @Trace isHoverTabletop: boolean = false;

  // Smart hand-holding gesture ergonomics (left/right iPhone Duo rail placement)
  @Trace holdingHand: HoldingHandState = 'unknown';
  @Trace sideNavEdge: SideNavEdge = 'left';

  updateHoldingHand(hand: HoldingHandState): void {
    this.holdingHand = hand;
    if (hand === 'left') {
      this.sideNavEdge = 'left';
    } else if (hand === 'right') {
      this.sideNavEdge = 'right';
    }
  }

  toggleSideNavEdge(): SideNavEdge {
    this.sideNavEdge = this.sideNavEdge === 'left' ? 'right' : 'left';
    return this.sideNavEdge;
  }

  updateSize(widthVp: number, heightVp: number): void {
    if (widthVp > 0) {
      this.widthVp = widthVp;
      this.breakpoint = BreakpointSystem.classify(widthVp);
    }
    if (heightVp > 0) {
      this.heightVp = heightVp;
    }
    this.recomputeFormFactor();
  }

  updateFoldStatus(status: FoldStatusName): void {
    if (this.foldStatus !== status) {
      this.foldStatus = status;
      this.recomputeFormFactor();
    }
  }

  updateCreaseRegion(topVp: number, heightVp: number, isHorizontal: boolean): void {
    this.creaseTopVp = Math.max(0, topVp);
    this.creaseHeightVp = Math.max(0, heightVp);
    this.isHorizontalCrease = isHorizontal;
    this.recomputeFormFactor();
  }

  updateHorizontalCutouts(leftVp: number, rightVp: number): void {
    this.leftInsetVp = Math.max(0, leftVp);
    this.rightInsetVp = Math.max(0, rightVp);
  }

  private recomputeFormFactor(): void {
    this.isLandscape = this.widthVp > this.heightVp;
    this.formFactor = BreakpointSystem.classifyFormFactor(this.widthVp, this.heightVp, this.foldStatus);
    // Activate 90-degree Hover Tabletop Top/Bottom Split whenever the foldable is half-folded
    // (preferring exact horizontal crease geometry when reported, or centered hinge split on square/wide foldables)
    const hasSpace = this.heightVp >= 480 && this.widthVp >= 420;
    this.isHoverTabletop = this.foldStatus === 'halfFolded' && hasSpace && (this.isHorizontalCrease || this.widthVp >= 560);
  }

  /**
   * Top-half display height in vp for 90-degree hover tabletop mode (strictly above the physical hinge crease).
   */
  hoverTopPaneHeightVp(): number {
    if (this.isHorizontalCrease && this.creaseTopVp >= 140 && this.creaseTopVp <= this.heightVp - 160) {
      return Math.floor(this.creaseTopVp);
    }
    return Math.round(this.heightVp * 0.44);
  }

  /**
   * Exact physical hinge crease gap in vp (supports wide HarmonyOS creases such as Mate X8 373px = ~120vp)
   * plus a 4vp visual breathing margin so zero pixels touch the avoidance zone.
   */
  hoverCreaseGapVp(): number {
    if (this.isHorizontalCrease && this.creaseHeightVp >= 12 && this.creaseHeightVp <= this.heightVp * 0.45) {
      return Math.ceil(this.creaseHeightVp) + 4;
    }
    return 44;
  }

  contentWidthVp(): number {
    return Math.max(280, this.widthVp - this.sideNavReservedVp);
  }

  static connect(): WindowInsets {
    const inst = AppStorageV2.connect(WindowInsets, 'molly_window_insets', () => new WindowInsets());
    return inst !== undefined ? inst : new WindowInsets();
  }
}
