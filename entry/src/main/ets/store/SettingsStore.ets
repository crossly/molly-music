import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AppSettings,
  AppearanceMode,
  AudioQuality,
  PlayerStyle,
  StageStyle,
  createDefaultSettings
} from '../model/MusicModels';

const MAX_SETTINGS_FILE_BYTES: number = 1024 * 1024;

export class SettingsStore {
  private readonly path: string;

  constructor(filesDir: string) {
    this.path = `${filesDir}/settings.json`;
  }

  load(): AppSettings {
    const defaults = createDefaultSettings();
    try {
      if (!fs.accessSync(this.path)) {
        return defaults;
      }
      const st = fs.statSync(this.path);
      if (st.size <= 0 || st.size > MAX_SETTINGS_FILE_BYTES) {
        return defaults;
      }
      const raw = fs.readTextSync(this.path);
      const parsed = JSON.parse(raw) as AppSettings;
      if (!parsed) {
        return defaults;
      }

      const updates: Record<string, string> = {};
      if (parsed.pluginUpdates) {
        const keys = Object.keys(parsed.pluginUpdates);
        for (let i = 0; i < keys.length; i++) {
          const k = keys[i];
          const v = parsed.pluginUpdates[k];
          if (typeof v === 'string') {
            updates[k] = v;
          }
        }
      }

      const quality: AudioQuality =
        parsed.quality === 'standard' || parsed.quality === 'high' || parsed.quality === 'lossless'
          ? parsed.quality
          : defaults.quality;
      const appearance: AppearanceMode =
        parsed.appearance === 'system' || parsed.appearance === 'light' || parsed.appearance === 'dark'
          ? parsed.appearance
          : defaults.appearance;
      const playerStyle: PlayerStyle =
        parsed.playerStyle === 'cover' || parsed.playerStyle === 'vinyl' || parsed.playerStyle === 'cassette'
          ? parsed.playerStyle
          : defaults.playerStyle;
      const stageStyle: StageStyle =
        parsed.stageStyle === 'flow' || parsed.stageStyle === 'steps' || parsed.stageStyle === 'tilt'
          ? parsed.stageStyle
          : defaults.stageStyle;

      const disabledPlugins: string[] = [];
      if (Array.isArray(parsed.disabledPlugins)) {
        for (let i = 0; i < parsed.disabledPlugins.length; i++) {
          const item = parsed.disabledPlugins[i];
          if (typeof item === 'string' && item.trim().length > 0 && disabledPlugins.indexOf(item.trim()) < 0) {
            disabledPlugins.push(item.trim());
          }
        }
      }

      const searchHistory: string[] = [];
      if (Array.isArray(parsed.searchHistory)) {
        for (let i = 0; i < parsed.searchHistory.length && searchHistory.length < 20; i++) {
          const item = parsed.searchHistory[i];
          if (typeof item === 'string' && item.trim().length > 0) {
            searchHistory.push(item.trim());
          }
        }
      }

      return {
        language: typeof parsed.language === 'string' ? parsed.language : defaults.language,
        activeSourceId: typeof parsed.activeSourceId === 'string' && parsed.activeSourceId.length > 0
          ? parsed.activeSourceId
          : defaults.activeSourceId,
        disabledPlugins: disabledPlugins,
        quality: quality,
        appearance: appearance,
        playerStyle: playerStyle,
        stageStyle: stageStyle,
        volume: typeof parsed.volume === 'number' && Number.isFinite(parsed.volume)
          ? Math.max(0, Math.min(1, parsed.volume))
          : defaults.volume,
        normalize: typeof parsed.normalize === 'boolean' ? parsed.normalize : defaults.normalize,
        hotComments: typeof parsed.hotComments === 'boolean' ? parsed.hotComments : defaults.hotComments,
        reduceMotion: typeof parsed.reduceMotion === 'boolean' ? parsed.reduceMotion : defaults.reduceMotion,
        cacheMB: typeof parsed.cacheMB === 'number' && Number.isFinite(parsed.cacheMB) && parsed.cacheMB >= 0
          ? parsed.cacheMB
          : defaults.cacheMB,
        searchHistory: searchHistory,
        pluginsCheckedAt: typeof parsed.pluginsCheckedAt === 'number' &&
          Number.isFinite(parsed.pluginsCheckedAt) && parsed.pluginsCheckedAt >= 0
          ? parsed.pluginsCheckedAt
          : 0,
        pluginUpdates: updates,
        remoteBridgeUrl: typeof parsed.remoteBridgeUrl === 'string' ? parsed.remoteBridgeUrl : defaults.remoteBridgeUrl,
        remoteBridgeToken: typeof parsed.remoteBridgeToken === 'string' ? parsed.remoteBridgeToken : defaults.remoteBridgeToken
      };
    } catch (_) {
      return defaults;
    }
  }

  save(settings: AppSettings): void {
    const tmp = `${this.path}.tmp`;
    try {
      const file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, JSON.stringify(settings));
      } finally {
        fs.closeSync(file);
      }
      fs.renameSync(tmp, this.path);
    } catch (err) {
      hilog.warn(
        0x0001,
        'SettingsStore',
        'Failed to save settings: %{public}s',
        err instanceof Error ? err.message : String(err)
      );
      try {
        if (fs.accessSync(tmp)) {
          fs.unlinkSync(tmp);
        }
      } catch (_e) {
        // Ignore cleanup error
      }
    }
  }
}
