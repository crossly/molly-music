/**
 * Manages a single plugin's isolated HarmonyOS JSVM (V8) instance,
 * atomic settings/storage persistence, network-guarded fetch bridge,
 * timers, redirect server, web sign-in, and call timeouts.
 * Strict ArkTS compliant.
 */

import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import jsvm from 'libmolly_jsvm.so';
import {
  MusicError,
  MusicErrorCode,
  PluginManifest,
  RedirectOptions,
  SignInPrompt,
  WebSignInOptions
} from '../model/MusicModels';
import { PluginHostCallbacks } from '../store/AppStoreContract';
import {
  aesEcbEncryptHex,
  base64ToBytes,
  bytesToBase64,
  md5Hex,
  stringToUtf8Bytes,
  utf8BytesToString
} from './CryptoUtil';
import { buildPluginBootstrapScript, PluginRuntimeMeta } from './PluginBootstrap';
import { wrapPluginModule } from './PluginTranspiler';
import { extractHostname, networkAllowsHost } from './RequestHeadersEngine';
import { waitForLocalRedirect } from './RedirectServer';
import { VirtualStreamBridge } from './VirtualStreamBridge';
import { VirtualExecResult, YouTubeExtractor } from './YouTubeExtractor';
import { RemoteBridgeConfig, RemoteHelperBridge } from './RemoteHelperBridge';

const LOG_DOMAIN = 0x0001;
const LOG_TAG = 'PluginVM';
const VM_MEMORY_LIMIT_MB = 256;
export const DEFAULT_CALL_TIMEOUT_MS = 60 * 1000;
export const SIGN_IN_TIMEOUT_MS = 5 * 60 * 1000;

interface EvalScriptResult {
  ok?: boolean;
  value?: string;
  error?: string;
}

interface PendingCall {
  resolve: (json: string) => void;
  reject: (err: MusicError) => void;
  timerId: number;
}

interface KeyPayload {
  key?: string;
}

interface StorageSetPayload {
  key?: string;
  valueJson?: string;
}

interface TextPayload {
  text?: string;
}

interface NamePayload {
  name?: string;
}

interface AesPayload {
  key?: string;
  text?: string;
}

interface UrlPayload {
  url?: string;
}

interface SignInPromptPayload {
  qr?: string;
  text?: string;
}

interface LogPayload {
  level?: string;
  message?: string;
}

interface CallDonePayload {
  callId?: number;
  ok?: boolean;
  json?: string;
  code?: string;
  message?: string;
}

interface TimerPayload {
  callbackId?: number;
  delayMs?: number;
}

interface ClearTimerPayload {
  callbackId?: number;
}

interface FetchPayload {
  callbackId?: number;
  url?: string;
  method?: string;
  headers?: Record<string, string>;
  hasBody?: boolean;
  bodyBase64?: string;
  redirect?: string;
}

interface WaitRedirectPayload {
  callbackId?: number;
  port?: number;
  path?: string;
  timeout?: number;
  page?: string;
}

interface WebSignInPayload {
  callbackId?: number;
  url?: string;
  cookiesOf?: string;
  until?: string[];
  userAgent?: string;
  redirectPrefix?: string;
}

interface FetchBridgeResult {
  status: number;
  statusText: string;
  url: string;
  redirected?: boolean;
  headers: Record<string, string>;
  setCookies: string[];
  bodyBase64: string;
}

interface HostErrorReply {
  __error: boolean;
  code?: string;
  message: string;
}

interface AsyncErrorReply {
  code: string;
  message: string;
}

interface StringValueReply {
  value: string;
}

interface StorageGetReply {
  found: boolean;
  valueJson: string;
}

interface CookieReply {
  cookie: string;
  redirectUrl?: string;
  url?: string;
}

interface SpawnVirtualPayload {
  command?: string;
  args?: string[];
}

interface SpawnVirtualKillPayload {
  localUrl?: string;
}

interface YouTubePlayerAudioTrack {
  audioIsDefault?: boolean;
}

interface YouTubePlayerAdaptiveFormat {
  url?: string;
  mimeType?: string;
  isDrc?: boolean;
  audioTrack?: YouTubePlayerAudioTrack;
}

interface YouTubePlayerStreamingData {
  adaptiveFormats?: Object[];
}

interface YouTubePlayerResponse {
  streamingData?: YouTubePlayerStreamingData;
}

interface SpawnVirtualReply {
  ok: boolean;
  mode?: string;
  exitCode?: number;
  stdout?: string;
  stderr?: string;
  localUrl?: string;
  code?: string;
  message?: string;
}

interface AsyncSpawnExecPayload {
  callbackId?: number;
  command?: string;
  args?: string[];
  stdin?: string;
}

interface AsyncSpawnExecReply {
  exitCode: number;
  stdout: string;
  stderr: string;
}

function extractBaseCommand(command: string): string {
  const trimmed = command.trim();
  if (trimmed.length === 0) {
    return '';
  }
  const slashIdx = trimmed.lastIndexOf('/');
  const backslashIdx = trimmed.lastIndexOf('\\');
  const sepIdx = slashIdx > backslashIdx ? slashIdx : backslashIdx;
  let base = sepIdx >= 0 ? trimmed.substring(sepIdx + 1) : trimmed;
  base = base.toLowerCase();
  if (base.endsWith('.exe')) {
    base = base.substring(0, base.length - 4);
  }
  return base;
}

function argsIncludeVersionOrHelp(args: string[]): boolean {
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '-version' || a === '--version' || a === '-h' || a === '-help' || a === '--help') {
      return true;
    }
  }
  return false;
}

function argsIncludeYtdlpVersion(args: string[]): boolean {
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '--version' || a === '-version') {
      return true;
    }
  }
  return args.length === 1 && args[0] === '-v';
}

function filterYouTubePlayerAdaptiveFormats(rawJson: string): string | null {
  try {
    const cleanJson = rawJson.charCodeAt(0) === 0xfeff ? rawJson.substring(1) : rawJson;
    const parsed = JSON.parse(cleanJson) as YouTubePlayerResponse;
    if (!parsed || !parsed.streamingData || !Array.isArray(parsed.streamingData.adaptiveFormats)) {
      return null;
    }
    const adaptive = parsed.streamingData.adaptiveFormats;
    let hasCompatibleMp4 = false;
    let hasWebmAudio = false;

    for (let i = 0; i < adaptive.length; i++) {
      const item = adaptive[i];
      if (item === null || item === undefined || typeof item !== 'object') {
        continue;
      }
      const fmt = item as YouTubePlayerAdaptiveFormat;
      const mime = typeof fmt.mimeType === 'string' ? fmt.mimeType.toLowerCase() : '';
      if (mime.startsWith('audio/webm')) {
        hasWebmAudio = true;
        continue;
      }
      if (mime.startsWith('audio/mp4')) {
        const fmtUrl = typeof fmt.url === 'string' ? fmt.url.trim() : '';
        const isDrc = fmt.isDrc === true;
        const isNonDefaultTrack =
          fmt.audioTrack !== undefined &&
          fmt.audioTrack !== null &&
          fmt.audioTrack.audioIsDefault === false;
        const isAacCompatible = mime.indexOf('mp4a') >= 0 || mime.indexOf('codecs=') < 0;
        if (fmtUrl.length > 0 && !isDrc && !isNonDefaultTrack && isAacCompatible) {
          hasCompatibleMp4 = true;
        }
      }
    }

    if (!hasCompatibleMp4 || !hasWebmAudio) {
      return null;
    }

    const filtered: Object[] = [];
    for (let i = 0; i < adaptive.length; i++) {
      const item = adaptive[i];
      if (item !== null && item !== undefined && typeof item === 'object') {
        const fmt = item as YouTubePlayerAdaptiveFormat;
        const mime = typeof fmt.mimeType === 'string' ? fmt.mimeType.toLowerCase() : '';
        if (mime.startsWith('audio/webm')) {
          continue;
        }
      }
      filtered.push(item);
    }
    parsed.streamingData.adaptiveFormats = filtered;
    return JSON.stringify(parsed);
  } catch (_) {
    return null;
  }
}

function cookieStringHasAllNames(cookieStr: string, requiredNames: string[]): boolean {
  if (requiredNames.length === 0) {
    return true;
  }
  const present = new Set<string>();
  const parts = cookieStr.split(';');
  for (let i = 0; i < parts.length; i++) {
    const seg = parts[i].trim();
    const eq = seg.indexOf('=');
    if (eq > 0) {
      const name = seg.substring(0, eq).trim();
      const val = seg.substring(eq + 1).trim();
      if (name.length > 0 && val.length > 0) {
        present.add(name);
      }
    }
  }
  for (let i = 0; i < requiredNames.length; i++) {
    if (!present.has(requiredNames[i])) {
      return false;
    }
  }
  return true;
}

function hostErrorJson(message: string, code?: string): string {
  const reply: HostErrorReply = code !== undefined
    ? { __error: true, code, message }
    : { __error: true, message };
  return JSON.stringify(reply);
}

function asyncErrorJson(code: string, message: string): string {
  const reply: AsyncErrorReply = { code, message };
  return JSON.stringify(reply);
}

function stringValueJson(value: string): string {
  const reply: StringValueReply = { value };
  return JSON.stringify(reply);
}

function storageGetJson(found: boolean, valueJson: string): string {
  const reply: StorageGetReply = { found, valueJson };
  return JSON.stringify(reply);
}

function mapErrorCode(code: string): MusicErrorCode {
  if (
    code === 'signIn' ||
    code === 'setup' ||
    code === 'unavailable' ||
    code === 'unsupported' ||
    code === 'network' ||
    code === 'timeout'
  ) {
    return code;
  }
  return 'unknown';
}

const MAX_FETCH_REDIRECTS = 10;

function isStandardHttpMethod(upperMethod: string): boolean {
  return (
    upperMethod === 'GET' ||
    upperMethod === 'POST' ||
    upperMethod === 'PUT' ||
    upperMethod === 'DELETE' ||
    upperMethod === 'HEAD' ||
    upperMethod === 'OPTIONS' ||
    upperMethod === 'TRACE' ||
    upperMethod === 'CONNECT'
  );
}

function mapHttpMethod(method: string): http.RequestMethod {
  const upper = method.toUpperCase();
  if (upper === 'POST') {
    return http.RequestMethod.POST;
  }
  if (upper === 'PUT') {
    return http.RequestMethod.PUT;
  }
  if (upper === 'DELETE') {
    return http.RequestMethod.DELETE;
  }
  if (upper === 'HEAD') {
    return http.RequestMethod.HEAD;
  }
  if (upper === 'OPTIONS') {
    return http.RequestMethod.OPTIONS;
  }
  if (upper === 'TRACE') {
    return http.RequestMethod.TRACE;
  }
  if (upper === 'CONNECT') {
    return http.RequestMethod.CONNECT;
  }
  return http.RequestMethod.GET;
}

function stripHostBracketsAndPort(rawHost: string): string {
  let h = rawHost.trim().toLowerCase();
  if (h.startsWith('[')) {
    const close = h.indexOf(']');
    if (close > 0) {
      return h.substring(1, close);
    }
    return h.substring(1);
  }
  const colonIdx = h.lastIndexOf(':');
  if (colonIdx >= 0 && h.indexOf(':') === colonIdx) {
    return h.substring(0, colonIdx);
  }
  return h;
}

function parseIpv4Octets(host: string): number[] | null {
  const parts = host.split('.');
  if (parts.length !== 4) {
    return null;
  }
  const octets: number[] = [];
  for (let i = 0; i < 4; i++) {
    const seg = parts[i];
    if (seg.length === 0 || seg.length > 3) {
      return null;
    }
    for (let j = 0; j < seg.length; j++) {
      const c = seg.charCodeAt(j);
      if (c < 48 || c > 57) {
        return null;
      }
    }
    const val = Number(seg);
    if (!Number.isFinite(val) || val < 0 || val > 255) {
      return null;
    }
    octets.push(val);
  }
  return octets;
}

function isLoopbackOrLinkLocalHost(host: string): boolean {
  const clean = stripHostBracketsAndPort(host);
  if (clean.length === 0) {
    return false;
  }
  if (clean === 'localhost' || clean.endsWith('.localhost')) {
    return true;
  }
  if (
    clean === '::1' ||
    clean === '::' ||
    clean === '0:0:0:0:0:0:0:1' ||
    clean === '0:0:0:0:0:0:0:0' ||
    clean.startsWith('fe80:') ||
    clean.startsWith('fe9') ||
    clean.startsWith('fea') ||
    clean.startsWith('feb')
  ) {
    return true;
  }
  if (clean.startsWith('::ffff:')) {
    const mapped = clean.substring('::ffff:'.length);
    if (mapped.indexOf('.') >= 0) {
      return isLoopbackOrLinkLocalHost(mapped);
    }
    if (mapped.startsWith('7f') || mapped.startsWith('a9fe:') || mapped.startsWith('0:')) {
      return true;
    }
  }
  const octets = parseIpv4Octets(clean);
  if (octets !== null) {
    if (octets[0] === 127 || octets[0] === 0) {
      return true;
    }
    if (octets[0] === 169 && octets[1] === 254) {
      return true;
    }
  }
  return false;
}

function isPrivateOrLoopbackHost(host: string): boolean {
  if (isLoopbackOrLinkLocalHost(host)) {
    return true;
  }
  const clean = stripHostBracketsAndPort(host);
  if (clean.length === 0) {
    return false;
  }
  if (clean.startsWith('fc') || clean.startsWith('fd')) {
    if (clean.indexOf(':') >= 0) {
      return true;
    }
  }
  if (clean.startsWith('::ffff:')) {
    const mapped = clean.substring('::ffff:'.length);
    if (mapped.indexOf('.') >= 0) {
      return isPrivateOrLoopbackHost(mapped);
    }
    if (mapped.startsWith('a00:') || mapped.startsWith('c0a8:')) {
      return true;
    }
    if (mapped.startsWith('ac1')) {
      return true;
    }
  }
  const octets = parseIpv4Octets(clean);
  if (octets !== null) {
    if (octets[0] === 10) {
      return true;
    }
    if (octets[0] === 172 && octets[1] >= 16 && octets[1] <= 31) {
      return true;
    }
    if (octets[0] === 192 && octets[1] === 168) {
      return true;
    }
  }
  return false;
}

function isHostExplicitlyListed(network: string[], host: string): boolean {
  const target = stripHostBracketsAndPort(host);
  if (target.length === 0) {
    return false;
  }
  for (let i = 0; i < network.length; i++) {
    const pattern = network[i].trim().toLowerCase();
    if (pattern.length === 0 || pattern === '*' || pattern.startsWith('*.')) {
      continue;
    }
    if (stripHostBracketsAndPort(pattern) === target) {
      return true;
    }
  }
  return false;
}

function normalizeUrlPath(path: string): string {
  if (path.length === 0) {
    return '/';
  }
  const trailingSlash = path.endsWith('/') && path.length > 1;
  const segs = path.split('/');
  const stack: string[] = [];
  for (let i = 0; i < segs.length; i++) {
    const seg = segs[i];
    if (seg.length === 0 || seg === '.') {
      continue;
    }
    if (seg === '..') {
      if (stack.length > 0) {
        stack.pop();
      }
    } else {
      stack.push(seg);
    }
  }
  return `/${stack.join('/')}${trailingSlash && stack.length > 0 ? '/' : ''}`;
}

function extractNormalizedOrigin(rawUrl: string): string {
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
  const hashIdx = rest.indexOf('#');
  if (hashIdx >= 0 && hashIdx < end) {
    end = hashIdx;
  }
  let authority = rest.substring(0, end);
  const atIdx = authority.lastIndexOf('@');
  if (atIdx >= 0) {
    authority = authority.substring(atIdx + 1);
  }
  let hostPart = authority;
  let port = '';
  if (authority.startsWith('[')) {
    const closeBr = authority.indexOf(']');
    if (closeBr >= 0) {
      hostPart = authority.substring(0, closeBr + 1).toLowerCase();
      if (authority.charAt(closeBr + 1) === ':') {
        port = authority.substring(closeBr + 2);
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

function resolveRedirectUrl(baseUrl: string, location: string): string {
  const loc = location.trim();
  if (loc.length === 0) {
    return '';
  }
  if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(loc)) {
    const lower = loc.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return loc;
    }
    return '';
  }
  const schemeIdx = baseUrl.indexOf('://');
  if (schemeIdx <= 0) {
    return '';
  }
  const protocol = baseUrl.substring(0, schemeIdx + 1).toLowerCase();
  const rest = baseUrl.substring(schemeIdx + 3);
  let authEnd = rest.length;
  const slashIdx = rest.indexOf('/');
  if (slashIdx >= 0 && slashIdx < authEnd) {
    authEnd = slashIdx;
  }
  const qIdx = rest.indexOf('?');
  if (qIdx >= 0 && qIdx < authEnd) {
    authEnd = qIdx;
  }
  const hIdx = rest.indexOf('#');
  if (hIdx >= 0 && hIdx < authEnd) {
    authEnd = hIdx;
  }
  const authority = rest.substring(0, authEnd);
  const origin = `${protocol}//${authority}`;
  const tail = rest.substring(authEnd);

  let basePath = '/';
  let baseQuery = '';
  if (tail.length > 0) {
    const tailHash = tail.indexOf('#');
    const noHash = tailHash >= 0 ? tail.substring(0, tailHash) : tail;
    const tailQ = noHash.indexOf('?');
    if (tailQ >= 0) {
      basePath = tailQ > 0 ? noHash.substring(0, tailQ) : '/';
      baseQuery = noHash.substring(tailQ);
    } else {
      basePath = noHash.length > 0 ? noHash : '/';
    }
  }

  if (loc.startsWith('//')) {
    return `${protocol}${loc}`;
  }
  if (loc.startsWith('?')) {
    return `${origin}${basePath}${loc}`;
  }
  if (loc.startsWith('#')) {
    return `${origin}${basePath}${baseQuery}${loc}`;
  }

  let locPath = loc;
  let locSuffix = '';
  const locQ = loc.indexOf('?');
  const locH = loc.indexOf('#');
  let suffixIdx = -1;
  if (locQ >= 0 && (locH < 0 || locQ < locH)) {
    suffixIdx = locQ;
  } else if (locH >= 0) {
    suffixIdx = locH;
  }
  if (suffixIdx >= 0) {
    locPath = loc.substring(0, suffixIdx);
    locSuffix = loc.substring(suffixIdx);
  }

  if (loc.startsWith('/')) {
    return `${origin}${normalizeUrlPath(locPath)}${locSuffix}`;
  }
  const lastSlash = basePath.lastIndexOf('/');
  const baseDir = lastSlash >= 0 ? basePath.substring(0, lastSlash + 1) : '/';
  return `${origin}${normalizeUrlPath(baseDir + locPath)}${locSuffix}`;
}

function stripHeadersCaseInsensitive(headers: Record<string, string>, bannedLower: string[]): Record<string, string> {
  const next: Record<string, string> = {};
  const keys = Object.keys(headers);
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    if (bannedLower.indexOf(k.toLowerCase()) >= 0) {
      continue;
    }
    next[k] = headers[k];
  }
  return next;
}

function copyHeadersMap(src: Record<string, string>): Record<string, string> {
  const out: Record<string, string> = {};
  const keys = Object.keys(src);
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    out[k] = src[k];
  }
  return out;
}

function splitCombinedSetCookie(raw: string): string[] {
  const out: string[] = [];
  const lines = raw.split(/\r?\n/);
  for (let l = 0; l < lines.length; l++) {
    const line = lines[l].trim();
    if (line.length === 0) {
      continue;
    }
    // Split on comma followed by cookie-name=value (avoiding Expires=Wed, 21 Oct ...)
    let start = 0;
    let i = 0;
    while (i < line.length) {
      if (line.charAt(i) === ',') {
        let j = i + 1;
        while (j < line.length && line.charAt(j) === ' ') {
          j++;
        }
        // Check if substring starting at j looks like `token=` before next `;` or `,`
        let k = j;
        while (k < line.length) {
          const ch = line.charAt(k);
          if (ch === '=' || ch === ';' || ch === ',' || ch === ' ') {
            break;
          }
          k++;
        }
        if (k > j && k < line.length && line.charAt(k) === '=') {
          const seg = line.substring(start, i).trim();
          if (seg.length > 0) {
            out.push(seg);
          }
          start = j;
          i = j;
          continue;
        }
      }
      i++;
    }
    const tail = line.substring(start).trim();
    if (tail.length > 0) {
      out.push(tail);
    }
  }
  return out;
}

function parseNetscapeCookies(cookiesField: string): string[] {
  const out: string[] = [];
  if (cookiesField.length === 0) {
    return out;
  }
  const lines = cookiesField.split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i].trim();
    if (line.length === 0 || line.startsWith('#')) {
      continue;
    }
    const cols = line.split('\t');
    if (cols.length >= 7) {
      const name = cols[5];
      const value = cols[6];
      const path = cols[2] || '/';
      const domain = cols[0];
      if (name.length > 0) {
        out.push(`${name}=${value}; Domain=${domain}; Path=${path}`);
      }
    } else if (line.indexOf('=') > 0) {
      out.push(line);
    }
  }
  return out;
}

function ensureDir(dirPath: string): void {
  try {
    if (!fs.accessSync(dirPath)) {
      fs.mkdirSync(dirPath, true);
    }
  } catch (_) {
    try {
      fs.mkdirSync(dirPath, true);
    } catch (_e) {
      // ignore if already exists
    }
  }
}

function writeFileAtomic(filePath: string, content: string): void {
  const slashIdx = filePath.lastIndexOf('/');
  if (slashIdx > 0) {
    ensureDir(filePath.substring(0, slashIdx));
  }
  const partPath = `${filePath}.part`;
  const file = fs.openSync(
    partPath,
    fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC
  );
  try {
    const bytes = stringToUtf8Bytes(content);
    fs.writeSync(file.fd, bytes.buffer);
  } finally {
    fs.closeSync(file);
  }
  fs.renameSync(partPath, filePath);
}

function removeRecursive(targetPath: string): void {
  let stat: fs.Stat;
  try {
    stat = fs.lstatSync(targetPath);
  } catch (_) {
    return;
  }
  if (stat.isSymbolicLink()) {
    fs.unlinkSync(targetPath);
    return;
  }
  if (stat.isDirectory()) {
    const entries = fs.listFileSync(targetPath);
    for (let i = 0; i < entries.length; i++) {
      removeRecursive(`${targetPath}/${entries[i]}`);
    }
    fs.rmdirSync(targetPath);
  } else {
    fs.unlinkSync(targetPath);
  }
}

export class PluginVM {
  readonly manifest: PluginManifest;
  readonly pluginDir: string;
  readonly dataDir: string;

  private readonly context: common.UIAbilityContext;
  private readonly callbacks: PluginHostCallbacks;
  private readonly locales: Map<string, Record<string, string>>;

  private settingsMap: Map<string, string> = new Map<string, string>();
  private storageMap: Map<string, string> = new Map<string, string>();
  private pendingCalls: Map<number, PendingCall> = new Map<number, PendingCall>();
  private timers: Map<number, number> = new Map<number, number>();

  private vmId: string = '';
  private generation: number = 0;
  private nextCallId: number = 1;
  private started: boolean = false;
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
  }

  setRemoteBridge(url: string, token: string): void {
    this.remoteBridge = {
      url: RemoteHelperBridge.normalizeBaseUrl(url),
      token: token.trim()
    };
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
    if (value.length === 0) {
      this.settingsMap.delete(key);
    } else {
      this.settingsMap.set(key, value);
    }
    this.persistSettings();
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

  ensureStarted(): void {
    if (this.started) {
      return;
    }
    ensureDir(this.dataDir);
    this.generation++;
    const currentGen = this.generation;
    const currentVmId = `molly_${this.manifest.id}_${currentGen}`;
    this.vmId = currentVmId;

    const created = jsvm.createVM(currentVmId, VM_MEMORY_LIMIT_MB);
    if (!created) {
      throw new MusicError('unknown', `Failed to create JSVM for plugin "${this.manifest.id}"`);
    }

    const registered = jsvm.registerHostBridge(
      currentVmId,
      (op: string, payloadJson: string): string => {
        return this.handleHostSync(currentGen, op, payloadJson);
      }
    );
    if (!registered) {
      jsvm.destroyVM(currentVmId);
      this.vmId = '';
      throw new MusicError('unknown', `Failed to register host bridge for plugin "${this.manifest.id}"`);
    }

    try {
      const meta: PluginRuntimeMeta = {
        id: this.manifest.id,
        platform: 'harmonyos',
        arch: 'arm64',
        dir: this.pluginDir,
        dataDir: this.dataDir
      };
      const bootstrapCode = buildPluginBootstrapScript(meta);
      const bootResRaw = jsvm.evalScript(currentVmId, bootstrapCode, '<molly-bootstrap>');
      const bootRes = JSON.parse(bootResRaw) as EvalScriptResult;
      if (bootRes.ok !== true) {
        throw new Error(`Bootstrap failed: ${bootRes.error ?? bootResRaw}`);
      }

      const mainPath = `${this.pluginDir}/${this.manifest.main}`;
      const rawSource = fs.readTextSync(mainPath);
      const isTs = this.manifest.main.toLowerCase().endsWith('.ts');
      const wrappedSource = wrapPluginModule(rawSource, isTs);
      const modResRaw = jsvm.evalScript(currentVmId, wrappedSource, this.manifest.main);
      const modRes = JSON.parse(modResRaw) as EvalScriptResult;
      if (modRes.ok !== true) {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'Module eval failed for %{public}s: %{public}s',
          this.manifest.id, modRes.error ?? modResRaw);
        throw new Error(`Module syntax/load error: ${modRes.error ?? modResRaw}`);
      }
      jsvm.drainMicrotasks(currentVmId);
      this.started = true;
    } catch (e) {
      this.timers.forEach((handle: number) => {
        clearTimeout(handle);
      });
      this.timers.clear();
      try {
        jsvm.destroyVM(currentVmId);
      } catch (_) {
        // ignore
      }
      this.vmId = '';
      this.started = false;
      const msg = e instanceof Error ? e.message : String(e);
      throw new MusicError('unknown', `Failed to load plugin "${this.manifest.id}": ${msg}`);
    }
  }

  private isProcessAllowed(command: string): boolean {
    const allowed = this.manifest.permissions.process;
    if (allowed.length === 0) {
      return false;
    }
    if (allowed.indexOf('*') >= 0) {
      return true;
    }
    const base = extractBaseCommand(command);
    if (base.length === 0) {
      return false;
    }
    for (let i = 0; i < allowed.length; i++) {
      if (extractBaseCommand(allowed[i]) === base) {
        return true;
      }
    }
    return false;
  }

  private isAllowedVirtualFfmpegUrl(rawUrl: string): boolean {
    const trimmed = rawUrl.trim();
    const lower = trimmed.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return false;
    }
    const host = extractHostname(trimmed);
    if (host.length === 0) {
      return false;
    }
    if (isLoopbackOrLinkLocalHost(host)) {
      return isHostExplicitlyListed(this.manifest.permissions.network, host);
    }
    if (isPrivateOrLoopbackHost(host)) {
      return networkAllowsHost(this.manifest.permissions.network, host);
    }
    return true;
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

    return new Promise<string>((resolve, reject) => {
      const timerId = setTimeout(() => {
        if (this.pendingCalls.has(callId)) {
          this.pendingCalls.delete(callId);
          reject(new MusicError('timeout', `Plugin "${this.manifest.id}" call "${method}" timed out`));
        }
      }, timeoutMs);

      this.pendingCalls.set(callId, { resolve, reject, timerId });

      try {
        const invokeCode =
          `globalThis.__molly_call__(${callId}, ${JSON.stringify(method)}, ${JSON.stringify(paramsJson)});`;
        const evalRaw = jsvm.evalScript(currentVmId, invokeCode, `<call:${method}>`);
        if (typeof evalRaw === 'string' && evalRaw.length > 0) {
          const evalRes = JSON.parse(evalRaw) as EvalScriptResult;
          if (evalRes && evalRes.ok === false) {
            throw new Error(evalRes.error ?? evalRaw);
          }
        }
        if (this.generation === currentGen && this.started) {
          jsvm.drainMicrotasks(currentVmId);
        }
      } catch (e) {
        const entry = this.pendingCalls.get(callId);
        if (entry !== undefined) {
          clearTimeout(entry.timerId);
          this.pendingCalls.delete(callId);
        }
        this.reset();
        const msg = e instanceof Error ? e.message : String(e);
        reject(new MusicError('unknown', `Plugin "${this.manifest.id}" crashed in "${method}": ${msg}`));
      }
    });
  }

  reset(): void {
    this.generation++;
    const oldVmId = this.vmId;
    this.vmId = '';
    this.started = false;

    // Cancel all active timers
    this.timers.forEach((handle: number) => {
      clearTimeout(handle);
    });
    this.timers.clear();

    // Reject all in-flight calls
    const pendingList: PendingCall[] = [];
    this.pendingCalls.forEach((call: PendingCall) => {
      pendingList.push(call);
    });
    this.pendingCalls.clear();
    for (let i = 0; i < pendingList.length; i++) {
      clearTimeout(pendingList[i].timerId);
      pendingList[i].reject(new MusicError('unavailable', `Plugin "${this.manifest.id}" VM was reset`));
    }

    if (oldVmId.length > 0) {
      try {
        jsvm.destroyVM(oldVmId);
      } catch (_) {
        // ignore
      }
    }
  }

  close(): void {
    this.reset();
  }

  private resolveVmAsync(gen: number, callbackId: number, isError: boolean, payloadJson: string): void {
    if (!this.started || this.generation !== gen || this.vmId.length === 0) {
      return;
    }
    try {
      jsvm.resolveAsync(this.vmId, callbackId, isError, payloadJson);
      if (this.started && this.generation === gen) {
        jsvm.drainMicrotasks(this.vmId);
      }
    } catch (e) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'resolveAsync failed for %{public}s: %{public}s',
        this.manifest.id, String(e));
    }
  }

  private handleHostSync(gen: number, op: string, payloadJson: string): string {
    if (this.generation !== gen) {
      return hostErrorJson('VM stale', 'unavailable');
    }
    try {
      if (op === 'call_done') {
        const p = JSON.parse(payloadJson) as CallDonePayload;
        const callId = p.callId ?? 0;
        const entry = this.pendingCalls.get(callId);
        if (entry !== undefined) {
          this.pendingCalls.delete(callId);
          clearTimeout(entry.timerId);
          if (p.ok === true) {
            entry.resolve(p.json ?? 'null');
          } else {
            const errCode = mapErrorCode(p.code ?? '');
            const msg = p.message && p.message.length > 0 ? p.message : 'Plugin call failed';
            entry.reject(new MusicError(errCode, msg));
          }
        }
        return '{}';
      }

      if (op === 'storage_get') {
        const p = JSON.parse(payloadJson) as KeyPayload;
        const key = p.key ?? '';
        if (this.storageMap.has(key)) {
          return storageGetJson(true, this.storageMap.get(key) ?? 'null');
        }
        return storageGetJson(false, '');
      }

      if (op === 'storage_set') {
        const p = JSON.parse(payloadJson) as StorageSetPayload;
        const key = p.key ?? '';
        if (key.length > 0) {
          this.storageMap.set(key, p.valueJson ?? 'null');
          this.persistStorage();
        }
        return '{}';
      }

      if (op === 'storage_remove') {
        const p = JSON.parse(payloadJson) as KeyPayload;
        const key = p.key ?? '';
        if (this.storageMap.delete(key)) {
          this.persistStorage();
        }
        return '{}';
      }

      if (op === 'setting_get') {
        const p = JSON.parse(payloadJson) as KeyPayload;
        return stringValueJson(this.getSetting(p.key ?? ''));
      }

      if (op === 'language') {
        return stringValueJson(this.getLanguage());
      }

      if (op === 'translate') {
        const p = JSON.parse(payloadJson) as TextPayload;
        const text = p.text ?? '';
        const dict = this.getLocaleDict();
        const translated = dict !== undefined && typeof dict[text] === 'string' ? dict[text] : text;
        return stringValueJson(translated);
      }

      if (op === 'remove_data_dir') {
        const p = JSON.parse(payloadJson) as NamePayload;
        const name = (p.name ?? '').trim();
        if (
          name.length === 0 ||
          name.indexOf('..') >= 0 ||
          name.startsWith('/') ||
          name.indexOf('\\') >= 0
        ) {
          return hostErrorJson(`Invalid data dir name: ${name}`);
        }
        removeRecursive(`${this.dataDir}/${name}`);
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
        if (!url.startsWith('http://') && !url.startsWith('https://')) {
          return hostErrorJson('openURL only allows http/https URLs');
        }
        this.openExternalUrl(url);
        return '{}';
      }

      if (op === 'signin_prompt') {
        const p = JSON.parse(payloadJson) as SignInPromptPayload;
        const prompt: SignInPrompt = {};
        if (p.qr && p.qr.length > 0) {
          prompt.qr = p.qr;
        }
        if (p.text && p.text.length > 0) {
          prompt.text = p.text;
        }
        this.callbacks.onSignInPrompt(this.manifest.id, prompt);
        return '{}';
      }

      if (op === 'log') {
        const p = JSON.parse(payloadJson) as LogPayload;
        const level = p.level ?? 'info';
        const message = p.message ?? '';
        hilog.info(LOG_DOMAIN, LOG_TAG, '[%{public}s][%{public}s] %{public}s',
          this.manifest.id, level, message);
        this.callbacks.onLog(this.manifest.id, level, message);
        return '{}';
      }

      if (op === 'async_timer') {
        const p = JSON.parse(payloadJson) as TimerPayload;
        const cbId = p.callbackId ?? 0;
        const rawDelay = typeof p.delayMs === 'number' && Number.isFinite(p.delayMs) ? p.delayMs : 0;
        const delayMs = Math.max(0, Math.min(Math.round(rawDelay), 2147483647));
        const existingHandle = this.timers.get(cbId);
        if (existingHandle !== undefined) {
          clearTimeout(existingHandle);
          this.timers.delete(cbId);
        }
        const handle = setTimeout(() => {
          if (this.generation !== gen) {
            return;
          }
          this.timers.delete(cbId);
          this.resolveVmAsync(gen, cbId, false, '{}');
        }, delayMs);
        this.timers.set(cbId, handle);
        return '{}';
      }

      if (op === 'async_clear_timer') {
        const p = JSON.parse(payloadJson) as ClearTimerPayload;
        const cbId = p.callbackId ?? 0;
        const handle = this.timers.get(cbId);
        if (handle !== undefined) {
          clearTimeout(handle);
          this.timers.delete(cbId);
        }
        return '{}';
      }

      if (op === 'async_fetch') {
        const p = JSON.parse(payloadJson) as FetchPayload;
        const cbId = p.callbackId ?? 0;
        const url = (p.url ?? '').trim();
        if (!url.startsWith('http://') && !url.startsWith('https://')) {
          return hostErrorJson(`Unsupported URL scheme: ${url}`, 'network');
        }
        const host = extractHostname(url);
        if (host.length === 0) {
          return hostErrorJson(`Invalid URL: ${url}`, 'network');
        }
        if (!networkAllowsHost(this.manifest.permissions.network, host)) {
          return hostErrorJson(
            `Plugin "${this.manifest.id}" is not allowed to access host "${host}"`,
            'unavailable'
          );
        }
        this.performFetch(gen, cbId, p);
        return '{}';
      }

      if (op === 'async_wait_redirect') {
        const p = JSON.parse(payloadJson) as WaitRedirectPayload;
        const cbId = p.callbackId ?? 0;
        if (this.manifest.permissions.network.length === 0) {
          return hostErrorJson(
            `Plugin "${this.manifest.id}" requires network permission for waitForRedirect`,
            'unavailable'
          );
        }
        const opts: RedirectOptions = {
          port: p.port ?? 0,
          path: p.path,
          timeout: p.timeout,
          page: p.page
        };
        waitForLocalRedirect(opts).then(
          (query: Record<string, string>) => {
            this.resolveVmAsync(gen, cbId, false, JSON.stringify(query));
          },
          (err: Error) => {
            this.resolveVmAsync(
              gen,
              cbId,
              true,
              asyncErrorJson('timeout', err.message || String(err))
            );
          }
        );
        return '{}';
      }

      if (op === 'async_web_signin') {
        const p = JSON.parse(payloadJson) as WebSignInPayload;
        const cbId = p.callbackId ?? 0;
        const url = (p.url ?? '').trim();
        if (!url.startsWith('http://') && !url.startsWith('https://')) {
          return hostErrorJson('webSignIn only allows http/https URLs', 'unavailable');
        }
        const urlHost = extractHostname(url);
        if (urlHost.length === 0 || !networkAllowsHost(this.manifest.permissions.network, urlHost)) {
          return hostErrorJson(
            `Plugin "${this.manifest.id}" is not allowed to webSignIn for host "${urlHost}"`,
            'unavailable'
          );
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
            return hostErrorJson('Invalid webSignIn redirectPrefix', 'unavailable');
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
            return hostErrorJson(
              `Plugin "${this.manifest.id}" is not allowed to webSignIn for host "${permHost}"`,
              'unavailable'
            );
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
                this.resolveVmAsync(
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
              this.resolveVmAsync(gen, cbId, false, JSON.stringify(reply));
              return;
            }
            if (sanitized.length === 0) {
              this.resolveVmAsync(
                gen,
                cbId,
                true,
                asyncErrorJson('signIn', 'No cookies captured from web sign-in')
              );
              return;
            }
            if (!cookieStringHasAllNames(sanitized, cleanUntil)) {
              this.resolveVmAsync(
                gen,
                cbId,
                true,
                asyncErrorJson('signIn', 'Required sign-in cookies were not found')
              );
              return;
            }
            const reply: CookieReply = { cookie: sanitized };
            this.resolveVmAsync(gen, cbId, false, JSON.stringify(reply));
          },
          (err: Error) => {
            this.resolveVmAsync(
              gen,
              cbId,
              true,
              asyncErrorJson('signIn', err && err.message ? err.message : String(err))
            );
          }
        );
        return '{}';
      }

      if (op === 'spawn_virtual') {
        const p = JSON.parse(payloadJson) as SpawnVirtualPayload;
        const command = (p.command ?? '').trim();
        const args: string[] = Array.isArray(p.args) ? p.args : [];
        if (!this.isProcessAllowed(command)) {
          const deniedReply: SpawnVirtualReply = {
            ok: false,
            code: 'unsupported',
            message: `Plugin "${this.manifest.id}" does not declare process permission for "${command}"`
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
            if (!this.isAllowedVirtualFfmpegUrl(parsed.inputUrl)) {
              const blockedReply: SpawnVirtualReply = {
                ok: false,
                code: 'unavailable',
                message: `Virtual ffmpeg input URL is not permitted for plugin "${this.manifest.id}"`
              };
              return JSON.stringify(blockedReply);
            }
            VirtualStreamBridge.register(parsed.localUrl, parsed.inputUrl, parsed.headers, this.manifest.id);
            const targetHost = extractHostname(parsed.inputUrl) || parsed.inputUrl;
            const logMsg = `Virtual ffmpeg passthrough registered: ${parsed.localUrl} -> ${targetHost}`;
            hilog.info(LOG_DOMAIN, LOG_TAG, '[%{public}s][info] %{public}s', this.manifest.id, logMsg);
            this.callbacks.onLog(this.manifest.id, 'info', logMsg);
            const reply: SpawnVirtualReply = {
              ok: true,
              mode: 'serve',
              localUrl: parsed.localUrl,
              stderr: "Input #0, mov,mp4,m4a,3gp,3g2,mj2, from 'molly-hmos-avplayer-passthrough':\n  Stream #0:0: Audio: aac"
            };
            return JSON.stringify(reply);
          }
          const rawFfmpegInput = VirtualStreamBridge.extractFfmpegInputUrl(args);
          if (rawFfmpegInput.length > 0 && !this.isAllowedVirtualFfmpegUrl(rawFfmpegInput)) {
            const blockedReply: SpawnVirtualReply = {
              ok: false,
              code: 'unavailable',
              message: `Virtual ffmpeg input URL is not permitted for plugin "${this.manifest.id}"`
            };
            return JSON.stringify(blockedReply);
          }
          const fileCopy = VirtualStreamBridge.parseFfmpegFileCopyArgs(
            args,
            this.dataDir,
            this.manifest.id,
            (u: string): boolean => this.isAllowedVirtualFfmpegUrl(u)
          );
          if (fileCopy !== null) {
            const targetHost = extractHostname(fileCopy.inputUrl) || fileCopy.inputUrl;
            const logMsg = `Virtual ffmpeg file-copy passthrough registered: ${fileCopy.targetPath} -> ${targetHost}`;
            hilog.info(LOG_DOMAIN, LOG_TAG, '[%{public}s][info] %{public}s', this.manifest.id, logMsg);
            this.callbacks.onLog(this.manifest.id, 'info', logMsg);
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
          const asyncReply: SpawnVirtualReply = {
            ok: true,
            mode: 'async_exec'
          };
          return JSON.stringify(asyncReply);
        }

        if (baseCmd.startsWith('cover-')) {
          const asyncReply: SpawnVirtualReply = {
            ok: true,
            mode: 'async_exec'
          };
          return JSON.stringify(asyncReply);
        }

        if (this.remoteBridge.url.length > 0) {
          const asyncReply: SpawnVirtualReply = {
            ok: true,
            mode: 'async_exec'
          };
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
        const p = JSON.parse(payloadJson) as AsyncSpawnExecPayload;
        const cbId = p.callbackId ?? 0;
        const cmd = (p.command ?? '').trim();
        if (!this.isProcessAllowed(cmd)) {
          return hostErrorJson(
            `Plugin "${this.manifest.id}" does not declare process permission for "${cmd}"`,
            'unsupported'
          );
        }
        this.runAsyncSpawnExec(gen, cbId, p);
        return '{}';
      }

      if (op === 'spawn_virtual_kill') {
        const p = JSON.parse(payloadJson) as SpawnVirtualKillPayload;
        const localUrl = (p.localUrl ?? '').trim();
        if (localUrl.length > 0) {
          VirtualStreamBridge.unregister(localUrl, this.manifest.id);
        }
        return '{}';
      }

      return hostErrorJson(`Unknown host op: ${op}`);
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      return hostErrorJson(msg);
    }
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

  private runAsyncSpawnExec(gen: number, callbackId: number, payload: AsyncSpawnExecPayload): void {
    const command = (payload.command ?? '').trim();
    const args: string[] = Array.isArray(payload.args) ? payload.args : [];
    const stdin = payload.stdin ?? '';
    const baseCmd = extractBaseCommand(command);

    const finish = (exitCode: number, stdout: string, stderr: string): void => {
      const reply: AsyncSpawnExecReply = { exitCode, stdout, stderr };
      this.resolveVmAsync(gen, callbackId, false, JSON.stringify(reply));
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

  private performFetch(gen: number, callbackId: number, payload: FetchPayload): void {
    this.runFetchWithRedirects(gen, callbackId, payload).catch((err: Error) => {
      if (!this.started || this.generation !== gen) {
        return;
      }
      const msg = err && err.message && err.message.length > 0 ? err.message : String(err);
      this.resolveVmAsync(gen, callbackId, true, asyncErrorJson('network', msg));
    });
  }

  private async runFetchWithRedirects(
    gen: number,
    callbackId: number,
    payload: FetchPayload
  ): Promise<void> {
    let currentUrl = (payload.url ?? '').trim();
    const rawMethod = (payload.method ?? 'GET').trim().toUpperCase();
    let currentMethodStr = rawMethod.length > 0 ? rawMethod : 'GET';
    const redirectMode = (payload.redirect ?? 'follow').toLowerCase();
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
      if (!this.started || this.generation !== gen) {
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
        maxLimit: 20 * 1024 * 1024,
        maxRedirects: 0
      };
      if (!isStandardHttpMethod(currentMethodStr) && currentMethodStr.length <= 128) {
        options.customMethod = currentMethodStr;
      }
      if (hasBody && bodyBytes !== null) {
        options.extraData = bodyBytes.slice().buffer;
      }

      let response: http.HttpResponse;
      try {
        response = await req.request(currentUrl, options);
      } finally {
        try {
          req.destroy();
        } catch (_) {
          // Ignore destroy error
        }
      }

      if (!this.started || this.generation !== gen) {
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
          } else if (hv !== undefined && hv !== null) {
            outHeaders[hk.toLowerCase()] = String(hv);
          }
        }
      }

      if (setCookies.length === 0 && typeof response.cookies === 'string' && response.cookies.length > 0) {
        const parsedCookies = parseNetscapeCookies(response.cookies);
        for (let i = 0; i < parsedCookies.length; i++) {
          setCookies.push(parsedCookies[i]);
        }
      }

      const statusNum = Number(response.responseCode);
      const isRedirectStatus =
        statusNum === 301 ||
        statusNum === 302 ||
        statusNum === 303 ||
        statusNum === 307 ||
        statusNum === 308;

      if (redirectMode === 'error' && statusNum >= 300 && statusNum < 400) {
        this.resolveVmAsync(
          gen,
          callbackId,
          true,
          asyncErrorJson('network', `Redirect blocked (HTTP ${statusNum})`)
        );
        return;
      }

      if (redirectMode === 'follow' && isRedirectStatus) {
        const location = (outHeaders['location'] ?? '').trim();
        if (location.length > 0) {
          if (hop >= MAX_FETCH_REDIRECTS) {
            this.resolveVmAsync(
              gen,
              callbackId,
              true,
              asyncErrorJson('network', 'Too many redirects')
            );
            return;
          }
          const nextUrl = resolveRedirectUrl(currentUrl, location);
          if (nextUrl.length === 0) {
            this.resolveVmAsync(
              gen,
              callbackId,
              true,
              asyncErrorJson('network', `Unsupported redirect target URL: ${location}`)
            );
            return;
          }
          const nextHost = extractHostname(nextUrl);
          if (nextHost.length === 0) {
            this.resolveVmAsync(
              gen,
              callbackId,
              true,
              asyncErrorJson('network', `Invalid redirect target host: ${nextUrl}`)
            );
            return;
          }
          if (!networkAllowsHost(this.manifest.permissions.network, nextHost)) {
            this.resolveVmAsync(
              gen,
              callbackId,
              true,
              asyncErrorJson(
                'unavailable',
                `Plugin "${this.manifest.id}" is not allowed to follow redirect to host "${nextHost}"`
              )
            );
            return;
          }
          if (
            isPrivateOrLoopbackHost(nextHost) &&
            !isHostExplicitlyListed(this.manifest.permissions.network, nextHost)
          ) {
            this.resolveVmAsync(
              gen,
              callbackId,
              true,
              asyncErrorJson(
                'unavailable',
                `Redirect to private/loopback host "${nextHost}" is blocked`
              )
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

      let bodyBase64 = '';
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

      if (rewrittenText !== null) {
        const rewrittenBytes = stringToUtf8Bytes(rewrittenText);
        if (outHeaders['content-length'] !== undefined) {
          outHeaders['content-length'] = String(rewrittenBytes.length);
        }
        bodyBase64 = bytesToBase64(rewrittenBytes);
      } else if (rawBytes !== null) {
        bodyBase64 = bytesToBase64(rawBytes);
      } else if (rawText !== null) {
        bodyBase64 = bytesToBase64(stringToUtf8Bytes(rawText));
      }

      const bridgeResult: FetchBridgeResult = {
        status: Number.isFinite(statusNum) ? statusNum : 0,
        statusText: '',
        url: currentUrl,
        redirected,
        headers: outHeaders,
        setCookies,
        bodyBase64
      };
      this.resolveVmAsync(gen, callbackId, false, JSON.stringify(bridgeResult));
      return;
    }
  }

  private settingsFilePath(): string {
    return `${this.dataDir}/settings.json`;
  }

  private storageFilePath(): string {
    return `${this.dataDir}/storage.json`;
  }

  private loadPersistedFiles(): void {
    // Load settings.json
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

    // Load storage.json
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

  private persistStorage(): void {
    const entries: string[] = [];
    this.storageMap.forEach((valueJson: string, key: string) => {
      entries.push(`${JSON.stringify(key)}: ${valueJson}`);
    });
    const content = `{\n  ${entries.join(',\n  ')}\n}\n`;
    try {
      writeFileAtomic(this.storageFilePath(), entries.length > 0 ? content : '{}\n');
    } catch (e) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to persist storage for %{public}s: %{public}s',
        this.manifest.id, String(e));
    }
  }
}
