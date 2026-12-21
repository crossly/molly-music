import { curves, UIContext } from '@kit.ArkUI';

/**
 * Unified Apple-grade motion language for Molly Music.
 * Every state change uses one consistent set of springs & easings and respects reduceMotion.
 */
export class MotionTokens {
  static readonly DURATION_MICRO: number = 140;
  static readonly DURATION_FAST: number = 220;
  static readonly DURATION_STANDARD: number = 320;
  static readonly DURATION_SHEET: number = 420;
  static readonly DURATION_AMBIENT: number = 650;

  static snappyCurve(reduceMotion: boolean): ICurve {
    if (reduceMotion) {
      return curves.initCurve(Curve.EaseOut);
    }
    return curves.springMotion(0.32, 0.86);
  }

  static smoothCurve(reduceMotion: boolean): ICurve {
    if (reduceMotion) {
      return curves.initCurve(Curve.EaseOut);
    }
    return curves.springMotion(0.42, 0.90);
  }

  static gentleCurve(reduceMotion: boolean): ICurve {
    if (reduceMotion) {
      return curves.initCurve(Curve.Linear);
    }
    return curves.springMotion(0.55, 0.95);
  }

  private static buildAnimateParam(reduceMotion: boolean, durationMs: number, curve: ICurve): AnimateParam {
    if (reduceMotion) {
      return { duration: Math.min(durationMs, 120), curve: curve };
    }
    if (durationMs > 0) {
      return { duration: durationMs, curve: curve };
    }
    return { curve: curve };
  }

  static animate(reduceMotion: boolean, durationMs: number, curve: ICurve, fn: () => void): void {
    animateTo(MotionTokens.buildAnimateParam(reduceMotion, durationMs, curve), fn);
  }

  static animateWithContext(
    uiContext: UIContext,
    reduceMotion: boolean,
    durationMs: number,
    curve: ICurve,
    fn: () => void
  ): void {
    uiContext.animateTo(MotionTokens.buildAnimateParam(reduceMotion, durationMs, curve), fn);
  }

  private static animateSpring(reduceMotion: boolean, fallbackDurationMs: number, curve: ICurve, fn: () => void): void {
    // Omit duration for springMotion curves so physics response & damping govern settling.
    const duration = reduceMotion ? fallbackDurationMs : 0;
    animateTo(MotionTokens.buildAnimateParam(reduceMotion, duration, curve), fn);
  }

  static animateSnappy(reduceMotion: boolean, fn: () => void): void {
    MotionTokens.animateSpring(reduceMotion, MotionTokens.DURATION_FAST, MotionTokens.snappyCurve(reduceMotion), fn);
  }

  static animateSmooth(reduceMotion: boolean, fn: () => void): void {
    MotionTokens.animateSpring(reduceMotion, MotionTokens.DURATION_STANDARD, MotionTokens.smoothCurve(reduceMotion), fn);
  }

  static animateSheet(reduceMotion: boolean, fn: () => void): void {
    MotionTokens.animateSpring(reduceMotion, MotionTokens.DURATION_SHEET, MotionTokens.smoothCurve(reduceMotion), fn);
  }
}
