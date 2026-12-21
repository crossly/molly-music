import { webview } from '@kit.ArkWeb';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ThemeTokens } from '../common/ThemeTokens';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { WindowInsets } from './WindowInsets';

const LOG_DOMAIN = 0x0000;
const LOG_TAG = 'MollyWebSignIn';

/**
 * Ephemeral incognito ArkWeb modal strictly for third-party plugin host.webSignIn(...).
 * Supports both cookie capture (polling WebCookieManager every 400ms until all `until` cookies exist)
 * and OAuth custom-scheme redirect capture (via `redirectPrefix` across all ArkWeb navigation hooks).
 */
@ComponentV2
export struct WebSignInSheet {
  private webController: webview.WebviewController = new webview.WebviewController();
  private pollTimer: number = -1;
  private redirectPollTimer: number = -1;
  private completed: boolean = false;
  private controllerAttached: boolean = false;
  private lastLoadedUrl: string = '';
  private defaultUserAgent: string = '';
  @Local pageLoading: boolean = true;
  @Local firstLoadDone: boolean = false;
  @Local renderCrashed: boolean = false;
  @Local webReloadSeq: number = 0;
  @Local currentUrlLabel: string = '';
  @Local store: AppStore = AppStore.instance();
  private insets: WindowInsets = WindowInsets.connect();

  private safeUrlLabel(raw: string): string {
    if (!raw || raw.length === 0) {
      return '';
    }
    const q = raw.indexOf('?');
    const h = raw.indexOf('#');
    let cut = raw.length;
    if (q >= 0 && q < cut) {
      cut = q;
    }
    if (h >= 0 && h < cut) {
      cut = h;
    }
    return raw.substring(0, cut);
  }

  private updateCurrentUrl(raw: string): void {
    const label = this.safeUrlLabel(raw);
    if (label.length > 0 && label !== this.currentUrlLabel) {
      this.currentUrlLabel = label;
      hilog.info(LOG_DOMAIN, LOG_TAG, 'nav %{public}s', label);
    }
  }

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
      this.renderCrashed = false;
      this.lastLoadedUrl = '';
      this.currentUrlLabel = this.safeUrlLabel(this.store.webSignInModal.url);
      this.stopCookiePolling();
      this.stopRedirectPolling();
      if (this.controllerAttached) {
        this.configureAndLoadUrl();
      }
    } else {
      this.stopCookiePolling();
      this.stopRedirectPolling();
      this.clearIncognitoCookies();
      this.controllerAttached = false;
      this.lastLoadedUrl = '';
      this.currentUrlLabel = '';
      this.pageLoading = false;
      this.firstLoadDone = false;
      this.renderCrashed = false;
    }
  }

  aboutToAppear(): void {
    if (this.store.webSignInModal.visible) {
      this.completed = false;
      this.pageLoading = true;
      this.firstLoadDone = false;
      this.renderCrashed = false;
      this.currentUrlLabel = this.safeUrlLabel(this.store.webSignInModal.url);
    }
  }

  aboutToDisappear(): void {
    this.stopCookiePolling();
    this.stopRedirectPolling();
    this.clearIncognitoCookies();
    this.controllerAttached = false;
    this.lastLoadedUrl = '';
  }

  private configureAndLoadUrl(): void {
    if (!this.controllerAttached || !this.store.webSignInModal.visible) {
      return;
    }
    this.stopCookiePolling();
    this.stopRedirectPolling();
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
      this.updateCurrentUrl(url);
      try {
        this.webController.loadUrl(url);
      } catch (_e) {
        // Ignore transient load error
      }
      if (this.store.webSignInModal.redirectPrefix.length === 0) {
        this.startCookiePolling();
      } else {
        this.startRedirectPolling();
      }
    }
  }

  private tryCompleteRedirect(candidateUrl: string, source: string): boolean {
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
      this.stopRedirectPolling();
      this.clearIncognitoCookies();
      hilog.info(LOG_DOMAIN, LOG_TAG, 'captured redirect via %{public}s prefix=%{public}s', source, this.safeUrlLabel(prefix));
      this.store.completeWebSignIn(candidateUrl);
      return true;
    }
    return false;
  }

  private startRedirectPolling(): void {
    this.stopRedirectPolling();
    this.redirectPollTimer = setInterval(() => {
      if (this.completed || !this.store.webSignInModal.visible) {
        this.stopRedirectPolling();
        return;
      }
      try {
        const cur = this.webController.getUrl() || '';
        if (cur.length > 0) {
          this.updateCurrentUrl(cur);
          this.tryCompleteRedirect(cur, 'poll');
        }
      } catch (_e) {
        // Controller may not be ready yet
      }
    }, 250);
  }

  private stopRedirectPolling(): void {
    if (this.redirectPollTimer !== -1) {
      clearInterval(this.redirectPollTimer);
      this.redirectPollTimer = -1;
    }
  }

  private reloadAfterCrash(): void {
    this.stopCookiePolling();
    this.stopRedirectPolling();
    this.controllerAttached = false;
    this.lastLoadedUrl = '';
    this.pageLoading = true;
    this.firstLoadDone = false;
    this.renderCrashed = false;
    this.webController = new webview.WebviewController();
    this.webReloadSeq += 1;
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
            this.stopRedirectPolling();
            this.clearIncognitoCookies();
            this.store.cancelWebSignIn('Cancelled by user');
          })

          Column({ space: 2 }) {
            Text(I18n.t('account.signIn'))
              .fontSize(ThemeTokens.FONT_SUBTITLE)
              .fontWeight(600)
              .fontColor($r('app.color.text_primary'))
            Text(this.currentUrlLabel.length > 0 ? this.currentUrlLabel : this.safeUrlLabel(this.store.webSignInModal.url))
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
          if (this.renderCrashed) {
            Column({ space: 12 }) {
              Text(I18n.t('common.error'))
                .fontSize(ThemeTokens.FONT_SUBTITLE)
                .fontWeight(600)
                .fontColor($r('app.color.text_primary'))
              Button(I18n.t('common.retry'))
                .height(40)
                .padding({ left: 22, right: 22 })
                .fontSize(ThemeTokens.FONT_BODY)
                .fontWeight(600)
                .fontColor(Color.White)
                .backgroundColor($r('app.color.accent_jasmine'))
                .borderRadius(20)
                .onClick(() => {
                  this.reloadAfterCrash();
                })
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
          } else {
            ForEach([this.webReloadSeq], (_seq: number) => {
              Web({
                src: '',
                controller: this.webController,
                incognitoMode: true
              })
                .width('100%')
                .height('100%')
                .javaScriptAccess(true)
                .domStorageAccess(true)
                .multiWindowAccess(false)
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
                .onOverrideUrlLoading((webResourceRequest): boolean => {
                  if (!webResourceRequest) {
                    return false;
                  }
                  let reqUrl = '';
                  try {
                    reqUrl = webResourceRequest.getRequestUrl() || '';
                  } catch (_e) {
                    reqUrl = '';
                  }
                  if (this.tryCompleteRedirect(reqUrl, 'override')) {
                    return true;
                  }
                  return false;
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
                  if (this.tryCompleteRedirect(reqUrl, 'intercept')) {
                    return true;
                  }
                  return false;
                })
                .onRefreshAccessedHistory((event) => {
                  if (event && typeof event.url === 'string' && event.url.length > 0) {
                    try {
                      const mainUrl = this.webController.getUrl() || '';
                      if (mainUrl.length > 0) {
                        this.updateCurrentUrl(mainUrl);
                        this.tryCompleteRedirect(mainUrl, 'history-main');
                      }
                    } catch (_e) {
                      // Ignore if controller is not ready
                    }
                    this.tryCompleteRedirect(event.url, 'history');
                  }
                })
                .onPageBegin((event) => {
                  if (event && typeof event.url === 'string' && event.url.length > 0) {
                    this.updateCurrentUrl(event.url);
                    if (this.tryCompleteRedirect(event.url, 'pageBegin')) {
                      return;
                    }
                  }
                  this.pageLoading = true;
                })
                .onPageEnd((event) => {
                  this.pageLoading = false;
                  this.firstLoadDone = true;
                  if (event && typeof event.url === 'string' && event.url.length > 0) {
                    this.updateCurrentUrl(event.url);
                    if (this.tryCompleteRedirect(event.url, 'pageEnd')) {
                      return;
                    }
                  }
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
                    if (errUrl.length > 0) {
                      hilog.warn(LOG_DOMAIN, LOG_TAG, 'error url=%{public}s', this.safeUrlLabel(errUrl));
                    }
                    if (this.tryCompleteRedirect(errUrl, 'error')) {
                      return;
                    }
                  }
                  this.pageLoading = false;
                  this.firstLoadDone = true;
                })
                .onHttpErrorReceive((event) => {
                  if (event && event.request && event.response) {
                    let errUrl = '';
                    let code = 0;
                    try {
                      errUrl = event.request.getRequestUrl() || '';
                      code = event.response.getResponseCode();
                    } catch (_e) {
                      errUrl = '';
                    }
                    if (errUrl.length > 0) {
                      hilog.warn(LOG_DOMAIN, LOG_TAG, 'http %{public}d url=%{public}s', code, this.safeUrlLabel(errUrl));
                    }
                  }
                })
                .onRenderExited(() => {
                  this.pageLoading = false;
                  this.firstLoadDone = true;
                  this.stopCookiePolling();
                  this.stopRedirectPolling();
                  this.renderCrashed = true;
                })
            }, (seq: number) => `web-signin-${seq}`)
          }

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
