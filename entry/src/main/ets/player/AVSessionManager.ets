import { avSession } from '@kit.AVSessionKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { WantAgent, common, wantAgent } from '@kit.AbilityKit';
import { Track, artistsDisplay, sizedImageUrl } from '../model/MusicModels';

export interface AVSessionCallbacks {
  onPlay: () => void;
  onPause: () => void;
  onPlayNext: () => void;
  onPlayPrevious: () => void;
  onSeek: (positionMs: number) => void;
  onToggleFavorite: () => void;
}

const MAX_BG_RETRIES: number = 3;
const BG_RETRY_BASE_MS: number = 5000;

export class AVSessionManager {
  private context: common.UIAbilityContext | null = null;
  private session: avSession.AVSession | null = null;
  private callbacks: AVSessionCallbacks | null = null;
  private initPromise: Promise<void> | null = null;
  private bgRunning: boolean = false;
  private desiredBgRunning: boolean = false;
  private bgTransitioning: boolean = false;
  private bgTransitionPromise: Promise<void> | null = null;
  private bgRetryCount: number = 0;
  private bgNextRetryAt: number = 0;
  private destroyed: boolean = false;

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
      await this.attachLaunchAbility(context, session);
      await session.activate();
    } catch (_) {
      // Gracefully degrade in previewer/emulator environments without AVSession support
      this.session = null;
    }
  }

  resetBackgroundRetry(): void {
    this.bgRetryCount = 0;
    this.bgNextRetryAt = 0;
  }

  private safeInvoke(fn: () => void): void {
    try {
      fn();
    } catch (_) {
      // Never let a control callback error crash the AVSession event loop
    }
  }

  private registerCallbacks(session: avSession.AVSession): void {
    try {
      session.on('play', () => {
        if (this.callbacks) {
          this.safeInvoke(() => this.callbacks!.onPlay());
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('pause', () => {
        if (this.callbacks) {
          this.safeInvoke(() => this.callbacks!.onPause());
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('stop', () => {
        if (this.callbacks) {
          this.safeInvoke(() => this.callbacks!.onPause());
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('playNext', () => {
        if (this.callbacks) {
          this.safeInvoke(() => this.callbacks!.onPlayNext());
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('playPrevious', () => {
        if (this.callbacks) {
          this.safeInvoke(() => this.callbacks!.onPlayPrevious());
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('seek', (time: number) => {
        if (this.callbacks && Number.isFinite(time) && time >= 0) {
          this.safeInvoke(() => this.callbacks!.onSeek(time));
        }
      });
    } catch (_) {
      // Ignore unsupported callback
    }
    try {
      session.on('toggleFavorite', (_assetId: string) => {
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
    if (this.destroyed || !this.session || !track) {
      return;
    }
    try {
      const albumName = track.album ? track.album.name : '';
      const rawImage = track.album ? track.album.imageUrl : undefined;
      const cover = sizedImageUrl(rawImage, 512);
      const safeDur = Number.isFinite(durationMs) && durationMs > 0
        ? durationMs
        : (Number.isFinite(track.duration) && track.duration > 0 ? track.duration : 0);
      const metadata: avSession.AVMetadata = {
        assetId: `${track.source}:${track.id}`,
        title: track.name || '',
        artist: artistsDisplay(track.artists),
        album: albumName,
        duration: Math.max(0, Math.round(safeDur))
      };
      if (displayTags > 0) {
        metadata.displayTags = displayTags;
      }
      if (cover.length > 0 && (cover.startsWith('http://') || cover.startsWith('https://'))) {
        metadata.mediaImage = cover;
      }
      await this.session.setAVMetadata(metadata);
    } catch (_) {
      // Best-effort metadata sync
    }
  }

  async updatePlaybackState(
    playing: boolean,
    buffering: boolean,
    positionMs: number,
    isFavorite: boolean
  ): Promise<void> {
    if (this.destroyed) {
      return;
    }
    if (playing) {
      await this.ensureBackgroundRunning(true);
    } else if (!buffering) {
      await this.ensureBackgroundRunning(false);
    }

    if (this.destroyed || !this.session) {
      return;
    }
    try {
      let state = avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
      if (buffering) {
        state = avSession.PlaybackState.PLAYBACK_STATE_PREPARE;
      } else if (playing) {
        state = avSession.PlaybackState.PLAYBACK_STATE_PLAY;
      }
      const safePos = Number.isFinite(positionMs) && positionMs > 0 ? Math.round(positionMs) : 0;
      const playbackState: avSession.AVPlaybackState = {
        state: state,
        speed: playing ? 1.0 : 0.0,
        position: {
          elapsedTime: safePos,
          updateTime: Date.now()
        },
        isFavorite: Boolean(isFavorite)
      };
      await this.session.setAVPlaybackState(playbackState);
    } catch (_) {
      // Best-effort playback state sync
    }
  }

  private async ensureBackgroundRunning(active: boolean): Promise<void> {
    this.desiredBgRunning = active;
    if (!this.context) {
      return;
    }
    if (this.bgTransitioning) {
      return;
    }
    if (active && !this.bgRunning) {
      if (this.bgRetryCount >= MAX_BG_RETRIES || Date.now() < this.bgNextRetryAt) {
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
      if (target && (this.bgRetryCount >= MAX_BG_RETRIES || Date.now() < this.bgNextRetryAt)) {
        break;
      }
      try {
        if (target) {
          const agent = await this.buildWantAgent(this.context);
          if (agent === null) {
            this.bgRetryCount++;
            this.bgNextRetryAt = Date.now() + BG_RETRY_BASE_MS * Math.pow(2, this.bgRetryCount - 1);
            break;
          }
          await backgroundTaskManager.startBackgroundRunning(
            this.context,
            backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK,
            agent
          );
          this.bgRunning = true;
          this.bgRetryCount = 0;
          this.bgNextRetryAt = 0;
        } else {
          await backgroundTaskManager.stopBackgroundRunning(this.context);
          this.bgRunning = false;
        }
      } catch (_) {
        if (target) {
          this.bgRetryCount++;
          this.bgNextRetryAt = Date.now() + BG_RETRY_BASE_MS * Math.pow(2, this.bgRetryCount - 1);
        }
        // Ignore permission / previewer failures gracefully and exit loop
        break;
      }
    }
  }

  async destroy(): Promise<void> {
    this.destroyed = true;
    this.callbacks = null;
    this.desiredBgRunning = false;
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
