/**
 * MusicSource implementation backed by a MyGo-compatible JS/TS plugin running in PluginVM.
 * Implements all MyGo MusicSource methods, stamps `track.source`, normalizes optional fields,
 * and merges manifest `requestHeaders` on audio streams and images.
 * Strict ArkTS compliant.
 */

import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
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
  PluginManifest,
  PluginOrigin,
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
  TrackPage
} from '../model/MusicModels';
import { PluginHostCallbacks } from '../store/AppStoreContract';
import { translateManifest } from './PluginManifest';
import { extractExportNames } from './PluginTranspiler';
import { DEFAULT_CALL_TIMEOUT_MS, PluginVM, SIGN_IN_TIMEOUT_MS } from './PluginVM';
import { mergeAudioHeaders, resolveHeadersFor } from './RequestHeadersEngine';
import { VirtualStreamBridge } from './VirtualStreamBridge';

interface RawComment {
  id?: string;
  author?: string;
  avatarUrl?: string;
  text?: string;
  time?: number;
  likes?: number;
  liked?: boolean;
}

interface RawCommentPage {
  comments?: RawComment[];
  total?: number;
  more?: boolean;
}

interface RawSearchResult {
  tracks?: Track[];
  albums?: Album[];
  artists?: Artist[];
  playlists?: Playlist[];
  shows?: Show[];
  more?: boolean;
}

interface RawTrackPage {
  tracks?: Track[];
  more?: boolean;
}

interface RawAlbumListPage {
  albums?: Album[];
  more?: boolean;
}

interface RawShowPage {
  show?: Show;
  episodes?: Track[];
  more?: boolean;
}

interface RawBrowse {
  title?: string;
  subtitle?: string;
  imageUrl?: string;
  description?: string;
  sections?: Section[];
}

interface SettingParam {
  key: string;
  value: string;
}

interface PageParam {
  page: string;
}

interface SearchParam {
  query: string;
  kind: SearchKind;
  offset: number;
}

interface QueryParam {
  query: string;
}

interface IdParam {
  id: string;
}

interface OffsetParam {
  offset: number;
}

interface IdsParam {
  ids: string[];
}

interface IdOnParam {
  id: string;
  on: boolean;
}

interface NameParam {
  name: string;
}

interface IdNameParam {
  id: string;
  name: string;
}

interface IdTrackIdsParam {
  id: string;
  trackIds: string[];
}

interface MoveTrackParam {
  id: string;
  from: number;
  to: number;
}

interface IdOffsetParam {
  id: string;
  offset: number;
}

interface CommentsParam {
  trackId: string;
  offset: number;
}

interface LikeCommentParam {
  trackId: string;
  commentId: string;
  on: boolean;
}

interface PostCommentParam {
  trackId: string;
  text: string;
}

interface DeviceIdParam {
  deviceId: string;
}

interface StreamParam {
  id: string;
  quality: AudioQuality;
}

interface RemotePlayParam {
  ids: string[];
  start: number;
  position: number;
}

interface PositionParam {
  position: number;
}

interface PercentParam {
  percent: number;
}

function normalizeLocalPath(rawPath: string): string {
  let p = rawPath.trim();
  if (p.toLowerCase().startsWith('file://')) {
    p = p.substring(7);
    if (p.toLowerCase().startsWith('localhost/')) {
      p = p.substring('localhost'.length);
    }
  }
  if (p.indexOf('%') >= 0) {
    try {
      p = decodeURIComponent(p);
    } catch (_) {
      return '';
    }
  }
  if (p.length === 0 || p.indexOf('\0') >= 0 || p.indexOf('\\') >= 0 || !p.startsWith('/')) {
    return '';
  }
  const segs = p.split('/');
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

function isLocalPathConfined(rawUrl: string, pluginDir: string, dataDir: string): boolean {
  const normTarget = normalizeLocalPath(rawUrl);
  if (normTarget.length === 0) {
    return false;
  }
  const normPlugin = normalizeLocalPath(pluginDir);
  if (normPlugin.length > 1 && normTarget.startsWith(`${normPlugin}/`)) {
    return true;
  }
  const normData = normalizeLocalPath(dataDir);
  if (normData.length > 1 && normTarget.startsWith(`${normData}/`)) {
    return true;
  }
  return false;
}

export class PluginSource implements MusicSource {
  readonly id: string;
  readonly manifest: PluginManifest;
  readonly pluginDir: string;
  readonly dataDir: string;
  readonly locales: Map<string, Record<string, string>>;
  readonly origin: PluginOrigin;

  private readonly exportsSet: Set<string>;
  private readonly vm: PluginVM;
  private enabledFlag: boolean = true;
  private updateVersionStr: string = '';

  constructor(
    manifest: PluginManifest,
    pluginDir: string,
    dataDir: string,
    locales: Map<string, Record<string, string>>,
    origin: PluginOrigin,
    context: common.UIAbilityContext,
    callbacks: PluginHostCallbacks
  ) {
    this.id = manifest.id;
    this.manifest = manifest;
    this.pluginDir = pluginDir;
    this.dataDir = dataDir;
    this.locales = locales;
    this.origin = origin;

    const mainPath = `${pluginDir}/${manifest.main}`;
    const mainSource = fs.readTextSync(mainPath);
    const isTs = manifest.main.toLowerCase().endsWith('.ts');
    const names = extractExportNames(mainSource, isTs);
    this.exportsSet = new Set<string>(names);

    this.vm = new PluginVM(manifest, pluginDir, dataDir, locales, context, callbacks);
  }

  verifyLoad(): void {
    this.vm.ensureStarted();
    if (!this.enabledFlag) {
      this.vm.close();
    }
  }

  async verifyLoadAsync(): Promise<void> {
    await this.vm.ensureStartedAsync();
    if (!this.enabledFlag) {
      this.vm.close();
    }
  }

  setEnabled(enabled: boolean): void {
    this.enabledFlag = enabled;
    if (!enabled) {
      this.vm.close();
    }
  }

  isEnabled(): boolean {
    return this.enabledFlag;
  }

  setUpdateVersion(ver: string): void {
    this.updateVersionStr = ver;
  }

  setLanguage(lang: 'zh-CN' | 'en'): void {
    this.vm.setLanguage(lang);
  }

  info(): SourceInfo {
    const localized = translateManifest(this.manifest, this.vm.getLocaleDict());
    const iconPath = localized.icon.length > 0 ? `${this.pluginDir}/${localized.icon}` : '';
    return {
      id: localized.id,
      name: localized.name,
      version: localized.version,
      iconPath,
      playback: localized.playback,
      settings: localized.settings,
      navigation: localized.navigation,
      permissions: localized.permissions,
      enabled: this.enabledFlag,
      isLocal: false,
      repo: this.origin.repo,
      installedVersion: this.origin.version.length > 0 ? this.origin.version : localized.version,
      updateVersion: this.updateVersionStr
    };
  }

  can(method: string): boolean {
    return this.exportsSet.has(method);
  }

  capabilities(): SourceCapabilities {
    return {
      signIn: this.can('signIn'),
      signOut: this.can('signOut'),
      account: this.can('account'),
      search: this.can('search'),
      suggest: this.can('suggest'),
      playlists: this.can('playlists'),
      playlist: this.can('playlist'),
      album: this.can('album'),
      artist: this.can('artist'),
      liked: this.can('liked'),
      recent: this.can('recent'),
      home: this.can('home'),
      browse: this.can('browse'),
      isLiked: this.can('isLiked'),
      like: this.can('like'),
      likeEpisode: this.can('likeEpisode'),
      createPlaylist: this.can('createPlaylist'),
      renamePlaylist: this.can('renamePlaylist'),
      deletePlaylist: this.can('deletePlaylist'),
      addToPlaylist: this.can('addToPlaylist'),
      removeFromPlaylist: this.can('removeFromPlaylist'),
      movePlaylistTrack: this.can('movePlaylistTrack'),
      savePlaylist: this.can('savePlaylist'),
      followArtist: this.can('followArtist'),
      saveAlbum: this.can('saveAlbum'),
      savedAlbums: this.can('savedAlbums'),
      shows: this.can('shows'),
      show: this.can('show'),
      subscribeShow: this.can('subscribeShow'),
      stations: this.can('stations'),
      stationNext: this.can('stationNext'),
      comments: this.can('comments'),
      likeComment: this.can('likeComment'),
      postComment: this.can('postComment'),
      lyrics: this.can('lyrics'),
      stream: this.can('stream'),
      remotePlay: this.can('remotePlay')
    };
  }

  headersFor(url: string, kind: HeaderKind): Record<string, string> | null {
    return resolveHeadersFor(
      this.manifest.requestHeaders,
      this.manifest.permissions,
      url,
      kind,
      (key: string): string => this.vm.getSetting(key),
      (key: string): string => this.vm.getStorageRaw(key)
    );
  }

  getSetting(key: string): string {
    return this.vm.getSetting(key);
  }

  async setSetting(key: string, value: string): Promise<void> {
    this.vm.setSettingLocal(key, value);
    if (this.enabledFlag && this.can('setSetting')) {
      const p: SettingParam = { key, value };
      await this.invoke('setSetting', JSON.stringify(p));
    }
  }

  // ---------- Auth ----------

  async signIn(): Promise<Account> {
    const json = await this.invoke('signIn', '', SIGN_IN_TIMEOUT_MS);
    const parsed = JSON.parse(json) as Account | null;
    if (!parsed || typeof parsed !== 'object') {
      throw new MusicError('signIn', 'Plugin returned empty account');
    }
    const account: Account = {
      id: typeof parsed.id === 'string' ? parsed.id : '',
      name: typeof parsed.name === 'string' ? parsed.name : ''
    };
    if (typeof parsed.imageUrl === 'string') {
      account.imageUrl = parsed.imageUrl;
    }
    if (typeof parsed.page === 'string') {
      account.page = parsed.page;
    }
    return account;
  }

  async signOut(): Promise<void> {
    await this.invoke('signOut', '');
  }

  async account(): Promise<Account | null> {
    const json = await this.invoke('account', '');
    if (json === 'null' || json.length === 0) {
      return null;
    }
    const parsed = JSON.parse(json) as Account | null;
    return parsed ?? null;
  }

  // ---------- Browse & Search ----------

  async home(): Promise<Browse> {
    const json = await this.invoke('home', '');
    return this.normalizeBrowse(JSON.parse(json) as RawBrowse);
  }

  async browse(page: string): Promise<Browse> {
    const p: PageParam = { page };
    const json = await this.invoke('browse', JSON.stringify(p));
    return this.normalizeBrowse(JSON.parse(json) as RawBrowse);
  }

  async search(query: string, kind: SearchKind, offset: number): Promise<SearchResult> {
    const p: SearchParam = { query, kind, offset };
    const json = await this.invoke('search', JSON.stringify(p));
    const raw = JSON.parse(json) as RawSearchResult | null;
    if (!raw || typeof raw !== 'object') {
      return { tracks: [], albums: [], artists: [], playlists: [], shows: [], more: false };
    }
    return {
      tracks: this.stampTracks(raw.tracks),
      albums: Array.isArray(raw.albums) ? raw.albums : [],
      artists: Array.isArray(raw.artists) ? raw.artists : [],
      playlists: this.stampPlaylists(raw.playlists),
      shows: Array.isArray(raw.shows) ? raw.shows : [],
      more: Boolean(raw.more)
    };
  }

  async suggest(query: string): Promise<string[]> {
    const p: QueryParam = { query };
    const json = await this.invoke('suggest', JSON.stringify(p));
    const parsed = JSON.parse(json) as string[];
    return Array.isArray(parsed) ? parsed : [];
  }

  async recent(): Promise<Track[]> {
    const json = await this.invoke('recent', '');
    const parsed = JSON.parse(json) as Track[];
    return this.stampTracks(parsed);
  }

  async played(trackId: string): Promise<void> {
    const p: IdParam = { id: trackId };
    await this.invoke('played', JSON.stringify(p));
  }

  // ---------- Likes & Library ----------

  async liked(offset: number): Promise<TrackPage> {
    const p: OffsetParam = { offset };
    const json = await this.invoke('liked', JSON.stringify(p));
    const raw = JSON.parse(json) as RawTrackPage | null;
    if (!raw || typeof raw !== 'object') {
      return { tracks: [], more: false };
    }
    return {
      tracks: this.stampTracks(raw.tracks),
      more: Boolean(raw.more)
    };
  }

  async isLiked(ids: string[]): Promise<Record<string, boolean>> {
    const p: IdsParam = { ids };
    const json = await this.invoke('isLiked', JSON.stringify(p));
    const parsed = JSON.parse(json) as Record<string, boolean>;
    return parsed && typeof parsed === 'object' ? parsed : {};
  }

  async like(id: string, on: boolean): Promise<void> {
    const p: IdOnParam = { id, on };
    await this.invoke('like', JSON.stringify(p));
  }

  async likeEpisode(id: string, on: boolean): Promise<void> {
    const p: IdOnParam = { id, on };
    await this.invoke('likeEpisode', JSON.stringify(p));
  }

  async album(id: string): Promise<AlbumPage> {
    const p: IdParam = { id };
    const json = await this.invoke('album', JSON.stringify(p));
    const parsed = JSON.parse(json) as AlbumPage | null;
    if (!parsed || typeof parsed !== 'object' || !parsed.album) {
      throw new MusicError('unavailable', 'Album not found');
    }
    return {
      album: parsed.album,
      tracks: this.stampTracks(parsed.tracks)
    };
  }

  async artist(id: string): Promise<ArtistPage> {
    const p: IdParam = { id };
    const json = await this.invoke('artist', JSON.stringify(p));
    const parsed = JSON.parse(json) as ArtistPage | null;
    if (!parsed || typeof parsed !== 'object' || !parsed.artist) {
      throw new MusicError('unavailable', 'Artist not found');
    }
    return {
      artist: parsed.artist,
      tracks: this.stampTracks(parsed.tracks),
      albums: Array.isArray(parsed.albums) ? parsed.albums : []
    };
  }

  async saveAlbum(id: string, on: boolean): Promise<void> {
    const p: IdOnParam = { id, on };
    await this.invoke('saveAlbum', JSON.stringify(p));
  }

  async savedAlbums(offset: number): Promise<AlbumListPage> {
    const p: OffsetParam = { offset };
    const json = await this.invoke('savedAlbums', JSON.stringify(p));
    const raw = JSON.parse(json) as RawAlbumListPage | null;
    if (!raw || typeof raw !== 'object') {
      return { albums: [], more: false };
    }
    return {
      albums: Array.isArray(raw.albums) ? raw.albums : [],
      more: Boolean(raw.more)
    };
  }

  async followArtist(id: string, on: boolean): Promise<void> {
    const p: IdOnParam = { id, on };
    await this.invoke('followArtist', JSON.stringify(p));
  }

  // ---------- Playlists ----------

  async playlists(): Promise<Playlist[]> {
    const json = await this.invoke('playlists', '');
    const parsed = JSON.parse(json) as Playlist[];
    return this.stampPlaylists(parsed);
  }

  async playlist(id: string): Promise<Playlist> {
    const p: IdParam = { id };
    const json = await this.invoke('playlist', JSON.stringify(p));
    const parsed = JSON.parse(json) as Playlist | null;
    if (!parsed || typeof parsed !== 'object') {
      throw new MusicError('unavailable', 'Playlist not found');
    }
    return this.stampPlaylist(parsed);
  }

  async createPlaylist(name: string): Promise<Playlist> {
    const p: NameParam = { name };
    const json = await this.invoke('createPlaylist', JSON.stringify(p));
    const parsed = JSON.parse(json) as Playlist | null;
    if (!parsed || typeof parsed !== 'object') {
      throw new MusicError('unavailable', 'Failed to create playlist');
    }
    return this.stampPlaylist(parsed);
  }

  async renamePlaylist(id: string, name: string): Promise<void> {
    const p: IdNameParam = { id, name };
    await this.invoke('renamePlaylist', JSON.stringify(p));
  }

  async deletePlaylist(id: string): Promise<void> {
    const p: IdParam = { id };
    await this.invoke('deletePlaylist', JSON.stringify(p));
  }

  async addToPlaylist(id: string, trackIds: string[]): Promise<void> {
    const p: IdTrackIdsParam = { id, trackIds };
    await this.invoke('addToPlaylist', JSON.stringify(p));
  }

  async removeFromPlaylist(id: string, trackIds: string[]): Promise<void> {
    const p: IdTrackIdsParam = { id, trackIds };
    await this.invoke('removeFromPlaylist', JSON.stringify(p));
  }

  async movePlaylistTrack(id: string, from: number, to: number): Promise<void> {
    const p: MoveTrackParam = { id, from, to };
    await this.invoke('movePlaylistTrack', JSON.stringify(p));
  }

  async savePlaylist(id: string, on: boolean): Promise<void> {
    const p: IdOnParam = { id, on };
    await this.invoke('savePlaylist', JSON.stringify(p));
  }

  // ---------- Podcasts ----------

  async shows(): Promise<Show[]> {
    const json = await this.invoke('shows', '');
    const parsed = JSON.parse(json) as Show[];
    return Array.isArray(parsed) ? parsed : [];
  }

  async show(id: string, offset: number): Promise<ShowPage> {
    const p: IdOffsetParam = { id, offset };
    const json = await this.invoke('show', JSON.stringify(p));
    const raw = JSON.parse(json) as RawShowPage | null;
    if (!raw || typeof raw !== 'object' || !raw.show) {
      throw new MusicError('unavailable', 'Show not found');
    }
    return {
      show: raw.show,
      episodes: this.stampTracks(raw.episodes),
      more: Boolean(raw.more)
    };
  }

  async subscribeShow(id: string, on: boolean): Promise<void> {
    const p: IdOnParam = { id, on };
    await this.invoke('subscribeShow', JSON.stringify(p));
  }

  // ---------- Radio / Stations ----------

  async stations(): Promise<Station[]> {
    const json = await this.invoke('stations', '');
    const parsed = JSON.parse(json) as Station[];
    return Array.isArray(parsed) ? parsed : [];
  }

  async stationNext(id: string): Promise<Track[]> {
    const p: IdParam = { id };
    const json = await this.invoke('stationNext', JSON.stringify(p));
    const parsed = JSON.parse(json) as Track[];
    return this.stampTracks(parsed);
  }

  // ---------- Comments ----------

  async comments(trackId: string, offset: number): Promise<CommentPage> {
    const p: CommentsParam = { trackId, offset };
    const json = await this.invoke('comments', JSON.stringify(p));
    const raw = JSON.parse(json) as RawCommentPage | null;
    if (!raw || typeof raw !== 'object') {
      return { comments: [], total: 0, more: false };
    }
    const list: Comment[] = [];
    if (Array.isArray(raw.comments)) {
      for (let i = 0; i < raw.comments.length; i++) {
        if (raw.comments[i] && typeof raw.comments[i] === 'object') {
          list.push(this.normalizeComment(raw.comments[i]));
        }
      }
    }
    return {
      comments: list,
      total: typeof raw.total === 'number' ? raw.total : list.length,
      more: Boolean(raw.more)
    };
  }

  async likeComment(trackId: string, commentId: string, on: boolean): Promise<void> {
    const p: LikeCommentParam = { trackId, commentId, on };
    await this.invoke('likeComment', JSON.stringify(p));
  }

  async postComment(trackId: string, text: string): Promise<Comment> {
    const p: PostCommentParam = { trackId, text };
    const json = await this.invoke('postComment', JSON.stringify(p));
    const raw = JSON.parse(json) as RawComment | null;
    return this.normalizeComment(raw && typeof raw === 'object' ? raw : {});
  }

  // ---------- Playback & Lyrics ----------

  async lyrics(id: string): Promise<LyricsData> {
    const p: IdParam = { id };
    const json = await this.invoke('lyrics', JSON.stringify(p));
    if (json === 'null' || json.length === 0) {
      return {};
    }
    const parsed = JSON.parse(json) as LyricsData | null;
    return parsed ?? {};
  }

  async stream(id: string, quality: AudioQuality): Promise<StreamInfo> {
    const p: StreamParam = { id, quality };
    const json = await this.invoke('stream', JSON.stringify(p));
    const parsed = JSON.parse(json) as StreamInfo;
    if (!parsed || typeof parsed.url !== 'string' || parsed.url.length === 0) {
      throw new MusicError('unavailable', 'Plugin returned empty stream URL');
    }
    const manifestHeaders = this.headersFor(parsed.url, 'audio');
    const mergedHeaders = mergeAudioHeaders(parsed.headers, manifestHeaders);
    const info: StreamInfo = {
      url: parsed.url,
      type: parsed.type || 'mp3'
    };
    if (parsed.quality !== undefined) {
      info.quality = parsed.quality;
    }
    if (parsed.bitRate !== undefined) {
      info.bitRate = parsed.bitRate;
    }
    if (parsed.size !== undefined) {
      info.size = parsed.size;
    }
    if (parsed.peak !== undefined) {
      info.peak = parsed.peak;
    }
    if (parsed.gain !== undefined) {
      info.gain = parsed.gain;
    }
    if (typeof parsed.codec === 'string' && parsed.codec.trim().length > 0) {
      info.codec = parsed.codec.trim().substring(0, 32);
    }
    if (typeof parsed.label === 'string' && parsed.label.trim().length > 0) {
      info.label = parsed.label.trim().substring(0, 24);
    }
    if (mergedHeaders !== undefined) {
      info.headers = mergedHeaders;
    }
    let virtualTarget = VirtualStreamBridge.resolve(info.url, this.id);
    if (virtualTarget === null && info.url.toLowerCase().startsWith('file://')) {
      const rawPath = info.url.substring(7);
      if (rawPath.length > 0) {
        virtualTarget = VirtualStreamBridge.resolve(rawPath, this.id);
      }
    }
    if (virtualTarget === null && info.url.startsWith('/')) {
      virtualTarget = VirtualStreamBridge.resolve(`file://${info.url}`, this.id);
    }
    if (virtualTarget !== null) {
      info.url = virtualTarget.url;
      const lowerUrl = virtualTarget.url.toLowerCase();
      if (lowerUrl.startsWith('http://') || lowerUrl.startsWith('https://')) {
        const targetManifestHeaders = this.headersFor(virtualTarget.url, 'audio');
        const bridgeHeaders = mergeAudioHeaders(virtualTarget.headers, targetManifestHeaders);
        const combinedHeaders = mergeAudioHeaders(info.headers, bridgeHeaders ?? null);
        if (combinedHeaders !== undefined) {
          info.headers = combinedHeaders;
        }
        if (
          lowerUrl.indexOf('mime=audio%2fmp4') >= 0 ||
          lowerUrl.indexOf('mime=audio/mp4') >= 0 ||
          lowerUrl.indexOf('.m4a') >= 0
        ) {
          info.type = 'm4a';
        } else if (
          lowerUrl.indexOf('mime=audio%2fwebm') >= 0 ||
          lowerUrl.indexOf('mime=audio/webm') >= 0
        ) {
          info.type = 'opus';
        } else if (lowerUrl.indexOf('.mp4') >= 0) {
          info.type = 'mp4';
        } else if (lowerUrl.indexOf('.flac') >= 0) {
          info.type = 'flac';
        }
      }
    }
    const finalLower = info.url.trim().toLowerCase();
    if (finalLower.startsWith('file://') || info.url.trim().startsWith('/')) {
      if (!isLocalPathConfined(info.url, this.pluginDir, this.dataDir)) {
        throw new MusicError(
          'unavailable',
          `Plugin "${this.id}" stream path escapes plugin sandbox`
        );
      }
    }
    return info;
  }

  // ---------- Remote Playback ----------

  async remotePlay(ids: string[], start: number, positionMs: number): Promise<void> {
    const p: RemotePlayParam = { ids, start, position: positionMs };
    await this.invoke('remotePlay', JSON.stringify(p));
  }

  async remotePause(): Promise<void> {
    await this.invoke('remotePause', '');
  }

  async remoteResume(): Promise<void> {
    await this.invoke('remoteResume', '');
  }

  async remoteSeek(positionMs: number): Promise<void> {
    const p: PositionParam = { position: positionMs };
    await this.invoke('remoteSeek', JSON.stringify(p));
  }

  async remoteVolume(percent: number): Promise<void> {
    const p: PercentParam = { percent };
    await this.invoke('remoteVolume', JSON.stringify(p));
  }

  async remoteState(): Promise<RemoteState | null> {
    const json = await this.invoke('remoteState', '');
    if (json === 'null' || json.length === 0) {
      return null;
    }
    const parsed = JSON.parse(json) as RemoteState | null;
    return parsed ?? null;
  }

  async remoteDevices(): Promise<RemoteDevice[]> {
    const json = await this.invoke('remoteDevices', '');
    const parsed = JSON.parse(json) as RemoteDevice[];
    return Array.isArray(parsed) ? parsed : [];
  }

  async remoteUse(deviceId: string): Promise<void> {
    const p: DeviceIdParam = { deviceId };
    await this.invoke('remoteUse', JSON.stringify(p));
  }

  close(): void {
    this.vm.close();
  }

  isVmStarted(): boolean {
    return this.vm.isStarted();
  }

  evictIfIdle(maxIdleMs: number, now: number = Date.now()): boolean {
    return this.vm.evictIfIdle(maxIdleMs, now);
  }

  // ---------- Helpers ----------

  private invoke(
    method: string,
    paramsJson: string,
    timeoutMs: number = DEFAULT_CALL_TIMEOUT_MS
  ): Promise<string> {
    if (!this.enabledFlag) {
      return Promise.reject(
        new MusicError('unavailable', `Plugin "${this.id}" is disabled`)
      );
    }
    if (!this.exportsSet.has(method)) {
      return Promise.reject(
        new MusicError('unsupported', `Plugin "${this.id}" does not support "${method}"`)
      );
    }
    return this.vm.call(method, paramsJson, timeoutMs);
  }

  private stampTrack(track: Track): Track {
    const stamped: Track = {
      id: track.id,
      source: this.id,
      name: typeof track.name === 'string' ? track.name : '',
      artists: Array.isArray(track.artists) ? track.artists : [],
      album: track.album ?? { id: '', name: '' },
      duration: typeof track.duration === 'number' && Number.isFinite(track.duration) ? track.duration : 0
    };
    if (track.url !== undefined) {
      stamped.url = track.url;
    }
    if (track.unavailable !== undefined) {
      stamped.unavailable = track.unavailable;
    }
    if (track.showId !== undefined) {
      stamped.showId = track.showId;
    }
    if (track.description !== undefined) {
      stamped.description = track.description;
    }
    if (track.published !== undefined) {
      stamped.published = track.published;
    }
    return stamped;
  }

  private stampTracks(tracks: Track[] | undefined): Track[] {
    if (!Array.isArray(tracks)) {
      return [];
    }
    const out: Track[] = [];
    for (let i = 0; i < tracks.length; i++) {
      const t = tracks[i];
      if (t && typeof t === 'object' && typeof t.id === 'string') {
        out.push(this.stampTrack(t));
      }
    }
    return out;
  }

  private stampPlaylist(p: Playlist): Playlist {
    const copy: Playlist = {
      id: typeof p.id === 'string' ? p.id : '',
      name: typeof p.name === 'string' ? p.name : ''
    };
    if (p.imageUrl !== undefined) {
      copy.imageUrl = p.imageUrl;
    }
    if (p.description !== undefined) {
      copy.description = p.description;
    }
    if (p.owner !== undefined) {
      copy.owner = p.owner;
    }
    if (p.trackCount !== undefined) {
      copy.trackCount = p.trackCount;
    }
    if (p.mine !== undefined) {
      copy.mine = p.mine;
    }
    if (p.saved !== undefined) {
      copy.saved = p.saved;
    }
    if (p.fixed !== undefined) {
      copy.fixed = p.fixed;
    }
    if (Array.isArray(p.tracks)) {
      copy.tracks = this.stampTracks(p.tracks);
    }
    return copy;
  }

  private stampPlaylists(playlists: Playlist[] | undefined): Playlist[] {
    if (!Array.isArray(playlists)) {
      return [];
    }
    const out: Playlist[] = [];
    for (let i = 0; i < playlists.length; i++) {
      const p = playlists[i];
      if (p && typeof p === 'object') {
        out.push(this.stampPlaylist(p));
      }
    }
    return out;
  }

  private normalizeBrowse(raw: RawBrowse | null | undefined): Browse {
    if (!raw || typeof raw !== 'object') {
      return { sections: [] };
    }
    const sections: Section[] = [];
    if (Array.isArray(raw.sections)) {
      for (let i = 0; i < raw.sections.length; i++) {
        const s = raw.sections[i];
        if (!s || typeof s !== 'object') {
          continue;
        }
        const copy: Section = {};
        if (s.title !== undefined) {
          copy.title = s.title;
        }
        if (Array.isArray(s.tracks)) {
          copy.tracks = this.stampTracks(s.tracks);
        }
        if (Array.isArray(s.albums)) {
          copy.albums = s.albums;
        }
        if (Array.isArray(s.artists)) {
          copy.artists = s.artists;
        }
        if (Array.isArray(s.playlists)) {
          copy.playlists = this.stampPlaylists(s.playlists);
        }
        if (Array.isArray(s.shows)) {
          copy.shows = s.shows;
        }
        if (Array.isArray(s.stations)) {
          copy.stations = s.stations;
        }
        if (Array.isArray(s.links)) {
          copy.links = s.links;
        }
        if (s.morePage !== undefined) {
          copy.morePage = s.morePage;
        }
        if (s.empty !== undefined) {
          copy.empty = s.empty;
        }
        if (s.pageTitle !== undefined) {
          copy.pageTitle = s.pageTitle;
        }
        if (s.subtitle !== undefined) {
          copy.subtitle = s.subtitle;
        }
        sections.push(copy);
      }
    }
    const result: Browse = { sections };
    if (raw.title !== undefined) {
      result.title = raw.title;
    }
    if (raw.subtitle !== undefined) {
      result.subtitle = raw.subtitle;
    }
    if (raw.imageUrl !== undefined) {
      result.imageUrl = raw.imageUrl;
    }
    if (raw.description !== undefined) {
      result.description = raw.description;
    }
    return result;
  }

  private normalizeComment(raw: RawComment): Comment {
    const c: Comment = {
      id: raw.id !== undefined && raw.id !== null ? String(raw.id) : '',
      author: raw.author !== undefined && raw.author !== null ? String(raw.author) : '',
      text: raw.text !== undefined && raw.text !== null ? String(raw.text) : '',
      time: typeof raw.time === 'number' && Number.isFinite(raw.time) ? raw.time : 0,
      likes: typeof raw.likes === 'number' && Number.isFinite(raw.likes) ? raw.likes : 0,
      liked: Boolean(raw.liked)
    };
    if (typeof raw.avatarUrl === 'string' && raw.avatarUrl.length > 0) {
      c.avatarUrl = raw.avatarUrl;
    }
    return c;
  }
}
