import { bundleManager } from '@kit.AbilityKit';
import {
  AppearanceMode,
  AudioQuality,
  PlayerStyle,
  StageStyle
} from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { RemoteBridgeTestResult } from '../plugin/RemoteHelperBridge';

@ComponentV2
export struct SettingsPage {
  @Param isWide: boolean = false;
  @Param bottomInset: number = 140;

  @Local showClearConfirm: boolean = false;
  @Local showClearLocalConfirm: boolean = false;
  @Local clearingLocal: boolean = false;
  @Local showSignOutConfirm: boolean = false;
  @Local bridgeExpanded: boolean = false;
  @Local draftBridgeUrl: string = '';
  @Local draftBridgeToken: string = '';
  @Local revealBridgeToken: boolean = false;
  @Local testingBridge: boolean = false;
  @Local bridgeTestOk: boolean = false;
  @Local bridgeTestVersion: string = '';
  @Local bridgeTestTools: string[] = [];
  @Local bridgeTestError: string = '';

  private appVersionLabel(): string {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info && info.versionName && info.versionName.length > 0) {
        return `v${info.versionName}`;
      }
    } catch (_e) {
      // Fallback to default version label
    }
    return 'v0.1.0';
  }

  private store: AppStore = AppStore.instance();

  aboutToAppear(): void {
    this.draftBridgeUrl = this.store.settings.remoteBridgeUrl;
    this.draftBridgeToken = this.store.settings.remoteBridgeToken;
  }

  private hasConfiguredBridge(): boolean {
    return this.store.settings.remoteBridgeUrl.trim().length > 0;
  }

  private activeSourceName(): string {
    const src = this.store.getActiveSource();
    return src ? src.info().name : I18n.t('app.name');
  }

  private bridgeStatusLabel(): string {
    if (!this.hasConfiguredBridge()) {
      return this.loc('未配置', 'Not Set');
    }
    if (this.bridgeTestError.length > 0 && !this.bridgeTestOk) {
      return this.loc('未连通', 'Offline');
    }
    return this.loc('已连接', 'Connected');
  }

  private bridgeStatusTextColor(): ResourceColor {
    if (!this.hasConfiguredBridge()) {
      return $r('app.color.text_tertiary');
    }
    if (this.bridgeTestError.length > 0 && !this.bridgeTestOk) {
      return $r('app.color.accent_rose');
    }
    return ThemeTokens.statusSuccessText(this.store.isDark);
  }

  private bridgeStatusBgColor(): ResourceColor {
    if (!this.hasConfiguredBridge()) {
      return $r('app.color.surface_elevated');
    }
    if (this.bridgeTestError.length > 0 && !this.bridgeTestOk) {
      return ThemeTokens.statusDangerBg(this.store.isDark);
    }
    return ThemeTokens.statusSuccessBg(this.store.isDark);
  }

  private saveRemoteBridge(): void {
    const url = this.draftBridgeUrl.trim();
    const token = this.draftBridgeToken.trim();
    this.draftBridgeUrl = url;
    this.draftBridgeToken = token;
    this.store.updateRemoteBridge(url, token);
    if (url.length === 0) {
      this.bridgeTestOk = false;
      this.bridgeTestVersion = '';
      this.bridgeTestTools = [];
      this.bridgeTestError = '';
      this.store.showToast(this.loc('已清除远端服务配置', 'Remote helper cleared'));
    } else {
      this.bridgeTestError = '';
      this.store.showToast(this.loc('远端服务配置已保存', 'Remote helper saved'));
    }
  }

  private runRemoteBridgeTest(): void {
    if (this.testingBridge) {
      return;
    }
    const url = this.draftBridgeUrl.trim();
    const token = this.draftBridgeToken.trim();
    if (url.length === 0) {
      this.bridgeTestOk = false;
      this.bridgeTestVersion = '';
      this.bridgeTestTools = [];
      this.bridgeTestError = this.loc('请先填写服务地址', 'Please enter a server URL first');
      return;
    }
    // Persist latest edits automatically so test always verifies what the user sees.
    if (url !== this.store.settings.remoteBridgeUrl || token !== this.store.settings.remoteBridgeToken) {
      this.draftBridgeUrl = url;
      this.draftBridgeToken = token;
      this.store.updateRemoteBridge(url, token);
    }
    this.testingBridge = true;
    this.bridgeTestError = '';
    this.store.testRemoteBridge().then((res: RemoteBridgeTestResult) => {
      this.testingBridge = false;
      if (res.ok) {
        this.bridgeTestOk = true;
        this.bridgeTestVersion = res.version;
        this.bridgeTestTools = res.tools.slice();
        this.bridgeTestError = '';
      } else {
        this.bridgeTestOk = false;
        this.bridgeTestVersion = '';
        this.bridgeTestTools = [];
        this.bridgeTestError = res.error.length > 0
          ? res.error
          : this.loc('无法连接到远端服务', 'Failed to connect to remote helper');
      }
    }).catch((err: Error) => {
      this.testingBridge = false;
      this.bridgeTestOk = false;
      this.bridgeTestVersion = '';
      this.bridgeTestTools = [];
      this.bridgeTestError = err.message && err.message.length > 0
        ? err.message
        : this.loc('连接测试失败', 'Connection test failed');
    });
  }

  private formatBridgeToolsSummary(): string {
    const verPart = this.bridgeTestVersion.length > 0 ? ` (${this.bridgeTestVersion})` : '';
    if (this.bridgeTestTools.length > 0) {
      return this.loc(
        `已连接${verPart} · ${this.bridgeTestTools.join(', ')}`,
        `Connected${verPart} · ${this.bridgeTestTools.join(', ')}`
      );
    }
    return this.loc(
      `已连接${verPart} · 服务就绪`,
      `Connected${verPart} · Service Ready`
    );
  }

  private isZh(): boolean {
    const langSetting: string = this.store.settings.language;
    if (langSetting === 'zh-CN') {
      return true;
    }
    if (langSetting === 'en') {
      return false;
    }
    return I18n.language() === 'zh-CN';
  }

  private loc(zh: string, en: string): string {
    return this.isZh() ? zh : en;
  }

  private formatBytes(bytes: number): string {
    if (bytes <= 0) {
      return '0 B';
    }
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    const kb: number = bytes / 1024;
    if (kb < 1024) {
      return `${kb.toFixed(1)} KB`;
    }
    const mb: number = kb / 1024;
    if (mb < 1024) {
      return `${mb.toFixed(1)} MB`;
    }
    return `${(mb / 1024).toFixed(2)} GB`;
  }

  private hasActiveModal(): boolean {
    return this.showClearConfirm || this.showClearLocalConfirm || this.showSignOutConfirm;
  }

  private dismissActiveModal(): void {
    this.showClearConfirm = false;
    this.showClearLocalConfirm = false;
    this.showSignOutConfirm = false;
  }

  private confirmClearLocalMusic(): void {
    if (this.clearingLocal) {
      return;
    }
    this.clearingLocal = true;
    this.store.clearLocalMusic().then(() => {
      this.clearingLocal = false;
      this.showClearLocalConfirm = false;
    }).catch(() => {
      this.clearingLocal = false;
    });
  }

  private compactCacheLimitLabel(mb: number): string {
    if (mb === 0) {
      return this.loc('关', 'Off');
    }
    if (mb < 1024) {
      return `${mb}M`;
    }
    return `${mb / 1024}G`;
  }

  private segmentTrackBg(): string {
    return ThemeTokens.surfaceControlBg(this.store.isDark);
  }

  private animDuration(): number {
    return this.store.settings.reduceMotion ? 0 : 180;
  }

  private appearanceLabel(mode: AppearanceMode): string {
    if (mode === 'system') {
      return this.loc('自动', 'Auto');
    }
    if (mode === 'light') {
      return this.loc('浅色', 'Light');
    }
    return this.loc('深色', 'Dark');
  }

  private qualityLabel(quality: AudioQuality): string {
    if (quality === 'standard') {
      return this.loc('标准', 'Std');
    }
    if (quality === 'high') {
      return this.loc('高品', 'High');
    }
    return this.loc('无损', 'Lossless');
  }

  private playerStyleLabel(style: PlayerStyle): string {
    if (style === 'cover') {
      return this.loc('封面', 'Cover');
    }
    if (style === 'vinyl') {
      return this.loc('黑胶', 'Vinyl');
    }
    return this.loc('磁带', 'Tape');
  }

  @Builder
  SectionCaption(zh: string, en: string) {
    Text(this.loc(zh, en))
      .fontSize(ThemeTokens.FONT_CAPTION)
      .fontWeight(600)
      .fontColor($r('app.color.text_tertiary'))
      .letterSpacing(0.3)
      .padding({ left: 14, bottom: 6 })
      .width('100%')
  }

  @Builder
  IconBadge(symbol: Resource) {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph(symbol)
        .fontSize(16)
        .fontColor([$r('app.color.text_primary')])
        .opacity(0.86)
    }
    .width(32)
    .height(32)
    .borderRadius(ThemeTokens.RADIUS_SM)
    .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
    .border({ width: 0.6, color: ThemeTokens.rimBorderColor(this.store.isDark) })
  }

  @Builder
  InsetDivider() {
    Divider()
      .strokeWidth(0.6)
      .color($r('app.color.divider_subtle'))
      .margin({ left: 56 })
  }

  @Builder
  AppearanceOption(mode: AppearanceMode) {
    Text(this.appearanceLabel(mode))
      .fontSize(ThemeTokens.FONT_MICRO)
      .maxLines(1)
      .fontWeight(this.store.settings.appearance === mode ? 600 : FontWeight.Medium)
      .fontColor(this.store.settings.appearance === mode ? '#FFFFFF' : $r('app.color.text_secondary'))
      .padding({ left: 9, right: 9, top: 5, bottom: 5 })
      .borderRadius(ThemeTokens.RADIUS_PILL)
      .backgroundColor(this.store.settings.appearance === mode ? $r('app.color.accent_jasmine') : Color.Transparent)
      .shadow(this.store.settings.appearance === mode
        ? { radius: 6, color: ThemeTokens.accentShadowColor(this.store.isDark), offsetX: 0, offsetY: 2 }
        : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
      .animation({ duration: this.animDuration(), curve: Curve.EaseOut })
      .onClick(() => {
        this.store.updateAppearance(mode);
      })
  }

  @Builder
  LanguageOption(lang: string, labelZh: string, labelEn: string) {
    Text(this.loc(labelZh, labelEn))
      .fontSize(ThemeTokens.FONT_MICRO)
      .maxLines(1)
      .fontWeight(this.store.settings.language === lang ? 600 : FontWeight.Medium)
      .fontColor(this.store.settings.language === lang ? '#FFFFFF' : $r('app.color.text_secondary'))
      .padding({ left: 9, right: 9, top: 5, bottom: 5 })
      .borderRadius(ThemeTokens.RADIUS_PILL)
      .backgroundColor(this.store.settings.language === lang ? $r('app.color.accent_jasmine') : Color.Transparent)
      .shadow(this.store.settings.language === lang
        ? { radius: 6, color: ThemeTokens.accentShadowColor(this.store.isDark), offsetX: 0, offsetY: 2 }
        : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
      .animation({ duration: this.animDuration(), curve: Curve.EaseOut })
      .onClick(() => {
        this.store.updateLanguage(lang);
      })
  }

  @Builder
  QualityOption(quality: AudioQuality) {
    Text(this.qualityLabel(quality))
      .fontSize(ThemeTokens.FONT_MICRO)
      .maxLines(1)
      .fontWeight(this.store.settings.quality === quality ? 600 : FontWeight.Medium)
      .fontColor(this.store.settings.quality === quality ? '#FFFFFF' : $r('app.color.text_secondary'))
      .padding({ left: 9, right: 9, top: 5, bottom: 5 })
      .borderRadius(ThemeTokens.RADIUS_PILL)
      .backgroundColor(this.store.settings.quality === quality ? $r('app.color.accent_jasmine') : Color.Transparent)
      .shadow(this.store.settings.quality === quality
        ? { radius: 6, color: ThemeTokens.accentShadowColor(this.store.isDark), offsetX: 0, offsetY: 2 }
        : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
      .animation({ duration: this.animDuration(), curve: Curve.EaseOut })
      .onClick(() => {
        this.store.updateQuality(quality);
      })
  }

  @Builder
  PlayerStyleOption(style: PlayerStyle) {
    Text(this.playerStyleLabel(style))
      .fontSize(ThemeTokens.FONT_MICRO)
      .maxLines(1)
      .fontWeight(this.store.settings.playerStyle === style ? 600 : FontWeight.Medium)
      .fontColor(this.store.settings.playerStyle === style ? '#FFFFFF' : $r('app.color.text_secondary'))
      .padding({ left: 9, right: 9, top: 5, bottom: 5 })
      .borderRadius(ThemeTokens.RADIUS_PILL)
      .backgroundColor(this.store.settings.playerStyle === style ? $r('app.color.accent_jasmine') : Color.Transparent)
      .shadow(this.store.settings.playerStyle === style
        ? { radius: 6, color: ThemeTokens.accentShadowColor(this.store.isDark), offsetX: 0, offsetY: 2 }
        : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
      .animation({ duration: this.animDuration(), curve: Curve.EaseOut })
      .onClick(() => {
        this.store.updatePlayerStyle(style);
      })
  }

  @Builder
  StageStyleOption(style: StageStyle, label: string) {
    Text(label)
      .fontSize(ThemeTokens.FONT_MICRO)
      .maxLines(1)
      .fontWeight(this.store.settings.stageStyle === style ? 600 : FontWeight.Medium)
      .fontColor(this.store.settings.stageStyle === style ? '#FFFFFF' : $r('app.color.text_secondary'))
      .padding({ left: 9, right: 9, top: 5, bottom: 5 })
      .borderRadius(ThemeTokens.RADIUS_PILL)
      .backgroundColor(this.store.settings.stageStyle === style ? $r('app.color.accent_jasmine') : Color.Transparent)
      .shadow(this.store.settings.stageStyle === style
        ? { radius: 6, color: ThemeTokens.accentShadowColor(this.store.isDark), offsetX: 0, offsetY: 2 }
        : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
      .animation({ duration: this.animDuration(), curve: Curve.EaseOut })
      .onClick(() => {
        this.store.updateStageStyle(style);
      })
  }

  @Builder
  CapacityOption(mb: number) {
    Text(this.compactCacheLimitLabel(mb))
      .fontSize(ThemeTokens.FONT_MICRO)
      .maxLines(1)
      .textAlign(TextAlign.Center)
      .fontWeight(this.store.settings.cacheMB === mb ? 600 : FontWeight.Medium)
      .fontColor(this.store.settings.cacheMB === mb ? '#FFFFFF' : $r('app.color.text_secondary'))
      .layoutWeight(1)
      .padding({ left: 4, right: 4, top: 6, bottom: 6 })
      .borderRadius(ThemeTokens.RADIUS_PILL)
      .backgroundColor(this.store.settings.cacheMB === mb ? $r('app.color.accent_jasmine') : Color.Transparent)
      .shadow(this.store.settings.cacheMB === mb
        ? { radius: 6, color: ThemeTokens.accentShadowColor(this.store.isDark), offsetX: 0, offsetY: 2 }
        : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
      .animation({ duration: this.animDuration(), curve: Curve.EaseOut })
      .onClick(() => {
        this.store.updateCacheLimit(mb);
      })
  }

  @Builder
  ActiveModalOverlay() {
    if (this.showClearConfirm) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            this.showClearConfirm = false;
          })

        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.trash'))
                .fontSize(18)
                .fontColor([$r('app.color.accent_rose')])
            }
            .width(36)
            .height(36)
            .borderRadius(ThemeTokens.RADIUS_SM)
            .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))

            Text(this.loc('清理歌曲缓存', 'Clear Song Cache'))
              .fontSize(ThemeTokens.FONT_SECTION)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(this.loc(
            `将清理 ${this.formatBytes(this.store.cacheSizeBytes)} 已缓存音频文件，歌单与收藏数据不受影响。`,
            `This will free ${this.formatBytes(this.store.cacheSizeBytes)} of cached audio. Your playlists and favorites remain safe.`
          ))
            .fontSize(ThemeTokens.FONT_BODY)
            .fontColor($r('app.color.text_secondary'))
            .lineHeight(20)
            .width('100%')

          Row({ space: 10 }) {
            Button({ type: ButtonType.Capsule }) {
              Text(I18n.t('common.cancel'))
                .fontSize(ThemeTokens.FONT_BODY)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
            .border({ width: 0.6, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .onClick(() => {
              this.showClearConfirm = false;
            })

            Button({ type: ButtonType.Capsule }) {
              Text(I18n.t('common.confirm'))
                .fontSize(ThemeTokens.FONT_BODY)
                .fontColor('#FFFFFF')
                .fontWeight(600)
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor($r('app.color.accent_rose'))
            .onClick(() => {
              this.showClearConfirm = false;
              this.store.clearSongCache();
            })
          }
          .width('100%')
          .margin({ top: 4 })
        }
        .width('86%')
        .constraintSize({ maxWidth: 360, maxHeight: '78%' })
        .padding(22)
        .borderRadius(ThemeTokens.RADIUS_XL)
        .backgroundColor(Color.Transparent)
        .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
        .border({ width: 1, color: ThemeTokens.glassBorderColor(this.store.isDark) })
        .shadow({
          radius: 32,
          color: ThemeTokens.glassShadowColor(this.store.isDark),
          offsetX: 0,
          offsetY: 12
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY)
    } else if (this.showClearLocalConfirm) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            if (!this.clearingLocal) {
              this.showClearLocalConfirm = false;
            }
          })

        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.trash'))
                .fontSize(18)
                .fontColor([$r('app.color.accent_rose')])
            }
            .width(36)
            .height(36)
            .borderRadius(ThemeTokens.RADIUS_SM)
            .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))

            Text(I18n.t('settings.clearLocal'))
              .fontSize(ThemeTokens.FONT_SECTION)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(`${I18n.t('settings.clearLocalConfirm')}\n${this.loc(
            `当前占用：${this.formatBytes(this.store.localStorageBytes)}`,
            `Current usage: ${this.formatBytes(this.store.localStorageBytes)}`
          )}`)
            .fontSize(ThemeTokens.FONT_BODY)
            .fontColor($r('app.color.text_secondary'))
            .lineHeight(21)
            .width('100%')

          Row({ space: 10 }) {
            Button({ type: ButtonType.Capsule }) {
              Text(I18n.t('common.cancel'))
                .fontSize(ThemeTokens.FONT_BODY)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
            .border({ width: 0.6, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .enabled(!this.clearingLocal)
            .onClick(() => {
              this.showClearLocalConfirm = false;
            })

            Button({ type: ButtonType.Capsule }) {
              Row({ space: 6 }) {
                if (this.clearingLocal) {
                  LoadingProgress()
                    .width(15)
                    .height(15)
                    .color('#FFFFFF')
                }
                Text(I18n.t('settings.clearLocal'))
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontColor('#FFFFFF')
                  .fontWeight(600)
              }
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor($r('app.color.accent_rose'))
            .enabled(!this.clearingLocal)
            .onClick(() => {
              this.confirmClearLocalMusic();
            })
          }
          .width('100%')
          .margin({ top: 4 })
        }
        .width('86%')
        .constraintSize({ maxWidth: 360, maxHeight: '78%' })
        .padding(22)
        .borderRadius(ThemeTokens.RADIUS_XL)
        .backgroundColor(Color.Transparent)
        .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
        .border({ width: 1, color: ThemeTokens.glassBorderColor(this.store.isDark) })
        .shadow({
          radius: 32,
          color: ThemeTokens.glassShadowColor(this.store.isDark),
          offsetX: 0,
          offsetY: 12
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY)
    } else if (this.showSignOutConfirm) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            this.showSignOutConfirm = false;
          })

        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
                .fontSize(18)
                .fontColor([$r('app.color.accent_rose')])
            }
            .width(36)
            .height(36)
            .borderRadius(ThemeTokens.RADIUS_SM)
            .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))

            Text(I18n.t('account.signOut'))
              .fontSize(ThemeTokens.FONT_SECTION)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(I18n.t('account.signOutConfirm'))
            .fontSize(ThemeTokens.FONT_BODY)
            .fontColor($r('app.color.text_secondary'))
            .lineHeight(21)
            .width('100%')

          Row({ space: 10 }) {
            Button({ type: ButtonType.Capsule }) {
              Text(I18n.t('common.cancel'))
                .fontSize(ThemeTokens.FONT_BODY)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
            .border({ width: 0.6, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .onClick(() => {
              this.showSignOutConfirm = false;
            })

            Button({ type: ButtonType.Capsule }) {
              Text(I18n.t('account.signOut'))
                .fontSize(ThemeTokens.FONT_BODY)
                .fontColor('#FFFFFF')
                .fontWeight(600)
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor($r('app.color.accent_rose'))
            .onClick(() => {
              this.showSignOutConfirm = false;
              this.store.signOutActive();
            })
          }
          .width('100%')
          .margin({ top: 4 })
        }
        .width('86%')
        .constraintSize({ maxWidth: 360, maxHeight: '78%' })
        .padding(22)
        .borderRadius(ThemeTokens.RADIUS_XL)
        .backgroundColor(Color.Transparent)
        .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
        .border({ width: 1, color: ThemeTokens.glassBorderColor(this.store.isDark) })
        .shadow({
          radius: 32,
          color: ThemeTokens.glassShadowColor(this.store.isDark),
          offsetX: 0,
          offsetY: 12
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY)
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Scroll() {
        Column() {
          Column({ space: 16 }) {
            // Unified Page Header
            Column({ space: 2 }) {
              Text(I18n.t('tab.settings'))
                .fontSize(ThemeTokens.FONT_HERO)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
              Text(I18n.t('settings.subtitle'))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_tertiary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')

            // Liquid Glass Hero Brand Identity Card
            Row({ space: 14 }) {
              Image($r('app.media.ic_molly_logo'))
                .width(56)
                .height(56)
                .borderRadius(14)
                .objectFit(ImageFit.Cover)
                .shadow({
                  radius: 14,
                  color: ThemeTokens.accentShadowColor(this.store.isDark),
                  offsetX: 0,
                  offsetY: 5
                })

              Column({ space: 2 }) {
                Text(this.loc('茉莉音乐', 'Molly Music'))
                  .fontSize(ThemeTokens.FONT_SUBTITLE)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })

                Text(this.loc('Molly Music', '茉莉音乐'))
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_secondary'))
                  .maxLines(1)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Text(this.appVersionLabel())
                .fontSize(ThemeTokens.FONT_MICRO)
                .fontWeight(600)
                .fontColor($r('app.color.accent_jasmine'))
                .padding({ left: 9, right: 9, top: 3, bottom: 3 })
                .borderRadius(ThemeTokens.RADIUS_PILL)
                .backgroundColor($r('app.color.accent_jasmine_soft'))
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            .padding({ left: 16, right: 16, top: 15, bottom: 15 })
            .borderRadius(ThemeTokens.RADIUS_LG)
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
            .border({ width: 1, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .shadow({
              radius: 22,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 8
            })

            // Conditional Group 0: Active Account (only shown when signed in)
            if (this.store.account !== null) {
              Column() {
                this.SectionCaption('当前账号', 'ACCOUNT')

                Row({ space: 10 }) {
                  this.IconBadge($r('sys.symbol.person_crop_circle_fill'))

                  Column({ space: 2 }) {
                    Text(this.store.account.name)
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(600)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.activeSourceName())
                      .fontSize(ThemeTokens.FONT_MICRO)
                      .fontColor($r('app.color.text_tertiary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (this.store.activeCaps.signOut) {
                    Button({ type: ButtonType.Capsule }) {
                      Text(I18n.t('account.signOut'))
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontWeight(600)
                        .fontColor($r('app.color.accent_rose'))
                        .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                    }
                    .height(30)
                    .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))
                    .border({ width: 0.6, color: ThemeTokens.statusDangerBorder(this.store.isDark) })
                    .onClick(() => {
                      this.showClearConfirm = false;
                      this.showClearLocalConfirm = false;
                      this.showSignOutConfirm = true;
                    })
                  }
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 11, bottom: 11 })
                .borderRadius(ThemeTokens.RADIUS_LG)
                .backgroundColor($r('app.color.surface_card'))
                .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
                .shadow({
                  radius: 16,
                  color: ThemeTokens.glassShadowColor(this.store.isDark),
                  offsetX: 0,
                  offsetY: 5
                })
              }
              .width('100%')
            }

            // Group 1: Appearance & Language
            Column() {
              this.SectionCaption('外观与语言', 'APPEARANCE & LANGUAGE')

              Column() {
                // Appearance Theme Row
                Row({ space: 10 }) {
                  this.IconBadge($r('sys.symbol.star_fill'))

                  Text(this.loc('外观主题', 'Appearance'))
                    .fontSize(ThemeTokens.FONT_BODY)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)

                  Row({ space: 2 }) {
                    this.AppearanceOption('system' as AppearanceMode)
                    this.AppearanceOption('light' as AppearanceMode)
                    this.AppearanceOption('dark' as AppearanceMode)
                  }
                  .padding(3)
                  .borderRadius(ThemeTokens.RADIUS_PILL)
                  .backgroundColor(this.segmentTrackBg())
                  .border({ width: 0.5, color: $r('app.color.divider_subtle') })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })

                this.InsetDivider()

                // Language Row
                Row({ space: 10 }) {
                  this.IconBadge($r('sys.symbol.ellipsis_message'))

                  Text(this.loc('语言', 'Language'))
                    .fontSize(ThemeTokens.FONT_BODY)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)

                  Row({ space: 2 }) {
                    this.LanguageOption('system', '自动', 'Auto')
                    this.LanguageOption('zh-CN', '中文', '中文')
                    this.LanguageOption('en', 'EN', 'EN')
                  }
                  .padding(3)
                  .borderRadius(ThemeTokens.RADIUS_PILL)
                  .backgroundColor(this.segmentTrackBg())
                  .border({ width: 0.5, color: $r('app.color.divider_subtle') })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              }
              .width('100%')
              .padding({ top: 2, bottom: 2 })
              .borderRadius(ThemeTokens.RADIUS_LG)
              .backgroundColor($r('app.color.surface_card'))
              .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
              .shadow({
                radius: 16,
                color: ThemeTokens.glassShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 5
              })
            }
            .width('100%')

            // Group 2: Playback & Audio
            Column() {
              this.SectionCaption('播放与音质', 'PLAYBACK & AUDIO')

              Column() {
                // Preferred Audio Quality Row
                Row({ space: 10 }) {
                  this.IconBadge($r('sys.symbol.speaker_wave_2_fill'))

                  Text(this.loc('首选音质', 'Audio Quality'))
                    .fontSize(ThemeTokens.FONT_BODY)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)

                  Row({ space: 2 }) {
                    this.QualityOption('standard' as AudioQuality)
                    this.QualityOption('high' as AudioQuality)
                    this.QualityOption('lossless' as AudioQuality)
                  }
                  .padding(3)
                  .borderRadius(ThemeTokens.RADIUS_PILL)
                  .backgroundColor(this.segmentTrackBg())
                  .border({ width: 0.5, color: $r('app.color.divider_subtle') })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })

                this.InsetDivider()

                // ReplayGain Normalization Toggle
                Row({ space: 10 }) {
                  this.IconBadge($r('sys.symbol.music_note_list'))

                  Column({ space: 2 }) {
                    Text(this.loc('响度均衡', 'Loudness Normalization'))
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.loc('统一各曲目音量防止爆音', 'Balance track volume to prevent clipping'))
                      .fontSize(ThemeTokens.FONT_MICRO)
                      .fontColor($r('app.color.text_tertiary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Toggle({ type: ToggleType.Switch, isOn: this.store.settings.normalize })
                    .selectedColor($r('app.color.accent_jasmine'))
                    .onChange((val: boolean) => {
                      this.store.updateNormalize(val);
                    })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })

                this.InsetDivider()

                // Interlude Hot Comments Toggle
                Row({ space: 10 }) {
                  this.IconBadge($r('sys.symbol.quote'))

                  Column({ space: 2 }) {
                    Text(this.loc('间奏热评浮层', 'Hot Comments in Quiet Parts'))
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.loc('歌曲 ≥8 秒间奏时轻柔展示热评', 'Show top comment gently in ≥8s breaks'))
                      .fontSize(ThemeTokens.FONT_MICRO)
                      .fontColor($r('app.color.text_tertiary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Toggle({ type: ToggleType.Switch, isOn: this.store.settings.hotComments })
                    .selectedColor($r('app.color.accent_jasmine'))
                    .onChange((val: boolean) => {
                      this.store.updateHotComments(val);
                    })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })

                this.InsetDivider()

                // Reduce Motion Toggle
                Row({ space: 10 }) {
                  this.IconBadge($r('sys.symbol.eye_slash'))

                  Column({ space: 2 }) {
                    Text(this.loc('减少动态效果', 'Reduce Motion'))
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.loc('减弱页面过渡与动态光影效果', 'Minimize transitions and ambient motion'))
                      .fontSize(ThemeTokens.FONT_MICRO)
                      .fontColor($r('app.color.text_tertiary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Toggle({ type: ToggleType.Switch, isOn: this.store.settings.reduceMotion })
                    .selectedColor($r('app.color.accent_jasmine'))
                    .onChange((val: boolean) => {
                      this.store.updateReduceMotion(val);
                    })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              }
              .width('100%')
              .padding({ top: 2, bottom: 2 })
              .borderRadius(ThemeTokens.RADIUS_LG)
              .backgroundColor($r('app.color.surface_card'))
              .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
              .shadow({
                radius: 16,
                color: ThemeTokens.glassShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 5
              })
            }
            .width('100%')

            // Group 3: Now Playing Visuals
            Column() {
              this.SectionCaption('播放页视觉', 'NOW PLAYING VISUALS')

              Column() {
                // Default Cover Style Row
                Row({ space: 10 }) {
                  this.IconBadge($r('sys.symbol.opticaldisc'))

                  Text(this.loc('默认封面样式', 'Cover Style'))
                    .fontSize(ThemeTokens.FONT_BODY)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)

                  Row({ space: 2 }) {
                    this.PlayerStyleOption('cover' as PlayerStyle)
                    this.PlayerStyleOption('vinyl' as PlayerStyle)
                    this.PlayerStyleOption('cassette' as PlayerStyle)
                  }
                  .padding(3)
                  .borderRadius(ThemeTokens.RADIUS_PILL)
                  .backgroundColor(this.segmentTrackBg())
                  .border({ width: 0.5, color: $r('app.color.divider_subtle') })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })

                this.InsetDivider()

                // Lyrics Stage Style Row
                Row({ space: 10 }) {
                  this.IconBadge($r('sys.symbol.music_mic'))

                  Text(this.loc('歌词舞台样式', 'Lyrics Stage'))
                    .fontSize(ThemeTokens.FONT_BODY)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)

                  Row({ space: 2 }) {
                    this.StageStyleOption('flow' as StageStyle, 'Flow')
                    this.StageStyleOption('steps' as StageStyle, 'Steps')
                    this.StageStyleOption('tilt' as StageStyle, 'Tilt')
                  }
                  .padding(3)
                  .borderRadius(ThemeTokens.RADIUS_PILL)
                  .backgroundColor(this.segmentTrackBg())
                  .border({ width: 0.5, color: $r('app.color.divider_subtle') })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              }
              .width('100%')
              .padding({ top: 2, bottom: 2 })
              .borderRadius(ThemeTokens.RADIUS_LG)
              .backgroundColor($r('app.color.surface_card'))
              .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
              .shadow({
                radius: 16,
                color: ThemeTokens.glassShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 5
              })
            }
            .width('100%')

            // Group 4: Extension & Remote Helper Bridge
            Column() {
              this.SectionCaption('扩展服务', 'EXTENSION SERVICES')

              Column() {
                // Header Row (tappable to expand/collapse)
                Row({ space: 10 }) {
                  this.IconBadge($r('sys.symbol.dot_radiowaves_left_and_right'))

                  Column({ space: 2 }) {
                    Text(this.loc('远端服务', 'Remote Helper'))
                      .fontSize(ThemeTokens.FONT_BODY)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.loc(
                      '可选：连接电脑或 NAS 运行需要桌面环境的插件功能',
                      'Optional: Connect a computer or NAS for desktop plugin tools'
                    ))
                      .fontSize(ThemeTokens.FONT_MICRO)
                      .fontColor($r('app.color.text_tertiary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Text(this.bridgeStatusLabel())
                    .fontSize(ThemeTokens.FONT_MICRO)
                    .fontWeight(600)
                    .fontColor(this.bridgeStatusTextColor())
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(ThemeTokens.RADIUS_PILL)
                    .backgroundColor(this.bridgeStatusBgColor())

                  SymbolGlyph(this.bridgeExpanded
                    ? $r('sys.symbol.chevron_up')
                    : $r('sys.symbol.chevron_down'))
                    .fontSize(12)
                    .fontColor([$r('app.color.text_tertiary')])
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 11, bottom: 11 })
                .onClick(() => {
                  const nextExpanded = !this.bridgeExpanded;
                  if (nextExpanded) {
                    this.draftBridgeUrl = this.store.settings.remoteBridgeUrl;
                    this.draftBridgeToken = this.store.settings.remoteBridgeToken;
                  }
                  MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
                    this.bridgeExpanded = nextExpanded;
                  });
                })

                if (this.bridgeExpanded) {
                  this.InsetDivider()

                  Column({ space: 10 }) {
                    // Bridge URL Field
                    Column({ space: 4 }) {
                      Text(this.loc('服务地址', 'Server URL'))
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_secondary'))
                        .width('100%')

                      TextInput({
                        text: this.draftBridgeUrl,
                        placeholder: 'http://192.168.x.x:18960'
                      })
                        .width('100%')
                        .height(38)
                        .fontSize(ThemeTokens.FONT_BODY)
                        .fontColor($r('app.color.text_primary'))
                        .placeholderColor($r('app.color.text_tertiary'))
                        .caretColor($r('app.color.accent_jasmine'))
                        .backgroundColor($r('app.color.surface_page'))
                        .borderRadius(10)
                        .border({ width: 0.6, color: $r('app.color.divider_subtle') })
                        .enterKeyType(EnterKeyType.Done)
                        .onChange((val: string) => {
                          this.draftBridgeUrl = val;
                        })
                        .onSubmit(() => {
                          this.saveRemoteBridge();
                        })
                    }
                    .width('100%')

                    // Optional Access Token Field
                    Column({ space: 4 }) {
                      Text(this.loc('访问令牌（可选）', 'Access Token (Optional)'))
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_secondary'))
                        .width('100%')

                      Row({ space: 6 }) {
                        TextInput({
                          text: this.draftBridgeToken,
                          placeholder: this.loc('如服务端启用了鉴权请填写', 'Optional Bearer Token')
                        })
                          .layoutWeight(1)
                          .height(38)
                          .fontSize(ThemeTokens.FONT_BODY)
                          .fontColor($r('app.color.text_primary'))
                          .placeholderColor($r('app.color.text_tertiary'))
                          .caretColor($r('app.color.accent_jasmine'))
                          .backgroundColor($r('app.color.surface_page'))
                          .borderRadius(ThemeTokens.RADIUS_SM)
                          .border({ width: 0.6, color: $r('app.color.divider_subtle') })
                          .type(this.revealBridgeToken ? InputType.Normal : InputType.Password)
                          .showPasswordIcon(false)
                          .enterKeyType(EnterKeyType.Done)
                          .onChange((val: string) => {
                            this.draftBridgeToken = val;
                          })
                          .onSubmit(() => {
                            this.saveRemoteBridge();
                          })

                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph(this.revealBridgeToken
                            ? $r('sys.symbol.eye_slash')
                            : $r('sys.symbol.eye'))
                            .fontSize(15)
                            .fontColor([$r('app.color.text_secondary')])
                        }
                        .width(34)
                        .height(34)
                        .backgroundColor($r('app.color.surface_page'))
                        .border({ width: 0.5, color: $r('app.color.divider_subtle') })
                        .onClick(() => {
                          this.revealBridgeToken = !this.revealBridgeToken;
                        })
                      }
                      .width('100%')
                    }
                    .width('100%')

                    // Compact Action Row: Save + Test Connection
                    Row({ space: 8 }) {
                      Button({ type: ButtonType.Capsule }) {
                        Text(this.loc('保存配置', 'Save'))
                          .fontSize(ThemeTokens.FONT_CAPTION)
                          .fontWeight(600)
                          .fontColor('#FFFFFF')
                          .padding({ left: 16, right: 16, top: 6, bottom: 6 })
                      }
                      .height(34)
                      .backgroundColor($r('app.color.accent_jasmine'))
                      .shadow({
                        radius: 10,
                        color: ThemeTokens.accentShadowColor(this.store.isDark),
                        offsetX: 0,
                        offsetY: 3
                      })
                      .onClick(() => {
                        this.saveRemoteBridge();
                      })

                      Button({ type: ButtonType.Capsule }) {
                        Row({ space: 6 }) {
                          if (this.testingBridge) {
                            LoadingProgress()
                              .width(14)
                              .height(14)
                              .color($r('app.color.accent_jasmine'))
                          }
                          Text(this.testingBridge
                            ? this.loc('测试中…', 'Testing…')
                            : this.loc('测试连接', 'Test Connection'))
                            .fontSize(ThemeTokens.FONT_CAPTION)
                            .fontWeight(600)
                            .fontColor($r('app.color.text_primary'))
                        }
                        .padding({ left: 14, right: 14, top: 6, bottom: 6 })
                      }
                      .height(34)
                      .backgroundColor(Color.Transparent)
                      .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                      .border({ width: 0.8, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                      .enabled(!this.testingBridge && this.draftBridgeUrl.trim().length > 0)
                      .opacity(!this.testingBridge && this.draftBridgeUrl.trim().length > 0 ? 1 : 0.5)
                      .onClick(() => {
                        this.runRemoteBridgeTest();
                      })
                    }
                    .width('100%')
                    .justifyContent(FlexAlign.End)
                    .padding({ top: 2 })

                    // Inline Test Result Banner
                    if (this.bridgeTestOk) {
                      Row({ space: 7 }) {
                        SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                          .fontSize(14)
                          .fontColor([ThemeTokens.statusSuccessText(this.store.isDark)])
                        Text(this.formatBridgeToolsSummary())
                          .fontSize(ThemeTokens.FONT_MICRO)
                          .fontWeight(600)
                          .fontColor(ThemeTokens.statusSuccessText(this.store.isDark))
                          .layoutWeight(1)
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)
                      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                      .borderRadius(ThemeTokens.RADIUS_SM)
                      .backgroundColor(ThemeTokens.statusSuccessBg(this.store.isDark))
                      .border({ width: 0.6, color: ThemeTokens.statusSuccessBorder(this.store.isDark) })
                    } else if (this.bridgeTestError.length > 0) {
                      Row({ space: 7 }) {
                        SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
                          .fontSize(14)
                          .fontColor([$r('app.color.accent_rose')])
                        Text(this.bridgeTestError)
                          .fontSize(ThemeTokens.FONT_MICRO)
                          .fontColor($r('app.color.accent_rose'))
                          .layoutWeight(1)
                          .maxLines(3)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)
                      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                      .borderRadius(ThemeTokens.RADIUS_SM)
                      .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))
                      .border({ width: 0.6, color: ThemeTokens.statusDangerBorder(this.store.isDark) })
                    }
                  }
                  .width('100%')
                  .padding({ left: 14, right: 14, top: 10, bottom: 13 })
                }
              }
              .width('100%')
              .padding({ top: 2, bottom: 2 })
              .borderRadius(ThemeTokens.RADIUS_LG)
              .backgroundColor($r('app.color.surface_card'))
              .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
              .shadow({
                radius: 16,
                color: ThemeTokens.glassShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 5
              })
            }
            .width('100%')

            // Group 5: Storage & Cache
            Column() {
              this.SectionCaption('存储与缓存', 'STORAGE & CACHE')

              Column() {
                // Song Disk Cache + Compact 5-step Capacity Bar
                Column({ space: 11 }) {
                  Row({ space: 10 }) {
                    this.IconBadge($r('sys.symbol.folder_fill'))

                    Column({ space: 2 }) {
                      Text(this.loc('歌曲磁盘缓存', 'Song Disk Cache'))
                        .fontSize(ThemeTokens.FONT_BODY)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_primary'))
                        .maxLines(1)
                      Text(this.loc('离线边听边存上限', 'Disk cache limit for streamed songs'))
                        .fontSize(ThemeTokens.FONT_MICRO)
                        .fontColor($r('app.color.text_tertiary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    Text(this.formatBytes(this.store.cacheSizeBytes))
                      .fontSize(ThemeTokens.FONT_CAPTION)
                      .fontWeight(600)
                      .fontColor(this.store.cacheSizeBytes > 0
                        ? $r('app.color.accent_jasmine')
                        : $r('app.color.text_tertiary'))
                      .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                      .borderRadius(ThemeTokens.RADIUS_PILL)
                      .backgroundColor(this.store.cacheSizeBytes > 0
                        ? $r('app.color.accent_jasmine_soft')
                        : $r('app.color.surface_elevated'))
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Row({ space: 2 }) {
                    this.CapacityOption(0)
                    this.CapacityOption(512)
                    this.CapacityOption(1024)
                    this.CapacityOption(2048)
                    this.CapacityOption(5120)
                  }
                  .width('100%')
                  .padding(3)
                  .borderRadius(ThemeTokens.RADIUS_PILL)
                  .backgroundColor(this.segmentTrackBg())
                  .border({ width: 0.5, color: $r('app.color.divider_subtle') })
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 11, bottom: 12 })

                this.InsetDivider()

                // Destructive Clear Song Cache Action Row
                Row({ space: 6 }) {
                  SymbolGlyph($r('sys.symbol.trash'))
                    .fontSize(15)
                    .fontColor([this.store.cacheSizeBytes > 0
                      ? $r('app.color.accent_rose')
                      : $r('app.color.text_tertiary')])
                  Text(this.loc('清理歌曲缓存', 'Clear Song Cache'))
                    .fontSize(ThemeTokens.FONT_BODY)
                    .fontWeight(600)
                    .fontColor(this.store.cacheSizeBytes > 0
                      ? $r('app.color.accent_rose')
                      : $r('app.color.text_tertiary'))
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 13, bottom: 13 })
                .opacity(this.store.cacheSizeBytes > 0 ? 1 : 0.45)
                .enabled(this.store.cacheSizeBytes > 0)
                .onClick(() => {
                  if (this.store.cacheSizeBytes > 0) {
                    this.showClearLocalConfirm = false;
                    this.showSignOutConfirm = false;
                    this.showClearConfirm = true;
                  }
                })

                this.InsetDivider()

                // Local Imported Music Library Storage Row
                Row({ space: 10 }) {
                  this.IconBadge($r('sys.symbol.music_fill'))

                  Column({ space: 3 }) {
                    Row({ space: 6 }) {
                      Text(I18n.t('settings.localLibrary'))
                        .fontSize(ThemeTokens.FONT_BODY)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_primary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .flexShrink(1)

                      Text(this.formatBytes(this.store.localStorageBytes))
                        .fontSize(ThemeTokens.FONT_MICRO)
                        .fontWeight(600)
                        .fontColor(this.store.localStorageBytes > 0
                          ? $r('app.color.accent_jasmine')
                          : $r('app.color.text_tertiary'))
                        .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                        .borderRadius(ThemeTokens.RADIUS_PILL)
                        .backgroundColor(this.store.localStorageBytes > 0
                          ? $r('app.color.accent_jasmine_soft')
                          : $r('app.color.surface_elevated'))
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)

                    Text(this.loc('已导入的本地音频文件', 'Imported local audio files'))
                      .fontSize(ThemeTokens.FONT_MICRO)
                      .fontColor($r('app.color.text_tertiary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Button({ type: ButtonType.Capsule }) {
                    Text(I18n.t('settings.clearLocal'))
                      .fontSize(ThemeTokens.FONT_CAPTION)
                      .fontWeight(600)
                      .fontColor(this.store.localStorageBytes > 0
                        ? $r('app.color.accent_rose')
                        : $r('app.color.text_tertiary'))
                      .maxLines(1)
                      .padding({ left: 11, right: 11, top: 5, bottom: 5 })
                  }
                  .height(30)
                  .backgroundColor(this.store.localStorageBytes > 0
                    ? ThemeTokens.statusDangerBg(this.store.isDark)
                    : $r('app.color.surface_elevated'))
                  .border({
                    width: 0.6,
                    color: this.store.localStorageBytes > 0
                      ? ThemeTokens.statusDangerBorder(this.store.isDark)
                      : $r('app.color.divider_subtle')
                  })
                  .opacity(this.store.localStorageBytes > 0 ? 1 : 0.45)
                  .enabled(this.store.localStorageBytes > 0 && !this.clearingLocal)
                  .onClick(() => {
                    if (this.store.localStorageBytes > 0) {
                      this.showClearConfirm = false;
                      this.showSignOutConfirm = false;
                      this.showClearLocalConfirm = true;
                    }
                  })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 14, right: 14, top: 11, bottom: 11 })
              }
              .width('100%')
              .padding({ top: 2, bottom: 2 })
              .borderRadius(ThemeTokens.RADIUS_LG)
              .backgroundColor($r('app.color.surface_card'))
              .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
              .shadow({
                radius: 16,
                color: ThemeTokens.glassShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 5
              })
            }
            .width('100%')

            // Minimal Brand Footer
            Text(this.loc('茉莉音乐 · Molly Music', 'Molly Music'))
              .fontSize(ThemeTokens.FONT_MICRO)
              .fontColor($r('app.color.text_tertiary'))
              .textAlign(TextAlign.Center)
              .width('100%')
              .padding({ top: 2, bottom: 4 })
          }
          .width('100%')
          .constraintSize({ maxWidth: 680 })
          .padding({
            left: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
            right: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
            top: ThemeTokens.PAGE_PADDING_TOP,
            bottom: this.bottomInset
          })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .bindContentCover(this.hasActiveModal(), this.ActiveModalOverlay(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent,
      onWillDismiss: (action: DismissContentCoverAction) => {
        if (!this.clearingLocal) {
          this.dismissActiveModal();
          action.dismiss();
        }
      },
      onDisappear: () => {
        if (!this.clearingLocal) {
          this.dismissActiveModal();
        }
      }
    })
  }
}
