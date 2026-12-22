/**
 * Main-thread proxy for a single plugin's isolated JSVM instance running inside
 * the shared PluginWorker ThreadWorker.
 * Preserves synchronous settings/storage mirrors for instant UI/header reads while
 * keeping all JSVM execution, transpilation, HTTP fetches, crypto, and storage I/O
 * completely off the ArkUI main thread.
 * Strict ArkTS compliant.
 */

import { fileIo as fs } from '@kit.CoreFileKit';
import { common, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  MusicError,
  PluginManifest,
  RedirectOptions,
  SignInPrompt,
  WebSignInOptions
} from '../model/MusicModels';
import { PluginHostCallbacks } from '../store/AppStoreContract';
import { extractHostname, networkAllowsHost } from './RequestHeadersEngine';
import { RedirectCancelHandle, waitForLocalRedirect } from './RedirectServer';
import { VirtualStreamBridge } from './VirtualStreamBridge';
import { VirtualExecResult, YouTubeExtractor } from './YouTubeExtractor';
import { RemoteBridgeConfig, RemoteHelperBridge } from './RemoteHelperBridge';
import { PluginWorkerClient, PluginWorkerListener } from './PluginWorkerClient';
import { WorkerToMainMsg } from './PluginWorkerProtocol';
import {
  asyncErrorJson,
  AsyncSpawnExecPayload,
  AsyncSpawnExecReply,
  CookieReply,
  cookieStringHasAllNames,
  extractBaseCommand,
  mapErrorCode,
  WaitRedirectPayload,
  WebSignInPayload,
  writeFileAtomic
} from './PluginWorkerHelpers';

const LOG_DOMAIN = 0x0001;
const LOG_TAG = 'PluginVM';
const VM_MEMORY_LIMIT_MB = 128;
export const DEFAULT_CALL_TIMEOUT_MS = 60 * 1000;
export const SIGN_IN_TIMEOUT_MS = 5 * 60 * 1000;
const VERIFY_LOAD_TIMEOUT_MS = 15 * 1000;

let nextVmInstanceSeq: number = 1;

interface PendingCall {
  resolve: (json: string) => void;
  reject: (err: MusicError) => void;
  timerId: number;
}

interface PendingCreate {
  resolve: () => void;
  reject: (err: MusicError) => void;
  timerId: number;
}

export class PluginVM implements PluginWorkerListener {
  readonly manifest: PluginManifest;
  readonly pluginDir: string;
  readonly dataDir: string;

  private readonly context: common.UIAbilityContext;
  private readonly callbacks: PluginHostCallbacks;
  private readonly locales: Map<string, Record<string, string>>;

  private settingsMap: Map<string, string> = new Map<string, string>();
  private storageMap: Map<string, string> = new Map<string, string>();
  private pendingCalls: Map<number, PendingCall> = new Map<number, PendingCall>();
  private pendingCreate: PendingCreate | null = null;
  private activeRedirectCancels: Set<RedirectCancelHandle> = new Set<RedirectCancelHandle>();

  private vmId: string = '';
  private generation: number = 0;
  private nextCallId: number = 1;
  private started: boolean = false;
  private lastUsedAt: number = 0;
  private languageOverride: string = '';
  private remoteBridge: RemoteBridgeConfig = { url: '', token: '' };

  constructor(
    manifest: PluginManifest,
    pluginDir: string,
    dataDir: string,
    locales: Map<string, Record<string, string>>,
    context: common.UIAbilityContext,
    callbacks: PluginHostCallbacks
  ) {
    this.manifest = manifest;
    this.pluginDir = pluginDir;
    this.dataDir = dataDir;
    this.locales = locales;
    this.context = context;
    this.callbacks = callbacks;
    this.loadPersistedFiles();
  }

  setLanguage(lang: 'zh-CN' | 'en'): void {
    this.languageOverride = lang;
    if (this.started && this.vmId.length > 0) {
      const dict = this.getLocaleDict();
      PluginWorkerClient.send({
        type: 'set_language',
        vmId: this.vmId,
        gen: this.generation,
        language: this.getLanguage(),
        localeDictJson: dict !== undefined ? JSON.stringify(dict) : ''
      });
    }
  }

  setRemoteBridge(url: string, token: string): void {
    this.remoteBridge = {
      url: RemoteHelperBridge.normalizeBaseUrl(url),
      token: token.trim()
    };
    if (this.started && this.vmId.length > 0) {
      PluginWorkerClient.send({
        type: 'set_remote_bridge',
        vmId: this.vmId,
        gen: this.generation,
        hasRemoteBridge: this.remoteBridge.url.length > 0
      });
    }
  }

  getLanguage(): string {
    if (this.languageOverride.length > 0) {
      return this.languageOverride;
    }
    return this.callbacks.getLanguage();
  }

  getLocaleDict(): Record<string, string> | undefined {
    const lang = this.getLanguage();
    const exact = this.locales.get(lang);
    if (exact !== undefined) {
      return exact;
    }
    const dash = lang.indexOf('-');
    if (dash > 0) {
      const prefix = lang.substring(0, dash);
      return this.locales.get(prefix);
    }
    return undefined;
  }

  getSetting(key: string): string {
    return this.settingsMap.get(key) ?? '';
  }

  setSettingLocal(key: string, value: string): void {
    const prev = this.settingsMap.get(key) ?? '';
    if (prev === value) {
      return;
    }
    if (value.length === 0) {
      this.settingsMap.delete(key);
    } else {
      this.settingsMap.set(key, value);
    }
    this.persistSettings();
    if (this.started && this.vmId.length > 0) {
      PluginWorkerClient.send({
        type: 'set_setting',
        vmId: this.vmId,
        gen: this.generation,
        key,
        value
      });
    }
  }

  getStorageRaw(key: string): string {
    const rawJson = this.storageMap.get(key);
    if (rawJson === undefined) {
      return '';
    }
    try {
      const parsed: Object = JSON.parse(rawJson) as Object;
      if (typeof parsed === 'string') {
        return parsed;
      }
      if (typeof parsed === 'number' || typeof parsed === 'boolean') {
        return String(parsed);
      }
      return '';
    } catch (_) {
      return '';
    }
  }

  isStarted(): boolean {
    return this.started;
  }

  getLastUsedAt(): number {
    return this.lastUsedAt;
  }

  isBusy(): boolean {
    return this.pendingCalls.size > 0 || this.activeRedirectCancels.size > 0;
  }

  evictIfIdle(maxIdleMs: number, now: number = Date.now()): boolean {
    if (!this.started || this.isBusy()) {
      return false;
    }
    if (now - this.lastUsedAt < maxIdleMs) {
      return false;
    }
    this.resetInternal(`Plugin "${this.manifest.id}" VM evicted after idle`, true);
    return true;
  }

  ensureStarted(): void {
    if (this.started) {
      this.lastUsedAt = Date.now();
      return;
    }
    this.generation++;
    const currentGen = this.generation;
    const currentVmId = `molly_${this.manifest.id}_${nextVmInstanceSeq++}_${currentGen}`;
    this.vmId = currentVmId;

    const settingsObj: Record<string, string> = {};
    this.settingsMap.forEach((v: string, k: string) => {
      settingsObj[k] = v;
    });
    const storageObj: Record<string, string> = {};
    this.storageMap.forEach((v: string, k: string) => {
      storageObj[k] = v;
    });
    const dict = this.getLocaleDict();

    PluginWorkerClient.register(currentVmId, this);
    const sent = PluginWorkerClient.send({
      type: 'create',
      vmId: currentVmId,
      gen: currentGen,
      pluginId: this.manifest.id,
      mainRelPath: this.manifest.main,
      pluginDir: this.pluginDir,
      dataDir: this.dataDir,
      networkPermissions: this.manifest.permissions.network.slice(),
      processPermissions: this.manifest.permissions.process.slice(),
      hasRemoteBridge: this.remoteBridge.url.length > 0,
      language: this.getLanguage(),
      localeDictJson: dict !== undefined ? JSON.stringify(dict) : '',
      settingsJson: JSON.stringify(settingsObj),
      storageJson: JSON.stringify(storageObj),
      memoryLimitMB: VM_MEMORY_LIMIT_MB
    });
    if (!sent) {
      PluginWorkerClient.unregister(currentVmId);
      this.vmId = '';
      throw new MusicError('unknown', `Failed to start plugin worker for "${this.manifest.id}"`);
    }
    this.started = true;
    this.lastUsedAt = Date.now();
  }

  ensureStartedAsync(timeoutMs: number = VERIFY_LOAD_TIMEOUT_MS): Promise<void> {
    if (this.started) {
      this.lastUsedAt = Date.now();
      if (this.pendingCreate !== null) {
        return new Promise<void>((resolve, reject) => {
          const prev = this.pendingCreate!;
          this.pendingCreate = {
            resolve: () => {
              prev.resolve();
              resolve();
            },
            reject: (err: MusicError) => {
              prev.reject(err);
              reject(err);
            },
            timerId: prev.timerId
          };
        });
      }
      return Promise.resolve();
    }

    return new Promise<void>((resolve, reject) => {
      const timerId = setTimeout(() => {
        if (this.pendingCreate !== null && this.pendingCreate.timerId === timerId) {
          this.pendingCreate = null;
          const msg = `Plugin "${this.manifest.id}" timed out while loading`;
          this.resetInternal(msg, true);
          reject(new MusicError('timeout', msg));
        }
      }, timeoutMs);

      this.pendingCreate = { resolve, reject, timerId };
      try {
        this.ensureStarted();
      } catch (e) {
        clearTimeout(timerId);
        this.pendingCreate = null;
        const err = e instanceof Error
          ? new MusicError('unknown', e.message)
          : new MusicError('unknown', String(e));
        reject(err);
      }
    });
  }

  call(
    method: string,
    paramsJson: string,
    timeoutMs: number = DEFAULT_CALL_TIMEOUT_MS
  ): Promise<string> {
    try {
      this.ensureStarted();
    } catch (e) {
      const err = e instanceof Error ? e : new Error(String(e));
      return Promise.reject(err);
    }

    const currentGen = this.generation;
    const currentVmId = this.vmId;
    const callId = this.nextCallId++;
    this.lastUsedAt = Date.now();

    return new Promise<string>((resolve, reject) => {
      const timerId = setTimeout(() => {
        if (this.pendingCalls.has(callId)) {
          this.pendingCalls.delete(callId);
          reject(new MusicError('timeout', `Plugin "${this.manifest.id}" call "${method}" timed out`));
          // Probe whether Worker event loop is wedged in a synchronous infinite loop
          PluginWorkerClient.probeLivenessAndRecover(`${this.manifest.id}.${method}`);
        }
      }, timeoutMs);

      this.pendingCalls.set(callId, { resolve, reject, timerId });

      const sent = PluginWorkerClient.send({
        type: 'call',
        vmId: currentVmId,
        gen: currentGen,
        callId,
        method,
        paramsJson
      });
      if (!sent) {
        const entry = this.pendingCalls.get(callId);
        if (entry !== undefined) {
          clearTimeout(entry.timerId);
          this.pendingCalls.delete(callId);
        }
        this.reset();
        reject(new MusicError('unknown', `Failed to send "${method}" to plugin worker`));
      }
    });
  }

  reset(): void {
    this.resetInternal(`Plugin "${this.manifest.id}" VM was reset`, true);
  }

  close(): void {
    this.reset();
  }

  onWorkerMessage(msg: WorkerToMainMsg): void {
    if (msg.vmId !== this.vmId || msg.gen !== this.generation) {
      return;
    }
    this.lastUsedAt = Date.now();
    const gen = this.generation;

    switch (msg.type) {
      case 'created':
        if (msg.ok !== true) {
          const errMsg = msg.error ?? `Failed to load plugin "${this.manifest.id}"`;
          hilog.error(LOG_DOMAIN, LOG_TAG, 'Worker create failed for %{public}s: %{public}s',
            this.manifest.id, errMsg);
          this.callbacks.onLog(this.manifest.id, 'error', errMsg);
          this.resetInternal(errMsg, false);
        } else if (this.pendingCreate !== null) {
          const createdEntry = this.pendingCreate;
          this.pendingCreate = null;
          clearTimeout(createdEntry.timerId);
          createdEntry.resolve();
        }
        break;

      case 'call_done': {
        const callId = msg.callId ?? 0;
        const entry = this.pendingCalls.get(callId);
        if (entry !== undefined) {
          this.pendingCalls.delete(callId);
          clearTimeout(entry.timerId);
          if (msg.ok === true) {
            entry.resolve(msg.json ?? 'null');
          } else {
            const errCode = mapErrorCode(msg.code ?? '');
            const errMsg = msg.message ?? 'Plugin error';
            entry.reject(new MusicError(errCode, errMsg));
          }
        }
        break;
      }

      case 'storage_sync': {
        const key = msg.key ?? '';
        if (key.length === 0) {
          break;
        }
        if (msg.storageOp === 'set') {
          this.storageMap.set(key, msg.valueJson ?? 'null');
        } else if (msg.storageOp === 'remove') {
          this.storageMap.delete(key);
        }
        break;
      }

      case 'log': {
        const level = msg.level ?? 'info';
        const message = msg.message ?? '';
        if (level === 'error') {
          hilog.error(LOG_DOMAIN, LOG_TAG, '[%{public}s][error] %{public}s', this.manifest.id, message);
        } else if (level === 'warn') {
          hilog.warn(LOG_DOMAIN, LOG_TAG, '[%{public}s][warn] %{public}s', this.manifest.id, message);
        } else {
          hilog.info(LOG_DOMAIN, LOG_TAG, '[%{public}s][%{public}s] %{public}s', this.manifest.id, level, message);
        }
        this.callbacks.onLog(this.manifest.id, level, message);
        break;
      }

      case 'open_url': {
        const url = (msg.url ?? '').trim();
        if (url.startsWith('http://') || url.startsWith('https://')) {
          this.openExternalUrl(url);
        }
        break;
      }

      case 'signin_prompt': {
        const prompt: SignInPrompt = {
          qr: msg.qr ?? '',
          text: msg.text ?? ''
        };
        this.callbacks.onSignInPrompt(this.manifest.id, prompt);
        break;
      }

      case 'virtual_register': {
        const localUrl = (msg.localUrl ?? '').trim();
        const inputUrl = (msg.inputUrl ?? '').trim();
        let headers: Record<string, string> = {};
        if (msg.headersJson && msg.headersJson.length > 0) {
          try {
            headers = JSON.parse(msg.headersJson) as Record<string, string>;
          } catch (_) {
            headers = {};
          }
        }
        if (localUrl.length > 0 && inputUrl.length > 0) {
          VirtualStreamBridge.register(localUrl, inputUrl, headers, this.manifest.id);
        }
        break;
      }

      case 'virtual_unregister': {
        const localUrl = (msg.localUrl ?? '').trim();
        if (localUrl.length > 0) {
          VirtualStreamBridge.unregister(localUrl, this.manifest.id);
        }
        break;
      }

      case 'host_async_req': {
        const cbId = msg.callbackId ?? 0;
        const payloadJson = msg.payloadJson ?? '{}';
        if (msg.hostOp === 'async_wait_redirect') {
          this.handleAsyncWaitRedirect(gen, cbId, payloadJson);
        } else if (msg.hostOp === 'async_web_signin') {
          this.handleAsyncWebSignIn(gen, cbId, payloadJson);
        } else if (msg.hostOp === 'async_spawn_exec') {
          this.handleAsyncSpawnExec(gen, cbId, payloadJson);
        }
        break;
      }

      default:
        break;
    }
  }

  onWorkerTerminated(reason: string): void {
    this.resetInternal(reason, false);
  }

  private resetInternal(reason: string, notifyWorker: boolean): void {
    this.generation++;
    const oldVmId = this.vmId;
    this.vmId = '';
    this.started = false;

    const redirectCancels: RedirectCancelHandle[] = [];
    this.activeRedirectCancels.forEach((h: RedirectCancelHandle) => {
      redirectCancels.push(h);
    });
    this.activeRedirectCancels.clear();
    for (let i = 0; i < redirectCancels.length; i++) {
      try {
        redirectCancels[i].cancel();
      } catch (_) {
        // ignore
      }
    }

    if (this.pendingCreate !== null) {
      const createdEntry = this.pendingCreate;
      this.pendingCreate = null;
      clearTimeout(createdEntry.timerId);
      createdEntry.reject(new MusicError('unavailable', reason));
    }

    const pendingList: PendingCall[] = [];
    this.pendingCalls.forEach((call: PendingCall) => {
      pendingList.push(call);
    });
    this.pendingCalls.clear();
    for (let i = 0; i < pendingList.length; i++) {
      clearTimeout(pendingList[i].timerId);
      pendingList[i].reject(new MusicError('unavailable', reason));
    }

    if (oldVmId.length > 0) {
      PluginWorkerClient.unregister(oldVmId);
      if (notifyWorker) {
        PluginWorkerClient.send({
          type: 'destroy',
          vmId: oldVmId,
          gen: this.generation - 1
        });
      }
    }
  }

  private sendHostAsyncReply(gen: number, callbackId: number, isError: boolean, payloadJson: string): void {
    if (!this.started || this.generation !== gen || this.vmId.length === 0) {
      return;
    }
    PluginWorkerClient.send({
      type: 'host_async_reply',
      vmId: this.vmId,
      gen,
      callbackId,
      isError,
      payloadJson
    });
  }

  private handleAsyncWaitRedirect(gen: number, cbId: number, payloadJson: string): void {
    if (this.manifest.permissions.network.length === 0) {
      this.sendHostAsyncReply(
        gen,
        cbId,
        true,
        asyncErrorJson('unavailable', `Plugin "${this.manifest.id}" requires network permission for waitForRedirect`)
      );
      return;
    }
    let p: WaitRedirectPayload;
    try {
      p = JSON.parse(payloadJson) as WaitRedirectPayload;
    } catch (e) {
      this.sendHostAsyncReply(gen, cbId, true, asyncErrorJson('unknown', String(e)));
      return;
    }
    const opts: RedirectOptions = {
      port: p.port ?? 0,
      path: p.path,
      timeout: p.timeout,
      page: p.page
    };
    const cancelHandle: RedirectCancelHandle = {
      cancel: (): void => {}
    };
    this.activeRedirectCancels.add(cancelHandle);
    waitForLocalRedirect(opts, cancelHandle).then(
      (query: Record<string, string>) => {
        this.activeRedirectCancels.delete(cancelHandle);
        this.sendHostAsyncReply(gen, cbId, false, JSON.stringify(query));
      },
      (err: Error) => {
        this.activeRedirectCancels.delete(cancelHandle);
        this.sendHostAsyncReply(gen, cbId, true, asyncErrorJson('timeout', err.message || String(err)));
      }
    );
  }

  private handleAsyncWebSignIn(gen: number, cbId: number, payloadJson: string): void {
    let p: WebSignInPayload;
    try {
      p = JSON.parse(payloadJson) as WebSignInPayload;
    } catch (e) {
      this.sendHostAsyncReply(gen, cbId, true, asyncErrorJson('unknown', String(e)));
      return;
    }
    const url = (p.url ?? '').trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      this.sendHostAsyncReply(gen, cbId, true, asyncErrorJson('unavailable', 'webSignIn only allows http/https URLs'));
      return;
    }
    const urlHost = extractHostname(url);
    if (urlHost.length === 0 || !networkAllowsHost(this.manifest.permissions.network, urlHost)) {
      this.sendHostAsyncReply(
        gen,
        cbId,
        true,
        asyncErrorJson('unavailable', `Plugin "${this.manifest.id}" is not allowed to webSignIn for host "${urlHost}"`)
      );
      return;
    }
    const rawRedirectPrefix = (p.redirectPrefix ?? '').trim();
    if (rawRedirectPrefix.length > 0) {
      const lowerPrefix = rawRedirectPrefix.toLowerCase();
      const hasValidScheme = /^[a-z][a-z0-9+.-]*:\/\//.test(lowerPrefix);
      const isForbiddenScheme =
        lowerPrefix.startsWith('javascript:') ||
        lowerPrefix.startsWith('data:') ||
        lowerPrefix.startsWith('file:') ||
        lowerPrefix.startsWith('about:') ||
        lowerPrefix.startsWith('blob:') ||
        lowerPrefix.startsWith('vbscript:');
      if (!hasValidScheme || isForbiddenScheme || rawRedirectPrefix.length > 512) {
        this.sendHostAsyncReply(gen, cbId, true, asyncErrorJson('unavailable', 'Invalid webSignIn redirectPrefix'));
        return;
      }
    }
    const rawCookiesOf = (p.cookiesOf ?? '').trim();
    let effectiveCookiesOf = rawCookiesOf.length > 0 ? rawCookiesOf : url;
    if (!effectiveCookiesOf.startsWith('http://') && !effectiveCookiesOf.startsWith('https://')) {
      effectiveCookiesOf = `https://${effectiveCookiesOf}`;
    }
    if (rawRedirectPrefix.length === 0) {
      const permHost = extractHostname(effectiveCookiesOf);
      if (permHost.length === 0 || !networkAllowsHost(this.manifest.permissions.network, permHost)) {
        this.sendHostAsyncReply(
          gen,
          cbId,
          true,
          asyncErrorJson('unavailable', `Plugin "${this.manifest.id}" is not allowed to webSignIn for host "${permHost}"`)
        );
        return;
      }
    }
    const cleanUntil: string[] = [];
    if (Array.isArray(p.until)) {
      for (let i = 0; i < p.until.length; i++) {
        const item = p.until[i];
        if (typeof item === 'string' && item.trim().length > 0) {
          cleanUntil.push(item.trim());
        }
      }
    }
    const opts: WebSignInOptions = {
      url,
      cookiesOf: effectiveCookiesOf,
      until: cleanUntil,
      userAgent: p.userAgent,
      redirectPrefix: rawRedirectPrefix
    };
    this.callbacks.onWebSignIn(this.manifest.id, opts).then(
      (captured: string) => {
        const sanitized = typeof captured === 'string'
          ? captured.replace(/[\r\n]+/g, ' ').trim()
          : '';
        if (rawRedirectPrefix.length > 0) {
          if (
            sanitized.length === 0 ||
            !sanitized.toLowerCase().startsWith(rawRedirectPrefix.toLowerCase())
          ) {
            this.sendHostAsyncReply(
              gen,
              cbId,
              true,
              asyncErrorJson('signIn', 'OAuth redirect callback did not match expected prefix')
            );
            return;
          }
          const reply: CookieReply = {
            cookie: '',
            redirectUrl: sanitized,
            url: sanitized
          };
          this.sendHostAsyncReply(gen, cbId, false, JSON.stringify(reply));
          return;
        }
        if (sanitized.length === 0) {
          this.sendHostAsyncReply(gen, cbId, true, asyncErrorJson('signIn', 'No cookies captured from web sign-in'));
          return;
        }
        if (!cookieStringHasAllNames(sanitized, cleanUntil)) {
          this.sendHostAsyncReply(gen, cbId, true, asyncErrorJson('signIn', 'Required sign-in cookies were not found'));
          return;
        }
        const reply: CookieReply = { cookie: sanitized };
        this.sendHostAsyncReply(gen, cbId, false, JSON.stringify(reply));
      },
      (err: Error) => {
        this.sendHostAsyncReply(
          gen,
          cbId,
          true,
          asyncErrorJson('signIn', err && err.message ? err.message : String(err))
        );
      }
    );
  }

  private handleAsyncSpawnExec(gen: number, callbackId: number, payloadJson: string): void {
    let payload: AsyncSpawnExecPayload;
    try {
      payload = JSON.parse(payloadJson) as AsyncSpawnExecPayload;
    } catch (e) {
      this.sendHostAsyncReply(gen, callbackId, true, asyncErrorJson('unknown', String(e)));
      return;
    }
    const command = (payload.command ?? '').trim();
    const args: string[] = Array.isArray(payload.args) ? payload.args : [];
    const stdin = payload.stdin ?? '';
    const baseCmd = extractBaseCommand(command);

    const finish = (exitCode: number, stdout: string, stderr: string): void => {
      const reply: AsyncSpawnExecReply = { exitCode, stdout, stderr };
      this.sendHostAsyncReply(gen, callbackId, false, JSON.stringify(reply));
    };

    Promise.resolve().then(async (): Promise<void> => {
      try {
        if (baseCmd.startsWith('cover-')) {
          const savedPath = VirtualStreamBridge.saveCoverFromBase64(this.dataDir, stdin);
          if (savedPath.length > 0) {
            finish(0, `${savedPath}\n`, '');
          } else {
            finish(1, '', 'Failed to save cover image from base64 stdin');
          }
          return;
        }

        if (baseCmd === 'yt-dlp') {
          if (this.remoteBridge.url.length > 0) {
            try {
              const remoteRes: VirtualExecResult = await RemoteHelperBridge.execRemote(
                this.remoteBridge,
                this.manifest.id,
                command,
                args,
                stdin
              );
              if (remoteRes.ok && remoteRes.exitCode === 0) {
                finish(remoteRes.exitCode, remoteRes.stdout, remoteRes.stderr);
                return;
              }
              hilog.warn(
                LOG_DOMAIN,
                LOG_TAG,
                '[%{public}s] Remote yt-dlp failed (exit=%{public}d), falling back to native InnerTube: %{public}s',
                this.manifest.id,
                remoteRes.exitCode,
                remoteRes.error || remoteRes.stderr
              );
            } catch (remoteErr) {
              hilog.warn(
                LOG_DOMAIN,
                LOG_TAG,
                '[%{public}s] Remote yt-dlp error, falling back to native InnerTube: %{public}s',
                this.manifest.id,
                String(remoteErr)
              );
            }
          }

          const localRes: VirtualExecResult = await YouTubeExtractor.runVirtualYtdlp(args, stdin);
          const localStderr = localRes.stderr.length > 0 ? localRes.stderr : localRes.error;
          finish(localRes.exitCode, localRes.stdout, localStderr);
          return;
        }

        if (this.remoteBridge.url.length > 0) {
          const remoteRes: VirtualExecResult = await RemoteHelperBridge.execRemote(
            this.remoteBridge,
            this.manifest.id,
            command,
            args,
            stdin
          );
          const remoteStderr = remoteRes.stderr.length > 0 ? remoteRes.stderr : remoteRes.error;
          finish(remoteRes.exitCode, remoteRes.stdout, remoteStderr);
          return;
        }

        finish(1, '', 'Unsupported in HarmonyOS sandbox');
      } catch (e) {
        const msg = e instanceof Error ? e.message : String(e);
        finish(1, '', msg);
      }
    });
  }

  private openExternalUrl(url: string): void {
    const want: Want = {
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browsable'],
      uri: url
    };
    this.context.startAbility(want).catch((err: Error) => {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'openURL failed: %{public}s', String(err));
    });
  }

  private settingsFilePath(): string {
    return `${this.dataDir}/settings.json`;
  }

  private storageFilePath(): string {
    return `${this.dataDir}/storage.json`;
  }

  private loadPersistedFiles(): void {
    const sPath = this.settingsFilePath();
    try {
      if (fs.accessSync(sPath)) {
        const text = fs.readTextSync(sPath);
        const parsed = JSON.parse(text) as Record<string, Object>;
        if (parsed && typeof parsed === 'object') {
          const keys = Object.keys(parsed);
          for (let i = 0; i < keys.length; i++) {
            const k = keys[i];
            const v = parsed[k];
            if (typeof v === 'string') {
              this.settingsMap.set(k, v);
            } else if (v !== null && v !== undefined) {
              this.settingsMap.set(k, String(v));
            }
          }
        }
      }
    } catch (_) {
      // Ignore corrupt or missing settings file
    }

    const stPath = this.storageFilePath();
    try {
      if (fs.accessSync(stPath)) {
        const text = fs.readTextSync(stPath);
        const parsed = JSON.parse(text) as Record<string, Object>;
        if (parsed && typeof parsed === 'object') {
          const keys = Object.keys(parsed);
          for (let i = 0; i < keys.length; i++) {
            const k = keys[i];
            this.storageMap.set(k, JSON.stringify(parsed[k]));
          }
        }
      }
    } catch (_) {
      // Ignore corrupt or missing storage file
    }
  }

  private persistSettings(): void {
    const obj: Record<string, string> = {};
    this.settingsMap.forEach((value: string, key: string) => {
      obj[key] = value;
    });
    try {
      writeFileAtomic(this.settingsFilePath(), JSON.stringify(obj, null, 2));
    } catch (e) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to persist settings for %{public}s: %{public}s',
        this.manifest.id, String(e));
    }
  }
}
