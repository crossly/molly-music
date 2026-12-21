import { fileIo as fs } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { AudioQuality, StreamInfo } from '../model/MusicModels';
import { extractHostname } from '../plugin/RequestHeadersEngine';

export interface CachedSong {
  path: string;
  source: string;
  trackId: string;
  quality: AudioQuality;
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
  type: string;
  bitRate: number;
  size: number;
  gain: number;
  peak: number;
  accessedAt: number;
  fileName: string;
}

interface CacheEntryInfo {
  audioPath: string;
  metaPath: string;
  size: number;
  accessedAt: number;
}

const QUALITY_ORDER: AudioQuality[] = ['standard', 'high', 'lossless'];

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
      lower === 'wav' || lower === 'm4a' || lower === 'aac' || lower === 'opus') {
    return lower;
  }
  return 'mp3';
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
  if (q === 'lossless' || stream.type.toLowerCase() === 'flac' || stream.type.toLowerCase() === 'wav') {
    return 'lossless';
  }
  if (q === 'standard') {
    return 'standard';
  }
  return 'high';
}

export class SongCache {
  private readonly dir: string;
  private readonly inflight: Map<string, Promise<string | null>> = new Map<string, Promise<string | null>>();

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

  lookup(source: string, trackId: string, quality: AudioQuality): CachedSong | null {
    this.ensureDir();
    const minRank = qualityRank(quality);
    const hash = hashKey(source, trackId);

    // Prefer highest available quality >= requested quality
    for (let i = QUALITY_ORDER.length - 1; i >= 0; i--) {
      const candidateQ = QUALITY_ORDER[i];
      if (qualityRank(candidateQ) < minRank) {
        continue;
      }
      const metaPath = `${this.dir}/${hash}-${candidateQ}.json`;
      const cached = this.readCachedEntry(metaPath, source, trackId);
      if (cached !== null) {
        this.touchMeta(metaPath, cached);
        return cached;
      }
    }
    return null;
  }

  private readCachedEntry(
    metaPath: string,
    expectedSource?: string,
    expectedTrackId?: string
  ): CachedSong | null {
    try {
      if (!fs.accessSync(metaPath)) {
        return null;
      }
      const text = fs.readTextSync(metaPath);
      const meta = JSON.parse(text) as CacheMetaDisk;
      if (!meta || !meta.fileName) {
        return null;
      }
      if (expectedSource !== undefined && expectedSource.length > 0 && meta.source !== expectedSource) {
        return null;
      }
      if (expectedTrackId !== undefined && expectedTrackId.length > 0 && meta.trackId !== expectedTrackId) {
        return null;
      }
      const audioPath = `${this.dir}/${meta.fileName}`;
      if (!fs.accessSync(audioPath)) {
        return null;
      }
      const st = fs.statSync(audioPath);
      if (st.size <= 0) {
        return null;
      }
      return {
        path: audioPath,
        source: meta.source || '',
        trackId: meta.trackId || '',
        quality: meta.quality || 'high',
        type: meta.type || 'mp3',
        bitRate: meta.bitRate || 0,
        size: st.size,
        gain: meta.gain || 0,
        peak: meta.peak || 0,
        accessedAt: Date.now()
      };
    } catch (_) {
      return null;
    }
  }

  private touchMeta(metaPath: string, cached: CachedSong): void {
    try {
      const slashIdx = cached.path.lastIndexOf('/');
      const fileName = slashIdx >= 0 ? cached.path.substring(slashIdx + 1) : cached.path;
      const disk: CacheMetaDisk = {
        source: cached.source,
        trackId: cached.trackId,
        quality: cached.quality,
        type: cached.type,
        bitRate: cached.bitRate,
        size: cached.size,
        gain: cached.gain,
        peak: cached.peak,
        accessedAt: Date.now(),
        fileName: fileName
      };
      this.writeTextAtomic(metaPath, JSON.stringify(disk));
    } catch (_) {
      // Best-effort LRU touch
    }
  }

  async cacheRemote(
    source: string,
    trackId: string,
    stream: StreamInfo,
    limitMB: number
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

    const task = this.downloadAndStore(source, trackId, stream, quality, hash, limitMB);
    this.inflight.set(inflightKey, task);
    try {
      return await task;
    } finally {
      this.inflight.delete(inflightKey);
    }
  }

  private async downloadAndStore(
    source: string,
    trackId: string,
    stream: StreamInfo,
    quality: AudioQuality,
    hash: string,
    limitMB: number
  ): Promise<string | null> {
    this.ensureDir();
    const client = http.createHttp();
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
        maxLimit: 100 * 1024 * 1024
      });

      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        return null;
      }
      if (!(resp.result instanceof ArrayBuffer)) {
        return null;
      }
      const buf = resp.result as ArrayBuffer;
      if (buf.byteLength <= 0) {
        return null;
      }
      const limitBytes = limitMB * 1024 * 1024;
      if (buf.byteLength > limitBytes) {
        return null;
      }

      const ext = normalizeExt(stream.type);
      const fileName = `${hash}-${quality}.${ext}`;
      const audioPath = `${this.dir}/${fileName}`;
      const tempPath = `${audioPath}.tmp`;
      const metaPath = `${this.dir}/${hash}-${quality}.json`;

      const file = fs.openSync(tempPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, buf);
      } catch (writeErr) {
        try {
          fs.closeSync(file);
        } catch (_) {
          // Ignore close error
        }
        try {
          if (fs.accessSync(tempPath)) {
            fs.unlinkSync(tempPath);
          }
        } catch (_) {
          // Ignore temp cleanup error
        }
        throw writeErr instanceof Error ? writeErr : new Error(String(writeErr));
      }
      fs.closeSync(file);
      fs.renameSync(tempPath, audioPath);

      const disk: CacheMetaDisk = {
        source: source,
        trackId: trackId,
        quality: quality,
        type: ext,
        bitRate: stream.bitRate || 0,
        size: buf.byteLength,
        gain: stream.gain || 0,
        peak: stream.peak || 0,
        accessedAt: Date.now(),
        fileName: fileName
      };
      this.writeTextAtomic(metaPath, JSON.stringify(disk));
      this.prune(limitBytes);
      return audioPath;
    } catch (_) {
      return null;
    } finally {
      client.destroy();
    }
  }

  private writeTextAtomic(path: string, content: string): void {
    const tmp = `${path}.tmp`;
    const file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, content);
    } finally {
      fs.closeSync(file);
    }
    fs.renameSync(tmp, path);
  }

  private collectEntries(): CacheEntryInfo[] {
    this.ensureDir();
    const entries: CacheEntryInfo[] = [];
    let names: string[] = [];
    try {
      names = fs.listFileSync(this.dir);
    } catch (_) {
      return entries;
    }
    for (let i = 0; i < names.length; i++) {
      const name = names[i];
      if (!name.endsWith('.json')) {
        continue;
      }
      const metaPath = `${this.dir}/${name}`;
      try {
        const text = fs.readTextSync(metaPath);
        const meta = JSON.parse(text) as CacheMetaDisk;
        const audioPath = `${this.dir}/${meta.fileName}`;
        if (!fs.accessSync(audioPath)) {
          fs.unlinkSync(metaPath);
          continue;
        }
        const st = fs.statSync(audioPath);
        entries.push({
          audioPath: audioPath,
          metaPath: metaPath,
          size: st.size,
          accessedAt: meta.accessedAt > 0 ? meta.accessedAt : st.mtime * 1000
        });
      } catch (_) {
        // Ignore corrupt entry
      }
    }
    return entries;
  }

  private cleanupOrphanTemps(): void {
    const nowMs = Date.now();
    const maxAgeMs = 5 * 60 * 1000;
    let names: string[] = [];
    try {
      names = fs.listFileSync(this.dir);
    } catch (_) {
      return;
    }
    for (let i = 0; i < names.length; i++) {
      const name = names[i];
      if (!name.endsWith('.tmp')) {
        continue;
      }
      const dotIdx = name.indexOf('.');
      const inflightKey = dotIdx > 0 ? name.substring(0, dotIdx) : '';
      const isInflight = inflightKey.length > 0 && this.inflight.has(inflightKey);
      const fullPath = `${this.dir}/${name}`;
      let shouldUnlink = !isInflight;
      if (!shouldUnlink) {
        try {
          const st = fs.statSync(fullPath);
          if (nowMs - st.mtime * 1000 > maxAgeMs) {
            shouldUnlink = true;
          }
        } catch (_) {
          // Ignore stat error
        }
      }
      if (shouldUnlink) {
        try {
          fs.unlinkSync(fullPath);
        } catch (_) {
          // Ignore unlink error
        }
      }
    }
  }

  private prune(limitBytes: number): void {
    this.cleanupOrphanTemps();
    const entries = this.collectEntries();
    let total = 0;
    for (let i = 0; i < entries.length; i++) {
      total += entries[i].size;
    }
    if (total <= limitBytes) {
      return;
    }
    entries.sort((a: CacheEntryInfo, b: CacheEntryInfo): number => a.accessedAt - b.accessedAt);
    for (let i = 0; i < entries.length && total > limitBytes; i++) {
      try {
        fs.unlinkSync(entries[i].audioPath);
      } catch (_) {
        // Ignore
      }
      try {
        fs.unlinkSync(entries[i].metaPath);
      } catch (_) {
        // Ignore
      }
      total -= entries[i].size;
    }
  }

  getCacheSizeBytes(): number {
    this.ensureDir();
    let total = 0;
    try {
      const names = fs.listFileSync(this.dir);
      for (let i = 0; i < names.length; i++) {
        if (names[i].endsWith('.json') || names[i].endsWith('.tmp')) {
          continue;
        }
        try {
          const st = fs.statSync(`${this.dir}/${names[i]}`);
          total += st.size;
        } catch (_) {
          // Ignore individual stat error
        }
      }
    } catch (_) {
      return 0;
    }
    return total;
  }

  clearAll(): void {
    this.ensureDir();
    try {
      const names = fs.listFileSync(this.dir);
      for (let i = 0; i < names.length; i++) {
        try {
          fs.unlinkSync(`${this.dir}/${names[i]}`);
        } catch (_) {
          // Ignore individual delete error
        }
      }
    } catch (_) {
      // Ignore
    }
  }
}
