/**
 * Top-level coordinator for MyGo-compatible plugins in Molly Music (HarmonyOS NEXT).
 * Manages first-run demo extraction, plugin discovery/lifecycle, image header lookup,
 * community search, staged install/update/removal, and update checks.
 * Strict ArkTS compliant.
 */

import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  PendingPluginInstall,
  PluginOrigin
} from '../model/MusicModels';
import { CommunitySearchPage, PluginHostCallbacks } from '../store/AppStoreContract';
import {
  cleanupStagingDir,
  ensureDirectory,
  fetchLatestRelease,
  finalizeInstallBackup,
  parseGitHubRepo,
  prepareFromRepo,
  prepareFromZip,
  readPluginOrigin,
  removeDirectoryRecursive,
  rollbackInstallBackup,
  searchCommunityPlugins,
  StagedSwapResult,
  swapStagingWithBackup
} from './PluginInstaller';
import { analyzeProcessCompatibility, isVersionNewer, loadLocales, parseManifest } from './PluginManifest';
import { PluginSource } from './PluginSource';
import { patternCoveredByNetwork } from './RequestHeadersEngine';

const LOG_DOMAIN = 0x0001;
const LOG_TAG = 'PluginManager';

const DEMO_PLUGIN_FILES: string[] = [
  'plugin.json',
  'index.js',
  'tone.mp3',
  'locales/zh-CN.json'
];

export class PluginManager {
  private readonly context: common.UIAbilityContext;
  private readonly callbacks: PluginHostCallbacks;
  private readonly pluginsDir: string;
  private readonly pluginDataDir: string;

  private plugins: Map<string, PluginSource> = new Map<string, PluginSource>();
  private disabledIds: Set<string> = new Set<string>();
  private currentLanguage: 'zh-CN' | 'en' = 'zh-CN';

  constructor(context: common.UIAbilityContext, callbacks: PluginHostCallbacks) {
    this.context = context;
    this.callbacks = callbacks;
    this.pluginsDir = `${context.filesDir}/plugins`;
    this.pluginDataDir = `${context.filesDir}/plugin-data`;
    this.currentLanguage = callbacks.getLanguage();
  }

  async init(): Promise<void> {
    ensureDirectory(this.pluginsDir);
    ensureDirectory(this.pluginDataDir);
    this.cleanupTempDirs();
    await this.extractDemoPluginIfMissing();
    this.loadAllPlugins();
  }

  getPlugins(): PluginSource[] {
    const list: PluginSource[] = [];
    this.plugins.forEach((src: PluginSource) => {
      list.push(src);
    });
    list.sort((a: PluginSource, b: PluginSource) => {
      if (a.id === 'demo' && b.id !== 'demo') {
        return 1;
      }
      if (b.id === 'demo' && a.id !== 'demo') {
        return -1;
      }
      return a.id < b.id ? -1 : a.id > b.id ? 1 : 0;
    });
    return list;
  }

  getPlugin(id: string): PluginSource | undefined {
    return this.plugins.get(id);
  }

  setDisabledIds(ids: string[]): void {
    this.disabledIds = new Set<string>(ids);
    this.plugins.forEach((src: PluginSource) => {
      const supported = analyzeProcessCompatibility(src.manifest.permissions.process).supported;
      src.setEnabled(supported && !this.disabledIds.has(src.id));
    });
  }

  setLanguage(lang: 'zh-CN' | 'en'): void {
    this.currentLanguage = lang;
    this.plugins.forEach((src: PluginSource) => {
      src.setLanguage(lang);
    });
  }

  headersForImage(url: string, sourceId?: string): Record<string, string> | null {
    if (!url || url.length === 0) {
      return null;
    }
    if (sourceId !== undefined) {
      const trimmedId = sourceId.trim();
      if (trimmedId.length === 0) {
        return null;
      }
      const exact = this.plugins.get(trimmedId);
      if (exact === undefined || !exact.isEnabled()) {
        return null;
      }
      return exact.headersFor(url, 'image');
    }
    const list = this.getPlugins();
    for (let i = 0; i < list.length; i++) {
      const src = list[i];
      if (!src.isEnabled()) {
        continue;
      }
      const headers = src.headersFor(url, 'image');
      if (headers !== null) {
        return headers;
      }
    }
    return null;
  }

  searchCommunity(query: string, page: number, forceRefresh: boolean = false): Promise<CommunitySearchPage> {
    return searchCommunityPlugins(query, page, forceRefresh);
  }

  async prepareInstallFromRepo(repoInput: string): Promise<PendingPluginInstall> {
    const normalizedRepo = parseGitHubRepo(repoInput);
    const existingByRepo = this.findPluginByRepo(normalizedRepo);
    const pending = await prepareFromRepo(normalizedRepo, this.pluginsDir, existingByRepo, this.currentLanguage);
    return this.reconcileExistingPermissionDiff(pending);
  }

  async prepareInstallFromZip(zipPath: string): Promise<PendingPluginInstall> {
    const pending = await prepareFromZip(zipPath, this.pluginsDir, undefined, this.currentLanguage);
    return this.reconcileExistingPermissionDiff(pending);
  }

  async confirmInstall(pending: PendingPluginInstall): Promise<PluginSource> {
    const pluginId = pending.manifest.id;
    const existing = this.plugins.get(pluginId);
    const hadExisting = existing !== undefined;
    if (existing !== undefined) {
      try {
        existing.close();
      } catch (_) {
        // ignore close failure
      }
      this.plugins.delete(pluginId);
    }

    const restorePreviousInMemory = (): void => {
      if (!hadExisting) {
        return;
      }
      try {
        const restored = this.loadPluginFromDir(`${this.pluginsDir}/${pluginId}`);
        if (restored !== null) {
          this.plugins.set(restored.id, restored);
        }
      } catch (_) {
        // Ignore restore failure
      }
    };

    let swap: StagedSwapResult;
    try {
      swap = swapStagingWithBackup(pending, this.pluginsDir);
    } catch (e) {
      restorePreviousInMemory();
      throw e instanceof Error ? e : new Error(String(e));
    }

    let loaded: PluginSource | null = null;
    try {
      loaded = this.loadPluginFromDir(swap.installedDir);
      if (loaded === null) {
        throw new Error(`Installed plugin "${pluginId}" could not be loaded`);
      }
      loaded.setUpdateVersion('');
      await loaded.verifyLoadAsync();
    } catch (e) {
      if (loaded !== null) {
        try {
          loaded.close();
        } catch (_) {
          // ignore
        }
      }
      rollbackInstallBackup(swap.installedDir, swap.backupDir);
      restorePreviousInMemory();
      throw e instanceof Error ? e : new Error(String(e));
    }

    finalizeInstallBackup(swap.backupDir);
    this.plugins.set(loaded.id, loaded);
    return loaded;
  }

  cancelInstall(pending: PendingPluginInstall): void {
    cleanupStagingDir(pending.stagingDir);
  }

  async removePlugin(id: string): Promise<void> {
    const cleanId = id.trim();
    if (
      cleanId.length === 0 ||
      cleanId === '.' ||
      cleanId === '..' ||
      cleanId.indexOf('/') >= 0 ||
      cleanId.indexOf('\\') >= 0 ||
      cleanId.indexOf('\0') >= 0
    ) {
      throw new Error(`Invalid plugin id: ${id}`);
    }
    const existing = this.plugins.get(cleanId);
    if (existing !== undefined) {
      try {
        existing.close();
      } catch (_) {
        // ignore close failure
      }
      this.plugins.delete(cleanId);
    }
    removeDirectoryRecursive(`${this.pluginsDir}/${cleanId}`);
    removeDirectoryRecursive(`${this.pluginDataDir}/${cleanId}`);
  }

  async checkUpdates(): Promise<Record<string, string>> {
    const updates: Record<string, string> = {};
    const list = this.getPlugins();

    for (let i = 0; i < list.length; i++) {
      const src = list[i];
      if (!analyzeProcessCompatibility(src.manifest.permissions.process).supported) {
        src.setUpdateVersion('');
        continue;
      }
      const repo = src.origin.repo;
      if (repo.length === 0) {
        continue;
      }
      try {
        const latest = await fetchLatestRelease(repo);
        const installedVer = src.origin.version.length > 0
          ? src.origin.version
          : src.manifest.version;
        if (isVersionNewer(latest.version, installedVer)) {
          updates[src.id] = latest.version;
          src.setUpdateVersion(latest.version);
        } else {
          src.setUpdateVersion('');
        }
      } catch (e) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'Update check failed for %{public}s: %{public}s',
          src.id, String(e));
      }
    }
    return updates;
  }

  closeAll(): void {
    this.plugins.forEach((src: PluginSource) => {
      try {
        src.close();
      } catch (_) {
        // ignore close failure so remaining plugins are closed
      }
    });
  }

  evictIdlePlugins(protectedIds: Set<string>, maxIdleMs: number): number {
    const now = Date.now();
    let evicted = 0;
    this.plugins.forEach((src: PluginSource) => {
      if (protectedIds.has(src.id) || !src.isVmStarted()) {
        return;
      }
      try {
        if (src.evictIfIdle(maxIdleMs, now)) {
          evicted++;
          hilog.info(LOG_DOMAIN, LOG_TAG, 'Evicted idle plugin VM: %{public}s', src.id);
        }
      } catch (_) {
        // ignore eviction error
      }
    });
    return evicted;
  }

  // ---------- Internal helpers ----------

  private findPluginByRepo(repo: string): PluginSource | undefined {
    const target = repo.toLowerCase();
    let matched: PluginSource | undefined = undefined;
    this.plugins.forEach((src: PluginSource) => {
      if (src.origin.repo.toLowerCase() === target) {
        matched = src;
      }
    });
    return matched;
  }

  private reconcileExistingPermissionDiff(pending: PendingPluginInstall): PendingPluginInstall {
    if (pending.isUpdate) {
      return pending;
    }
    const existing = this.plugins.get(pending.manifest.id);
    if (existing === undefined) {
      return pending;
    }

    const oldNet = existing.manifest.permissions.network;
    const newNetworkHosts: string[] = [];
    for (let i = 0; i < pending.manifest.permissions.network.length; i++) {
      const h = pending.manifest.permissions.network[i];
      if (!patternCoveredByNetwork(h, oldNet)) {
        newNetworkHosts.push(h);
      }
    }

    const oldProc = existing.manifest.permissions.process;
    const oldHasAllProc = oldProc.indexOf('*') >= 0;
    const newProcessPrograms: string[] = [];
    for (let i = 0; i < pending.manifest.permissions.process.length; i++) {
      const p = pending.manifest.permissions.process[i];
      if (!oldHasAllProc && oldProc.indexOf(p) < 0) {
        newProcessPrograms.push(p);
      }
    }

    return {
      stagingDir: pending.stagingDir,
      pluginRoot: pending.pluginRoot,
      manifest: pending.manifest,
      repo: pending.repo,
      version: pending.version,
      isUpdate: true,
      asksMorePermissions: newNetworkHosts.length > 0 || newProcessPrograms.length > 0,
      newNetworkHosts,
      newProcessPrograms
    };
  }

  private cleanupTempDirs(): void {
    try {
      const entries = fs.listFileSync(this.pluginsDir);
      for (let i = 0; i < entries.length; i++) {
        const name = entries[i];
        if (name.startsWith('.staging-') || name.startsWith('.backup-')) {
          removeDirectoryRecursive(`${this.pluginsDir}/${name}`);
        }
      }
    } catch (_) {
      // ignore
    }
  }

  private async extractDemoPluginIfMissing(): Promise<void> {
    const demoDir = `${this.pluginsDir}/demo`;
    try {
      if (fs.accessSync(`${demoDir}/plugin.json`)) {
        return;
      }
    } catch (_) {
      // Missing or inaccessible — proceed to extract
    }
    try {
      ensureDirectory(demoDir);
      ensureDirectory(`${demoDir}/locales`);
      const resMgr = this.context.resourceManager;
      for (let i = 0; i < DEMO_PLUGIN_FILES.length; i++) {
        const relPath = DEMO_PLUGIN_FILES[i];
        const rawBytes: Uint8Array = await resMgr.getRawFileContent(`demo-plugin/${relPath}`);
        const destPath = `${demoDir}/${relPath}`;
        const slashIdx = destPath.lastIndexOf('/');
        if (slashIdx > 0) {
          ensureDirectory(destPath.substring(0, slashIdx));
        }
        const file = fs.openSync(
          destPath,
          fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC
        );
        try {
          const copyBuf = new Uint8Array(rawBytes.length);
          copyBuf.set(rawBytes);
          fs.writeSync(file.fd, copyBuf.buffer);
        } finally {
          try {
            fs.closeSync(file);
          } catch (_) {
            // ignore close failure
          }
        }
      }
      hilog.info(LOG_DOMAIN, LOG_TAG, 'Extracted bundled demo plugin to %{public}s', demoDir);
    } catch (e) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to extract demo plugin: %{public}s', String(e));
    }
  }

  private loadAllPlugins(): void {
    this.closeAll();
    this.plugins.clear();

    let entries: string[] = [];
    try {
      entries = fs.listFileSync(this.pluginsDir);
    } catch (_) {
      return;
    }

    for (let i = 0; i < entries.length; i++) {
      const name = entries[i];
      if (name.startsWith('.')) {
        continue;
      }
      const dirPath = `${this.pluginsDir}/${name}`;
      try {
        if (!fs.statSync(dirPath).isDirectory()) {
          continue;
        }
        const src = this.loadPluginFromDir(dirPath);
        if (src !== null) {
          this.plugins.set(src.id, src);
        }
      } catch (e) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'Skipping invalid plugin dir %{public}s: %{public}s',
          name, String(e));
      }
    }
  }

  private loadPluginFromDir(pluginDir: string): PluginSource | null {
    const manifestPath = `${pluginDir}/plugin.json`;
    let exists = false;
    try {
      exists = fs.accessSync(manifestPath);
    } catch (_) {
      exists = false;
    }
    if (!exists) {
      return null;
    }
    const manifestText = fs.readTextSync(manifestPath);
    const manifest = parseManifest(manifestText, pluginDir);
    const locales = loadLocales(pluginDir);
    const origin: PluginOrigin = readPluginOrigin(pluginDir);
    const dataDir = `${this.pluginDataDir}/${manifest.id}`;

    const src = new PluginSource(
      manifest,
      pluginDir,
      dataDir,
      locales,
      origin,
      this.context,
      this.callbacks
    );
    src.setLanguage(this.currentLanguage);
    const supported = analyzeProcessCompatibility(manifest.permissions.process).supported;
    src.setEnabled(supported && !this.disabledIds.has(src.id));
    return src;
  }
}
