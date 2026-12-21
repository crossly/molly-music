import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';

interface ProcessPermissionSummary {
  hasFfmpeg: boolean;
  hasYtdlp: boolean;
  otherBins: string[];
}

function summarizeProcessPermissions(patterns: string[]): ProcessPermissionSummary {
  let hasFfmpeg = false;
  let hasYtdlp = false;
  const otherBins: string[] = [];
  const seen = new Set<string>();
  for (let i = 0; i < patterns.length; i++) {
    const raw = patterns[i].trim();
    if (raw.length === 0) {
      continue;
    }
    let base = raw;
    const slash = Math.max(base.lastIndexOf('/'), base.lastIndexOf('\\'));
    if (slash >= 0 && slash + 1 < base.length) {
      base = base.substring(slash + 1);
    }
    const lower = base.toLowerCase();
    const norm = lower.endsWith('.exe') ? lower.substring(0, lower.length - 4) : lower;
    if (norm.indexOf('ffmpeg') >= 0) {
      hasFfmpeg = true;
      continue;
    }
    if (norm.indexOf('yt-dlp') >= 0) {
      hasYtdlp = true;
      continue;
    }
    if (norm === 'node' || norm === 'deno' || norm === 'bun' || norm.startsWith('cover-') || norm === 'cover') {
      continue;
    }
    if (base.length > 0 && !seen.has(base)) {
      seen.add(base);
      otherBins.push(base);
    }
  }
  return { hasFfmpeg, hasYtdlp, otherBins };
}

/**
 * Native Liquid-Glass QR code & status sign-in modal driven by plugin host.signInPrompt().
 */
@ComponentV2
export struct SignInDialog {
  private store: AppStore = AppStore.instance();

  private isHttpUrl(url: string): boolean {
    const trimmed = url.trim();
    return trimmed.startsWith('http://') || trimmed.startsWith('https://');
  }

  private isZh(): boolean {
    return this.store.language === 'zh-CN';
  }

  private openInBrowser(url: string): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        uri: url.trim()
      };
      ctx.startAbility(want).catch((err: Error) => {
        this.store.showToast(err.message || (this.isZh() ? '无法打开浏览器' : 'Unable to open browser'));
      });
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      this.store.showToast(msg);
    }
  }

  private copyAuthLink(url: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, url.trim());
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast(I18n.t('account.linkCopied'));
      }).catch((err: Error) => {
        this.store.showToast(err.message || (this.isZh() ? '复制链接失败' : 'Failed to copy link'));
      });
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      this.store.showToast(msg);
    }
  }

  build() {
    if (this.store.signInModal.visible) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            this.store.cancelSignIn();
          })

        Column({ space: 16 }) {
          Row() {
            Text(this.store.signInModal.pluginName.length > 0
              ? `${I18n.t('account.signIn')} · ${this.store.signInModal.pluginName}`
              : I18n.t('account.signIn'))
              .fontSize(ThemeTokens.FONT_SECTION)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(15)
                .fontColor([$r('app.color.text_secondary')])
            }
            .width(34)
            .height(34)
            .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
            .border({ width: 0.6, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .onClick(() => {
              this.store.cancelSignIn();
            })
          }
          .width('100%')

          Scroll() {
            Column({ space: 16 }) {
              if (this.store.signInModal.qr.length > 0) {
                Stack({ alignContent: Alignment.Center }) {
                  QRCode(this.store.signInModal.qr)
                    .width(194)
                    .height(194)
                    .color('#141014')
                    .backgroundColor('#FFFFFF')
                }
                .padding(16)
                .borderRadius(ThemeTokens.RADIUS_LG)
                .backgroundColor('#FFFFFF')
                .border({
                  width: 1,
                  color: ThemeTokens.rimBorderColor(this.store.isDark)
                })
                .shadow({
                  radius: 20,
                  color: ThemeTokens.glassShadowColor(this.store.isDark),
                  offsetX: 0,
                  offsetY: 8
                })
              } else if (this.store.signInModal.busy) {
                LoadingProgress()
                  .width(42)
                  .height(42)
                  .color($r('app.color.accent_jasmine'))
                  .margin({ top: 18, bottom: 18 })
              }

              if (this.store.signInModal.text.length > 0) {
                Text(this.store.signInModal.text)
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontColor($r('app.color.text_secondary'))
                  .textAlign(TextAlign.Center)
                  .lineHeight(21)
                  .width('100%')
              }

              if (this.isHttpUrl(this.store.signInModal.qr)) {
                Column({ space: 8 }) {
                  Row({ space: 10 }) {
                    Button({ type: ButtonType.Capsule }) {
                      Row({ space: 6 }) {
                        SymbolGlyph($r('sys.symbol.compass'))
                          .fontSize(15)
                          .fontColor([$r('app.color.accent_jasmine')])
                        Text(I18n.t('account.openBrowser'))
                          .fontSize(ThemeTokens.FONT_CAPTION)
                          .fontWeight(600)
                          .fontColor($r('app.color.accent_jasmine'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                    }
                    .layoutWeight(1)
                    .height(42)
                    .backgroundColor($r('app.color.accent_jasmine_soft'))
                    .border({ width: 0.8, color: ThemeTokens.accentBorderColor(this.store.isDark) })
                    .onClick(() => {
                      this.openInBrowser(this.store.signInModal.qr);
                    })

                    Button({ type: ButtonType.Capsule }) {
                      Row({ space: 6 }) {
                        SymbolGlyph($r('sys.symbol.rectangle_on_rectangle'))
                          .fontSize(14)
                          .fontColor([$r('app.color.text_primary')])
                        Text(I18n.t('account.copyLink'))
                          .fontSize(ThemeTokens.FONT_CAPTION)
                          .fontWeight(600)
                          .fontColor($r('app.color.text_primary'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                    }
                    .layoutWeight(1)
                    .height(42)
                    .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
                    .border({ width: 0.8, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                    .onClick(() => {
                      this.copyAuthLink(this.store.signInModal.qr);
                    })
                  }
                  .width('100%')

                  Text(I18n.t('account.qrHint'))
                    .fontSize(ThemeTokens.FONT_MICRO)
                    .fontColor($r('app.color.text_tertiary'))
                    .textAlign(TextAlign.Center)
                    .lineHeight(16)
                    .width('100%')
                }
                .width('100%')
              }

              if (this.store.signInModal.error.length > 0) {
                Text(this.store.signInModal.error)
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontColor($r('app.color.accent_rose'))
                  .textAlign(TextAlign.Center)
                  .padding(10)
                  .borderRadius(ThemeTokens.RADIUS_SM)
                  .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))
                  .border({ width: 0.6, color: ThemeTokens.statusDangerBorder(this.store.isDark) })
                  .width('100%')
              }
            }
            .width('100%')
            .padding({ bottom: 4 })
            .alignItems(HorizontalAlign.Center)
          }
          .width('100%')
          .flexShrink(1)
          .constraintSize({ maxHeight: 440 })
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)

          Button({ type: ButtonType.Capsule }) {
            Text(I18n.t('common.cancel'))
              .fontSize(ThemeTokens.FONT_BODY)
              .fontWeight(600)
              .fontColor($r('app.color.text_primary'))
          }
          .width('100%')
          .height(44)
          .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
          .border({ width: 0.8, color: ThemeTokens.glassBorderColor(this.store.isDark) })
          .onClick(() => {
            this.store.cancelSignIn();
          })
        }
        .width('88%')
        .constraintSize({ maxWidth: 380, maxHeight: '80%' })
        .margin({ top: 24, bottom: 24 })
        .padding(22)
        .borderRadius(ThemeTokens.RADIUS_XL)
        .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
        .border({
          width: 1,
          color: ThemeTokens.glassBorderColor(this.store.isDark)
        })
        .shadow({
          radius: 36,
          color: ThemeTokens.glassShadowColor(this.store.isDark),
          offsetX: 0,
          offsetY: 16
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY)
    }
  }
}

/**
 * Native Liquid-Glass plugin install/update confirmation modal displaying manifest metadata & permissions.
 */
@ComponentV2
export struct InstallConfirmDialog {
  @Local store: AppStore = AppStore.instance();
  @Local showAllHosts: boolean = false;

  private readonly collapsedHostLimit: number = 6;

  @Monitor('store.installModal')
  onInstallModalToggle(): void {
    if (!this.store.installModal.visible) {
      this.showAllHosts = false;
    }
  }

  private visibleNetworkHosts(hosts: string[]): string[] {
    if (this.showAllHosts || hosts.length <= this.collapsedHostLimit) {
      return hosts;
    }
    return hosts.slice(0, this.collapsedHostLimit);
  }

  private hasFfmpegPerm(patterns: string[]): boolean {
    return summarizeProcessPermissions(patterns).hasFfmpeg;
  }

  private hasYtdlpPerm(patterns: string[]): boolean {
    return summarizeProcessPermissions(patterns).hasYtdlp;
  }

  private hasOtherCliPerm(patterns: string[]): boolean {
    return summarizeProcessPermissions(patterns).otherBins.length > 0;
  }

  private hasAnyProcessBucket(patterns: string[]): boolean {
    const s = summarizeProcessPermissions(patterns);
    return s.hasFfmpeg || s.hasYtdlp || s.otherBins.length > 0;
  }

  private isZh(): boolean {
    return this.store.language === 'zh-CN';
  }

  private hasRemoteBridgeConfigured(): boolean {
    return this.store.settings.remoteBridgeUrl.trim().length > 0;
  }

  private formatOtherCliNote(patterns: string[]): string {
    const bins = summarizeProcessPermissions(patterns).otherBins;
    const sep = this.isZh() ? '、' : ', ';
    const more = this.isZh() ? ' 等' : '…';
    const display = bins.slice(0, 3).join(sep) + (bins.length > 3 ? more : '');
    if (this.hasRemoteBridgeConfigured()) {
      return this.isZh()
        ? `外部工具（${display}）：将通过已连接的远端服务运行。`
        : `External tools (${display}): Runs via your connected remote helper.`;
    }
    return this.isZh()
      ? `外部工具（${display}）：需在「设置 → 远端服务」连接电脑或 NAS 运行。`
      : `External tools (${display}): Connect a computer or NAS in Settings → Remote Helper.`;
  }

  build() {
    if (this.store.installModal.visible && this.store.installModal.pending !== null) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            if (!this.store.installModal.installing) {
              this.store.cancelPendingInstall();
            }
          })

        Column({ space: 16 }) {
          Row({ space: 12 }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.square_grid_2x2'))
                .fontSize(20)
                .fontColor([$r('app.color.accent_jasmine')])
            }
            .width(44)
            .height(44)
            .borderRadius(ThemeTokens.RADIUS_SM)
            .backgroundColor($r('app.color.accent_jasmine_soft'))
            .border({ width: 0.8, color: ThemeTokens.accentBorderColor(this.store.isDark) })

            Column({ space: 3 }) {
              Row({ space: 6 }) {
                Text(this.store.installModal.pending!.manifest.name)
                  .fontSize(ThemeTokens.FONT_SECTION)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .flexShrink(1)

                if (this.store.installModal.pending!.isUpdate) {
                  Text(I18n.t('plugins.update'))
                    .fontSize(ThemeTokens.FONT_MICRO)
                    .fontWeight(600)
                    .fontColor($r('app.color.accent_jasmine'))
                    .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                    .borderRadius(ThemeTokens.RADIUS_PILL)
                    .backgroundColor($r('app.color.accent_jasmine_soft'))
                }
              }

              Text(`v${this.store.installModal.pending!.manifest.version} · ${this.store.installModal.pending!.repo || this.store.installModal.pending!.manifest.id}`)
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontColor($r('app.color.text_secondary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')

          // Scrollable permissions section (fixed header above, fixed CTA buttons below — never overflows!)
          Scroll() {
            Column({ space: 10 }) {
              Text(I18n.t('plugins.permissions'))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontWeight(600)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')

              if (this.store.installModal.pending!.manifest.permissions.network.length === 0 &&
                !this.hasAnyProcessBucket(this.store.installModal.pending!.manifest.permissions.process)) {
                Text(I18n.t('plugins.noPermissions'))
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontColor($r('app.color.text_tertiary'))
                  .width('100%')
              }

              if (this.store.installModal.pending!.manifest.permissions.network.length > 0) {
                Column({ space: 8 }) {
                  Row({ space: 8 }) {
                    Text(I18n.t('plugins.networkPerm'))
                      .fontSize(ThemeTokens.FONT_MICRO)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_tertiary'))

                    Blank()

                    Text(this.isZh()
                      ? `共 ${this.store.installModal.pending!.manifest.permissions.network.length} 个域名`
                      : `${this.store.installModal.pending!.manifest.permissions.network.length} hosts`)
                      .fontSize(ThemeTokens.FONT_MICRO)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_secondary'))
                      .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                      .borderRadius(ThemeTokens.RADIUS_PILL)
                      .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Flex({ wrap: FlexWrap.Wrap }) {
                    ForEach(
                      this.visibleNetworkHosts(this.store.installModal.pending!.manifest.permissions.network),
                      (host: string, idx: number) => {
                        Text(host)
                          .fontSize(ThemeTokens.FONT_MICRO)
                          .fontColor($r('app.color.text_primary'))
                          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                          .margin({ right: 6, bottom: 6 })
                          .borderRadius(ThemeTokens.RADIUS_XS)
                          .backgroundColor(ThemeTokens.surfacePillBg(this.store.isDark))
                          .border({ width: 0.5, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                      },
                      (host: string, idx: number) => `perm_net_${idx}_${host}`
                    )
                  }
                  .width('100%')

                  if (this.store.installModal.pending!.manifest.permissions.network.length > this.collapsedHostLimit) {
                    Row({ space: 4 }) {
                      Text(this.showAllHosts
                        ? (this.isZh() ? '收起域名列表' : 'Show Less')
                        : (this.isZh()
                          ? `展开全部 ${this.store.installModal.pending!.manifest.permissions.network.length} 个域名`
                          : `Show all ${this.store.installModal.pending!.manifest.permissions.network.length} hosts`))
                        .fontSize(ThemeTokens.FONT_MICRO)
                        .fontWeight(600)
                        .fontColor($r('app.color.accent_jasmine'))
                      SymbolGlyph(this.showAllHosts
                        ? $r('sys.symbol.chevron_up')
                        : $r('sys.symbol.chevron_down'))
                        .fontSize(11)
                        .fontColor([$r('app.color.accent_jasmine')])
                    }
                    .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                    .borderRadius(ThemeTokens.RADIUS_PILL)
                    .backgroundColor($r('app.color.accent_jasmine_soft'))
                    .onClick(() => {
                      MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
                        this.showAllHosts = !this.showAllHosts;
                      });
                    })
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }

              if (this.hasAnyProcessBucket(this.store.installModal.pending!.manifest.permissions.process)) {
                Column({ space: 8 }) {
                  if (this.hasFfmpegPerm(this.store.installModal.pending!.manifest.permissions.process)) {
                    Row({ space: 8 }) {
                      SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                        .fontSize(16)
                        .fontColor([ThemeTokens.statusSuccessText(this.store.isDark)])
                        .margin({ top: 1 })
                      Text(this.isZh()
                        ? '音频解码已内置支持：该插件所需的 ffmpeg 将由系统直接解码播放，无需额外配置。'
                        : 'Built-in audio decoding: ffmpeg requests are handled directly by the system with no extra setup.')
                        .fontSize(ThemeTokens.FONT_MICRO)
                        .fontWeight(600)
                        .fontColor(ThemeTokens.statusSuccessText(this.store.isDark))
                        .lineHeight(17)
                        .layoutWeight(1)
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Top)
                    .padding(10)
                    .borderRadius(ThemeTokens.RADIUS_SM)
                    .backgroundColor(ThemeTokens.statusSuccessBg(this.store.isDark))
                    .border({ width: 0.6, color: ThemeTokens.statusSuccessBorder(this.store.isDark) })
                  }

                  if (this.hasYtdlpPerm(this.store.installModal.pending!.manifest.permissions.process)) {
                    Row({ space: 8 }) {
                      SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                        .fontSize(16)
                        .fontColor([ThemeTokens.statusSuccessText(this.store.isDark)])
                        .margin({ top: 1 })
                      Text(this.isZh()
                        ? '音频解析已内置支持：该插件所需的 yt-dlp 将由内置解析器直接处理，无需额外配置。'
                        : 'Built-in audio extraction: yt-dlp requests are handled directly by the built-in extractor with no extra setup.')
                        .fontSize(ThemeTokens.FONT_MICRO)
                        .fontWeight(600)
                        .fontColor(ThemeTokens.statusSuccessText(this.store.isDark))
                        .lineHeight(17)
                        .layoutWeight(1)
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Top)
                    .padding(10)
                    .borderRadius(ThemeTokens.RADIUS_SM)
                    .backgroundColor(ThemeTokens.statusSuccessBg(this.store.isDark))
                    .border({ width: 0.6, color: ThemeTokens.statusSuccessBorder(this.store.isDark) })
                  }

                  if (this.hasOtherCliPerm(this.store.installModal.pending!.manifest.permissions.process)) {
                    Row({ space: 8 }) {
                      SymbolGlyph(this.hasRemoteBridgeConfigured()
                        ? $r('sys.symbol.checkmark_circle_fill')
                        : $r('sys.symbol.exclamationmark_triangle'))
                        .fontSize(16)
                        .fontColor([this.hasRemoteBridgeConfigured()
                          ? ThemeTokens.statusSuccessText(this.store.isDark)
                          : ThemeTokens.statusWarningText(this.store.isDark)])
                        .margin({ top: 1 })
                      Text(this.formatOtherCliNote(this.store.installModal.pending!.manifest.permissions.process))
                        .fontSize(ThemeTokens.FONT_MICRO)
                        .fontWeight(600)
                        .fontColor(this.hasRemoteBridgeConfigured()
                          ? ThemeTokens.statusSuccessText(this.store.isDark)
                          : ThemeTokens.statusWarningText(this.store.isDark))
                        .lineHeight(17)
                        .layoutWeight(1)
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Top)
                    .padding(10)
                    .borderRadius(ThemeTokens.RADIUS_SM)
                    .backgroundColor(this.hasRemoteBridgeConfigured()
                      ? ThemeTokens.statusSuccessBg(this.store.isDark)
                      : ThemeTokens.statusWarningBg(this.store.isDark))
                    .border({
                      width: 0.6,
                      color: this.hasRemoteBridgeConfigured()
                        ? ThemeTokens.statusSuccessBorder(this.store.isDark)
                        : ThemeTokens.statusWarningBorder(this.store.isDark)
                    })
                  }
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(14)
          }
          .width('100%')
          .flexShrink(1)
          .constraintSize({ maxHeight: 280 })
          .align(Alignment.TopStart)
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
          .borderRadius(ThemeTokens.RADIUS_MD)
          .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
          .border({ width: 0.6, color: ThemeTokens.glassBorderColor(this.store.isDark) })

          if (this.store.installModal.error.length > 0) {
            Text(this.store.installModal.error)
              .fontSize(ThemeTokens.FONT_CAPTION)
              .fontColor($r('app.color.accent_rose'))
              .padding(10)
              .borderRadius(ThemeTokens.RADIUS_SM)
              .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))
              .border({ width: 0.6, color: ThemeTokens.statusDangerBorder(this.store.isDark) })
              .width('100%')
          }

          Row({ space: 10 }) {
            Button({ type: ButtonType.Capsule }) {
              Text(I18n.t('common.cancel'))
                .fontSize(ThemeTokens.FONT_BODY)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
            }
            .layoutWeight(1)
            .height(44)
            .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
            .border({ width: 0.8, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .enabled(!this.store.installModal.installing)
            .onClick(() => {
              this.store.cancelPendingInstall();
            })

            Button({ type: ButtonType.Capsule }) {
              Row({ space: 6 }) {
                if (this.store.installModal.installing) {
                  LoadingProgress()
                    .width(16)
                    .height(16)
                    .color('#FFFFFF')
                }
                Text(this.store.installModal.installing
                  ? I18n.t('plugins.installing')
                  : I18n.t('plugins.confirmInstall'))
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontWeight(600)
                  .fontColor('#FFFFFF')
              }
            }
            .layoutWeight(1)
            .height(44)
            .backgroundColor($r('app.color.accent_jasmine'))
            .shadow({
              radius: 16,
              color: ThemeTokens.accentShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 6
            })
            .enabled(!this.store.installModal.installing)
            .onClick(() => {
              this.store.confirmPendingInstall();
            })
          }
          .width('100%')
        }
        .width('90%')
        .constraintSize({ maxWidth: 420, maxHeight: '80%' })
        .margin({ top: 24, bottom: 24 })
        .padding(22)
        .borderRadius(ThemeTokens.RADIUS_XL)
        .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
        .border({
          width: 1,
          color: ThemeTokens.glassBorderColor(this.store.isDark)
        })
        .shadow({
          radius: 36,
          color: ThemeTokens.glassShadowColor(this.store.isDark),
          offsetX: 0,
          offsetY: 16
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 })))
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY)
    }
  }
}

/**
 * Unified root-level Liquid-Glass confirmation modal (replaces bindContentCover
 * to prevent HarmonyOS ArkUI ModalPage ghost overlays that freeze touches).
 */
@ComponentV2
export struct AppConfirmDialog {
  private store: AppStore = AppStore.instance();

  private iconResource(): Resource {
    if (this.store.confirmModal.icon === 'signOut') {
      return $r('sys.symbol.person_crop_circle_fill');
    }
    if (this.store.confirmModal.icon === 'warning') {
      return $r('sys.symbol.exclamationmark_triangle');
    }
    return $r('sys.symbol.trash');
  }

  build() {
    if (this.store.confirmModal.visible) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            if (!this.store.confirmModal.busy) {
              this.store.dismissConfirmModal();
            }
          })

        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph(this.iconResource())
                .fontSize(18)
                .fontColor([this.store.confirmModal.destructive
                  ? $r('app.color.accent_rose')
                  : $r('app.color.accent_jasmine')])
            }
            .width(36)
            .height(36)
            .borderRadius(ThemeTokens.RADIUS_SM)
            .backgroundColor(this.store.confirmModal.destructive
              ? ThemeTokens.statusDangerBg(this.store.isDark)
              : $r('app.color.accent_jasmine_soft'))

            Text(this.store.confirmModal.title)
              .fontSize(ThemeTokens.FONT_SECTION)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (this.store.confirmModal.message.length > 0) {
            Text(this.store.confirmModal.message)
              .fontSize(ThemeTokens.FONT_BODY)
              .fontColor($r('app.color.text_secondary'))
              .lineHeight(21)
              .width('100%')
          }

          Row({ space: 10 }) {
            Button({ type: ButtonType.Capsule }) {
              Text(this.store.confirmModal.cancelLabel || I18n.t('common.cancel'))
                .fontSize(ThemeTokens.FONT_BODY)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
            .border({ width: 0.6, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .enabled(!this.store.confirmModal.busy)
            .onClick(() => {
              this.store.dismissConfirmModal();
            })

            Button({ type: ButtonType.Capsule }) {
              Row({ space: 6 }) {
                if (this.store.confirmModal.busy) {
                  LoadingProgress()
                    .width(15)
                    .height(15)
                    .color('#FFFFFF')
                }
                Text(this.store.confirmModal.confirmLabel)
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontColor('#FFFFFF')
                  .fontWeight(600)
              }
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor(this.store.confirmModal.destructive
              ? $r('app.color.accent_rose')
              : $r('app.color.accent_jasmine'))
            .enabled(!this.store.confirmModal.busy)
            .onClick(() => {
              this.store.acceptConfirmModal();
            })
          }
          .width('100%')
          .margin({ top: 4 })
        }
        .width('86%')
        .constraintSize({ maxWidth: 380, maxHeight: '78%' })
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
}
