import { AppStorageV2 } from '@kit.ArkUI';

/**
 * Shared reactive foreground/background lifecycle state so active UI animation loops
 * (displaySync, Canvas, timers) pause immediately when the app enters the background.
 */
@ObservedV2
export class AppLifecycleState {
  @Trace inBackground: boolean = false;

  static connect(): AppLifecycleState {
    return AppStorageV2.connect(AppLifecycleState, 'AppLifecycleState', () => new AppLifecycleState())!;
  }
}
