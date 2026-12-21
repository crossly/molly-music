import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { I18n } from '../common/I18n';
import {
  Account,
  Album,
  AlbumListPage,
  AlbumPage,
  Artist,
  ArtistPage,
  AudioQuality,
  Browse,
  Comment,
  CommentPage,
  HeaderKind,
  LyricsData,
  MusicError,
  MusicSource,
  Playlist,
  RemoteDevice,
  RemoteState,
  SearchKind,
  SearchResult,
  Section,
  Show,
  ShowPage,
  SourceCapabilities,
  SourceInfo,
  Station,
  StreamInfo,
  Track,
  TrackPage,
  createEmptyCapabilities
} from '../model/MusicModels';

interface LocalTrackRecord {
  id: string;
  name: string;
  artist: string;
  album: string;
  duration: number;
  filePath: string;
  fileName: string;
  fileExt: string;
  fileSize: number;
  lrcPath: string;
  coverPath?: string;
  addedAt: number;
}

interface LocalPlaylistRecord {
  id: string;
  name: string;
  trackIds: string[];
  createdAt: number;
}

interface LocalLibraryDisk {
  tracks: LocalTrackRecord[];
  likes: string[];
  playlists: LocalPlaylistRecord[];
  recent: string[];
}

const AUDIO_EXTS: string[] = ['mp3', 'flac', 'wav', 'm4a', 'aac', 'ogg', 'opus'];
const RECENT_MAX: number = 50;
const MAX_LYRICS_FILE_BYTES: number = 2 * 1024 * 1024;
const METADATA_TIMEOUT_MS: number = 5000;

function isSafeFileBaseName(name: string): boolean {
  if (!name || name.length === 0) {
    return false;
  }
  if (name.indexOf('..') >= 0 || name.indexOf('/') >= 0 || name.indexOf('\\') >= 0 || name.indexOf('\0') >= 0) {
    return false;
  }
  return true;
}

function extractFileNameFromUri(uri: string): string {
  let clean = uri.trim();
  const qIdx = clean.indexOf('?');
  if (qIdx >= 0) {
    clean = clean.substring(0, qIdx);
  }
  const hashIdx = clean.indexOf('#');
  if (hashIdx >= 0) {
    clean = clean.substring(0, hashIdx);
  }
  try {
    clean = decodeURIComponent(clean);
  } catch (_) {
    // Keep raw
  }
  const slash = clean.lastIndexOf('/');
  const backslash = clean.lastIndexOf('\\');
  const sep = slash > backslash ? slash : backslash;
  return sep >= 0 ? clean.substring(sep + 1) : clean;
}

function splitNameAndExt(fileName: string): [string, string] {
  const dot = fileName.lastIndexOf('.');
  if (dot <= 0 || dot === fileName.length - 1) {
    return [fileName, 'mp3'];
  }
  const base = fileName.substring(0, dot);
  const ext = fileName.substring(dot + 1).toLowerCase();
  return [base, ext];
}

function slugId(prefix: string, name: string): string {
  let h = 2166136261;
  const normalized = name.trim().toLowerCase();
  for (let i = 0; i < normalized.length; i++) {
    h ^= normalized.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return `${prefix}-${(h >>> 0).toString(16)}`;
}

export class LocalMusicSource implements MusicSource {
  readonly id: string = 'local';

  private readonly baseDir: string;
  private readonly audioDir: string;
  private readonly coversDir: string;
  private readonly libraryPath: string;

  private tracks: LocalTrackRecord[] = [];
  private likes: string[] = [];
  private playlistsData: LocalPlaylistRecord[] = [];
  private recentIds: string[] = [];

  constructor(filesDir: string) {
    this.baseDir = `${filesDir}/local`;
    this.audioDir = `${this.baseDir}/audio`;
    this.coversDir = `${this.baseDir}/covers`;
    this.libraryPath = `${this.baseDir}/library.json`;
    this.ensureDirs();
    this.loadLibrary();
  }

  private ensureDirs(): void {
    try {
      if (!fs.accessSync(this.baseDir)) {
        fs.mkdirSync(this.baseDir, true);
      }
    } catch (_) {
      try {
        fs.mkdirSync(this.baseDir, true);
      } catch (_e) {
        // Ignore
      }
    }
    try {
      if (!fs.accessSync(this.audioDir)) {
        fs.mkdirSync(this.audioDir, true);
      }
    } catch (_) {
      try {
        fs.mkdirSync(this.audioDir, true);
      } catch (_e) {
        // Ignore
      }
    }
    try {
      if (!fs.accessSync(this.coversDir)) {
        fs.mkdirSync(this.coversDir, true);
      }
    } catch (_) {
      try {
        fs.mkdirSync(this.coversDir, true);
      } catch (_e) {
        // Ignore
      }
    }
  }

  private loadLibrary(): void {
    try {
      if (!fs.accessSync(this.libraryPath)) {
        return;
      }
      const raw = fs.readTextSync(this.libraryPath);
      const parsed = JSON.parse(raw) as LocalLibraryDisk;
      let dirty = false;
      const validIds = new Set<string>();
      if (parsed && Array.isArray(parsed.tracks)) {
        const valid: LocalTrackRecord[] = [];
        for (let i = 0; i < parsed.tracks.length; i++) {
          const item = parsed.tracks[i];
          if (item && typeof item.id === 'string' && item.filePath && this.fileExists(item.filePath)) {
            valid.push(item);
            validIds.add(item.id);
          } else {
            dirty = true;
          }
        }
        this.tracks = valid;
      }
      if (parsed && Array.isArray(parsed.likes)) {
        const validLikes: string[] = [];
        for (let i = 0; i < parsed.likes.length; i++) {
          const lid = parsed.likes[i];
          if (typeof lid === 'string' && validIds.has(lid) && validLikes.indexOf(lid) < 0) {
            validLikes.push(lid);
          } else {
            dirty = true;
          }
        }
        this.likes = validLikes;
      }
      if (parsed && Array.isArray(parsed.playlists)) {
        const validPlaylists: LocalPlaylistRecord[] = [];
        for (let i = 0; i < parsed.playlists.length; i++) {
          const pl = parsed.playlists[i];
          if (!pl || typeof pl.id !== 'string' || typeof pl.name !== 'string') {
            dirty = true;
            continue;
          }
          const cleanIds: string[] = [];
          if (Array.isArray(pl.trackIds)) {
            for (let j = 0; j < pl.trackIds.length; j++) {
              const tid = pl.trackIds[j];
              if (typeof tid === 'string' && validIds.has(tid) && cleanIds.indexOf(tid) < 0) {
                cleanIds.push(tid);
              } else {
                dirty = true;
              }
            }
          }
          validPlaylists.push({
            id: pl.id,
            name: pl.name,
            trackIds: cleanIds,
            createdAt: typeof pl.createdAt === 'number' ? pl.createdAt : 0
          });
        }
        this.playlistsData = validPlaylists;
      }
      if (parsed && Array.isArray(parsed.recent)) {
        const validRecent: string[] = [];
        for (let i = 0; i < parsed.recent.length && validRecent.length < RECENT_MAX; i++) {
          const rid = parsed.recent[i];
          if (typeof rid === 'string' && validIds.has(rid) && validRecent.indexOf(rid) < 0) {
            validRecent.push(rid);
          } else {
            dirty = true;
          }
        }
        this.recentIds = validRecent;
      }
      if (dirty) {
        this.saveLibrary();
      }
    } catch (_) {
      // Start with empty library on parse error
    }
  }

  private pruneTrackById(trackId: string): void {
    const nextTracks: LocalTrackRecord[] = [];
    for (let i = 0; i < this.tracks.length; i++) {
      if (this.tracks[i].id !== trackId) {
        nextTracks.push(this.tracks[i]);
      }
    }
    this.tracks = nextTracks;
    const likeIdx = this.likes.indexOf(trackId);
    if (likeIdx >= 0) {
      this.likes.splice(likeIdx, 1);
    }
    const recIdx = this.recentIds.indexOf(trackId);
    if (recIdx >= 0) {
      this.recentIds.splice(recIdx, 1);
    }
    for (let i = 0; i < this.playlistsData.length; i++) {
      const ids = this.playlistsData[i].trackIds;
      const pIdx = ids.indexOf(trackId);
      if (pIdx >= 0) {
        ids.splice(pIdx, 1);
      }
    }
    this.saveLibrary();
  }

  private saveLibrary(): void {
    this.ensureDirs();
    try {
      const disk: LocalLibraryDisk = {
        tracks: this.tracks,
        likes: this.likes,
        playlists: this.playlistsData,
        recent: this.recentIds
      };
      const tmp = `${this.libraryPath}.tmp`;
      const file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, JSON.stringify(disk));
      } finally {
        fs.closeSync(file);
      }
      fs.renameSync(tmp, this.libraryPath);
    } catch (_) {
      // Ignore write error
    }
  }

  private fileExists(path: string): boolean {
    try {
      return fs.accessSync(path);
    } catch (_) {
      return false;
    }
  }

  async importAudioFiles(context: common.UIAbilityContext): Promise<number> {
    this.ensureDirs();
    const uris = await this.pickAudioUris(context);
    if (uris.length === 0) {
      return 0;
    }

    let imported = 0;
    for (let i = 0; i < uris.length; i++) {
      const ok = await this.importSingleUri(uris[i]);
      if (ok) {
        imported++;
      }
    }
    if (imported > 0) {
      this.saveLibrary();
    }
    return imported;
  }

  private async pickAudioUris(context: common.UIAbilityContext): Promise<string[]> {
    try {
      const audioPicker = new picker.AudioViewPicker(context);
      const opts = new picker.AudioSelectOptions();
      opts.maxSelectNumber = 50;
      const selected = await audioPicker.select(opts);
      if (selected && selected.length > 0) {
        return selected;
      }
      return [];
    } catch (_) {
      // Fallback to DocumentViewPicker if AudioViewPicker is unavailable
      try {
        const docPicker = new picker.DocumentViewPicker(context);
        const docOpts = new picker.DocumentSelectOptions();
        docOpts.maxSelectNumber = 50;
        docOpts.fileSuffixFilters = ['.mp3', '.flac', '.wav', '.m4a', '.aac', '.ogg', '.opus'];
        const selected = await docPicker.select(docOpts);
        return selected || [];
      } catch (_e) {
        return [];
      }
    }
  }

  private async importSingleUri(uri: string): Promise<boolean> {
    let srcFile: fs.File | null = null;
    let destPath = '';
    let destCreated = false;
    try {
      const fileName = extractFileNameFromUri(uri);
      const pair = splitNameAndExt(fileName);
      const baseName = pair[0];
      const ext = AUDIO_EXTS.indexOf(pair[1]) >= 0 ? pair[1] : 'mp3';

      srcFile = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      const srcStat = fs.statSync(srcFile.fd);
      if (srcStat.size <= 0) {
        return false;
      }

      // Skip if identical fileName + size already imported
      for (let i = 0; i < this.tracks.length; i++) {
        if (this.tracks[i].fileName === fileName && this.tracks[i].fileSize === srcStat.size) {
          return false;
        }
      }

      const id = `loc-${Date.now().toString(36)}-${Math.floor(Math.random() * 100000).toString(36)}`;
      destPath = `${this.audioDir}/${id}.${ext}`;
      destCreated = true;
      const dstFile = fs.openSync(destPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        await fs.copyFile(srcFile.fd, dstFile.fd);
      } finally {
        fs.closeSync(dstFile);
      }

      const meta = await this.extractMetadata(destPath, baseName);
      const lrcCandidate = isSafeFileBaseName(baseName) ? `${this.audioDir}/${baseName}.lrc` : '';
      const lrcPath = lrcCandidate.length > 0 && this.fileExists(lrcCandidate) ? lrcCandidate : '';

      const record: LocalTrackRecord = {
        id: id,
        name: meta.title,
        artist: meta.artist,
        album: meta.album,
        duration: meta.duration,
        filePath: destPath,
        fileName: fileName,
        fileExt: ext,
        fileSize: srcStat.size,
        lrcPath: lrcPath,
        addedAt: Date.now()
      };
      this.tracks.unshift(record);
      return true;
    } catch (_) {
      if (destCreated && destPath.length > 0) {
        try {
          if (fs.accessSync(destPath)) {
            fs.unlinkSync(destPath);
          }
        } catch (_e) {
          // Ignore partial file cleanup error
        }
      }
      return false;
    } finally {
      if (srcFile !== null) {
        try {
          fs.closeSync(srcFile);
        } catch (_) {
          // Ignore
        }
      }
    }
  }

  private async extractMetadata(
    filePath: string,
    fallbackTitle: string
  ): Promise<ExtractedMeta> {
    let title = fallbackTitle;
    let artist = '';
    let album = I18n.t('nav.local');
    let duration = 0;
    let file: fs.File | null = null;
    let extractor: media.AVMetadataExtractor | null = null;
    let timerId: number = -1;
    let timedOut: boolean = false;
    try {
      file = fs.openSync(filePath, fs.OpenMode.READ_ONLY);
      const st = fs.statSync(file.fd);
      extractor = await media.createAVMetadataExtractor();
      extractor.fdSrc = {
        fd: file.fd,
        offset: 0,
        length: st.size
      };
      const timeoutPromise = new Promise<media.AVMetadata | null>((resolve) => {
        timerId = setTimeout(() => {
          timerId = -1;
          timedOut = true;
          resolve(null);
        }, METADATA_TIMEOUT_MS);
      });
      const meta = await Promise.race<media.AVMetadata | null>([
        extractor.fetchMetadata(),
        timeoutPromise
      ]);
      if (meta) {
        if (meta.title && meta.title.trim().length > 0) {
          title = meta.title.trim();
        }
        const a = meta.artist || meta.albumArtist || meta.author || '';
        if (a.trim().length > 0) {
          artist = a.trim();
        }
        if (meta.album && meta.album.trim().length > 0) {
          album = meta.album.trim();
        }
        if (meta.duration) {
          const parsedDur = Number.parseInt(meta.duration, 10);
          if (Number.isFinite(parsedDur) && parsedDur > 0) {
            duration = parsedDur;
          }
        }
      }
    } catch (_) {
      // Fallback to filename metadata
    } finally {
      if (timerId !== -1) {
        clearTimeout(timerId);
        timerId = -1;
      }
      if (extractor !== null) {
        if (timedOut) {
          extractor.release().catch(() => {
            // Avoid hanging on a wedged native extractor
          });
        } else {
          try {
            await extractor.release();
          } catch (_) {
            // Ignore
          }
        }
      }
      if (file !== null) {
        try {
          fs.closeSync(file);
        } catch (_) {
          // Ignore
        }
      }
    }
    return {
      title: title,
      artist: artist.length > 0 ? artist : 'Local Artist',
      album: album,
      duration: duration
    };
  }

  private sumDirBytes(dirPath: string): number {
    let total = 0;
    try {
      if (!fs.accessSync(dirPath)) {
        return 0;
      }
      const names = fs.listFileSync(dirPath);
      for (let i = 0; i < names.length; i++) {
        const fullPath = `${dirPath}/${names[i]}`;
        try {
          const st = fs.statSync(fullPath);
          if (!st.isDirectory()) {
            total += st.size;
          }
        } catch (_) {
          // Ignore individual stat error
        }
      }
    } catch (_) {
      return 0;
    }
    return total;
  }

  private clearDirFiles(dirPath: string): void {
    try {
      if (!fs.accessSync(dirPath)) {
        return;
      }
      const names = fs.listFileSync(dirPath);
      for (let i = 0; i < names.length; i++) {
        const fullPath = `${dirPath}/${names[i]}`;
        try {
          const st = fs.statSync(fullPath);
          if (!st.isDirectory()) {
            fs.unlinkSync(fullPath);
          }
        } catch (_) {
          // Ignore individual delete error
        }
      }
    } catch (_) {
      // Ignore directory error
    }
  }

  getStorageSizeBytes(): number {
    return this.sumDirBytes(this.audioDir) + this.sumDirBytes(this.coversDir);
  }

  async removeTrack(trackId: string): Promise<boolean> {
    const rec = this.findRecord(trackId);
    if (rec === null) {
      return false;
    }
    if (rec.filePath && rec.filePath.length > 0) {
      try {
        if (fs.accessSync(rec.filePath)) {
          fs.unlinkSync(rec.filePath);
        }
      } catch (_) {
        // Ignore file delete error
      }
    }
    const coverPath = rec.coverPath ? rec.coverPath : '';
    if (coverPath.length > 0) {
      let coverStillUsed = false;
      for (let i = 0; i < this.tracks.length; i++) {
        const other = this.tracks[i];
        if (other.id !== trackId && other.coverPath === coverPath) {
          coverStillUsed = true;
          break;
        }
      }
      if (!coverStillUsed) {
        try {
          if (fs.accessSync(coverPath)) {
            fs.unlinkSync(coverPath);
          }
        } catch (_) {
          // Ignore cover delete error
        }
      }
    }
    this.pruneTrackById(trackId);
    return true;
  }

  async clearAllTracks(): Promise<void> {
    this.clearDirFiles(this.audioDir);
    this.clearDirFiles(this.coversDir);
    this.tracks = [];
    this.likes = [];
    this.recentIds = [];
    for (let i = 0; i < this.playlistsData.length; i++) {
      this.playlistsData[i].trackIds = [];
    }
    this.saveLibrary();
  }

  private albumSlugId(artistName: string, albumTitle: string): string {
    return slugId('album', `${artistName.trim()}::${albumTitle.trim()}`);
  }

  private toTrack(rec: LocalTrackRecord): Track {
    const artistObj: Artist = {
      id: slugId('artist', rec.artist),
      name: rec.artist
    };
    const coverUrl = rec.coverPath && rec.coverPath.length > 0 && this.fileExists(rec.coverPath)
      ? `file://${rec.coverPath}`
      : undefined;
    const albumObj: Album = {
      id: this.albumSlugId(rec.artist, rec.album),
      name: rec.album,
      imageUrl: coverUrl,
      artists: [artistObj]
    };
    return {
      id: rec.id,
      source: this.id,
      name: rec.name,
      artists: [artistObj],
      album: albumObj,
      duration: rec.duration,
      url: `file://${rec.filePath}`
    };
  }

  private findRecord(id: string): LocalTrackRecord | null {
    for (let i = 0; i < this.tracks.length; i++) {
      if (this.tracks[i].id === id) {
        return this.tracks[i];
      }
    }
    return null;
  }

  private buildAlbums(): Album[] {
    const map = new Map<string, Album>();
    for (let i = 0; i < this.tracks.length; i++) {
      const rec = this.tracks[i];
      const albumId = this.albumSlugId(rec.artist, rec.album);
      if (!map.has(albumId)) {
        const coverUrl = rec.coverPath && rec.coverPath.length > 0 && this.fileExists(rec.coverPath)
          ? `file://${rec.coverPath}`
          : undefined;
        map.set(albumId, {
          id: albumId,
          name: rec.album,
          imageUrl: coverUrl,
          artists: [{ id: slugId('artist', rec.artist), name: rec.artist }]
        });
      }
    }
    const list: Album[] = [];
    map.forEach((v: Album) => {
      list.push(v);
    });
    return list;
  }

  private buildArtists(): Artist[] {
    const map = new Map<string, Artist>();
    for (let i = 0; i < this.tracks.length; i++) {
      const rec = this.tracks[i];
      const artistId = slugId('artist', rec.artist);
      if (!map.has(artistId)) {
        map.set(artistId, {
          id: artistId,
          name: rec.artist
        });
      }
    }
    const list: Artist[] = [];
    map.forEach((v: Artist) => {
      list.push(v);
    });
    return list;
  }

  info(): SourceInfo {
    return {
      id: this.id,
      name: I18n.t('nav.local'),
      version: '1.0.0',
      iconPath: '',
      playback: 'stream',
      settings: [],
      navigation: [
        { builtin: 'home' },
        { builtin: 'liked' }
      ],
      permissions: { network: [], process: [] },
      enabled: true,
      isLocal: true,
      repo: '',
      installedVersion: '1.0.0',
      updateVersion: ''
    };
  }

  capabilities(): SourceCapabilities {
    const caps = createEmptyCapabilities();
    caps.home = true;
    caps.search = true;
    caps.liked = true;
    caps.isLiked = true;
    caps.like = true;
    caps.playlists = true;
    caps.playlist = true;
    caps.createPlaylist = true;
    caps.renamePlaylist = true;
    caps.deletePlaylist = true;
    caps.addToPlaylist = true;
    caps.removeFromPlaylist = true;
    caps.movePlaylistTrack = true;
    caps.album = true;
    caps.artist = true;
    caps.recent = true;
    caps.lyrics = true;
    caps.stream = true;
    return caps;
  }

  can(method: string): boolean {
    const caps = this.capabilities();
    if (method === 'home') return caps.home;
    if (method === 'search') return caps.search;
    if (method === 'liked') return caps.liked;
    if (method === 'isLiked') return caps.isLiked;
    if (method === 'like') return caps.like;
    if (method === 'playlists') return caps.playlists;
    if (method === 'playlist') return caps.playlist;
    if (method === 'createPlaylist') return caps.createPlaylist;
    if (method === 'renamePlaylist') return caps.renamePlaylist;
    if (method === 'deletePlaylist') return caps.deletePlaylist;
    if (method === 'addToPlaylist') return caps.addToPlaylist;
    if (method === 'removeFromPlaylist') return caps.removeFromPlaylist;
    if (method === 'movePlaylistTrack') return caps.movePlaylistTrack;
    if (method === 'album') return caps.album;
    if (method === 'artist') return caps.artist;
    if (method === 'recent' || method === 'played') return caps.recent;
    if (method === 'lyrics') return caps.lyrics;
    if (method === 'stream') return caps.stream;
    return false;
  }

  headersFor(_url: string, _kind: HeaderKind): Record<string, string> | null {
    return null;
  }

  getSetting(_key: string): string {
    return '';
  }

  async setSetting(_key: string, _value: string): Promise<void> {
    // Local source has no settings
  }

  async signIn(): Promise<Account> {
    throw new MusicError('unsupported', 'Local source does not require sign-in');
  }

  async signOut(): Promise<void> {
    // No-op
  }

  async account(): Promise<Account | null> {
    return null;
  }

  async home(): Promise<Browse> {
    const sections: Section[] = [];
    const recentTracks = await this.recent();
    if (recentTracks.length > 0) {
      sections.push({
        title: I18n.t('home.recent'),
        tracks: recentTracks.slice(0, 12)
      });
    }
    const allTracks: Track[] = [];
    for (let i = 0; i < this.tracks.length; i++) {
      allTracks.push(this.toTrack(this.tracks[i]));
    }
    sections.push({
      title: I18n.t('nav.local'),
      tracks: allTracks,
      empty: I18n.t('home.emptyDesc')
    });
    const albums = this.buildAlbums();
    if (albums.length > 0) {
      sections.push({
        title: I18n.t('search.albums'),
        albums: albums
      });
    }
    const pls = await this.playlists();
    if (pls.length > 0) {
      sections.push({
        title: I18n.t('home.playlists'),
        playlists: pls
      });
    }
    return {
      title: I18n.t('nav.local'),
      sections: sections
    };
  }

  async browse(_page: string): Promise<Browse> {
    return this.home();
  }

  async search(query: string, kind: SearchKind, offset: number): Promise<SearchResult> {
    const q = query.trim().toLowerCase();
    const res: SearchResult = {
      tracks: [],
      albums: [],
      artists: [],
      playlists: [],
      shows: [],
      more: false
    };
    if (q.length === 0 || offset > 0) {
      return res;
    }
    if (kind === 'tracks') {
      for (let i = 0; i < this.tracks.length; i++) {
        const rec = this.tracks[i];
        if (rec.name.toLowerCase().includes(q) ||
            rec.artist.toLowerCase().includes(q) ||
            rec.album.toLowerCase().includes(q)) {
          res.tracks.push(this.toTrack(rec));
        }
      }
    } else if (kind === 'albums') {
      const albums = this.buildAlbums();
      for (let i = 0; i < albums.length; i++) {
        const alb = albums[i];
        let matched = alb.name.toLowerCase().includes(q);
        if (!matched && alb.artists) {
          for (let j = 0; j < alb.artists.length; j++) {
            if (alb.artists[j].name.toLowerCase().includes(q)) {
              matched = true;
              break;
            }
          }
        }
        if (matched) {
          res.albums.push(alb);
        }
      }
    } else if (kind === 'artists') {
      const artists = this.buildArtists();
      for (let i = 0; i < artists.length; i++) {
        if (artists[i].name.toLowerCase().includes(q)) {
          res.artists.push(artists[i]);
        }
      }
    } else if (kind === 'playlists') {
      const pls = await this.playlists();
      for (let i = 0; i < pls.length; i++) {
        if (pls[i].name.toLowerCase().includes(q)) {
          res.playlists.push(pls[i]);
        }
      }
    }
    return res;
  }

  async suggest(query: string): Promise<string[]> {
    const q = query.trim().toLowerCase();
    if (q.length === 0) {
      return [];
    }
    const out: string[] = [];
    const seen = new Set<string>();
    for (let i = 0; i < this.tracks.length && out.length < 8; i++) {
      const name = this.tracks[i].name;
      const key = name.toLowerCase();
      if (key.includes(q) && !seen.has(key)) {
        seen.add(key);
        out.push(name);
      }
    }
    for (let i = 0; i < this.tracks.length && out.length < 8; i++) {
      const artist = this.tracks[i].artist;
      const key = artist.toLowerCase();
      if (key.includes(q) && !seen.has(key)) {
        seen.add(key);
        out.push(artist);
      }
    }
    return out;
  }

  async recent(): Promise<Track[]> {
    const out: Track[] = [];
    for (let i = 0; i < this.recentIds.length; i++) {
      const rec = this.findRecord(this.recentIds[i]);
      if (rec !== null) {
        out.push(this.toTrack(rec));
      }
    }
    return out;
  }

  async played(trackId: string): Promise<void> {
    if (this.findRecord(trackId) === null) {
      return;
    }
    const next: string[] = [trackId];
    for (let i = 0; i < this.recentIds.length && next.length < RECENT_MAX; i++) {
      if (this.recentIds[i] !== trackId) {
        next.push(this.recentIds[i]);
      }
    }
    this.recentIds = next;
    this.saveLibrary();
  }

  async liked(offset: number): Promise<TrackPage> {
    if (offset > 0) {
      return { tracks: [], more: false };
    }
    const out: Track[] = [];
    for (let i = 0; i < this.likes.length; i++) {
      const rec = this.findRecord(this.likes[i]);
      if (rec !== null) {
        out.push(this.toTrack(rec));
      }
    }
    return { tracks: out, more: false };
  }

  async isLiked(ids: string[]): Promise<Record<string, boolean>> {
    const set = new Set<string>(this.likes);
    const out: Record<string, boolean> = {};
    for (let i = 0; i < ids.length; i++) {
      out[ids[i]] = set.has(ids[i]);
    }
    return out;
  }

  async like(id: string, on: boolean): Promise<void> {
    const idx = this.likes.indexOf(id);
    if (on && idx < 0) {
      this.likes.unshift(id);
      this.saveLibrary();
    } else if (!on && idx >= 0) {
      this.likes.splice(idx, 1);
      this.saveLibrary();
    }
  }

  async likeEpisode(id: string, on: boolean): Promise<void> {
    await this.like(id, on);
  }

  async album(id: string): Promise<AlbumPage> {
    const tracks: Track[] = [];
    let albumObj: Album | null = null;
    for (let i = 0; i < this.tracks.length; i++) {
      const rec = this.tracks[i];
      if (this.albumSlugId(rec.artist, rec.album) === id) {
        const t = this.toTrack(rec);
        tracks.push(t);
        if (albumObj === null) {
          albumObj = t.album;
        }
      }
    }
    if (albumObj === null) {
      albumObj = { id: id, name: I18n.t('nav.local') };
    }
    return { album: albumObj, tracks: tracks };
  }

  async artist(id: string): Promise<ArtistPage> {
    const tracks: Track[] = [];
    const albumMap = new Map<string, Album>();
    let artistObj: Artist | null = null;
    for (let i = 0; i < this.tracks.length; i++) {
      const rec = this.tracks[i];
      if (slugId('artist', rec.artist) === id) {
        const t = this.toTrack(rec);
        tracks.push(t);
        if (artistObj === null && t.artists.length > 0) {
          artistObj = t.artists[0];
        }
        if (!albumMap.has(t.album.id)) {
          albumMap.set(t.album.id, t.album);
        }
      }
    }
    const albums: Album[] = [];
    albumMap.forEach((a: Album) => {
      albums.push(a);
    });
    if (artistObj === null) {
      artistObj = { id: id, name: 'Local Artist' };
    }
    return { artist: artistObj, tracks: tracks, albums: albums };
  }

  async saveAlbum(_id: string, _on: boolean): Promise<void> {
    throw new MusicError('unsupported', 'Not supported by local source');
  }

  async savedAlbums(_offset: number): Promise<AlbumListPage> {
    return { albums: this.buildAlbums(), more: false };
  }

  async followArtist(_id: string, _on: boolean): Promise<void> {
    throw new MusicError('unsupported', 'Not supported by local source');
  }

  async playlists(): Promise<Playlist[]> {
    const out: Playlist[] = [];
    for (let i = 0; i < this.playlistsData.length; i++) {
      const p = this.playlistsData[i];
      out.push({
        id: p.id,
        name: p.name,
        trackCount: p.trackIds.length,
        mine: true,
        saved: false
      });
    }
    return out;
  }

  async playlist(id: string): Promise<Playlist> {
    for (let i = 0; i < this.playlistsData.length; i++) {
      const p = this.playlistsData[i];
      if (p.id === id) {
        const tracks: Track[] = [];
        for (let j = 0; j < p.trackIds.length; j++) {
          const rec = this.findRecord(p.trackIds[j]);
          if (rec !== null) {
            tracks.push(this.toTrack(rec));
          }
        }
        return {
          id: p.id,
          name: p.name,
          trackCount: tracks.length,
          mine: true,
          tracks: tracks
        };
      }
    }
    throw new MusicError('unavailable', 'Playlist not found');
  }

  async createPlaylist(name: string): Promise<Playlist> {
    const trimmed = name.trim();
    const record: LocalPlaylistRecord = {
      id: `pl-${Date.now().toString(36)}-${Math.floor(Math.random() * 10000).toString(36)}`,
      name: trimmed.length > 0 ? trimmed : I18n.t('playlist.new'),
      trackIds: [],
      createdAt: Date.now()
    };
    this.playlistsData.unshift(record);
    this.saveLibrary();
    return {
      id: record.id,
      name: record.name,
      trackCount: 0,
      mine: true,
      tracks: []
    };
  }

  async renamePlaylist(id: string, name: string): Promise<void> {
    const trimmed = name.trim();
    if (trimmed.length === 0) {
      return;
    }
    for (let i = 0; i < this.playlistsData.length; i++) {
      if (this.playlistsData[i].id === id) {
        this.playlistsData[i].name = trimmed;
        this.saveLibrary();
        return;
      }
    }
  }

  async deletePlaylist(id: string): Promise<void> {
    for (let i = 0; i < this.playlistsData.length; i++) {
      if (this.playlistsData[i].id === id) {
        this.playlistsData.splice(i, 1);
        this.saveLibrary();
        return;
      }
    }
  }

  async addToPlaylist(id: string, trackIds: string[]): Promise<void> {
    for (let i = 0; i < this.playlistsData.length; i++) {
      if (this.playlistsData[i].id === id) {
        const pl = this.playlistsData[i];
        for (let j = 0; j < trackIds.length; j++) {
          if (pl.trackIds.indexOf(trackIds[j]) < 0) {
            pl.trackIds.push(trackIds[j]);
          }
        }
        this.saveLibrary();
        return;
      }
    }
  }

  async removeFromPlaylist(id: string, trackIds: string[]): Promise<void> {
    const rmSet = new Set<string>(trackIds);
    for (let i = 0; i < this.playlistsData.length; i++) {
      if (this.playlistsData[i].id === id) {
        const pl = this.playlistsData[i];
        const next: string[] = [];
        for (let j = 0; j < pl.trackIds.length; j++) {
          if (!rmSet.has(pl.trackIds[j])) {
            next.push(pl.trackIds[j]);
          }
        }
        pl.trackIds = next;
        this.saveLibrary();
        return;
      }
    }
  }

  async movePlaylistTrack(id: string, from: number, to: number): Promise<void> {
    for (let i = 0; i < this.playlistsData.length; i++) {
      if (this.playlistsData[i].id === id) {
        const ids = this.playlistsData[i].trackIds;
        if (from < 0 || from >= ids.length || to < 0 || to >= ids.length || from === to) {
          return;
        }
        const item = ids.splice(from, 1)[0];
        ids.splice(to, 0, item);
        this.saveLibrary();
        return;
      }
    }
  }

  async savePlaylist(_id: string, _on: boolean): Promise<void> {
    throw new MusicError('unsupported', 'Not supported by local source');
  }

  async shows(): Promise<Show[]> {
    return [];
  }

  async show(_id: string, _offset: number): Promise<ShowPage> {
    throw new MusicError('unsupported', 'Podcasts not supported by local source');
  }

  async subscribeShow(_id: string, _on: boolean): Promise<void> {
    throw new MusicError('unsupported', 'Podcasts not supported by local source');
  }

  async stations(): Promise<Station[]> {
    return [];
  }

  async stationNext(_id: string): Promise<Track[]> {
    return [];
  }

  async comments(_trackId: string, _offset: number): Promise<CommentPage> {
    return { comments: [], total: 0, more: false };
  }

  async likeComment(_trackId: string, _commentId: string, _on: boolean): Promise<void> {
    throw new MusicError('unsupported', 'Comments not supported by local source');
  }

  async postComment(_trackId: string, _text: string): Promise<Comment> {
    throw new MusicError('unsupported', 'Comments not supported by local source');
  }

  async lyrics(id: string): Promise<LyricsData> {
    const rec = this.findRecord(id);
    if (!rec) {
      return {};
    }
    const candidates: string[] = [];
    if (rec.lrcPath.length > 0) {
      candidates.push(rec.lrcPath);
    }
    const dot = rec.filePath.lastIndexOf('.');
    if (dot > 0) {
      candidates.push(`${rec.filePath.substring(0, dot)}.lrc`);
    }
    const pair = splitNameAndExt(rec.fileName);
    if (isSafeFileBaseName(pair[0])) {
      candidates.push(`${this.audioDir}/${pair[0]}.lrc`);
    }

    for (let i = 0; i < candidates.length; i++) {
      const p = candidates[i];
      if (this.fileExists(p)) {
        try {
          const st = fs.statSync(p);
          if (st.size <= 0 || st.size > MAX_LYRICS_FILE_BYTES) {
            continue;
          }
          const text = fs.readTextSync(p);
          if (text && text.trim().length > 0) {
            return { lrc: text };
          }
        } catch (_) {
          // Try next candidate
        }
      }
    }
    return {};
  }

  async stream(id: string, _quality: AudioQuality): Promise<StreamInfo> {
    const rec = this.findRecord(id);
    if (!rec) {
      throw new MusicError('unavailable', 'Local audio file not found');
    }
    if (!this.fileExists(rec.filePath)) {
      this.pruneTrackById(rec.id);
      throw new MusicError('unavailable', 'Local audio file not found');
    }
    const isLossless = rec.fileExt === 'flac' || rec.fileExt === 'wav';
    return {
      url: `file://${rec.filePath}`,
      type: rec.fileExt,
      quality: isLossless ? 'lossless' : 'high',
      size: rec.fileSize
    };
  }

  async remotePlay(_ids: string[], _start: number, _positionMs: number): Promise<void> {
    throw new MusicError('unsupported', 'Remote playback not supported');
  }

  async remotePause(): Promise<void> {
    throw new MusicError('unsupported', 'Remote playback not supported');
  }

  async remoteResume(): Promise<void> {
    throw new MusicError('unsupported', 'Remote playback not supported');
  }

  async remoteSeek(_positionMs: number): Promise<void> {
    throw new MusicError('unsupported', 'Remote playback not supported');
  }

  async remoteVolume(_percent: number): Promise<void> {
    throw new MusicError('unsupported', 'Remote playback not supported');
  }

  async remoteState(): Promise<RemoteState | null> {
    return null;
  }

  async remoteDevices(): Promise<RemoteDevice[]> {
    return [];
  }

  async remoteUse(_deviceId: string): Promise<void> {
    throw new MusicError('unsupported', 'Remote playback not supported');
  }

  close(): void {
    // Nothing to close
  }
}

interface ExtractedMeta {
  title: string;
  artist: string;
  album: string;
  duration: number;
}
