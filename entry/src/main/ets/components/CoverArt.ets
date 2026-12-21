import { http } from '@kit.NetworkKit';
import { image } from '@kit.ImageKit';
import { fileUri } from '@kit.CoreFileKit';
import { sizedImageUrl } from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { AppStore } from '../store/AppStore';

/**
 * Bounded in-memory LRU cache + in-flight deduplication loader for plugin cover images
 * requiring custom HTTP requestHeaders (Referer / Authorization / Cookie).
 */
class HeaderImageLoader {
  private static readonly MAX_ENTRIES: number = 60;
  private static cache: Map<string, image.PixelMap> = new Map<string, image.PixelMap>();
  private static inflight: Map<string, Promise<image.PixelMap | null>> = new Map<string, Promise<image.PixelMap | null>>();

  static getCached(key: string): image.PixelMap | null {
    const existing = HeaderImageLoader.cache.get(key);
    if (existing !== undefined) {
      // Refresh LRU recency
      HeaderImageLoader.cache.delete(key);
      HeaderImageLoader.cache.set(key, existing);
      return existing;
    }
    return null;
  }

  static load(key: string, url: string, headers: Record<string, string>): Promise<image.PixelMap | null> {
    const cached = HeaderImageLoader.getCached(key);
    if (cached !== null) {
      return Promise.resolve(cached);
    }
    const pending = HeaderImageLoader.inflight.get(key);
    if (pending !== undefined) {
      return pending;
    }
    const promise: Promise<image.PixelMap | null> = HeaderImageLoader.fetchAndDecode(url, headers)
      .then((pm: image.PixelMap | null): image.PixelMap | null => {
        HeaderImageLoader.inflight.delete(key);
        if (pm !== null) {
          HeaderImageLoader.putCache(key, pm);
        }
        return pm;
      })
      .catch((): image.PixelMap | null => {
        HeaderImageLoader.inflight.delete(key);
        return null;
      });
    HeaderImageLoader.inflight.set(key, promise);
    return promise;
  }

  private static putCache(key: string, pm: image.PixelMap): void {
    if (HeaderImageLoader.cache.has(key)) {
      HeaderImageLoader.cache.delete(key);
    }
    while (HeaderImageLoader.cache.size >= HeaderImageLoader.MAX_ENTRIES) {
      const iter = HeaderImageLoader.cache.keys();
      const oldest = iter.next();
      if (oldest.done || oldest.value === undefined) {
        break;
      }
      HeaderImageLoader.cache.delete(oldest.value);
    }
    HeaderImageLoader.cache.set(key, pm);
  }

  private static async fetchAndDecode(url: string, headers: Record<string, string>): Promise<image.PixelMap | null> {
    const req = http.createHttp();
    let imgSource: image.ImageSource | null = null;
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: headers,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        maxLimit: 10 * 1024 * 1024,
        connectTimeout: 10000,
        readTimeout: 15000
      };
      const resp = await req.request(url, options);
      const status = Number(resp.responseCode);
      if (status < 200 || status >= 300) {
        return null;
      }
      if (!(resp.result instanceof ArrayBuffer) || resp.result.byteLength === 0) {
        return null;
      }
      imgSource = image.createImageSource(resp.result);
      const pm = await imgSource.createPixelMap();
      return pm;
    } catch (_e) {
      return null;
    } finally {
      if (imgSource !== null) {
        try {
          imgSource.release().catch(() => {
            // Ignore ImageSource release error
          });
        } catch (_e) {
          // Ignore ImageSource release error
        }
      }
      try {
        req.destroy();
      } catch (_e) {
        // Ignore http destroy error
      }
    }
  }
}

/**
 * Smart native cover art with sizedImageUrl, plugin requestHeaders auth loader,
 * bare local sandbox path fileUri conversion, Crimson-ambient fallback badge,
 * smooth fade-in on decode, optional circular mask, crisp inner rim, and soft ambient shadow.
 */
@ComponentV2
export struct CoverArt {
  @Param url: string | undefined = '';
  @Param sourceId: string = '';
  @Param artSize: number = 56;
  @Param radius: number = ThemeTokens.RADIUS_SM;
  @Param circular: boolean = false;
  @Param elevated: boolean = false;
  @Param fallbackSeed: string = '';
  @Param fallbackIcon: Resource = $r('sys.symbol.music_fill');
  @Param skipPluginHeaders: boolean = false;

  @Local loaded: boolean = false;
  @Local failed: boolean = false;
  @Local headerPixelMap: image.PixelMap | null = null;
  @Local useHeaderLoader: boolean = false;
  @Local store: AppStore = AppStore.instance();

  private loadSeq: number = 0;
  private mounted: boolean = false;
  private lastResolvedUrl: string = '';
  private lastHeadersKey: string = '';
  private lastUseHeaderLoader: boolean = false;

  aboutToAppear(): void {
    this.mounted = true;
    this.syncImageLoad();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.loadSeq += 1;
  }

  @Monitor('url', 'sourceId', 'skipPluginHeaders', 'store.activeSourceId')
  onUrlOrSourceChange(): void {
    this.syncImageLoad();
  }

  private effectiveSourceId(): string {
    return this.sourceId.length > 0 ? this.sourceId : this.store.activeSourceId;
  }

  private headersCacheKey(headers: Record<string, string> | null): string {
    if (headers === null) {
      return '';
    }
    const keys = Object.keys(headers).sort();
    if (keys.length === 0) {
      return '';
    }
    const parts: string[] = [];
    for (let i = 0; i < keys.length; i++) {
      parts.push(`${keys[i]}=${headers[keys[i]]}`);
    }
    return parts.join('\n');
  }

  private resolvedUrl(): string {
    const raw = this.url ?? '';
    if (raw.length === 0) {
      return '';
    }
    if (raw.startsWith('/')) {
      try {
        return fileUri.getUriFromPath(raw);
      } catch (_e) {
        return `file://${raw}`;
      }
    }
    const px = Math.max(120, Math.round(this.artSize * 2.5));
    return sizedImageUrl(raw, px);
  }

  private isHttpUrl(resolved: string): boolean {
    const lower = resolved.toLowerCase();
    return lower.startsWith('http://') || lower.startsWith('https://');
  }

  private syncImageLoad(): void {
    const resolved = this.resolvedUrl();
    const isHttp = resolved.length > 0 && this.isHttpUrl(resolved);
    const effSource = this.effectiveSourceId();
    const headers = (isHttp && !this.skipPluginHeaders)
      ? this.store.headersForImage(resolved, effSource)
      : null;
    const headersKey = this.headersCacheKey(headers);
    const useHeader = isHttp && headersKey.length > 0;

    // Avoid resetting loaded/failed state when URL and effective headers are unchanged
    // (e.g., store.activeSourceId changes after installing/switching another plugin).
    // ArkUI Image will not re-fire onComplete() for an identical src string.
    if (
      resolved === this.lastResolvedUrl &&
      useHeader === this.lastUseHeaderLoader &&
      headersKey === this.lastHeadersKey
    ) {
      if (this.loaded || this.failed || resolved.length === 0 || !isHttp) {
        return;
      }
      if (useHeader && this.headerPixelMap !== null) {
        return;
      }
      if (!useHeader && this.lastResolvedUrl.length > 0) {
        return;
      }
    }

    this.lastResolvedUrl = resolved;
    this.lastHeadersKey = headersKey;
    this.lastUseHeaderLoader = useHeader;

    this.loadSeq += 1;
    const seq = this.loadSeq;
    this.loaded = false;
    this.failed = false;
    this.headerPixelMap = null;
    this.useHeaderLoader = useHeader;

    if (!isHttp || !useHeader || headers === null) {
      return;
    }

    const cacheKey = `${effSource}|${resolved}|${headersKey}`;
    const cached = HeaderImageLoader.getCached(cacheKey);
    if (cached !== null) {
      this.headerPixelMap = cached;
      this.loaded = true;
      return;
    }

    HeaderImageLoader.load(cacheKey, resolved, headers).then((pm: image.PixelMap | null) => {
      if (!this.mounted || seq !== this.loadSeq) {
        return;
      }
      if (pm !== null) {
        this.headerPixelMap = pm;
        this.loaded = true;
      } else {
        this.failed = true;
      }
    }).catch(() => {
      if (!this.mounted || seq !== this.loadSeq) {
        return;
      }
      this.failed = true;
    });
  }

  private isRemoteImageLoading(): boolean {
    const resolved = this.resolvedUrl();
    if (resolved.length === 0 || this.loaded || this.failed) {
      return false;
    }
    return this.isHttpUrl(resolved);
  }

  private loadingIndicatorSize(): number {
    return Math.max(16, Math.min(34, Math.round(this.artSize * 0.30)));
  }

  private effectiveRadius(): number {
    return this.circular ? this.artSize / 2 : this.radius;
  }

  private fallbackPalette(): [string, string] {
    return ThemeTokens.ambientGradientFor(this.fallbackSeed.length > 0 ? this.fallbackSeed : (this.url ?? 'molly'));
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // Clipped artwork & gradient fallback layer
      Stack({ alignContent: Alignment.Center }) {
        // Ambient gradient placeholder with native LoadingProgress while remote artwork decodes
        Stack({ alignContent: Alignment.Center }) {
          if (this.isRemoteImageLoading()) {
            LoadingProgress()
              .width(this.loadingIndicatorSize())
              .height(this.loadingIndicatorSize())
              .color('#E0FFFFFF')
          } else {
            SymbolGlyph(this.fallbackIcon)
              .fontSize(Math.max(16, Math.round(this.artSize * 0.38)))
              .fontColor(['#FFF0F3'])
              .opacity(0.84)
          }
        }
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 135,
          colors: [
            [this.fallbackPalette()[0], 0.0],
            [this.fallbackPalette()[1], 1.0]
          ]
        })

        if (this.resolvedUrl().length > 0 && !this.failed) {
          if (this.useHeaderLoader) {
            if (this.headerPixelMap !== null) {
              Image(this.headerPixelMap)
                .width('100%')
                .height('100%')
                .objectFit(ImageFit.Cover)
                .interpolation(ImageInterpolation.Medium)
                .opacity(this.loaded ? 1 : 0)
                .animation({
                  duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_FAST,
                  curve: Curve.EaseOut
                })
                .onError(() => {
                  this.failed = true;
                })
            }
          } else {
            Image(this.resolvedUrl())
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Cover)
              .interpolation(ImageInterpolation.Medium)
              .opacity(this.loaded ? 1 : 0)
              .animation({
                duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_FAST,
                curve: Curve.EaseOut
              })
              .onComplete(() => {
                this.loaded = true;
              })
              .onError(() => {
                this.failed = true;
              })
          }
        }

        // Crisp subtle inner-feeling specular rim
        Column()
          .width('100%')
          .height('100%')
          .borderRadius(this.effectiveRadius())
          .border({
            width: 0.6,
            color: ThemeTokens.rimBorderColor(this.store.isDark)
          })
          .hitTestBehavior(HitTestMode.None)
      }
      .width('100%')
      .height('100%')
      .borderRadius(this.effectiveRadius())
      .clip(true)
    }
    .width(this.artSize)
    .height(this.artSize)
    .borderRadius(this.effectiveRadius())
    .shadow(this.elevated ? {
      radius: 20,
      color: ThemeTokens.glassShadowColor(this.store.isDark),
      offsetX: 0,
      offsetY: 8
    } : {
      radius: 0,
      color: '#00000000',
      offsetX: 0,
      offsetY: 0
    })
  }
}
