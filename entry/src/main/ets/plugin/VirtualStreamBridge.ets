/**
 * Virtual stream & file-copy bridge for HarmonyOS NEXT sandbox.
 * Intercepts MyGo plugin ffmpeg passthrough (`http://127.0.0.1:<port>`) and local
 * file-copy invocations, mapping them back to the real upstream URL + HTTP headers
 * so HarmonyOS AVPlayer can hardware-decode directly without an external ffmpeg binary.
 * Also provides local cover extraction for base64 cover helpers (e.g. webdav4mygo).
 * Strict ArkTS compliant.
 */

import { fileIo as fs } from '@kit.CoreFileKit';
import { base64ToBytes, sha256Hex, stringToUtf8Bytes } from './CryptoUtil';

export interface VirtualStreamTarget {
  url: string;
  headers: Record<string, string>;
}

export interface ParsedFfmpegBridge {
  inputUrl: string;
  localUrl: string;
  headers: Record<string, string>;
}

export interface ParsedFfmpegFileCopy {
  inputUrl: string;
  targetPath: string;
  headers: Record<string, string>;
}

interface RegistryEntry {
  target: VirtualStreamTarget;
  createdAt: number;
  ownerPluginId: string;
}

interface ParsedFfmpegInput {
  inputUrl: string;
  headers: Record<string, string>;
  consumedIndices: Set<number>;
}

const ENTRY_TTL_MS = 10 * 60 * 1000;
const PRUNE_INTERVAL_MS = 60 * 1000;
const MAX_REGISTRY_ENTRIES = 128;
const MAX_COVER_BYTES = 10 * 1024 * 1024;
const MAX_COVER_BASE64_CHARS = 14 * 1024 * 1024;
const LOOPBACK_URL_RE = /^https?:\/\/127\.0\.0\.1:\d+/i;
const HTTP_URL_RE = /^https?:\/\//i;
const VIRTUAL_PLACEHOLDER_TEXT = 'MOLLY_VIRTUAL_STREAM';

const FFMPEG_VALUE_FLAGS: Set<string> = new Set<string>([
  '-i', '-user_agent', '-headers',
  '-f', '-c', '-c:a', '-c:v', '-codec', '-codec:a', '-codec:v',
  '-acodec', '-vcodec', '-b', '-b:a', '-b:v', '-ab', '-ar', '-ac',
  '-map', '-metadata', '-loglevel', '-v', '-ss', '-t', '-to',
  '-bsf', '-bsf:a', '-bsf:v', '-movflags', '-af', '-vf', '-filter:a', '-filter:v',
  '-reconnect', '-reconnect_streamed', '-reconnect_delay_max', '-rw_timeout',
  '-probesize', '-analyzeduration', '-threads', '-preset', '-q:a', '-qscale:a'
]);

function stripFileScheme(rawPath: string): string {
  const trimmed = rawPath.trim();
  if (!trimmed.toLowerCase().startsWith('file://')) {
    return trimmed;
  }
  let rest = trimmed.substring(7);
  if (rest.toLowerCase().startsWith('localhost/')) {
    rest = rest.substring('localhost'.length);
  }
  return rest;
}

function normalizeUrlKey(rawUrl: string): string {
  let s = rawUrl.trim();
  if (s.length === 0) {
    return '';
  }

  const lower = s.toLowerCase();
  if (lower.startsWith('file://')) {
    let path = stripFileScheme(s);
    while (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return path.length > 0 ? `file://${path}` : '';
  }

  const schemeIdx = s.indexOf('://');
  if (schemeIdx > 0) {
    while (s.length > 0 && s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    const scheme = s.substring(0, schemeIdx).toLowerCase();
    const rest = s.substring(schemeIdx + 3);
    const slashIdx = rest.indexOf('/');
    if (slashIdx >= 0) {
      const authority = rest.substring(0, slashIdx).toLowerCase();
      const pathAndQuery = rest.substring(slashIdx);
      return `${scheme}://${authority}${pathAndQuery}`;
    }
    return `${scheme}://${rest.toLowerCase()}`;
  }

  // Local filesystem path (absolute `/...` or relative) — normalize identically to `file://...`
  while (s.length > 1 && s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return `file://${s}`;
}

function extractLoopbackOrigin(normalizedUrl: string): string {
  const schemeIdx = normalizedUrl.indexOf('://');
  if (schemeIdx < 0) {
    return '';
  }
  const rest = normalizedUrl.substring(schemeIdx + 3);
  const slashIdx = rest.indexOf('/');
  const authority = slashIdx >= 0 ? rest.substring(0, slashIdx) : rest;
  return `${normalizedUrl.substring(0, schemeIdx)}://${authority}`;
}

function copyHeadersRecord(src: Record<string, string>): Record<string, string> {
  const copy: Record<string, string> = {};
  const keys = Object.keys(src);
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    const v = src[k];
    if (typeof v === 'string' && v.length > 0) {
      copy[k] = v;
    }
  }
  return copy;
}

function setHeaderCaseInsensitive(
  headers: Record<string, string>,
  lowerToKey: Map<string, string>,
  name: string,
  value: string
): void {
  const key = name.trim();
  const val = value.trim();
  if (key.length === 0 || val.length === 0) {
    return;
  }
  const lower = key.toLowerCase();
  const existing = lowerToKey.get(lower);
  if (existing !== undefined) {
    headers[existing] = val;
  } else {
    lowerToKey.set(lower, key);
    headers[key] = val;
  }
}

function parseFfmpegInputAndHeaders(args: string[]): ParsedFfmpegInput {
  let inputUrl = '';
  let userAgent = '';
  const headers: Record<string, string> = {};
  const lowerToKey: Map<string, string> = new Map<string, string>();
  const consumedIndices: Set<number> = new Set<number>();

  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (arg === '-i' && i + 1 < args.length) {
      inputUrl = args[i + 1].trim();
      consumedIndices.add(i);
      consumedIndices.add(i + 1);
      i++;
      continue;
    }
    if (arg === '-user_agent' && i + 1 < args.length) {
      userAgent = args[i + 1].trim();
      consumedIndices.add(i);
      consumedIndices.add(i + 1);
      i++;
      continue;
    }
    if (arg === '-headers' && i + 1 < args.length) {
      const rawHeaders = args[i + 1];
      const lines = rawHeaders.split(/\r?\n/);
      for (let l = 0; l < lines.length; l++) {
        const line = lines[l].trim();
        if (line.length === 0) {
          continue;
        }
        const colonIdx = line.indexOf(':');
        if (colonIdx > 0) {
          const hKey = line.substring(0, colonIdx);
          const hVal = line.substring(colonIdx + 1);
          setHeaderCaseInsensitive(headers, lowerToKey, hKey, hVal);
        }
      }
      consumedIndices.add(i);
      consumedIndices.add(i + 1);
      i++;
      continue;
    }
  }

  if (userAgent.length > 0 && !lowerToKey.has('user-agent')) {
    setHeaderCaseInsensitive(headers, lowerToKey, 'User-Agent', userAgent);
  }

  return { inputUrl, headers, consumedIndices };
}

function ensureDirectory(dirPath: string): void {
  if (dirPath.length === 0) {
    return;
  }
  try {
    if (!fs.accessSync(dirPath)) {
      fs.mkdirSync(dirPath, true);
    }
  } catch (_) {
    try {
      fs.mkdirSync(dirPath, true);
    } catch (_e) {
      // Ignore directory creation failures when already present or inaccessible
    }
  }
}

function normalizeFsPath(rawPath: string): string {
  const stripped = stripFileScheme(rawPath);
  if (stripped.length === 0 || stripped.indexOf('\0') >= 0 || stripped.indexOf('\\') >= 0) {
    return '';
  }
  if (!stripped.startsWith('/')) {
    return '';
  }
  const segs = stripped.split('/');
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
  return `/${stack.join('/')}`;
}

function isPathStrictlyInsideDir(targetPath: string, rootDir: string): boolean {
  const normTarget = normalizeFsPath(targetPath);
  const normRoot = normalizeFsPath(rootDir);
  if (normTarget.length === 0 || normRoot.length === 0 || normRoot === '/') {
    return false;
  }
  return normTarget.startsWith(`${normRoot}/`);
}

function touchPlaceholderFile(targetPath: string, allowedRootDir: string): void {
  if (allowedRootDir.length === 0 || !isPathStrictlyInsideDir(targetPath, allowedRootDir)) {
    return;
  }
  const fsPath = normalizeFsPath(targetPath);
  if (fsPath.length === 0) {
    return;
  }
  try {
    if (fs.accessSync(fsPath)) {
      return;
    }
  } catch (_) {
    // File does not exist yet — create placeholder below
  }

  try {
    const slashIdx = fsPath.lastIndexOf('/');
    if (slashIdx > 0) {
      ensureDirectory(fsPath.substring(0, slashIdx));
    }
    const file = fs.openSync(
      fsPath,
      fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC
    );
    try {
      const placeholder = stringToUtf8Bytes(VIRTUAL_PLACEHOLDER_TEXT);
      fs.writeSync(file.fd, placeholder.buffer);
    } finally {
      fs.closeSync(file);
    }
  } catch (_) {
    // Non-fatal: bridge registration still succeeds even if path is not writable
  }
}

function sniffImageExtension(bytes: Uint8Array): string {
  // PNG: \x89PNG
  if (
    bytes.length >= 4 &&
    bytes[0] === 0x89 &&
    bytes[1] === 0x50 &&
    bytes[2] === 0x4e &&
    bytes[3] === 0x47
  ) {
    return 'png';
  }
  // WebP: RIFF....WEBP
  if (
    bytes.length >= 12 &&
    bytes[0] === 0x52 &&
    bytes[1] === 0x49 &&
    bytes[2] === 0x46 &&
    bytes[3] === 0x46 &&
    bytes[8] === 0x57 &&
    bytes[9] === 0x45 &&
    bytes[10] === 0x42 &&
    bytes[11] === 0x50
  ) {
    return 'webp';
  }
  return 'jpg';
}

export class VirtualStreamBridge {
  private static registry: Map<string, RegistryEntry> = new Map<string, RegistryEntry>();
  private static lastPruneAt: number = 0;

  private static pruneStale(now: number, force: boolean = false): void {
    if (!force && now - VirtualStreamBridge.lastPruneAt < PRUNE_INTERVAL_MS) {
      return;
    }
    VirtualStreamBridge.lastPruneAt = now;
    const staleKeys: string[] = [];
    VirtualStreamBridge.registry.forEach((entry: RegistryEntry, key: string) => {
      if (now - entry.createdAt > ENTRY_TTL_MS) {
        staleKeys.push(key);
      }
    });
    for (let i = 0; i < staleKeys.length; i++) {
      VirtualStreamBridge.registry.delete(staleKeys[i]);
    }
  }

  private static evictOldestIfNeeded(): void {
    while (VirtualStreamBridge.registry.size >= MAX_REGISTRY_ENTRIES) {
      let oldestKey: string = '';
      let oldestAt: number = Number.MAX_SAFE_INTEGER;
      VirtualStreamBridge.registry.forEach((entry: RegistryEntry, key: string) => {
        if (entry.createdAt < oldestAt) {
          oldestAt = entry.createdAt;
          oldestKey = key;
        }
      });
      if (oldestKey.length === 0) {
        break;
      }
      VirtualStreamBridge.registry.delete(oldestKey);
    }
  }

  static register(
    localUrl: string,
    targetUrl: string,
    headers: Record<string, string>,
    ownerPluginId: string = ''
  ): void {
    const key = normalizeUrlKey(localUrl);
    const cleanTarget = targetUrl.trim();
    if (key.length === 0 || cleanTarget.length === 0) {
      return;
    }
    const now = Date.now();
    VirtualStreamBridge.pruneStale(now, VirtualStreamBridge.registry.size >= MAX_REGISTRY_ENTRIES);
    const existing = VirtualStreamBridge.registry.get(key);
    if (
      existing !== undefined &&
      existing.ownerPluginId.length > 0 &&
      ownerPluginId.length > 0 &&
      existing.ownerPluginId !== ownerPluginId
    ) {
      return;
    }
    if (existing === undefined) {
      VirtualStreamBridge.evictOldestIfNeeded();
    }
    const target: VirtualStreamTarget = {
      url: cleanTarget,
      headers: copyHeadersRecord(headers)
    };
    VirtualStreamBridge.registry.set(key, {
      target,
      createdAt: now,
      ownerPluginId
    });
  }

  static resolve(url: string, ownerPluginId: string = ''): VirtualStreamTarget | null {
    const now = Date.now();
    VirtualStreamBridge.pruneStale(now);

    const key = normalizeUrlKey(url);
    if (key.length === 0) {
      return null;
    }
    let foundKey = key;
    let entry = VirtualStreamBridge.registry.get(key);
    if (entry === undefined && LOOPBACK_URL_RE.test(key)) {
      const originKey = extractLoopbackOrigin(key);
      if (originKey.length > 0 && originKey !== key) {
        foundKey = originKey;
        entry = VirtualStreamBridge.registry.get(originKey);
      }
    }
    if (entry === undefined) {
      return null;
    }
    if (now - entry.createdAt > ENTRY_TTL_MS) {
      VirtualStreamBridge.registry.delete(foundKey);
      return null;
    }
    if (
      ownerPluginId.length > 0 &&
      entry.ownerPluginId.length > 0 &&
      entry.ownerPluginId !== ownerPluginId
    ) {
      return null;
    }
    return {
      url: entry.target.url,
      headers: copyHeadersRecord(entry.target.headers)
    };
  }

  static unregister(localUrl: string, ownerPluginId: string = ''): void {
    const key = normalizeUrlKey(localUrl);
    if (key.length === 0) {
      return;
    }
    const entry = VirtualStreamBridge.registry.get(key);
    if (entry === undefined) {
      return;
    }
    if (
      ownerPluginId.length > 0 &&
      entry.ownerPluginId.length > 0 &&
      entry.ownerPluginId !== ownerPluginId
    ) {
      return;
    }
    VirtualStreamBridge.registry.delete(key);
  }

  static parseFfmpegPassthroughArgs(args: string[]): ParsedFfmpegBridge | null {
    const parsed = parseFfmpegInputAndHeaders(args);
    let localUrl = '';

    for (let i = 0; i < args.length; i++) {
      if (parsed.consumedIndices.has(i)) {
        continue;
      }
      const trimmed = args[i].trim();
      if (LOOPBACK_URL_RE.test(trimmed)) {
        localUrl = trimmed;
      }
    }

    if (parsed.inputUrl.length === 0 || localUrl.length === 0) {
      return null;
    }
    return {
      inputUrl: parsed.inputUrl,
      localUrl,
      headers: parsed.headers
    };
  }

  static extractFfmpegInputUrl(args: string[]): string {
    return parseFfmpegInputAndHeaders(args).inputUrl;
  }

  static parseFfmpegFileCopyArgs(
    args: string[],
    allowedRootDir: string = '',
    ownerPluginId: string = '',
    allowInputUrl?: (url: string) => boolean
  ): ParsedFfmpegFileCopy | null {
    if (args.length === 0) {
      return null;
    }
    const parsed = parseFfmpegInputAndHeaders(args);
    if (!HTTP_URL_RE.test(parsed.inputUrl)) {
      return null;
    }
    if (allowInputUrl !== undefined && !allowInputUrl(parsed.inputUrl)) {
      return null;
    }

    const lastIdx = args.length - 1;
    if (parsed.consumedIndices.has(lastIdx)) {
      return null;
    }
    if (lastIdx > 0 && FFMPEG_VALUE_FLAGS.has(args[lastIdx - 1].trim().toLowerCase())) {
      return null;
    }

    const targetPath = args[lastIdx].trim();
    const targetLower = targetPath.toLowerCase();
    if (
      targetPath.length === 0 ||
      targetPath.startsWith('-') ||
      targetLower.startsWith('http://') ||
      targetLower.startsWith('https://') ||
      targetLower.startsWith('pipe:')
    ) {
      return null;
    }

    VirtualStreamBridge.register(targetPath, parsed.inputUrl, parsed.headers, ownerPluginId);
    if (!targetLower.startsWith('file://')) {
      VirtualStreamBridge.register(`file://${targetPath}`, parsed.inputUrl, parsed.headers, ownerPluginId);
    }
    touchPlaceholderFile(targetPath, allowedRootDir);

    return {
      inputUrl: parsed.inputUrl,
      targetPath,
      headers: parsed.headers
    };
  }

  static saveCoverFromBase64(dataDir: string, base64Text: string): string {
    if (base64Text.length === 0 || base64Text.length > MAX_COVER_BASE64_CHARS + 1024 * 64) {
      return '';
    }
    let cleaned = base64Text.replace(/[\r\n\t ]+/g, '');
    const dataUriIdx = cleaned.indexOf(';base64,');
    if (dataUriIdx > 0 && dataUriIdx < 64 && cleaned.toLowerCase().startsWith('data:')) {
      cleaned = cleaned.substring(dataUriIdx + ';base64,'.length);
    }
    if (cleaned.length === 0 || cleaned.length > MAX_COVER_BASE64_CHARS) {
      return '';
    }

    let bytes: Uint8Array;
    let hash: string;
    try {
      bytes = base64ToBytes(cleaned);
      if (bytes.length === 0 || bytes.length > MAX_COVER_BYTES) {
        return '';
      }
      hash = sha256Hex(cleaned).substring(0, 16);
    } catch (_) {
      return '';
    }

    const ext = sniffImageExtension(bytes);

    let cleanDir = dataDir.trim();
    while (cleanDir.length > 1 && cleanDir.endsWith('/')) {
      cleanDir = cleanDir.substring(0, cleanDir.length - 1);
    }
    if (cleanDir.length === 0) {
      return '';
    }
    const coversDir = `${cleanDir}/covers`;
    ensureDirectory(coversDir);

    const outPath = `${coversDir}/${hash}.${ext}`;
    const tmpPath = `${outPath}.tmp`;
    let file: fs.File | null = null;
    try {
      file = fs.openSync(
        tmpPath,
        fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC
      );
      fs.writeSync(file.fd, bytes.buffer);
      fs.closeSync(file);
      file = null;
      fs.renameSync(tmpPath, outPath);
      return outPath;
    } catch (_) {
      if (file !== null) {
        try {
          fs.closeSync(file);
        } catch (_c) {
          // Ignore close error
        }
      }
      try {
        if (fs.accessSync(tmpPath)) {
          fs.unlinkSync(tmpPath);
        }
      } catch (_e) {
        // Ignore cleanup error
      }
      return '';
    }
  }
}
