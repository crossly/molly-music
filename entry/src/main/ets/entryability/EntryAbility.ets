import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { display, window } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { motion } from '@kit.MultimodalAwarenessKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppStore } from '../store/AppStore';
import { AppLifecycleState } from '../common/AppLifecycleState';
import { I18n } from '../common/I18n';
import { HoldingHandState, WindowInsets } from '../components/WindowInsets';
import { FoldStatusName } from '../common/BreakpointSystem';

const DOMAIN = 0x0001;
const TAG = 'MollyEntryAbility';

export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | null = null;
  private avoidAreaCallback: ((data: window.AvoidAreaOptions) => void) | null = null;
  private windowSizeCallback: ((size: window.Size) => void) | null = null;
  private pendingDeepLink: string = '';
  private foldListenerBound: boolean = false;
  private holdingHandBound: boolean = false;
  private operatingHandBound: boolean = false;
  private handDebounceTimer: number = -1;
  private deferredInitTimer: number = -1;
  private handInitTimer: number = -1;
  private latestHoldingState: HoldingHandState = 'unknown';
  private destroyed: boolean = false;

  private foldStatusCb: (status: display.FoldStatus) => void = (status: display.FoldStatus) => {
    if (this.destroyed) {
      return;
    }
    const insets = WindowInsets.connect();
    insets.updateFoldStatus(this.mapFoldStatus(status));
    if (this.mainWindow) {
      this.refreshFoldCrease(this.mainWindow, insets);
    }
  };

  private holdingHandCb: (status: motion.HoldingHandStatus) => void = (status: motion.HoldingHandStatus) => {
    if (this.destroyed || !this.canUseMotionAwareness()) {
      return;
    }
    const mapped = this.mapHoldingHand(status);
    this.latestHoldingState = mapped;
    this.scheduleHandUpdate(mapped, 340);
  };

  private operatingHandCb: (status: motion.OperatingHandStatus) => void = (status: motion.OperatingHandStatus) => {
    if (this.destroyed || !this.canUseMotionAwareness()) {
      return;
    }
    // Only defer to operating-hand touch inference when not clearly single-hand held
    if (this.latestHoldingState === 'left' || this.latestHoldingState === 'right') {
      return;
    }
    const mapped = this.mapOperatingHand(status);
    if (mapped === 'left' || mapped === 'right') {
      this.scheduleHandUpdate(mapped, 280);
    }
  };

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onCreate');
    this.pendingDeepLink = this.extractDeepLink(want);
    // Fast synchronous shell (< 2ms): settings, theme, language, and cached home snapshot
    AppStore.instance().initFast(this.context);
    this.syncColorMode(this.context.config.colorMode);
  }

  private scheduleDeferredInit(): void {
    if (this.destroyed || this.deferredInitTimer !== -1) {
      return;
    }
    this.deferredInitTimer = setTimeout(() => {
      this.deferredInitTimer = -1;
      if (this.destroyed) {
        return;
      }
      AppStore.instance().initDeferred().then(() => {
        if (this.destroyed) {
          return;
        }
        if (this.pendingDeepLink.length > 0) {
          const uri = this.pendingDeepLink;
          this.pendingDeepLink = '';
          AppStore.instance().handleDeepLink(uri);
        }
        this.syncColorMode(this.context.config.colorMode);
      }).catch((err: Error) => {
        if (this.destroyed) {
          return;
        }
        hilog.error(DOMAIN, TAG, 'AppStore deferred init failed: %{public}s', err.message);
      });
    }, 0);
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onNewWant');
    const deepLink = this.extractDeepLink(want);
    if (deepLink.length > 0) {
      const appStore = AppStore.instance();
      if (appStore.ready) {
        appStore.handleDeepLink(deepLink);
      } else {
        this.pendingDeepLink = deepLink;
      }
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onWindowStageCreate');
    // Apply full-screen immersive layout & matching window surface color BEFORE Frame 1 loads
    const isDark = AppStore.instance().isDark;
    try {
      const preWin = windowStage.getMainWindowSync();
      this.mainWindow = preWin;
      preWin.setWindowLayoutFullScreen(true).catch((_e: Error) => {
        // Non-fatal on some form factors
      });
      try {
        preWin.setWindowBackgroundColor(isDark ? '#0B0B0D' : '#F7F5F4');
      } catch (_bgErr) {
        // Ignore if unsupported
      }
      this.applySystemBarColors(isDark);
    } catch (_preErr) {
      // Fallback to post-loadContent configuration
    }

    windowStage.loadContent('pages/Index', (err) => {
      if (err && err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load pages/Index: %{public}s', JSON.stringify(err));
        return;
      }
      try {
        const win = windowStage.getMainWindowSync();
        this.configureImmersiveWindow(win);
      } catch (_syncErr) {
        windowStage.getMainWindow().then((win: window.Window) => {
          if (this.destroyed) {
            return;
          }
          this.configureImmersiveWindow(win);
        }).catch((winErr: Error) => {
          hilog.error(DOMAIN, TAG, 'getMainWindow failed: %{public}s', winErr.message);
        });
      }
      // Yield once so Frame 1 commits to RenderService unblocked, then run plugin/AVSession init
      this.scheduleDeferredInit();
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onWindowStageDestroy');
    if (this.deferredInitTimer !== -1) {
      clearTimeout(this.deferredInitTimer);
      this.deferredInitTimer = -1;
    }
    if (this.handInitTimer !== -1) {
      clearTimeout(this.handInitTimer);
      this.handInitTimer = -1;
    }
    this.unbindWindowListeners();
    this.mainWindow = null;
    this.unbindFoldDisplayObserver();
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    this.syncColorMode(newConfig.colorMode);
    const store = AppStore.instance();
    if (store.settings.language === 'system') {
      I18n.setLanguage('system');
      const nextLang = I18n.language();
      if (store.language !== nextLang) {
        store.language = nextLang;
      }
    }
  }

  onForeground(): void {
    AppLifecycleState.connect().inBackground = false;
    if (this.mainWindow !== null) {
      this.scheduleHandObserverBind();
    }
  }

  onBackground(): void {
    AppLifecycleState.connect().inBackground = true;
    if (this.handInitTimer !== -1) {
      clearTimeout(this.handInitTimer);
      this.handInitTimer = -1;
    }
    this.unbindHandGestureObservers();
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onDestroy');
    this.destroyed = true;
    if (this.deferredInitTimer !== -1) {
      clearTimeout(this.deferredInitTimer);
      this.deferredInitTimer = -1;
    }
    if (this.handInitTimer !== -1) {
      clearTimeout(this.handInitTimer);
      this.handInitTimer = -1;
    }
    this.unbindWindowListeners();
    this.mainWindow = null;
    this.unbindHandGestureObservers();
    this.unbindFoldDisplayObserver();
    AppStore.instance().destroy();
  }

  private canUseMotionAwareness(): boolean {
    try {
      return deviceInfo.deviceType === 'phone' &&
        deviceInfo.sdkApiVersion >= 20 &&
        canIUse('SystemCapability.MultimodalAwareness.Motion');
    } catch (_e) {
      return false;
    }
  }

  private scheduleHandObserverBind(): void {
    if (this.destroyed || !this.canUseMotionAwareness() || (this.holdingHandBound && this.operatingHandBound)) {
      return;
    }
    if (this.handInitTimer !== -1) {
      clearTimeout(this.handInitTimer);
    }
    this.handInitTimer = setTimeout(() => {
      this.handInitTimer = -1;
      if (this.destroyed || !this.canUseMotionAwareness()) {
        return;
      }
      this.bindHandGestureObservers();
    }, 180);
  }

  private mapHoldingHand(status: motion.HoldingHandStatus): HoldingHandState {
    if (!this.canUseMotionAwareness()) {
      return 'unknown';
    }
    try {
      if (status === motion.HoldingHandStatus.LEFT_HAND_HELD) {
        return 'left';
      }
      if (status === motion.HoldingHandStatus.RIGHT_HAND_HELD) {
        return 'right';
      }
      if (status === motion.HoldingHandStatus.BOTH_HANDS_HELD) {
        return 'both';
      }
      if (status === motion.HoldingHandStatus.NOT_HELD) {
        return 'none';
      }
    } catch (_e) {
      // Enum unavailable on this device or API level
    }
    return 'unknown';
  }

  private mapOperatingHand(status: motion.OperatingHandStatus): HoldingHandState {
    if (!this.canUseMotionAwareness()) {
      return 'unknown';
    }
    try {
      if (status === motion.OperatingHandStatus.LEFT_HAND_OPERATED) {
        return 'left';
      }
      if (status === motion.OperatingHandStatus.RIGHT_HAND_OPERATED) {
        return 'right';
      }
    } catch (_e) {
      // Enum unavailable on this device or API level
    }
    return 'unknown';
  }

  private scheduleHandUpdate(nextState: HoldingHandState, delayMs: number): void {
    if (this.handDebounceTimer !== -1) {
      clearTimeout(this.handDebounceTimer);
      this.handDebounceTimer = -1;
    }
    if (this.destroyed) {
      return;
    }
    if (nextState !== 'left' && nextState !== 'right') {
      WindowInsets.connect().updateHoldingHand(nextState);
      return;
    }
    this.handDebounceTimer = setTimeout(() => {
      this.handDebounceTimer = -1;
      if (this.destroyed) {
        return;
      }
      WindowInsets.connect().updateHoldingHand(nextState);
    }, delayMs);
  }

  private bindHandGestureObservers(): void {
    if (this.destroyed || !this.canUseMotionAwareness()) {
      return;
    }

    // Seed initial edge from recent operating hand when available
    try {
      const recent = this.mapOperatingHand(motion.getRecentOperatingHandStatus());
      if (recent === 'left' || recent === 'right') {
        WindowInsets.connect().updateHoldingHand(recent);
      }
    } catch (_e) {
      // Unsupported on older OS or emulator
    }

    // Primary: HarmonyOS Smart Holding-Hand Awareness (API 20+)
    if (!this.holdingHandBound) {
      try {
        motion.on('holdingHandChanged', this.holdingHandCb);
        this.holdingHandBound = true;
        hilog.info(DOMAIN, TAG, 'Subscribed to holdingHandChanged');
      } catch (err) {
        hilog.info(DOMAIN, TAG, 'holdingHandChanged unavailable: %{public}s', String(err));
      }
    }

    // Secondary: Operating-Hand Touch Awareness (API 15+, fallback for two-hand / desk posture)
    if (!this.operatingHandBound) {
      try {
        motion.on('operatingHandChanged', this.operatingHandCb);
        this.operatingHandBound = true;
        hilog.info(DOMAIN, TAG, 'Subscribed to operatingHandChanged');
      } catch (err) {
        hilog.info(DOMAIN, TAG, 'operatingHandChanged unavailable: %{public}s', String(err));
      }
    }
  }

  private unbindHandGestureObservers(): void {
    if (this.handDebounceTimer !== -1) {
      clearTimeout(this.handDebounceTimer);
      this.handDebounceTimer = -1;
    }
    this.latestHoldingState = 'unknown';
    if (this.holdingHandBound) {
      try {
        motion.off('holdingHandChanged', this.holdingHandCb);
      } catch (_e) {
        // Safe cleanup
      }
      this.holdingHandBound = false;
    }
    if (this.operatingHandBound) {
      try {
        motion.off('operatingHandChanged', this.operatingHandCb);
      } catch (_e) {
        // Safe cleanup
      }
      this.operatingHandBound = false;
    }
  }

  private mapFoldStatus(status: display.FoldStatus): FoldStatusName {
    if (status === display.FoldStatus.FOLD_STATUS_EXPANDED) {
      return 'expanded';
    }
    if (status === display.FoldStatus.FOLD_STATUS_HALF_FOLDED) {
      return 'halfFolded';
    }
    if (status === display.FoldStatus.FOLD_STATUS_FOLDED) {
      return 'folded';
    }
    return 'unknown';
  }

  private refreshFoldCrease(win: window.Window, insets: WindowInsets): void {
    try {
      if (!display.isFoldable()) {
        return;
      }
      const uiContext = win.getUIContext();
      const region = display.getCurrentFoldCreaseRegion();
      if (region && region.creaseRects && region.creaseRects.length > 0) {
        const rect = region.creaseRects[0];
        const wVp = uiContext.px2vp(rect.width);
        const hVp = uiContext.px2vp(rect.height);
        const topVp = uiContext.px2vp(rect.top);
        const isHoriz = wVp > hVp && hVp > 0;
        insets.updateCreaseRegion(topVp, hVp, isHoriz);
      }
    } catch (_e) {
      // Ignore on devices without crease metadata
    }
  }

  private unbindFoldDisplayObserver(): void {
    if (this.foldListenerBound) {
      try {
        display.off('foldStatusChange', this.foldStatusCb);
      } catch (_e) {
        // Safe cleanup
      }
      this.foldListenerBound = false;
    }
  }

  private bindFoldDisplayObserver(insets: WindowInsets): void {
    try {
      if (display.isFoldable()) {
        insets.updateFoldStatus(this.mapFoldStatus(display.getFoldStatus()));
        if (!this.foldListenerBound) {
          display.on('foldStatusChange', this.foldStatusCb);
          this.foldListenerBound = true;
        }
      }
    } catch (_e) {
      // Non-foldable or restricted form factor
    }
  }

  private extractDeepLink(want: Want): string {
    if (want && want.uri && want.uri.length > 0) {
      const uri = want.uri.trim();
      const lower = uri.toLowerCase();
      if (lower.startsWith('mygo-music://') || lower.startsWith('molly-music://')) {
        return uri;
      }
    }
    return '';
  }

  private syncColorMode(systemMode: ConfigurationConstant.ColorMode | undefined): void {
    const store = AppStore.instance();
    const pref = store.settings.appearance;
    let isDark = false;
    if (pref === 'dark') {
      isDark = true;
    } else if (pref === 'light') {
      isDark = false;
    } else {
      if (systemMode === undefined || systemMode === ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET) {
        return;
      }
      isDark = systemMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    }
    store.isDark = isDark;
    this.applySystemBarColors(isDark);
  }

  private applySystemBarColors(isDark: boolean): void {
    if (!this.mainWindow) {
      return;
    }
    const props: window.SystemBarProperties = {
      statusBarColor: '#00000000',
      navigationBarColor: '#00000000',
      statusBarContentColor: isDark ? '#F5F7F5' : '#141615',
      navigationBarContentColor: isDark ? '#F5F7F5' : '#141615'
    };
    this.mainWindow.setWindowSystemBarProperties(props).catch((_e: Error) => {
      // Ignore unsupported window bar properties on desktop/2in1
    });
  }

  private unbindWindowListeners(): void {
    const win = this.mainWindow;
    if (win !== null) {
      if (this.avoidAreaCallback !== null) {
        try {
          win.off('avoidAreaChange', this.avoidAreaCallback);
        } catch (_e) {
          // Safe cleanup
        }
      }
      if (this.windowSizeCallback !== null) {
        try {
          win.off('windowSizeChange', this.windowSizeCallback);
        } catch (_e) {
          // Safe cleanup
        }
      }
    }
    this.avoidAreaCallback = null;
    this.windowSizeCallback = null;
  }

  private configureImmersiveWindow(win: window.Window): void {
    this.unbindWindowListeners();
    this.mainWindow = win;
    win.setWindowLayoutFullScreen(true).catch((_e: Error) => {
      // Non-fatal on some form factors
    });

    const insets = WindowInsets.connect();
    this.bindFoldDisplayObserver(insets);
    this.refreshWindowMetrics(win, insets);
    this.syncColorMode(this.context.config.colorMode);
    this.scheduleHandObserverBind();

    this.avoidAreaCallback = (data: window.AvoidAreaOptions) => {
      if (this.destroyed || this.mainWindow !== win) {
        return;
      }
      try {
        const uiContext = win.getUIContext();
        if (data.type === window.AvoidAreaType.TYPE_SYSTEM) {
          insets.statusBarVp = Math.max(0, uiContext.px2vp(data.area.topRect.height));
        } else if (data.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
          insets.navBarVp = Math.max(0, uiContext.px2vp(data.area.bottomRect.height));
        } else if (data.type === window.AvoidAreaType.TYPE_CUTOUT) {
          insets.updateHorizontalCutouts(
            uiContext.px2vp(data.area.leftRect.width),
            uiContext.px2vp(data.area.rightRect.width)
          );
        }
      } catch (_err) {
        // Ignore transient window UIContext errors
      }
    };
    try {
      win.on('avoidAreaChange', this.avoidAreaCallback);
    } catch (err) {
      this.avoidAreaCallback = null;
      hilog.warn(DOMAIN, TAG, 'avoidAreaChange registration failed: %{public}s', String(err));
    }

    this.windowSizeCallback = (size: window.Size) => {
      if (this.destroyed || this.mainWindow !== win) {
        return;
      }
      try {
        const uiContext = win.getUIContext();
        insets.updateSize(uiContext.px2vp(size.width), uiContext.px2vp(size.height));
        this.refreshCutoutInsets(win, insets);
        this.refreshFoldCrease(win, insets);
      } catch (_err) {
        // Ignore transient window UIContext errors
      }
    };
    try {
      win.on('windowSizeChange', this.windowSizeCallback);
    } catch (err) {
      this.windowSizeCallback = null;
      hilog.warn(DOMAIN, TAG, 'windowSizeChange registration failed: %{public}s', String(err));
    }
  }

  private refreshCutoutInsets(win: window.Window, insets: WindowInsets): void {
    try {
      const uiContext = win.getUIContext();
      const cutout = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      insets.updateHorizontalCutouts(
        uiContext.px2vp(cutout.leftRect.width),
        uiContext.px2vp(cutout.rightRect.width)
      );
    } catch (_err) {
      // Ignore if cutout API unavailable
    }
  }

  private refreshWindowMetrics(win: window.Window, insets: WindowInsets): void {
    try {
      const uiContext = win.getUIContext();
      const props = win.getWindowProperties();
      const rect = props.windowRect;
      insets.updateSize(uiContext.px2vp(rect.width), uiContext.px2vp(rect.height));

      const sysArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      insets.statusBarVp = Math.max(0, uiContext.px2vp(sysArea.topRect.height));

      const navArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      insets.navBarVp = Math.max(0, uiContext.px2vp(navArea.bottomRect.height));

      this.refreshCutoutInsets(win, insets);
      this.refreshFoldCrease(win, insets);
    } catch (_err) {
      // Keep defaults
    }
  }
}
