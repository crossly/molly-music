import { webview } from '@kit.ArkWeb';
import { ThemeTokens } from '../common/ThemeTokens';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { WindowInsets } from './WindowInsets';

/**
 * Ephemeral incognito ArkWeb modal strictly for third-party plugin host.webSignIn(...) cookie capture.
 * Polls WebCookieManager.fetchCookieSync(cookiesOf, true) every 400ms until all `until` cookies exist.
 */
@ComponentV2
export struct WebSignInSheet {
  private webController: webview.WebviewController = new webview.WebviewController();
  private pollTimer: number = -1;
  private completed: boolean = false;
  private controllerAttached: boolean = false;
  private lastLoadedUrl: string = '';
  private defaultUserAgent: string = '';
  @Local pageLoading: boolean = true;
  @Local firstLoadDone: boolean = false;
  @Local store: AppStore = AppStore.instance();
  private insets: WindowInsets = WindowInsets.connect();

  private clearIncognitoCookies(): void {
    try {
      webview.WebCookieManager.clearAllCookiesSync(true);
    } catch (_e) {
      // Ignore if cookie manager is not ready
    }
  }

  @Monitor('store.webSignInModal')
  onVisibleChange(): void {
    if (this.store.webSignInModal.visible) {
      this.completed = false;
      this.pageLoading = true;
      this.firstLoadDone = false;
      this.lastLoadedUrl = '';
      this.stopCookiePolling();
      if (this.controllerAttached) {
        this.configureAndLoadUrl();
      }
    } else {
      this.stopCookiePolling();
      this.clearIncognitoCookies();
      this.controllerAttached = false;
      this.lastLoadedUrl = '';
      this.pageLoading = false;
      this.firstLoadDone = false;
    }
  }

  aboutToAppear(): void {
    if (this.store.webSignInModal.visible) {
      this.completed = false;
      this.pageLoading = true;
      this.firstLoadDone = false;
    }
  }

  aboutToDisappear(): void {
    this.stopCookiePolling();
    this.clearIncognitoCookies();
    this.controllerAttached = false;
    this.lastLoadedUrl = '';
  }

  private configureAndLoadUrl(): void {
    if (!this.controllerAttached || !this.store.webSignInModal.visible) {
      return;
    }
    this.stopCookiePolling();
    try {
      webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(true);
    } catch (_e) {
      // Ignore if third-party cookie toggle is unsupported
    }
    const ua = this.store.webSignInModal.userAgent;
    if (ua && ua.length > 0) {
      try {
        this.webController.setCustomUserAgent(ua);
      } catch (_e) {
        // Ignore if custom UA unsupported
      }
    } else if (this.defaultUserAgent.length > 0) {
      try {
        this.webController.setCustomUserAgent(this.defaultUserAgent);
      } catch (_e) {
        // Ignore if restoring default UA unsupported
      }
    }
    const url = this.store.webSignInModal.url;
    if (url && url.length > 0 && url !== this.lastLoadedUrl) {
      this.clearIncognitoCookies();
      this.lastLoadedUrl = url;
      try {
        this.webController.loadUrl(url);
      } catch (_e) {
        // Ignore transient load error
      }
      if (this.store.webSignInModal.redirectPrefix.length === 0) {
        this.startCookiePolling();
      }
    }
  }

  private tryCompleteRedirect(candidateUrl: string): boolean {
    if (this.completed || !this.store.webSignInModal.visible) {
      return false;
    }
    const prefix = this.store.webSignInModal.redirectPrefix;
    if (prefix.length === 0 || candidateUrl.length === 0) {
      return false;
    }
    if (candidateUrl.toLowerCase().startsWith(prefix.toLowerCase())) {
      this.completed = true;
      this.stopCookiePolling();
      this.clearIncognitoCookies();
      this.store.completeWebSignIn(candidateUrl);
      return true;
    }
    return false;
  }

  private startCookiePolling(): void {
    this.stopCookiePolling();
    this.pollTimer = setInterval(() => {
      this.checkCookiesNow();
    }, 400);
  }

  private checkCookiesNow(): void {
    if (!this.store.webSignInModal.visible || this.completed) {
      this.stopCookiePolling();
      return;
    }
    const targetUrl = this.store.webSignInModal.cookiesOf;
    const requiredNames = this.store.webSignInModal.until;
    if (!targetUrl || targetUrl.length === 0) {
      return;
    }
    try {
      let primaryCookies = '';
      try {
        primaryCookies = webview.WebCookieManager.fetchCookieSync(targetUrl, true) || '';
      } catch (_e1) {
        primaryCookies = '';
      }
      let cookieStr = primaryCookies;
      if (targetUrl.toLowerCase().indexOf('music.youtube.com') >= 0) {
        let ytCookies = '';
        try {
          ytCookies = webview.WebCookieManager.fetchCookieSync('https://www.youtube.com', true) || '';
        } catch (_e2) {
          ytCookies = '';
        }
        cookieStr = this.mergeCookieStrings(primaryCookies, ytCookies);
      }
      if (cookieStr.length === 0) {
        return;
      }
      if (this.hasAllCookies(cookieStr, requiredNames)) {
        this.completed = true;
        this.stopCookiePolling();
        this.clearIncognitoCookies();
        this.store.completeWebSignIn(cookieStr);
      }
    } catch (_err) {
      // Cookie store not ready yet
    }
  }

  private mergeCookieStrings(primary: string, secondary: string): string {
    const order: string[] = [];
    const seen: Map<string, string> = new Map<string, string>();
    const appendCookies = (raw: string): void => {
      if (!raw || raw.length === 0) {
        return;
      }
      const parts = raw.split(';');
      for (let i = 0; i < parts.length; i++) {
        const seg = parts[i].trim();
        const eq = seg.indexOf('=');
        if (eq <= 0) {
          continue;
        }
        const name = seg.substring(0, eq).trim();
        const val = seg.substring(eq + 1).trim();
        if (name.length === 0 || val.length === 0) {
          continue;
        }
        if (!seen.has(name)) {
          order.push(name);
          seen.set(name, val);
        }
      }
    };
    appendCookies(primary);
    appendCookies(secondary);
    const out: string[] = [];
    for (let i = 0; i < order.length; i++) {
      const name = order[i];
      const val = seen.get(name);
      if (val !== undefined) {
        out.push(`${name}=${val}`);
      }
    }
    return out.join('; ');
  }

  private stopCookiePolling(): void {
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private hasAllCookies(cookieHeader: string, required: string[]): boolean {
    if (required.length === 0) {
      return cookieHeader.length > 0;
    }
    const parts = cookieHeader.split(';');
    const present: Record<string, boolean> = {};
    for (let i = 0; i < parts.length; i++) {
      const seg = parts[i].trim();
      const eq = seg.indexOf('=');
      if (eq > 0) {
        const name = seg.substring(0, eq).trim();
        const val = seg.substring(eq + 1).trim();
        if (name.length > 0 && val.length > 0) {
          present[name] = true;
        }
      }
    }
    for (let i = 0; i < required.length; i++) {
      if (!present[required[i]]) {
        return false;
      }
    }
    return true;
  }

  build() {
    if (this.store.webSignInModal.visible) {
      Column() {
        // Modal header bar
        Row({ space: 10 }) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(16)
              .fontColor([$r('app.color.text_primary')])
          }
          .width(34)
          .height(34)
          .backgroundColor($r('app.color.surface_elevated'))
          .onClick(() => {
            this.stopCookiePolling();
            this.clearIncognitoCookies();
            this.store.cancelWebSignIn('Cancelled by user');
          })

          Column({ space: 2 }) {
            Text(I18n.t('account.signIn'))
              .fontSize(ThemeTokens.FONT_SUBTITLE)
              .fontWeight(600)
              .fontColor($r('app.color.text_primary'))
            Text(this.store.webSignInModal.url)
              .fontSize(ThemeTokens.FONT_MICRO)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          if (this.pageLoading) {
            LoadingProgress()
              .width(20)
              .height(20)
              .color($r('app.color.accent_jasmine'))
          }
        }
        .width('100%')
        .padding({
          left: 16,
          right: 16,
          top: this.insets.statusBarVp + 8,
          bottom: 10
        })
        .backgroundColor($r('app.color.surface_card'))
        .border({
          width: { bottom: 0.6 },
          color: $r('app.color.divider_subtle')
        })

        Stack({ alignContent: Alignment.Center }) {
          Web({
            src: '',
            controller: this.webController,
            incognitoMode: true
          })
            .width('100%')
            .height('100%')
            .javaScriptAccess(true)
            .domStorageAccess(true)
            .mixedMode(MixedMode.None)
            .onControllerAttached(() => {
              this.controllerAttached = true;
              if (this.defaultUserAgent.length === 0) {
                try {
                  this.defaultUserAgent = this.webController.getUserAgent();
                } catch (_e) {
                  // Ignore if default UA lookup is unavailable
                }
              }
              this.configureAndLoadUrl();
            })
            .onLoadIntercept((event): boolean => {
              if (!event || !event.data) {
                return false;
              }
              let reqUrl = '';
              try {
                reqUrl = event.data.getRequestUrl() || '';
              } catch (_e) {
                reqUrl = '';
              }
              return this.tryCompleteRedirect(reqUrl);
            })
            .onPageBegin((event) => {
              if (event && typeof event.url === 'string' && this.tryCompleteRedirect(event.url)) {
                return;
              }
              this.pageLoading = true;
            })
            .onPageEnd(() => {
              this.pageLoading = false;
              this.firstLoadDone = true;
              if (this.lastLoadedUrl.length > 0 && this.store.webSignInModal.redirectPrefix.length === 0) {
                this.checkCookiesNow();
              }
            })
            .onErrorReceive((event) => {
              if (event && event.request) {
                let errUrl = '';
                try {
                  errUrl = event.request.getRequestUrl() || '';
                } catch (_e) {
                  errUrl = '';
                }
                if (this.tryCompleteRedirect(errUrl)) {
                  return;
                }
              }
              this.pageLoading = false;
              this.firstLoadDone = true;
            })

          if (this.pageLoading && !this.firstLoadDone) {
            Column({ space: 10 }) {
              LoadingProgress()
                .width(34)
                .height(34)
                .color($r('app.color.accent_jasmine'))
              Text(I18n.t('common.loading'))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontColor($r('app.color.text_secondary'))
            }
            .padding({ left: 24, right: 24, top: 18, bottom: 18 })
            .borderRadius(ThemeTokens.RADIUS_LG)
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
            .border({ width: 0.8, color: ThemeTokens.glassBorderColor(this.store.isDark) })
          }
        }
        .layoutWeight(1)
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.surface_page'))
      .transition(TransitionEffect.translate({ y: 40 }).combine(TransitionEffect.OPACITY))
    }
  }
}
