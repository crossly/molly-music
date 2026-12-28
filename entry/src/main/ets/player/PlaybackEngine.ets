import { audio } from '@kit.AudioKit';
import { avSession } from '@kit.AVSessionKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AudioQuality,
  LyricLineData,
  LyricsData,
  MusicSource,
  ParsedLyrics,
  PlaybackSession,
  RemoteState,
  RepeatMode,
  Station,
  StreamInfo,
  Track,
  resolveQualityBadge
} from '../model/MusicModels';
import { AVSessionManager } from './AVSessionManager';
import { createEmptyParsedLyrics, parseLyrics } from './LyricsParser';
import { SongCache } from './SongCache';
import { YouTubeExtractor } from '../plugin/YouTubeExtractor';

export interface PlaybackSnapshot {
  currentTrack: Track | null;
  isPlaying: boolean;
  isBuffering: boolean;
  positionMs: number;
  positionAnchorWallMs: number;
  durationMs: number;
  playbackError: string;
  queue: Track[];
  queueOrder: number[];
  queueAt: number;
  shuffle: boolean;
  repeat: RepeatMode;
  radioName: string;
  currentQuality: string;
  isLossless: boolean;
  qualityLabel: string;
  isHiRes: boolean;
  isSpatial: boolean;
  isAudioVivid: boolean;
}

export interface PlaybackListener {
  onStateChanged: (snapshot: PlaybackSnapshot) => void;
  onPositionChanged?: (positionMs: number, durationMs: number) => void;
  onTrackChanged: (track: Track | null) => void;
  onLyricsLoaded: (track: Track, parsed: ParsedLyrics) => void;
  onCacheChanged: () => void;
  getSource: (id: string) => MusicSource | null;
  isTrackLiked: (track: Track | null) => boolean;
  onToggleFavorite: () => void;
}

const FADE_STEPS: number = 4;
const FADE_STEP_MS: number = 28;
const REMOTE_POLL_MS: number = 1000;
const REMOTE_IDLE_POLL_MS: number = 3000;
const CACHE_DELAY_MS: number = 2500;
const SESSION_SAVE_THROTTLE_MS: number = 15000;
const MAX_RADIO_QUEUE_SIZE: number = 200;
const MAX_RADIO_HISTORY: number = 50;
const LRCLIB_TIMEOUT_MS: number = 6000;
const LRCLIB_CACHE_MAX: number = 100;
const LRCLIB_USER_AGENT: string = 'MollyMusic-HarmonyOS/1.0 (https://github.com/molly-music)';

interface LrcLibResponse {
  syncedLyrics?: string | null;
  plainLyrics?: string | null;
  instrumental?: boolean;
}

interface PersistedPlaybackSession extends PlaybackSession {
  radioSourceId?: string;
  radioStationId?: string;
  radioName?: string;
}

export class PlaybackEngine {
  private readonly sessionPath: string;
  private readonly songCache: SongCache;
  private readonly avSession: AVSessionManager = new AVSessionManager();
  private readonly listener: PlaybackListener;

  private avPlayer: media.AVPlayer | null = null;
  private avPlayerState: media.AVPlayerState = 'idle';
  private ensureAvPlayerPromise: Promise<media.AVPlayer> | null = null;
  private openFileFd: number = -1;
  private pinnedCachePath: string = '';

  // Queue state
  private queue: Track[] = [];
  private order: number[] = [];
  private at: number = -1;
  private shuffle: boolean = false;
  private repeat: RepeatMode = RepeatMode.Off;

  // Radio state
  private radioSourceId: string = '';
  private radioStationId: string = '';
  private radioName: string = '';
  private radioRefilling: boolean = false;

  // Playback state
  private isPlaying: boolean = false;
  private isBuffering: boolean = false;
  private positionMs: number = 0;
  private positionAnchorWallMs: number = 0;
  private durationMs: number = 0;
  private playbackError: string = '';
  private currentQuality: string = '';
  private isLossless: boolean = false;
  private qualityLabel: string = '';
  private isHiRes: boolean = false;
  private isSpatial: boolean = false;
  private isAudioVivid: boolean = false;

  // Audio settings
  private quality: AudioQuality = 'high';
  private volume: number = 0.85;
  private useSystemVolume: boolean = false;
  private normalize: boolean = true;
  private cacheMB: number = 2048;
  private trackGain: number = 0;
  private trackPeak: number = 0;

  // Control coordination
  private loadSeq: number = 0;
  private reloadSeq: number = 0;
  private playStateSeq: number = 0;
  private isPausingFade: boolean = false;
  private interruptedForResume: boolean = false;
  private activePlayerLoadSeq: number = -1;
  private currentStreamUrl: string = '';
  private ytRecoveryAttemptedSeq: number = -1;
  private isRecoveringStream: boolean = false;
  private pendingAutoPlay: boolean = false;
  private lastRequestedAutoPlay: boolean = false;
  private pendingSeekMs: number = -1;
  private activeRemoteSourceId: string = '';
  private remoteQueue: Promise<void> = Promise.resolve();
  private remotePollTimer: number = -1;
  private remotePollSeq: number = 0;
  private pendingCacheTimer: number = -1;
  private fadeTimer: number = -1;
  private lastSessionSaveAt: number = 0;
  private sessionSaving: boolean = false;
  private sessionSavePending: boolean = false;
  private lastAvStateSyncAt: number = 0;
  private destroyed: boolean = false;
  private lrcLibCache: Map<string, LyricsData | null> = new Map<string, LyricsData | null>();

  constructor(filesDir: string, songCache: SongCache, listener: PlaybackListener) {
    this.sessionPath = `${filesDir}/session.json`;
    this.songCache = songCache;
    this.listener = listener;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    await this.avSession.init(context, {
      onPlay: () => {
        this.interruptedForResume = false;
        if (!this.isPlaying || (this.avPlayer !== null && this.avPlayerState !== 'playing' && this.activeRemoteSourceId.length === 0)) {
          this.resumeFromExternalControl().catch(() => {
            // Errors handled inside resumeFromExternalControl
          });
        }
      },
      onPause: () => {
        this.interruptedForResume = false;
        if (this.isPlaying || this.isBuffering || this.pendingAutoPlay || this.isPausingFade ||
            (this.avPlayer !== null && this.avPlayerState === 'playing')) {
          this.pauseFromExternalControl();
        } else {
          this.syncFavoriteState();
        }
      },
      onPlayNext: () => {
        this.interruptedForResume = false;
        this.next().catch(() => {
          // Errors handled inside next
        });
      },
      onPlayPrevious: () => {
        this.interruptedForResume = false;
        this.prev().catch(() => {
          // Errors handled inside prev
        });
      },
      onSeek: (ms: number) => {
        this.seekTo(ms).catch(() => {
          // Errors handled inside seekTo
        });
      },
      onToggleFavorite: () => {
        this.listener.onToggleFavorite();
      }
    });
    this.restoreSession();
  }

  configure(quality: AudioQuality, volume: number, normalize: boolean, cacheMB: number): void {
    this.quality = quality;
    this.volume = this.clamp01(volume);
    this.normalize = normalize;
    this.cacheMB = cacheMB;
    this.applyEffectiveVolume();
  }

  setQuality(quality: AudioQuality): void {
    this.quality = quality;
  }

  setNormalize(on: boolean): void {
    this.normalize = on;
    this.applyEffectiveVolume();
  }

  setCacheLimit(mb: number): void {
    this.cacheMB = mb;
  }

  setVolume(vol: number): void {
    this.volume = this.clamp01(vol);
    if (this.activeRemoteSourceId.length > 0) {
      const src = this.listener.getSource(this.activeRemoteSourceId);
      if (src) {
        const pct = Math.round(this.volume * 100);
        this.enqueueRemote(async () => {
          await src.remoteVolume(pct);
        });
      }
      return;
    }
    this.applyEffectiveVolume();
  }

  setUseSystemVolume(enabled: boolean): void {
    if (this.useSystemVolume === enabled) {
      return;
    }
    this.useSystemVolume = enabled;
    this.applyEffectiveVolume();
  }

  isRemoteMode(): boolean {
    return this.activeRemoteSourceId.length > 0;
  }

  syncFavoriteState(): void {
    const track = this.getCurrentTrack();
    this.avSession.updatePlaybackState(
      this.isPlaying,
      this.isBuffering,
      this.positionMs,
      this.listener.isTrackLiked(track),
      this.durationMs
    ).catch(() => {
      // Best-effort AVSession sync
    });
  }

  getCurrentTrack(): Track | null {
    if (this.at < 0 || this.at >= this.order.length) {
      return null;
    }
    const idx = this.order[this.at];
    if (idx < 0 || idx >= this.queue.length) {
      return null;
    }
    return this.queue[idx];
  }

  getSnapshot(): PlaybackSnapshot {
    return {
      currentTrack: this.getCurrentTrack(),
      isPlaying: this.isPlaying,
      isBuffering: this.isBuffering,
      positionMs: this.positionMs,
      positionAnchorWallMs: this.positionAnchorWallMs,
      durationMs: this.durationMs,
      playbackError: this.playbackError,
      queue: this.queue.slice(),
      queueOrder: this.order.slice(),
      queueAt: this.at,
      shuffle: this.shuffle,
      repeat: this.repeat,
      radioName: this.radioName,
      currentQuality: this.currentQuality,
      isLossless: this.isLossless,
      qualityLabel: this.qualityLabel,
      isHiRes: this.isHiRes,
      isSpatial: this.isSpatial,
      isAudioVivid: this.isAudioVivid
    };
  }

  private emitState(): void {
    this.listener.onStateChanged(this.getSnapshot());
  }

  private clamp01(v: number): number {
    if (!Number.isFinite(v)) {
      return 0.85;
    }
    if (v < 0) {
      return 0;
    }
    if (v > 1) {
      return 1;
    }
    return v;
  }

  private computeEffectiveVolume(): number {
    // When synced with HarmonyOS system hardware volume via AVVolumePanel,
    // avoid double-attenuating audio in AVPlayer (apply only ReplayGain normalization).
    const base = this.useSystemVolume ? 1.0 : (this.volume * this.volume);
    if (!this.normalize) {
      return this.clamp01(base);
    }
    let factor = 1.0;
    if (Number.isFinite(this.trackGain) && this.trackGain !== 0) {
      const gainDb = this.trackGain + 4.0;
      factor = Math.pow(10.0, gainDb / 20.0);
    }
    if (Number.isFinite(this.trackPeak) && this.trackPeak > 0) {
      const maxNoClip = 1.0 / this.trackPeak;
      if (factor > maxNoClip) {
        factor = maxNoClip;
      }
    }
    if (factor < 0.1) {
      factor = 0.1;
    } else if (factor > 2.0) {
      factor = 2.0;
    }
    return this.clamp01(base * factor);
  }

  private applyEffectiveVolume(): void {
    if (!this.avPlayer) {
      return;
    }
    if (this.avPlayerState === 'prepared' ||
        this.avPlayerState === 'playing' ||
        this.avPlayerState === 'paused' ||
        this.avPlayerState === 'completed') {
      try {
        this.avPlayer.setVolume(this.computeEffectiveVolume());
      } catch (_) {
        // Ignore transient player state error
      }
    }
  }

  private clearPendingCacheTimer(): void {
    if (this.pendingCacheTimer !== -1) {
      clearTimeout(this.pendingCacheTimer);
      this.pendingCacheTimer = -1;
    }
  }

  private clearFade(): void {
    if (this.fadeTimer !== -1) {
      clearInterval(this.fadeTimer);
      this.fadeTimer = -1;
    }
  }

  private fadeVolume(fromVol: number, toVol: number, onDone: () => void): void {
    this.clearFade();
    if (!this.avPlayer) {
      onDone();
      return;
    }
    let step = 0;
    this.fadeTimer = setInterval(() => {
      step++;
      const ratio = step / FADE_STEPS;
      const val = this.clamp01(fromVol + (toVol - fromVol) * ratio);
      try {
        if (this.avPlayer &&
            (this.avPlayerState === 'playing' || this.avPlayerState === 'prepared' || this.avPlayerState === 'paused')) {
          this.avPlayer.setVolume(val);
        }
      } catch (_) {
        // Ignore
      }
      if (step >= FADE_STEPS) {
        this.clearFade();
        onDone();
      }
    }, FADE_STEP_MS);
  }

  async playTracks(tracks: Track[], startIndex: number, shuffled: boolean = false): Promise<void> {
    if (tracks.length === 0) {
      return;
    }
    this.avSession.resetBackgroundRetry();
    this.clearRadio();
    this.queue = tracks.slice();
    const safeStart = Math.max(0, Math.min(startIndex, this.queue.length - 1));
    this.shuffle = shuffled;
    if (shuffled) {
      this.order = this.buildShuffledOrder(this.queue.length, safeStart);
      this.at = 0;
    } else {
      this.order = this.buildNaturalOrder(this.queue.length);
      this.at = safeStart;
    }
    await this.loadCurrentTrack(true, 0);
  }

  async playTrack(track: Track): Promise<void> {
    await this.playTracks([track], 0, false);
  }

  async startRadio(source: MusicSource, station: Station): Promise<void> {
    const seq = ++this.loadSeq;
    this.clearFade();
    this.stopRemotePolling();
    this.radioSourceId = source.id;
    this.radioStationId = station.id;
    this.radioName = station.name;
    this.radioRefilling = false;
    this.playbackError = '';
    this.isBuffering = true;
    this.isRecoveringStream = false;
    this.emitState();
    try {
      const batch = await source.stationNext(station.id);
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
      if (batch.length === 0) {
        this.isBuffering = false;
        this.playbackError = 'No tracks returned by radio station';
        this.emitState();
        return;
      }
      this.queue = batch.slice();
      this.shuffle = false;
      this.order = this.buildNaturalOrder(this.queue.length);
      this.at = 0;
      await this.loadCurrentTrack(true, 0);
    } catch (err) {
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
      this.isBuffering = false;
      this.playbackError = err instanceof Error ? err.message : String(err);
      this.emitState();
    }
  }

  private clearRadio(): void {
    this.radioSourceId = '';
    this.radioStationId = '';
    this.radioName = '';
    this.radioRefilling = false;
  }

  private async maybeRefillRadio(): Promise<void> {
    if (this.radioStationId.length === 0 || this.radioRefilling) {
      return;
    }
    const remaining = this.order.length - 1 - this.at;
    if (remaining > 2) {
      return;
    }
    const src = this.listener.getSource(this.radioSourceId);
    if (!src) {
      return;
    }
    this.radioRefilling = true;
    const stationId = this.radioStationId;
    try {
      const more = await src.stationNext(stationId);
      if (this.radioStationId !== stationId || more.length === 0) {
        return;
      }
      const existingIds = new Set<string>();
      const recentStart = Math.max(0, this.queue.length - 15);
      for (let i = recentStart; i < this.queue.length; i++) {
        existingIds.add(this.queue[i].id);
      }
      for (let i = 0; i < more.length; i++) {
        const t = more[i];
        if (existingIds.has(t.id)) {
          continue;
        }
        const newIdx = this.queue.length;
        this.queue.push(t);
        this.order.push(newIdx);
        existingIds.add(t.id);
      }
      // Trim older played radio tracks so memory stays bounded
      if (this.order.length > MAX_RADIO_QUEUE_SIZE) {
        const keepBefore = Math.min(this.at, MAX_RADIO_HISTORY);
        const dropCount = Math.max(0, this.at - keepBefore);
        if (dropCount > 0) {
          this.order = this.order.slice(dropCount);
          this.at -= dropCount;
          this.compactQueue();
        }
        if (this.order.length > MAX_RADIO_QUEUE_SIZE) {
          this.order = this.order.slice(0, MAX_RADIO_QUEUE_SIZE);
          this.compactQueue();
        }
      }
      this.emitState();
      this.saveSession(true);
    } catch (_) {
      // Retry on next track advance
    } finally {
      this.radioRefilling = false;
    }
  }

  playNextInQueue(track: Track): void {
    if (this.queue.length === 0 || this.at < 0) {
      this.playTrack(track).catch(() => {
        // Errors handled inside loadCurrentTrack
      });
      return;
    }
    const newIdx = this.queue.length;
    this.queue.push(track);
    this.order.splice(this.at + 1, 0, newIdx);
    this.emitState();
    this.saveSession(true);
  }

  enqueueTrack(track: Track): void {
    if (this.queue.length === 0 || this.at < 0) {
      this.playTrack(track).catch(() => {
        // Errors handled inside loadCurrentTrack
      });
      return;
    }
    const newIdx = this.queue.length;
    this.queue.push(track);
    this.order.push(newIdx);
    this.emitState();
    this.saveSession(true);
  }

  removeFromQueue(orderIdx: number): void {
    if (orderIdx < 0 || orderIdx >= this.order.length) {
      return;
    }
    const removingCurrent = orderIdx === this.at;
    const removedQueueIdx = this.order[orderIdx];
    this.order.splice(orderIdx, 1);
    if (removedQueueIdx >= 0 && removedQueueIdx < this.queue.length) {
      let stillReferenced = false;
      for (let i = 0; i < this.order.length; i++) {
        if (this.order[i] === removedQueueIdx) {
          stillReferenced = true;
          break;
        }
      }
      if (!stillReferenced) {
        this.queue.splice(removedQueueIdx, 1);
        for (let i = 0; i < this.order.length; i++) {
          if (this.order[i] > removedQueueIdx) {
            this.order[i]--;
          }
        }
      }
    }
    if (this.order.length === 0) {
      this.queue = [];
      this.at = -1;
      this.clearRadio();
      this.stopPlaybackInternal();
      this.listener.onTrackChanged(null);
      this.emitState();
      this.syncFavoriteState();
      this.saveSession(true);
      return;
    }
    if (orderIdx < this.at) {
      this.at--;
    } else if (removingCurrent) {
      if (this.at >= this.order.length) {
        this.at = this.order.length - 1;
      }
      const shouldAutoPlay = this.isPlaying || this.pendingAutoPlay;
      this.loadCurrentTrack(shouldAutoPlay, 0).catch(() => {
        // Errors handled inside loadCurrentTrack
      });
      return;
    }
    this.emitState();
    this.saveSession(true);
  }

  clearUpcoming(): void {
    if (this.at < 0 || this.at >= this.order.length - 1) {
      return;
    }
    this.order = this.order.slice(0, this.at + 1);
    this.compactQueue();
    this.emitState();
    this.saveSession(true);
  }

  private compactQueue(): void {
    const nextQueue: Track[] = [];
    const nextOrder: number[] = [];
    for (let i = 0; i < this.order.length; i++) {
      const idx = this.order[i];
      if (idx >= 0 && idx < this.queue.length) {
        nextOrder.push(nextQueue.length);
        nextQueue.push(this.queue[idx]);
      }
    }
    this.queue = nextQueue;
    this.order = nextOrder;
    if (this.order.length === 0) {
      this.at = -1;
    } else if (this.at >= this.order.length) {
      this.at = this.order.length - 1;
    }
  }

  async jumpToQueue(orderIdx: number): Promise<void> {
    if (orderIdx < 0 || orderIdx >= this.order.length) {
      return;
    }
    this.at = orderIdx;
    await this.loadCurrentTrack(true, 0);
  }

  async playAtOrderIndex(orderIdx: number): Promise<void> {
    await this.jumpToQueue(orderIdx);
  }

  async retryCurrentTrack(): Promise<void> {
    if (this.getCurrentTrack() === null) {
      return;
    }
    const resumePos = Number.isFinite(this.positionMs) && this.positionMs > 0 ? this.positionMs : 0;
    await this.loadCurrentTrack(true, resumePos);
  }

  toggleShuffle(): void {
    if (this.order.length <= 1 || this.at < 0 || this.at >= this.order.length) {
      this.shuffle = !this.shuffle;
      this.emitState();
      this.saveSession(true);
      return;
    }
    if (this.order.length !== this.queue.length) {
      this.compactQueue();
      if (this.order.length <= 1 || this.at < 0 || this.at >= this.order.length) {
        this.shuffle = !this.shuffle;
        this.emitState();
        this.saveSession(true);
        return;
      }
    }
    const currentQueueIdx = this.order[this.at];
    const safeCurrentIdx = currentQueueIdx >= 0 && currentQueueIdx < this.queue.length ? currentQueueIdx : 0;
    this.shuffle = !this.shuffle;
    if (this.shuffle) {
      this.order = this.buildShuffledOrder(this.queue.length, safeCurrentIdx);
      this.at = 0;
    } else {
      this.order = this.buildNaturalOrder(this.queue.length);
      this.at = safeCurrentIdx;
    }
    this.emitState();
    this.saveSession(true);
  }

  cycleRepeat(): void {
    if (this.repeat === RepeatMode.Off) {
      this.repeat = RepeatMode.All;
    } else if (this.repeat === RepeatMode.All) {
      this.repeat = RepeatMode.One;
    } else {
      this.repeat = RepeatMode.Off;
    }
    this.emitState();
    this.saveSession(true);
  }

  async togglePlayPause(): Promise<void> {
    const track = this.getCurrentTrack();
    if (!track) {
      return;
    }

    // Remote playback mode
    if (this.activeRemoteSourceId.length > 0) {
      const src = this.listener.getSource(this.activeRemoteSourceId);
      if (!src) {
        return;
      }
      this.playStateSeq++;
      if (this.isPlaying) {
        this.isPlaying = false;
        this.positionAnchorWallMs = Date.now();
        this.emitState();
        this.syncFavoriteState();
        this.startRemotePolling(REMOTE_IDLE_POLL_MS);
        this.enqueueRemote(async () => {
          await src.remotePause();
        });
      } else {
        this.isPlaying = true;
        this.positionAnchorWallMs = Date.now();
        this.emitState();
        this.syncFavoriteState();
        this.startRemotePolling(REMOTE_POLL_MS);
        this.enqueueRemote(async () => {
          await src.remoteResume();
        });
      }
      this.saveSession(true);
      return;
    }

    // Local / stream AVPlayer mode
    if (!this.avPlayer || this.avPlayerState === 'idle' || this.avPlayerState === 'stopped' ||
        this.avPlayerState === 'error' || this.avPlayerState === 'released') {
      this.playStateSeq++;
      this.isPausingFade = false;
      await this.loadCurrentTrack(true, this.positionMs);
      return;
    }

    if (this.avPlayerState === 'initialized') {
      this.playStateSeq++;
      this.isPausingFade = false;
      // Player is currently preparing; toggle deferred auto-play without calling play/pause in invalid state
      if (this.pendingAutoPlay) {
        this.pendingAutoPlay = false;
        this.isBuffering = false;
      } else {
        this.pendingAutoPlay = true;
        this.isBuffering = true;
      }
      this.emitState();
      this.syncFavoriteState();
      return;
    }

    if (this.isPlaying) {
      this.pausePlayback();
    } else {
      await this.resumePlayback();
    }
  }

  private async resumeFromExternalControl(): Promise<void> {
    if (this.order.length === 0) {
      return;
    }
    if (this.activeRemoteSourceId.length > 0) {
      if (!this.isPlaying) {
        await this.togglePlayPause();
      }
      return;
    }
    if (!this.avPlayer || this.avPlayerState === 'idle' || this.avPlayerState === 'stopped' ||
        this.avPlayerState === 'error' || this.avPlayerState === 'released') {
      await this.loadCurrentTrack(true, this.positionMs);
      return;
    }
    if (this.avPlayerState === 'initialized') {
      this.playStateSeq++;
      this.isPausingFade = false;
      this.pendingAutoPlay = true;
      this.isBuffering = true;
      this.emitState();
      this.syncFavoriteState();
      return;
    }
    await this.resumePlayback();
  }

  private pauseFromExternalControl(): void {
    if (this.activeRemoteSourceId.length > 0) {
      if (this.isPlaying) {
        this.togglePlayPause().catch(() => {
          // Handled inside togglePlayPause
        });
      }
      return;
    }
    if (this.avPlayerState === 'initialized') {
      this.playStateSeq++;
      this.isPausingFade = false;
      this.pendingAutoPlay = false;
      this.isBuffering = false;
      this.isPlaying = false;
      this.emitState();
      this.syncFavoriteState();
      return;
    }
    this.pausePlayback();
  }

  private pausePlayback(): void {
    const pSeq = ++this.playStateSeq;
    this.interruptedForResume = false;
    this.isPlaying = false;
    this.isBuffering = false;
    this.pendingAutoPlay = false;
    this.positionAnchorWallMs = Date.now();
    this.emitState();
    this.syncFavoriteState();
    if (this.avPlayer && this.avPlayerState === 'playing') {
      const startVol = this.computeEffectiveVolume();
      this.isPausingFade = true;
      this.fadeVolume(startVol, 0.0, () => {
        if (pSeq !== this.playStateSeq || this.destroyed) {
          return;
        }
        if (this.avPlayer && this.avPlayerState === 'playing' && !this.isPlaying) {
          this.avPlayer.pause().then(() => {
            if (pSeq === this.playStateSeq) {
              this.isPausingFade = false;
            }
          }).catch(() => {
            if (pSeq === this.playStateSeq) {
              this.isPausingFade = false;
            }
          });
        } else {
          this.isPausingFade = false;
        }
      });
    } else {
      this.clearFade();
      this.isPausingFade = false;
    }
    this.saveSession(true);
  }

  private async resumePlayback(): Promise<void> {
    const pSeq = ++this.playStateSeq;
    this.interruptedForResume = false;
    this.avSession.resetBackgroundRetry();
    this.clearFade();
    this.isPausingFade = false;
    if (!this.avPlayer) {
      await this.loadCurrentTrack(true, this.positionMs);
      return;
    }
    if (this.avPlayerState === 'completed') {
      await this.loadCurrentTrack(true, 0);
      return;
    }
    const targetVol = this.computeEffectiveVolume();
    if (this.avPlayerState === 'playing') {
      // Resumed mid-pause-fade before native pause() fired
      this.isPlaying = true;
      this.positionAnchorWallMs = Date.now();
      this.emitState();
      this.syncFavoriteState();
      this.fadeVolume(0.05, targetVol, () => {
        if (pSeq === this.playStateSeq && !this.destroyed) {
          this.applyEffectiveVolume();
        }
      });
      return;
    }
    // Optimistically mark playing so rapid double-taps cannot invoke concurrent avPlayer.play()
    this.isPlaying = true;
    this.positionAnchorWallMs = Date.now();
    this.emitState();
    this.syncFavoriteState();
    try {
      this.avPlayer.setVolume(0.02);
      await this.avPlayer.play();
      if (pSeq !== this.playStateSeq || this.destroyed) {
        const postPlayState: string = this.avPlayerState;
        if (!this.isPlaying && this.avPlayer && postPlayState === 'playing') {
          this.avPlayer.pause().catch(() => {
            // Ignore pause race
          });
        }
        return;
      }
      this.isPlaying = true;
      this.positionAnchorWallMs = Date.now();
      this.emitState();
      this.syncFavoriteState();
      this.fadeVolume(0.02, targetVol, () => {
        if (pSeq === this.playStateSeq && !this.destroyed) {
          this.applyEffectiveVolume();
        }
      });
    } catch (_) {
      if (pSeq !== this.playStateSeq || this.destroyed) {
        return;
      }
      this.isPlaying = false;
      this.positionAnchorWallMs = Date.now();
      this.emitState();
      this.syncFavoriteState();
      await this.loadCurrentTrack(true, this.positionMs);
    }
  }

  async next(): Promise<void> {
    if (this.order.length === 0) {
      return;
    }
    if (this.at + 1 < this.order.length) {
      this.at++;
      await this.loadCurrentTrack(true, 0);
      return;
    }
    if (this.radioStationId.length > 0) {
      const seq = this.loadSeq;
      await this.maybeRefillRadio();
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
      if (this.at + 1 < this.order.length) {
        this.at++;
        await this.loadCurrentTrack(true, 0);
        return;
      }
    }
    if (this.repeat === RepeatMode.All) {
      this.at = 0;
      await this.loadCurrentTrack(true, 0);
    } else {
      this.playStateSeq++;
      this.isPausingFade = false;
      this.clearFade();
      this.pendingAutoPlay = false;
      this.isPlaying = false;
      this.isBuffering = false;
      this.positionAnchorWallMs = Date.now();
      if (this.activeRemoteSourceId.length > 0) {
        this.startRemotePolling(REMOTE_IDLE_POLL_MS);
        const src = this.listener.getSource(this.activeRemoteSourceId);
        if (src) {
          this.enqueueRemote(async () => {
            await src.remotePause();
          });
        }
      } else {
        this.stopRemotePolling();
        if (this.avPlayer && this.avPlayerState === 'playing') {
          this.avPlayer.pause().catch(() => {
            // Ignore pause race
          });
        }
      }
      this.emitState();
      this.syncFavoriteState();
    }
  }

  async prev(): Promise<void> {
    if (this.order.length === 0) {
      return;
    }
    if (this.positionMs > 3000) {
      if (this.avPlayerState === 'completed') {
        await this.loadCurrentTrack(true, 0);
        return;
      }
      await this.seekTo(0);
      return;
    }
    if (this.at > 0) {
      this.at--;
      await this.loadCurrentTrack(true, 0);
      return;
    }
    if (this.repeat === RepeatMode.All) {
      this.at = this.order.length - 1;
      await this.loadCurrentTrack(true, 0);
      return;
    }
    await this.seekTo(0);
  }

  async seekTo(ms: number): Promise<void> {
    if (!Number.isFinite(ms)) {
      return;
    }
    const clamped = Math.max(0, Math.min(ms, this.durationMs > 0 ? this.durationMs : ms));
    this.positionMs = clamped;
    this.positionAnchorWallMs = Date.now();
    this.emitState();

    if (this.activeRemoteSourceId.length > 0) {
      const src = this.listener.getSource(this.activeRemoteSourceId);
      if (src) {
        this.enqueueRemote(async () => {
          await src.remoteSeek(Math.round(clamped));
        });
      }
      this.syncFavoriteState();
      return;
    }

    if (this.avPlayer &&
        (this.avPlayerState === 'prepared' ||
         this.avPlayerState === 'playing' ||
         this.avPlayerState === 'paused' ||
         this.avPlayerState === 'completed')) {
      this.pendingSeekMs = -1;
      try {
        this.avPlayer.seek(Math.round(clamped), media.SeekMode.SEEK_CLOSEST);
      } catch (_) {
        try {
          this.avPlayer.seek(Math.round(clamped));
        } catch (_e) {
          // Ignore seek error
        }
      }
    } else {
      this.pendingSeekMs = Math.round(clamped);
    }
    this.syncFavoriteState();
  }

  private async loadCurrentTrack(autoPlay: boolean, seekMs: number): Promise<void> {
    const track = this.getCurrentTrack();
    if (!track) {
      return;
    }
    const seq = ++this.loadSeq;
    this.playStateSeq++;
    this.interruptedForResume = false;
    this.isPausingFade = false;
    const safeSeekMs = Number.isFinite(seekMs) && seekMs > 0 ? Math.round(seekMs) : 0;
    this.clearFade();
    this.clearPendingCacheTimer();
    this.songCache.cancelPrefetch();
    this.stopRemotePolling();
    if (autoPlay) {
      this.avSession.resetBackgroundRetry();
    }
    this.activeRemoteSourceId = '';
    this.currentStreamUrl = '';
    this.isRecoveringStream = false;
    this.playbackError = '';
    this.positionMs = safeSeekMs;
    this.positionAnchorWallMs = Date.now();
    this.durationMs = track.duration > 0 ? track.duration : 0;
    this.isBuffering = autoPlay;
    this.isPlaying = false;
    this.trackGain = 0;
    this.trackPeak = 0;
    this.currentQuality = '';
    this.isLossless = false;
    this.qualityLabel = '';
    this.isHiRes = false;
    this.isSpatial = false;
    this.isAudioVivid = false;
    this.pendingAutoPlay = autoPlay;
    this.lastRequestedAutoPlay = autoPlay;
    this.pendingSeekMs = safeSeekMs > 0 ? safeSeekMs : -1;

    this.listener.onTrackChanged(track);
    this.emitState();
    this.avSession.updateMetadata(track, this.durationMs).catch(() => {
      // Best-effort metadata update
    });
    this.syncFavoriteState();
    this.saveSession(true);

    const source = this.listener.getSource(track.source);
    if (!source) {
      this.isBuffering = false;
      this.playbackError = `Source "${track.source}" is not available`;
      this.listener.onLyricsLoaded(track, createEmptyParsedLyrics());
      this.emitState();
      this.syncFavoriteState();
      return;
    }

    // Load lyrics asynchronously without blocking audio start
    this.fetchLyricsAsync(source, track, seq);

    // Record play history if supported
    if (autoPlay && source.can('played')) {
      source.played(track.id).catch(() => {
        // Ignore non-critical history record error
      });
    }

    // Radio auto-refill check
    if (this.radioStationId.length > 0) {
      this.maybeRefillRadio().catch(() => {
        // Retry on next track advance
      });
    }

    // Remote playback mode
    if (source.info().playback === 'remote') {
      await this.startRemoteTrack(source, track, seekMs, seq);
      return;
    }

    // Local / stream playback mode
    try {
      await this.stopLocalPlayerForReload();
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }

      // 1. Check disk cache first
      const cached = this.songCache.lookup(track.source, track.id, this.quality);
      if (cached !== null) {
        this.trackGain = cached.gain;
        this.trackPeak = cached.peak;
        const cachedRawQuality = cached.rawQuality.length > 0 ? cached.rawQuality : cached.quality;
        const cachedBadge = resolveQualityBadge(
          cachedRawQuality,
          cached.type,
          cached.bitRate,
          cached.codec,
          cached.label
        );
        this.currentQuality = cachedRawQuality;
        this.isLossless = cachedBadge.isLossless;
        this.qualityLabel = cachedBadge.label;
        this.isHiRes = cachedBadge.isHiRes;
        this.isSpatial = cachedBadge.isSpatial;
        this.isAudioVivid = cachedBadge.isAudioVivid;
        this.emitState();
        this.avSession.updateMetadata(
          track,
          this.durationMs,
          this.isAudioVivid ? avSession.DisplayTag.TAG_AUDIO_VIVID : 0
        ).catch(() => {
          // Best-effort metadata update
        });
        await this.loadLocalFileIntoPlayer(cached.path, seq);
        this.prefetchNextTrack(seq);
        return;
      }

      // 2. Ask MusicSource for stream
      const stream = await source.stream(track.id, this.quality);
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
      if (!stream || !stream.url) {
        throw new Error('Empty stream URL');
      }

      this.trackGain = stream.gain || 0;
      this.trackPeak = stream.peak || 0;
      const rawQuality = stream.quality || this.quality;
      const badge = resolveQualityBadge(
        rawQuality,
        stream.type || '',
        stream.bitRate || 0,
        stream.codec || '',
        stream.label || ''
      );
      this.currentQuality = rawQuality;
      this.isLossless = badge.isLossless;
      this.qualityLabel = badge.label;
      this.isHiRes = badge.isHiRes;
      this.isSpatial = badge.isSpatial;
      this.isAudioVivid = badge.isAudioVivid;
      this.emitState();
      this.avSession.updateMetadata(
        track,
        this.durationMs,
        this.isAudioVivid ? avSession.DisplayTag.TAG_AUDIO_VIVID : 0
      ).catch(() => {
        // Best-effort metadata update
      });

      if (stream.url.startsWith('file://')) {
        const localPath = stream.url.substring('file://'.length);
        await this.loadLocalFileIntoPlayer(localPath, seq);
        this.prefetchNextTrack(seq);
        return;
      }

      const mergedHeaders = this.mergeAudioHeaders(source, stream);
      await this.loadRemoteUrlIntoPlayer(stream.url, mergedHeaders, seq);

      // Defer background caching & prefetch briefly so AVPlayer establishes its initial buffer first
      const streamWithHeaders: StreamInfo = {
        url: stream.url,
        type: stream.type,
        quality: stream.quality,
        bitRate: stream.bitRate,
        size: stream.size,
        peak: stream.peak,
        gain: stream.gain,
        codec: stream.codec,
        label: stream.label,
        headers: mergedHeaders !== null ? mergedHeaders : undefined
      };
      const cacheSource = track.source;
      const cacheTrackId = track.id;
      this.clearPendingCacheTimer();
      this.pendingCacheTimer = setTimeout(() => {
        this.pendingCacheTimer = -1;
        if (seq !== this.loadSeq || this.destroyed) {
          return;
        }
        if (this.cacheMB > 0) {
          this.songCache.cacheRemote(cacheSource, cacheTrackId, streamWithHeaders, this.cacheMB, false).then((path: string | null) => {
            if (path !== null) {
              this.listener.onCacheChanged();
            }
          }).catch(() => {
            // Ignore background cache failure
          }).finally(() => {
            if (seq === this.loadSeq && !this.destroyed) {
              this.prefetchNextTrack(seq);
            }
          });
        } else {
          this.prefetchNextTrack(seq);
        }
      }, CACHE_DELAY_MS);
    } catch (err) {
      if (seq !== this.loadSeq) {
        return;
      }
      this.isBuffering = false;
      this.isPlaying = false;
      this.playbackError = err instanceof Error ? err.message : String(err);
      this.emitState();
      this.syncFavoriteState();
    }
  }

  private mergeAudioHeaders(source: MusicSource, stream: StreamInfo): Record<string, string> | null {
    const out: Record<string, string> = {};
    let hasAny = false;
    const ruleHeaders = source.headersFor(stream.url, 'audio');
    if (ruleHeaders !== null) {
      const keys = Object.keys(ruleHeaders);
      for (let i = 0; i < keys.length; i++) {
        out[keys[i]] = ruleHeaders[keys[i]];
        hasAny = true;
      }
    }
    if (stream.headers) {
      const keys = Object.keys(stream.headers);
      for (let i = 0; i < keys.length; i++) {
        out[keys[i]] = stream.headers[keys[i]];
        hasAny = true;
      }
    }
    return hasAny ? out : null;
  }

  private async ensureAvPlayer(): Promise<media.AVPlayer> {
    if (this.destroyed) {
      throw new Error('PlaybackEngine destroyed');
    }
    if (this.avPlayer !== null && this.avPlayerState !== 'released') {
      return this.avPlayer;
    }
    if (this.ensureAvPlayerPromise !== null) {
      return await this.ensureAvPlayerPromise;
    }
    const task = this.createAvPlayerInternal();
    this.ensureAvPlayerPromise = task;
    try {
      return await task;
    } finally {
      if (this.ensureAvPlayerPromise === task) {
        this.ensureAvPlayerPromise = null;
      }
    }
  }

  private async createAvPlayerInternal(): Promise<media.AVPlayer> {
    let player: media.AVPlayer;
    try {
      player = await media.createAVPlayer();
    } catch (err) {
      throw err instanceof Error ? err : new Error(String(err));
    }
    if (this.destroyed) {
      player.release().catch(() => {
        // Ignore cleanup error
      });
      throw new Error('PlaybackEngine destroyed during AVPlayer creation');
    }
    this.avPlayer = player;
    this.avPlayerState = 'idle';
    this.bindAvPlayerEvents(player);
    return player;
  }

  private bindAvPlayerEvents(player: media.AVPlayer): void {
    player.on('stateChange', (state: media.AVPlayerState) => {
      this.avPlayerState = state;
      if (this.destroyed || this.activeRemoteSourceId.length > 0) {
        return;
      }
      const seq = this.loadSeq;
      if (this.activePlayerLoadSeq !== seq && state !== 'idle' && state !== 'released') {
        return;
      }
      if (state === 'initialized') {
        try {
          player.audioRendererInfo = {
            usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
            rendererFlags: 0
          };
        } catch (_) {
          // Non-fatal
        }
        player.prepare().catch((err: Error) => {
          if (seq !== this.loadSeq || this.destroyed || this.isRecoveringStream) {
            return;
          }
          this.isBuffering = false;
          this.playbackError = err.message;
          this.emitState();
          this.syncFavoriteState();
        });
      } else if (state === 'prepared') {
        this.isRecoveringStream = false;
        if (Number.isFinite(player.duration) && player.duration > 0) {
          this.durationMs = player.duration;
          const track = this.getCurrentTrack();
          this.avSession.updateMetadata(
            track,
            this.durationMs,
            this.isAudioVivid ? avSession.DisplayTag.TAG_AUDIO_VIVID : 0
          ).catch(() => {
            // Best-effort metadata update
          });
        }
        this.applyEffectiveVolume();
        if (this.pendingSeekMs >= 0) {
          const target = this.pendingSeekMs;
          this.pendingSeekMs = -1;
          if (target > 0) {
            try {
              player.seek(target, media.SeekMode.SEEK_CLOSEST);
            } catch (_) {
              // Ignore
            }
          }
        }
        const shouldPlay = this.pendingAutoPlay;
        this.pendingAutoPlay = false;
        if (shouldPlay) {
          player.play().catch((err: Error) => {
            if (seq !== this.loadSeq || this.destroyed) {
              return;
            }
            this.isBuffering = false;
            this.playbackError = err.message;
            this.emitState();
            this.syncFavoriteState();
          });
        } else {
          this.isBuffering = false;
          this.emitState();
          this.syncFavoriteState();
        }
      } else if (state === 'playing') {
        this.isRecoveringStream = false;
        this.isBuffering = false;
        if (!this.isPausingFade) {
          this.isPlaying = true;
          this.avSession.resetBackgroundRetry();
        }
        this.positionAnchorWallMs = Date.now();
        this.playbackError = '';
        if (this.fadeTimer === -1) {
          this.applyEffectiveVolume();
        }
        this.emitState();
        this.syncFavoriteState();
      } else if (state === 'paused') {
        this.isPausingFade = false;
        this.isBuffering = false;
        this.isPlaying = false;
        this.positionAnchorWallMs = Date.now();
        this.emitState();
        this.syncFavoriteState();
      } else if (state === 'completed') {
        this.isPausingFade = false;
        this.isPlaying = false;
        this.isBuffering = false;
        if (this.durationMs > 0) {
          this.positionMs = this.durationMs;
        }
        this.positionAnchorWallMs = Date.now();
        this.emitState();
        this.syncFavoriteState();
        this.onTrackCompleted();
      } else if (state === 'stopped') {
        this.isPausingFade = false;
        this.isBuffering = false;
        this.isPlaying = false;
        this.positionAnchorWallMs = Date.now();
        this.emitState();
        this.syncFavoriteState();
      } else if (state === 'error') {
        if (this.isRecoveringStream) {
          return;
        }
        this.isPausingFade = false;
        this.isPlaying = false;
        this.isBuffering = false;
        this.positionAnchorWallMs = Date.now();
        this.emitState();
        this.syncFavoriteState();
      }
    });

    player.on('timeUpdate', (timeMs: number) => {
      if (this.destroyed || this.activeRemoteSourceId.length > 0 || this.isRecoveringStream || this.isPausingFade) {
        return;
      }
      if (this.activePlayerLoadSeq !== this.loadSeq) {
        return;
      }
      if (Number.isFinite(timeMs) && timeMs >= 0) {
        const now = Date.now();
        this.positionMs = timeMs;
        this.positionAnchorWallMs = now;
        if (this.listener.onPositionChanged) {
          this.listener.onPositionChanged(this.positionMs, this.durationMs);
        } else {
          this.emitState();
        }
        if (now - this.lastAvStateSyncAt >= 5000) {
          this.lastAvStateSyncAt = now;
          this.syncFavoriteState();
        }
        this.saveSession(false);
      }
    });

    player.on('durationUpdate', (durMs: number) => {
      if (this.destroyed || this.activePlayerLoadSeq !== this.loadSeq) {
        return;
      }
      if (Number.isFinite(durMs) && durMs > 0) {
        this.durationMs = durMs;
        const track = this.getCurrentTrack();
        this.avSession.updateMetadata(
          track,
          durMs,
          this.isAudioVivid ? avSession.DisplayTag.TAG_AUDIO_VIVID : 0
        ).catch(() => {
          // Best-effort metadata update
        });
        this.emitState();
      }
    });

    player.on('bufferingUpdate', (infoType: media.BufferingInfoType, _value: number) => {
      if (this.destroyed || this.activePlayerLoadSeq !== this.loadSeq || this.isRecoveringStream) {
        return;
      }
      try {
        if (infoType === media.BufferingInfoType.BUFFERING_START) {
          this.isBuffering = true;
          this.positionAnchorWallMs = Date.now();
          this.emitState();
        } else if (infoType === media.BufferingInfoType.BUFFERING_END) {
          this.isBuffering = false;
          this.positionAnchorWallMs = Date.now();
          this.emitState();
        }
      } catch (_) {
        // Guard against unavailable BufferingInfoType enum in previewer/emulators
      }
    });

    player.on('error', (err: BusinessError) => {
      if (this.destroyed || this.activeRemoteSourceId.length > 0) {
        return;
      }
      const seq = this.loadSeq;
      if (this.activePlayerLoadSeq !== seq) {
        return;
      }
      const errMsg = err && err.message ? err.message : 'Playback error';
      hilog.warn(
        0x0001,
        'PlaybackEngine',
        'AVPlayer error code=%{public}d msg=%{public}s',
        err ? err.code : -1,
        errMsg
      );

      // 1-shot automatic YouTube stream recovery per loadSeq before surfacing error
      const track = this.getCurrentTrack();
      const isYouTube = track !== null && (
        track.source === 'youtube-music' ||
        this.currentStreamUrl.toLowerCase().indexOf('googlevideo.com') >= 0
      );
      if (isYouTube && track !== null && this.ytRecoveryAttemptedSeq !== seq) {
        this.ytRecoveryAttemptedSeq = seq;
        this.isRecoveringStream = true;
        this.isBuffering = true;
        this.isPlaying = false;
        this.playbackError = '';
        this.emitState();
        this.recoverYouTubeStream(track, seq, errMsg);
        return;
      }

      this.isRecoveringStream = false;
      this.isBuffering = false;
      this.isPlaying = false;
      this.positionAnchorWallMs = Date.now();
      this.playbackError = errMsg;
      this.emitState();
      this.syncFavoriteState();
    });

    try {
      player.on('audioInterrupt', (info: audio.InterruptEvent) => {
        if (this.destroyed || this.activeRemoteSourceId.length > 0) {
          return;
        }
        if (info.forceType === audio.InterruptForceType.INTERRUPT_FORCE) {
          if (info.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE ||
              info.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP) {
            const wasPlaying = this.isPlaying || this.pendingAutoPlay;
            this.interruptedForResume = wasPlaying && info.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE;
            this.playStateSeq++;
            this.isPausingFade = false;
            this.clearFade();
            this.pendingAutoPlay = false;
            this.isBuffering = false;
            this.isPlaying = false;
            this.positionAnchorWallMs = Date.now();
            this.emitState();
            this.syncFavoriteState();
          }
        } else if (info.forceType === audio.InterruptForceType.INTERRUPT_SHARE) {
          if (info.hintType === audio.InterruptHint.INTERRUPT_HINT_RESUME && this.interruptedForResume) {
            this.interruptedForResume = false;
            this.resumePlayback().catch(() => {
              // Handled inside resumePlayback
            });
          } else if (info.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE ||
                     info.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP) {
            const wasPlaying = this.isPlaying || this.pendingAutoPlay;
            this.pausePlayback();
            this.interruptedForResume = wasPlaying && info.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE;
          }
        }
      });
    } catch (_) {
      // Guard against previewer/emulator without audioInterrupt support
    }
  }

  private recoverYouTubeStream(track: Track, seq: number, originalErrMsg: string): void {
    hilog.info(
      0x0001,
      'PlaybackEngine',
      'Attempting 1-shot YouTube stream recovery for %{public}s',
      track.id
    );
    const resumePos = this.positionMs > 0 ? Math.round(this.positionMs) : 0;
    const shouldAutoPlay = this.lastRequestedAutoPlay || this.pendingAutoPlay || this.isPlaying;
    YouTubeExtractor.extractDirectAudio(track.id).then(async (extracted) => {
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
      if (extracted === null || extracted.url.length === 0) {
        this.isRecoveringStream = false;
        this.isBuffering = false;
        this.isPlaying = false;
        this.positionAnchorWallMs = Date.now();
        this.playbackError = originalErrMsg;
        this.emitState();
        this.syncFavoriteState();
        return;
      }
      await this.stopLocalPlayerForReload();
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
      this.pendingAutoPlay = shouldAutoPlay;
      if (resumePos > 0 && this.pendingSeekMs < 0) {
        this.pendingSeekMs = resumePos;
      }
      const source = this.listener.getSource(track.source);
      const recoveryStream: StreamInfo = {
        url: extracted.url,
        type: 'm4a',
        headers: extracted.headers
      };
      const mergedHeaders = source !== null
        ? this.mergeAudioHeaders(source, recoveryStream)
        : extracted.headers;
      await this.loadRemoteUrlIntoPlayer(extracted.url, mergedHeaders, seq);
    }).catch((recErr: Error) => {
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
      hilog.warn(
        0x0001,
        'PlaybackEngine',
        'YouTube stream recovery failed for %{public}s: %{public}s',
        track.id,
        recErr && recErr.message ? recErr.message : String(recErr)
      );
      this.isRecoveringStream = false;
      this.isBuffering = false;
      this.isPlaying = false;
      this.positionAnchorWallMs = Date.now();
      this.playbackError = originalErrMsg;
      this.emitState();
      this.syncFavoriteState();
    });
  }

  private pinPlaybackPath(path: string): void {
    if (this.pinnedCachePath === path) {
      return;
    }
    this.unpinPlaybackPath();
    if (path.length > 0) {
      this.songCache.pinPath(path);
      this.pinnedCachePath = path;
    }
  }

  private unpinPlaybackPath(): void {
    if (this.pinnedCachePath.length > 0) {
      const prev = this.pinnedCachePath;
      this.pinnedCachePath = '';
      this.songCache.unpinPath(prev);
    }
  }

  private async stopLocalPlayerForReload(): Promise<void> {
    const rSeq = ++this.reloadSeq;
    this.activePlayerLoadSeq = -1;
    const player = this.avPlayer;
    if (player && this.avPlayerState !== 'idle' && this.avPlayerState !== 'released') {
      try {
        await player.reset();
        if (rSeq === this.reloadSeq && this.avPlayer === player) {
          this.avPlayerState = 'idle';
        }
      } catch (_) {
        if (rSeq === this.reloadSeq && this.avPlayer === player) {
          this.avPlayer = null;
          this.avPlayerState = 'released';
          try {
            await player.release();
          } catch (_e) {
            // Ignore
          }
        }
      }
    }
    if (rSeq === this.reloadSeq) {
      this.closeCurrentFd();
      this.unpinPlaybackPath();
    }
  }

  private closeCurrentFd(): void {
    if (this.openFileFd >= 0) {
      const fd = this.openFileFd;
      this.openFileFd = -1;
      try {
        fs.closeSync(fd);
      } catch (_) {
        // Ignore
      }
    }
  }

  private async loadLocalFileIntoPlayer(filePath: string, seq: number): Promise<void> {
    let player = await this.ensureAvPlayer();
    if (seq !== this.loadSeq || this.destroyed) {
      return;
    }
    if (this.avPlayerState !== 'idle') {
      await this.stopLocalPlayerForReload();
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
      player = await this.ensureAvPlayer();
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
    }
    this.closeCurrentFd();
    this.pinPlaybackPath(filePath);
    let openedFd = -1;
    try {
      const opened = fs.openSync(filePath, fs.OpenMode.READ_ONLY);
      openedFd = opened.fd;
    } catch (openErr) {
      this.unpinPlaybackPath();
      throw openErr instanceof Error ? openErr : new Error(String(openErr));
    }
    this.openFileFd = openedFd;
    this.currentStreamUrl = `file://${filePath}`;
    this.activePlayerLoadSeq = seq;
    try {
      player.url = `fd://${openedFd}`;
    } catch (assignErr) {
      if (this.openFileFd === openedFd) {
        this.openFileFd = -1;
      }
      try {
        fs.closeSync(openedFd);
      } catch (_) {
        // Ignore close error
      }
      this.unpinPlaybackPath();
      throw assignErr instanceof Error ? assignErr : new Error(String(assignErr));
    }
  }

  private async loadRemoteUrlIntoPlayer(
    url: string,
    headers: Record<string, string> | null,
    seq: number
  ): Promise<void> {
    let player = await this.ensureAvPlayer();
    if (seq !== this.loadSeq || this.destroyed) {
      return;
    }
    if (this.avPlayerState !== 'idle') {
      await this.stopLocalPlayerForReload();
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
      player = await this.ensureAvPlayer();
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
    }
    this.unpinPlaybackPath();
    this.currentStreamUrl = url;
    this.activePlayerLoadSeq = seq;
    if (headers !== null && Object.keys(headers).length > 0) {
      try {
        const mediaSource = media.createMediaSourceWithUrl(url, headers);
        if (mediaSource !== undefined && mediaSource !== null) {
          await player.setMediaSource(mediaSource);
          return;
        }
      } catch (err) {
        hilog.warn(
          0x0001,
          'PlaybackEngine',
          'setMediaSource failed, falling back to player.url: %{public}s',
          err instanceof Error ? err.message : String(err)
        );
        if (seq !== this.loadSeq || this.destroyed) {
          return;
        }
        if (this.avPlayerState !== 'idle') {
          await this.stopLocalPlayerForReload();
          if (seq !== this.loadSeq || this.destroyed) {
            return;
          }
          player = await this.ensureAvPlayer();
          if (seq !== this.loadSeq || this.destroyed) {
            return;
          }
          this.activePlayerLoadSeq = seq;
        }
      }
    }
    player.url = url;
  }

  private onTrackCompleted(): void {
    if (this.repeat === RepeatMode.One) {
      this.loadCurrentTrack(true, 0).catch(() => {
        // Errors handled inside loadCurrentTrack
      });
      return;
    }
    this.next().catch(() => {
      // Errors handled inside next
    });
  }

  private async startRemoteTrack(
    source: MusicSource,
    track: Track,
    seekMs: number,
    seq: number
  ): Promise<void> {
    await this.stopLocalPlayerForReload();
    if (seq !== this.loadSeq || this.destroyed) {
      return;
    }
    this.activeRemoteSourceId = source.id;
    const ids: string[] = [];
    for (let i = 0; i < this.order.length; i++) {
      const t = this.queue[this.order[i]];
      if (t && t.source === source.id) {
        ids.push(t.id);
      }
    }
    let startIdx = 0;
    for (let i = 0; i < ids.length; i++) {
      if (ids[i] === track.id) {
        startIdx = i;
        break;
      }
    }
    this.enqueueRemote(async () => {
      try {
        await source.remotePlay(ids.length > 0 ? ids : [track.id], startIdx, Math.round(seekMs));
        if (seq !== this.loadSeq) {
          return;
        }
        this.isBuffering = false;
        this.isPlaying = true;
        this.positionAnchorWallMs = Date.now();
        this.emitState();
        this.syncFavoriteState();
        this.startRemotePolling();
      } catch (err) {
        if (seq !== this.loadSeq) {
          return;
        }
        this.isBuffering = false;
        this.isPlaying = false;
        this.playbackError = err instanceof Error ? err.message : String(err);
        this.emitState();
      }
    });
  }

  private enqueueRemote(task: () => Promise<void>): void {
    this.remoteQueue = this.remoteQueue.then(task).catch(() => {
      // Errors handled inside individual tasks
    });
  }

  private startRemotePolling(delayMs: number = REMOTE_POLL_MS): void {
    this.stopRemotePolling();
    const srcId = this.activeRemoteSourceId;
    if (srcId.length === 0 || this.destroyed) {
      return;
    }
    const pollSeq = ++this.remotePollSeq;
    this.scheduleNextRemotePoll(srcId, pollSeq, delayMs);
  }

  private scheduleNextRemotePoll(srcId: string, pollSeq: number, delayMs: number): void {
    if (this.destroyed || this.activeRemoteSourceId !== srcId || pollSeq !== this.remotePollSeq) {
      return;
    }
    this.remotePollTimer = setTimeout(() => {
      this.remotePollTimer = -1;
      if (this.destroyed || this.activeRemoteSourceId !== srcId || pollSeq !== this.remotePollSeq) {
        return;
      }
      const src = this.listener.getSource(srcId);
      if (!src) {
        return;
      }
      src.remoteState().then((st: RemoteState | null) => {
        if (this.destroyed || this.activeRemoteSourceId !== srcId || pollSeq !== this.remotePollSeq) {
          return;
        }
        if (!st) {
          const fallbackDelay = this.isPlaying ? REMOTE_POLL_MS : REMOTE_IDLE_POLL_MS;
          this.scheduleNextRemotePoll(srcId, pollSeq, fallbackDelay);
          return;
        }

        // Sync remote track advance/switch back into local queue, metadata & lyrics
        if (st.trackId && st.trackId.length > 0) {
          const cur = this.getCurrentTrack();
          if (!cur || cur.id !== st.trackId) {
            let matchedOrderIdx = -1;
            for (let i = 0; i < this.order.length; i++) {
              const qIdx = this.order[i];
              if (qIdx >= 0 && qIdx < this.queue.length) {
                const candidate = this.queue[qIdx];
                if (candidate.id === st.trackId && candidate.source === srcId) {
                  matchedOrderIdx = i;
                  break;
                }
              }
            }
            if (matchedOrderIdx < 0) {
              for (let i = 0; i < this.order.length; i++) {
                const qIdx = this.order[i];
                if (qIdx >= 0 && qIdx < this.queue.length && this.queue[qIdx].id === st.trackId) {
                  matchedOrderIdx = i;
                  break;
                }
              }
            }
            if (matchedOrderIdx >= 0) {
              this.at = matchedOrderIdx;
              const newTrack = this.getCurrentTrack();
              if (newTrack) {
                const dur = st.duration > 0 ? st.duration : (newTrack.duration > 0 ? newTrack.duration : 0);
                this.durationMs = dur;
                const lyricsSeq = ++this.loadSeq;
                this.listener.onTrackChanged(newTrack);
                this.avSession.updateMetadata(newTrack, dur).catch(() => {
                  // Best-effort metadata update
                });
                this.fetchLyricsAsync(src, newTrack, lyricsSeq);
                this.saveSession(true);
              }
            }
          }
        }

        this.isPlaying = st.playing;
        if (st.duration > 0) {
          this.durationMs = st.duration;
        }
        if (st.position >= 0) {
          this.positionMs = st.position;
        }
        this.positionAnchorWallMs = Date.now();
        this.emitState();
        this.syncFavoriteState();

        // Keep polling at slower idle cadence when paused so remote resume is detected
        const nextDelay = st.playing ? REMOTE_POLL_MS : REMOTE_IDLE_POLL_MS;
        this.scheduleNextRemotePoll(srcId, pollSeq, nextDelay);
      }).catch(() => {
        // Ignore transient poll error and reschedule
        const retryDelay = this.isPlaying ? REMOTE_POLL_MS : REMOTE_IDLE_POLL_MS;
        this.scheduleNextRemotePoll(srcId, pollSeq, retryDelay);
      });
    }, delayMs);
  }

  private stopRemotePolling(): void {
    this.remotePollSeq++;
    if (this.remotePollTimer !== -1) {
      clearTimeout(this.remotePollTimer);
      this.remotePollTimer = -1;
    }
  }

  private fetchLyricsAsync(source: MusicSource, track: Track, seq: number): void {
    this.loadLyricsForCurrent(source, track, seq).catch(() => {
      if (seq !== this.loadSeq || this.destroyed) {
        return;
      }
      this.listener.onLyricsLoaded(track, createEmptyParsedLyrics());
    });
  }

  private async loadLyricsForCurrent(source: MusicSource, track: Track, seq: number): Promise<void> {
    const durMs = this.durationMs > 0 ? this.durationMs : track.duration;
    if (source.can('lyrics')) {
      try {
        const raw: LyricsData = await source.lyrics(track.id);
        if (seq !== this.loadSeq || this.destroyed) {
          return;
        }
        const parsed = parseLyrics(raw, durMs);
        if (parsed.lines.length > 0) {
          this.listener.onLyricsLoaded(track, parsed);
          return;
        }
      } catch (_) {
        // Fall through to built-in LRCLib fallback
      }
    }

    if (seq !== this.loadSeq || this.destroyed) {
      return;
    }

    // Native built-in LRCLib fallback when local/plugin lyrics are empty
    const fallbackData = await this.fetchLrcLibFallback(track, durMs);
    if (seq !== this.loadSeq || this.destroyed) {
      return;
    }
    if (fallbackData !== null) {
      const effectiveDur = this.durationMs > 0 ? this.durationMs : track.duration;
      const parsedFallback = parseLyrics(fallbackData, effectiveDur);
      if (parsedFallback.lines.length > 0) {
        this.listener.onLyricsLoaded(track, parsedFallback);
        return;
      }
    }
    this.listener.onLyricsLoaded(track, createEmptyParsedLyrics());
  }

  private buildPlainLyricsData(plainLyrics: string, durationMs: number): LyricsData | null {
    const rawLines = plainLyrics.split(/\r?\n/);
    const nonEmpty: string[] = [];
    for (let i = 0; i < rawLines.length; i++) {
      const trimmed = rawLines[i].trim();
      if (trimmed.length > 0) {
        nonEmpty.push(trimmed);
      }
    }
    if (nonEmpty.length === 0) {
      return null;
    }
    const effectiveDur = durationMs > 0 ? durationMs : nonEmpty.length * 4000;
    const lines: LyricLineData[] = [];
    for (let i = 0; i < nonEmpty.length; i++) {
      const start = Math.round((i / nonEmpty.length) * effectiveDur);
      const nextStart = i + 1 < nonEmpty.length
        ? Math.round(((i + 1) / nonEmpty.length) * effectiveDur)
        : effectiveDur;
      lines.push({
        start: start,
        end: nextStart > start ? nextStart : start + 3000,
        text: nonEmpty[i]
      });
    }
    return { lines: lines };
  }

  private rememberLrcLibResult(key: string, data: LyricsData | null): void {
    if (this.lrcLibCache.size >= LRCLIB_CACHE_MAX) {
      this.lrcLibCache.clear();
    }
    this.lrcLibCache.set(key, data);
  }

  private async fetchLrcLibFallback(track: Track, durationMs: number): Promise<LyricsData | null> {
    if (track.showId !== undefined && track.showId.length > 0) {
      return null;
    }
    const trackName = track.name ? track.name.trim() : '';
    if (trackName.length === 0) {
      return null;
    }
    let artistName = '';
    if (track.artists && track.artists.length > 0) {
      for (let i = 0; i < track.artists.length; i++) {
        const n = track.artists[i].name ? track.artists[i].name.trim() : '';
        if (n.length > 0) {
          artistName = n;
          break;
        }
      }
    }

    const durationSec = durationMs > 0 ? Math.round(durationMs / 1000) : 0;
    const cacheKey = `${trackName.toLowerCase()}::${artistName.toLowerCase()}::${durationSec}`;
    if (this.lrcLibCache.has(cacheKey)) {
      const cached = this.lrcLibCache.get(cacheKey);
      return cached !== undefined ? cached : null;
    }

    let url = `https://lrclib.net/api/get?track_name=${encodeURIComponent(trackName)}`;
    if (artistName.length > 0) {
      url += `&artist_name=${encodeURIComponent(artistName)}`;
    }
    if (durationSec > 0) {
      url += `&duration=${durationSec}`;
    }

    const req = http.createHttp();
    try {
      const headers: Record<string, string> = {
        'Accept': 'application/json',
        'User-Agent': LRCLIB_USER_AGENT
      };
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: headers,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: LRCLIB_TIMEOUT_MS,
        readTimeout: LRCLIB_TIMEOUT_MS,
        maxLimit: 1024 * 1024
      };
      const resp = await req.request(url, options);
      const status = Number(resp.responseCode);
      if (status < 200 || status >= 300 || typeof resp.result !== 'string' || resp.result.length === 0) {
        if (status === 404) {
          this.rememberLrcLibResult(cacheKey, null);
        }
        return null;
      }
      const parsed = JSON.parse(resp.result) as LrcLibResponse;
      if (!parsed || parsed.instrumental === true) {
        this.rememberLrcLibResult(cacheKey, null);
        return null;
      }
      let result: LyricsData | null = null;
      if (typeof parsed.syncedLyrics === 'string' && parsed.syncedLyrics.trim().length > 0) {
        result = { lrc: parsed.syncedLyrics };
      } else if (typeof parsed.plainLyrics === 'string' && parsed.plainLyrics.trim().length > 0) {
        result = this.buildPlainLyricsData(parsed.plainLyrics, durationMs);
      }
      this.rememberLrcLibResult(cacheKey, result);
      return result;
    } catch (_) {
      // Strictly silent on offline / timeout / network failures
      return null;
    } finally {
      try {
        req.destroy();
      } catch (_) {
        // Ignore destroy error
      }
    }
  }

  private prefetchNextTrack(seq: number): void {
    if (this.destroyed || seq !== this.loadSeq || this.cacheMB <= 0 || this.at + 1 >= this.order.length) {
      return;
    }
    const nextIdx = this.order[this.at + 1];
    if (nextIdx < 0 || nextIdx >= this.queue.length) {
      return;
    }
    const nextTrack = this.queue[nextIdx];
    const src = this.listener.getSource(nextTrack.source);
    if (!src || src.info().playback === 'remote' || src.info().isLocal) {
      return;
    }
    if (this.songCache.lookup(nextTrack.source, nextTrack.id, this.quality) !== null) {
      return;
    }
    src.stream(nextTrack.id, this.quality).then((stream: StreamInfo): Promise<string | null> => {
      if (this.destroyed || seq !== this.loadSeq) {
        return Promise.resolve(null);
      }
      if (!stream || !stream.url || stream.url.startsWith('file://')) {
        return Promise.resolve(null);
      }
      const headers = this.mergeAudioHeaders(src, stream);
      const streamInfo: StreamInfo = {
        url: stream.url,
        type: stream.type,
        quality: stream.quality,
        bitRate: stream.bitRate,
        size: stream.size,
        peak: stream.peak,
        gain: stream.gain,
        headers: headers !== null ? headers : undefined
      };
      return this.songCache.cacheRemote(nextTrack.source, nextTrack.id, streamInfo, this.cacheMB, true);
    }).then((saved: string | null) => {
      if (saved !== null) {
        this.listener.onCacheChanged();
      }
    }).catch(() => {
      // Prefetch is strictly best-effort
    });
  }

  private buildNaturalOrder(length: number): number[] {
    const out: number[] = [];
    for (let i = 0; i < length; i++) {
      out.push(i);
    }
    return out;
  }

  private buildShuffledOrder(length: number, firstIndex: number): number[] {
    const rest: number[] = [];
    for (let i = 0; i < length; i++) {
      if (i !== firstIndex) {
        rest.push(i);
      }
    }
    for (let i = rest.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      const tmp = rest[i];
      rest[i] = rest[j];
      rest[j] = tmp;
    }
    const out: number[] = [firstIndex];
    for (let i = 0; i < rest.length; i++) {
      out.push(rest[i]);
    }
    return out;
  }

  private stopPlaybackInternal(): void {
    this.loadSeq++;
    this.playStateSeq++;
    this.interruptedForResume = false;
    this.isPausingFade = false;
    this.activePlayerLoadSeq = -1;
    this.currentStreamUrl = '';
    this.isRecoveringStream = false;
    this.pendingAutoPlay = false;
    this.pendingSeekMs = -1;
    this.playbackError = '';
    this.currentQuality = '';
    this.isLossless = false;
    this.qualityLabel = '';
    this.isHiRes = false;
    this.isSpatial = false;
    this.isAudioVivid = false;
    this.clearFade();
    this.clearPendingCacheTimer();
    this.songCache.cancelPrefetch();
    this.stopRemotePolling();
    this.activeRemoteSourceId = '';
    this.isPlaying = false;
    this.isBuffering = false;
    this.positionMs = 0;
    this.positionAnchorWallMs = Date.now();
    this.durationMs = 0;
    this.stopLocalPlayerForReload().catch(() => {
      // Ignore
    });
  }

  private buildPersistedSession(): PersistedPlaybackSession {
    return {
      queue: this.queue.slice(),
      order: this.order.slice(),
      at: this.at,
      shuffle: this.shuffle,
      repeat: this.repeat,
      positionMs: Math.round(this.positionMs),
      radio: this.radioName,
      radioSourceId: this.radioSourceId.length > 0 ? this.radioSourceId : undefined,
      radioStationId: this.radioStationId.length > 0 ? this.radioStationId : undefined,
      radioName: this.radioName.length > 0 ? this.radioName : undefined
    };
  }

  private saveSession(force: boolean): void {
    const now = Date.now();
    if (!force && now - this.lastSessionSaveAt < SESSION_SAVE_THROTTLE_MS) {
      return;
    }
    this.lastSessionSaveAt = now;
    if (this.sessionSaving) {
      this.sessionSavePending = true;
      return;
    }
    const payload = this.buildPersistedSession();
    this.writeSessionAsync(payload).catch(() => {
      // Best-effort session persistence
    });
  }

  private async writeSessionAsync(session: PersistedPlaybackSession): Promise<void> {
    this.sessionSaving = true;
    const tmp = `${this.sessionPath}.tmp`;
    let file: fs.File | null = null;
    try {
      const json = JSON.stringify(session);
      file = await fs.open(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      await fs.write(file.fd, json);
      await fs.close(file);
      file = null;
      await fs.rename(tmp, this.sessionPath);
    } catch (_) {
      if (file !== null) {
        try {
          await fs.close(file);
        } catch (_e) {
          // Ignore close error
        }
      }
      try {
        if (fs.accessSync(tmp)) {
          fs.unlinkSync(tmp);
        }
      } catch (_e) {
        // Ignore cleanup error
      }
    } finally {
      this.sessionSaving = false;
      if (this.sessionSavePending && !this.destroyed) {
        this.sessionSavePending = false;
        const nextPayload = this.buildPersistedSession();
        this.writeSessionAsync(nextPayload).catch(() => {
          // Best-effort session persistence
        });
      }
    }
  }

  private saveSessionSync(): void {
    const tmp = `${this.sessionPath}.tmp`;
    let file: fs.File | null = null;
    try {
      const json = JSON.stringify(this.buildPersistedSession());
      file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, json);
      fs.closeSync(file);
      file = null;
      fs.renameSync(tmp, this.sessionPath);
    } catch (_) {
      if (file !== null) {
        try {
          fs.closeSync(file);
        } catch (_e) {
          // Ignore close error
        }
      }
      try {
        if (fs.accessSync(tmp)) {
          fs.unlinkSync(tmp);
        }
      } catch (_e) {
        // Ignore cleanup error
      }
    }
  }

  private isValidOrderPermutation(order: number[], queueLen: number): boolean {
    if (order.length !== queueLen) {
      return false;
    }
    const seen = new Set<number>();
    for (let i = 0; i < order.length; i++) {
      const v = order[i];
      if (typeof v !== 'number' || !Number.isInteger(v) || v < 0 || v >= queueLen || seen.has(v)) {
        return false;
      }
      seen.add(v);
    }
    return true;
  }

  private restoreSession(): void {
    try {
      if (!fs.accessSync(this.sessionPath)) {
        return;
      }
      const raw = fs.readTextSync(this.sessionPath);
      const parsed = JSON.parse(raw) as PersistedPlaybackSession;
      if (!parsed || !Array.isArray(parsed.queue) || parsed.queue.length === 0) {
        return;
      }
      const validQueue: Track[] = [];
      for (let i = 0; i < parsed.queue.length; i++) {
        const t = parsed.queue[i];
        if (t && typeof t === 'object' && typeof t.id === 'string' && typeof t.source === 'string') {
          validQueue.push(t);
        }
      }
      if (validQueue.length === 0) {
        return;
      }
      this.queue = validQueue;
      if (Array.isArray(parsed.order) && this.isValidOrderPermutation(parsed.order, validQueue.length)) {
        this.order = parsed.order.slice();
      } else {
        this.order = this.buildNaturalOrder(validQueue.length);
      }
      this.at = typeof parsed.at === 'number' && Number.isInteger(parsed.at) &&
        parsed.at >= 0 && parsed.at < this.order.length ? parsed.at : 0;
      this.shuffle = Boolean(parsed.shuffle);
      this.repeat = parsed.repeat === RepeatMode.All || parsed.repeat === RepeatMode.One
        ? parsed.repeat
        : RepeatMode.Off;
      this.positionMs = typeof parsed.positionMs === 'number' && Number.isFinite(parsed.positionMs) && parsed.positionMs > 0
        ? parsed.positionMs
        : 0;
      const restoredRadioSourceId = typeof parsed.radioSourceId === 'string' ? parsed.radioSourceId : '';
      const restoredRadioStationId = typeof parsed.radioStationId === 'string' ? parsed.radioStationId : '';
      const restoredRadioName = typeof parsed.radioName === 'string' && parsed.radioName.length > 0
        ? parsed.radioName
        : (typeof parsed.radio === 'string' ? parsed.radio : '');
      if (restoredRadioSourceId.length > 0 && restoredRadioStationId.length > 0) {
        this.radioSourceId = restoredRadioSourceId;
        this.radioStationId = restoredRadioStationId;
        this.radioName = restoredRadioName;
      } else {
        this.clearRadio();
      }
      this.positionAnchorWallMs = Date.now();
      const track = this.getCurrentTrack();
      this.durationMs = track && track.duration > 0 ? track.duration : 0;
      this.emitState();
      if (track) {
        this.listener.onTrackChanged(track);
        this.avSession.updateMetadata(track, this.durationMs).catch(() => {
          // Best-effort metadata update
        });
        const src = this.listener.getSource(track.source);
        if (src) {
          this.fetchLyricsAsync(src, track, this.loadSeq);
        } else {
          this.listener.onLyricsLoaded(track, createEmptyParsedLyrics());
        }
      }
    } catch (_) {
      // Ignore corrupt session file
    }
  }

  destroy(): void {
    this.destroyed = true;
    this.sessionSavePending = false;
    this.saveSessionSync();
    this.clearFade();
    this.clearPendingCacheTimer();
    this.songCache.cancelPrefetch();
    this.songCache.flushDirtyMeta();
    this.stopRemotePolling();
    this.unpinPlaybackPath();
    if (this.avPlayer) {
      const p = this.avPlayer;
      this.avPlayer = null;
      this.avPlayerState = 'released';
      p.release().then(() => {
        this.closeCurrentFd();
      }).catch(() => {
        this.closeCurrentFd();
      });
    } else {
      this.closeCurrentFd();
    }
    this.avSession.destroy().catch(() => {
      // Ignore
    });
  }
}
