import { bundleManager } from '@kit.AbilityKit';
import {
  AppearanceMode,
  AudioQuality,
  PlayerStyle,
  StageStyle
} from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { I18n } from '../common/I18n';
import { APP_VERSION_NAME } from '../common/AppVersion';
import { formatVersionTag } from '../plugin/PluginManifest';
import { AppStore } from '../store/AppStore';

@ComponentV2
export struct SettingsPage {
  @Param isWide: boolean = false;
  @Param bottomInset: number = 140;

  @Local appVersionText: string = formatVersionTag(APP_VERSION_NAME);

  private resolveAppVersionLabel(): string {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info && info.versionName && info.versionName.length > 0) {
        return formatVersionTag(info.versionName);
      }
    } catch (_e) {
      // Fallback to bundled CalVer version label
    }
    return formatVersionTag(APP_VERSION_NAME);
  }

  private store: AppStore = AppStore.instance();

  aboutToAppear(): void {
    this.appVersionText = this.resolveAppVersionLabel();
  }

  private activeSourceName(): string {
    const src = this.store.getActiveSource();
    return src ? src.info().name : I18n.t('app.name');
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

              Text(this.appVersionText)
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
                      this.store.openConfirmModal(
                        I18n.t('account.signOut'),
                        I18n.t('account.signOutConfirm'),
                        I18n.t('account.signOut'),
                        async () => {
                          await this.store.signOutActive();
                        },
                        'signOut',
                        true
                      );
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

            // Storage & About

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
                    this.store.openConfirmModal(
                      this.loc('清理歌曲缓存', 'Clear Song Cache'),
                      this.loc(
                        `将清理 ${this.formatBytes(this.store.cacheSizeBytes)} 已缓存音频文件，歌单与收藏数据不受影响。`,
                        `This will free ${this.formatBytes(this.store.cacheSizeBytes)} of cached audio. Your playlists and favorites remain safe.`
                      ),
                      I18n.t('common.confirm'),
                      () => {
                        this.store.clearSongCache();
                      },
                      'trash',
                      true
                    );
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
                  .enabled(this.store.localStorageBytes > 0)
                  .onClick(() => {
                    if (this.store.localStorageBytes > 0) {
                      this.store.openConfirmModal(
                        I18n.t('settings.clearLocal'),
                        `${I18n.t('settings.clearLocalConfirm')}\n${this.loc(
                          `当前占用：${this.formatBytes(this.store.localStorageBytes)}`,
                          `Current usage: ${this.formatBytes(this.store.localStorageBytes)}`
                        )}`,
                        I18n.t('settings.clearLocal'),
                        async () => {
                          await this.store.clearLocalMusic();
                        },
                        'trash',
                        true
                      );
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
  }
}
