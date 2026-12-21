/**
 * Remote helper bridge client for HarmonyOS NEXT sandbox.
 * Delegates unsupported desktop CLI helpers (e.g. full ffmpeg transcoding, yt-dlp,
 * custom platform binaries) to a user-configured LAN / self-hosted HTTP helper service
 * exposing `/v1/health` and `/v1/spawn`.
 * Strict ArkTS compliant.
 */

import { http } from '@kit.NetworkKit';
import { VirtualStreamBridge } from './VirtualStreamBridge';
import { VirtualExecResult } from './YouTubeExtractor';

export interface RemoteBridgeConfig {
  url: string;
  token: string;
}

export interface RemoteBridgeTestResult {
  ok: boolean;
  version: string;
  tools: string[];
  error: string;
}

interface RawHealthResponse {
  ok?: boolean;
  version?: string;
  tools?: string[];
  error?: string;
}

interface RemoteSpawnRequest {
  pluginId: string;
  command: string;
  args: string[];
  stdin: string;
}

interface RawRemoteSpawnResponse {
  ok?: boolean;
  exitCode?: number;
  stdout?: string;
  stderr?: string;
  error?: string;
  streamUrl?: string;
  localUrl?: string;
  headers?: Record<string, string>;
}

const HEALTH_TIMEOUT_MS = 8000;
const SPAWN_CONNECT_TIMEOUT_MS = 10000;
const SPAWN_READ_TIMEOUT_MS = 45000;
const MAX_RESPONSE_BYTES = 10 * 1024 * 1024;
const HTTP_SCHEME_RE = /^https?:\/\//i;
const LOOPBACK_ARG_RE = /^https?:\/\/127\.0\.0\.1:\d+/i;
const LOOPBACK_HOST_URL_RE = /(https?:\/\/)(?:127\.0\.0\.1|localhost)(?=(?::\d+)?(?:\/|\s|"|'|$|\?|#))/gi;
const LOOPBACK_SINGLE_URL_RE = /https?:\/\/(?:127\.0\.0\.1|localhost)(?::\d+)?[^\s"']*/gi;

function extractHostnameFromBaseUrl(baseUrl: string): string {
  const schemeIdx = baseUrl.indexOf('://');
  if (schemeIdx < 0) {
    return '';
  }
  const rest = baseUrl.substring(schemeIdx + 3);
  const slashIdx = rest.indexOf('/');
  const authority = slashIdx >= 0 ? rest.substring(0, slashIdx) : rest;
  if (authority.length === 0) {
    return '';
  }
  if (authority.startsWith('[')) {
    const closeIdx = authority.indexOf(']');
    return closeIdx > 0 ? authority.substring(0, closeIdx + 1) : authority;
  }
  const colonIdx = authority.indexOf(':');
  return colonIdx >= 0 ? authority.substring(0, colonIdx) : authority;
}

function isLoopbackHost(host: string): boolean {
  const lower = host.toLowerCase();
  return lower === '127.0.0.1' || lower === 'localhost' || lower === '[::1]';
}

function resolveRemoteStreamUrl(rawUrl: string, baseUrl: string, remoteHost: string): string {
  const trimmed = rawUrl.trim();
  if (trimmed.length === 0) {
    return '';
  }
  if (trimmed.startsWith('/')) {
    return `${baseUrl}${trimmed}`;
  }
  if (remoteHost.length === 0 || isLoopbackHost(remoteHost)) {
    return trimmed;
  }
  return trimmed.replace(LOOPBACK_HOST_URL_RE, `$1${remoteHost}`);
}

function rewriteLoopbackUrlsInText(text: string, remoteHost: string): string {
  if (text.length === 0 || remoteHost.length === 0 || isLoopbackHost(remoteHost)) {
    return text;
  }
  return text.replace(LOOPBACK_HOST_URL_RE, `$1${remoteHost}`);
}

function extractProtocolAndHost(rawUrl: string): string {
  const trimmed = rawUrl.trim();
  const schemeIdx = trimmed.indexOf('://');
  if (schemeIdx <= 0) {
    return '';
  }
  const protocol = trimmed.substring(0, schemeIdx).toLowerCase();
  const rest = trimmed.substring(schemeIdx + 3);
  let end = rest.length;
  const slashIdx = rest.indexOf('/');
  if (slashIdx >= 0 && slashIdx < end) {
    end = slashIdx;
  }
  const qIdx = rest.indexOf('?');
  if (qIdx >= 0 && qIdx < end) {
    end = qIdx;
  }
  const hIdx = rest.indexOf('#');
  if (hIdx >= 0 && hIdx < end) {
    end = hIdx;
  }
  let authority = rest.substring(0, end);
  const atIdx = authority.lastIndexOf('@');
  if (atIdx >= 0) {
    authority = authority.substring(atIdx + 1);
  }
  if (authority.length === 0) {
    return '';
  }
  let hostPart = authority;
  let port = '';
  if (authority.startsWith('[')) {
    const closeIdx = authority.indexOf(']');
    if (closeIdx > 0) {
      hostPart = authority.substring(0, closeIdx + 1).toLowerCase();
      if (authority.charAt(closeIdx + 1) === ':') {
        port = authority.substring(closeIdx + 2);
      }
    }
  } else {
    const colonIdx = authority.lastIndexOf(':');
    if (colonIdx >= 0) {
      hostPart = authority.substring(0, colonIdx).toLowerCase();
      port = authority.substring(colonIdx + 1);
    } else {
      hostPart = authority.toLowerCase();
    }
  }
  if ((protocol === 'http' && port === '80') || (protocol === 'https' && port === '443')) {
    port = '';
  }
  return port.length > 0 ? `${protocol}://${hostPart}:${port}` : `${protocol}://${hostPart}`;
}

function buildStreamHeaders(
  bridge: RemoteBridgeConfig,
  extraHeaders: Record<string, string> | undefined,
  targetUrl?: string
): Record<string, string> {
  const headers: Record<string, string> = {};
  let hasAuth = false;
  if (extraHeaders !== undefined) {
    const keys = Object.keys(extraHeaders);
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      const v = extraHeaders[k];
      if (typeof v === 'string' && v.length > 0) {
        headers[k] = v;
        if (k.toLowerCase() === 'authorization') {
          hasAuth = true;
        }
      }
    }
  }
  const cleanToken = bridge.token.trim();
  if (cleanToken.length > 0 && !hasAuth && targetUrl !== undefined && targetUrl.length > 0) {
    const bridgeOrigin = extractProtocolAndHost(bridge.url);
    const targetOrigin = extractProtocolAndHost(targetUrl);
    if (bridgeOrigin.length > 0 && targetOrigin === bridgeOrigin) {
      headers['Authorization'] = `Bearer ${cleanToken}`;
    }
  }
  return headers;
}

function findLoopbackUrlInArgs(args: string[]): string {
  for (let i = 0; i < args.length; i++) {
    const candidate = args[i].trim();
    if (LOOPBACK_ARG_RE.test(candidate)) {
      return candidate;
    }
  }
  return '';
}

function registerRewrittenLoopbackUrlsFromStdout(
  originalStdout: string,
  bridge: RemoteBridgeConfig,
  baseUrl: string,
  remoteHost: string,
  rawHeaders: Record<string, string> | undefined,
  pluginId: string
): void {
  if (originalStdout.length === 0 || remoteHost.length === 0 || isLoopbackHost(remoteHost)) {
    return;
  }
  const matches = originalStdout.match(LOOPBACK_SINGLE_URL_RE);
  if (matches === null) {
    return;
  }
  for (let i = 0; i < matches.length; i++) {
    const originalUrl = matches[i];
    const resolvedUrl = resolveRemoteStreamUrl(originalUrl, baseUrl, remoteHost);
    if (resolvedUrl.length > 0 && resolvedUrl !== originalUrl) {
      const urlHeaders = buildStreamHeaders(bridge, rawHeaders, resolvedUrl);
      VirtualStreamBridge.register(originalUrl, resolvedUrl, urlHeaders, pluginId);
    }
  }
}

export class RemoteHelperBridge {
  static normalizeBaseUrl(raw: string): string {
    let s = raw.trim();
    if (!HTTP_SCHEME_RE.test(s)) {
      return '';
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    const schemeIdx = s.indexOf('://');
    if (schemeIdx < 0) {
      return '';
    }
    const rest = s.substring(schemeIdx + 3);
    if (rest.length === 0 || rest.startsWith('/')) {
      return '';
    }
    return s;
  }

  static async testConnection(url: string, token: string): Promise<RemoteBridgeTestResult> {
    const base = RemoteHelperBridge.normalizeBaseUrl(url);
    if (base.length === 0) {
      return {
        ok: false,
        version: '',
        tools: [],
        error: 'Invalid remote helper URL (must start with http:// or https://)'
      };
    }

    const req = http.createHttp();
    try {
      const headers: Record<string, string> = {
        'Accept': 'application/json'
      };
      const cleanToken = token.trim();
      if (cleanToken.length > 0) {
        headers['Authorization'] = `Bearer ${cleanToken}`;
      }

      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: headers,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: HEALTH_TIMEOUT_MS,
        readTimeout: HEALTH_TIMEOUT_MS,
        maxLimit: 1024 * 1024
      };

      const resp = await req.request(`${base}/v1/health`, options);
      const statusCode = Number(resp.responseCode);
      const body = typeof resp.result === 'string' ? resp.result : '';

      let parsed: RawHealthResponse | null = null;
      if (body.length > 0) {
        try {
          parsed = JSON.parse(body) as RawHealthResponse;
        } catch (_) {
          parsed = null;
        }
      }

      if (statusCode < 200 || statusCode >= 300) {
        const parsedErr = parsed !== null && typeof parsed.error === 'string' ? parsed.error.trim() : '';
        return {
          ok: false,
          version: '',
          tools: [],
          error: parsedErr.length > 0 ? parsedErr : `Remote helper returned HTTP ${statusCode}`
        };
      }

      if (parsed === null) {
        return {
          ok: false,
          version: '',
          tools: [],
          error: 'Remote helper returned invalid JSON from /v1/health'
        };
      }

      const version = typeof parsed.version === 'string' ? parsed.version : '';
      const tools: string[] = [];
      if (Array.isArray(parsed.tools)) {
        for (let i = 0; i < parsed.tools.length; i++) {
          const item = parsed.tools[i];
          if (typeof item === 'string' && item.trim().length > 0) {
            tools.push(item.trim());
          }
        }
      }

      if (parsed.ok === false) {
        const errMsg = typeof parsed.error === 'string' && parsed.error.trim().length > 0
          ? parsed.error.trim()
          : 'Remote helper reported unhealthy status';
        return {
          ok: false,
          version,
          tools,
          error: errMsg
        };
      }

      return {
        ok: true,
        version,
        tools,
        error: ''
      };
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      return {
        ok: false,
        version: '',
        tools: [],
        error: msg
      };
    } finally {
      try {
        req.destroy();
      } catch (_) {
        // Ignore destroy error
      }
    }
  }

  static async execRemote(
    config: RemoteBridgeConfig,
    pluginId: string,
    command: string,
    args: string[],
    stdin: string
  ): Promise<VirtualExecResult> {
    const base = RemoteHelperBridge.normalizeBaseUrl(config.url);
    if (base.length === 0) {
      return {
        ok: false,
        exitCode: 1,
        stdout: '',
        stderr: '',
        error: 'Remote helper URL is not configured or invalid'
      };
    }

    const cleanToken = config.token.trim();
    const remoteHost = extractHostnameFromBaseUrl(base);
    const req = http.createHttp();

    try {
      const headers: Record<string, string> = {
        'Content-Type': 'application/json',
        'Accept': 'application/json'
      };
      if (cleanToken.length > 0) {
        headers['Authorization'] = `Bearer ${cleanToken}`;
      }

      const payload: RemoteSpawnRequest = {
        pluginId,
        command,
        args,
        stdin
      };

      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: JSON.stringify(payload),
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: SPAWN_CONNECT_TIMEOUT_MS,
        readTimeout: SPAWN_READ_TIMEOUT_MS,
        maxLimit: MAX_RESPONSE_BYTES
      };

      const resp = await req.request(`${base}/v1/spawn`, options);
      const statusCode = Number(resp.responseCode);
      const body = typeof resp.result === 'string' ? resp.result : '';

      let parsed: RawRemoteSpawnResponse | null = null;
      if (body.length > 0) {
        try {
          parsed = JSON.parse(body) as RawRemoteSpawnResponse;
        } catch (_) {
          parsed = null;
        }
      }

      if (statusCode < 200 || statusCode >= 300) {
        const errFromJson = parsed !== null && typeof parsed.error === 'string' ? parsed.error.trim() : '';
        const stderrFromJson = parsed !== null && typeof parsed.stderr === 'string' ? parsed.stderr : '';
        const codeFromJson = parsed !== null && typeof parsed.exitCode === 'number' && parsed.exitCode !== 0
          ? parsed.exitCode
          : 1;
        const errMsg = errFromJson.length > 0 ? errFromJson : `Remote helper spawn failed with HTTP ${statusCode}`;
        return {
          ok: false,
          exitCode: codeFromJson,
          stdout: '',
          stderr: stderrFromJson.length > 0 ? stderrFromJson : errMsg,
          error: errMsg
        };
      }

      if (parsed === null) {
        const errMsg = 'Remote helper returned invalid JSON from /v1/spawn';
        return {
          ok: false,
          exitCode: 1,
          stdout: '',
          stderr: errMsg,
          error: errMsg
        };
      }

      const rawStdout = typeof parsed.stdout === 'string' ? parsed.stdout : '';
      const stderr = typeof parsed.stderr === 'string' ? parsed.stderr : '';
      const exitCode = typeof parsed.exitCode === 'number'
        ? parsed.exitCode
        : (parsed.ok === false ? 1 : 0);
      const ok = typeof parsed.ok === 'boolean' ? parsed.ok : exitCode === 0;
      const error = typeof parsed.error === 'string' ? parsed.error : (ok ? '' : stderr);

      const normalizedBridge: RemoteBridgeConfig = { url: base, token: cleanToken };
      let stdout = rewriteLoopbackUrlsInText(rawStdout, remoteHost);
      registerRewrittenLoopbackUrlsFromStdout(
        rawStdout,
        normalizedBridge,
        base,
        remoteHost,
        parsed.headers,
        pluginId
      );

      const rawStreamUrl = typeof parsed.streamUrl === 'string' ? parsed.streamUrl.trim() : '';
      if (rawStreamUrl.length > 0) {
        const resolvedStreamUrl = resolveRemoteStreamUrl(rawStreamUrl, base, remoteHost);
        const streamHeaders = buildStreamHeaders(normalizedBridge, parsed.headers, resolvedStreamUrl);
        const explicitLocal = typeof parsed.localUrl === 'string' ? parsed.localUrl.trim() : '';
        const bridgeKey = explicitLocal.length > 0 ? explicitLocal : findLoopbackUrlInArgs(args);

        if (bridgeKey.length > 0 && resolvedStreamUrl.length > 0) {
          VirtualStreamBridge.register(bridgeKey, resolvedStreamUrl, streamHeaders, pluginId);
        }
        if (resolvedStreamUrl.length > 0 && resolvedStreamUrl !== rawStreamUrl) {
          VirtualStreamBridge.register(rawStreamUrl, resolvedStreamUrl, streamHeaders, pluginId);
        }
        if (stdout.trim().length === 0 && bridgeKey.length === 0 && resolvedStreamUrl.length > 0) {
          stdout = `${resolvedStreamUrl}\n`;
        }
      }

      return {
        ok,
        exitCode,
        stdout,
        stderr,
        error
      };
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      return {
        ok: false,
        exitCode: 1,
        stdout: '',
        stderr: msg,
        error: msg
      };
    } finally {
      try {
        req.destroy();
      } catch (_) {
        // Ignore destroy error
      }
    }
  }
}
