import { common, Want } from '@kit.AbilityKit';
import {
  CommunityPlugin,
  PluginSettingDef,
  PluginSettingOption,
  SourceInfo
} from '../model/MusicModels';
import { PluginLogEntry } from '../store/AppStoreContract';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { CoverArt } from '../components/CoverArt';

type ProcessCompatKind = 'none' | 'native' | 'innertube' | 'bridgeReady' | 'bridgeNeeded';

interface ProcessCompatTag {
  kind: ProcessCompatKind;
  label: string;
  isEmerald: boolean;
}

/**
 * Inset-grouped installed plugin row with direct sign-in pill, HarmonyOS compatibility badge,
 * enable switch, and collapsible MyGo inline typed settings & permissions drawer.
 */
@ComponentV2
struct InstalledPluginRow {
  @Param @Require info: SourceInfo;
  @Event onRequestRemove: (info: SourceInfo) => void = () => {};
  @Event onRequestSignOut: (info: SourceInfo) => void = () => {};

  @Local expanded: boolean = false;
  @Local showAllHosts: boolean = false;
  @Local iconFailed: boolean = false;
  @Local drafts: Record<string, string> = {};
  @Local dirtyKeys: string[] = [];
  @Local revealedPasswords: Record<string, boolean> = {};
  @Local saving: boolean = false;
  @Local updating: boolean = false;

  private readonly collapsedHostLimit: number = 6;
  private store: AppStore = AppStore.instance();

  private visibleNetworkHosts(): string[] {
    const hosts = this.info.permissions.network;
    if (this.showAllHosts || hosts.length <= this.collapsedHostLimit) {
      return hosts;
    }
    return hosts.slice(0, this.collapsedHostLimit);
  }

  aboutToAppear(): void {
    this.loadDrafts();
  }

  private isZh(): boolean {
    return this.store.language === 'zh-CN';
  }

  private isActive(): boolean {
    return this.info.id === this.store.activeSourceId;
  }

  private hasUpdate(): boolean {
    return this.info.updateVersion !== undefined &&
      this.info.updateVersion.length > 0 &&
      this.info.repo.length > 0;
  }

  private iconUri(): string {
    const raw = this.info.iconPath;
    if (!raw || raw.length === 0) {
      return '';
    }
    if (raw.startsWith('file://') || raw.startsWith('http://') || raw.startsWith('https://')) {
      return raw;
    }
    return `file://${raw}`;
  }

  private shortRepoName(): string {
    const repo = this.info.repo.trim();
    if (repo.length === 0) {
      return '';
    }
    const slashIdx = repo.lastIndexOf('/');
    if (slashIdx >= 0 && slashIdx + 1 < repo.length) {
      return repo.substring(slashIdx + 1);
    }
    return repo;
  }

  private processCompatTag(info: SourceInfo): ProcessCompatTag {
    const list = info.permissions.process;
    if (!list || list.length === 0) {
      return { kind: 'none', label: '', isEmerald: true };
    }
    let hasFfmpeg = false;
    let hasYtdlp = false;
    let hasCover = false;
    let hasDesktopBin = false;
    for (let i = 0; i < list.length; i++) {
      const raw = list[i].trim();
      if (raw.length === 0) {
        continue;
      }
      let base = raw;
      const slash = Math.max(base.lastIndexOf('/'), base.lastIndexOf('\\'));
      if (slash >= 0 && slash + 1 < base.length) {
        base = base.substring(slash + 1);
      }
      const lower = base.toLowerCase();
      const cmd = lower.endsWith('.exe') ? lower.substring(0, lower.length - 4) : lower;
      if (cmd.indexOf('ffmpeg') >= 0) {
        hasFfmpeg = true;
      } else if (cmd.indexOf('yt-dlp') >= 0) {
        hasYtdlp = true;
      } else if (cmd.startsWith('cover-') || cmd === 'cover') {
        hasCover = true;
      } else if (cmd === 'node' || cmd === 'deno' || cmd === 'bun') {
        // JS runtime hint — handled by host / shims
      } else if (cmd.length > 0) {
        hasDesktopBin = true;
      }
    }
    if (hasDesktopBin) {
      if (this.store.settings.remoteBridgeUrl.trim().length > 0) {
        return {
          kind: 'bridgeReady',
          label: this.isZh() ? '远端已连接' : 'Remote Ready',
          isEmerald: true
        };
      }
      return {
        kind: 'bridgeNeeded',
        label: this.isZh() ? '需远端服务' : 'Needs Remote',
        isEmerald: false
      };
    }
    if (hasYtdlp) {
      return {
        kind: 'innertube',
        label: this.isZh() ? '内置支持' : 'Built-in',
        isEmerald: true
      };
    }
    if (hasFfmpeg || hasCover) {
      return {
        kind: 'native',
        label: this.isZh() ? '直接播放' : 'Direct Play',
        isEmerald: true
      };
    }
    return { kind: 'none', label: '', isEmerald: true };
  }

  private processDrawerNote(info: SourceInfo): string {
    const tag = this.processCompatTag(info);
    const listStr = info.permissions.process.join(', ');
    if (tag.kind === 'innertube') {
      return this.isZh()
        ? `音频解析 (${listStr})：已内置支持，无需额外配置`
        : `Audio extraction (${listStr}): Built-in support, no extra setup needed`;
    }
    if (tag.kind === 'native') {
      return this.isZh()
        ? `音频解码 (${listStr})：由系统直接播放，无需额外依赖`
        : `Audio decoding (${listStr}): Played directly by the system, no extra setup needed`;
    }
    if (tag.kind === 'bridgeReady') {
      return this.isZh()
        ? `外部工具 (${listStr})：将通过已连接的远端服务运行`
        : `External tools (${listStr}): Runs via your connected remote helper`;
    }
    if (tag.kind === 'bridgeNeeded') {
      return this.isZh()
        ? `外部工具 (${listStr})：需在「设置 → 远端服务」连接电脑或 NAS 运行`
        : `External tools (${listStr}): Connect a computer or NAS in Settings → Remote Helper`;
    }
    return `${I18n.t('plugins.processPerm')}: ${listStr}`;
  }

  private canSignIn(): boolean {
    if (!this.info.enabled) {
      return false;
    }
    const src = this.store.getSource(this.info.id);
    return src !== null && src.can('signIn');
  }

  private canSignOut(): boolean {
    const src = this.store.getSource(this.info.id);
    return src !== null && src.can('signOut');
  }

  private isSignedInActive(): boolean {
    return this.isActive() && this.store.account !== null;
  }

  private hasExpandableDetails(): boolean {
    return this.info.settings.length > 0 ||
      this.info.permissions.network.length > 0 ||
      this.info.permissions.process.length > 0;
  }

  private canRemove(): boolean {
    return !this.info.isLocal && this.info.id !== 'demo';
  }

  private hasActionStrip(): boolean {
    const showSwitch = this.info.enabled && !this.isActive();
    return showSwitch || this.canSignIn() || this.hasExpandableDetails() || this.hasUpdate() || this.canRemove();
  }

  private triggerUpdate(): void {
    if (this.updating || this.info.repo.length === 0) {
      return;
    }
    this.updating = true;
    this.store.startInstallRepo(this.info.repo).then(() => {
      this.updating = false;
    }).catch(() => {
      this.updating = false;
    });
  }

  private loadDrafts(): void {
    const map: Record<string, string> = {};
    for (let i = 0; i < this.info.settings.length; i++) {
      const def = this.info.settings[i];
      map[def.key] = this.store.getPluginSetting(this.info.id, def.key);
    }
    this.drafts = map;
    this.dirtyKeys = [];
  }

  private draftValue(key: string): string {
    const v = this.drafts[key];
    return v !== undefined ? v : this.store.getPluginSetting(this.info.id, key);
  }

  private updateDraft(key: string, val: string): void {
    const next: Record<string, string> = {};
    const defs = this.info.settings;
    for (let i = 0; i < defs.length; i++) {
      const k = defs[i].key;
      next[k] = k === key ? val : this.draftValue(k);
    }
    this.drafts = next;

    const saved = this.store.getPluginSetting(this.info.id, key);
    const nextDirty: string[] = [];
    for (let i = 0; i < defs.length; i++) {
      const def = defs[i];
      if (def.type === 'text' || def.type === 'password') {
        const cur = next[def.key] ?? '';
        const orig = def.key === key ? saved : this.store.getPluginSetting(this.info.id, def.key);
        if (cur !== orig) {
          nextDirty.push(def.key);
        }
      }
    }
    this.dirtyKeys = nextDirty;
  }

  private toggleReveal(key: string): void {
    const next: Record<string, boolean> = {};
    for (let i = 0; i < this.info.settings.length; i++) {
      const k = this.info.settings[i].key;
      next[k] = this.revealedPasswords[k] === true;
    }
    next[key] = !next[key];
    this.revealedPasswords = next;
  }

  private saveDirtySettings(): void {
    if (this.dirtyKeys.length === 0 || this.saving) {
      return;
    }
    this.saving = true;
    const keysToSave = this.dirtyKeys.slice();
    let chain: Promise<void> = Promise.resolve();
    for (let i = 0; i < keysToSave.length; i++) {
      const k = keysToSave[i];
      const v = this.draftValue(k);
      chain = chain.then(() => this.store.setPluginSetting(this.info.id, k, v));
    }
    chain.then(() => {
      this.saving = false;
      this.dirtyKeys = [];
      this.store.showToast(I18n.t('common.done'));
    }).catch((err: Error) => {
      this.saving = false;
      this.store.showToast(err.message);
    });
  }

  private selectOptionsFor(def: PluginSettingDef): SelectOption[] {
    const out: SelectOption[] = [];
    const opts = def.options ?? [];
    for (let i = 0; i < opts.length; i++) {
      out.push({ value: opts[i].label });
    }
    return out;
  }

  private selectedIndexFor(def: PluginSettingDef): number {
    const cur = this.draftValue(def.key);
    const opts = def.options ?? [];
    for (let i = 0; i < opts.length; i++) {
      if (opts[i].value === cur) {
        return i;
      }
    }
    return 0;
  }

  private selectedLabelFor(def: PluginSettingDef): string {
    const opts: PluginSettingOption[] = def.options ?? [];
    if (opts.length === 0) {
      return '';
    }
    return opts[this.selectedIndexFor(def)].label;
  }

  private isValidHelpLink(link?: string): boolean {
    if (!link) {
      return false;
    }
    const trimmed = link.trim();
    return trimmed.startsWith('http://') || trimmed.startsWith('https://');
  }

  private openHelpLink(url: string): void {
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

  @Builder
  SettingHelpLinkButton(url: string) {
    Row({ space: 3 }) {
      SymbolGlyph($r('sys.symbol.compass'))
        .fontSize(11)
        .fontColor([$r('app.color.accent_jasmine')])
      Text(this.isZh() ? '说明' : 'Help')
        .fontSize(ThemeTokens.FONT_NANO)
        .fontWeight(600)
        .fontColor($r('app.color.accent_jasmine'))
    }
    .padding({ left: 7, right: 8, top: 2, bottom: 2 })
    .borderRadius(ThemeTokens.RADIUS_PILL)
    .backgroundColor($r('app.color.accent_jasmine_soft'))
    .onClick(() => {
      this.openHelpLink(url);
    })
  }

  @Builder
  AccountActionMenu() {
    Menu() {
      if (this.store.account !== null) {
        MenuItem({ content: this.store.account.name })
          .enabled(false)
      }
      MenuItem({ content: this.isZh() ? '重新登录' : 'Re-sign In' })
        .onClick(() => {
          this.store.startSignIn(this.info.id);
        })
      if (this.canSignOut()) {
        MenuItem({ content: I18n.t('account.signOut') })
          .contentFontColor($r('app.color.accent_rose'))
          .onClick(() => {
            this.onRequestSignOut(this.info);
          })
      }
    }
  }

  build() {
    Column({ space: 10 }) {
      // Top Row: Icon tile + Name/Status/Meta + Enable Switch
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (this.iconUri().length > 0 && !this.iconFailed) {
            Image(this.iconUri())
              .width(42)
              .height(42)
              .borderRadius(12)
              .objectFit(ImageFit.Cover)
              .onError(() => {
                this.iconFailed = true;
              })
          } else {
            SymbolGlyph(this.info.isLocal ? $r('sys.symbol.folder_fill') : $r('sys.symbol.square_grid_2x2'))
              .fontSize(19)
              .fontColor([this.isActive()
                ? $r('app.color.accent_jasmine')
                : $r('app.color.text_secondary')])
          }
        }
        .width(42)
        .height(42)
        .borderRadius(ThemeTokens.RADIUS_SM)
        .clip(true)
        .backgroundColor(this.isActive()
          ? $r('app.color.accent_jasmine_soft')
          : ThemeTokens.surfaceControlBg(this.store.isDark))
        .border({
          width: 0.6,
          color: this.isActive()
            ? ThemeTokens.accentBorderColor(this.store.isDark)
            : ThemeTokens.rimBorderColor(this.store.isDark)
        })

        Column({ space: 4 }) {
          // Name + inline status pills
          Row({ space: 6 }) {
            Text(this.info.name)
              .fontSize(ThemeTokens.FONT_SUBTITLE)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.info.enabled ? $r('app.color.text_primary') : $r('app.color.text_tertiary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .flexShrink(1)

            if (this.isActive()) {
              Text(this.isZh() ? '使用中' : 'Active')
                .fontSize(ThemeTokens.FONT_NANO)
                .fontWeight(600)
                .fontColor('#FFFFFF')
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(ThemeTokens.RADIUS_PILL)
                .backgroundColor($r('app.color.accent_jasmine'))
            }

            if (this.hasUpdate()) {
              Row({ space: 4 }) {
                Column()
                  .width(5)
                  .height(5)
                  .borderRadius(2.5)
                  .backgroundColor($r('app.color.accent_jasmine'))
                Text(this.isZh() ? '可更新' : 'Update')
                  .fontSize(ThemeTokens.FONT_NANO)
                  .fontWeight(600)
                  .fontColor(ThemeTokens.statusWarningText(this.store.isDark))
              }
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(ThemeTokens.RADIUS_PILL)
              .backgroundColor(ThemeTokens.statusWarningBg(this.store.isDark))
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          // Concise single-line metadata + HarmonyOS native audio compatibility pill
          Row({ space: 6 }) {
            Text(`v${this.info.version}${this.shortRepoName().length > 0 ? ' · ' + this.shortRepoName() : ''}`)
              .fontSize(ThemeTokens.FONT_CAPTION)
              .fontColor($r('app.color.text_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .flexShrink(1)

            if (this.processCompatTag(this.info).kind !== 'none') {
              Text(this.processCompatTag(this.info).label)
                .fontSize(ThemeTokens.FONT_NANO)
                .fontWeight(600)
                .fontColor(this.processCompatTag(this.info).isEmerald
                  ? ThemeTokens.statusSuccessText(this.store.isDark)
                  : ThemeTokens.statusWarningText(this.store.isDark))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(ThemeTokens.RADIUS_PILL)
                .backgroundColor(this.processCompatTag(this.info).isEmerald
                  ? ThemeTokens.statusSuccessBg(this.store.isDark)
                  : ThemeTokens.statusWarningBg(this.store.isDark))
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (!this.info.isLocal) {
          Toggle({ type: ToggleType.Switch, isOn: this.info.enabled })
            .selectedColor($r('app.color.accent_jasmine'))
            .onChange((isOn: boolean) => {
              if (isOn !== this.info.enabled) {
                this.store.togglePluginEnabled(this.info.id);
              }
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // Compact contextual Action Strip
      if (this.hasActionStrip()) {
        Row({ space: 8 }) {
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            // Switch active source
            if (this.info.enabled && !this.isActive()) {
              Button({ type: ButtonType.Capsule }) {
                Text(I18n.t('plugins.useSource'))
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontWeight(600)
                  .fontColor($r('app.color.accent_jasmine'))
                  .padding({ left: 11, right: 11, top: 5, bottom: 5 })
              }
              .height(28)
              .backgroundColor($r('app.color.accent_jasmine_soft'))
              .margin({ right: 6, top: 2, bottom: 2 })
              .onClick(() => {
                this.store.switchSource(this.info.id);
              })
            }

            // Direct 1-tap Auth pill
            if (this.canSignIn()) {
              if (this.isSignedInActive()) {
                Row({ space: 4 }) {
                  SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
                    .fontSize(13)
                    .fontColor([ThemeTokens.statusSuccessText(this.store.isDark)])
                  Text(`${this.isZh() ? '已登录' : 'Signed in'} · ${this.store.account!.name}`)
                    .fontSize(ThemeTokens.FONT_CAPTION)
                    .fontWeight(600)
                    .fontColor(ThemeTokens.statusSuccessText(this.store.isDark))
                    .maxLines(1)
                    .constraintSize({ maxWidth: 150 })
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .height(28)
                .padding({ left: 9, right: 10 })
                .borderRadius(ThemeTokens.RADIUS_PILL)
                .backgroundColor(ThemeTokens.statusSuccessBg(this.store.isDark))
                .border({ width: 0.6, color: ThemeTokens.statusSuccessBorder(this.store.isDark) })
                .margin({ right: 6, top: 2, bottom: 2 })
                .bindMenu(this.AccountActionMenu)
              } else {
                Button({ type: ButtonType.Capsule }) {
                  Row({ space: 4 }) {
                    SymbolGlyph($r('sys.symbol.person'))
                      .fontSize(12)
                      .fontColor([$r('app.color.accent_jasmine')])
                    Text(I18n.t('account.signIn'))
                      .fontSize(ThemeTokens.FONT_CAPTION)
                      .fontWeight(600)
                      .fontColor($r('app.color.accent_jasmine'))
                  }
                  .padding({ left: 10, right: 11, top: 4, bottom: 4 })
                }
                .height(28)
                .backgroundColor($r('app.color.accent_jasmine_soft'))
                .border({ width: 0.8, color: ThemeTokens.accentBorderColor(this.store.isDark) })
                .margin({ right: 6, top: 2, bottom: 2 })
                .onClick(() => {
                  this.store.startSignIn(this.info.id);
                })
              }
            }

            // Config / Permissions disclosure pill
            if (this.hasExpandableDetails()) {
              Button({ type: ButtonType.Capsule }) {
                Row({ space: 4 }) {
                  SymbolGlyph(this.info.settings.length > 0
                    ? $r('sys.symbol.gearshape')
                    : $r('sys.symbol.info_circle'))
                    .fontSize(12)
                    .fontColor([$r('app.color.text_secondary')])
                  Text(this.info.settings.length > 0
                    ? (this.isZh() ? '配置' : 'Config')
                    : (this.isZh() ? '权限' : 'Permissions'))
                    .fontSize(ThemeTokens.FONT_CAPTION)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                  SymbolGlyph(this.expanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
                    .fontSize(11)
                    .fontColor([$r('app.color.text_tertiary')])
                }
                .padding({ left: 10, right: 9, top: 5, bottom: 5 })
              }
              .height(28)
              .backgroundColor($r('app.color.surface_elevated'))
              .margin({ right: 6, top: 2, bottom: 2 })
              .onClick(() => {
                const nextExpanded = !this.expanded;
                if (nextExpanded) {
                  this.loadDrafts();
                }
                MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
                  this.expanded = nextExpanded;
                });
              })
            }

            // Update pill
            if (this.hasUpdate()) {
              Button({ type: ButtonType.Capsule }) {
                Row({ space: 4 }) {
                  if (this.updating) {
                    LoadingProgress()
                      .width(12)
                      .height(12)
                      .color('#FFFFFF')
                  } else {
                    SymbolGlyph($r('sys.symbol.square_and_arrow_down'))
                      .fontSize(12)
                      .fontColor(['#FFFFFF'])
                  }
                  Text(`${I18n.t('plugins.update')} v${this.info.updateVersion}`)
                    .fontSize(ThemeTokens.FONT_CAPTION)
                    .fontWeight(600)
                    .fontColor('#FFFFFF')
                }
                .padding({ left: 10, right: 11, top: 5, bottom: 5 })
              }
              .height(28)
              .backgroundColor($r('app.color.accent_jasmine'))
              .margin({ right: 6, top: 2, bottom: 2 })
              .enabled(!this.updating)
              .onClick(() => {
                this.triggerUpdate();
              })
            }
          }
          .layoutWeight(1)

          if (this.canRemove()) {
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.trash'))
                .fontSize(14)
                .fontColor([$r('app.color.accent_rose')])
            }
            .width(28)
            .height(28)
            .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))
            .onClick(() => {
              this.onRequestRemove(this.info);
            })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }

      // Inline Permissions + MyGo Typed Settings Drawer
      if (this.expanded) {
        Column({ space: 12 }) {
          // Permissions summary
          if (this.info.permissions.network.length > 0 || this.info.permissions.process.length > 0) {
            Column({ space: 6 }) {
              Text(I18n.t('plugins.permissions'))
                .fontSize(ThemeTokens.FONT_MICRO)
                .fontWeight(600)
                .fontColor($r('app.color.text_tertiary'))
                .width('100%')

              if (this.info.permissions.network.length > 0) {
                Row({ space: 6 }) {
                  Text(I18n.t('plugins.networkPerm'))
                    .fontSize(ThemeTokens.FONT_MICRO)
                    .fontColor($r('app.color.text_tertiary'))
                  Blank()
                  Text(this.isZh()
                    ? `共 ${this.info.permissions.network.length} 个域名`
                    : `${this.info.permissions.network.length} hosts`)
                    .fontSize(ThemeTokens.FONT_NANO)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_secondary'))
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .borderRadius(ThemeTokens.RADIUS_PILL)
                    .backgroundColor($r('app.color.surface_card'))
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(this.visibleNetworkHosts(), (host: string, idx: number) => {
                    Text(host)
                      .fontSize(ThemeTokens.FONT_MICRO)
                      .fontColor($r('app.color.text_secondary'))
                      .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                      .margin({ right: 5, bottom: 5 })
                      .borderRadius(ThemeTokens.RADIUS_XS)
                      .backgroundColor($r('app.color.surface_card'))
                      .border({ width: 0.5, color: $r('app.color.divider_subtle') })
                  }, (host: string, idx: number) => `pn_${this.info.id}_${idx}_${host}`)
                }
                .width('100%')

                if (this.info.permissions.network.length > this.collapsedHostLimit) {
                  Row({ space: 4 }) {
                    Text(this.showAllHosts
                      ? (this.isZh() ? '收起域名列表' : 'Show Less')
                      : (this.isZh()
                        ? `展开全部 ${this.info.permissions.network.length} 个域名`
                        : `Show all ${this.info.permissions.network.length} hosts`))
                      .fontSize(ThemeTokens.FONT_MICRO)
                      .fontWeight(600)
                      .fontColor($r('app.color.accent_jasmine'))
                    SymbolGlyph(this.showAllHosts
                      ? $r('sys.symbol.chevron_up')
                      : $r('sys.symbol.chevron_down'))
                      .fontSize(10)
                      .fontColor([$r('app.color.accent_jasmine')])
                  }
                  .padding({ left: 9, right: 9, top: 4, bottom: 4 })
                  .borderRadius(ThemeTokens.RADIUS_PILL)
                  .backgroundColor($r('app.color.accent_jasmine_soft'))
                  .onClick(() => {
                    MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
                      this.showAllHosts = !this.showAllHosts;
                    });
                  })
                }
              }

              if (this.info.permissions.process.length > 0) {
                Row({ space: 6 }) {
                  SymbolGlyph(this.processCompatTag(this.info).isEmerald
                    ? $r('sys.symbol.checkmark_circle_fill')
                    : $r('sys.symbol.exclamationmark_triangle'))
                    .fontSize(13)
                    .fontColor([this.processCompatTag(this.info).isEmerald
                      ? ThemeTokens.statusSuccessText(this.store.isDark)
                      : ThemeTokens.statusWarningText(this.store.isDark)])
                  Text(this.processDrawerNote(this.info))
                    .fontSize(ThemeTokens.FONT_MICRO)
                    .fontColor(this.processCompatTag(this.info).isEmerald
                      ? ThemeTokens.statusSuccessText(this.store.isDark)
                      : ThemeTokens.statusWarningText(this.store.isDark))
                    .layoutWeight(1)
                }
                .width('100%')
                .padding({ left: 9, right: 9, top: 7, bottom: 7 })
                .borderRadius(ThemeTokens.RADIUS_SM)
                .backgroundColor(this.processCompatTag(this.info).isEmerald
                  ? ThemeTokens.statusSuccessBg(this.store.isDark)
                  : ThemeTokens.statusWarningBg(this.store.isDark))
                .border({
                  width: 0.6,
                  color: this.processCompatTag(this.info).isEmerald
                    ? ThemeTokens.statusSuccessBorder(this.store.isDark)
                    : ThemeTokens.statusWarningBorder(this.store.isDark)
                })
              }
            }
            .width('100%')
          }

          if (this.info.settings.length > 0 &&
            (this.info.permissions.network.length > 0 || this.info.permissions.process.length > 0)) {
            Divider().color($r('app.color.divider_subtle'))
          }

          // Typed Inline Settings
          if (this.info.settings.length > 0) {
            Column({ space: 10 }) {
              ForEach(this.info.settings, (def: PluginSettingDef, idx: number) => {
                Column({ space: 5 }) {
                  if (def.type === 'boolean') {
                    Row({ space: 10 }) {
                      Column({ space: 2 }) {
                        Row({ space: 6 }) {
                          Text(def.label)
                            .fontSize(ThemeTokens.FONT_BODY)
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.text_primary'))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .flexShrink(1)
                          if (this.isValidHelpLink(def.link)) {
                            this.SettingHelpLinkButton(def.link!)
                          }
                        }
                        .width('100%')
                        .alignItems(VerticalAlign.Center)
                        if (def.help && def.help.length > 0) {
                          Text(def.help)
                            .fontSize(ThemeTokens.FONT_MICRO)
                            .fontColor($r('app.color.text_tertiary'))
                        }
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)

                      Toggle({ type: ToggleType.Switch, isOn: this.draftValue(def.key) === 'true' })
                        .selectedColor($r('app.color.accent_jasmine'))
                        .onChange((on: boolean) => {
                          const strVal = on ? 'true' : 'false';
                          this.updateDraft(def.key, strVal);
                          this.store.setPluginSetting(this.info.id, def.key, strVal);
                        })
                    }
                    .width('100%')
                  } else if (def.type === 'select') {
                    Row({ space: 10 }) {
                      Column({ space: 2 }) {
                        Row({ space: 6 }) {
                          Text(def.label)
                            .fontSize(ThemeTokens.FONT_BODY)
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.text_primary'))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .flexShrink(1)
                          if (this.isValidHelpLink(def.link)) {
                            this.SettingHelpLinkButton(def.link!)
                          }
                        }
                        .width('100%')
                        .alignItems(VerticalAlign.Center)
                        if (def.help && def.help.length > 0) {
                          Text(def.help)
                            .fontSize(ThemeTokens.FONT_MICRO)
                            .fontColor($r('app.color.text_tertiary'))
                        }
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)

                      Select(this.selectOptionsFor(def))
                        .selected(this.selectedIndexFor(def))
                        .value(this.selectedLabelFor(def))
                        .font({ size: ThemeTokens.FONT_CAPTION })
                        .fontColor($r('app.color.text_primary'))
                        .selectedOptionFontColor($r('app.color.accent_jasmine'))
                        .onSelect((selIdx: number) => {
                          const opts = def.options ?? [];
                          if (selIdx >= 0 && selIdx < opts.length) {
                            const val = opts[selIdx].value;
                            this.updateDraft(def.key, val);
                            this.store.setPluginSetting(this.info.id, def.key, val);
                          }
                        })
                    }
                    .width('100%')
                  } else {
                    // text or password with explicit Save / Discard
                    Row({ space: 6 }) {
                      Text(def.label)
                        .fontSize(ThemeTokens.FONT_CAPTION)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_primary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .flexShrink(1)
                      if (this.isValidHelpLink(def.link)) {
                        this.SettingHelpLinkButton(def.link!)
                      }
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)

                    Row({ space: 6 }) {
                      TextInput({ text: this.draftValue(def.key), placeholder: def.label })
                        .layoutWeight(1)
                        .height(38)
                        .fontSize(ThemeTokens.FONT_BODY)
                        .fontColor($r('app.color.text_primary'))
                        .placeholderColor($r('app.color.text_tertiary'))
                        .caretColor($r('app.color.accent_jasmine'))
                        .backgroundColor($r('app.color.surface_card'))
                        .borderRadius(10)
                        .border({ width: 0.6, color: $r('app.color.divider_subtle') })
                        .type(def.type === 'password' && this.revealedPasswords[def.key] !== true
                          ? InputType.Password
                          : InputType.Normal)
                        .showPasswordIcon(false)
                        .onChange((val: string) => {
                          this.updateDraft(def.key, val);
                        })

                      if (def.type === 'password') {
                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph(this.revealedPasswords[def.key] === true
                            ? $r('sys.symbol.eye_slash')
                            : $r('sys.symbol.eye'))
                            .fontSize(15)
                            .fontColor([$r('app.color.text_secondary')])
                        }
                        .width(34)
                        .height(34)
                        .backgroundColor($r('app.color.surface_card'))
                        .border({ width: 0.5, color: $r('app.color.divider_subtle') })
                        .onClick(() => this.toggleReveal(def.key))
                      }
                    }
                    .width('100%')

                    if (def.help && def.help.length > 0) {
                      Text(def.help)
                        .fontSize(ThemeTokens.FONT_MICRO)
                        .fontColor($r('app.color.text_tertiary'))
                        .width('100%')
                    }
                  }
                }
                .width('100%')
              }, (def: PluginSettingDef, idx: number) => `pset_${this.info.id}_${idx}_${def.key}`)

              if (this.dirtyKeys.length > 0) {
                Row({ space: 8 }) {
                  Button({ type: ButtonType.Capsule }) {
                    Text(I18n.t('plugins.discardChanges'))
                      .fontSize(ThemeTokens.FONT_CAPTION)
                      .fontColor($r('app.color.text_primary'))
                      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  }
                  .height(30)
                  .backgroundColor($r('app.color.surface_card'))
                  .border({ width: 0.5, color: $r('app.color.divider_subtle') })
                  .enabled(!this.saving)
                  .onClick(() => this.loadDrafts())

                  Button({ type: ButtonType.Capsule }) {
                    Text(this.saving ? I18n.t('common.loading') : I18n.t('plugins.saveChanges'))
                      .fontSize(ThemeTokens.FONT_CAPTION)
                      .fontWeight(600)
                      .fontColor('#FFFFFF')
                      .padding({ left: 14, right: 14, top: 6, bottom: 6 })
                  }
                  .height(30)
                  .backgroundColor($r('app.color.accent_jasmine'))
                  .enabled(!this.saving)
                  .onClick(() => this.saveDirtySettings())
                }
                .width('100%')
                .justifyContent(FlexAlign.End)
                .padding({ top: 2 })
              }
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding(12)
        .borderRadius(14)
        .backgroundColor($r('app.color.surface_page'))
        .border({ width: 0.5, color: $r('app.color.divider_subtle') })
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 13, bottom: 13 })
  }
}

/**
 * Native HarmonyOS NEXT Extension Hub for MyGo Music Plugins:
 * Unified Liquid-Glass header & segmented control, inset-grouped installed plugins with
 * 1-tap auth & compatibility badges, collapsible diagnostics, and App-Store-grade Community Store.
 */
@ComponentV2
export struct PluginsTab {
  @Param isWide: boolean = false;
  @Param bottomInset: number = 140;

  @Local segment: 'installed' | 'community' = 'installed';
  @Local repoInput: string = '';
  @Local showRepoBar: boolean = false;
  @Local showLogs: boolean = false;
  @Local checkingUpdates: boolean = false;
  @Local installingRepo: string = '';
  @Local removeTarget: SourceInfo | null = null;
  @Local removing: boolean = false;
  @Local signOutTarget: SourceInfo | null = null;

  // Community state
  @Local communityQuery: string = '';
  @Local communityItems: CommunityPlugin[] = [];
  @Local communityPage: number = 1;
  @Local communityMore: boolean = false;
  @Local communityLoading: boolean = false;
  @Local communityError: string = '';
  @Local communityLoadedOnce: boolean = false;

  private searchTimer: number = -1;
  private communitySerial: number = 0;
  private store: AppStore = AppStore.instance();

  aboutToDisappear(): void {
    if (this.searchTimer !== -1) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
  }

  private isZh(): boolean {
    return this.store.language === 'zh-CN';
  }

  private confirmRemovePlugin(): void {
    const target = this.removeTarget;
    if (!target || this.removing) {
      return;
    }
    this.removing = true;
    this.store.removePlugin(target.id).then(() => {
      this.removing = false;
      this.removeTarget = null;
    }).catch(() => {
      this.removing = false;
      this.removeTarget = null;
    });
  }

  private triggerCheckUpdates(): void {
    if (this.checkingUpdates) {
      return;
    }
    this.checkingUpdates = true;
    this.store.checkPluginUpdates().then(() => {
      this.checkingUpdates = false;
      this.store.showToast(this.isZh() ? '已检查插件更新' : 'Plugin updates checked');
    }).catch(() => {
      this.checkingUpdates = false;
    });
  }

  private triggerInstallRepo(repo: string): void {
    const trimmed = repo.trim();
    if (trimmed.length === 0) {
      return;
    }
    this.installingRepo = trimmed;
    this.store.startInstallRepo(trimmed).then(() => {
      if (this.installingRepo === trimmed) {
        this.installingRepo = '';
      }
    }).catch(() => {
      if (this.installingRepo === trimmed) {
        this.installingRepo = '';
      }
    });
  }

  private isRepoInstalling(repo: string): boolean {
    return this.installingRepo.length > 0 &&
      this.installingRepo.toLowerCase() === repo.toLowerCase();
  }

  private loadCommunity(reset: boolean): void {
    if (!reset && this.communityLoading) {
      return;
    }
    const targetPage = reset ? 1 : this.communityPage + 1;
    const mySerial = ++this.communitySerial;
    this.communityLoading = true;
    if (reset) {
      this.communityError = '';
    }

    this.store.searchCommunityPlugins(this.communityQuery.trim(), targetPage).then((res) => {
      if (mySerial !== this.communitySerial) {
        return;
      }
      if (reset) {
        this.communityItems = res.items;
      } else {
        this.communityItems = this.communityItems.concat(res.items);
      }
      this.communityPage = targetPage;
      this.communityMore = res.more;
      this.communityLoadedOnce = true;
      this.communityLoading = false;
    }).catch((err: Error) => {
      if (mySerial !== this.communitySerial) {
        return;
      }
      if (reset) {
        this.communityError = err.message;
      } else {
        this.store.showToast(err.message);
      }
      this.communityLoading = false;
    });
  }

  private isRepoInstalled(repo: string): boolean {
    const lower = repo.toLowerCase();
    for (let i = 0; i < this.store.sources.length; i++) {
      if (this.store.sources[i].repo.toLowerCase() === lower) {
        return true;
      }
    }
    return false;
  }

  private isDesktopOnlyAddon(item: CommunityPlugin): boolean {
    const haystack = `${item.repo} ${item.name} ${item.shortName} ${item.description}`.toLowerCase();
    const desktopKeywords: string[] = [
      'taskbar-lyrics',
      'discord-presence',
      'discord-mygo',
      'status-bar',
      'wasapi',
      'identify-songs'
    ];
    for (let i = 0; i < desktopKeywords.length; i++) {
      if (haystack.indexOf(desktopKeywords[i]) >= 0) {
        return true;
      }
    }
    return false;
  }

  private formatLogTime(epochMs: number): string {
    const d = new Date(epochMs);
    const hh = d.getHours() < 10 ? `0${d.getHours()}` : `${d.getHours()}`;
    const mm = d.getMinutes() < 10 ? `0${d.getMinutes()}` : `${d.getMinutes()}`;
    const ss = d.getSeconds() < 10 ? `0${d.getSeconds()}` : `${d.getSeconds()}`;
    return `${hh}:${mm}:${ss}`;
  }

  private hasActiveModal(): boolean {
    return this.removeTarget !== null || this.signOutTarget !== null;
  }

  private dismissActiveModal(): void {
    this.removeTarget = null;
    this.signOutTarget = null;
  }

  @Builder
  AddPluginMenuBuilder() {
    Menu() {
      MenuItem({ content: this.isZh() ? '从 GitHub 仓库安装' : 'Install from GitHub Repo' })
        .onClick(() => {
          MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
            this.segment = 'installed';
            this.showRepoBar = true;
          });
        })
      MenuItem({ content: this.isZh() ? '导入本地 ZIP 插件' : 'Import Local ZIP Plugin' })
        .onClick(() => {
          this.store.startInstallLocalZip();
        })
      MenuItem({ content: this.isZh() ? '检查插件更新' : 'Check Plugin Updates' })
        .onClick(() => {
          this.triggerCheckUpdates();
        })
    }
  }

  @Builder
  ActiveModalOverlay() {
    if (this.removeTarget !== null) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            if (!this.removing) {
              this.removeTarget = null;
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

            Text(`${I18n.t('plugins.remove')} · ${this.removeTarget!.name}`)
              .fontSize(ThemeTokens.FONT_SECTION)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(I18n.t('plugins.removeConfirm'))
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
            .enabled(!this.removing)
            .onClick(() => {
              this.removeTarget = null;
            })

            Button({ type: ButtonType.Capsule }) {
              Row({ space: 6 }) {
                if (this.removing) {
                  LoadingProgress()
                    .width(15)
                    .height(15)
                    .color('#FFFFFF')
                }
                Text(I18n.t('plugins.remove'))
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontColor('#FFFFFF')
                  .fontWeight(600)
              }
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor($r('app.color.accent_rose'))
            .enabled(!this.removing)
            .onClick(() => {
              this.confirmRemovePlugin();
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
    } else if (this.signOutTarget !== null) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(ThemeTokens.modalBackdropColor(this.store.isDark))
          .onClick(() => {
            this.signOutTarget = null;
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

            Text(`${I18n.t('account.signOut')} · ${this.signOutTarget!.name}`)
              .fontSize(ThemeTokens.FONT_SECTION)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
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
              this.signOutTarget = null;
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
              const targetId = this.signOutTarget!.id;
              this.signOutTarget = null;
              this.store.signOutPlugin(targetId);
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

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Scroll() {
        Column({ space: 14 }) {
          // 1. Compact Unified Header
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(I18n.t('tab.plugins'))
                .fontSize(ThemeTokens.FONT_HERO)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
              Text(this.isZh() ? '音源插件' : 'Music Sources')
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_tertiary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            // Liquid Glass '+' Add Plugin Menu Button
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(16)
                .fontColor([$r('app.color.text_primary')])
            }
            .width(38)
            .height(38)
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
            .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .shadow({
              radius: 14,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 4
            })
            .bindMenu(this.AddPluginMenuBuilder)

            // Liquid Glass Refresh Button
            Button({ type: ButtonType.Circle }) {
              if (this.checkingUpdates || (this.segment === 'community' && this.communityLoading)) {
                LoadingProgress()
                  .width(18)
                  .height(18)
                  .color($r('app.color.accent_jasmine'))
              } else {
                SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                  .fontSize(16)
                  .fontColor([$r('app.color.text_primary')])
              }
            }
            .width(38)
            .height(38)
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
            .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .shadow({
              radius: 14,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 4
            })
            .onClick(() => {
              if (this.segment === 'installed') {
                this.triggerCheckUpdates();
              } else {
                this.loadCommunity(true);
              }
            })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          // 2. Full-Width Liquid Glass Segmented Control (42vp capsule)
          Row({ space: 4 }) {
            Text(`${I18n.t('plugins.installed')} · ${this.store.sources.length}`)
              .fontSize(ThemeTokens.FONT_BODY)
              .fontWeight(this.segment === 'installed' ? 600 : FontWeight.Medium)
              .fontColor(this.segment === 'installed' ? '#FFFFFF' : $r('app.color.text_secondary'))
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(34)
              .borderRadius(ThemeTokens.RADIUS_PILL)
              .backgroundColor(this.segment === 'installed' ? $r('app.color.accent_jasmine') : Color.Transparent)
              .shadow(this.segment === 'installed'
                ? { radius: 10, color: ThemeTokens.accentShadowColor(this.store.isDark), offsetX: 0, offsetY: 3 }
                : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
              .animation({
                duration: this.store.settings.reduceMotion ? 100 : MotionTokens.DURATION_FAST,
                curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
              })
              .onClick(() => {
                MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
                  this.segment = 'installed';
                });
              })

            Text(this.isZh() ? '社区商店' : 'Community Store')
              .fontSize(ThemeTokens.FONT_BODY)
              .fontWeight(this.segment === 'community' ? 600 : FontWeight.Medium)
              .fontColor(this.segment === 'community' ? '#FFFFFF' : $r('app.color.text_secondary'))
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(34)
              .borderRadius(ThemeTokens.RADIUS_PILL)
              .backgroundColor(this.segment === 'community' ? $r('app.color.accent_jasmine') : Color.Transparent)
              .shadow(this.segment === 'community'
                ? { radius: 10, color: ThemeTokens.accentShadowColor(this.store.isDark), offsetX: 0, offsetY: 3 }
                : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
              .animation({
                duration: this.store.settings.reduceMotion ? 100 : MotionTokens.DURATION_FAST,
                curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
              })
              .onClick(() => {
                MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
                  this.segment = 'community';
                });
                if (!this.communityLoadedOnce) {
                  this.loadCommunity(true);
                }
              })
          }
          .width('100%')
          .height(42)
          .padding(4)
          .borderRadius(ThemeTokens.RADIUS_PILL)
          .backgroundColor(Color.Transparent)
          .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
          .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
          .shadow({
            radius: 16,
            color: ThemeTokens.glassShadowColor(this.store.isDark),
            offsetX: 0,
            offsetY: 4
          })

          // Inline Liquid-Glass GitHub URL Install Bar (toggled from '+' menu)
          if (this.showRepoBar) {
            Row({ space: 8 }) {
              TextInput({ text: this.repoInput, placeholder: I18n.t('plugins.repoPlaceholder') })
                .layoutWeight(1)
                .height(38)
                .fontSize(ThemeTokens.FONT_BODY)
                .fontColor($r('app.color.text_primary'))
                .placeholderColor($r('app.color.text_tertiary'))
                .caretColor($r('app.color.accent_jasmine'))
                .backgroundColor(Color.Transparent)
                .padding({ left: 10, right: 6 })
                .enterKeyType(EnterKeyType.Done)
                .onChange((v: string) => {
                  this.repoInput = v;
                })
                .onSubmit(() => {
                  if (this.repoInput.trim().length > 0) {
                    this.triggerInstallRepo(this.repoInput);
                  }
                })

              Button({ type: ButtonType.Capsule }) {
                Row({ space: 5 }) {
                  if (this.isRepoInstalling(this.repoInput.trim())) {
                    LoadingProgress()
                      .width(13)
                      .height(13)
                      .color('#FFFFFF')
                  }
                  Text(this.isRepoInstalling(this.repoInput.trim())
                    ? I18n.t('plugins.installing')
                    : I18n.t('plugins.install'))
                    .fontSize(ThemeTokens.FONT_CAPTION)
                    .fontWeight(600)
                    .fontColor('#FFFFFF')
                }
                .padding({ left: 13, right: 13, top: 6, bottom: 6 })
              }
              .height(32)
              .backgroundColor($r('app.color.accent_jasmine'))
              .enabled(this.repoInput.trim().length > 0 && !this.isRepoInstalling(this.repoInput.trim()))
              .onClick(() => {
                this.triggerInstallRepo(this.repoInput);
              })

              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(12)
                  .fontColor([$r('app.color.text_secondary')])
              }
              .width(28)
              .height(28)
              .backgroundColor($r('app.color.surface_elevated'))
              .onClick(() => {
                MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
                  this.showRepoBar = false;
                });
              })
            }
            .width('100%')
            .padding({ left: 8, right: 8, top: 6, bottom: 6 })
            .borderRadius(18)
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassSurface(this.store.isDark))
            .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .shadow({
              radius: 14,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 4
            })
          }

          if (this.segment === 'installed') {
            // 3. Installed Plugins — Unified Inset-Grouped Card
            Column() {
              ForEach(this.store.sources, (src: SourceInfo, idx: number) => {
                Column() {
                  if (idx > 0) {
                    Divider()
                      .color($r('app.color.divider_subtle'))
                      .margin({ left: 68, right: 14 })
                  }
                  InstalledPluginRow({
                    info: src,
                    onRequestRemove: (target: SourceInfo) => {
                      this.signOutTarget = null;
                      this.removeTarget = target;
                    },
                    onRequestSignOut: (target: SourceInfo) => {
                      this.removeTarget = null;
                      this.signOutTarget = target;
                    }
                  })
                }
                .width('100%')
              }, (src: SourceInfo) => `inst_${src.id}_${src.version}_${src.enabled}_${src.updateVersion}`)
            }
            .width('100%')
            .borderRadius(ThemeTokens.RADIUS_LG)
            .clip(true)
            .backgroundColor($r('app.color.surface_card'))
            .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
            .shadow({
              radius: 16,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 5
            })

            // Compact Collapsible Diagnostic Logs Inset Row
            Column({ space: 8 }) {
              Row({ space: 10 }) {
                Stack({ alignContent: Alignment.Center }) {
                  SymbolGlyph($r('sys.symbol.info_circle'))
                    .fontSize(15)
                    .fontColor([$r('app.color.text_primary')])
                    .opacity(0.84)
                }
                .width(32)
                .height(32)
                .borderRadius(ThemeTokens.RADIUS_SM)
                .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
                .border({ width: 0.6, color: ThemeTokens.rimBorderColor(this.store.isDark) })

                Text(this.isZh()
                  ? `诊断日志 (${this.store.pluginLogs.length})`
                  : `Diagnostic Logs (${this.store.pluginLogs.length})`)
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontWeight(600)
                  .fontColor($r('app.color.text_primary'))
                  .layoutWeight(1)
                SymbolGlyph(this.showLogs ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
                  .fontSize(13)
                  .fontColor([$r('app.color.text_tertiary')])
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                MotionTokens.animateSnappy(this.store.settings.reduceMotion, () => {
                  this.showLogs = !this.showLogs;
                });
              })

              if (this.showLogs) {
                if (this.store.pluginLogs.length === 0) {
                  Text(this.isZh() ? '暂无诊断日志' : 'No diagnostic logs yet.')
                    .fontSize(ThemeTokens.FONT_CAPTION)
                    .fontColor($r('app.color.text_tertiary'))
                    .width('100%')
                    .padding({ top: 4 })
                } else {
                  Column({ space: 4 }) {
                    ForEach(this.store.pluginLogs.slice(-30), (entry: PluginLogEntry, idx: number) => {
                      Row({ space: 6 }) {
                        Text(this.formatLogTime(entry.time))
                          .fontSize(ThemeTokens.FONT_NANO)
                          .fontColor($r('app.color.text_tertiary'))
                        Text(`[${entry.pluginId}]`)
                          .fontSize(ThemeTokens.FONT_NANO)
                          .fontWeight(600)
                          .fontColor(entry.level === 'error'
                            ? $r('app.color.accent_rose')
                            : $r('app.color.accent_jasmine'))
                        Text(entry.message)
                          .fontSize(ThemeTokens.FONT_MICRO)
                          .fontColor($r('app.color.text_secondary'))
                          .layoutWeight(1)
                          .maxLines(3)
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Top)
                    }, (entry: PluginLogEntry, idx: number) => `log_${idx}_${entry.time}`)
                  }
                  .width('100%')
                  .padding(10)
                  .borderRadius(ThemeTokens.RADIUS_SM)
                  .backgroundColor($r('app.color.surface_page'))
                }
              }
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 12, bottom: 12 })
            .borderRadius(ThemeTokens.RADIUS_LG)
            .backgroundColor($r('app.color.surface_card'))
            .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
            .shadow({
              radius: 12,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 3
            })
          } else {
            // 4. Community Store Tab — Liquid Glass Search Capsule + App Store Inset Rows
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.magnifyingglass'))
                .fontSize(16)
                .fontColor([this.communityQuery.length > 0
                  ? $r('app.color.accent_jasmine')
                  : $r('app.color.text_tertiary')])
                .margin({ left: 14 })

              TextInput({ text: this.communityQuery, placeholder: I18n.t('plugins.searchCommunity') })
                .layoutWeight(1)
                .height(42)
                .fontSize(ThemeTokens.FONT_BODY)
                .fontColor($r('app.color.text_primary'))
                .placeholderColor($r('app.color.text_tertiary'))
                .caretColor($r('app.color.accent_jasmine'))
                .backgroundColor(Color.Transparent)
                .enterKeyType(EnterKeyType.Search)
                .onChange((val: string) => {
                  this.communityQuery = val;
                  if (this.searchTimer !== -1) {
                    clearTimeout(this.searchTimer);
                  }
                  this.searchTimer = setTimeout(() => {
                    this.loadCommunity(true);
                  }, 320);
                })
                .onSubmit(() => this.loadCommunity(true))

              if (this.communityQuery.length > 0) {
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.xmark'))
                    .fontSize(11)
                    .fontColor([$r('app.color.text_secondary')])
                }
                .width(24)
                .height(24)
                .backgroundColor($r('app.color.surface_elevated'))
                .margin({ right: 10 })
                .onClick(() => {
                  if (this.searchTimer !== -1) {
                    clearTimeout(this.searchTimer);
                    this.searchTimer = -1;
                  }
                  this.communityQuery = '';
                  this.loadCommunity(true);
                })
              }
            }
            .width('100%')
            .height(44)
            .borderRadius(ThemeTokens.RADIUS_PILL)
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
            .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
            .shadow({
              radius: 14,
              color: ThemeTokens.glassShadowColor(this.store.isDark),
              offsetX: 0,
              offsetY: 4
            })

            if (this.communityLoading && this.communityItems.length === 0) {
              Column({ space: 10 }) {
                LoadingProgress()
                  .width(34)
                  .height(34)
                  .color($r('app.color.accent_jasmine'))
                Text(I18n.t('common.loading'))
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontColor($r('app.color.text_secondary'))
              }
              .width('100%')
              .padding({ top: 44, bottom: 24 })
              .alignItems(HorizontalAlign.Center)
            } else if (this.communityError.length > 0 && this.communityItems.length === 0) {
              Column({ space: 12 }) {
                Stack({ alignContent: Alignment.Center }) {
                  SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
                    .fontSize(24)
                    .fontColor([$r('app.color.accent_rose')])
                }
                .width(48)
                .height(48)
                .borderRadius(ThemeTokens.RADIUS_MD)
                .backgroundColor(ThemeTokens.statusDangerBg(this.store.isDark))
                .border({ width: 0.7, color: ThemeTokens.statusDangerBorder(this.store.isDark) })

                Text(this.communityError)
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontColor($r('app.color.text_secondary'))
                  .textAlign(TextAlign.Center)
                  .lineHeight(21)

                Button({ type: ButtonType.Capsule }) {
                  Text(I18n.t('common.retry'))
                    .fontSize(ThemeTokens.FONT_BODY)
                    .fontWeight(600)
                    .fontColor('#FFFFFF')
                    .padding({ left: 20, right: 20, top: 8, bottom: 8 })
                }
                .backgroundColor($r('app.color.accent_jasmine'))
                .shadow({
                  radius: 12,
                  color: ThemeTokens.accentShadowColor(this.store.isDark),
                  offsetX: 0,
                  offsetY: 4
                })
                .onClick(() => this.loadCommunity(true))
              }
              .width('100%')
              .padding(26)
              .borderRadius(ThemeTokens.RADIUS_LG)
              .backgroundColor($r('app.color.surface_card'))
              .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
              .shadow({
                radius: 16,
                color: ThemeTokens.glassShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 5
              })
              .alignItems(HorizontalAlign.Center)
            } else if (this.communityItems.length === 0) {
              Column({ space: 10 }) {
                Stack({ alignContent: Alignment.Center }) {
                  SymbolGlyph($r('sys.symbol.magnifyingglass'))
                    .fontSize(22)
                    .fontColor([$r('app.color.text_tertiary')])
                }
                .width(48)
                .height(48)
                .borderRadius(ThemeTokens.RADIUS_MD)
                .backgroundColor(ThemeTokens.surfaceControlBg(this.store.isDark))
                .border({ width: 0.6, color: ThemeTokens.rimBorderColor(this.store.isDark) })

                Text(I18n.t('search.empty'))
                  .fontSize(ThemeTokens.FONT_BODY)
                  .fontColor($r('app.color.text_secondary'))
              }
              .width('100%')
              .padding({ left: 24, right: 24, top: 36, bottom: 36 })
              .borderRadius(ThemeTokens.RADIUS_LG)
              .backgroundColor($r('app.color.surface_card'))
              .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
              .alignItems(HorizontalAlign.Center)
            } else {
              // App-Store-Grade Inset-Grouped Community Rows
              Column() {
                ForEach(this.communityItems, (item: CommunityPlugin, idx: number) => {
                  Column() {
                    if (idx > 0) {
                      Divider()
                        .color($r('app.color.divider_subtle'))
                        .margin({ left: 74, right: 14 })
                    }

                    Row({ space: 12 }) {
                      CoverArt({
                        url: item.avatarUrl,
                        artSize: 48,
                        radius: ThemeTokens.RADIUS_SM,
                        fallbackSeed: item.repo,
                        fallbackIcon: $r('sys.symbol.square_grid_2x2')
                      })

                      Column({ space: 3 }) {
                        Row({ space: 6 }) {
                          Text(item.shortName || item.name)
                            .fontSize(ThemeTokens.FONT_SUBTITLE)
                            .fontWeight(FontWeight.Bold)
                            .fontColor($r('app.color.text_primary'))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .flexShrink(1)

                          Row({ space: 3 }) {
                            SymbolGlyph($r('sys.symbol.star_fill'))
                              .fontSize(10)
                              .fontColor([ThemeTokens.GOLD_SOFT])
                            Text(`${item.stars}`)
                              .fontSize(ThemeTokens.FONT_NANO)
                              .fontWeight(600)
                              .fontColor(ThemeTokens.statusWarningText(this.store.isDark))
                          }
                          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                          .borderRadius(ThemeTokens.RADIUS_PILL)
                          .backgroundColor(ThemeTokens.statusWarningBg(this.store.isDark))

                          if (this.isDesktopOnlyAddon(item)) {
                            Text(this.isZh() ? '仅桌面端' : 'Desktop Only')
                              .fontSize(ThemeTokens.FONT_NANO)
                              .fontWeight(600)
                              .fontColor($r('app.color.text_tertiary'))
                              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                              .borderRadius(ThemeTokens.RADIUS_PILL)
                              .backgroundColor($r('app.color.surface_elevated'))
                              .border({ width: 0.5, color: $r('app.color.divider_subtle') })
                          }
                        }
                        .width('100%')
                        .alignItems(VerticalAlign.Center)

                        if (item.description && item.description.length > 0) {
                          Text(item.description)
                            .fontSize(ThemeTokens.FONT_CAPTION)
                            .fontColor($r('app.color.text_secondary'))
                            .lineHeight(17)
                            .maxLines(2)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .width('100%')
                        }

                        Text(item.updatedAt && item.updatedAt.length >= 10
                          ? `${item.repo} · ${item.updatedAt.substring(0, 10)}`
                          : item.repo)
                          .fontSize(ThemeTokens.FONT_MICRO)
                          .fontColor($r('app.color.text_tertiary'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width('100%')
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)

                      if (this.isRepoInstalled(item.repo)) {
                        Row({ space: 4 }) {
                          SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                            .fontSize(13)
                            .fontColor([$r('app.color.accent_jasmine')])
                          Text(I18n.t('plugins.installed'))
                            .fontSize(ThemeTokens.FONT_CAPTION)
                            .fontWeight(600)
                            .fontColor($r('app.color.accent_jasmine'))
                        }
                        .height(30)
                        .padding({ left: 9, right: 10 })
                        .borderRadius(ThemeTokens.RADIUS_PILL)
                        .backgroundColor($r('app.color.accent_jasmine_soft'))
                      } else if (this.isRepoInstalling(item.repo)) {
                        Stack({ alignContent: Alignment.Center }) {
                          LoadingProgress()
                            .width(18)
                            .height(18)
                            .color($r('app.color.accent_jasmine'))
                        }
                        .width(58)
                        .height(30)
                        .borderRadius(ThemeTokens.RADIUS_PILL)
                        .backgroundColor($r('app.color.accent_jasmine_soft'))
                      } else {
                        Button({ type: ButtonType.Capsule }) {
                          Text(this.isZh() ? '获取' : 'Get')
                            .fontSize(ThemeTokens.FONT_CAPTION)
                            .fontWeight(600)
                            .fontColor('#FFFFFF')
                            .padding({ left: 15, right: 15, top: 5, bottom: 5 })
                        }
                        .height(30)
                        .constraintSize({ minWidth: 58 })
                        .backgroundColor($r('app.color.accent_jasmine'))
                        .shadow({
                          radius: 8,
                          color: ThemeTokens.accentShadowColor(this.store.isDark),
                          offsetX: 0,
                          offsetY: 2
                        })
                        .onClick(() => {
                          this.triggerInstallRepo(item.repo);
                        })
                      }
                    }
                    .width('100%')
                    .padding({ left: 14, right: 14, top: 13, bottom: 13 })
                    .alignItems(VerticalAlign.Center)
                  }
                  .width('100%')
                }, (item: CommunityPlugin, idx: number) => `comm_${idx}_${item.repo}`)
              }
              .width('100%')
              .borderRadius(ThemeTokens.RADIUS_LG)
              .clip(true)
              .backgroundColor($r('app.color.surface_card'))
              .border({ width: 0.8, color: ThemeTokens.rimBorderColor(this.store.isDark) })
              .shadow({
                radius: 16,
                color: ThemeTokens.glassShadowColor(this.store.isDark),
                offsetX: 0,
                offsetY: 5
              })

              if (this.communityMore) {
                Row({ space: 8 }) {
                  if (this.communityLoading) {
                    LoadingProgress()
                      .width(24)
                      .height(24)
                      .color($r('app.color.accent_jasmine'))
                    Text(I18n.t('common.loading'))
                      .fontSize(ThemeTokens.FONT_CAPTION)
                      .fontColor($r('app.color.text_secondary'))
                  } else {
                    Button({ type: ButtonType.Capsule }) {
                      Text(I18n.t('search.loadMore'))
                        .fontSize(ThemeTokens.FONT_BODY)
                        .fontWeight(600)
                        .fontColor($r('app.color.text_primary'))
                        .padding({ left: 22, right: 22, top: 9, bottom: 9 })
                    }
                    .backgroundColor(Color.Transparent)
                    .backgroundEffect(ThemeTokens.glassPill(this.store.isDark))
                    .border({ width: 0.9, color: ThemeTokens.glassBorderColor(this.store.isDark) })
                    .shadow({
                      radius: 12,
                      color: ThemeTokens.glassShadowColor(this.store.isDark),
                      offsetX: 0,
                      offsetY: 4
                    })
                    .onClick(() => this.loadCommunity(false))
                  }
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .padding({ top: 8, bottom: 8 })
              }
            }
          }
        }
        .width('100%')
        .padding({
          left: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
          right: this.isWide ? ThemeTokens.PAGE_PADDING_H_WIDE : ThemeTokens.PAGE_PADDING_H,
          top: ThemeTokens.PAGE_PADDING_TOP,
          bottom: this.bottomInset
        })
      }
      .width('100%')
      .height('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .onScrollEdge((edge: Edge) => {
        if (edge === Edge.Bottom && this.segment === 'community' && this.communityMore && !this.communityLoading) {
          this.loadCommunity(false);
        }
      })
    }
    .width('100%')
    .height('100%')
    .bindContentCover(this.hasActiveModal(), this.ActiveModalOverlay(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent,
      onWillDismiss: (action: DismissContentCoverAction) => {
        if (!this.removing) {
          this.dismissActiveModal();
          action.dismiss();
        }
      },
      onDisappear: () => {
        if (!this.removing) {
          this.dismissActiveModal();
        }
      }
    })
  }
}
