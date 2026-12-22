import { fileIo as fs } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { AudioQuality, StreamInfo, isHighTierQualityToken } from '../model/MusicModels';
import { extractHostname } from '../plugin/RequestHeadersEngine';

export interface CachedSong {
  path: string;
  source: string;
  trackId: string;
  quality: AudioQuality;
  rawQuality: string;
  codec: string;
  label: string;
  type: string;
  bitRate: number;
  size: number;
  gain: number;
  peak: number;
  accessedAt: number;
}

interface CacheMetaDisk {
  source: string;
  trackId: string;
  quality: AudioQuality;
  rawQuality?: string;
  codec?: string;
  label?: string;
  type: string;
  bitRate: number;
  size: number;
  gain: number;
  peak: number;
  accessedAt: number;
  fileName: string;
}

interface CacheIndexEntry {
  key: string;
  audioPath: string;
  metaPath: string;
  fileName: string;
  source: string;
  trackId: string;
  quality: AudioQuality;
  rawQuality: string;
  codec: string;
  label: string;
  type: string;
  bitRate: number;
  size: number;
  gain: number;
  peak: number;
  accessedAt: number;
  dirty: boolean;
}

const QUALITY_ORDER: AudioQuality[] = ['standard', 'high', 'lossless'];
const MAX_CACHE_FILE_BYTES: number = 64 * 1024 * 1024;
const META_FLUSH_DELAY_MS: number = 10000;

function qualityRank(q: AudioQuality): number {
  if (q === 'lossless') {
    return 2;
  }
  if (q === 'high') {
    return 1;
  }
  return 0;
}

function normalizeExt(streamType: string): string {
  const lower = streamType.trim().toLowerCase();
  if (lower === 'flac' || lower === 'mp3' || lower === 'ogg' ||
      lower === 'wav' || lower === 'm4a' || lower === 'mp4' ||
      lower === 'aac' || lower === 'opus') {
    return lower;
  }
  return 'mp3';
}

function isSafeFileName(fileName: string): boolean {
  if (!fileName || fileName.length === 0) {
    return false;
  }
  if (fileName.indexOf('..') >= 0 || fileName.indexOf('/') >= 0 ||
      fileName.indexOf('\\') >= 0 || fileName.indexOf('\0') >= 0) {
    return false;
  }
  return true;
}

function hashKey(source: string, trackId: string): string {
  const input = `${source}::${trackId}`;
  let h1 = 0x811c9dc5;
  let h2 = 0x9e3779b9;
  for (let i = 0; i < input.length; i++) {
    const ch = input.charCodeAt(i);
    h1 ^= ch;
    h1 = Math.imul(h1, 0x01000193);
    h2 ^= ch;
    h2 = Math.imul(h2, 0x85ebca6b);
  }
  const p1 = (h1 >>> 0).toString(16).padStart(8, '0');
  const p2 = (h2 >>> 0).toString(16).padStart(8, '0');
  return `${p1}${p2}`;
}

function resolveQualityFromStream(stream: StreamInfo): AudioQuality {
  const q = (stream.quality || '').toLowerCase();
  const t = stream.type.toLowerCase();
  if (isHighTierQualityToken(q) || t === 'flac' || t === 'wav') {
    return 'lossless';
  }
  if (q === 'standard') {
    return 'standard';
  }
  return 'high';
}

export class SongCache {
  private readonly dir: string;
  private readonly index: Map<string, CacheIndexEntry> = new Map<string, CacheIndexEntry>();
  private readonly activePathCounts: Map<string, number> = new Map<string, number>();
  private readonly inflight: Map<string, Promise<string | null>> = new Map<string, Promise<string | null>>();

  private indexBuilt: boolean = false;
  private totalBytes: number = 0;
  private clearEpoch: number = 0;
  private prefetchEpoch: number = 0;
  private metaFlushTimer: number = -1;

  private activeDownloadPromise: Promise<string | null> | null = null;
  private activeDownloadIsPrefetch: boolean = false;
  private activeDownloadClient: http.HttpRequest | null = null;
  private activeDownloadAborted: boolean = false;

  constructor(cacheDir: string) {
    this.dir = `${cacheDir}/songs`;
    this.ensureDir();
  }

  private ensureDir(): void {
    try {
      if (!fs.accessSync(this.dir)) {
        fs.mkdirSync(this.dir, true);
      }
    } catch (_) {
      try {
        fs.mkdirSync(this.dir, true);
      } catch (_e) {
        // Ignore directory creation race
      }
    }
  }

  private ensureIndex(): void {
    if (this.indexBuilt) {
      return;
    }
    this.indexBuilt = true;
    this.index.clear();
    this.totalBytes = 0;
    this.ensureDir();

    let names: string[] = [];
    try {
      names = fs.listFileSync(this.dir);
    } catch (_) {
      return;
    }

    for (let i = 0; i < names.length; i++) {
      const name = names[i];
      const fullPath = `${this.dir}/${name}`;
      if (name.endsWith('.tmp')) {
        try {
          fs.unlinkSync(fullPath);
        } catch (_) {
          // Ignore orphan temp cleanup error
        }
        continue;
      }
      if (!name.endsWith('.json')) {
        continue;
      }
      const key = name.substring(0, name.length - '.json'.length);
      try {
        const text = fs.readTextSync(fullPath);
        const meta = JSON.parse(text) as CacheMetaDisk;
        if (!meta || !isSafeFileName(meta.fileName)) {
          this.safeUnlink(fullPath);
          continue;
        }
        const audioPath = `${this.dir}/${meta.fileName}`;
        if (!fs.accessSync(audioPath)) {
          this.safeUnlink(fullPath);
          continue;
        }
        const st = fs.statSync(audioPath);
        if (st.size <= 0) {
          this.safeUnlink(audioPath);
          this.safeUnlink(fullPath);
          continue;
        }
        const q: AudioQuality =
          meta.quality === 'standard' || meta.quality === 'high' || meta.quality === 'lossless'
            ? meta.quality
            : 'high';
        const entry: CacheIndexEntry = {
          key: key,
          audioPath: audioPath,
          metaPath: fullPath,
          fileName: meta.fileName,
          source: typeof meta.source === 'string' ? meta.source : '',
          trackId: typeof meta.trackId === 'string' ? meta.trackId : '',
          quality: q,
          rawQuality: typeof meta.rawQuality === 'string' ? meta.rawQuality : q,
          codec: typeof meta.codec === 'string' ? meta.codec : '',
          label: typeof meta.label === 'string' ? meta.label : '',
          type: typeof meta.type === 'string' ? meta.type : 'mp3',
          bitRate: typeof meta.bitRate === 'number' && Number.isFinite(meta.bitRate) ? meta.bitRate : 0,
          size: st.size,
          gain: typeof meta.gain === 'number' && Number.isFinite(meta.gain) ? meta.gain : 0,
          peak: typeof meta.peak === 'number' && Number.isFinite(meta.peak) ? meta.peak : 0,
          accessedAt: typeof meta.accessedAt === 'number' && meta.accessedAt > 0
            ? meta.accessedAt
            : st.mtime * 1000,
          dirty: false
        };
        this.index.set(key, entry);
        this.totalBytes += st.size;
      } catch (_) {
        // Corrupt metadata JSON — remove cleanly
        this.safeUnlink(fullPath);
      }
    }
  }

  private safeUnlink(path: string): void {
    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (_) {
      // Ignore unlink error
    }
  }

  pinPath(path: string): void {
    if (!path || path.length === 0) {
      return;
    }
    const prev = this.activePathCounts.get(path) ?? 0;
    this.activePathCounts.set(path, prev + 1);
  }

  unpinPath(path: string): void {
    if (!path || path.length === 0) {
      return;
    }
    const prev = this.activePathCounts.get(path) ?? 0;
    if (prev <= 1) {
      this.activePathCounts.delete(path);
    } else {
      this.activePathCounts.set(path, prev - 1);
    }
  }

  private isPinned(path: string): boolean {
    return (this.activePathCounts.get(path) ?? 0) > 0;
  }

  cancelPrefetch(): void {
    this.prefetchEpoch++;
    if (this.activeDownloadIsPrefetch && this.activeDownloadClient !== null) {
      this.activeDownloadAborted = true;
      const client = this.activeDownloadClient;
      this.activeDownloadClient = null;
      try {
        client.destroy();
      } catch (_) {
        // Ignore abort destroy error
      }
    }
  }

  lookup(source: string, trackId: string, quality: AudioQuality): CachedSong | null {
    this.ensureIndex();
    const minRank = qualityRank(quality);
    const hash = hashKey(source, trackId);

    // Prefer highest available quality >= requested quality
    for (let i = QUALITY_ORDER.length - 1; i >= 0; i--) {
      const candidateQ = QUALITY_ORDER[i];
      if (qualityRank(candidateQ) < minRank) {
        continue;
      }
      const key = `${hash}-${candidateQ}`;
      const entry = this.index.get(key);
      if (entry === undefined) {
        continue;
      }
      if (entry.source !== source || entry.trackId !== trackId) {
        continue;
      }
      if (!isSafeFileName(entry.fileName)) {
        this.removeIndexEntry(key, true);
        continue;
      }
      let exists = false;
      try {
        exists = fs.accessSync(entry.audioPath);
      } catch (_) {
        exists = false;
      }
      if (!exists) {
        this.removeIndexEntry(key, true);
        continue;
      }
      const now = Date.now();
      entry.accessedAt = now;
      entry.dirty = true;
      this.scheduleDirtyMetaFlush();
      return {
        path: entry.audioPath,
        source: entry.source,
        trackId: entry.trackId,
        quality: entry.quality,
        rawQuality: entry.rawQuality,
        codec: entry.codec,
        label: entry.label,
        type: entry.type,
        bitRate: entry.bitRate,
        size: entry.size,
        gain: entry.gain,
        peak: entry.peak,
        accessedAt: now
      };
    }
    return null;
  }

  private removeIndexEntry(key: string, unlinkFiles: boolean): void {
    const entry = this.index.get(key);
    if (entry === undefined) {
      return;
    }
    if (unlinkFiles) {
      this.safeUnlink(entry.audioPath);
      this.safeUnlink(entry.metaPath);
    }
    this.index.delete(key);
    this.totalBytes = Math.max(0, this.totalBytes - entry.size);
  }

  private scheduleDirtyMetaFlush(): void {
    if (this.metaFlushTimer !== -1) {
      return;
    }
    this.metaFlushTimer = setTimeout(() => {
      this.metaFlushTimer = -1;
      this.flushDirtyMeta();
    }, META_FLUSH_DELAY_MS);
  }

  flushDirtyMeta(): void {
    if (this.metaFlushTimer !== -1) {
      clearTimeout(this.metaFlushTimer);
      this.metaFlushTimer = -1;
    }
    this.index.forEach((entry: CacheIndexEntry) => {
      if (!entry.dirty) {
        return;
      }
      entry.dirty = false;
      const disk: CacheMetaDisk = {
        source: entry.source,
        trackId: entry.trackId,
        quality: entry.quality,
        rawQuality: entry.rawQuality,
        codec: entry.codec,
        label: entry.label,
        type: entry.type,
        bitRate: entry.bitRate,
        size: entry.size,
        gain: entry.gain,
        peak: entry.peak,
        accessedAt: entry.accessedAt,
        fileName: entry.fileName
      };
      this.writeTextAtomic(entry.metaPath, JSON.stringify(disk));
    });
  }

  async cacheRemote(
    source: string,
    trackId: string,
    stream: StreamInfo,
    limitMB: number,
    isPrefetch: boolean = false
  ): Promise<string | null> {
    if (limitMB <= 0) {
      return null;
    }
    if (!stream.url || stream.url.startsWith('file://') || stream.url.startsWith('fd://')) {
      return null;
    }
    const streamHost = extractHostname(stream.url);
    if (streamHost.indexOf('googlevideo.com') >= 0) {
      return null;
    }
    const limitBytes = limitMB * 1024 * 1024;
    const maxSingleBytes = Math.min(limitBytes, MAX_CACHE_FILE_BYTES);
    if (stream.size !== undefined && Number.isFinite(stream.size) && stream.size > maxSingleBytes) {
      return null;
    }

    const quality = resolveQualityFromStream(stream);
    const existing = this.lookup(source, trackId, quality);
    if (existing !== null) {
      return existing.path;
    }

    const hash = hashKey(source, trackId);
    const inflightKey = `${hash}-${quality}`;
    const pending = this.inflight.get(inflightKey);
    if (pending !== undefined) {
      return pending;
    }

    // Strict concurrency cap of 1 for downloadAndStore()
    if (this.activeDownloadPromise !== null) {
      if (isPrefetch) {
        return null;
      }
      if (this.activeDownloadIsPrefetch) {
        this.cancelPrefetch();
        try {
          await this.activeDownloadPromise;
        } catch (_) {
          // Ignore cancelled prefetch error
        }
        if (this.activeDownloadPromise !== null) {
          return null;
        }
      } else {
        return null;
      }
    }

    const capturedClearEpoch = this.clearEpoch;
    const capturedPrefetchEpoch = this.prefetchEpoch;
    const task = this.downloadAndStore(
      source,
      trackId,
      stream,
      quality,
      hash,
      inflightKey,
      limitBytes,
      maxSingleBytes,
      isPrefetch,
      capturedClearEpoch,
      capturedPrefetchEpoch
    );
    this.inflight.set(inflightKey, task);
    this.activeDownloadPromise = task;
    this.activeDownloadIsPrefetch = isPrefetch;
    this.activeDownloadAborted = false;
    try {
      return await task;
    } finally {
      this.inflight.delete(inflightKey);
      if (this.activeDownloadPromise === task) {
        this.activeDownloadPromise = null;
        this.activeDownloadIsPrefetch = false;
        this.activeDownloadAborted = false;
      }
    }
  }

  private async downloadAndStore(
    source: string,
    trackId: string,
    stream: StreamInfo,
    quality: AudioQuality,
    hash: string,
    indexKey: string,
    limitBytes: number,
    maxSingleBytes: number,
    isPrefetch: boolean,
    capturedClearEpoch: number,
    capturedPrefetchEpoch: number
  ): Promise<string | null> {
    this.ensureDir();
    this.ensureIndex();
    const client = http.createHttp();
    this.activeDownloadClient = client;
    let tempPath = '';
    try {
      const headers: Record<string, string> = {};
      if (stream.headers) {
        const keys = Object.keys(stream.headers);
        for (let i = 0; i < keys.length; i++) {
          const k = keys[i];
          headers[k] = stream.headers[k];
        }
      }
      const resp = await client.request(stream.url, {
        method: http.RequestMethod.GET,
        header: headers,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 15000,
        readTimeout: 60000,
        maxLimit: maxSingleBytes
      });

      if (this.activeDownloadAborted || capturedClearEpoch !== this.clearEpoch) {
        return null;
      }
      if (isPrefetch && capturedPrefetchEpoch !== this.prefetchEpoch) {
        return null;
      }

      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        return null;
      }
      if (!(resp.result instanceof ArrayBuffer)) {
        return null;
      }
      const buf = resp.result as ArrayBuffer;
      if (buf.byteLength <= 0 || buf.byteLength > maxSingleBytes) {
        return null;
      }

      const ext = normalizeExt(stream.type);
      const fileName = `${hash}-${quality}.${ext}`;
      if (!isSafeFileName(fileName)) {
        return null;
      }
      const audioPath = `${this.dir}/${fileName}`;
      tempPath = `${audioPath}.tmp`;
      const metaPath = `${this.dir}/${hash}-${quality}.json`;

      if (this.isPinned(audioPath)) {
        return audioPath;
      }

      const file = fs.openSync(tempPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, buf);
      } finally {
        try {
          fs.closeSync(file);
        } catch (_) {
          // Ignore close error
        }
      }

      // Guard against clearAll() or stale prefetch happening during write
      if (capturedClearEpoch !== this.clearEpoch || (isPrefetch && capturedPrefetchEpoch !== this.prefetchEpoch)) {
        this.safeUnlink(tempPath);
        tempPath = '';
        return null;
      }

      fs.renameSync(tempPath, audioPath);
      tempPath = '';

      const accessedAt = Date.now();
      const disk: CacheMetaDisk = {
        source: source,
        trackId: trackId,
        quality: quality,
        rawQuality: stream.quality || quality,
        codec: stream.codec || '',
        label: stream.label || '',
        type: ext,
        bitRate: stream.bitRate || 0,
        size: buf.byteLength,
        gain: stream.gain || 0,
        peak: stream.peak || 0,
        accessedAt: accessedAt,
        fileName: fileName
      };
      this.writeTextAtomic(metaPath, JSON.stringify(disk));

      // Update in-memory index & totalBytes
      const prevEntry = this.index.get(indexKey);
      if (prevEntry !== undefined) {
        this.totalBytes = Math.max(0, this.totalBytes - prevEntry.size);
      }
      this.index.set(indexKey, {
        key: indexKey,
        audioPath: audioPath,
        metaPath: metaPath,
        fileName: fileName,
        source: source,
        trackId: trackId,
        quality: quality,
        rawQuality: stream.quality || quality,
        codec: stream.codec || '',
        label: stream.label || '',
        type: ext,
        bitRate: disk.bitRate,
        size: disk.size,
        gain: disk.gain,
        peak: disk.peak,
        accessedAt: accessedAt,
        dirty: false
      });
      this.totalBytes += disk.size;

      this.prune(limitBytes);
      return audioPath;
    } catch (_) {
      if (tempPath.length > 0) {
        this.safeUnlink(tempPath);
      }
      return null;
    } finally {
      if (this.activeDownloadClient === client) {
        this.activeDownloadClient = null;
      }
      try {
        client.destroy();
      } catch (_) {
        // Ignore client destroy error
      }
    }
  }

  private writeTextAtomic(path: string, content: string): void {
    const tmp = `${path}.tmp`;
    let file: fs.File | null = null;
    try {
      file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, content);
      fs.closeSync(file);
      file = null;
      fs.renameSync(tmp, path);
    } catch (_) {
      if (file !== null) {
        try {
          fs.closeSync(file);
        } catch (_e) {
          // Ignore close error
        }
      }
      this.safeUnlink(tmp);
    }
  }

  private prune(limitBytes: number): void {
    this.ensureIndex();
    if (this.totalBytes <= limitBytes) {
      return;
    }
    const entries: CacheIndexEntry[] = [];
    this.index.forEach((entry: CacheIndexEntry) => {
      entries.push(entry);
    });
    entries.sort((a: CacheIndexEntry, b: CacheIndexEntry): number => a.accessedAt - b.accessedAt);
    for (let i = 0; i < entries.length && this.totalBytes > limitBytes; i++) {
      const entry = entries[i];
      if (this.isPinned(entry.audioPath)) {
        continue;
      }
      this.safeUnlink(entry.audioPath);
      this.safeUnlink(entry.metaPath);
      this.index.delete(entry.key);
      this.totalBytes = Math.max(0, this.totalBytes - entry.size);
    }
  }

  getCacheSizeBytes(): number {
    this.ensureIndex();
    return this.totalBytes;
  }

  clearSource(source: string): void {
    if (!source) {
      return;
    }
    this.cancelPrefetch();
    this.ensureIndex();
    const toRemove: string[] = [];
    this.index.forEach((entry: CacheIndexEntry, key: string) => {
      if (entry.source === source && !this.isPinned(entry.audioPath)) {
        toRemove.push(key);
      }
    });
    for (let i = 0; i < toRemove.length; i++) {
      this.removeIndexEntry(toRemove[i], true);
    }
  }

  clearAll(): void {
    this.clearEpoch++;
    this.cancelPrefetch();
    if (this.metaFlushTimer !== -1) {
      clearTimeout(this.metaFlushTimer);
      this.metaFlushTimer = -1;
    }
    this.ensureDir();
    this.ensureIndex();

    const pinnedMetaFiles = new Set<string>();
    const pinnedAudioFiles = new Set<string>();
    const nextIndex = new Map<string, CacheIndexEntry>();
    let nextBytes = 0;

    this.index.forEach((entry: CacheIndexEntry, key: string) => {
      if (this.isPinned(entry.audioPath)) {
        nextIndex.set(key, entry);
        nextBytes += entry.size;
        pinnedAudioFiles.add(entry.audioPath);
        pinnedMetaFiles.add(entry.metaPath);
      }
    });

    try {
      const names = fs.listFileSync(this.dir);
      for (let i = 0; i < names.length; i++) {
        const fullPath = `${this.dir}/${names[i]}`;
        if (this.isPinned(fullPath) || pinnedAudioFiles.has(fullPath) || pinnedMetaFiles.has(fullPath)) {
          continue;
        }
        this.safeUnlink(fullPath);
      }
    } catch (_) {
      // Ignore
    }

    this.index.clear();
    nextIndex.forEach((entry: CacheIndexEntry, key: string) => {
      this.index.set(key, entry);
    });
    this.totalBytes = nextBytes;
  }

  destroy(): void {
    this.cancelPrefetch();
    this.flushDirtyMeta();
  }
}
