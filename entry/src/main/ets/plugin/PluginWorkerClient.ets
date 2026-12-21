/**
 * Main-thread singleton owning the shared PluginWorker ThreadWorker.
 * Routes Worker messages to registered PluginVM proxies, monitors thread liveness
 * via ping/pong heartbeat, and can terminate() a truly wedged Worker thread
 * (infinite JS loop) without freezing the ArkUI main thread.
 * Strict ArkTS compliant.
 */

import { ErrorEvent, MessageEvents, worker } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MainToWorkerMsg, WorkerToMainMsg } from './PluginWorkerProtocol';

const LOG_DOMAIN = 0x0001;
const LOG_TAG = 'PluginWorkerClient';
const WORKER_SCRIPT_URL = 'entry/ets/workers/PluginWorker.ets';
const LIVENESS_GRACE_MS = 1500;

export interface PluginWorkerListener {
  onWorkerMessage(msg: WorkerToMainMsg): void;
  onWorkerTerminated(reason: string): void;
}

class PluginWorkerClientImpl {
  private threadWorker: worker.ThreadWorker | null = null;
  private listeners: Map<string, PluginWorkerListener> = new Map<string, PluginWorkerListener>();
  private nextPingId: number = 1;
  private pendingPingTimers: Map<number, number> = new Map<number, number>();
  private probeInFlight: boolean = false;

  register(vmId: string, listener: PluginWorkerListener): void {
    this.listeners.set(vmId, listener);
  }

  unregister(vmId: string): void {
    this.listeners.delete(vmId);
  }

  send(msg: MainToWorkerMsg): boolean {
    const w = this.ensureWorker();
    if (w === null) {
      return false;
    }
    try {
      w.postMessage(msg);
      return true;
    } catch (e) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'postMessage failed: %{public}s', String(e));
      return false;
    }
  }

  /**
   * Probes whether the Worker event loop is still responsive.
   * If a plugin stuck in a synchronous infinite loop prevents pong within grace period,
   * terminates the Worker thread cleanly so the next plugin call gets a fresh thread.
   */
  probeLivenessAndRecover(reason: string): void {
    if (this.threadWorker === null || this.probeInFlight) {
      return;
    }
    const pingId = this.nextPingId++;
    this.probeInFlight = true;
    const timerId = setTimeout(() => {
      this.pendingPingTimers.delete(pingId);
      this.probeInFlight = false;
      hilog.error(LOG_DOMAIN, LOG_TAG, 'PluginWorker unresponsive (%{public}s); terminating worker', reason);
      this.terminateAndNotify(`Plugin worker unresponsive (${reason})`);
    }, LIVENESS_GRACE_MS);
    this.pendingPingTimers.set(pingId, timerId);

    const ok = this.send({ type: 'ping', pingId });
    if (!ok) {
      clearTimeout(timerId);
      this.pendingPingTimers.delete(pingId);
      this.probeInFlight = false;
    }
  }

  terminateAndNotify(reason: string): void {
    this.clearPendingPings();
    const w = this.threadWorker;
    this.threadWorker = null;
    if (w !== null) {
      try {
        w.terminate();
      } catch (e) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'worker.terminate() warning: %{public}s', String(e));
      }
    }
    const targets: PluginWorkerListener[] = [];
    this.listeners.forEach((listener: PluginWorkerListener) => {
      targets.push(listener);
    });
    this.listeners.clear();
    for (let i = 0; i < targets.length; i++) {
      try {
        targets[i].onWorkerTerminated(reason);
      } catch (_) {
        // ignore listener error during teardown
      }
    }
  }

  private clearPendingPings(): void {
    this.probeInFlight = false;
    this.pendingPingTimers.forEach((handle: number) => {
      clearTimeout(handle);
    });
    this.pendingPingTimers.clear();
  }

  private ensureWorker(): worker.ThreadWorker | null {
    if (this.threadWorker !== null) {
      return this.threadWorker;
    }
    try {
      const w = new worker.ThreadWorker(WORKER_SCRIPT_URL);
      w.onmessage = (event: MessageEvents): void => {
        const msg = event.data as WorkerToMainMsg;
        if (!msg || typeof msg.type !== 'string') {
          return;
        }
        if (msg.type === 'pong') {
          const pingId = msg.pingId ?? 0;
          const timerId = this.pendingPingTimers.get(pingId);
          if (timerId !== undefined) {
            clearTimeout(timerId);
            this.pendingPingTimers.delete(pingId);
          }
          if (this.pendingPingTimers.size === 0) {
            this.probeInFlight = false;
          }
          return;
        }
        const vmId = msg.vmId ?? '';
        const listener = this.listeners.get(vmId);
        if (listener !== undefined) {
          listener.onWorkerMessage(msg);
        }
      };
      w.onmessageerror = (event: MessageEvents): void => {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'Main worker messageerror: %{public}s', String(event.data));
      };
      w.onerror = (event: ErrorEvent): void => {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'PluginWorker crashed: %{public}s', event.message);
        this.terminateAndNotify(`Plugin worker error: ${event.message}`);
      };
      w.onexit = (code: number): void => {
        hilog.info(LOG_DOMAIN, LOG_TAG, 'PluginWorker exited code=%{public}d', code);
        if (this.threadWorker === w) {
          this.clearPendingPings();
          this.threadWorker = null;
        }
      };
      this.threadWorker = w;
      return w;
    } catch (e) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to spawn PluginWorker: %{public}s', String(e));
      return null;
    }
  }
}

export const PluginWorkerClient = new PluginWorkerClientImpl();
