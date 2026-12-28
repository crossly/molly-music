/**
 * Dedicated shared Worker thread executing all HarmonyOS JSVM plugin VMs,
 * TypeScript transpilation, microtask draining, network-guarded HTTP fetches
 * (using binary ArrayBuffer bridge), crypto ops, timers, and atomic storage I/O.
 * Keeps the ArkUI main thread completely free of plugin JS execution and stalls.
 * Strict ArkTS compliant.
 */

import { ErrorEvent, MessageEvents, ThreadWorkerGlobalScope, worker } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import jsvm from 'libmolly_jsvm.so';
import {
  aesEcbEncryptHex,
  base64ToBytes,
  md5Hex,
  stringToUtf8Bytes,
  utf8BytesToString
} from '../plugin/CryptoUtil';
import { buildPluginBootstrapScript, PluginRuntimeMeta } from '../plugin/PluginBootstrap';
import { wrapPluginModule } from '../plugin/PluginTranspiler';
import { extractHostname, networkAllowsHost } from '../plugin/RequestHeadersEngine';
import { VirtualStreamBridge } from '../plugin/VirtualStreamBridge';
import { MainToWorkerMsg, WorkerToMainMsg } from '../plugin/PluginWorkerProtocol';
import {
  AesPayload,
  argsIncludeVersionOrHelp,
  argsIncludeYtdlpVersion,
  asyncErrorJson,
  CallDonePayload,
  ClearTimerPayload,
  copyHeadersMap,
  ensureDir,
  EvalScriptResult,
  extractBaseCommand,
  extractNormalizedOrigin,
  FetchBridgeResult,
  FetchPayload,
  filterYouTubePlayerAdaptiveFormats,
  hostErrorJson,
  isAllowedVirtualFfmpegUrl,
  isHostExplicitlyListed,
  isPrivateOrLoopbackHost,
  isProcessAllowed,
  isStandardHttpMethod,
  KeyPayload,
  LogPayload,
  mapHttpMethod,
  MAX_FETCH_REDIRECTS,
  NamePayload,
  removeRecursive,
  resolveRedirectUrl,
  SignInPromptPayload,
  SpawnVirtualKillPayload,
  SpawnVirtualPayload,
  SpawnVirtualReply,
  splitCombinedSetCookie,
  storageGetJson,
  StorageSetPayload,
  stringValueJson,
  stripHeadersCaseInsensitive,
  TextPayload,
  TimerPayload,
  UrlPayload,
  writeFileAtomic,
  formatErrorMessage
} from '../plugin/PluginWorkerHelpers';

const LOG_DOMAIN = 0x0001;
const LOG_TAG = 'PluginWorker';

function isNativeJsvmReady(): boolean {
  return jsvm !== undefined && jsvm !== null && typeof jsvm.createVM === 'function';
}

function buildNativeJsvmMissingMessage(language: string): string {
  let hasJsvmCap = 'unknown';
  try {
    hasJsvmCap = canIUse('SystemCapability.ArkCompiler.JSVM') ? 'yes' : 'no';
  } catch (_) {
    hasJsvmCap = 'error';
  }
  const devType = deviceInfo.deviceType || 'unknown';
  const osName = deviceInfo.osFullName || '';
  const apiVer = deviceInfo.sdkApiVersion;
  const diag = `${devType} / API ${apiVer}${osName.length > 0 ? ' / ' + osName : ''} / JSVM=${hasJsvmCap}`;
  if (language === 'zh-CN') {
    return `原生插件引擎 libmolly_jsvm.so 加载失败（${diag}）。若通过第三方工具侧载或自签安装，请确保已对包内 .so 动态库启用代码签名。`;
  }
  return `Native plugin engine libmolly_jsvm.so failed to load (${diag}). If sideloaded, ensure .so code signing is enabled.`;
}

interface WorkerVMState {
  vmId: string;
  gen: number;
  pluginId: string;
  mainRelPath: string;
  pluginDir: string;
  dataDir: string;
  networkPermissions: string[];
  processPermissions: string[];
  language: string;
  localeDict: Record<string, string> | undefined;
  settingsMap: Map<string, string>;
  storageMap: Map<string, string>;
  timers: Map<number, number>;
  destroyed: boolean;
}

const workerPort: ThreadWorkerGlobalScope = worker.workerPort;
const vms: Map<string, WorkerVMState> = new Map<string, WorkerVMState>();

function postToMain(msg: WorkerToMainMsg): void {
  try {
    workerPort.postMessage(msg);
  } catch (e) {
    hilog.error(LOG_DOMAIN, LOG_TAG, 'postMessage failed: %{public}s', String(e));
  }
}

function parseStringRecordToMap(json: string | undefined): Map<string, string> {
  const map = new Map<string, string>();
  if (!json || json.length === 0) {
    return map;
  }
  try {
    const parsed = JSON.parse(json) as Record<string, Object>;
    if (parsed && typeof parsed === 'object') {
      const keys = Object.keys(parsed);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        const v = parsed[k];
        if (typeof v === 'string') {
          map.set(k, v);
        } else if (v !== null && v !== undefined) {
          map.set(k, String(v));
        }
      }
    }
  } catch (_) {
    // Ignore malformed snapshot
  }
  return map;
}

function persistStorage(state: WorkerVMState): void {
  const obj: Record<string, Object> = {};
  state.storageMap.forEach((rawJson: string, key: string) => {
    try {
      obj[key] = JSON.parse(rawJson) as Object;
    } catch (_) {
      obj[key] = rawJson;
    }
  });
  try {
    writeFileAtomic(`${state.dataDir}/storage.json`, JSON.stringify(obj));
  } catch (e) {
    hilog.warn(LOG_DOMAIN, LOG_TAG, 'persistStorage failed for %{public}s: %{public}s',
      state.pluginId, String(e));
  }
}

function resolveVmAsync(state: WorkerVMState, callbackId: number, isError: boolean, payloadJson: string): void {
  if (state.destroyed) {
    return;
  }
  try {
    jsvm.resolveAsync(state.vmId, callbackId, isError, payloadJson);
    if (!state.destroyed) {
      jsvm.drainMicrotasks(state.vmId);
    }
  } catch (e) {
    hilog.error(LOG_DOMAIN, LOG_TAG, 'resolveAsync failed for %{public}s: %{public}s',
      state.pluginId, String(e));
  }
}

function resolveVmAsyncBinary(
  state: WorkerVMState,
  callbackId: number,
  payloadJson: string,
  bodyBuffer: ArrayBuffer
): void {
  if (state.destroyed) {
    return;
  }
  try {
    const ok = jsvm.resolveAsyncBinary(state.vmId, callbackId, payloadJson, bodyBuffer);
    if (!ok) {
      resolveVmAsync(
        state,
        callbackId,
        true,
        asyncErrorJson('network', 'Failed to deliver binary HTTP response to plugin VM')
      );
      return;
    }
    if (!state.destroyed) {
      jsvm.drainMicrotasks(state.vmId);
    }
  } catch (e) {
    hilog.error(LOG_DOMAIN, LOG_TAG, 'resolveAsyncBinary failed for %{public}s: %{public}s',
      state.pluginId, String(e));
    resolveVmAsync(
      state,
      callbackId,
      true,
      asyncErrorJson('network', `Failed to deliver binary response: ${String(e)}`)
    );
  }
}

function destroyVmState(vmId: string): void {
  const state = vms.get(vmId);
  if (state === undefined) {
    return;
  }
  state.destroyed = true;
  vms.delete(vmId);

  state.timers.forEach((handle: number) => {
    clearTimeout(handle);
  });
  state.timers.clear();

  if (isNativeJsvmReady()) {
    try {
      jsvm.destroyVM(vmId);
    } catch (_) {
      // ignore
    }
  }
}

async function runFetchWithRedirects(state: WorkerVMState, callbackId: number, payload: FetchPayload): Promise<void> {
  const initialUrl = (payload.url ?? '').trim();
  const lowerInitial = initialUrl.toLowerCase();
  if (!lowerInitial.startsWith('http://') && !lowerInitial.startsWith('https://')) {
    resolveVmAsync(state, callbackId, true, asyncErrorJson('unavailable', `Unsupported URL scheme: ${initialUrl}`));
    return;
  }

  const initialHost = extractHostname(initialUrl);
  if (initialHost.length === 0) {
    resolveVmAsync(state, callbackId, true, asyncErrorJson('unavailable', `Invalid URL host: ${initialUrl}`));
    return;
  }
  if (!networkAllowsHost(state.networkPermissions, initialHost)) {
    resolveVmAsync(
      state,
      callbackId,
      true,
      asyncErrorJson('unavailable', `Plugin "${state.pluginId}" is not allowed to access host "${initialHost}"`)
    );
    return;
  }
  if (isPrivateOrLoopbackHost(initialHost) && !isHostExplicitlyListed(state.networkPermissions, initialHost)) {
    resolveVmAsync(
      state,
      callbackId,
      true,
      asyncErrorJson('unavailable', `Access to private/loopback host "${initialHost}" is blocked`)
    );
    return;
  }

  const redirectMode = payload.redirect === 'manual' || payload.redirect === 'error'
    ? payload.redirect
    : 'follow';

  let currentUrl = initialUrl;
  let currentMethodStr = (payload.method ?? 'GET').trim().toUpperCase() || 'GET';
  let currentHeaders: Record<string, string> = {};
  if (payload.headers && typeof payload.headers === 'object') {
    const keys = Object.keys(payload.headers);
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      const v = payload.headers[k];
      if (typeof v === 'string') {
        currentHeaders[k] = v;
      }
    }
  }
  let hasBody = payload.hasBody === true;
  let bodyBytes: Uint8Array | null = hasBody ? base64ToBytes(payload.bodyBase64 ?? '') : null;
  let redirected = false;

  for (let hop = 0; hop <= MAX_FETCH_REDIRECTS; hop++) {
    if (state.destroyed) {
      return;
    }

    const needsCustomMethod = !isStandardHttpMethod(currentMethodStr) && currentMethodStr.length <= 128;
    const supportsApi23 = deviceInfo.sdkApiVersion >= 23;
    if (needsCustomMethod && !supportsApi23) {
      resolveVmAsync(
        state,
        callbackId,
        true,
        asyncErrorJson('unsupported', `HTTP method "${currentMethodStr}" requires HarmonyOS API 23 or later`)
      );
      return;
    }

    const req = http.createHttp();
    const options: http.HttpRequestOptions = {
      method: mapHttpMethod(currentMethodStr),
      header: copyHeadersMap(currentHeaders),
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      usingCache: false,
      connectTimeout: 20000,
      readTimeout: 30000,
      maxLimit: 20 * 1024 * 1024
    };
    if (supportsApi23) {
      options.maxRedirects = 0;
      if (needsCustomMethod) {
        options.customMethod = currentMethodStr;
      }
    }
    if (hasBody && bodyBytes !== null) {
      options.extraData = bodyBytes.slice().buffer;
    }

    let response: http.HttpResponse;
    try {
      response = await req.request(currentUrl, options);
    } catch (reqErr) {
      const msg = formatErrorMessage(reqErr as Object);
      throw new Error(`HTTP request failed: ${msg}`);
    } finally {
      try {
        req.destroy();
      } catch (_) {
        // ignore
      }
    }

    if (state.destroyed) {
      return;
    }

    const outHeaders: Record<string, string> = {};
    const setCookies: string[] = [];

    if (response.header && typeof response.header === 'object') {
      const headerRec = response.header as Record<string, Object>;
      const hKeys = Object.keys(headerRec);
      for (let i = 0; i < hKeys.length; i++) {
        const hk = hKeys[i];
        const hv = headerRec[hk];
        if (hk.toLowerCase() === 'set-cookie') {
          if (Array.isArray(hv)) {
            const arr = hv as Object[];
            for (let j = 0; j < arr.length; j++) {
              const s = String(arr[j]).trim();
              if (s.length > 0) {
                setCookies.push(s);
              }
            }
          } else if (typeof hv === 'string') {
            const parts = splitCombinedSetCookie(hv);
            for (let j = 0; j < parts.length; j++) {
              setCookies.push(parts[j]);
            }
          }
        } else if (Array.isArray(hv)) {
          const arr = hv as Object[];
          const joined: string[] = [];
          for (let j = 0; j < arr.length; j++) {
            joined.push(String(arr[j]));
          }
          outHeaders[hk.toLowerCase()] = joined.join(', ');
        } else if (hv !== null && hv !== undefined) {
          outHeaders[hk.toLowerCase()] = String(hv);
        }
      }
    }

    if (setCookies.length === 0 && Array.isArray(response.cookies)) {
      const respCookies = response.cookies as string[];
      for (let i = 0; i < respCookies.length; i++) {
        const c = String(respCookies[i]).trim();
        if (c.length > 0) {
          setCookies.push(c);
        }
      }
    }

    const statusNum = Number(response.responseCode);
    const isRedirectStatus =
      statusNum === 301 || statusNum === 302 || statusNum === 303 || statusNum === 307 || statusNum === 308;

    if (redirectMode === 'error' && statusNum >= 300 && statusNum < 400) {
      resolveVmAsync(state, callbackId, true, asyncErrorJson('network', `Redirect blocked (HTTP ${statusNum})`));
      return;
    }

    if (redirectMode === 'follow' && isRedirectStatus) {
      const location = (outHeaders['location'] ?? '').trim();
      if (location.length > 0) {
        if (hop >= MAX_FETCH_REDIRECTS) {
          resolveVmAsync(state, callbackId, true, asyncErrorJson('network', 'Too many redirects'));
          return;
        }
        const nextUrl = resolveRedirectUrl(currentUrl, location);
        if (nextUrl.length === 0) {
          resolveVmAsync(
            state,
            callbackId,
            true,
            asyncErrorJson('network', `Unsupported redirect target URL: ${location}`)
          );
          return;
        }
        const nextHost = extractHostname(nextUrl);
        if (nextHost.length === 0) {
          resolveVmAsync(
            state,
            callbackId,
            true,
            asyncErrorJson('network', `Invalid redirect target host: ${nextUrl}`)
          );
          return;
        }
        if (!networkAllowsHost(state.networkPermissions, nextHost)) {
          resolveVmAsync(
            state,
            callbackId,
            true,
            asyncErrorJson(
              'unavailable',
              `Plugin "${state.pluginId}" is not allowed to follow redirect to host "${nextHost}"`
            )
          );
          return;
        }
        if (
          isPrivateOrLoopbackHost(nextHost) &&
          !isHostExplicitlyListed(state.networkPermissions, nextHost)
        ) {
          resolveVmAsync(
            state,
            callbackId,
            true,
            asyncErrorJson('unavailable', `Redirect to private/loopback host "${nextHost}" is blocked`)
          );
          return;
        }

        const prevOrigin = extractNormalizedOrigin(currentUrl);
        const nextOrigin = extractNormalizedOrigin(nextUrl);
        if (prevOrigin !== nextOrigin) {
          currentHeaders = stripHeadersCaseInsensitive(currentHeaders, ['authorization', 'cookie']);
        }

        const shouldSwitchToGet =
          (statusNum === 303 && currentMethodStr !== 'GET' && currentMethodStr !== 'HEAD') ||
          ((statusNum === 301 || statusNum === 302) && currentMethodStr === 'POST');
        if (shouldSwitchToGet) {
          currentMethodStr = 'GET';
          hasBody = false;
          bodyBytes = null;
          currentHeaders = stripHeadersCaseInsensitive(currentHeaders, ['content-type', 'content-length']);
        }

        currentUrl = nextUrl;
        redirected = true;
        continue;
      }
    }

    let rawBytes: Uint8Array | null = null;
    let rawText: string | null = null;
    if (response.result instanceof ArrayBuffer) {
      rawBytes = new Uint8Array(response.result);
    } else if (typeof response.result === 'string') {
      rawText = response.result;
    } else if (response.result !== null && response.result !== undefined) {
      rawText = JSON.stringify(response.result);
    }

    let rewrittenText: string | null = null;
    if (statusNum >= 200 && statusNum < 300 && currentUrl.indexOf('/youtubei/v1/player') >= 0) {
      try {
        const sourceText = rawText !== null
          ? rawText
          : (rawBytes !== null && rawBytes.length > 0 ? utf8BytesToString(rawBytes) : '');
        if (sourceText.length > 0) {
          rewrittenText = filterYouTubePlayerAdaptiveFormats(sourceText);
        }
      } catch (_) {
        rewrittenText = null;
      }
    }

    let bodyBuffer: ArrayBuffer;
    if (rewrittenText !== null) {
      const rewrittenBytes = stringToUtf8Bytes(rewrittenText);
      if (outHeaders['content-length'] !== undefined) {
        outHeaders['content-length'] = String(rewrittenBytes.length);
      }
      bodyBuffer = (rewrittenBytes.byteOffset === 0 && rewrittenBytes.byteLength === rewrittenBytes.buffer.byteLength
        ? rewrittenBytes.buffer
        : rewrittenBytes.slice().buffer) as ArrayBuffer;
    } else if (response.result instanceof ArrayBuffer) {
      bodyBuffer = response.result;
    } else if (rawText !== null) {
      const textBytes = stringToUtf8Bytes(rawText);
      bodyBuffer = (textBytes.byteOffset === 0 && textBytes.byteLength === textBytes.buffer.byteLength
        ? textBytes.buffer
        : textBytes.slice().buffer) as ArrayBuffer;
    } else {
      bodyBuffer = new ArrayBuffer(0);
    }

    const bridgeResult: FetchBridgeResult = {
      status: Number.isFinite(statusNum) ? statusNum : 0,
      statusText: '',
      url: currentUrl,
      redirected,
      headers: outHeaders,
      setCookies
    };
    resolveVmAsyncBinary(state, callbackId, JSON.stringify(bridgeResult), bodyBuffer);
    return;
  }
}

function handleHostSync(state: WorkerVMState, op: string, payloadJson: string): string {
  if (state.destroyed) {
    return hostErrorJson('VM stale', 'unavailable');
  }
  try {
    if (op === 'call_done') {
      const p = JSON.parse(payloadJson) as CallDonePayload;
      postToMain({
        type: 'call_done',
        vmId: state.vmId,
        gen: state.gen,
        callId: p.callId ?? 0,
        ok: p.ok === true,
        json: p.json ?? 'null',
        code: p.code ?? '',
        message: p.message ?? ''
      });
      return '{}';
    }

    if (op === 'storage_get') {
      const p = JSON.parse(payloadJson) as KeyPayload;
      const key = p.key ?? '';
      const val = state.storageMap.get(key);
      if (val !== undefined) {
        return storageGetJson(true, val);
      }
      return storageGetJson(false, '');
    }

    if (op === 'storage_set') {
      const p = JSON.parse(payloadJson) as StorageSetPayload;
      const key = p.key ?? '';
      if (key.length > 0) {
        const nextVal = p.valueJson ?? 'null';
        const prevVal = state.storageMap.get(key);
        if (prevVal !== nextVal) {
          state.storageMap.set(key, nextVal);
          persistStorage(state);
          postToMain({
            type: 'storage_sync',
            vmId: state.vmId,
            gen: state.gen,
            storageOp: 'set',
            key,
            valueJson: nextVal
          });
        }
      }
      return '{}';
    }

    if (op === 'storage_remove') {
      const p = JSON.parse(payloadJson) as KeyPayload;
      const key = p.key ?? '';
      if (key.length > 0 && state.storageMap.delete(key)) {
        persistStorage(state);
        postToMain({
          type: 'storage_sync',
          vmId: state.vmId,
          gen: state.gen,
          storageOp: 'remove',
          key
        });
      }
      return '{}';
    }

    if (op === 'setting_get') {
      const p = JSON.parse(payloadJson) as KeyPayload;
      const key = p.key ?? '';
      return stringValueJson(state.settingsMap.get(key) ?? '');
    }

    if (op === 'language') {
      return stringValueJson(state.language);
    }

    if (op === 'translate') {
      const p = JSON.parse(payloadJson) as TextPayload;
      const key = p.text ?? '';
      const val = state.localeDict !== undefined ? state.localeDict[key] : undefined;
      return stringValueJson(typeof val === 'string' ? val : key);
    }

    if (op === 'remove_data_dir') {
      const p = JSON.parse(payloadJson) as NamePayload;
      const name = (p.name ?? '').trim();
      if (
        name.length === 0 ||
        name === '.' ||
        name === '..' ||
        name.indexOf('/') >= 0 ||
        name.indexOf('\\') >= 0 ||
        name.indexOf('\0') >= 0
      ) {
        return hostErrorJson('Invalid data subdirectory name', 'unavailable');
      }
      removeRecursive(`${state.dataDir}/${name}`);
      return '{}';
    }

    if (op === 'crypto_md5') {
      const p = JSON.parse(payloadJson) as TextPayload;
      return stringValueJson(md5Hex(p.text ?? ''));
    }

    if (op === 'crypto_aes_ecb') {
      const p = JSON.parse(payloadJson) as AesPayload;
      return stringValueJson(aesEcbEncryptHex(p.key ?? '', p.text ?? ''));
    }

    if (op === 'open_url') {
      const p = JSON.parse(payloadJson) as UrlPayload;
      const url = (p.url ?? '').trim();
      if (url.startsWith('http://') || url.startsWith('https://')) {
        postToMain({
          type: 'open_url',
          vmId: state.vmId,
          gen: state.gen,
          url
        });
      }
      return '{}';
    }

    if (op === 'signin_prompt') {
      const p = JSON.parse(payloadJson) as SignInPromptPayload;
      postToMain({
        type: 'signin_prompt',
        vmId: state.vmId,
        gen: state.gen,
        qr: p.qr ?? '',
        text: p.text ?? ''
      });
      return '{}';
    }

    if (op === 'log') {
      const p = JSON.parse(payloadJson) as LogPayload;
      const level = p.level ?? 'info';
      const msg = p.message ?? '';
      postToMain({
        type: 'log',
        vmId: state.vmId,
        gen: state.gen,
        pluginId: state.pluginId,
        level,
        message: msg
      });
      return '{}';
    }

    if (op === 'async_timer') {
      const p = JSON.parse(payloadJson) as TimerPayload;
      const cbId = p.callbackId ?? 0;
      const delay = Math.max(0, Math.floor(p.delayMs ?? 0));
      const handle = setTimeout(() => {
        state.timers.delete(cbId);
        if (!state.destroyed) {
          resolveVmAsync(state, cbId, false, '{}');
        }
      }, delay);
      state.timers.set(cbId, handle);
      return '{}';
    }

    if (op === 'async_clear_timer') {
      const p = JSON.parse(payloadJson) as ClearTimerPayload;
      const cbId = p.callbackId ?? 0;
      const handle = state.timers.get(cbId);
      if (handle !== undefined) {
        clearTimeout(handle);
        state.timers.delete(cbId);
      }
      return '{}';
    }

    if (op === 'async_fetch') {
      const p = JSON.parse(payloadJson) as FetchPayload;
      const cbId = p.callbackId ?? 0;
      runFetchWithRedirects(state, cbId, p).catch((err: Error) => {
        if (state.destroyed) {
          return;
        }
        const msg = err && err.message && err.message.length > 0 ? err.message : String(err);
        resolveVmAsync(state, cbId, true, asyncErrorJson('network', msg));
      });
      return '{}';
    }

    if (op === 'async_wait_redirect' || op === 'async_web_signin') {
      const parsed = JSON.parse(payloadJson) as Record<string, Object>;
      const cbId = Number(parsed['callbackId'] ?? 0);
      postToMain({
        type: 'host_async_req',
        vmId: state.vmId,
        gen: state.gen,
        callbackId: Number.isFinite(cbId) ? cbId : 0,
        hostOp: op,
        payloadJson
      });
      return '{}';
    }

    if (op === 'spawn_virtual') {
      const p = JSON.parse(payloadJson) as SpawnVirtualPayload;
      const command = (p.command ?? '').trim();
      const args: string[] = Array.isArray(p.args) ? p.args : [];
      if (!isProcessAllowed(state.processPermissions, command)) {
        const deniedReply: SpawnVirtualReply = {
          ok: false,
          code: 'unsupported',
          message: `Plugin "${state.pluginId}" does not declare process permission for "${command}"`
        };
        return JSON.stringify(deniedReply);
      }

      const baseCmd = extractBaseCommand(command);
      if (baseCmd === 'ffmpeg') {
        if (argsIncludeVersionOrHelp(args)) {
          const reply: SpawnVirtualReply = {
            ok: true,
            mode: 'oneshot',
            exitCode: 0,
            stdout: 'ffmpeg version 7.0-molly-hmos-passthrough\n-request_size',
            stderr: ''
          };
          return JSON.stringify(reply);
        }
        const parsed = VirtualStreamBridge.parseFfmpegPassthroughArgs(args);
        if (parsed !== null) {
          if (!isAllowedVirtualFfmpegUrl(state.networkPermissions, parsed.inputUrl)) {
            const blockedReply: SpawnVirtualReply = {
              ok: false,
              code: 'unavailable',
              message: `Virtual ffmpeg input URL is not permitted for plugin "${state.pluginId}"`
            };
            return JSON.stringify(blockedReply);
          }
          postToMain({
            type: 'virtual_register',
            vmId: state.vmId,
            gen: state.gen,
            pluginId: state.pluginId,
            localUrl: parsed.localUrl,
            inputUrl: parsed.inputUrl,
            headersJson: JSON.stringify(parsed.headers)
          });
          const targetHost = extractHostname(parsed.inputUrl) || parsed.inputUrl;
          postToMain({
            type: 'log',
            vmId: state.vmId,
            gen: state.gen,
            pluginId: state.pluginId,
            level: 'info',
            message: `Virtual ffmpeg passthrough registered: ${parsed.localUrl} -> ${targetHost}`
          });
          const reply: SpawnVirtualReply = {
            ok: true,
            mode: 'serve',
            localUrl: parsed.localUrl,
            stderr: "Input #0, mov,mp4,m4a,3gp,3g2,mj2, from 'molly-hmos-avplayer-passthrough':\n  Stream #0:0: Audio: aac"
          };
          return JSON.stringify(reply);
        }
        const rawFfmpegInput = VirtualStreamBridge.extractFfmpegInputUrl(args);
        if (rawFfmpegInput.length > 0 && !isAllowedVirtualFfmpegUrl(state.networkPermissions, rawFfmpegInput)) {
          const blockedReply: SpawnVirtualReply = {
            ok: false,
            code: 'unavailable',
            message: `Virtual ffmpeg input URL is not permitted for plugin "${state.pluginId}"`
          };
          return JSON.stringify(blockedReply);
        }
        const fileCopy = VirtualStreamBridge.parseFfmpegFileCopyArgs(
          args,
          state.dataDir,
          state.pluginId,
          (u: string): boolean => isAllowedVirtualFfmpegUrl(state.networkPermissions, u)
        );
        if (fileCopy !== null) {
          const targetHost = extractHostname(fileCopy.inputUrl) || fileCopy.inputUrl;
          postToMain({
            type: 'log',
            vmId: state.vmId,
            gen: state.gen,
            pluginId: state.pluginId,
            level: 'info',
            message: `Virtual ffmpeg file-copy passthrough registered: ${fileCopy.targetPath} -> ${targetHost}`
          });
          const reply: SpawnVirtualReply = {
            ok: true,
            mode: 'oneshot',
            exitCode: 0,
            stdout: '',
            stderr: "Input #0, mov, from 'molly-hmos-file-passthrough':"
          };
          return JSON.stringify(reply);
        }
      }

      if (baseCmd === 'yt-dlp') {
        if (argsIncludeYtdlpVersion(args)) {
          const reply: SpawnVirtualReply = {
            ok: true,
            mode: 'oneshot',
            exitCode: 0,
            stdout: '2026.12.20-molly-hmos-innertube',
            stderr: ''
          };
          return JSON.stringify(reply);
        }
        const asyncReply: SpawnVirtualReply = { ok: true, mode: 'async_exec' };
        return JSON.stringify(asyncReply);
      }

      if (baseCmd.startsWith('cover-')) {
        const asyncReply: SpawnVirtualReply = { ok: true, mode: 'async_exec' };
        return JSON.stringify(asyncReply);
      }

      const unsupportedReply: SpawnVirtualReply = {
        ok: false,
        code: 'unsupported',
        message: `External CLI binary "${command}" is not available in HarmonyOS sandbox`
      };
      return JSON.stringify(unsupportedReply);
    }

    if (op === 'async_spawn_exec') {
      const parsed = JSON.parse(payloadJson) as Record<string, Object>;
      const cbId = Number(parsed['callbackId'] ?? 0);
      const cmd = String(parsed['command'] ?? '').trim();
      if (!isProcessAllowed(state.processPermissions, cmd)) {
        return hostErrorJson(
          `Plugin "${state.pluginId}" does not declare process permission for "${cmd}"`,
          'unsupported'
        );
      }
      postToMain({
        type: 'host_async_req',
        vmId: state.vmId,
        gen: state.gen,
        callbackId: Number.isFinite(cbId) ? cbId : 0,
        hostOp: 'async_spawn_exec',
        payloadJson
      });
      return '{}';
    }

    if (op === 'spawn_virtual_kill') {
      const p = JSON.parse(payloadJson) as SpawnVirtualKillPayload;
      const localUrl = (p.localUrl ?? '').trim();
      if (localUrl.length > 0) {
        postToMain({
          type: 'virtual_unregister',
          vmId: state.vmId,
          gen: state.gen,
          pluginId: state.pluginId,
          localUrl
        });
      }
      return '{}';
    }

    return hostErrorJson(`Unknown host op: ${op}`);
  } catch (e) {
    const msg = formatErrorMessage(e as Object);
    return hostErrorJson(msg);
  }
}

function handleCreate(msg: MainToWorkerMsg): void {
  const vmId = msg.vmId ?? '';
  const gen = msg.gen ?? 0;
  const pluginId = msg.pluginId ?? '';
  const dataDir = msg.dataDir ?? '';
  const pluginDir = msg.pluginDir ?? '';
  const mainRelPath = msg.mainRelPath ?? '';
  const memoryLimitMB = msg.memoryLimitMB ?? 128;

  if (vmId.length === 0 || pluginId.length === 0) {
    postToMain({ type: 'created', vmId, gen, ok: false, error: 'Invalid VM creation arguments' });
    return;
  }

  destroyVmState(vmId);
  ensureDir(dataDir);

  let localeDict: Record<string, string> | undefined = undefined;
  if (msg.localeDictJson && msg.localeDictJson.length > 0) {
    try {
      localeDict = JSON.parse(msg.localeDictJson) as Record<string, string>;
    } catch (_) {
      localeDict = undefined;
    }
  }

  const state: WorkerVMState = {
    vmId,
    gen,
    pluginId,
    mainRelPath,
    pluginDir,
    dataDir,
    networkPermissions: Array.isArray(msg.networkPermissions) ? msg.networkPermissions : [],
    processPermissions: Array.isArray(msg.processPermissions) ? msg.processPermissions : [],
    language: msg.language ?? 'zh-CN',
    localeDict,
    settingsMap: parseStringRecordToMap(msg.settingsJson),
    storageMap: parseStringRecordToMap(msg.storageJson),
    timers: new Map<number, number>(),
    destroyed: false
  };

  if (!isNativeJsvmReady()) {
    const missingMsg = buildNativeJsvmMissingMessage(state.language);
    hilog.error(LOG_DOMAIN, LOG_TAG, 'Native jsvm module unavailable: %{public}s', missingMsg);
    postToMain({ type: 'created', vmId, gen, ok: false, error: missingMsg });
    return;
  }

  let created = false;
  try {
    created = jsvm.createVM(vmId, memoryLimitMB);
  } catch (e) {
    const errMsg = formatErrorMessage(e as Object);
    postToMain({ type: 'created', vmId, gen, ok: false, error: `Failed to create JSVM for plugin "${pluginId}": ${errMsg}` });
    return;
  }
  if (!created) {
    let detail = '';
    try {
      if (typeof jsvm.getLastError === 'function') {
        detail = jsvm.getLastError();
      }
    } catch (_) {
      // ignore
    }
    const suffix = detail.length > 0 ? `: ${detail}` : '';
    postToMain({
      type: 'created',
      vmId,
      gen,
      ok: false,
      error: `Failed to create JSVM for plugin "${pluginId}"${suffix}`
    });
    return;
  }

  let registered = false;
  try {
    registered = jsvm.registerHostBridge(
      vmId,
      (op: string, payloadJson: string): string => {
        return handleHostSync(state, op, payloadJson);
      }
    );
  } catch (e) {
    try {
      jsvm.destroyVM(vmId);
    } catch (_) {
      // ignore
    }
    const errMsg = formatErrorMessage(e as Object);
    postToMain({
      type: 'created',
      vmId,
      gen,
      ok: false,
      error: `Failed to register host bridge for plugin "${pluginId}": ${errMsg}`
    });
    return;
  }
  if (!registered) {
    try {
      jsvm.destroyVM(vmId);
    } catch (_) {
      // ignore
    }
    postToMain({
      type: 'created',
      vmId,
      gen,
      ok: false,
      error: `Failed to register host bridge for plugin "${pluginId}"`
    });
    return;
  }

  vms.set(vmId, state);

  try {
    const meta: PluginRuntimeMeta = {
      id: pluginId,
      platform: 'harmonyos',
      arch: 'arm64',
      dir: pluginDir,
      dataDir
    };
    const bootstrapCode = buildPluginBootstrapScript(meta);
    const bootResRaw = jsvm.evalScript(vmId, bootstrapCode, '<molly-bootstrap>');
    const bootRes = JSON.parse(bootResRaw) as EvalScriptResult;
    if (bootRes.ok !== true) {
      throw new Error(`Bootstrap failed: ${bootRes.error ?? bootResRaw}`);
    }

    const mainPath = `${pluginDir}/${mainRelPath}`;
    const rawSource = fs.readTextSync(mainPath);
    const isTs = mainRelPath.toLowerCase().endsWith('.ts');
    const wrappedSource = wrapPluginModule(rawSource, isTs);
    const modResRaw = jsvm.evalScript(vmId, wrappedSource, mainRelPath);
    const modRes = JSON.parse(modResRaw) as EvalScriptResult;
    if (modRes.ok !== true) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Module eval failed for %{public}s: %{public}s',
        pluginId, modRes.error ?? modResRaw);
      throw new Error(`Module syntax/load error: ${modRes.error ?? modResRaw}`);
    }
    jsvm.drainMicrotasks(vmId);
    postToMain({ type: 'created', vmId, gen, ok: true });
  } catch (e) {
    destroyVmState(vmId);
    const errMsg = formatErrorMessage(e as Object);
    postToMain({ type: 'created', vmId, gen, ok: false, error: `Failed to load plugin "${pluginId}": ${errMsg}` });
  }
}

function handleCall(msg: MainToWorkerMsg): void {
  const vmId = msg.vmId ?? '';
  const gen = msg.gen ?? 0;
  const callId = msg.callId ?? 0;
  const method = msg.method ?? '';
  const paramsJson = msg.paramsJson ?? '';

  const state = vms.get(vmId);
  if (state === undefined || state.destroyed || state.gen !== gen) {
    postToMain({
      type: 'call_done',
      vmId,
      gen,
      callId,
      ok: false,
      code: 'unavailable',
      message: 'Plugin VM is not available in worker'
    });
    return;
  }

  try {
    const invokeCode =
      `globalThis.__molly_call__(${callId}, ${JSON.stringify(method)}, ${JSON.stringify(paramsJson)});`;
    const evalRaw = jsvm.evalScript(vmId, invokeCode, `<call:${method}>`);
    if (typeof evalRaw === 'string' && evalRaw.length > 0) {
      const evalRes = JSON.parse(evalRaw) as EvalScriptResult;
      if (evalRes && evalRes.ok === false) {
        throw new Error(evalRes.error ?? evalRaw);
      }
    }
    if (!state.destroyed && state.gen === gen) {
      jsvm.drainMicrotasks(vmId);
    }
  } catch (e) {
    destroyVmState(vmId);
    const errMsg = formatErrorMessage(e as Object);
    postToMain({
      type: 'call_done',
      vmId,
      gen,
      callId,
      ok: false,
      code: 'unknown',
      message: `Plugin "${state.pluginId}" crashed in "${method}": ${errMsg}`
    });
  }
}

workerPort.onmessage = (event: MessageEvents): void => {
  const msg = event.data as MainToWorkerMsg;
  if (!msg || typeof msg.type !== 'string') {
    return;
  }
  switch (msg.type) {
    case 'ping':
      postToMain({ type: 'pong', pingId: msg.pingId ?? 0 });
      break;
    case 'create':
      handleCreate(msg);
      break;
    case 'call':
      handleCall(msg);
      break;
    case 'set_language': {
      const state = vms.get(msg.vmId ?? '');
      if (state !== undefined && !state.destroyed && state.gen === (msg.gen ?? 0)) {
        state.language = msg.language ?? state.language;
        if (msg.localeDictJson && msg.localeDictJson.length > 0) {
          try {
            state.localeDict = JSON.parse(msg.localeDictJson) as Record<string, string>;
          } catch (_) {
            state.localeDict = undefined;
          }
        } else {
          state.localeDict = undefined;
        }
      }
      break;
    }
    case 'set_setting': {
      const state = vms.get(msg.vmId ?? '');
      if (state !== undefined && !state.destroyed && state.gen === (msg.gen ?? 0)) {
        const key = msg.key ?? '';
        const value = msg.value ?? '';
        if (value.length === 0) {
          state.settingsMap.delete(key);
        } else {
          state.settingsMap.set(key, value);
        }
      }
      break;
    }
    case 'host_async_reply': {
      const state = vms.get(msg.vmId ?? '');
      if (state !== undefined && !state.destroyed && state.gen === (msg.gen ?? 0)) {
        resolveVmAsync(state, msg.callbackId ?? 0, msg.isError === true, msg.payloadJson ?? '{}');
      }
      break;
    }
    case 'destroy':
      destroyVmState(msg.vmId ?? '');
      break;
    default:
      break;
  }
};

workerPort.onmessageerror = (event: MessageEvents): void => {
  hilog.error(LOG_DOMAIN, LOG_TAG, 'Worker messageerror: %{public}s', String(event.data));
};

workerPort.onerror = (event: ErrorEvent): void => {
  hilog.error(LOG_DOMAIN, LOG_TAG, 'Worker uncaught error: %{public}s', event.message);
};
