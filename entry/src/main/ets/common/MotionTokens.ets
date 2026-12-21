import { curves } from '@kit.ArkUI';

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

  static animate(reduceMotion: boolean, durationMs: number, curve: ICurve, fn: () => void): void {
    animateTo({
      duration: reduceMotion ? Math.min(durationMs, 120) : durationMs,
      curve: curve
    }, fn);
  }

  static animateSnappy(reduceMotion: boolean, fn: () => void): void {
    MotionTokens.animate(reduceMotion, MotionTokens.DURATION_FAST, MotionTokens.snappyCurve(reduceMotion), fn);
  }

  static animateSmooth(reduceMotion: boolean, fn: () => void): void {
    MotionTokens.animate(reduceMotion, MotionTokens.DURATION_STANDARD, MotionTokens.smoothCurve(reduceMotion), fn);
  }

  static animateSheet(reduceMotion: boolean, fn: () => void): void {
    MotionTokens.animate(reduceMotion, MotionTokens.DURATION_SHEET, MotionTokens.smoothCurve(reduceMotion), fn);
  }
}
