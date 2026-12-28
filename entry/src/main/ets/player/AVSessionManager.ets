import { avSession } from '@kit.AVSessionKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { WantAgent, common, wantAgent } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Track, artistsDisplay, sizedImageUrl } from '../model/MusicModels';

export interface AVSessionCallbacks {
  onPlay: () => void;
  onPause: () => void;
  onPlayNext: () => void;
  onPlayPrevious: () => void;
  onSeek: (positionMs: number) => void;
  onToggleFavorite: () => void;
}

const LOG_DOMAIN: number = 0x0001;
const LOG_TAG: string = 'AVSessionManager';
const MAX_BG_RETRIES: number = 3;
const BG_RETRY_BASE_MS: number = 5000;
// Keep AUDIO_PLAYBACK continuous task alive briefly after pause / track end so
// lock-screen & control-center Play/Next/Previous taps are never dropped by OS suspend.
const BG_PAUSE_GRACE_MS: number = 120 * 1000;

export class AVSessionManager {
  private context: common.UIAbilityContext | null = null;
  private session: avSession.AVSession | null = null;
  private callbacks: AVSessionCallbacks | null = null;
  private initPromise: Promise<void> | null = null;
  private sessionActive: boolean = false;
  private bgRunning: boolean = false;
  private desiredBgRunning: boolean = false;
  private bgTransitioning: boolean = false;
  private bgTransitionPromise: Promise<void> | null = null;
  private bgStopGraceTimer: number = -1;
  private bgRetryTimer: number = -1;
  private bgCancelRegistered: boolean = false;
  private bgRetryCount: number = 0;
  private bgNextRetryAt: number = 0;
  private stateSyncSeq: number = 0;
  private lastDurationMs: number = 0;
  private destroyed: boolean = false;

  private readonly onContinuousTaskCancel = (info: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
    hilog.warn(
      LOG_DOMAIN,
      LOG_TAG,
      'Continuous background task cancelled by OS: reason=%{public}d id=%{public}d',
      info ? info.reason : -1,
      info ? info.id : -1
    );
    this.bgRunning = false;
    if (this.destroyed) {
      return;
    }
    // If playback is actively running (not inside pause grace period), re-arm background task.
    if (this.desiredBgRunning && this.bgStopGraceTimer === -1) {
      this.resetBackgroundRetry();
      this.ensureBackgroundRunning(true).catch(() => {
        // Handled inside ensureBackgroundRunning
      });
    }
  };

  async init(context: common.UIAbilityContext, callbacks: AVSessionCallbacks): Promise<void> {
    this.context = context;
    this.callbacks = callbacks;
    this.destroyed = false;
    if (this.session !== null) {
      return;
    }
    if (this.initPromise !== null) {
      await this.initPromise;
      return;
    }
    const task = this.initInternal(context);
    this.initPromise = task;
    try {
      await task;
    } finally {
      if (this.initPromise === task) {
        this.initPromise = null;
      }
    }
  }

  private async ensureSessionReady(): Promise<avSession.AVSession | null> {
    if (this.destroyed) {
      return null;
    }
    if (this.session !== null) {
      return this.session;
    }
    if (this.context !== null && this.callbacks !== null) {
      await this.init(this.context, this.callbacks);
    }
    return this.session;
  }

  private async initInternal(context: common.UIAbilityContext): Promise<void> {
    try {
      const session = await avSession.createAVSession(context, 'MollyMusic', 'audio');
      if (this.destroyed) {
        try {
          await session.destroy();
        } catch (_) {
          // Ignore cleanup error
        }
        return;
      }
      this.session = session;
      this.registerCallbacks(session);
      this.registerContinuousTaskCancelListener();
      await this.attachLaunchAbility(context, session);
      await this.ensureActivated(session, true);
      hilog.info(LOG_DOMAIN, LOG_TAG, 'AVSession initialized and activated');
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'createAVSession failed: %{public}s', String(err));
      this.session = null;
      this.sessionActive = false;
    }
  }

  private async ensureActivated(session: avSession.AVSession, force: boolean): Promise<void> {
    if (this.destroyed) {
      return;
    }
    if (this.sessionActive && !force) {
      return;
    }
    try {
      await session.activate();
      this.sessionActive = true;
    } catch (err) {
      this.sessionActive = false;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'session.activate failed: %{public}s', String(err));
    }
  }

  resetBackgroundRetry(): void {
    this.clearBgRetryTimer();
    this.bgRetryCount = 0;
    this.bgNextRetryAt = 0;
  }

  private clearBgRetryTimer(): void {
    if (this.bgRetryTimer !== -1) {
      clearTimeout(this.bgRetryTimer);
      this.bgRetryTimer = -1;
    }
  }

  private scheduleBgRetryTimer(): void {
    this.clearBgRetryTimer();
    if (this.destroyed || !this.desiredBgRunning || this.bgRunning || this.bgRetryCount >= MAX_BG_RETRIES) {
      return;
    }
    const delayMs = Math.max(250, this.bgNextRetryAt - Date.now());
    this.bgRetryTimer = setTimeout(() => {
      this.bgRetryTimer = -1;
      if (this.destroyed || !this.desiredBgRunning || this.bgRunning) {
        return;
      }
      this.ensureBackgroundRunning(true).catch(() => {
        // Handled inside ensureBackgroundRunning
      });
    }, delayMs);
  }

  private registerContinuousTaskCancelListener(): void {
    if (this.bgCancelRegistered || this.destroyed) {
      return;
    }
    try {
      backgroundTaskManager.on('continuousTaskCancel', this.onContinuousTaskCancel);
      this.bgCancelRegistered = true;
    } catch (_) {
      // API 12-14 devices do not support continuousTaskCancel listener
    }
  }

  private unregisterContinuousTaskCancelListener(): void {
    if (!this.bgCancelRegistered) {
      return;
    }
    this.bgCancelRegistered = false;
    try {
      backgroundTaskManager.off('continuousTaskCancel', this.onContinuousTaskCancel);
    } catch (_) {
      // Ignore cleanup error
    }
  }

  private clearBgStopGraceTimer(): void {
    if (this.bgStopGraceTimer !== -1) {
      clearTimeout(this.bgStopGraceTimer);
      this.bgStopGraceTimer = -1;
    }
  }

  private scheduleBgStopGrace(): void {
    this.clearBgStopGraceTimer();
    if (this.destroyed || (!this.bgRunning && !this.desiredBgRunning)) {
      return;
    }
    this.bgStopGraceTimer = setTimeout(() => {
      this.bgStopGraceTimer = -1;
      if (this.destroyed) {
        return;
      }
      this.ensureBackgroundRunning(false).catch(() => {
        // Handled inside ensureBackgroundRunning
      });
    }, BG_PAUSE_GRACE_MS);
  }

  private onControlCommandReceived(cmdName: string, mode: 'keepAlive' | 'pause' | 'neutral'): void {
    if (this.destroyed) {
      return;
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Received AVSession command: %{public}s', cmdName);
    if (mode === 'keepAlive') {
      this.clearBgStopGraceTimer();
      this.resetBackgroundRetry();
      this.ensureBackgroundRunning(true).catch(() => {
        // Handled inside ensureBackgroundRunning
      });
    } else if (mode === 'pause') {
      if (this.bgRunning || this.desiredBgRunning) {
        this.scheduleBgStopGrace();
      }
    } else if (this.bgStopGraceTimer !== -1) {
      // Extend an already-active pause grace window without disrupting active playback
      this.scheduleBgStopGrace();
    }
  }

  private safeInvoke(fn: () => void): void {
    try {
      fn();
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVSession callback error: %{public}s', String(err));
    }
  }

  private registerCallbacks(session: avSession.AVSession): void {
    try {
      session.on('play', () => {
        this.onControlCommandReceived('play', 'keepAlive');
        if (this.callbacks) {
          this.safeInvoke(() => this.callbacks!.onPlay());
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('pause', () => {
        this.onControlCommandReceived('pause', 'pause');
        if (this.callbacks) {
          this.safeInvoke(() => this.callbacks!.onPause());
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('stop', () => {
        this.onControlCommandReceived('stop', 'pause');
        if (this.callbacks) {
          this.safeInvoke(() => this.callbacks!.onPause());
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('playNext', () => {
        this.onControlCommandReceived('playNext', 'keepAlive');
        if (this.callbacks) {
          this.safeInvoke(() => this.callbacks!.onPlayNext());
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('playPrevious', () => {
        this.onControlCommandReceived('playPrevious', 'keepAlive');
        if (this.callbacks) {
          this.safeInvoke(() => this.callbacks!.onPlayPrevious());
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('seek', (time: number) => {
        this.onControlCommandReceived('seek', 'neutral');
        if (this.callbacks && Number.isFinite(time) && time >= 0) {
          this.safeInvoke(() => this.callbacks!.onSeek(time));
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('toggleFavorite', (_assetId: string) => {
        this.onControlCommandReceived('toggleFavorite', 'neutral');
        if (this.callbacks) {
          this.safeInvoke(() => this.callbacks!.onToggleFavorite());
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
  }

  private async attachLaunchAbility(
    context: common.UIAbilityContext,
    session: avSession.AVSession
  ): Promise<void> {
    try {
      const agent = await this.buildWantAgent(context);
      if (agent === null) {
        return;
      }
      await session.setLaunchAbility(agent);
    } catch (_) {
      // Non-fatal
    }
  }

  private async buildWantAgent(context: common.UIAbilityContext): Promise<WantAgent | null> {
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: context.abilityInfo.bundleName,
            abilityName: context.abilityInfo.name
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      return await wantAgent.getWantAgent(info);
    } catch (_) {
      return null;
    }
  }

  async updateMetadata(track: Track | null, durationMs: number, displayTags: number = 0): Promise<void> {
    if (this.destroyed || !track) {
      return;
    }
    const session = await this.ensureSessionReady();
    if (this.destroyed || !session) {
      return;
    }
    try {
      const albumName = track.album ? track.album.name : '';
      const rawImage = track.album ? track.album.imageUrl : undefined;
      const cover = sizedImageUrl(rawImage, 512);
      const safeDur = Number.isFinite(durationMs) && durationMs > 0
        ? durationMs
        : (Number.isFinite(track.duration) && track.duration > 0 ? track.duration : 0);
      this.lastDurationMs = Math.max(0, Math.round(safeDur));
      const metadata: avSession.AVMetadata = {
        assetId: `${track.source}:${track.id}`,
        title: track.name || '',
        artist: artistsDisplay(track.artists),
        album: albumName,
        duration: this.lastDurationMs
      };
      if (displayTags > 0) {
        metadata.displayTags = displayTags;
      }
      if (cover.length > 0 && (cover.startsWith('http://') || cover.startsWith('https://'))) {
        metadata.mediaImage = cover;
      }
      await session.setAVMetadata(metadata);
      await this.ensureActivated(session, true);
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'setAVMetadata failed: %{public}s', String(err));
    }
  }

  async updatePlaybackState(
    playing: boolean,
    buffering: boolean,
    positionMs: number,
    isFavorite: boolean,
    durationMs?: number
  ): Promise<void> {
    if (this.destroyed) {
      return;
    }
    const seq = ++this.stateSyncSeq;

    // Manage background AUDIO_PLAYBACK task independently so it never blocks or
    // reorders AVPlaybackState updates, and keep a grace period on pause/track-end
    // so the OS does not freeze the process while the user taps lock-screen controls.
    if (playing || buffering) {
      this.clearBgStopGraceTimer();
      this.ensureBackgroundRunning(true).catch(() => {
        // Handled inside ensureBackgroundRunning
      });
    } else {
      this.scheduleBgStopGrace();
    }

    const session = await this.ensureSessionReady();
    if (this.destroyed || !session || seq !== this.stateSyncSeq) {
      return;
    }
    try {
      if (playing) {
        await this.ensureActivated(session, false);
        if (this.destroyed || seq !== this.stateSyncSeq) {
          return;
        }
      }
      let state = avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
      if (buffering) {
        state = avSession.PlaybackState.PLAYBACK_STATE_PREPARE;
      } else if (playing) {
        state = avSession.PlaybackState.PLAYBACK_STATE_PLAY;
      }
      const safePos = Number.isFinite(positionMs) && positionMs > 0 ? Math.round(positionMs) : 0;
      const effectiveDur = (durationMs !== undefined && Number.isFinite(durationMs) && durationMs > 0)
        ? Math.round(durationMs)
        : this.lastDurationMs;
      // HarmonyOS AVPlaybackState::IsValid() strictly requires speed > 0 (0.0 throws Error 401);
      // play vs pause is communicated via `state`.
      const playbackState: avSession.AVPlaybackState = {
        state: state,
        speed: 1.0,
        position: {
          elapsedTime: safePos,
          updateTime: Date.now()
        },
        isFavorite: Boolean(isFavorite)
      };
      if (effectiveDur > 0) {
        playbackState.duration = effectiveDur;
      }
      await session.setAVPlaybackState(playbackState);
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'setAVPlaybackState failed: %{public}s', String(err));
    }
  }

  private async ensureBackgroundRunning(active: boolean): Promise<void> {
    if (this.destroyed) {
      return;
    }
    this.desiredBgRunning = active;
    if (!active) {
      this.clearBgRetryTimer();
    }
    if (!this.context) {
      return;
    }
    if (this.bgTransitioning) {
      return;
    }
    if (active && !this.bgRunning) {
      if (this.bgRetryCount >= MAX_BG_RETRIES || Date.now() < this.bgNextRetryAt) {
        if (this.bgRetryCount < MAX_BG_RETRIES) {
          this.scheduleBgRetryTimer();
        }
        return;
      }
    }
    this.bgTransitioning = true;
    const task = this.runBackgroundTransitionLoop();
    this.bgTransitionPromise = task;
    try {
      await task;
    } finally {
      this.bgTransitioning = false;
      if (this.bgTransitionPromise === task) {
        this.bgTransitionPromise = null;
      }
    }
  }

  private async runBackgroundTransitionLoop(): Promise<void> {
    while (this.context !== null && this.bgRunning !== this.desiredBgRunning) {
      const target = this.desiredBgRunning;
      if (target && this.destroyed) {
        break;
      }
      if (target && (this.bgRetryCount >= MAX_BG_RETRIES || Date.now() < this.bgNextRetryAt)) {
        if (this.bgRetryCount < MAX_BG_RETRIES) {
          this.scheduleBgRetryTimer();
        }
        break;
      }
      try {
        if (target) {
          const agent = await this.buildWantAgent(this.context);
          if (agent === null) {
            this.bgRetryCount++;
            this.bgNextRetryAt = Date.now() + BG_RETRY_BASE_MS * Math.pow(2, this.bgRetryCount - 1);
            this.scheduleBgRetryTimer();
            break;
          }
          await backgroundTaskManager.startBackgroundRunning(
            this.context,
            backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK,
            agent
          );
          this.bgRunning = true;
          this.clearBgRetryTimer();
          this.bgRetryCount = 0;
          this.bgNextRetryAt = 0;
          hilog.info(LOG_DOMAIN, LOG_TAG, 'Background AUDIO_PLAYBACK task started');
        } else {
          await backgroundTaskManager.stopBackgroundRunning(this.context);
          this.bgRunning = false;
          hilog.info(LOG_DOMAIN, LOG_TAG, 'Background AUDIO_PLAYBACK task stopped');
        }
      } catch (err) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'Background task transition(%{public}s) failed: %{public}s',
          target ? 'start' : 'stop', String(err));
        if (target) {
          this.bgRetryCount++;
          this.bgNextRetryAt = Date.now() + BG_RETRY_BASE_MS * Math.pow(2, this.bgRetryCount - 1);
          this.scheduleBgRetryTimer();
        } else {
          this.bgRunning = false;
        }
        break;
      }
    }
  }

  async destroy(): Promise<void> {
    this.destroyed = true;
    this.callbacks = null;
    this.desiredBgRunning = false;
    this.sessionActive = false;
    this.clearBgStopGraceTimer();
    this.clearBgRetryTimer();
    this.unregisterContinuousTaskCancelListener();
    if (this.initPromise !== null) {
      try {
        await this.initPromise;
      } catch (_) {
        // Ignore
      }
    }
    if (this.bgTransitionPromise !== null) {
      try {
        await this.bgTransitionPromise;
      } catch (_) {
        // Ignore
      }
    }
    if (this.bgRunning && this.context !== null) {
      try {
        await backgroundTaskManager.stopBackgroundRunning(this.context);
      } catch (_) {
        // Ignore
      }
      this.bgRunning = false;
    }
    const session = this.session;
    this.session = null;
    if (!session) {
      return;
    }
    try { session.off('play'); } catch (_) { /* ignore */ }
    try { session.off('pause'); } catch (_) { /* ignore */ }
    try { session.off('stop'); } catch (_) { /* ignore */ }
    try { session.off('playNext'); } catch (_) { /* ignore */ }
    try { session.off('playPrevious'); } catch (_) { /* ignore */ }
    try { session.off('seek'); } catch (_) { /* ignore */ }
    try { session.off('toggleFavorite'); } catch (_) { /* ignore */ }
    try {
      await session.deactivate();
    } catch (_) {
      // Ignore
    }
    try {
      await session.destroy();
    } catch (_) {
      // Ignore
    }
  }
}
