/**
 * Pure Worker-safe helpers shared between PluginWorker and PluginVM.
 * Zero UI / UIAbilityContext / AppStore dependencies.
 * Strict ArkTS compliant.
 */

import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { MusicErrorCode } from '../model/MusicModels';
import { stringToUtf8Bytes } from './CryptoUtil';
import { extractHostname, networkAllowsHost } from './RequestHeadersEngine';

export interface EvalScriptResult {
  ok?: boolean;
  value?: string;
  error?: string;
}

export interface KeyPayload {
  key?: string;
}

export interface StorageSetPayload {
  key?: string;
  valueJson?: string;
}

export interface TextPayload {
  text?: string;
}

export interface NamePayload {
  name?: string;
}

export interface AesPayload {
  key?: string;
  text?: string;
}

export interface UrlPayload {
  url?: string;
}

export interface SignInPromptPayload {
  qr?: string;
  text?: string;
}

export interface LogPayload {
  level?: string;
  message?: string;
}

export interface CallDonePayload {
  callId?: number;
  ok?: boolean;
  json?: string;
  code?: string;
  message?: string;
}

export interface TimerPayload {
  callbackId?: number;
  delayMs?: number;
}

export interface ClearTimerPayload {
  callbackId?: number;
}

export interface FetchPayload {
  callbackId?: number;
  url?: string;
  method?: string;
  headers?: Record<string, string>;
  hasBody?: boolean;
  bodyBase64?: string;
  redirect?: string;
}

export interface WaitRedirectPayload {
  callbackId?: number;
  port?: number;
  path?: string;
  timeout?: number;
  page?: string;
}

export interface WebSignInPayload {
  callbackId?: number;
  url?: string;
  cookiesOf?: string;
  until?: string[];
  userAgent?: string;
  redirectPrefix?: string;
}

export interface FetchBridgeResult {
  status: number;
  statusText: string;
  url: string;
  redirected?: boolean;
  headers: Record<string, string>;
  setCookies: string[];
  bodyBase64?: string;
}

export interface HostErrorReply {
  __error: boolean;
  code?: string;
  message: string;
}

export interface AsyncErrorReply {
  code: string;
  message: string;
}

export interface StringValueReply {
  value: string;
}

export interface StorageGetReply {
  found: boolean;
  valueJson: string;
}

export interface CookieReply {
  cookie: string;
  redirectUrl?: string;
  url?: string;
}

export interface SpawnVirtualPayload {
  command?: string;
  args?: string[];
}

export interface SpawnVirtualKillPayload {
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

export interface SpawnVirtualReply {
  ok: boolean;
  mode?: string;
  exitCode?: number;
  stdout?: string;
  stderr?: string;
  localUrl?: string;
  code?: string;
  message?: string;
}

export interface AsyncSpawnExecPayload {
  callbackId?: number;
  command?: string;
  args?: string[];
  stdin?: string;
}

export interface AsyncSpawnExecReply {
  exitCode: number;
  stdout: string;
  stderr: string;
}

export const MAX_FETCH_REDIRECTS = 10;

export function extractBaseCommand(command: string): string {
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

export function argsIncludeVersionOrHelp(args: string[]): boolean {
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '-version' || a === '--version' || a === '-h' || a === '-help' || a === '--help') {
      return true;
    }
  }
  return false;
}

export function argsIncludeYtdlpVersion(args: string[]): boolean {
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '--version' || a === '-version') {
      return true;
    }
  }
  return args.length === 1 && args[0] === '-v';
}

export function filterYouTubePlayerAdaptiveFormats(rawJson: string): string | null {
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

export function cookieStringHasAllNames(cookieStr: string, requiredNames: string[]): boolean {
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

export function hostErrorJson(message: string, code?: string): string {
  const reply: HostErrorReply = code !== undefined
    ? { __error: true, code, message }
    : { __error: true, message };
  return JSON.stringify(reply);
}

export function asyncErrorJson(code: string, message: string): string {
  const reply: AsyncErrorReply = { code, message };
  return JSON.stringify(reply);
}

export function stringValueJson(value: string): string {
  const reply: StringValueReply = { value };
  return JSON.stringify(reply);
}

export function storageGetJson(found: boolean, valueJson: string): string {
  const reply: StorageGetReply = { found, valueJson };
  return JSON.stringify(reply);
}

export function mapErrorCode(code: string): MusicErrorCode {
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

export function isStandardHttpMethod(upperMethod: string): boolean {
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

export function mapHttpMethod(method: string): http.RequestMethod {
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

export function isLoopbackOrLinkLocalHost(host: string): boolean {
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

export function isPrivateOrLoopbackHost(host: string): boolean {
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

export function isHostExplicitlyListed(network: string[], host: string): boolean {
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

export function extractNormalizedOrigin(rawUrl: string): string {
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

export function resolveRedirectUrl(baseUrl: string, location: string): string {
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

export function stripHeadersCaseInsensitive(headers: Record<string, string>, bannedLower: string[]): Record<string, string> {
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

export function copyHeadersMap(src: Record<string, string>): Record<string, string> {
  const out: Record<string, string> = {};
  const keys = Object.keys(src);
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    out[k] = src[k];
  }
  return out;
}

export function splitCombinedSetCookie(raw: string): string[] {
  const out: string[] = [];
  const lines = raw.split(/\r?\n/);
  for (let l = 0; l < lines.length; l++) {
    const line = lines[l].trim();
    if (line.length === 0) {
      continue;
    }
    let start = 0;
    let i = 0;
    while (i < line.length) {
      if (line.charAt(i) === ',') {
        let j = i + 1;
        while (j < line.length && line.charAt(j) === ' ') {
          j++;
        }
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

export function isProcessAllowed(processPerms: string[], command: string): boolean {
  if (processPerms.length === 0) {
    return false;
  }
  if (processPerms.indexOf('*') >= 0) {
    return true;
  }
  const base = extractBaseCommand(command);
  if (base.length === 0) {
    return false;
  }
  for (let i = 0; i < processPerms.length; i++) {
    if (extractBaseCommand(processPerms[i]) === base) {
      return true;
    }
  }
  return false;
}

export function isAllowedVirtualFfmpegUrl(networkPerms: string[], rawUrl: string): boolean {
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
    return isHostExplicitlyListed(networkPerms, host);
  }
  if (isPrivateOrLoopbackHost(host)) {
    return networkAllowsHost(networkPerms, host);
  }
  return true;
}

export function ensureDir(dirPath: string): void {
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

export function writeFileAtomic(filePath: string, content: string): void {
  const slashIdx = filePath.lastIndexOf('/');
  if (slashIdx > 0) {
    ensureDir(filePath.substring(0, slashIdx));
  }
  const partPath = `${filePath}.part`;
  let file: fs.File | null = null;
  try {
    file = fs.openSync(
      partPath,
      fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC
    );
    const bytes = stringToUtf8Bytes(content);
    fs.writeSync(file.fd, bytes.buffer);
    fs.closeSync(file);
    file = null;
    fs.renameSync(partPath, filePath);
  } catch (e) {
    if (file !== null) {
      try {
        fs.closeSync(file);
      } catch (_) {
        // ignore
      }
    }
    try {
      if (fs.accessSync(partPath)) {
        fs.unlinkSync(partPath);
      }
    } catch (_) {
      // ignore
    }
    throw e instanceof Error ? e : new Error(String(e));
  }
}

export function removeRecursive(targetPath: string): void {
  let stat: fs.Stat;
  try {
    stat = fs.lstatSync(targetPath);
  } catch (_) {
    return;
  }
  try {
    if (stat.isSymbolicLink()) {
      fs.unlinkSync(targetPath);
      return;
    }
    if (stat.isDirectory()) {
      const entries = fs.listFileSync(targetPath);
      for (let i = 0; i < entries.length; i++) {
        const entry = entries[i];
        if (entry === '.' || entry === '..' || entry.indexOf('/') >= 0 || entry.indexOf('\\') >= 0) {
          continue;
        }
        removeRecursive(`${targetPath}/${entry}`);
      }
      fs.rmdirSync(targetPath);
    } else {
      fs.unlinkSync(targetPath);
    }
  } catch (_) {
    // ignore cleanup failures
  }
}

export interface CodedErrorLike {
  code?: number | string;
  message?: string;
}

export function formatErrorMessage(err: Object | null | undefined): string {
  if (err === null || err === undefined) {
    return 'Unknown error';
  }
  if (err instanceof Error) {
    return err.message && err.message.length > 0 ? err.message : String(err);
  }
  if (typeof err === 'string') {
    return err;
  }
  if (typeof err === 'object') {
    const coded = err as CodedErrorLike;
    const msg = typeof coded.message === 'string' ? coded.message.trim() : '';
    const codeStr = (typeof coded.code === 'number' || typeof coded.code === 'string')
      ? String(coded.code).trim()
      : '';
    if (msg.length > 0 && codeStr.length > 0) {
      return `${msg} (code ${codeStr})`;
    }
    if (msg.length > 0) {
      return msg;
    }
    if (codeStr.length > 0) {
      return `Error code ${codeStr}`;
    }
    try {
      const json = JSON.stringify(err);
      if (json && json !== '{}') {
        return json;
      }
    } catch (_) {
      // ignore
    }
  }
  return String(err);
}
