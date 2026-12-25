import { ConfigurationConstant, common } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { I18n } from '../common/I18n';
import { LocalMusicSource } from '../local/LocalMusicSource';
import {
  Account,
  AppSettings,
  AppearanceMode,
  AudioQuality,
  Browse,
  Comment,
  MusicError,
  MusicSource,
  ParsedLyrics,
  PendingPluginInstall,
  PlayerStyle,
  Playlist,
  RepeatMode,
  SignInPrompt,
  SourceCapabilities,
  SourceInfo,
  StageStyle,
  Station,
  Track,
  WebSignInOptions,
  createDefaultSettings,
  createEmptyCapabilities
} from '../model/MusicModels';
import { createEmptyParsedLyrics, findActiveLineIndex } from '../player/LyricsParser';
import { PlaybackEngine, PlaybackSnapshot } from '../player/PlaybackEngine';
import { SongCache } from '../player/SongCache';
import { PluginManager } from '../plugin/PluginManager';
import { analyzeProcessCompatibility } from '../plugin/PluginManifest';
import { formatErrorMessage } from '../plugin/PluginWorkerHelpers';
import {
  CommunitySearchPage,
  ConfirmModalState,
  DetailRoute,
  InstallConfirmState,
  MainTab,
  PluginHostCallbacks,
  SignInModalState,
  WebSignInModalState
} from './AppStoreContract';
import { SettingsStore } from './SettingsStore';

const APP_LOG_DOMAIN: number = 0x0001;
const APP_LOG_TAG: string = 'AppStore';
const MAX_SEARCH_HISTORY: number = 20;
const MAX_LIKED_MAP_ENTRIES: number = 1000;
const MAX_LIKE_SEQ_ENTRIES: number = 500;
const VOLUME_PERSIST_DEBOUNCE_MS: number = 250;
const UPDATE_CHECK_INTERVAL_MS: number = 24 * 60 * 60 * 1000;
const HOME_SNAPSHOT_FILE: string = 'home_snapshot.json';
const PLUGIN_ACCOUNTS_FILE: string = 'plugin-accounts.json';
const PLUGIN_IDLE_EVICT_MS: number = 90 * 1000;
const PLUGIN_IDLE_CHECK_INTERVAL_MS: number = 30 * 1000;
const PLUGIN_POST_REFRESH_EVICT_MS: number = 10 * 1000;

interface HomeSnapshotFile {
  sourceId: string;
  sourceName: string;
  browse: Browse;
}

function createEmptySignInModal(): SignInModalState {
  return {
    visible: false,
    pluginId: '',
    pluginName: '',
    qr: '',
    text: '',
    error: '',
    busy: false
  };
}

function createEmptyWebSignInModal(): WebSignInModalState {
  return {
    visible: false,
    pluginId: '',
    url: '',
    cookiesOf: '',
    until: [],
    userAgent: '',
    redirectPrefix: ''
  };
}

function createEmptyInstallModal(): InstallConfirmState {
  return {
    visible: false,
    pending: null,
    installing: false,
    error: ''
  };
}

function createEmptyConfirmModal(): ConfirmModalState {
  return {
    visible: false,
    title: '',
    message: '',
    confirmLabel: '',
    cancelLabel: '',
    icon: 'warning',
    destructive: true,
    busy: false,
    onConfirm: null
  };
}

function cloneRecordString(src: Record<string, string>): Record<string, string> {
  const out: Record<string, string> = {};
  const keys = Object.keys(src);
  for (let i = 0; i < keys.length; i++) {
    out[keys[i]] = src[keys[i]];
  }
  return out;
}

function cloneRecordBool(src: Record<string, boolean>): Record<string, boolean> {
  const out: Record<string, boolean> = {};
  const keys = Object.keys(src);
  for (let i = 0; i < keys.length; i++) {
    out[keys[i]] = src[keys[i]];
  }
  return out;
}

function cloneSettings(src: AppSettings): AppSettings {
  return {
    language: src.language,
    activeSourceId: src.activeSourceId,
    disabledPlugins: src.disabledPlugins.slice(),
    quality: src.quality,
    appearance: src.appearance,
    playerStyle: src.playerStyle,
    stageStyle: src.stageStyle,
    volume: src.volume,
    normalize: src.normalize,
    hotComments: src.hotComments,
    reduceMotion: src.reduceMotion,
    cacheMB: src.cacheMB,
    searchHistory: src.searchHistory.slice(),
    pluginsCheckedAt: src.pluginsCheckedAt,
    pluginUpdates: cloneRecordString(src.pluginUpdates)
  };
}

@ObservedV2
export class AppStore {
  private static _instance: AppStore | null = null;

  static instance(): AppStore {
    if (AppStore._instance === null) {
      AppStore._instance = new AppStore();
    }
    return AppStore._instance;
  }

  // Core navigation & source state
  @Trace ready: boolean = false;
  @Trace activeTab: MainTab = 'home';
  @Trace detailStack: DetailRoute[] = [];
  @Trace activeSourceId: string = 'local';
  @Trace sources: SourceInfo[] = [];
  @Trace activeCaps: SourceCapabilities = createEmptyCapabilities();
  @Trace account: Account | null = null;
  @Trace pluginAccounts: Record<string, Account | null> = {};
  @Trace needsSignIn: boolean = false;
  @Trace needsSetup: boolean = false;
  @Trace setupReason: string = '';
  @Trace settings: AppSettings = createDefaultSettings();
  @Trace language: 'zh-CN' | 'en' = 'zh-CN';
  @Trace isDark: boolean = false;

  // Playback state
  @Trace currentTrack: Track | null = null;
  @Trace isPlaying: boolean = false;
  @Trace isBuffering: boolean = false;
  @Trace positionMs: number = 0;
  @Trace positionAnchorWallMs: number = 0;
  @Trace durationMs: number = 0;
  @Trace playbackError: string = '';
  @Trace queue: Track[] = [];
  @Trace queueOrder: number[] = [];
  @Trace queueAt: number = -1;
  @Trace shuffle: boolean = false;
  @Trace repeat: RepeatMode = RepeatMode.Off;
  @Trace radioName: string = '';
  @Trace currentQuality: string = '';
  @Trace isLossless: boolean = false;
  @Trace qualityLabel: string = '';
  @Trace isHiRes: boolean = false;
  @Trace isSpatial: boolean = false;
  @Trace isAudioVivid: boolean = false;
  @Trace systemVolumePanelLevel: number | undefined = undefined;
  @Trace parsedLyrics: ParsedLyrics = createEmptyParsedLyrics();
  @Trace lyricsLoading: boolean = false;
  @Trace activeLyricIndex: number = -1;
  @Trace trackComments: Comment[] = [];
  @Trace trackCommentsTotal: number = 0;
  @Trace trackCommentsMore: boolean = false;
  @Trace nowPlayingOpen: boolean = false;

  // Library & content state
  @Trace homeBrowse: Browse | null = null;
  @Trace homeLoading: boolean = false;
  @Trace libraryLoading: boolean = false;
  @Trace homeError: string = '';
  @Trace recentTracks: Track[] = [];
  @Trace myPlaylists: Playlist[] = [];
  @Trace savedPlaylists: Playlist[] = [];
  @Trace likedMap: Record<string, boolean> = {};
  @Trace cacheSizeBytes: number = 0;
  @Trace localStorageBytes: number = 0;

  // Modals & notifications
  @Trace toastText: string = '';
  @Trace signInModal: SignInModalState = createEmptySignInModal();
  @Trace webSignInModal: WebSignInModalState = createEmptyWebSignInModal();
  @Trace installModal: InstallConfirmState = createEmptyInstallModal();
  @Trace confirmModal: ConfirmModalState = createEmptyConfirmModal();

  @Trace snapshotSourceName: string = '';

  // Internal services (not @Trace)
  private context: common.UIAbilityContext | null = null;
  private settingsStore: SettingsStore | null = null;
  private songCache: SongCache | null = null;
  private localSource: LocalMusicSource | null = null;
  private pluginManager: PluginManager | null = null;
  private engine: PlaybackEngine | null = null;

  private fastInitialized: boolean = false;
  private initialized: boolean = false;
  private destroyed: boolean = false;
  private storageScanned: boolean = false;
  private storageScanTimer: number = -1;
  private toastTimer: number = -1;
  private volumePersistTimer: number = -1;
  private homeSnapshotTimer: number = -1;
  private idleEvictTimer: number = -1;
  private postRefreshEvictTimer: number = -1;
  private accountsPersistTimer: number = -1;
  private settingsPersistTimer: number = -1;
  private sourceLibraryTimer: number = -1;
  private commentsOffset: number = 0;
  private commentsLoading: boolean = false;
  private commentsSeq: number = 0;
  private signInSeq: number = 0;
  private activeSignInPluginId: string = '';
  private sourceSwitchSeq: number = 0;
  private homeLoadSeq: number = 0;
  private accountLoadSeq: number = 0;
  private pluginAccountSeqMap: Map<string, number> = new Map<string, number>();
  private playlistsLoadSeq: number = 0;
  private recentLoadSeq: number = 0;
  private installSeq: number = 0;
  private confirmSeq: number = 0;
  private likeSeqMap: Map<string, number> = new Map<string, number>();
  private pendingWebSignInResolve: ((cookie: string) => void) | null = null;
  private pendingWebSignInReject: ((err: Error) => void) | null = null;
  private homeCache: Map<string, Browse> = new Map<string, Browse>();
  private audioVolumeManager: audio.AudioVolumeManager | null = null;
  private volumeChangeCallback: ((event: audio.VolumeEvent) => void) | null = null;
  private systemVolumeMin: number = 0;
  private systemVolumeMax: number = 15;
  private systemVolumeLevel: number = -1;
  private systemVolumeActive: boolean = false;
  private volumePanelResetTimer: number = -1;

  /**
   * Synchronous < 2ms startup shell called in EntryAbility.onCreate().
   * Only loads settings, theme/language, and the cached home snapshot so Frame 1
   * renders real content immediately with zero blocking I/O.
   */
  initFast(context: common.UIAbilityContext): void {
    if (this.fastInitialized) {
      return;
    }
    this.fastInitialized = true;
    this.destroyed = false;
    this.context = context;

    const filesDir = context.filesDir;
    this.settingsStore = new SettingsStore(filesDir);
    const loadedSettings = this.settingsStore.load();
    this.settings = loadedSettings;

    I18n.setLanguage(loadedSettings.language);
    this.language = I18n.language();
    this.applyAppearance(loadedSettings.appearance);

    this.hydrateHomeSnapshot(filesDir, loadedSettings.activeSourceId);
  }

  /**
   * Deferred startup pipeline scheduled right after Frame 1 commits to RenderService.
   * Parallelizes plugin discovery & AVSession initialization, and defers directory byte scans.
   */
  async initDeferred(): Promise<void> {
    if (this.initialized || !this.context) {
      return;
    }
    this.initialized = true;
    this.destroyed = false;
    const context = this.context;
    const filesDir = context.filesDir;
    const cacheDir = context.cacheDir;
    const loadedSettings = this.settings;

    this.songCache = new SongCache(cacheDir);
    this.localSource = new LocalMusicSource(filesDir);

    const callbacks: PluginHostCallbacks = {
      onSignInPrompt: (pluginId: string, prompt: SignInPrompt) => {
        this.handlePluginSignInPrompt(pluginId, prompt);
      },
      onWebSignIn: (pluginId: string, opts: WebSignInOptions): Promise<string> => {
        return this.openWebSignInPromise(pluginId, opts);
      },
      getLanguage: (): 'zh-CN' | 'en' => {
        return this.language;
      }
    };

    this.pluginManager = new PluginManager(context, callbacks);
    this.pluginManager.setLanguage(this.language);
    this.pluginManager.setDisabledIds(loadedSettings.disabledPlugins);

    this.engine = new PlaybackEngine(filesDir, this.songCache, {
      onStateChanged: (snapshot: PlaybackSnapshot) => {
        if (!this.destroyed) {
          this.applyPlaybackSnapshot(snapshot);
        }
      },
      onPositionChanged: (positionMs: number, durationMs: number) => {
        if (this.destroyed) {
          return;
        }
        this.positionMs = positionMs;
        this.positionAnchorWallMs = Date.now();
        if (Number.isFinite(durationMs) && durationMs > 0 && durationMs !== this.durationMs) {
          this.durationMs = durationMs;
        }
        const nextIdx = findActiveLineIndex(this.parsedLyrics.lines, positionMs);
        if (nextIdx !== this.activeLyricIndex) {
          this.activeLyricIndex = nextIdx;
        }
      },
      onTrackChanged: (track: Track | null) => {
        if (!this.destroyed) {
          this.handleTrackChanged(track);
        }
      },
      onLyricsLoaded: (track: Track, parsed: ParsedLyrics) => {
        if (this.destroyed) {
          return;
        }
        if (this.currentTrack && this.currentTrack.id === track.id && this.currentTrack.source === track.source) {
          this.parsedLyrics = parsed;
          this.lyricsLoading = false;
          this.activeLyricIndex = findActiveLineIndex(parsed.lines, this.positionMs);
        }
      },
      onCacheChanged: () => {
        if (!this.destroyed && this.songCache) {
          this.cacheSizeBytes = this.songCache.getCacheSizeBytes();
        }
      },
      getSource: (id: string): MusicSource | null => {
        return this.getSource(id);
      },
      isTrackLiked: (track: Track | null): boolean => {
        return this.isTrackLiked(track);
      },
      onToggleFavorite: () => {
        if (!this.destroyed && this.currentTrack) {
          this.toggleLike(this.currentTrack);
        }
      }
    });
    this.engine.configure(
      loadedSettings.quality,
      loadedSettings.volume,
      loadedSettings.normalize,
      loadedSettings.cacheMB
    );
    this.initSystemVolumeSync();

    await Promise.all([
      this.pluginManager.init().catch((err: Error) => {
        hilog.error(APP_LOG_DOMAIN, APP_LOG_TAG, 'pluginManager.init failed: %{public}s',
          formatErrorMessage(err as Object));
      }),
      this.engine.init(context)
    ]);

    if (this.destroyed) {
      return;
    }

    this.hydratePluginAccounts(context.filesDir);
    this.rebuildSourcesList();
    const initialSourceId = this.pickInitialSourceId(loadedSettings.activeSourceId);
    const hasHydratedHome = this.homeBrowse !== null &&
      this.homeBrowse.sections.length > 0 &&
      this.activeSourceId === initialSourceId;
    this.ready = true;
    await this.switchSource(initialSourceId, hasHydratedHome);

    if (this.destroyed) {
      return;
    }

    // Start periodic idle VM eviction so only active/playing plugins keep VMs alive
    this.startIdlePluginEviction();

    // Defer disk directory size scans until idle so cold start stays instantaneous
    if (this.storageScanTimer !== -1) {
      clearTimeout(this.storageScanTimer);
    }
    this.storageScanTimer = setTimeout(() => {
      this.storageScanTimer = -1;
      if (!this.destroyed) {
        this.refreshStorageSizes();
      }
    }, 900);

    // Background plugin update check once every 24h
    if (Date.now() - this.settings.pluginsCheckedAt > UPDATE_CHECK_INTERVAL_MS) {
      this.checkPluginUpdates().catch(() => {
        // Non-blocking background check
      });
    }
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.initFast(context);
    await this.initDeferred();
  }

  private refreshStorageSizes(): void {
    this.storageScanned = true;
    if (this.songCache) {
      this.cacheSizeBytes = this.songCache.getCacheSizeBytes();
    }
    if (this.localSource) {
      this.localStorageBytes = this.localSource.getStorageSizeBytes();
    }
  }

  private hydrateHomeSnapshot(filesDir: string, preferredSourceId: string): void {
    const snapPath = `${filesDir}/${HOME_SNAPSHOT_FILE}`;
    try {
      if (!fs.accessSync(snapPath)) {
        return;
      }
      const raw = fs.readTextSync(snapPath);
      if (!raw || raw.length === 0) {
        return;
      }
      const parsed = JSON.parse(raw) as HomeSnapshotFile | null;
      if (!parsed || typeof parsed.sourceId !== 'string' || parsed.sourceId.length === 0 ||
        !parsed.browse || !Array.isArray(parsed.browse.sections) || parsed.browse.sections.length === 0) {
        return;
      }
      if (preferredSourceId.length > 0 && parsed.sourceId !== preferredSourceId) {
        return;
      }
      this.activeSourceId = parsed.sourceId;
      this.snapshotSourceName = typeof parsed.sourceName === 'string' ? parsed.sourceName : '';
      this.homeCache.set(parsed.sourceId, parsed.browse);
      this.homeBrowse = parsed.browse;
    } catch (_err) {
      // Ignore corrupt or missing snapshot
    }
  }

  private persistHomeSnapshot(sourceId: string, sourceName: string, browse: Browse): void {
    if (this.destroyed || !this.context || !browse || !Array.isArray(browse.sections) || browse.sections.length === 0) {
      return;
    }
    const snapPath = `${this.context.filesDir}/${HOME_SNAPSHOT_FILE}`;
    const payload: HomeSnapshotFile = {
      sourceId: sourceId,
      sourceName: sourceName,
      browse: browse
    };
    if (this.homeSnapshotTimer !== -1) {
      clearTimeout(this.homeSnapshotTimer);
      this.homeSnapshotTimer = -1;
    }
    this.homeSnapshotTimer = setTimeout(() => {
      this.homeSnapshotTimer = -1;
      if (this.destroyed) {
        return;
      }
      let file: fs.File | null = null;
      try {
        const json = JSON.stringify(payload);
        file = fs.openSync(snapPath, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
        fs.writeSync(file.fd, json);
      } catch (_err) {
        // Non-fatal snapshot persistence
      } finally {
        if (file !== null) {
          try {
            fs.closeSync(file);
          } catch (_e) {
            // Ignore close error
          }
        }
      }
    }, 0);
  }

  private pickInitialSourceId(preferred: string): string {
    if (preferred.length > 0 && this.isSourceEnabled(preferred)) {
      return preferred;
    }
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].enabled && !this.sources[i].isLocal) {
        return this.sources[i].id;
      }
    }
    return 'local';
  }

  private isSourceEnabled(id: string): boolean {
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].id === id && this.sources[i].enabled) {
        return true;
      }
    }
    return false;
  }

  private rebuildSourcesList(): void {
    const list: SourceInfo[] = [];
    const disabled = new Set<string>(this.settings.disabledPlugins);
    if (this.pluginManager) {
      const plugins = this.pluginManager.getPlugins();
      for (let i = 0; i < plugins.length; i++) {
        const raw = plugins[i].info();
        const updateVer = this.settings.pluginUpdates[raw.id] || raw.updateVersion || '';
        list.push({
          id: raw.id,
          name: raw.name,
          version: raw.version,
          iconPath: raw.iconPath,
          playback: raw.playback,
          settings: raw.settings,
          navigation: raw.navigation,
          permissions: raw.permissions,
          enabled: raw.enabled && !disabled.has(raw.id),
          isLocal: false,
          repo: raw.repo,
          installedVersion: raw.installedVersion || raw.version,
          updateVersion: updateVer
        });
      }
    }
    if (this.localSource) {
      list.push(this.localSource.info());
    }
    this.sources = list;
  }

  private applyPlaybackSnapshot(snapshot: PlaybackSnapshot): void {
    this.currentTrack = snapshot.currentTrack;
    this.isPlaying = snapshot.isPlaying;
    this.isBuffering = snapshot.isBuffering;
    this.positionMs = snapshot.positionMs;
    this.positionAnchorWallMs = snapshot.positionAnchorWallMs;
    this.durationMs = snapshot.durationMs;
    this.playbackError = snapshot.playbackError;
    this.queue = snapshot.queue;
    this.queueOrder = snapshot.queueOrder;
    this.queueAt = snapshot.queueAt;
    this.shuffle = snapshot.shuffle;
    this.repeat = snapshot.repeat;
    this.radioName = snapshot.radioName;
    this.currentQuality = snapshot.currentQuality;
    this.isLossless = snapshot.isLossless;
    this.qualityLabel = snapshot.qualityLabel;
    this.isHiRes = snapshot.isHiRes;
    this.isSpatial = snapshot.isSpatial;
    this.isAudioVivid = snapshot.isAudioVivid;

    const nextIdx = findActiveLineIndex(this.parsedLyrics.lines, snapshot.positionMs);
    if (nextIdx !== this.activeLyricIndex) {
      this.activeLyricIndex = nextIdx;
    }
  }

  private handleTrackChanged(track: Track | null): void {
    this.parsedLyrics = createEmptyParsedLyrics();
    this.lyricsLoading = track !== null;
    this.activeLyricIndex = -1;
    this.trackComments = [];
    this.trackCommentsTotal = 0;
    this.trackCommentsMore = false;
    this.commentsOffset = 0;
    this.commentsSeq++;
    this.commentsLoading = false;

    if (!track) {
      return;
    }
    // Check liked status for current track
    const src = this.getSource(track.source);
    if (src && src.can('isLiked')) {
      src.isLiked([track.id]).then((map: Record<string, boolean>) => {
        this.mergeLikedMap(track.source, map);
        if (this.engine) {
          this.engine.syncFavoriteState();
        }
      }).catch(() => {
        // Ignore
      });
    }
    // Preload top comments for quiet-span hot comment overlay
    if (src && src.can('comments') && this.settings.hotComments) {
      this.loadComments(true, true).catch(() => {
        // Ignore
      });
    }
  }

  handleDeepLink(uri: string): void {
    if (!uri || uri.length === 0) {
      return;
    }
    const lower = uri.toLowerCase();
    if (lower.includes('install')) {
      const qIdx = uri.indexOf('?');
      if (qIdx >= 0) {
        let query = uri.substring(qIdx + 1);
        const hashIdx = query.indexOf('#');
        if (hashIdx >= 0) {
          query = query.substring(0, hashIdx);
        }
        const parts = query.split('&');
        for (let i = 0; i < parts.length; i++) {
          const eqIdx = parts[i].indexOf('=');
          if (eqIdx > 0 && parts[i].substring(0, eqIdx) === 'repo') {
            let repo = parts[i].substring(eqIdx + 1);
            try {
              repo = decodeURIComponent(repo);
            } catch (_) {
              // Keep raw
            }
            repo = repo.trim();
            if (repo.length > 0) {
              this.setTab('plugins');
              this.startInstallRepo(repo);
            }
            return;
          }
        }
      }
    }
    if (lower.includes('/tab/')) {
      const idx = lower.indexOf('/tab/');
      const tab = lower.substring(idx + 5).split(/[/?#]/)[0];
      if (tab === 'home' || tab === 'search' || tab === 'library' || tab === 'plugins' || tab === 'settings') {
        this.setTab(tab as MainTab);
      }
    }
  }

  showToast(message: string): void {
    if (this.toastTimer !== -1) {
      clearTimeout(this.toastTimer);
      this.toastTimer = -1;
    }
    this.toastText = message;
    if (message.length > 0) {
      this.toastTimer = setTimeout(() => {
        this.toastText = '';
        this.toastTimer = -1;
      }, 2600);
    }
  }

  setTab(tab: MainTab): void {
    this.activeTab = tab;
    this.detailStack = [];
    if (tab === 'settings' && !this.storageScanned) {
      this.refreshStorageSizes();
    }
  }

  pushDetail(route: DetailRoute): void {
    const next = this.detailStack.slice();
    next.push(route);
    this.detailStack = next;
  }

  popDetail(): void {
    if (this.detailStack.length === 0) {
      return;
    }
    this.detailStack = this.detailStack.slice(0, this.detailStack.length - 1);
  }

  clearDetails(): void {
    if (this.detailStack.length > 0) {
      this.detailStack = [];
    }
  }

  async switchSource(sourceId: string, silentRefresh: boolean = false): Promise<void> {
    const src = this.getSource(sourceId);
    if (!src || !src.info().enabled) {
      return;
    }
    const switchSeq = ++this.sourceSwitchSeq;
    this.homeLoadSeq++;
    this.accountLoadSeq++;
    this.playlistsLoadSeq++;
    this.recentLoadSeq++;

    this.activeSourceId = src.id;
    this.snapshotSourceName = src.info().name;
    this.activeCaps = src.capabilities();
    this.detailStack = [];
    this.account = this.getCachedPluginAccount(src.id);
    this.needsSignIn = false;
    this.needsSetup = false;
    this.setupReason = '';
    this.homeLoading = false;
    this.homeError = '';
    this.myPlaylists = [];
    this.savedPlaylists = [];
    this.recentTracks = [];

    const cachedHome = this.homeCache.get(src.id);
    this.homeBrowse = cachedHome !== undefined ? cachedHome : null;

    if (this.settings.activeSourceId !== src.id) {
      const nextSettings = cloneSettings(this.settings);
      nextSettings.activeSourceId = src.id;
      this.settings = nextSettings;
      if (this.settingsPersistTimer !== -1) {
        clearTimeout(this.settingsPersistTimer);
      }
      this.settingsPersistTimer = setTimeout(() => {
        this.settingsPersistTimer = -1;
        if (!this.destroyed && this.settingsStore) {
          this.settingsStore.save(this.settings);
        }
      }, 0);
    }

    const targetSourceId = src.id;
    // Defer secondary library calls by one brief beat so the active UI transition
    // and primary home/account paint stay smooth when cold-starting a plugin VM.
    if (this.sourceLibraryTimer !== -1) {
      clearTimeout(this.sourceLibraryTimer);
    }
    this.sourceLibraryTimer = setTimeout(() => {
      this.sourceLibraryTimer = -1;
      if (!this.destroyed && this.sourceSwitchSeq === switchSeq && this.activeSourceId === targetSourceId) {
        this.refreshPlaylists().catch(() => {
          // Handled inside refreshPlaylists
        });
        this.refreshRecent().catch(() => {
          // Handled inside refreshRecent
        });
      }
    }, 60);

    await Promise.all([
      this.refreshAccount(),
      this.refreshHome(false, silentRefresh)
    ]);
  }

  getActiveSource(): MusicSource | null {
    return this.getSource(this.activeSourceId);
  }

  getSource(id: string): MusicSource | null {
    if (id === 'local') {
      return this.localSource;
    }
    if (this.pluginManager) {
      const p = this.pluginManager.getPlugin(id);
      if (p !== undefined) {
        return p;
      }
    }
    return null;
  }

  capsForSource(sourceId: string): SourceCapabilities {
    const src = this.getSource(sourceId);
    if (!src) {
      return createEmptyCapabilities();
    }
    return src.capabilities();
  }

  headersForImage(url: string, sourceId?: string): Record<string, string> | null {
    if (!url || url.length === 0 || !this.pluginManager) {
      return null;
    }
    return this.pluginManager.headersForImage(url, sourceId);
  }

  async refreshHome(force: boolean = false, silent: boolean = false): Promise<void> {
    const src = this.getActiveSource();
    if (!src) {
      return;
    }
    const sourceId = src.id;
    const seq = ++this.homeLoadSeq;
    if (!force && this.homeCache.has(sourceId)) {
      const cached = this.homeCache.get(sourceId);
      if (cached !== undefined) {
        this.homeBrowse = cached;
      }
    }
    if (!src.can('home')) {
      this.homeBrowse = { title: src.info().name, sections: [] };
      this.homeLoading = false;
      this.homeError = '';
      this.needsSignIn = false;
      this.needsSetup = false;
      this.setupReason = '';
      return;
    }

    if (!silent) {
      this.homeLoading = true;
    }
    this.homeError = '';
    if (force) {
      this.needsSignIn = false;
      this.needsSetup = false;
      this.setupReason = '';
    }
    try {
      const browse = await src.home();
      if (seq !== this.homeLoadSeq || this.activeSourceId !== sourceId) {
        return;
      }
      this.homeCache.set(sourceId, browse);
      this.homeBrowse = browse;
      this.persistHomeSnapshot(sourceId, src.info().name, browse);
      this.needsSignIn = false;
      this.needsSetup = false;
      this.setupReason = '';
      this.homeError = '';
      this.collectAndCheckLiked(browse);
    } catch (err) {
      if (seq !== this.homeLoadSeq || this.activeSourceId !== sourceId) {
        return;
      }
      this.handleSourceError(err);
    } finally {
      if (seq === this.homeLoadSeq) {
        this.homeLoading = false;
      }
    }
  }

  private collectAndCheckLiked(browse: Browse): void {
    const ids: string[] = [];
    for (let i = 0; i < browse.sections.length; i++) {
      const sec = browse.sections[i];
      if (sec.tracks) {
        for (let j = 0; j < sec.tracks.length && ids.length < 60; j++) {
          ids.push(sec.tracks[j].id);
        }
      }
    }
    if (ids.length > 0) {
      this.checkLiked(ids).catch(() => {
        // Ignore
      });
    }
  }

  private handleSourceError(err: Object): void {
    if (err instanceof MusicError) {
      if (err.code === 'signIn') {
        this.needsSignIn = true;
        this.homeError = '';
        return;
      }
      if (err.code === 'setup') {
        this.needsSetup = true;
        this.setupReason = err.message;
        this.homeError = '';
        return;
      }
      this.homeError = err.message;
      return;
    }
    this.homeError = err instanceof Error ? err.message : String(err);
  }

  async refreshPlaylists(): Promise<void> {
    const src = this.getActiveSource();
    const seq = ++this.playlistsLoadSeq;
    if (!src || !src.can('playlists')) {
      this.myPlaylists = [];
      this.savedPlaylists = [];
      this.libraryLoading = false;
      return;
    }
    const sourceId = src.id;
    this.libraryLoading = true;
    try {
      const all = await src.playlists();
      if (seq !== this.playlistsLoadSeq || this.activeSourceId !== sourceId) {
        return;
      }
      const mine: Playlist[] = [];
      const saved: Playlist[] = [];
      for (let i = 0; i < all.length; i++) {
        if (all[i].mine) {
          mine.push(all[i]);
        } else {
          saved.push(all[i]);
        }
      }
      this.myPlaylists = mine;
      this.savedPlaylists = saved;
    } catch (_) {
      // Non-fatal
    } finally {
      if (seq === this.playlistsLoadSeq) {
        this.libraryLoading = false;
      }
    }
  }

  private async refreshRecent(): Promise<void> {
    const src = this.getActiveSource();
    const seq = ++this.recentLoadSeq;
    if (!src || !src.can('recent')) {
      this.recentTracks = [];
      return;
    }
    const sourceId = src.id;
    try {
      const tracks = await src.recent();
      if (seq !== this.recentLoadSeq || this.activeSourceId !== sourceId) {
        return;
      }
      this.recentTracks = tracks;
    } catch (_) {
      // Non-fatal
    }
  }

  private getCachedPluginAccount(sourceId: string): Account | null {
    const val = this.pluginAccounts[sourceId];
    return val !== undefined ? val : null;
  }

  private setPluginAccountEntry(sourceId: string, acct: Account | null, removeKey: boolean = false): void {
    const next: Record<string, Account | null> = {};
    const keys = Object.keys(this.pluginAccounts);
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      if (k !== sourceId) {
        next[k] = this.pluginAccounts[k];
      }
    }
    if (!removeKey) {
      next[sourceId] = acct;
    }
    this.pluginAccounts = next;
    this.schedulePersistPluginAccounts();
  }

  private hydratePluginAccounts(filesDir: string): void {
    const filePath = `${filesDir}/${PLUGIN_ACCOUNTS_FILE}`;
    try {
      if (!fs.accessSync(filePath)) {
        return;
      }
      const raw = fs.readTextSync(filePath);
      if (!raw || raw.length === 0 || raw.length > 256 * 1024) {
        return;
      }
      const parsed = JSON.parse(raw) as Record<string, Account | null>;
      if (!parsed || typeof parsed !== 'object') {
        return;
      }
      const hydrated: Record<string, Account | null> = {};
      const keys = Object.keys(parsed);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        const v = parsed[k];
        if (v === null) {
          hydrated[k] = null;
        } else if (v && typeof v === 'object' && typeof v.name === 'string') {
          hydrated[k] = v;
        }
      }
      this.pluginAccounts = hydrated;
    } catch (_) {
      // Ignore corrupt cached account badges
    }
  }

  private persistPluginAccountsSync(): void {
    if (!this.context) {
      return;
    }
    const targetPath = `${this.context.filesDir}/${PLUGIN_ACCOUNTS_FILE}`;
    const partPath = `${targetPath}.part`;
    let file: fs.File | null = null;
    try {
      const payload = JSON.stringify(this.pluginAccounts);
      file = fs.openSync(partPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, payload);
      fs.closeSync(file);
      file = null;
      fs.renameSync(partPath, targetPath);
    } catch (_) {
      if (file !== null) {
        try {
          fs.closeSync(file);
        } catch (_c) {
          // ignore
        }
      }
      try {
        if (fs.accessSync(partPath)) {
          fs.unlinkSync(partPath);
        }
      } catch (_u) {
        // ignore
      }
    }
  }

  private schedulePersistPluginAccounts(): void {
    if (this.destroyed || !this.context) {
      return;
    }
    if (this.accountsPersistTimer !== -1) {
      clearTimeout(this.accountsPersistTimer);
    }
    this.accountsPersistTimer = setTimeout(() => {
      this.accountsPersistTimer = -1;
      if (this.destroyed) {
        return;
      }
      this.persistPluginAccountsSync();
    }, 300);
  }

  private buildProtectedSourceIds(): Set<string> {
    const ids = new Set<string>();
    if (this.activeSourceId.length > 0) {
      ids.add(this.activeSourceId);
    }
    if (this.currentTrack !== null && this.currentTrack.source.length > 0) {
      ids.add(this.currentTrack.source);
    }
    if (this.activeSignInPluginId.length > 0) {
      ids.add(this.activeSignInPluginId);
    }
    return ids;
  }

  private startIdlePluginEviction(): void {
    if (this.idleEvictTimer !== -1) {
      return;
    }
    this.idleEvictTimer = setInterval(() => {
      if (this.destroyed || !this.pluginManager) {
        return;
      }
      this.pluginManager.evictIdlePlugins(this.buildProtectedSourceIds(), PLUGIN_IDLE_EVICT_MS);
    }, PLUGIN_IDLE_CHECK_INTERVAL_MS);
  }

  private schedulePostRefreshEvict(): void {
    if (this.destroyed) {
      return;
    }
    if (this.postRefreshEvictTimer !== -1) {
      clearTimeout(this.postRefreshEvictTimer);
    }
    this.postRefreshEvictTimer = setTimeout(() => {
      this.postRefreshEvictTimer = -1;
      if (this.destroyed || !this.pluginManager) {
        return;
      }
      this.pluginManager.evictIdlePlugins(this.buildProtectedSourceIds(), PLUGIN_POST_REFRESH_EVICT_MS - 500);
    }, PLUGIN_POST_REFRESH_EVICT_MS);
  }

  accountForSource(sourceId: string): Account | null {
    if (this.pluginAccounts[sourceId] !== undefined) {
      return this.pluginAccounts[sourceId];
    }
    if (sourceId === this.activeSourceId) {
      return this.account;
    }
    return null;
  }

  async refreshPluginAccount(sourceId: string): Promise<void> {
    const src = this.getSource(sourceId);
    const seq = (this.pluginAccountSeqMap.get(sourceId) ?? 0) + 1;
    this.pluginAccountSeqMap.set(sourceId, seq);
    if (!src || !src.info().enabled || !src.can('account')) {
      this.setPluginAccountEntry(sourceId, null);
      if (sourceId === this.activeSourceId) {
        this.account = null;
      }
      return;
    }
    try {
      const acc = await src.account();
      if (this.pluginAccountSeqMap.get(sourceId) !== seq) {
        return;
      }
      this.setPluginAccountEntry(sourceId, acc);
      if (sourceId === this.activeSourceId) {
        this.account = acc;
        if (acc !== null) {
          this.needsSignIn = false;
        }
      }
    } catch (err) {
      if (this.pluginAccountSeqMap.get(sourceId) !== seq) {
        return;
      }
      if (err instanceof MusicError && err.code === 'signIn') {
        this.setPluginAccountEntry(sourceId, null);
        if (sourceId === this.activeSourceId) {
          this.account = null;
          this.needsSignIn = true;
        }
      }
    }
  }

  async refreshAllPluginAccounts(): Promise<void> {
    const tasks: Promise<void>[] = [];
    for (let i = 0; i < this.sources.length; i++) {
      const info = this.sources[i];
      if (!info.enabled || info.isLocal) {
        continue;
      }
      const src = this.getSource(info.id);
      if (src && src.can('account')) {
        tasks.push(this.refreshPluginAccount(info.id));
      }
    }
    if (tasks.length > 0) {
      await Promise.all(tasks);
      this.schedulePostRefreshEvict();
    }
  }

  async refreshMissingPluginAccounts(): Promise<void> {
    const tasks: Promise<void>[] = [];
    for (let i = 0; i < this.sources.length; i++) {
      const info = this.sources[i];
      if (!info.enabled || info.isLocal) {
        continue;
      }
      if (this.pluginAccounts[info.id] !== undefined) {
        continue;
      }
      const src = this.getSource(info.id);
      if (src && src.can('account')) {
        tasks.push(this.refreshPluginAccount(info.id));
      }
    }
    if (tasks.length > 0) {
      await Promise.all(tasks);
      this.schedulePostRefreshEvict();
    }
  }

  async refreshAccount(): Promise<void> {
    const src = this.getActiveSource();
    const seq = ++this.accountLoadSeq;
    if (!src || !src.can('account')) {
      if (src) {
        this.setPluginAccountEntry(src.id, null);
      }
      this.account = null;
      return;
    }
    const sourceId = src.id;
    const pSeq = (this.pluginAccountSeqMap.get(sourceId) ?? 0) + 1;
    this.pluginAccountSeqMap.set(sourceId, pSeq);
    try {
      const acc = await src.account();
      if (this.pluginAccountSeqMap.get(sourceId) === pSeq) {
        this.setPluginAccountEntry(sourceId, acc);
      }
      if (seq !== this.accountLoadSeq || this.activeSourceId !== sourceId) {
        return;
      }
      this.account = acc;
      if (acc !== null) {
        this.needsSignIn = false;
      }
    } catch (err) {
      if (err instanceof MusicError && err.code === 'signIn') {
        if (this.pluginAccountSeqMap.get(sourceId) === pSeq) {
          this.setPluginAccountEntry(sourceId, null);
        }
        if (seq !== this.accountLoadSeq || this.activeSourceId !== sourceId) {
          return;
        }
        this.account = null;
        this.needsSignIn = true;
      }
    }
  }

  private mergeLikedMap(sourceId: string, map: Record<string, boolean>): void {
    const next = cloneRecordBool(this.likedMap);
    const keys = Object.keys(map);
    const addedKeys = new Set<string>();
    for (let i = 0; i < keys.length; i++) {
      const id = keys[i];
      const scoped = `${sourceId}:${id}`;
      next[scoped] = Boolean(map[id]);
      addedKeys.add(scoped);
    }
    const allKeys = Object.keys(next);
    if (allKeys.length > MAX_LIKED_MAP_ENTRIES) {
      const currentKey = this.currentTrack ? `${this.currentTrack.source}:${this.currentTrack.id}` : '';
      let excess = allKeys.length - MAX_LIKED_MAP_ENTRIES;
      const bounded: Record<string, boolean> = {};
      for (let i = 0; i < allKeys.length; i++) {
        const k = allKeys[i];
        if (excess > 0 && k !== currentKey && !addedKeys.has(k)) {
          excess--;
          continue;
        }
        bounded[k] = next[k];
      }
      this.likedMap = bounded;
      return;
    }
    this.likedMap = next;
  }

  async checkLiked(ids: string[]): Promise<void> {
    const src = this.getActiveSource();
    if (!src || !src.can('isLiked') || ids.length === 0) {
      return;
    }
    const sourceId = src.id;
    try {
      const result = await src.isLiked(ids);
      this.mergeLikedMap(sourceId, result);
    } catch (_) {
      // Non-fatal
    }
  }

  isTrackLiked(track: Track | null): boolean {
    if (!track) {
      return false;
    }
    const scoped = this.likedMap[`${track.source}:${track.id}`];
    return scoped === true;
  }

  async toggleLike(track: Track): Promise<void> {
    const src = this.getSource(track.source);
    if (!src) {
      return;
    }
    const isEpisode = track.showId !== undefined && track.showId.length > 0;
    if (isEpisode && !src.can('likeEpisode')) {
      return;
    }
    if (!isEpisode && !src.can('like')) {
      return;
    }

    const scopedKey = `${track.source}:${track.id}`;
    if (this.likeSeqMap.size >= MAX_LIKE_SEQ_ENTRIES && !this.likeSeqMap.has(scopedKey)) {
      const iter = this.likeSeqMap.keys().next();
      if (!iter.done) {
        this.likeSeqMap.delete(iter.value);
      }
    }
    const seq = (this.likeSeqMap.get(scopedKey) ?? 0) + 1;
    this.likeSeqMap.set(scopedKey, seq);

    const nextLiked = !this.isTrackLiked(track);
    const optimistic: Record<string, boolean> = {};
    optimistic[track.id] = nextLiked;
    this.mergeLikedMap(track.source, optimistic);
    if (this.engine) {
      this.engine.syncFavoriteState();
    }

    try {
      if (isEpisode) {
        await src.likeEpisode(track.id, nextLiked);
      } else {
        await src.like(track.id, nextLiked);
      }
    } catch (err) {
      // Revert optimistic update only if no newer toggle superseded this request
      if (this.likeSeqMap.get(scopedKey) === seq) {
        const revert: Record<string, boolean> = {};
        revert[track.id] = !nextLiked;
        this.mergeLikedMap(track.source, revert);
        if (this.engine) {
          this.engine.syncFavoriteState();
        }
      }
      this.showToast(err instanceof Error ? err.message : String(err));
    }
  }

  // ==================== Playlist CRUD Helpers ====================

  async createPlaylist(name: string): Promise<Playlist | null> {
    const trimmed = name.trim();
    const src = this.getActiveSource();
    if (!src || !src.can('createPlaylist') || trimmed.length === 0) {
      return null;
    }
    try {
      const created = await src.createPlaylist(trimmed);
      this.homeCache.delete(src.id);
      await this.refreshPlaylists();
      return created;
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
      return null;
    }
  }

  async renamePlaylist(id: string, name: string): Promise<boolean> {
    const trimmed = name.trim();
    const src = this.getActiveSource();
    if (!src || !src.can('renamePlaylist') || trimmed.length === 0) {
      return false;
    }
    try {
      await src.renamePlaylist(id, trimmed);
      this.homeCache.delete(src.id);
      await this.refreshPlaylists();
      return true;
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
      return false;
    }
  }

  async deletePlaylist(id: string): Promise<boolean> {
    const src = this.getActiveSource();
    if (!src || !src.can('deletePlaylist')) {
      return false;
    }
    try {
      await src.deletePlaylist(id);
      this.homeCache.delete(src.id);
      await this.refreshPlaylists();
      return true;
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
      return false;
    }
  }

  async addToPlaylist(playlistId: string, trackIds: string[]): Promise<boolean> {
    const src = this.getActiveSource();
    if (!src || !src.can('addToPlaylist') || trackIds.length === 0) {
      return false;
    }
    try {
      await src.addToPlaylist(playlistId, trackIds);
      await this.refreshPlaylists();
      return true;
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
      return false;
    }
  }

  async removeFromPlaylist(playlistId: string, trackIds: string[]): Promise<boolean> {
    const src = this.getActiveSource();
    if (!src || !src.can('removeFromPlaylist') || trackIds.length === 0) {
      return false;
    }
    try {
      await src.removeFromPlaylist(playlistId, trackIds);
      await this.refreshPlaylists();
      return true;
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
      return false;
    }
  }

  // ==================== Playback Controls ====================

  async playTracks(tracks: Track[], startIndex: number, shuffled: boolean = false): Promise<void> {
    if (!this.engine || tracks.length === 0) {
      return;
    }
    await this.engine.playTracks(tracks, startIndex, shuffled);
  }

  async playTrack(track: Track): Promise<void> {
    if (!this.engine) {
      return;
    }
    await this.engine.playTrack(track);
  }

  playNextInQueue(track: Track): void {
    if (!this.engine) {
      return;
    }
    this.engine.playNextInQueue(track);
    this.showToast(I18n.t('player.playNext'));
  }

  enqueueTrack(track: Track): void {
    if (!this.engine) {
      return;
    }
    this.engine.enqueueTrack(track);
    this.showToast(I18n.t('player.addToQueue'));
  }

  removeFromQueue(orderIdx: number): void {
    if (this.engine) {
      this.engine.removeFromQueue(orderIdx);
    }
  }

  clearUpcoming(): void {
    if (this.engine) {
      this.engine.clearUpcoming();
    }
  }

  async jumpToQueue(orderIdx: number): Promise<void> {
    if (this.engine) {
      await this.engine.jumpToQueue(orderIdx);
    }
  }

  async togglePlayPause(): Promise<void> {
    if (this.engine) {
      await this.engine.togglePlayPause();
    }
  }

  async retryCurrentTrack(): Promise<void> {
    if (this.engine) {
      await this.engine.retryCurrentTrack();
    }
  }

  async nextTrack(): Promise<void> {
    if (this.engine) {
      await this.engine.next();
    }
  }

  async prevTrack(): Promise<void> {
    if (this.engine) {
      await this.engine.prev();
    }
  }

  async seekTo(ms: number): Promise<void> {
    if (this.engine) {
      await this.engine.seekTo(ms);
    }
  }

  toggleShuffle(): void {
    if (this.engine) {
      this.engine.toggleShuffle();
    }
  }

  cycleRepeat(): void {
    if (this.engine) {
      this.engine.cycleRepeat();
    }
  }

  private initSystemVolumeSync(): void {
    try {
      const manager = audio.getAudioManager().getVolumeManager();
      const group = manager.getVolumeGroupManagerSync(audio.DEFAULT_VOLUME_GROUP_ID);
      const minV = group.getMinVolumeSync(audio.AudioVolumeType.MEDIA);
      const maxV = group.getMaxVolumeSync(audio.AudioVolumeType.MEDIA);
      const curV = group.getVolumeSync(audio.AudioVolumeType.MEDIA);
      if (maxV > minV) {
        this.systemVolumeMin = minV;
        this.systemVolumeMax = maxV;
        this.systemVolumeLevel = Math.max(minV, Math.min(maxV, curV));
        this.systemVolumeActive = true;
        this.audioVolumeManager = manager;
        if (this.engine) {
          this.engine.setUseSystemVolume(true);
        }
        const norm = (this.systemVolumeLevel - minV) / (maxV - minV);
        const synced = cloneSettings(this.settings);
        synced.volume = Math.max(0, Math.min(1, norm));
        this.settings = synced;

        const cb: (event: audio.VolumeEvent) => void = (event: audio.VolumeEvent) => {
          if (this.destroyed || !event || event.volumeType !== audio.AudioVolumeType.MEDIA) {
            return;
          }
          const level = Math.max(this.systemVolumeMin, Math.min(this.systemVolumeMax, event.volume));
          this.systemVolumeLevel = level;
          const range = this.systemVolumeMax - this.systemVolumeMin;
          if (range > 0) {
            const nextNorm = Math.max(0, Math.min(1, (level - this.systemVolumeMin) / range));
            if (Math.abs(nextNorm - this.settings.volume) > 0.005) {
              const nextSettings = cloneSettings(this.settings);
              nextSettings.volume = nextNorm;
              this.settings = nextSettings;
            }
          }
          // Clear panel prop on next tick so sliding back to the same level later always fires an update
          if (this.volumePanelResetTimer !== -1) {
            clearTimeout(this.volumePanelResetTimer);
          }
          this.volumePanelResetTimer = setTimeout(() => {
            this.volumePanelResetTimer = -1;
            if (!this.destroyed) {
              this.systemVolumePanelLevel = undefined;
            }
          }, 0);
        };
        this.volumeChangeCallback = cb;
        manager.on('volumeChange', cb);
      }
    } catch (_) {
      this.systemVolumeActive = false;
      if (this.engine) {
        this.engine.setUseSystemVolume(false);
      }
    }
  }

  setVolume(vol: number, persist: boolean = true): void {
    const clamped = Math.max(0, Math.min(1, Number.isFinite(vol) ? vol : 0.85));
    const isRemote = this.engine !== null && this.engine.isRemoteMode();
    if (this.engine) {
      this.engine.setVolume(clamped);
    }
    const nextSettings = cloneSettings(this.settings);
    nextSettings.volume = clamped;
    this.settings = nextSettings;
    if (this.systemVolumeActive && !isRemote) {
      const range = this.systemVolumeMax - this.systemVolumeMin;
      if (range > 0) {
        const targetLevel = Math.max(
          this.systemVolumeMin,
          Math.min(this.systemVolumeMax, Math.round(this.systemVolumeMin + clamped * range))
        );
        if (targetLevel !== this.systemVolumeLevel || persist) {
          this.systemVolumeLevel = targetLevel;
          this.systemVolumePanelLevel = targetLevel;
        }
      }
      return;
    }
    if (!persist) {
      return;
    }
    if (this.volumePersistTimer !== -1) {
      clearTimeout(this.volumePersistTimer);
    }
    this.volumePersistTimer = setTimeout(() => {
      this.volumePersistTimer = -1;
      if (!this.destroyed && this.settingsStore) {
        this.settingsStore.save(this.settings);
      }
    }, VOLUME_PERSIST_DEBOUNCE_MS);
  }

  async startRadio(station: Station): Promise<void> {
    const src = this.getActiveSource();
    if (!src || !this.engine || !src.can('stationNext')) {
      return;
    }
    await this.engine.startRadio(src, station);
  }

  openNowPlaying(): void {
    if (this.currentTrack !== null) {
      this.nowPlayingOpen = true;
    }
  }

  closeNowPlaying(): void {
    this.nowPlayingOpen = false;
  }

  // ==================== Comments ====================

  async loadComments(reset: boolean = false, silent: boolean = false): Promise<void> {
    const track = this.currentTrack;
    if (!track || (!reset && this.commentsLoading)) {
      return;
    }
    const src = this.getSource(track.source);
    if (!src || !src.can('comments')) {
      return;
    }
    if (reset) {
      this.commentsOffset = 0;
    }
    const seq = ++this.commentsSeq;
    this.commentsLoading = true;
    const trackId = track.id;
    const sourceId = track.source;
    const offset = this.commentsOffset;
    try {
      const page = await src.comments(trackId, offset);
      if (seq !== this.commentsSeq || !this.currentTrack ||
          this.currentTrack.id !== trackId || this.currentTrack.source !== sourceId) {
        return;
      }
      if (reset) {
        this.trackComments = page.comments.slice();
      } else {
        const merged = this.trackComments.slice();
        for (let i = 0; i < page.comments.length; i++) {
          merged.push(page.comments[i]);
        }
        this.trackComments = merged;
      }
      this.trackCommentsTotal = page.total;
      this.trackCommentsMore = page.more;
      this.commentsOffset = this.trackComments.length;
    } catch (err) {
      const msg = formatErrorMessage(err as Object);
      hilog.warn(APP_LOG_DOMAIN, APP_LOG_TAG, '[%{public}s] comments(%{public}s, %{public}d): %{public}s',
        sourceId, trackId, offset, msg);
      if (!silent) {
        throw new Error(msg);
      }
    } finally {
      if (seq === this.commentsSeq) {
        this.commentsLoading = false;
      }
    }
  }

  async likeComment(comment: Comment): Promise<void> {
    const track = this.currentTrack;
    if (!track) {
      return;
    }
    const src = this.getSource(track.source);
    if (!src || !src.can('likeComment')) {
      return;
    }
    const nextLiked = !comment.liked;
    this.updateCommentLikedLocal(comment.id, nextLiked);
    try {
      await src.likeComment(track.id, comment.id, nextLiked);
    } catch (err) {
      this.updateCommentLikedLocal(comment.id, !nextLiked);
      this.showToast(err instanceof Error ? err.message : String(err));
    }
  }

  private updateCommentLikedLocal(commentId: string, liked: boolean): void {
    const next: Comment[] = [];
    for (let i = 0; i < this.trackComments.length; i++) {
      const c = this.trackComments[i];
      if (c.id === commentId) {
        next.push({
          id: c.id,
          author: c.author,
          avatarUrl: c.avatarUrl,
          text: c.text,
          time: c.time,
          likes: Math.max(0, c.likes + (liked ? 1 : -1)),
          liked: liked
        });
      } else {
        next.push(c);
      }
    }
    this.trackComments = next;
  }

  async postComment(text: string): Promise<void> {
    const trimmed = text.trim();
    const track = this.currentTrack;
    if (!track || trimmed.length === 0) {
      return;
    }
    const src = this.getSource(track.source);
    if (!src || !src.can('postComment')) {
      return;
    }
    try {
      const created = await src.postComment(track.id, trimmed);
      if (!this.currentTrack || this.currentTrack.id !== track.id || this.currentTrack.source !== track.source) {
        return;
      }
      const next: Comment[] = [created];
      for (let i = 0; i < this.trackComments.length; i++) {
        next.push(this.trackComments[i]);
      }
      this.trackComments = next;
      this.trackCommentsTotal = this.trackCommentsTotal + 1;
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    }
  }

  // ==================== Auth & Plugins ====================

  private handlePluginSignInPrompt(pluginId: string, prompt: SignInPrompt): void {
    if (this.activeSignInPluginId.length > 0 && this.activeSignInPluginId !== pluginId) {
      return;
    }
    const src = this.getSource(pluginId);
    this.signInModal = {
      visible: true,
      pluginId: pluginId,
      pluginName: src ? src.info().name : pluginId,
      qr: prompt.qr || '',
      text: prompt.text || '',
      error: '',
      busy: true
    };
  }

  private openWebSignInPromise(pluginId: string, opts: WebSignInOptions): Promise<string> {
    if (this.pendingWebSignInReject !== null) {
      this.pendingWebSignInReject(new Error('Superseded by new sign-in request'));
      this.pendingWebSignInResolve = null;
      this.pendingWebSignInReject = null;
    }
    // Hide the generic loading dialog while the interactive WebView sign-in sheet is open
    if (this.signInModal.visible && this.signInModal.pluginId === pluginId && this.signInModal.qr.length === 0) {
      this.signInModal = createEmptySignInModal();
    }
    const effectiveCookiesOf = opts.cookiesOf && opts.cookiesOf.trim().length > 0
      ? opts.cookiesOf.trim()
      : opts.url;
    return new Promise<string>((resolve, reject) => {
      this.pendingWebSignInResolve = resolve;
      this.pendingWebSignInReject = reject;
      this.webSignInModal = {
        visible: true,
        pluginId: pluginId,
        url: opts.url,
        cookiesOf: effectiveCookiesOf,
        until: opts.until ? opts.until.slice() : [],
        userAgent: opts.userAgent || '',
        redirectPrefix: opts.redirectPrefix || ''
      };
    });
  }

  async startSignIn(pluginId?: string): Promise<void> {
    const targetId = pluginId && pluginId.length > 0 ? pluginId : this.activeSourceId;
    const src = this.getSource(targetId);
    if (!src || !src.can('signIn')) {
      return;
    }
    const seq = ++this.signInSeq;
    this.activeSignInPluginId = targetId;
    this.signInModal = {
      visible: true,
      pluginId: targetId,
      pluginName: src.info().name,
      qr: '',
      text: I18n.t('common.loading'),
      error: '',
      busy: true
    };
    try {
      const acc = await src.signIn();
      if (seq !== this.signInSeq) {
        return;
      }
      this.activeSignInPluginId = '';
      this.signInModal = createEmptySignInModal();
      const nextPSeq = (this.pluginAccountSeqMap.get(targetId) ?? 0) + 1;
      this.pluginAccountSeqMap.set(targetId, nextPSeq);
      this.setPluginAccountEntry(targetId, acc);
      if (this.activeSourceId === targetId) {
        this.account = acc;
        this.needsSignIn = false;
        this.homeCache.delete(targetId);
        await Promise.all([
          this.refreshHome(true),
          this.refreshPlaylists(),
          this.refreshRecent()
        ]);
      }
      this.showToast(acc.name.length > 0 ? `${I18n.t('account.signIn')}: ${acc.name}` : I18n.t('common.done'));
    } catch (err) {
      if (seq !== this.signInSeq) {
        return;
      }
      this.activeSignInPluginId = '';
      const msg = err instanceof Error ? err.message : String(err);
      this.signInModal = {
        visible: true,
        pluginId: targetId,
        pluginName: src.info().name,
        qr: this.signInModal.qr,
        text: this.signInModal.text,
        error: msg,
        busy: false
      };
    }
  }

  cancelSignIn(): void {
    this.signInSeq++;
    this.activeSignInPluginId = '';
    this.signInModal = createEmptySignInModal();
    this.cancelWebSignIn('Cancelled');
  }

  completeWebSignIn(cookie: string): void {
    const resolve = this.pendingWebSignInResolve;
    const completedPlugin = this.webSignInModal.pluginId;
    const isRedirect = this.webSignInModal.redirectPrefix.length > 0;
    this.pendingWebSignInResolve = null;
    this.pendingWebSignInReject = null;
    this.webSignInModal = createEmptyWebSignInModal();
    if (isRedirect && completedPlugin.length > 0 && this.activeSignInPluginId === completedPlugin) {
      const src = this.getSource(completedPlugin);
      this.signInModal = {
        visible: true,
        pluginId: completedPlugin,
        pluginName: src ? src.info().name : '',
        qr: '',
        text: I18n.t('common.loading'),
        error: '',
        busy: true
      };
    }
    if (resolve !== null) {
      resolve(cookie);
    }
  }

  cancelWebSignIn(reason?: string): void {
    const reject = this.pendingWebSignInReject;
    const cancelledPlugin = this.webSignInModal.pluginId;
    this.pendingWebSignInResolve = null;
    this.pendingWebSignInReject = null;
    this.webSignInModal = createEmptyWebSignInModal();
    // Dismiss the companion sign-in modal & bump seq so user cancellation never leaves a stale error/spinner
    if (cancelledPlugin.length > 0 &&
        (this.activeSignInPluginId === cancelledPlugin || this.signInModal.pluginId === cancelledPlugin)) {
      this.signInSeq++;
      this.activeSignInPluginId = '';
      this.signInModal = createEmptySignInModal();
    }
    if (reject !== null) {
      reject(new Error(reason && reason.length > 0 ? reason : 'Sign-in cancelled'));
    }
  }

  async signOutPlugin(pluginId: string): Promise<void> {
    const src = this.getSource(pluginId);
    if (!src || !src.can('signOut')) {
      return;
    }
    try {
      await src.signOut();
      this.homeCache.delete(pluginId);
      const nextPSeq = (this.pluginAccountSeqMap.get(pluginId) ?? 0) + 1;
      this.pluginAccountSeqMap.set(pluginId, nextPSeq);
      this.setPluginAccountEntry(pluginId, null);
      if (pluginId === this.activeSourceId) {
        this.account = null;
        this.myPlaylists = [];
        this.savedPlaylists = [];
        this.recentTracks = [];
        await this.refreshHome(true);
      }
      this.showToast(I18n.t('account.signOut'));
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    }
  }

  async signOutActive(): Promise<void> {
    await this.signOutPlugin(this.activeSourceId);
  }

  async searchCommunityPlugins(
    query: string,
    page: number,
    forceRefresh: boolean = false
  ): Promise<CommunitySearchPage> {
    if (!this.pluginManager) {
      return { items: [], total: 0, more: false };
    }
    return await this.pluginManager.searchCommunity(query, page, forceRefresh);
  }

  async startInstallRepo(repoInput: string): Promise<void> {
    const trimmed = repoInput.trim();
    if (!this.pluginManager || trimmed.length === 0) {
      return;
    }
    if (this.installModal.pending) {
      try {
        this.pluginManager.cancelInstall(this.installModal.pending);
      } catch (_) {
        // Ignore
      }
    }
    const seq = ++this.installSeq;
    this.installModal = {
      visible: false,
      pending: null,
      installing: true,
      error: ''
    };
    try {
      const pending: PendingPluginInstall = await this.pluginManager.prepareInstallFromRepo(trimmed);
      if (seq !== this.installSeq) {
        this.pluginManager.cancelInstall(pending);
        return;
      }
      this.installModal = {
        visible: true,
        pending: pending,
        installing: false,
        error: ''
      };
    } catch (err) {
      if (seq !== this.installSeq) {
        return;
      }
      this.installModal = createEmptyInstallModal();
      this.showToast(formatErrorMessage(err as Object));
    }
  }

  async startInstallLocalZip(): Promise<void> {
    if (!this.pluginManager || !this.context) {
      return;
    }
    let pickedUri = '';
    try {
      const docPicker = new picker.DocumentViewPicker(this.context);
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = ['.zip'];
      const uris = await docPicker.select(opts);
      if (!uris || uris.length === 0) {
        return;
      }
      pickedUri = uris[0];
    } catch (_) {
      return;
    }

    if (this.installModal.pending) {
      try {
        this.pluginManager.cancelInstall(this.installModal.pending);
      } catch (_) {
        // Ignore
      }
    }
    const seq = ++this.installSeq;
    this.installModal = {
      visible: false,
      pending: null,
      installing: true,
      error: ''
    };

    const tmpZipPath = `${this.context.cacheDir}/plugin-import-${Date.now()}.zip`;
    let srcFile: fs.File | null = null;
    let dstFile: fs.File | null = null;
    try {
      try {
        srcFile = fs.openSync(pickedUri, fs.OpenMode.READ_ONLY);
        dstFile = fs.openSync(tmpZipPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
        await fs.copyFile(srcFile.fd, dstFile.fd);
      } catch (err) {
        if (seq === this.installSeq) {
          this.installModal = createEmptyInstallModal();
          this.showToast(formatErrorMessage(err as Object));
        }
        return;
      } finally {
        if (srcFile !== null) {
          try {
            fs.closeSync(srcFile);
          } catch (_) {
            // Ignore
          }
          srcFile = null;
        }
        if (dstFile !== null) {
          try {
            fs.closeSync(dstFile);
          } catch (_) {
            // Ignore
          }
          dstFile = null;
        }
      }

      const pending = await this.pluginManager.prepareInstallFromZip(tmpZipPath);
      if (seq !== this.installSeq) {
        this.pluginManager.cancelInstall(pending);
        return;
      }
      this.installModal = {
        visible: true,
        pending: pending,
        installing: false,
        error: ''
      };
    } catch (err) {
      if (seq !== this.installSeq) {
        return;
      }
      this.installModal = createEmptyInstallModal();
      this.showToast(formatErrorMessage(err as Object));
    } finally {
      try {
        if (fs.accessSync(tmpZipPath)) {
          fs.unlinkSync(tmpZipPath);
        }
      } catch (_) {
        // Ignore temp zip cleanup error
      }
    }
  }

  async confirmPendingInstall(): Promise<void> {
    if (this.installModal.installing || !this.installModal.pending || !this.pluginManager) {
      return;
    }
    const pending = this.installModal.pending;
    this.installModal = {
      visible: true,
      pending: pending,
      installing: true,
      error: ''
    };
    try {
      const installed = await this.pluginManager.confirmInstall(pending);
      const nextSettings = cloneSettings(this.settings);
      // Remove from disabled list & clear pending update badge
      const nextDisabled: string[] = [];
      for (let i = 0; i < nextSettings.disabledPlugins.length; i++) {
        if (nextSettings.disabledPlugins[i] !== installed.id) {
          nextDisabled.push(nextSettings.disabledPlugins[i]);
        }
      }
      nextSettings.disabledPlugins = nextDisabled;
      const nextUpdates: Record<string, string> = {};
      const uKeys = Object.keys(nextSettings.pluginUpdates);
      for (let i = 0; i < uKeys.length; i++) {
        if (uKeys[i] !== installed.id) {
          nextUpdates[uKeys[i]] = nextSettings.pluginUpdates[uKeys[i]];
        }
      }
      nextSettings.pluginUpdates = nextUpdates;
      this.commitSettings(nextSettings);
      this.pluginManager.setDisabledIds(nextSettings.disabledPlugins);

      const wasActive = this.activeSourceId === installed.id;
      this.installModal = createEmptyInstallModal();
      this.homeCache.delete(installed.id);
      this.rebuildSourcesList();
      this.showToast(`${installed.info().name} ${I18n.t('common.done')}`);
      if (!pending.isUpdate || wasActive) {
        await this.switchSource(installed.id);
      } else if (installed.can('account')) {
        await this.refreshPluginAccount(installed.id);
      }
    } catch (err) {
      this.installModal = {
        visible: true,
        pending: pending,
        installing: false,
        error: err instanceof Error ? err.message : String(err)
      };
    }
  }

  cancelPendingInstall(): void {
    this.installSeq++;
    if (this.pluginManager && this.installModal.pending) {
      try {
        this.pluginManager.cancelInstall(this.installModal.pending);
      } catch (_) {
        // Ignore
      }
    }
    this.installModal = createEmptyInstallModal();
  }

  openConfirmModal(
    title: string,
    message: string,
    confirmLabel: string,
    onConfirm: () => Promise<void> | void,
    icon: 'trash' | 'signOut' | 'warning' = 'trash',
    destructive: boolean = true,
    cancelLabel: string = ''
  ): void {
    this.confirmSeq++;
    this.confirmModal = {
      visible: true,
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel.length > 0 ? cancelLabel : I18n.t('common.cancel'),
      icon: icon,
      destructive: destructive,
      busy: false,
      onConfirm: onConfirm
    };
  }

  dismissConfirmModal(): void {
    if (this.confirmModal.busy) {
      return;
    }
    this.confirmSeq++;
    this.confirmModal = createEmptyConfirmModal();
  }

  async acceptConfirmModal(): Promise<void> {
    if (!this.confirmModal.visible || this.confirmModal.busy) {
      return;
    }
    const action = this.confirmModal.onConfirm;
    if (action === null) {
      this.confirmModal = createEmptyConfirmModal();
      return;
    }
    const seq = this.confirmSeq;
    this.confirmModal = {
      visible: true,
      title: this.confirmModal.title,
      message: this.confirmModal.message,
      confirmLabel: this.confirmModal.confirmLabel,
      cancelLabel: this.confirmModal.cancelLabel,
      icon: this.confirmModal.icon,
      destructive: this.confirmModal.destructive,
      busy: true,
      onConfirm: action
    };
    try {
      await action();
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    } finally {
      if (seq === this.confirmSeq) {
        this.confirmModal = createEmptyConfirmModal();
      }
    }
  }

  async togglePluginEnabled(pluginId: string): Promise<void> {
    if (!this.pluginManager || pluginId === 'local') {
      return;
    }
    const targetPlugin = this.pluginManager.getPlugin(pluginId);
    if (targetPlugin !== undefined &&
        !analyzeProcessCompatibility(targetPlugin.manifest.permissions.process).supported) {
      this.showToast(this.language === 'zh-CN'
        ? '该插件依赖桌面本地程序，暂不支持在手机端运行，请卸载'
        : 'This plugin requires desktop binaries and cannot run on mobile. Please uninstall it.');
      this.rebuildSourcesList();
      return;
    }
    const nextSettings = cloneSettings(this.settings);
    const idx = nextSettings.disabledPlugins.indexOf(pluginId);
    const enabling = idx >= 0;
    if (enabling) {
      nextSettings.disabledPlugins.splice(idx, 1);
    } else {
      nextSettings.disabledPlugins.push(pluginId);
    }
    this.commitSettings(nextSettings);
    this.pluginManager.setDisabledIds(nextSettings.disabledPlugins);
    this.rebuildSourcesList();

    if (enabling) {
      this.refreshPluginAccount(pluginId).catch(() => {
        // Non-blocking
      });
    } else {
      this.homeCache.delete(pluginId);
      if (this.activeSignInPluginId === pluginId ||
          this.signInModal.pluginId === pluginId ||
          this.webSignInModal.pluginId === pluginId) {
        this.cancelSignIn();
      }
      if (this.activeSourceId === pluginId) {
        const fallback = this.pickInitialSourceId('');
        await this.switchSource(fallback);
      }
    }
  }

  async removePlugin(pluginId: string): Promise<void> {
    if (!this.pluginManager || pluginId === 'local') {
      return;
    }
    try {
      if (this.activeSignInPluginId === pluginId ||
          this.signInModal.pluginId === pluginId ||
          this.webSignInModal.pluginId === pluginId) {
        this.cancelSignIn();
      }
      await this.pluginManager.removePlugin(pluginId);
      this.homeCache.delete(pluginId);
      this.pluginAccountSeqMap.delete(pluginId);
      this.setPluginAccountEntry(pluginId, null, true);
      const nextSettings = cloneSettings(this.settings);
      const filtered: string[] = [];
      for (let i = 0; i < nextSettings.disabledPlugins.length; i++) {
        if (nextSettings.disabledPlugins[i] !== pluginId) {
          filtered.push(nextSettings.disabledPlugins[i]);
        }
      }
      nextSettings.disabledPlugins = filtered;
      const nextUpdates: Record<string, string> = {};
      const uKeys = Object.keys(nextSettings.pluginUpdates);
      for (let i = 0; i < uKeys.length; i++) {
        if (uKeys[i] !== pluginId) {
          nextUpdates[uKeys[i]] = nextSettings.pluginUpdates[uKeys[i]];
        }
      }
      nextSettings.pluginUpdates = nextUpdates;
      this.commitSettings(nextSettings);
      this.rebuildSourcesList();

      if (this.activeSourceId === pluginId) {
        await this.switchSource(this.pickInitialSourceId(''));
      }
      this.showToast(I18n.t('common.done'));
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    }
  }

  async checkPluginUpdates(): Promise<void> {
    if (!this.pluginManager) {
      return;
    }
    try {
      const updates = await this.pluginManager.checkUpdates();
      const nextSettings = cloneSettings(this.settings);
      nextSettings.pluginsCheckedAt = Date.now();
      nextSettings.pluginUpdates = cloneRecordString(updates);
      this.commitSettings(nextSettings);
      this.rebuildSourcesList();
    } catch (_) {
      // Non-fatal
    }
  }

  getPluginSetting(pluginId: string, key: string): string {
    const src = this.getSource(pluginId);
    if (!src) {
      return '';
    }
    return src.getSetting(key);
  }

  async setPluginSetting(pluginId: string, key: string, value: string): Promise<void> {
    const src = this.getSource(pluginId);
    if (!src) {
      return;
    }
    await src.setSetting(key, value);
    this.homeCache.delete(pluginId);
    if (key === 'quality' && this.songCache) {
      this.songCache.clearSource(pluginId);
      this.cacheSizeBytes = this.songCache.getCacheSizeBytes();
    }
    if (this.activeSourceId === pluginId) {
      this.needsSetup = false;
      this.setupReason = '';
      await Promise.all([
        this.refreshAccount(),
        this.refreshHome(true),
        this.refreshPlaylists()
      ]);
    } else if (src.can('account')) {
      this.refreshPluginAccount(pluginId).catch(() => {
        // Non-blocking account check after inactive plugin setting update
      });
    }
  }

  async importLocalAudio(): Promise<void> {
    if (!this.localSource || !this.context) {
      return;
    }
    try {
      const count = await this.localSource.importAudioFiles(this.context);
      this.localStorageBytes = this.localSource.getStorageSizeBytes();
      if (count > 0) {
        this.homeCache.delete('local');
        this.showToast(`+${count} ${I18n.t('common.tracksCount')}`);
        if (this.activeSourceId === 'local') {
          await this.refreshHome(true);
        } else {
          await this.switchSource('local');
        }
      }
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    }
  }

  async removeLocalTrack(trackId: string): Promise<void> {
    if (!this.localSource || trackId.length === 0) {
      return;
    }
    try {
      const removed = await this.localSource.removeTrack(trackId);
      this.localStorageBytes = this.localSource.getStorageSizeBytes();
      if (!removed) {
        return;
      }
      const clearedLike: Record<string, boolean> = {};
      clearedLike[trackId] = false;
      this.mergeLikedMap('local', clearedLike);
      this.homeCache.delete('local');
      if (this.activeSourceId === 'local') {
        await Promise.all([
          this.refreshHome(true),
          this.refreshPlaylists(),
          this.refreshRecent()
        ]);
      }
      this.showToast(I18n.t('player.remove'));
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    }
  }

  async clearLocalMusic(): Promise<void> {
    if (!this.localSource) {
      return;
    }
    try {
      await this.localSource.clearAllTracks();
      this.localStorageBytes = this.localSource.getStorageSizeBytes();
      const nextLiked: Record<string, boolean> = {};
      const keys = Object.keys(this.likedMap);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        if (!k.startsWith('local:')) {
          nextLiked[k] = this.likedMap[k];
        }
      }
      this.likedMap = nextLiked;
      this.homeCache.delete('local');
      if (this.activeSourceId === 'local') {
        await Promise.all([
          this.refreshHome(true),
          this.refreshPlaylists(),
          this.refreshRecent()
        ]);
      }
      this.showToast(I18n.t('common.done'));
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    }
  }

  // ==================== Settings Updates ====================

  private commitSettings(next: AppSettings): void {
    this.settings = next;
    if (this.settingsStore) {
      this.settingsStore.save(next);
    }
  }

  private applyAppearance(mode: AppearanceMode): void {
    if (mode === 'dark') {
      this.isDark = true;
    } else if (mode === 'light') {
      this.isDark = false;
    } else if (this.context) {
      this.isDark = this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    } else {
      this.isDark = false;
    }

    if (this.context) {
      try {
        const appCtx = this.context.getApplicationContext();
        if (mode === 'dark') {
          appCtx.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
        } else if (mode === 'light') {
          appCtx.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
        } else {
          appCtx.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
        }
      } catch (_) {
        // Non-fatal in previewer
      }
    }
  }

  updateAppearance(mode: AppearanceMode): void {
    const next = cloneSettings(this.settings);
    next.appearance = mode;
    this.commitSettings(next);
    this.applyAppearance(mode);
  }

  updateLanguage(lang: string): void {
    const next = cloneSettings(this.settings);
    next.language = lang;
    this.commitSettings(next);
    I18n.setLanguage(lang);
    this.language = I18n.language();
    if (this.pluginManager) {
      this.pluginManager.setLanguage(this.language);
    }
    this.rebuildSourcesList();
  }

  updateQuality(quality: AudioQuality): void {
    const next = cloneSettings(this.settings);
    next.quality = quality;
    this.commitSettings(next);
    if (this.engine) {
      this.engine.setQuality(quality);
    }
  }

  updatePlayerStyle(style: PlayerStyle): void {
    const next = cloneSettings(this.settings);
    next.playerStyle = style;
    this.commitSettings(next);
  }

  updateStageStyle(style: StageStyle): void {
    const next = cloneSettings(this.settings);
    next.stageStyle = style;
    this.commitSettings(next);
  }

  updateNormalize(on: boolean): void {
    const next = cloneSettings(this.settings);
    next.normalize = on;
    this.commitSettings(next);
    if (this.engine) {
      this.engine.setNormalize(on);
    }
  }

  updateHotComments(on: boolean): void {
    const next = cloneSettings(this.settings);
    next.hotComments = on;
    this.commitSettings(next);
  }

  updateReduceMotion(on: boolean): void {
    const next = cloneSettings(this.settings);
    next.reduceMotion = on;
    this.commitSettings(next);
  }

  updateCacheLimit(mb: number): void {
    const next = cloneSettings(this.settings);
    next.cacheMB = mb >= 0 ? mb : 0;
    this.commitSettings(next);
    if (this.engine) {
      this.engine.setCacheLimit(next.cacheMB);
    }
  }

  clearSongCache(): void {
    if (this.songCache) {
      this.songCache.clearAll();
      this.cacheSizeBytes = this.songCache.getCacheSizeBytes();
    }
    this.showToast(I18n.t('settings.clearCache'));
  }

  addSearchHistory(query: string): void {
    const trimmed = query.trim();
    if (trimmed.length === 0) {
      return;
    }
    const next = cloneSettings(this.settings);
    const list: string[] = [trimmed];
    for (let i = 0; i < next.searchHistory.length && list.length < MAX_SEARCH_HISTORY; i++) {
      if (next.searchHistory[i] !== trimmed) {
        list.push(next.searchHistory[i]);
      }
    }
    next.searchHistory = list;
    this.commitSettings(next);
  }

  clearSearchHistory(): void {
    const next = cloneSettings(this.settings);
    next.searchHistory = [];
    this.commitSettings(next);
  }

  destroy(): void {
    this.destroyed = true;
    if (this.toastTimer !== -1) {
      clearTimeout(this.toastTimer);
      this.toastTimer = -1;
    }
    if (this.storageScanTimer !== -1) {
      clearTimeout(this.storageScanTimer);
      this.storageScanTimer = -1;
    }
    if (this.homeSnapshotTimer !== -1) {
      clearTimeout(this.homeSnapshotTimer);
      this.homeSnapshotTimer = -1;
    }
    if (this.idleEvictTimer !== -1) {
      clearInterval(this.idleEvictTimer);
      this.idleEvictTimer = -1;
    }
    if (this.postRefreshEvictTimer !== -1) {
      clearTimeout(this.postRefreshEvictTimer);
      this.postRefreshEvictTimer = -1;
    }
    if (this.accountsPersistTimer !== -1) {
      clearTimeout(this.accountsPersistTimer);
      this.accountsPersistTimer = -1;
      this.persistPluginAccountsSync();
    }
    if (this.sourceLibraryTimer !== -1) {
      clearTimeout(this.sourceLibraryTimer);
      this.sourceLibraryTimer = -1;
    }
    let needSaveSettings = false;
    if (this.settingsPersistTimer !== -1) {
      clearTimeout(this.settingsPersistTimer);
      this.settingsPersistTimer = -1;
      needSaveSettings = true;
    }
    if (this.volumePersistTimer !== -1) {
      clearTimeout(this.volumePersistTimer);
      this.volumePersistTimer = -1;
      needSaveSettings = true;
    }
    if (needSaveSettings && this.settingsStore) {
      this.settingsStore.save(this.settings);
    }
    if (this.volumePanelResetTimer !== -1) {
      clearTimeout(this.volumePanelResetTimer);
      this.volumePanelResetTimer = -1;
    }
    if (this.audioVolumeManager !== null && this.volumeChangeCallback !== null) {
      try {
        this.audioVolumeManager.off('volumeChange', this.volumeChangeCallback);
      } catch (_) {
        // Ignore unsubscribe error
      }
      this.volumeChangeCallback = null;
      this.audioVolumeManager = null;
    }
    this.systemVolumeActive = false;
    this.systemVolumePanelLevel = undefined;
    this.cancelWebSignIn('Destroyed');
    if (this.engine) {
      this.engine.destroy();
      this.engine = null;
    }
    if (this.songCache) {
      this.songCache.destroy();
      this.songCache = null;
    }
    if (this.pluginManager) {
      this.pluginManager.closeAll();
      this.pluginManager = null;
    }
    if (this.localSource) {
      this.localSource.close();
      this.localSource = null;
    }
    this.homeCache.clear();
    this.likeSeqMap.clear();
    this.pluginAccountSeqMap.clear();
    this.likedMap = {};
    this.fastInitialized = false;
    this.initialized = false;
    this.storageScanned = false;
  }
}
